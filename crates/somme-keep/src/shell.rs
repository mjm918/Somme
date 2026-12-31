//! The user's shell on a server, as `sshd` would start it, with Somme's hooks.

use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use async_trait::async_trait;
use portable_pty::{ChildKiller, CommandBuilder, MasterPty, PtySize, native_pty_system};
use somme_application::ports::{GatewayError, OutputSink, TermSize, Terminal};
use somme_keep::hooks;
use somme_keep::wire::Spawn;

struct Shell {
    master: Mutex<Box<dyn MasterPty + Send>>,
    writer: Mutex<Box<dyn Write + Send>>,
    killer: Mutex<Box<dyn ChildKiller + Send + Sync>>,
    pid: Option<u32>,
    hooks: bool,
}

fn failed(err: impl std::fmt::Display) -> GatewayError {
    GatewayError::Session(err.to_string())
}

fn pty_size(size: TermSize) -> PtySize {
    PtySize { rows: size.rows, cols: size.cols, pixel_width: 0, pixel_height: 0 }
}

/// Settings of the login that asked which are not the shell's.
const NOT_KEPT: [&str; 2] = ["SSH_ORIGINAL_COMMAND", "SHLVL"];

pub fn start(ask: &Spawn, sink: Arc<dyn OutputSink>) -> Result<Arc<dyn Terminal>, GatewayError> {
    let pair = native_pty_system().openpty(pty_size(ask.size.into())).map_err(failed)?;
    let vars = ask.vars.clone().unwrap_or_default();
    let var = |name: &str| vars.iter().find(|(known, _)| known == name).map(|(_, value)| value.as_str()).filter(|value| !value.is_empty());
    // The marks' secret is read back as letters and digits only.
    let token = ask.marks.as_deref().filter(|token| !token.is_empty() && token.bytes().all(|byte| byte.is_ascii_alphanumeric()));
    let start = token.filter(|_| var("SHELL").is_some_and(hooks::fits)).and_then(|token| hooks_dir(token).ok());
    let mut cmd = match &start {
        Some(dir) => {
            let mut cmd = CommandBuilder::new("/bin/sh");
            cmd.arg(dir.join("start"));
            cmd
        }
        // The user's own, as a login shell.
        None => CommandBuilder::new_default_prog(),
    };
    cmd.env_clear();
    for (name, value) in &vars {
        if !NOT_KEPT.contains(&name.as_str()) {
            cmd.env(name, value);
        }
    }
    cmd.env("TERM", "xterm-256color");
    cmd.env("COLORTERM", "truecolor");
    let home = var("HOME").map(PathBuf::from);
    if let Some(dir) = ask.dir.as_deref().map(PathBuf::from).filter(|dir| dir.is_dir()).or(home).filter(|dir| dir.is_dir()) {
        cmd.cwd(dir);
    }
    let mut child = pair.slave.spawn_command(cmd).map_err(failed)?;
    let pid = child.process_id();
    drop(pair.slave);
    let mut reader = pair.master.try_clone_reader().map_err(failed)?;
    let writer = pair.master.take_writer().map_err(failed)?;
    let killer = child.clone_killer();
    let hooks = start.is_some();
    std::thread::spawn(move || {
        let mut piece = vec![0; 16 * 1024];
        while let Ok(read @ 1..) = reader.read(&mut piece) {
            sink.data(&piece[..read]);
        }
        let status = child.wait().ok().filter(|status| !status.success());
        // The hooks take it away themselves once they are loaded.
        if let Some(dir) = start {
            let _ = std::fs::remove_dir_all(dir);
        }
        sink.closed(status.map(|status| format!("exited with code {}", status.exit_code())));
    });
    Ok(Arc::new(Shell {
        master: Mutex::new(pair.master),
        writer: Mutex::new(writer),
        killer: Mutex::new(killer),
        pid,
        hooks,
    }))
}

/// Writes the hooks and the marks' secret to a new folder only this user can
/// read.
fn hooks_dir(token: &str) -> io::Result<PathBuf> {
    use std::os::unix::fs::{DirBuilderExt as _, OpenOptionsExt as _};
    let dir = std::env::temp_dir().join(format!("somme.{}", &uuid::Uuid::new_v4().simple().to_string()[..12]));
    std::fs::DirBuilder::new().mode(0o700).create(&dir)?;
    let put = |name: &str, text: &str| {
        let mut file = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(dir.join(name))?;
        file.write_all(text.as_bytes())
    };
    let written = hooks::files().iter().try_for_each(|(name, text)| put(name, text)).and_then(|()| put("token", &format!("{token}\n")));
    if let Err(err) = written {
        let _ = std::fs::remove_dir_all(&dir);
        return Err(err);
    }
    Ok(dir)
}

#[async_trait]
impl Terminal for Shell {
    async fn write(&self, data: &[u8]) -> Result<(), GatewayError> {
        let mut writer = self.writer.lock().map_err(failed)?;
        writer.write_all(data).and_then(|()| writer.flush()).map_err(failed)
    }

    async fn resize(&self, size: TermSize) -> Result<(), GatewayError> {
        self.master.lock().map_err(failed)?.resize(pty_size(size)).map_err(failed)
    }

    async fn close(&self) {
        if let Ok(mut killer) = self.killer.lock() {
            let _ = killer.kill();
        }
    }

    fn shell_pid(&self) -> Option<u32> {
        self.pid
    }

    fn has_hooks(&self) -> bool {
        self.hooks
    }
}

/// Whether this shell is the only program of its terminal: no command in
/// front, none in the background. Where that can't be told it counts as busy.
pub fn is_idle(shell: u32) -> bool {
    let Ok(all) = std::fs::read_dir(Path::new("/proc")) else { return false };
    let mut found = false;
    for entry in all.flatten() {
        let Some(pid) = entry.file_name().to_str().and_then(|name| name.parse::<u32>().ok()) else { continue };
        let Ok(stat) = std::fs::read_to_string(entry.path().join("stat")) else { continue };
        // After the name, which is in brackets and may hold spaces: the state,
        // the parent, the group, the session.
        let session = stat.rsplit_once(')').and_then(|(_, rest)| rest.split_whitespace().nth(3)?.parse::<u32>().ok());
        if session == Some(shell) {
            if pid != shell {
                return false;
            }
            found = true;
        }
    }
    found
}
