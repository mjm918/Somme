use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use async_trait::async_trait;
use portable_pty::{ChildKiller, CommandBuilder, MasterPty, PtySize, native_pty_system};
use somme_application::ports::{GatewayError, OutputSink, PtyGateway, ShellOptions, TermSize, Terminal};
use sysinfo::{Pid, ProcessRefreshKind, ProcessesToUpdate, System, UpdateKind};

const READ_BUFFER: usize = 16 * 1024;

fn session_error(err: impl std::fmt::Display) -> GatewayError {
    GatewayError::Session(err.to_string())
}

fn pty_size(size: TermSize) -> PtySize {
    PtySize {
        rows: size.rows,
        cols: size.cols,
        pixel_width: 0,
        pixel_height: 0,
    }
}

#[derive(Debug, Default, Clone, Copy)]
pub struct NativePtyGateway;

struct LocalTerminal {
    master: Mutex<Box<dyn MasterPty + Send>>,
    writer: Mutex<Box<dyn Write + Send>>,
    killer: Mutex<Box<dyn ChildKiller + Send + Sync>>,
    shell: Option<u32>,
    hooks: bool,
}

/// A stand-in for `sudo`, for tests: they can't give a real password.
static TEST_SUDO: Mutex<Option<PathBuf>> = Mutex::new(None);

/// Makes shells with administrator rights start through `program` and not
/// the system's `sudo`. For tests only.
pub fn use_test_sudo(program: Option<PathBuf>) {
    if let Ok(mut sudo) = TEST_SUDO.lock() {
        *sudo = program;
    }
}

/// The system's own `sudo`, by its full path: a program of that name put
/// earlier in PATH must never get the password. Only folders that are
/// root's on every system: `/usr/local/bin` is the user's on many Macs.
#[cfg(unix)]
fn sudo_program() -> PathBuf {
    if let Some(test) = TEST_SUDO.lock().ok().and_then(|sudo| sudo.clone()) {
        return test;
    }
    ["/usr/bin/sudo", "/bin/sudo"]
        .into_iter()
        .map(PathBuf::from)
        .find(|path| path.is_file())
        .unwrap_or_else(|| PathBuf::from("/usr/bin/sudo"))
}

/// Writes what a shell with administrator rights starts from to a new
/// folder only its owner can read: the hooks and the marks' secret. The
/// secret goes in a file, so it never shows in the list of running
/// programs. Root copies and checks the files before it uses them (see
/// `root_start`), and deletes this folder.
#[cfg(unix)]
fn root_start_dir(token: &str) -> std::io::Result<PathBuf> {
    use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
    let dir = std::env::temp_dir().join(format!("somme.{}", &uuid::Uuid::new_v4().simple().to_string()[..12]));
    std::fs::DirBuilder::new().mode(0o700).create(&dir)?;
    let put = |name: &str, text: &str| -> std::io::Result<()> {
        let mut file = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(dir.join(name))?;
        file.write_all(text.as_bytes())
    };
    let written = (|| {
        for (name, text) in crate::root_start::files() {
            put(name, &text)?;
        }
        put("token", &format!("{token}\n"))
    })();
    if let Err(err) = written {
        let _ = std::fs::remove_dir_all(&dir);
        return Err(err);
    }
    Ok(dir)
}

/// The command for a shell with administrator rights: `sudo` asks for the
/// password in the terminal, so Somme never sees it. Root's shell is the
/// user's own kind, with root's own settings (`-H`): the user's settings
/// were not written to run as root. Returns the folder it starts from, to
/// delete when the shell ends, and whether the hooks will load.
///
/// Root is handed a script as a word (see `root_start`), and nothing it
/// runs or trusts is a file of the user's: not the hooks as they lie in
/// the user's folder, not a program from the user's PATH, not a shell
/// from a folder of the user's.
#[cfg(unix)]
fn root_command(options: &ShellOptions<'_>) -> (CommandBuilder, Option<PathBuf>, bool) {
    let shell = shell_command().get_shell();
    let name = shell.rsplit('/').next().unwrap_or_default().to_owned();
    let mut cmd = CommandBuilder::new(sudo_program());
    // Where `sudo` keeps the PATH it was started with, that is root's own.
    cmd.env("PATH", crate::root_start::PATH);
    cmd.arg("-H");
    let hooked = matches!(name.as_str(), "zsh" | "bash");
    // The secret is read back as letters and digits only.
    let token = options.marks.filter(|token| hooked && !token.is_empty() && token.bytes().all(|b| b.is_ascii_alphanumeric()));
    let dir = token.and_then(|token| match root_start_dir(token) {
        Ok(dir) => Some((dir, crate::root_start::digest(token))),
        Err(err) => {
            tracing::warn!(%err, "could not write the shell hooks");
            None
        }
    });
    cmd.arg("/bin/sh");
    cmd.arg("-c");
    cmd.arg(crate::root_start::BOOT);
    cmd.arg("somme");
    match &dir {
        Some((dir, digest)) => {
            cmd.arg(dir);
            cmd.arg(digest);
        }
        // Without the hooks the same script starts a plain shell.
        None => {
            cmd.arg("");
            cmd.arg("");
        }
    }
    cmd.arg(&shell);
    // This computer's message of the day is not shown again.
    cmd.arg("quiet");
    let hooks = dir.is_some();
    (cmd, dir.map(|(dir, _)| dir), hooks)
}

/// The current folder of a process, asked from the OS.
pub(crate) fn process_cwd(pid: u32) -> Option<PathBuf> {
    let pid = Pid::from_u32(pid);
    let mut system = System::new();
    system.refresh_processes_specifics(
        ProcessesToUpdate::Some(&[pid]),
        ProcessRefreshKind::new().with_cwd(UpdateKind::Always),
    );
    system.process(pid)?.cwd().map(Path::to_path_buf)
}

#[async_trait]
impl Terminal for LocalTerminal {
    async fn write(&self, data: &[u8]) -> Result<(), GatewayError> {
        let mut writer = self.writer.lock().map_err(session_error)?;
        writer.write_all(data).map_err(session_error)?;
        writer.flush().map_err(session_error)
    }

    async fn resize(&self, size: TermSize) -> Result<(), GatewayError> {
        self.master
            .lock()
            .map_err(session_error)?
            .resize(pty_size(size))
            .map_err(session_error)
    }

    async fn close(&self) {
        if let Ok(mut killer) = self.killer.lock() {
            let _ = killer.kill();
        }
    }

    fn cwd(&self) -> Option<PathBuf> {
        // The program in front (a sub-shell, an editor) when there is one, else the shell.
        #[cfg(unix)]
        let front = self
            .master
            .lock()
            .ok()?
            .process_group_leader()
            .and_then(|pid| u32::try_from(pid).ok());
        #[cfg(not(unix))]
        let front = None;
        front.and_then(process_cwd).or_else(|| process_cwd(self.shell?))
    }

    fn shell_pid(&self) -> Option<u32> {
        self.shell
    }

    fn has_hooks(&self) -> bool {
        self.hooks
    }
}

const ZSHENV: &str = include_str!("../shell/zsh/zshenv");
const ZSH_HOOKS: &str = include_str!("../shell/zsh/somme.zsh");
const POWERSHELL_HOOKS: &str = include_str!("../shell/powershell/somme.ps1");

/// The hooks as PowerShell's `-EncodedCommand`: UTF-16 in base64. A command,
/// unlike a script file, runs whatever the execution policy says.
fn powershell_command(script: &str) -> String {
    use base64::Engine as _;
    let bytes: Vec<u8> = script.replace("\r\n", "\n").encode_utf16().flat_map(u16::to_le_bytes).collect();
    base64::engine::general_purpose::STANDARD.encode(bytes)
}

/// The shell a terminal runs. On Windows, PowerShell, as Windows Terminal
/// starts: PowerShell 7 when it is installed, else the Windows PowerShell
/// every Windows has. Elsewhere, and if neither is found, the user's shell.
fn shell_command() -> CommandBuilder {
    #[cfg(windows)]
    if let Some(powershell) = powershell() {
        let mut cmd = CommandBuilder::new(powershell);
        cmd.args(["-NoLogo", "-NoExit"]);
        return cmd;
    }
    CommandBuilder::new_default_prog()
}

#[cfg(windows)]
fn powershell() -> Option<PathBuf> {
    let path = std::env::var_os("PATH").unwrap_or_default();
    std::env::split_paths(&path)
        .map(|dir| dir.join("pwsh.exe"))
        .find(|exe| exe.is_file())
        .or_else(|| {
            let exe = PathBuf::from(std::env::var_os("SystemRoot")?).join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
            exe.is_file().then_some(exe)
        })
}

/// The shell a new terminal on this computer runs, as `zsh` or `pwsh`.
pub fn local_shell() -> String {
    shell_name(&shell_command())
}

/// This computer's system, like `macOS 15.2 (aarch64)`.
pub fn local_system() -> String {
    let name = System::long_os_version().or_else(System::name).unwrap_or_else(|| std::env::consts::OS.to_owned());
    format!("{name} ({})", std::env::consts::ARCH)
}

/// The name of the shell `cmd` starts, as `zsh` or `pwsh`.
fn shell_name(cmd: &CommandBuilder) -> String {
    let program = if cmd.is_default_prog() { cmd.get_shell() } else { cmd.get_argv()[0].to_string_lossy().into_owned() };
    // Split by hand: a Windows path, as C:\…\pwsh.exe, is read the same everywhere.
    let file = program.rsplit(['/', '\\']).next().unwrap_or_default().to_ascii_lowercase();
    file.strip_suffix(".exe").unwrap_or(&file).to_owned()
}

fn write_if_changed(path: &Path, text: &str) -> std::io::Result<()> {
    if std::fs::read_to_string(path).is_ok_and(|old| old == text) {
        return Ok(());
    }
    std::fs::write(path, text)
}

/// Writes the zsh hooks to the user's cache folder and returns that folder.
fn zsh_hooks_dir() -> std::io::Result<PathBuf> {
    let dir = dirs::cache_dir()
        .ok_or_else(|| std::io::Error::other("no cache folder"))?
        .join("app.somme.desktop")
        .join("shell")
        .join("zsh");
    std::fs::create_dir_all(&dir)?;
    write_if_changed(&dir.join(".zshenv"), ZSHENV)?;
    write_if_changed(&dir.join("somme.zsh"), ZSH_HOOKS)?;
    Ok(dir)
}

/// Makes zsh load the hooks: zsh reads `.zshenv` from ZDOTDIR first, and ours
/// loads the user's own config before adding the hooks. PowerShell runs them
/// after the user's profile. Other shells start plain. Returns whether the
/// hooks will load.
fn add_shell_hooks(cmd: &mut CommandBuilder, token: &str) -> bool {
    match shell_name(cmd).as_str() {
        "zsh" => {}
        "pwsh" | "powershell" => {
            cmd.env("SOMME_MARK_TOKEN", token);
            cmd.arg("-EncodedCommand");
            cmd.arg(powershell_command(POWERSHELL_HOOKS));
            return true;
        }
        _ => return false,
    }
    let dir = match zsh_hooks_dir() {
        Ok(dir) => dir,
        Err(err) => {
            tracing::warn!(%err, "could not write the shell hooks");
            return false;
        }
    };
    if let Some(user_dir) = std::env::var_os("ZDOTDIR") {
        cmd.env("SOMME_USER_ZDOTDIR", user_dir);
    }
    cmd.env("ZDOTDIR", &dir);
    cmd.env("SOMME_SHELL_HOOKS", &dir);
    // Our .zshenv moves this into a shell variable before anything else runs.
    cmd.env("SOMME_MARK_TOKEN", token);
    true
}

/// Settings that belong to the program that started Somme, not to its
/// terminals. Started from Claude Code, Somme would pass on its session
/// markers, and a `claude` run in Somme would think it was part of that
/// session; Claude Code also points git at its own editor.
fn launcher_settings(names: impl Iterator<Item = std::ffi::OsString>) -> Vec<String> {
    let names: Vec<String> = names.filter_map(|name| name.into_string().ok()).collect();
    if !names.iter().any(|name| name == "CLAUDECODE") {
        return Vec::new();
    }
    names
        .into_iter()
        .filter(|name| {
            name == "CLAUDECODE"
                || name.starts_with("CLAUDE_CODE_")
                || ["CLAUDE_PID", "CLAUDE_EFFORT", "AI_AGENT", "GIT_EDITOR"].contains(&name.as_str())
        })
        .collect()
}

/// The command a new terminal runs, the folder to delete when it ends, and
/// whether the hooks will load when that is known already.
#[cfg(unix)]
fn start_command(options: &ShellOptions<'_>) -> Result<(CommandBuilder, Option<PathBuf>, Option<bool>), GatewayError> {
    if options.admin {
        let (cmd, dir, hooks) = root_command(options);
        return Ok((cmd, dir, Some(hooks)));
    }
    Ok((shell_command(), None, None))
}

/// On Windows a shell with administrator rights is started by a helper
/// that Windows itself asked about (see `admin_win`), never from here. The
/// helper runs only a PowerShell from Windows' own folders: `PATH` lists
/// folders any program of the user's can put a `pwsh.exe` into.
#[cfg(not(unix))]
fn start_command(options: &ShellOptions<'_>) -> Result<(CommandBuilder, Option<PathBuf>, Option<bool>), GatewayError> {
    #[cfg(windows)]
    if options.admin {
        if !somme_elevate::win::is_elevated() {
            return Err(session_error("This program has no administrator rights to give a shell."));
        }
        let powershell = somme_elevate::win::admin_powershell().ok_or_else(|| session_error("PowerShell was not found in Windows' own folders."))?;
        let mut cmd = CommandBuilder::new(powershell);
        cmd.args(["-NoLogo", "-NoExit"]);
        return Ok((cmd, None, None));
    }
    Ok((shell_command(), None, None))
}

/// `Somme --admin-shell <pipe>`: the helper Windows starts with
/// administrator rights, after it asked the user. Runs the shell and passes
/// what is typed and printed to the app over the pipe. Gives the exit code.
pub fn run_admin_helper(args: &[String]) -> i32 {
    #[cfg(windows)]
    {
        let Some(pipe) = args.first() else { return 2 };
        somme_elevate::win::run_helper(pipe, |hello, sink| {
            let options = ShellOptions {
                dir: hello.dir.as_deref().map(Path::new),
                marks: hello.marks.as_deref(),
                admin: true,
            };
            NativePtyGateway.spawn(TermSize { cols: hello.cols.max(2), rows: hello.rows.max(2) }, options, sink)
        })
    }
    #[cfg(not(windows))]
    {
        let _ = args;
        2
    }
}

impl PtyGateway for NativePtyGateway {
    fn spawn(
        &self,
        size: TermSize,
        options: ShellOptions<'_>,
        sink: Arc<dyn OutputSink>,
    ) -> Result<Arc<dyn Terminal>, GatewayError> {
        let pair = native_pty_system()
            .openpty(pty_size(size))
            .map_err(session_error)?;
        let (mut cmd, start_dir, hooks) = start_command(&options)?;
        for name in launcher_settings(std::env::vars_os().map(|(name, _)| name)) {
            cmd.env_remove(name);
        }
        cmd.env("TERM", "xterm-256color");
        cmd.env("COLORTERM", "truecolor");
        let hooks = match hooks {
            Some(hooks) => hooks,
            None => options.marks.is_some_and(|token| add_shell_hooks(&mut cmd, token)),
        };
        let dir = options.dir.filter(|d| d.is_dir()).map(Path::to_path_buf).or_else(dirs::home_dir);
        if let Some(dir) = dir {
            cmd.cwd(dir);
        }
        let mut child = pair.slave.spawn_command(cmd).map_err(session_error)?;
        let shell = child.process_id();
        drop(pair.slave);
        let mut reader = pair.master.try_clone_reader().map_err(session_error)?;
        let writer = pair.master.take_writer().map_err(session_error)?;
        let killer = child.clone_killer();
        std::thread::spawn(move || {
            let mut buf = vec![0u8; READ_BUFFER];
            loop {
                match reader.read(&mut buf) {
                    Ok(0) | Err(_) => break,
                    Ok(n) => sink.data(&buf[..n]),
                }
            }
            let reason = child
                .wait()
                .ok()
                .filter(|status| !status.success())
                .map(|status| format!("shell exited with code {}", status.exit_code()));
            // Still there when the rights were never given.
            if let Some(dir) = start_dir {
                let _ = std::fs::remove_dir_all(dir);
            }
            sink.closed(reason);
        });
        Ok(Arc::new(LocalTerminal {
            master: Mutex::new(pair.master),
            writer: Mutex::new(writer),
            killer: Mutex::new(killer),
            shell,
            hooks,
        }))
    }

    /// Windows gives the rights only to a new program it asked the user
    /// about: Somme starts itself again as that helper, and it runs the shell.
    #[cfg(windows)]
    fn spawn_admin<'a>(&'a self, size: TermSize, options: ShellOptions<'a>, sink: Arc<dyn OutputSink>) -> somme_application::ports::StartingShell<'a> {
        Box::pin(async move {
            let program = std::env::current_exe().map_err(session_error)?;
            let hello = somme_elevate::Hello {
                cols: size.cols,
                rows: size.rows,
                dir: options.dir.map(|dir| dir.to_string_lossy().into_owned()),
                marks: options.marks.map(str::to_owned),
            };
            somme_elevate::win::open(program, hello, sink).await
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn names(list: &[&str]) -> impl Iterator<Item = std::ffi::OsString> {
        list.iter().map(std::ffi::OsString::from).collect::<Vec<_>>().into_iter()
    }

    #[test]
    fn a_claude_code_session_is_not_passed_on() {
        let dropped = launcher_settings(names(&[
            "HOME",
            "CLAUDECODE",
            "CLAUDE_CODE_CHILD_SESSION",
            "CLAUDE_CODE_SESSION_ID",
            "CLAUDE_PID",
            "AI_AGENT",
            "GIT_EDITOR",
            "CLAUDE_CONFIG_DIR",
            "PATH",
        ]));
        assert_eq!(
            dropped,
            ["CLAUDECODE", "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_SESSION_ID", "CLAUDE_PID", "AI_AGENT", "GIT_EDITOR"]
        );
        // Started some other way, the user's own settings all stay.
        assert!(launcher_settings(names(&["HOME", "GIT_EDITOR", "CLAUDE_CODE_USE_BEDROCK"])).is_empty());
    }

    #[test]
    fn powershell_gets_the_hooks_as_one_command() {
        use base64::Engine as _;
        let encoded = powershell_command("a\r\nb ✓\n");
        let bytes = base64::engine::general_purpose::STANDARD.decode(encoded).unwrap();
        let units: Vec<u16> = bytes.chunks(2).map(|pair| u16::from_le_bytes([pair[0], pair[1]])).collect();
        assert_eq!(String::from_utf16(&units).unwrap(), "a\nb ✓\n");
        // Windows' command line holds 32,767 characters.
        assert!(powershell_command(POWERSHELL_HOOKS).len() < 30_000);
        // Windows PowerShell 5.1 knows no `e.
        assert!(POWERSHELL_HOOKS.lines().filter(|line| !line.trim_start().starts_with('#')).all(|line| !line.contains("`e")));
    }

    #[test]
    fn hooks_load_into_zsh_and_powershell_only() {
        let mut pwsh = CommandBuilder::new(r"C:\Program Files\PowerShell\7\pwsh.exe");
        assert!(add_shell_hooks(&mut pwsh, "abc"));
        assert_eq!(pwsh.get_env("SOMME_MARK_TOKEN"), Some(std::ffi::OsStr::new("abc")));
        assert!(pwsh.get_argv().iter().any(|arg| arg == "-EncodedCommand"));
        let mut cmd = CommandBuilder::new("cmd.exe");
        assert!(!add_shell_hooks(&mut cmd, "abc"));
    }

    /// Starts the real PowerShell and runs a command in it, as a Windows
    /// terminal in Somme does.
    #[cfg(windows)]
    #[test]
    fn powershell_marks_each_prompt_and_command() {
        #[derive(Default)]
        struct Seen(Mutex<Vec<u8>>);
        impl OutputSink for Seen {
            fn data(&self, bytes: &[u8]) {
                self.0.lock().unwrap().extend_from_slice(bytes);
            }
            fn closed(&self, _: Option<String>) {}
        }
        let seen = Arc::new(Seen::default());
        let text = || String::from_utf8_lossy(&seen.0.lock().unwrap()).into_owned();
        let runtime = tokio::runtime::Builder::new_current_thread().build().unwrap();
        let dir = std::env::temp_dir();
        let term = NativePtyGateway
            .spawn(TermSize { cols: 120, rows: 30 }, ShellOptions { dir: Some(&dir), marks: Some("abc123"), ..ShellOptions::default() }, seen.clone())
            .unwrap();
        let answered = std::cell::Cell::new(0);
        let wait_for = |what: &str, found: &dyn Fn(&str) -> bool| {
            let end = std::time::Instant::now() + std::time::Duration::from_secs(60);
            while std::time::Instant::now() < end {
                let now = text();
                // The pseudo console asks where the cursor is, and waits for
                // the answer, as Somme's terminal gives it.
                let asked = now.matches("\x1b[6n").count();
                while answered.get() < asked {
                    runtime.block_on(term.write(b"\x1b[1;1R")).unwrap();
                    answered.set(answered.get() + 1);
                }
                if found(&now) {
                    return;
                }
                std::thread::sleep(std::time::Duration::from_millis(100));
            }
            // Exits rather than panics: closing a pseudo console with its
            // shell still running can hang, and the test with it.
            eprintln!("waited 60 s for {what:?} in {:?}", text());
            std::process::exit(101);
        };
        let wait = |what: &str| wait_for(what, &|now| now.contains(what));
        // Then a new prompt after it, all marked.
        let wait_after = |before: &str, what: &str| {
            wait_for(what, &|now| now.find(before).is_some_and(|at| now[at..].contains(what)))
        };
        wait("\x1b]6973;abc123;A;0;");
        // As the command box types it: Ctrl+U drops what was in the line.
        runtime.block_on(term.write(b"stray")).unwrap();
        runtime.block_on(term.write(b"\x15echo somme-hooks-work\r")).unwrap();
        wait("\x1b]6973;abc123;C;echo somme-hooks-work\x07");
        wait_after(";C;echo somme-hooks-work", "\x1b]6973;abc123;A;0;");
        // A failed command gives its exit code.
        runtime.block_on(term.write(b"cmd /c exit 3\r")).unwrap();
        wait_after(";C;cmd /c exit 3", ";A;3;");
        runtime.block_on(term.close());
        eprintln!("PowerShell sent: {:?}", text());
    }
}
