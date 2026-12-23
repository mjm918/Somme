//! Loads Somme's shell hooks into bash or zsh on a server, so an SSH terminal
//! gets command blocks like a local one. A side channel writes the hook files
//! to a private folder there, then the terminal starts the shell through them.
//! Anything unexpected leaves the plain login shell.

use std::time::Duration;

use russh::ChannelMsg;

use crate::ssh::connect::Connection;

use crate::root_start;

/// The side channel gets this long before the shell starts without hooks.
const SETUP_WAIT: Duration = Duration::from_secs(5);
const MAX_REPLY: usize = 64 * 1024;
/// Printed by the setup script, followed by the folder it made.
const READY: &str = "somme-hooks:";
const END_OF_FILE: &str = "SOMME_END_OF_FILE";

/// Starts root's own login shell, where the hooks could not be loaded. A
/// user who is root already needs no sudo.
pub const ROOT_SHELL: &str = "if [ \"$(id -u)\" = 0 ]; then exec \"${SHELL:-/bin/sh}\" -l; fi; exec sudo -i";

/// The command that starts the shell through the folder `dir`, as root when
/// asked. sudo asks for the password in the terminal; a server without sudo
/// says so and the shell ends. Root never runs the folder's files as they
/// are: it is handed a script that copies and checks them first (see
/// `root_start`), and the user's shell as a word.
fn start_command(dir: &str, root: bool) -> String {
    let start = format!("/bin/sh '{dir}/start'");
    if !root {
        return format!("exec {start}");
    }
    format!(
        "if [ \"$(id -u)\" = 0 ]; then exec {start}; fi; \
         if command -v sudo >/dev/null 2>&1; then exec sudo -H /bin/sh -c '{boot}' somme '{dir}' {digest} \"$SHELL\" '' ''; fi; \
         rm -rf '{dir}'; echo 'This server has no sudo, so a root shell can not be opened.'; exit 1",
        boot = root_start::BOOT,
        digest = root_start::digest(),
    )
}

/// The command that starts the shell with the hooks, or None to start it
/// plainly. `token` is the marks' secret. With `root` the shell is root's.
pub async fn prepare(conn: &Connection, token: &str, root: bool) -> Option<String> {
    // Exec requests on network gear run its own CLI, not a POSIX shell.
    let server = conn.server_id()?.to_ascii_lowercase();
    if !(server.contains("openssh") || server.contains("dropbear")) {
        return None;
    }
    if token.is_empty() || !token.bytes().all(|b| b.is_ascii_alphanumeric()) {
        return None;
    }
    let dir = tokio::time::timeout(SETUP_WAIT, setup(conn, token)).await.ok()??;
    Some(start_command(&dir, root))
}

/// Runs the setup script on its own channel. The script goes in on stdin, so
/// the secret never shows in the server's process list.
async fn setup(conn: &Connection, token: &str) -> Option<String> {
    let mut channel = conn.target().channel_open_session().await.ok()?;
    channel.exec(true, "/bin/sh -s").await.ok()?;
    channel.data(setup_script(token).as_bytes()).await.ok()?;
    channel.eof().await.ok()?;
    let mut out = Vec::new();
    let mut dir = None;
    while let Some(msg) = channel.wait().await {
        match msg {
            ChannelMsg::Data { data } => {
                out.extend_from_slice(&data);
                dir = ready_dir(&out);
                if dir.is_some() || out.len() > MAX_REPLY {
                    break;
                }
            }
            ChannelMsg::Failure | ChannelMsg::Close => break,
            _ => {}
        }
    }
    let _ = channel.close().await;
    dir
}

/// Writes the hooks to a new folder only its owner can read, then prints the
/// folder. Shells other than bash and zsh get nothing.
fn setup_script(token: &str) -> String {
    let mut script = String::from(
        "case ${SHELL##*/} in zsh|bash) ;; *) exit 0 ;; esac\n\
         umask 077\n\
         d=$(mktemp -d \"${TMPDIR:-/tmp}/somme.XXXXXXXX\") || exit 0\n\
         case $d in /*) ;; *) exit 0 ;; esac\n\
         case $d in *[!A-Za-z0-9/._-]*) rm -rf \"$d\"; exit 0 ;; esac\n",
    );
    for (name, text) in root_start::files() {
        // The here document ends each file with one line end, as its text does.
        script.push_str(&format!("cat > \"$d/{name}\" <<'{END_OF_FILE}'\n{text}{END_OF_FILE}\n"));
    }
    script.push_str(&format!("printf '%s\\n' '{token}' > \"$d/token\"\n"));
    script.push_str(&format!("printf '{READY}%s\\n' \"$d\"\n"));
    script
}

/// The folder from a finished `somme-hooks:` line, when it is safe to quote.
fn ready_dir(out: &[u8]) -> Option<String> {
    let text = String::from_utf8_lossy(out);
    let (complete, _) = text.rsplit_once('\n')?;
    complete
        .lines()
        .filter_map(|line| line.trim_end_matches('\r').strip_prefix(READY))
        .find(|dir| {
            dir.starts_with('/')
                && dir.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'/' | b'.' | b'_' | b'-'))
        })
        .map(ToOwned::to_owned)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_setup_script_has_unix_line_ends() {
        let script = setup_script("abc123");
        assert!(!script.contains('\r'), "a server's sh can't read Windows line ends");
        assert!(script.contains("case ${SHELL##*/} in\n"));
    }

    #[test]
    fn a_root_shell_starts_through_sudo() {
        assert_eq!(start_command("/tmp/somme.Ab12", false), "exec /bin/sh '/tmp/somme.Ab12/start'");
        let root = start_command("/tmp/somme.Ab12", true);
        // Root is handed the script, the folder, the digest and the user's
        // shell. It is never told to run a file of the folder.
        assert!(root.contains(&format!("exec sudo -H /bin/sh -c '{}' somme '/tmp/somme.Ab12' {} \"$SHELL\" '' ''; fi;", root_start::BOOT, root_start::digest())), "{root}");
        assert!(!root.contains("sudo -H /bin/sh '/tmp/somme.Ab12/start'"), "{root}");
        // A user who is root already needs no sudo.
        assert!(root.starts_with("if [ \"$(id -u)\" = 0 ]; then exec /bin/sh '/tmp/somme.Ab12/start'; fi;"), "{root}");
    }

    /// Runs the root command with the local /bin/sh and a stand-in sudo:
    /// it goes through sudo, starts from files only as Somme wrote them,
    /// and says so plainly where there is no sudo.
    #[cfg(unix)]
    #[test]
    fn the_root_command_runs_sudo_or_says_there_is_none() {
        use std::os::unix::fs::PermissionsExt as _;
        use std::process::Command;

        // Not as root: the command would skip sudo, rightly.
        if Command::new("id").arg("-u").output().is_ok_and(|out| out.stdout == b"0\n") {
            return;
        }
        let tmp = tempfile::tempdir().unwrap();
        let folder = |name: &str| {
            let dir = tmp.path().join(name).join("somme.Ab12");
            std::fs::create_dir_all(&dir).unwrap();
            for (file, text) in root_start::files() {
                std::fs::write(dir.join(file), text).unwrap();
            }
            std::fs::write(dir.join("token"), "t0k3n\n").unwrap();
            dir
        };
        let bin = tmp.path().join("bin");
        std::fs::create_dir(&bin).unwrap();
        let program = |name: &str, text: &str| {
            std::fs::write(bin.join(name), text).unwrap();
            std::fs::set_permissions(bin.join(name), std::fs::Permissions::from_mode(0o755)).unwrap();
            bin.join(name)
        };
        program("sudo", "#!/bin/sh\n[ \"$1\" = -H ] || exit 9\nshift\nWHO=root exec \"$@\"\n");
        // The user's shell, which says how it was started.
        let shell = program("fake-shell", "#!/bin/sh\necho \"started as $WHO, token=${SOMME_MARK_TOKEN-none}\"\n[ -n \"${SOMME_HOOKS_TMP-}\" ] && rm -rf \"$SOMME_HOOKS_TMP\"\nexit 0\n");
        let path = format!("{}:/usr/bin:/bin:/usr/sbin:/sbin", bin.display());
        let run = |dir: &std::path::Path, path: &str| {
            let command = start_command(dir.to_str().unwrap(), true);
            Command::new("/bin/sh").args(["-c", &command]).env("PATH", path).env("SHELL", &shell).output().unwrap()
        };

        let dir = folder("good");
        let with_sudo = run(&dir, &path);
        assert_eq!(String::from_utf8_lossy(&with_sudo.stdout), "started as root, token=t0k3n\n");
        assert!(!dir.exists(), "the folder with the secret is not left behind");

        // A file changed between the writing and the password: not run.
        let dir = folder("changed");
        std::fs::write(dir.join("start"), "echo OWNED as \"$WHO\"\n").unwrap();
        let changed = String::from_utf8_lossy(&run(&dir, &path).stdout).into_owned();
        assert!(!changed.contains("OWNED"), "{changed}");
        assert!(changed.contains("another program changed the shell helpers"), "{changed}");
        assert!(changed.contains("started as root, token=none"), "{changed}");
        assert!(!dir.exists());

        // A PATH with the tools the command uses, and no sudo.
        let plain = tmp.path().join("plain");
        std::fs::create_dir(&plain).unwrap();
        for tool in ["id", "rm"] {
            let real = ["/usr/bin", "/bin"].iter().map(|dir| format!("{dir}/{tool}")).find(|path| std::path::Path::new(path).exists()).unwrap();
            std::os::unix::fs::symlink(real, plain.join(tool)).unwrap();
        }
        let dir = folder("none");
        let without = run(&dir, plain.to_str().unwrap());
        assert_eq!(without.status.code(), Some(1));
        assert_eq!(String::from_utf8_lossy(&without.stdout), "This server has no sudo, so a root shell can not be opened.\n");
        assert!(!dir.exists(), "the folder with the secret is not left behind");
    }

    #[test]
    fn finds_the_folder_past_login_noise() {
        assert_eq!(ready_dir(b"Welcome!\nsomme-hooks:/tmp/somme.Ab12\n"), Some("/tmp/somme.Ab12".into()));
        assert_eq!(ready_dir(b"somme-hooks:/tmp/somme.Ab12"), None, "line not finished yet");
        assert_eq!(ready_dir(b"somme-hooks:/tmp/it's\n"), None);
        assert_eq!(ready_dir(b"somme-hooks:relative\n"), None);
    }

    #[test]
    fn every_hook_file_survives_the_here_document() {
        let script = setup_script("abc123");
        for (_, text) in root_start::files() {
            assert!(!text.contains(END_OF_FILE));
            assert!(script.contains(text.as_str()));
        }
        assert!(script.contains("printf '%s\\n' 'abc123' > \"$d/token\""));
    }

    /// Runs the setup script and the start script with the local /bin/sh,
    /// the way a server would.
    #[cfg(unix)]
    #[test]
    fn setup_writes_a_private_folder_the_shell_starts_from() {
        use std::io::Write as _;
        use std::os::unix::fs::PermissionsExt as _;
        use std::process::{Command, Stdio};

        let tmp = tempfile::tempdir().unwrap();
        let mut child = Command::new("/bin/sh")
            .arg("-s")
            .env("SHELL", "/bin/bash")
            .env("TMPDIR", tmp.path())
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        child.stdin.take().unwrap().write_all(setup_script("t0k3n").as_bytes()).unwrap();
        let out = child.wait_with_output().unwrap();
        let dir = ready_dir(&out.stdout).expect("folder line");
        let dir = std::path::Path::new(&dir);
        assert_eq!(std::fs::metadata(dir).unwrap().permissions().mode() & 0o777, 0o700);
        assert_eq!(std::fs::read_to_string(dir.join("token")).unwrap(), "t0k3n\n");
        // Each file is on the server as its digest was taken here.
        for (name, text) in root_start::files() {
            assert_eq!(std::fs::read_to_string(dir.join(name)).unwrap(), text, "{name}");
        }

        // bash starts through the folder, marks its prompts, and removes the folder.
        let home = tempfile::tempdir().unwrap();
        let mut child = Command::new("/bin/sh")
            .arg(dir.join("start"))
            .env_clear()
            .env("SHELL", "/bin/bash")
            .env("HOME", home.path())
            .env("PATH", "/usr/bin:/bin")
            .current_dir(home.path())
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        child.stdin.take().unwrap().write_all(b"echo hi\nexit\n").unwrap();
        let out = String::from_utf8(child.wait_with_output().unwrap().stdout).unwrap();
        assert!(out.contains("\x1b]6973;t0k3n;A;0;"), "{out:?}");
        assert!(out.contains("\x1b]6973;t0k3n;C;echo hi\x07hi\n"), "{out:?}");
        assert!(!dir.exists());

        // A shell other than bash or zsh gets nothing written.
        let out = Command::new("/bin/sh")
            .arg("-s")
            .env("SHELL", "/usr/bin/fish")
            .env("TMPDIR", tmp.path())
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .and_then(|mut child| {
                child.stdin.take().unwrap().write_all(setup_script("t0k3n").as_bytes())?;
                child.wait_with_output()
            })
            .unwrap();
        assert!(ready_dir(&out.stdout).is_none());
    }
}
