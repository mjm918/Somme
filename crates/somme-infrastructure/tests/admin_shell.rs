//! A shell with administrator rights starts through `sudo`, which asks for
//! the password in the terminal. Here a stand-in asks: a test has no real
//! password to give. The shell it starts loads the hooks like any other.

#![cfg(unix)]

use std::os::unix::fs::PermissionsExt as _;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use somme_application::ports::{OutputSink, PtyGateway, ShellOptions, TermSize};
use somme_infrastructure::pty::{self, NativePtyGateway};

#[derive(Default)]
struct Collect {
    out: Mutex<Vec<u8>>,
    closed: Mutex<Option<Option<String>>>,
}

impl OutputSink for Collect {
    fn data(&self, bytes: &[u8]) {
        self.out.lock().unwrap().extend_from_slice(bytes);
    }
    fn closed(&self, reason: Option<String>) {
        *self.closed.lock().unwrap() = Some(reason);
    }
}

impl Collect {
    fn text(&self) -> String {
        String::from_utf8_lossy(&self.out.lock().unwrap()).into_owned()
    }

    async fn wait_for(&self, needle: &str) -> bool {
        self.wait_until(|| self.text().contains(needle)).await
    }

    async fn wait_until(&self, what: impl Fn() -> bool) -> bool {
        let deadline = Instant::now() + Duration::from_secs(15);
        while Instant::now() < deadline {
            if what() {
                return true;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        false
    }
}

/// Asks for a password like sudo, then runs the command as the same user.
const FAKE_SUDO: &str = r#"#!/bin/sh
printf 'Password:'
stty -echo
IFS= read -r pass
stty echo
printf '\n'
if [ "$pass" != "open sesame" ]; then
  echo 'Sorry, try again.'
  exit 1
fi
while [ "${1#-}" != "$1" ]; do shift; done
exec "$@"
"#;

/// The folders the shell starts from that are still in `tmp`.
fn start_folders(tmp: &Path) -> Vec<PathBuf> {
    std::fs::read_dir(tmp)
        .unwrap()
        .filter_map(|entry| entry.ok().map(|entry| entry.path()))
        .filter(|path| path.file_name().is_some_and(|name| name.to_string_lossy().starts_with("somme.")))
        .collect()
}

/// Set in the child run, which starts zsh with an empty config folder.
const CHILD: &str = "SOMME_ADMIN_TEST_HOME";

#[tokio::test]
async fn the_password_is_asked_in_the_terminal_and_the_hooks_load_after() {
    let zsh = Path::new("/bin/zsh");
    if !zsh.exists() {
        return;
    }
    let Some(home) = std::env::var_os(CHILD) else {
        // Run again in a child process, so the user's own zsh setup stays out
        // and the temp folder is this test's alone.
        let home = tempfile::tempdir().unwrap();
        let tmp = home.path().join("tmp");
        std::fs::create_dir(&tmp).unwrap();
        let status = Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "the_password_is_asked_in_the_terminal_and_the_hooks_load_after", "--nocapture"])
            .env(CHILD, home.path())
            .env("HOME", home.path())
            .env("ZDOTDIR", home.path())
            .env("TMPDIR", &tmp)
            .env("SHELL", zsh)
            .status()
            .unwrap();
        assert!(status.success());
        return;
    };
    let home = Path::new(&home);
    let tmp = home.join("tmp");
    let sudo = home.join("fake-sudo");
    std::fs::write(&sudo, FAKE_SUDO).unwrap();
    std::fs::set_permissions(&sudo, std::fs::Permissions::from_mode(0o755)).unwrap();
    pty::use_test_sudo(Some(sudo));

    let size = TermSize { cols: 80, rows: 24 };
    let options = ShellOptions { dir: Some(home), marks: Some("t0k3n"), admin: true, more_path: Some("/opt/somme-test/bin") };

    // The password is asked first. Nothing of the shell shows before it.
    let out = Arc::new(Collect::default());
    let terminal = NativePtyGateway.spawn(size, options, out.clone()).unwrap();
    assert!(terminal.has_hooks());
    assert!(out.wait_for("Password:").await, "no password question: {:?}", out.text());
    assert!(!out.text().contains("\x1b]6973;"), "a mark came before the password: {:?}", out.text());

    // What the shell starts from is the user's alone, and the secret is in a
    // file there, not in the list of running programs.
    let folders = start_folders(&tmp);
    assert_eq!(folders.len(), 1, "{folders:?}");
    let folder = &folders[0];
    assert_eq!(std::fs::metadata(folder).unwrap().permissions().mode() & 0o777, 0o700);
    assert_eq!(std::fs::metadata(folder.join("token")).unwrap().permissions().mode() & 0o777, 0o600);
    assert_eq!(std::fs::read_to_string(folder.join("token")).unwrap(), "t0k3n\n");
    // The shell and the path go to root as words, not as files it would trust.
    assert!(!folder.join("shell").exists() && !folder.join("path").exists());
    let running = Command::new("ps").args(["-axww", "-o", "args="]).output().unwrap();
    assert!(!String::from_utf8_lossy(&running.stdout).contains("t0k3n"), "the secret shows in the list of programs");

    // The password is not shown as it is typed. Then the shell marks its prompt.
    terminal.write(b"open sesame\r").await.unwrap();
    assert!(out.wait_for("\x1b]6973;t0k3n;A;0;").await, "no prompt mark after the password: {:?}", out.text());
    assert!(!out.text().contains("open sesame"), "the password was shown: {:?}", out.text());
    // Loaded, so the folder is gone.
    assert!(out.wait_until(|| start_folders(&tmp).is_empty()).await, "the start folder stayed");

    // The user's programs are still found, after the system's own.
    terminal.write(b"echo path=$PATH\r").await.unwrap();
    assert!(out.wait_for(":/opt/somme-test/bin\r\n").await, "{:?}", out.text());
    // Programs started from the shell cannot read the secret.
    terminal.write(b"echo token=${SOMME_MARK_TOKEN-none}\r").await.unwrap();
    assert!(out.wait_for("token=none\r\n").await, "secret leaked: {:?}", out.text());
    terminal.close().await;

    // A wrong password: no shell, the reason shows, and nothing is left behind.
    let out = Arc::new(Collect::default());
    let terminal = NativePtyGateway.spawn(size, options, out.clone()).unwrap();
    assert!(out.wait_for("Password:").await);
    terminal.write(b"wrong\r").await.unwrap();
    assert!(out.wait_for("Sorry, try again.").await, "{:?}", out.text());
    assert!(out.wait_until(|| out.closed.lock().unwrap().is_some()).await, "the terminal never closed");
    assert_eq!(out.closed.lock().unwrap().clone(), Some(Some("shell exited with code 1".to_owned())));
    assert!(!out.text().contains("\x1b]6973;"));
    assert!(start_folders(&tmp).is_empty(), "the start folder stayed after a wrong password");
    pty::use_test_sudo(None);
}
