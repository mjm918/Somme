//! Reads and saves files as root with sudo, for files the login user may not
//! touch. Each call runs a small script on its own channel. The script takes
//! the sudo password, when there is one, as its first line of input and hands
//! only that line to sudo, so a wrong password cannot eat the file's bytes.

use std::path::Path;
use std::time::Duration;

use russh::ChannelMsg;
use somme_application::ports::{GatewayError, Progress, RootChange};
use tokio::io::AsyncReadExt as _;
use zeroize::Zeroizing;

use crate::ssh::connect::Connection;
use crate::ssh::{connection_error, exec, session_error};

/// `$1` is the file, and the input is the password line.
const READ: &str = r#"IFS= read -r p
if [ -n "$p" ]; then
  printf '%s\n' "$p" | LC_ALL=C sudo -S -p '' -- cat -- "$1"
else
  LC_ALL=C sudo -n -- cat -- "$1"
fi"#;

/// `$1` is the file. The input is the password line, then the new contents,
/// which wait in a private file while sudo reads the password.
const WRITE: &str = r#"IFS= read -r p
t=$(mktemp "${TMPDIR:-/tmp}/somme.XXXXXXXX") || exit 70
if ! cat > "$t"; then rm -f -- "$t"; exit 70; fi
if [ -n "$p" ]; then
  printf '%s\n' "$p" | LC_ALL=C sudo -S -p '' -- sh -c 'cat -- "$1" > "$2"' sh "$t" "$1"
else
  LC_ALL=C sudo -n -- sh -c 'cat -- "$1" > "$2"' sh "$t" "$1"
fi
s=$?
rm -f -- "$t"
exit $s"#;

/// `folder_of` puts the folder of a path in `$dir`. Not with `dirname` in
/// `$(…)`: that drops line breaks at the end, so for a folder named like that
/// it would name the one beside it. Paths are never read back that way here,
/// or with a dot after them.
const FOLDER_OF: &str = r#"folder_of() {
  dir=${1%/}
  case "$dir" in "") dir=/ ;; */*) dir=${dir%/*}; dir=${dir:-/} ;; *) dir=. ;; esac
}"#;

/// Gives `$1` the owner of the folder it is in, for something new made as
/// root. GNU `stat` first, then the BSD one. Nothing is said when it fails:
/// the file is there, owned by root.
/// `chown -h` changes a link itself, never what it points to.
const OWN_LIKE_FOLDER: &str = r#"folder_of "$1"
o=$(stat -c '%u:%g' -- "$dir" 2>/dev/null || stat -f '%u:%g' -- "$dir" 2>/dev/null) && chown -h -- "$o" "$1" 2>/dev/null
:"#;

/// Refuses a `$1` that is a link. As root, writing or changing modes
/// through a link another user put there would reach any file the link
/// points at, like /etc/shadow.
const NO_LINK: &str = r#"if [ -L "$1" ]; then echo "${1##*/} is a link. Somme does not change what a link points to as root." >&2; exit 74; fi"#;

/// Refuses a `$1` that is there already.
const NOT_THERE: &str = r#"if [ -e "$1" ] || [ -L "$1" ]; then echo "${1##*/} is there already." >&2; exit 73; fi"#;

/// Goes to the folder `$1` is in, and stays there whatever becomes of the
/// path. `$n` is the name in it. `place` then gives something its name in one
/// step: never over what turned up there since, nor through a link. An old
/// busybox on Linux can only look first.
const IN_ITS_FOLDER: &str = r#"case "$1" in /*) ;; *) set -- "$PWD/$1" "$2" ;; esac
case "$2" in /*) ;; *) set -- "$1" "$PWD/$2" ;; esac
n=${1##*/}
folder_of "$1"
cd -P -- "$dir" || exit
place() {
  if mv --help 2>&1 | grep -q -e -T; then mv -nT -- "$1" "$2"
  elif [ "$(uname)" != Linux ]; then mv -nh -- "$1" "$2"
  else [ -e "$2" ] || [ -L "$2" ] || mv -- "$1" "$2"; fi
  s=$?
  [ -e "$1" ] || [ -L "$1" ] || return 0
  if [ -e "$2" ] || [ -L "$2" ]; then echo "$n is there already." >&2; return 73; fi
  [ "$s" -ne 0 ] || s=1
  return "$s"
}"#;

/// Copies `$2` into a new folder only this user can open, and puts it in its
/// place from there: whoever else can write in that folder can't point the
/// copy elsewhere. Links are copied as links. What came of a copy that failed
/// goes again.
const COPY: &str = r#"f=$(pwd -P; echo .)
f=${f%??}
d=$(mktemp -d ./.somme.XXXXXX) || exit
trap 'rm -rf -- "$d"' EXIT
trap 'exit 129' HUP INT TERM
(
  cd -P -- "$d" || exit
  if [ "$(pwd -P)" != "${f%/}/${d#./}" ] || [ ! -O . ] || [ -n "$(ls -A)" ]; then echo "Someone else changed that folder meanwhile." >&2; exit 74; fi
  cp -a -- "$2" new && place new "../$n"
)"#;

/// Whether `$2` and the folder it goes to are on one disk, mounted once: only
/// then does `mv` just change the name. Else it would copy to the name itself,
/// so that goes the way of [`COPY`], and what was moved is taken away last.
const ONE_DISK: &str = r#"disk() {
  a=$(stat -c %d -- "$1" 2>/dev/null || stat -f %d -- "$1" 2>/dev/null) && b=$(df -P -- "$2" 2>/dev/null | sed -n '$s/.*% *//p') && [ -n "$a" ] && [ -n "$b" ] && echo "$a $b"
}
one_disk() { folder_of "$2"; x=$(disk "$2" "$dir") && y=$(disk . .) && [ "$x" = "$y" ]; }
if [ -d "$2" ] && [ ! -L "$2" ]; then
  to=$(pwd -P; echo .)
  from=$(cd -P -- "$2" && pwd -P && echo .) || exit
  case "${to%??}/" in "${from%??}"/*) echo "A folder can't be moved into itself." >&2; exit 74;; esac
fi"#;

/// Remembers which file or folder `$2` is, before it is copied.
const WHICH: &str = r#"which_one() { stat -c %d:%i -- "$1" 2>/dev/null || stat -f %d:%i -- "$1"; }
folder_of "$2"
was=$(cd -P -- "$dir" && which_one "./${2##*/}") || exit"#;

/// Deletes `$2` once it was copied, if it still is the one of [`WHICH`]. The
/// copy may take long, and a link put in its path meanwhile would lead to a
/// thing of the same name elsewhere. It looks and deletes in the one folder
/// it went to, so nothing can come in between.
const TAKE_AWAY: &str = r#"(
  folder_of "$2"
  cd -P -- "$dir" && [ "$(which_one "./${2##*/}")" = "$was" ] && rm -rf -- "./${2##*/}"
) || { echo "$n was copied, but the old one is still there. It changed meanwhile, or can't be deleted." >&2; exit 74; }"#;

/// `$1` is where the file goes. The input is the password line, the file's
/// size on a line, then the file, which waits in a private file while sudo
/// reads the password. A file that did not arrive whole is never copied. A
/// file already there keeps its owner and mode; a new one gets the folder's
/// owner. Only the read, write and run bits are kept: an upload never
/// becomes a setuid program. `install` takes the old file away and makes a new one with that
/// owner and mode, so a link put there between the check and the write is
/// never followed, and nothing is changed by its path afterwards.
/// `$no_link` is [`NO_LINK`], and `$folder_of` is [`FOLDER_OF`].
const UPLOAD: &str = r#"IFS= read -r p
IFS= read -r n
t=$(mktemp "${TMPDIR:-/tmp}/somme.XXXXXXXX") || exit 70
if ! cat > "$t"; then rm -f -- "$t"; exit 70; fi
if [ $(( $(wc -c < "$t") )) -ne "$n" ]; then rm -f -- "$t"; echo "The upload stopped before the end." >&2; exit 71; fi
s='set -- "$2" "$1"; '"$no_link"'
'"$folder_of"'
if [ -d "$1" ]; then echo "${1##*/} is a folder." >&2; exit 74; fi
if [ -e "$1" ]; then
  o=$(stat -c "%u:%g" -- "$1" 2>/dev/null || stat -f "%u:%g" -- "$1" 2>/dev/null)
  m=$(stat -c "%a" -- "$1" 2>/dev/null || stat -f "%Lp" -- "$1" 2>/dev/null)
  m=$(printf "%o" $(( 0$m & 0777 )))
else
  folder_of "$1"
  o=$(stat -c "%u:%g" -- "$dir" 2>/dev/null || stat -f "%u:%g" -- "$dir" 2>/dev/null)
  m=$(printf "%o" $(( 0666 & ~$(umask) )))
fi
if [ -n "$o" ]; then install -o "${o%%:*}" -g "${o##*:}" -m "$m" -- "$2" "$1"; else install -m "$m" -- "$2" "$1"; fi'
if [ -n "$p" ]; then
  printf '%s\n' "$p" | LC_ALL=C sudo -S -p '' -- sh -c "$s" sh "$t" "$1"
else
  LC_ALL=C sudo -n -- sh -c "$s" sh "$t" "$1"
fi
s=$?
rm -f -- "$t"
exit $s"#;

/// `$1` is the file, `$2` how many bytes it gets. They wait in a private file,
/// and take the place of what was there only when all of them came. The file
/// itself stays, with its owner, its mode and whatever links to it.
const WRITE_WHOLE: &str = r#"IFS= read -r p
t=$(mktemp "${TMPDIR:-/tmp}/somme.XXXXXXXX") || exit 70
if ! cat > "$t"; then rm -f -- "$t"; exit 70; fi
if [ $(( $(wc -c < "$t") )) -ne "$2" ]; then rm -f -- "$t"; exit 71; fi
if [ -e "$1" ] && [ ! -w "$1" ]; then rm -f -- "$t"; exit 72; fi
if cat -- "$t" > "$1"; then rm -f -- "$t"; exit 0; fi
rm -f -- "$t"
exit 73"#;

/// The script could not make its temporary file.
const NO_TEMP_FILE: u32 = 70;
const MAX_ERROR: usize = 16 * 1024;

/// A big folder takes its time.
const COPY_TIME: Duration = Duration::from_secs(30 * 60);

#[derive(Default)]
struct Output {
    status: Option<u32>,
    stdout: Vec<u8>,
    stderr: Vec<u8>,
}

pub async fn read(conn: &Connection, path: &str, limit: u64, password: Option<&str>) -> Result<Vec<u8>, GatewayError> {
    let limit = usize::try_from(limit).unwrap_or(usize::MAX);
    let out = run(conn, READ, path, password, &[], limit).await?;
    match out.status {
        Some(0) => Ok(out.stdout),
        _ => Err(failure(&out)),
    }
}

pub async fn write(conn: &Connection, path: &str, data: &[u8], password: Option<&str>) -> Result<(), GatewayError> {
    let out = run(conn, WRITE, path, password, data, 0).await?;
    match out.status {
        Some(0) => Ok(()),
        _ => Err(failure(&out)),
    }
}

/// Writes a file as the login user, all of it or nothing. False when the
/// server can't do it this way: nothing was changed then.
pub async fn write_whole(conn: &Connection, path: &str, data: &[u8]) -> Result<bool, GatewayError> {
    let size = data.len().to_string();
    let out = match run_with(conn, WRITE_WHOLE, &[path, &size], None, Input::Bytes(data), 0).await {
        Ok(out) => out,
        // It takes files only, no commands. One whose connection is gone says
        // so again when it is tried the other way.
        Err(GatewayError::Session(_) | GatewayError::Transfer(_)) => return Ok(false),
        Err(err) => return Err(err),
    };
    match out.status {
        Some(0) => Ok(true),
        None if conn.is_closed() => Err(GatewayError::Connection("the connection was lost".into())),
        Some(71) => Err(GatewayError::Transfer("the connection ended on the way. The file is as it was".into())),
        Some(72) => Err(GatewayError::PermissionDenied),
        Some(73) => Err(GatewayError::Session(
            match String::from_utf8_lossy(&out.stderr).lines().rev().find(|line| !line.trim().is_empty()) {
                Some(line) => line.trim().to_owned(),
                None => "the server could not write it".into(),
            },
        )),
        _ => Ok(false),
    }
}

/// Makes a change as root. See [`RootChange`].
pub async fn change(conn: &Connection, change: RootChange<'_>, password: Option<&str>, progress: Option<Progress>) -> Result<(), GatewayError> {
    let out = match change {
        RootChange::Upload { local, remote } => {
            let script = upload_script();
            run_with(conn, &script, &[remote], password, Input::File(local, progress), 0).await?
        }
        other => {
            let (inner, args) = root_script(other);
            let refs: Vec<&str> = args.iter().map(String::as_str).collect();
            run_with(conn, &as_root(&inner), &refs, password, Input::None, 0).await?
        }
    };
    match out.status {
        Some(0) => Ok(()),
        _ => Err(failure(&out)),
    }
}

/// Makes a copy on the server as the login user. SFTP itself has no way to.
pub async fn copy(conn: &Connection, from: &str, to: &str) -> Result<(), GatewayError> {
    let (inner, args) = root_script(RootChange::Copy { from, to });
    let args: Vec<String> = args.iter().map(|arg| quote(arg)).collect();
    let script = format!("sh -c {} sh {}", quote(&format!("LC_ALL=C; export LC_ALL\n{inner}")), args.join(" "));
    let out = exec::run(conn, &script, COPY_TIME, MAX_ERROR).await?;
    if out.exit_status == Some(0) {
        return Ok(());
    }
    if out.timed_out {
        return Err(GatewayError::Session("the copy took too long".into()));
    }
    let said = String::from_utf8_lossy(&out.stderr);
    Err(match said.lines().rev().find(|line| !line.trim().is_empty()) {
        Some(line) if line.contains("Permission denied") => GatewayError::PermissionDenied,
        Some(line) => GatewayError::Session(line.trim().to_owned()),
        None => GatewayError::Session("the server could not copy it".into()),
    })
}

fn upload_script() -> String {
    format!("no_link={}\nfolder_of={}\n{UPLOAD}", quote(NO_LINK), quote(FOLDER_OF))
}

/// What root runs for a change other than an upload, and its arguments.
fn root_script(change: RootChange<'_>) -> (String, Vec<String>) {
    match change {
        RootChange::Rename { from, to } => (
            format!("set -- \"$2\" \"$1\"\n{NOT_THERE}\n{FOLDER_OF}\n{IN_ITS_FOLDER}\n{ONE_DISK}\nif one_disk \"$1\" \"$2\"; then place \"$2\" \"./$n\"; exit; fi\n{WHICH}\n{COPY} || exit\n{TAKE_AWAY}"),
            vec![from.to_owned(), to.to_owned()],
        ),
        RootChange::Copy { from, to } => (
            format!(
                "set -- \"$2\" \"$1\"\n{NOT_THERE}\ncase \"$1/\" in \"$2\"/*) echo \"A folder can't be copied into itself.\" >&2; exit 74;; esac\n{FOLDER_OF}\n{IN_ITS_FOLDER}\n{COPY}"
            ),
            vec![from.to_owned(), to.to_owned()],
        ),
        RootChange::Remove { path, is_dir } => (if is_dir { r#"rm -rf -- "$1""# } else { r#"rm -f -- "$1""# }.to_owned(), vec![path.to_owned()]),
        RootChange::Mkdir { path } => (format!("mkdir -- \"$1\" || exit\n{FOLDER_OF}\n{OWN_LIKE_FOLDER}"), vec![path.to_owned()]),
        // install makes the file new, never through a link that turns up there.
        RootChange::Create { path } => (
            format!(
                "{NOT_THERE}\n{FOLDER_OF}\nfolder_of \"$1\"\no=$(stat -c '%u:%g' -- \"$dir\" 2>/dev/null || stat -f '%u:%g' -- \"$dir\" 2>/dev/null)\nm=$(printf '%o' $(( 0666 & ~$(umask) )))\nif [ -n \"$o\" ]; then install -o \"${{o%%:*}}\" -g \"${{o##*:}}\" -m \"$m\" -- /dev/null \"$1\"; else install -m \"$m\" -- /dev/null \"$1\"; fi"
            ),
            vec![path.to_owned()],
        ),
        // chmod -R itself leaves links inside the folder alone, on GNU and BSD.
        // Linux has no chmod that refuses to follow a link, so a link swapped
        // in between NO_LINK and chmod would still be followed: only someone
        // who can write in that folder could, in that instant. Acting as the
        // file's owner instead of root would close it, where sudo allows it.
        RootChange::Chmod { path, mode, recursive } => (
            format!("{NO_LINK}\n{}", if recursive { r#"chmod -R -- "$2" "$1""# } else { r#"chmod -- "$2" "$1""# }),
            vec![path.to_owned(), format!("{:o}", mode & 0o7777)],
        ),
        RootChange::Upload { .. } => unreachable!("uploads have a script of their own"),
    }
}

/// A script that reads the password line and runs `inner` as root, with
/// the script's own arguments.
fn as_root(inner: &str) -> String {
    let inner = quote(inner);
    format!(
        r#"IFS= read -r p
if [ -n "$p" ]; then
  printf '%s\n' "$p" | LC_ALL=C sudo -S -p '' -- sh -c {inner} sh "$@"
else
  LC_ALL=C sudo -n -- sh -c {inner} sh "$@"
fi"#
    )
}

/// What follows the password line on a script's input.
enum Input<'a> {
    None,
    Bytes(&'a [u8]),
    /// A file of this computer, sent piece by piece.
    File(&'a Path, Option<Progress>),
}

/// Runs `script` with `path` as `$1`, the password line and `input` on its
/// input. Output past `limit` bytes stops it.
async fn run(
    conn: &Connection,
    script: &str,
    path: &str,
    password: Option<&str>,
    input: &[u8],
    limit: usize,
) -> Result<Output, GatewayError> {
    run_with(conn, script, &[path], password, Input::Bytes(input), limit).await
}

/// Runs `script` with `args` as `$1`, `$2` and on, the password line and
/// `input` on its input. Output past `limit` bytes stops it.
async fn run_with(
    conn: &Connection,
    script: &str,
    args: &[&str],
    password: Option<&str>,
    input: Input<'_>,
    limit: usize,
) -> Result<Output, GatewayError> {
    conn.while_open(run_open(conn, script, args, password, input, limit)).await
}

async fn run_open(
    conn: &Connection,
    script: &str,
    args: &[&str],
    password: Option<&str>,
    input: Input<'_>,
    limit: usize,
) -> Result<Output, GatewayError> {
    let mut channel = conn.target().channel_open_session().await.map_err(connection_error)?;
    channel.exec(true, command_args(script, args)).await.map_err(session_error)?;
    let line = Zeroizing::new(format!("{}\n", password.unwrap_or_default()));
    channel.data(line.as_bytes()).await.map_err(session_error)?;
    match input {
        Input::None => {}
        Input::Bytes(bytes) => {
            if !bytes.is_empty() {
                channel.data(bytes).await.map_err(session_error)?;
            }
        }
        Input::File(local, progress) => {
            let mut file = tokio::fs::File::open(local).await.map_err(|err| GatewayError::Transfer(err.to_string()))?;
            let size = file.metadata().await.map_err(|err| GatewayError::Transfer(err.to_string()))?.len();
            channel.data(format!("{size}\n").as_bytes()).await.map_err(session_error)?;
            let mut buf = vec![0u8; 256 * 1024];
            let mut done = 0u64;
            loop {
                let n = file.read(&mut buf).await.map_err(|err| GatewayError::Transfer(err.to_string()))?;
                if n == 0 {
                    break;
                }
                channel.data(&buf[..n]).await.map_err(session_error)?;
                done += n as u64;
                if progress.as_ref().is_some_and(|tell| !tell(done)) {
                    // The script finds the file short and leaves the one
                    // there as it was.
                    let _ = channel.close().await;
                    return Err(GatewayError::Cancelled);
                }
            }
        }
    }
    channel.eof().await.map_err(session_error)?;
    let mut out = Output::default();
    while let Some(msg) = channel.wait().await {
        match msg {
            ChannelMsg::Data { data } => {
                out.stdout.extend_from_slice(&data);
                if out.stdout.len() > limit {
                    let _ = channel.close().await;
                    return Err(GatewayError::Transfer(format!("the file is over {} MB", limit / (1024 * 1024))));
                }
            }
            ChannelMsg::ExtendedData { data, .. } if out.stderr.len() < MAX_ERROR => out.stderr.extend_from_slice(&data),
            ChannelMsg::ExitStatus { exit_status } => out.status = Some(exit_status),
            ChannelMsg::Failure => return Err(GatewayError::Session("the server would not run the command".into())),
            ChannelMsg::Close => break,
            _ => {}
        }
    }
    Ok(out)
}

/// The command line for the login shell: `script` run by `/bin/sh`, with
/// `path` as `$1`.
#[cfg(test)]
fn command(script: &str, path: &str) -> String {
    command_args(script, &[path])
}

/// The command line for the login shell: `script` run by `/bin/sh`, with
/// `args` as `$1`, `$2` and on.
fn command_args(script: &str, args: &[&str]) -> String {
    let mut line = format!("/bin/sh -c {} sh", quote(script));
    for arg in args {
        line.push(' ');
        line.push_str(&quote(arg));
    }
    line
}

/// `text` in single quotes, for any POSIX shell.
pub(super) fn quote(text: &str) -> String {
    format!("'{}'", text.replace('\'', r"'\''"))
}

/// What went wrong, from sudo's own words. The scripts run sudo in the C
/// locale, so these are always in English.
fn failure(out: &Output) -> GatewayError {
    let text = String::from_utf8_lossy(&out.stderr);
    let has = |needle: &str| text.contains(needle);
    if has("a password is required") {
        return GatewayError::SudoNeedsPassword;
    }
    if has("incorrect password") || has("Sorry, try again") {
        return GatewayError::SudoWrongPassword;
    }
    let reason = if has("not in the sudoers") || has("not allowed to") || has("may not run sudo") {
        "your account may not use sudo on this server".to_owned()
    } else if has("terminal is required") || has("must have a tty") {
        "sudo on this server only runs in a terminal".to_owned()
    } else if out.status == Some(127) {
        "sudo is not installed on this server".to_owned()
    } else if out.status == Some(NO_TEMP_FILE) {
        "could not make a temporary file on the server".to_owned()
    } else {
        match text.lines().rev().find(|line| !line.trim().is_empty()) {
            Some(line) => line.trim().to_owned(),
            None => format!("sudo stopped with code {}", out.status.map_or("unknown".into(), |code| code.to_string())),
        }
    };
    GatewayError::Session(reason)
}

// They run a stand-in sudo with the local /bin/sh.
#[cfg(all(test, unix))]
mod tests {
    use std::io::Write as _;
    use std::os::unix::fs::PermissionsExt as _;
    use std::path::Path;
    use std::process::{Command, Stdio};

    use super::*;

    /// Stands in for sudo: `-n` fails while a password is set, and `-S`
    /// checks one line of input against it.
    const FAKE_SUDO: &str = r#"#!/bin/sh
mode=$1; shift
case $mode in
  -n) if [ -n "$FAKE_SUDO_PASSWORD" ]; then echo "sudo: a password is required" >&2; exit 1; fi ;;
  -S) shift 2
      IFS= read -r given
      if [ "$given" != "$FAKE_SUDO_PASSWORD" ]; then
        echo "Sorry, try again." >&2
        echo "sudo: 1 incorrect password attempt" >&2
        exit 1
      fi ;;
esac
[ "$1" = -- ] && shift
exec "$@"
"#;

    struct Server {
        dir: tempfile::TempDir,
    }

    impl Server {
        fn new() -> Self {
            let dir = tempfile::tempdir().unwrap();
            for sub in ["bin", "tmp"] {
                std::fs::create_dir(dir.path().join(sub)).unwrap();
            }
            let sudo = dir.path().join("bin/sudo");
            std::fs::write(&sudo, FAKE_SUDO).unwrap();
            std::fs::set_permissions(&sudo, std::fs::Permissions::from_mode(0o755)).unwrap();
            Self { dir }
        }

        fn path(&self, name: &str) -> String {
            self.dir.path().join(name).display().to_string()
        }

        /// Runs a script the way the login shell would, with `sudo_password`
        /// as the one sudo wants.
        fn run(&self, script: &str, path: &str, sudo_password: &str, password: Option<&str>, input: &[u8]) -> Output {
            let bin = self.dir.path().join("bin");
            let mut child = Command::new("/bin/sh")
                .arg("-c")
                .arg(command(script, path))
                .env("PATH", format!("{}:/usr/bin:/bin", bin.display()))
                .env("TMPDIR", self.dir.path().join("tmp"))
                .env("FAKE_SUDO_PASSWORD", sudo_password)
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .spawn()
                .unwrap();
            let mut stdin = child.stdin.take().unwrap();
            stdin.write_all(format!("{}\n", password.unwrap_or_default()).as_bytes()).unwrap();
            stdin.write_all(input).unwrap();
            drop(stdin);
            let done = child.wait_with_output().unwrap();
            Output {
                status: done.status.code().and_then(|code| u32::try_from(code).ok()),
                stdout: done.stdout,
                stderr: done.stderr,
            }
        }

        /// Runs a script with several arguments, like [`Server::run`].
        fn run_args(&self, script: &str, args: &[&str], sudo_password: &str, input: &[u8]) -> Output {
            let bin = self.dir.path().join("bin");
            let mut child = Command::new("/bin/sh")
                .arg("-c")
                .arg(command_args(script, args))
                .env("PATH", format!("{}:/usr/bin:/bin", bin.display()))
                .env("TMPDIR", self.dir.path().join("tmp"))
                .env("FAKE_SUDO_PASSWORD", sudo_password)
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .spawn()
                .unwrap();
            let mut stdin = child.stdin.take().unwrap();
            stdin.write_all(input).unwrap();
            drop(stdin);
            let done = child.wait_with_output().unwrap();
            Output {
                status: done.status.code().and_then(|code| u32::try_from(code).ok()),
                stdout: done.stdout,
                stderr: done.stderr,
            }
        }

        /// Makes a root change the way [`change`] sends it, with no sudo password.
        fn change(&self, change: RootChange<'_>) -> Output {
            let (inner, args) = root_script(change);
            let refs: Vec<&str> = args.iter().map(String::as_str).collect();
            self.run_args(&as_root(&inner), &refs, "", b"\n")
        }

        /// Puts a program before the real one of that name.
        fn shim(&self, name: &str, script: &str) {
            let shim = self.dir.path().join("bin").join(name);
            std::fs::write(&shim, script).unwrap();
            std::fs::set_permissions(&shim, std::fs::Permissions::from_mode(0o755)).unwrap();
        }

        fn temp_files(&self) -> usize {
            std::fs::read_dir(self.dir.path().join("tmp")).unwrap().count()
        }
    }

    #[test]
    fn reads_and_writes_when_sudo_needs_no_password() {
        let server = Server::new();
        let file = server.path("it's a file.conf");
        std::fs::write(&file, "old contents that are longer\n").unwrap();
        std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o640)).unwrap();

        let out = server.run(WRITE, &file, "", None, b"new\nlines\n");
        assert_eq!(out.status, Some(0), "{}", String::from_utf8_lossy(&out.stderr));
        assert_eq!(std::fs::read_to_string(&file).unwrap(), "new\nlines\n");
        assert_eq!(std::fs::metadata(&file).unwrap().permissions().mode() & 0o777, 0o640);
        assert_eq!(server.temp_files(), 0);

        let out = server.run(READ, &file, "", None, b"");
        assert_eq!(out.status, Some(0));
        assert_eq!(out.stdout, b"new\nlines\n");
    }

    #[test]
    fn asks_for_the_password_and_keeps_the_file_when_it_is_wrong() {
        let server = Server::new();
        let file = server.path("hosts");
        std::fs::write(&file, "kept\n").unwrap();

        let out = server.run(WRITE, &file, "s3cret", None, b"changed\n");
        assert!(matches!(failure(&out), GatewayError::SudoNeedsPassword));
        let out = server.run(WRITE, &file, "s3cret", Some("guess"), b"s3cret\nchanged\n");
        assert!(matches!(failure(&out), GatewayError::SudoWrongPassword));
        assert_eq!(std::fs::read_to_string(&file).unwrap(), "kept\n");
        assert_eq!(server.temp_files(), 0);

        // The contents start with what looks like a password line, and still arrive whole.
        let out = server.run(WRITE, &file, "s3cret", Some("s3cret"), b"s3cret\nchanged\n");
        assert_eq!(out.status, Some(0), "{}", String::from_utf8_lossy(&out.stderr));
        assert_eq!(std::fs::read_to_string(&file).unwrap(), "s3cret\nchanged\n");
        let out = server.run(READ, &file, "s3cret", Some("s3cret"), b"");
        assert_eq!(out.stdout, b"s3cret\nchanged\n");
        assert_eq!(server.temp_files(), 0);
    }

    #[test]
    fn explains_other_failures() {
        let server = Server::new();
        let missing = server.path("missing/file");
        let out = server.run(WRITE, &missing, "", None, b"x");
        let GatewayError::Session(reason) = failure(&out) else { panic!("expected a reason") };
        assert!(reason.contains("missing/file"), "{reason}");
        assert!(!Path::new(&missing).exists());

        let not_allowed = Output {
            status: Some(1),
            stderr: b"user is not in the sudoers file.  This incident will be reported.\n".to_vec(),
            ..Output::default()
        };
        assert!(matches!(failure(&not_allowed), GatewayError::Session(reason) if reason.contains("may not use sudo")));
    }

    #[test]
    fn root_changes_make_rename_and_remove() {
        let server = Server::new();
        let dir = server.path("site");
        let ok = |out: Output| assert_eq!(out.status, Some(0), "{}", String::from_utf8_lossy(&out.stderr));
        ok(server.change(RootChange::Mkdir { path: &dir }));
        assert!(Path::new(&dir).is_dir());

        let file = format!("{dir}/it's new.txt");
        ok(server.change(RootChange::Create { path: &file }));
        assert_eq!(std::fs::read(&file).unwrap(), b"");
        // A name that is taken is refused, and the file stays.
        std::fs::write(&file, "kept").unwrap();
        let out = server.change(RootChange::Create { path: &file });
        assert!(matches!(failure(&out), GatewayError::Session(reason) if reason.contains("is there already")), "{}", String::from_utf8_lossy(&out.stderr));
        assert_eq!(std::fs::read_to_string(&file).unwrap(), "kept");

        let other = format!("{dir}/other.txt");
        std::fs::write(&other, "other").unwrap();
        let out = server.change(RootChange::Rename { from: &file, to: &other });
        assert!(matches!(failure(&out), GatewayError::Session(reason) if reason.contains("other.txt is there already")));
        assert_eq!(std::fs::read_to_string(&other).unwrap(), "other");
        let moved = format!("{dir}/moved.txt");
        ok(server.change(RootChange::Rename { from: &file, to: &moved }));
        assert_eq!(std::fs::read_to_string(&moved).unwrap(), "kept");

        // A copy keeps the mode, refuses a name that is taken, and never goes into itself.
        std::fs::set_permissions(&moved, std::fs::Permissions::from_mode(0o640)).unwrap();
        let twin = format!("{dir}/it's twin.txt");
        ok(server.change(RootChange::Copy { from: &moved, to: &twin }));
        assert_eq!(std::fs::read_to_string(&twin).unwrap(), "kept");
        assert_eq!(std::fs::metadata(&twin).unwrap().permissions().mode() & 0o777, 0o640);
        let out = server.change(RootChange::Copy { from: &moved, to: &other });
        assert!(matches!(failure(&out), GatewayError::Session(reason) if reason.contains("other.txt is there already")));
        assert_eq!(std::fs::read_to_string(&other).unwrap(), "other");
        let out = server.change(RootChange::Copy { from: &dir, to: &format!("{dir}/inside") });
        assert!(matches!(failure(&out), GatewayError::Session(reason) if reason.contains("into itself")));
        assert!(!Path::new(&format!("{dir}/inside")).exists());
        let whole = server.path("site copy");
        ok(server.change(RootChange::Copy { from: &dir, to: &whole }));
        assert_eq!(std::fs::read_to_string(format!("{whole}/moved.txt")).unwrap(), "kept");
        ok(server.change(RootChange::Remove { path: &whole, is_dir: true }));
        std::fs::remove_file(&twin).unwrap();
        let missing = server.change(RootChange::Copy { from: &twin, to: &whole });
        assert_ne!(missing.status, Some(0));
        assert!(!Path::new(&whole).exists());

        ok(server.change(RootChange::Chmod { path: &dir, mode: 0o750, recursive: true }));
        assert_eq!(std::fs::metadata(&dir).unwrap().permissions().mode() & 0o777, 0o750);
        assert_eq!(std::fs::metadata(&moved).unwrap().permissions().mode() & 0o777, 0o750);
        ok(server.change(RootChange::Chmod { path: &moved, mode: 0o644, recursive: false }));
        assert_eq!(std::fs::metadata(&moved).unwrap().permissions().mode() & 0o777, 0o644);

        // Links: never created through, and their target's mode never changed.
        let secret = server.path("secret");
        std::fs::write(&secret, "root only").unwrap();
        std::fs::set_permissions(&secret, std::fs::Permissions::from_mode(0o600)).unwrap();
        let link = format!("{dir}/link");
        std::os::unix::fs::symlink(&secret, &link).unwrap();
        let out = server.change(RootChange::Chmod { path: &link, mode: 0o777, recursive: false });
        assert_eq!(out.status, Some(74));
        assert_eq!(std::fs::metadata(&secret).unwrap().permissions().mode() & 0o777, 0o600);
        let dangling = format!("{dir}/dangling");
        std::os::unix::fs::symlink(server.path("made-by-root"), &dangling).unwrap();
        let out = server.change(RootChange::Create { path: &dangling });
        assert!(matches!(failure(&out), GatewayError::Session(reason) if reason.contains("is there already")));
        assert!(!Path::new(&server.path("made-by-root")).exists());
        std::fs::remove_file(&link).unwrap();
        std::fs::remove_file(&dangling).unwrap();

        ok(server.change(RootChange::Remove { path: &other, is_dir: false }));
        assert!(!Path::new(&other).exists());
        ok(server.change(RootChange::Remove { path: &dir, is_dir: true }));
        assert!(!Path::new(&dir).exists());
    }

    #[test]
    fn a_link_put_there_meanwhile_leads_no_copy_or_move_astray() {
        let names = |dir: &str| {
            let mut names: Vec<_> = std::fs::read_dir(dir).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
            names.sort();
            names
        };
        // What moves to another disk is copied there: `stat` says it is one.
        for (program, copies, far) in [("cp", true, false), ("mv", true, false), ("mv", false, false), ("cp", false, true), ("mv", false, true)] {
            let server = Server::new();
            let (shared, private) = (server.path("shared"), server.path("private"));
            std::fs::create_dir(&shared).unwrap();
            std::fs::create_dir(&private).unwrap();
            let (from, to) = (server.path("page"), format!("{shared}/page"));
            std::fs::write(&from, "mine").unwrap();
            // Someone who may write there is quick: the name is looked for,
            // nothing is there, and then a link to a folder of root's is.
            let real = if Path::new(&format!("/bin/{program}")).exists() { "/bin" } else { "/usr/bin" };
            server.shim(program, &format!("#!/bin/sh\n[ \"$1\" = --help ] || ln -s {} {} 2>/dev/null\nexec {real}/{program} \"$@\"\n", quote(&private), quote(&to)));
            if far {
                server.shim("stat", "#!/bin/sh\n[ \"$2\" = %d ] && echo $$ && exit\nexec /usr/bin/stat \"$@\"\n");
            }
            let change = if copies { RootChange::Copy { from: &from, to: &to } } else { RootChange::Rename { from: &from, to: &to } };
            let out = server.change(change);
            assert!(matches!(failure(&out), GatewayError::Session(reason) if reason.contains("page is there already")), "{program}: {}", String::from_utf8_lossy(&out.stderr));
            assert!(names(&private).is_empty(), "{program}");
            assert_eq!(std::fs::read_to_string(&from).unwrap(), "mine");
            assert_eq!(names(&shared), ["page"], "nothing of the copy is left");
        }

        // With nobody in the way it arrives there, and is gone here.
        let server = Server::new();
        server.shim("stat", "#!/bin/sh\n[ \"$2\" = %d ] && echo $$ && exit\nexec /usr/bin/stat \"$@\"\n");
        let (from, to) = (server.path("site"), server.path("moved site"));
        std::fs::create_dir(&from).unwrap();
        std::fs::write(format!("{from}/page"), "mine").unwrap();
        let out = server.change(RootChange::Rename { from: &from, to: &to });
        assert_eq!(out.status, Some(0), "{}", String::from_utf8_lossy(&out.stderr));
        assert_eq!(std::fs::read_to_string(format!("{to}/page")).unwrap(), "mine");
        assert!(!Path::new(&from).exists());
        let out = server.change(RootChange::Rename { from: &to, to: &format!("{to}/inside") });
        assert!(matches!(failure(&out), GatewayError::Session(reason) if reason.contains("into itself")));
        assert_eq!(names(&to), ["page"]);

        // Its old folder is swapped for a link during the copy: what has the
        // same name behind that link stays.
        let server = Server::new();
        server.shim("stat", "#!/bin/sh\n[ \"$2\" = %d ] && echo $$ && exit\nexec /usr/bin/stat \"$@\"\n");
        let (site, private) = (server.path("site"), server.path("private"));
        for (dir, text) in [(&site, "mine"), (&private, "root's")] {
            std::fs::create_dir(dir).unwrap();
            std::fs::write(format!("{dir}/page"), text).unwrap();
        }
        let gone = server.path("gone");
        server.shim("cp", &format!("#!/bin/sh\n/bin/cp \"$@\" && mv {0} {1} && ln -s {2} {0}\n", quote(&site), quote(&gone), quote(&private)));
        let to = server.path("moved page");
        let out = server.change(RootChange::Rename { from: &format!("{site}/page"), to: &to });
        assert!(matches!(failure(&out), GatewayError::Session(reason) if reason.contains("the old one is still there")), "{}", String::from_utf8_lossy(&out.stderr));
        assert_eq!(std::fs::read_to_string(format!("{private}/page")).unwrap(), "root's");
        assert_eq!(std::fs::read_to_string(&to).unwrap(), "mine");

        // The folder it copies into is swapped for a link: it does not go in.
        let server = Server::new();
        let (shared, private) = (server.path("shared"), server.path("private"));
        std::fs::create_dir(&shared).unwrap();
        std::fs::create_dir(&private).unwrap();
        let from = server.path("page");
        std::fs::write(&from, "mine").unwrap();
        server.shim("mktemp", &format!("#!/bin/sh\nln -s {} ./.somme.swapped && echo ./.somme.swapped\n", quote(&private)));
        let out = server.change(RootChange::Copy { from: &from, to: &format!("{shared}/page") });
        assert_eq!(out.status, Some(74), "{}", String::from_utf8_lossy(&out.stderr));
        assert!(names(&private).is_empty() && names(&shared).is_empty());
    }

    #[test]
    fn a_line_break_at_the_end_of_a_folders_name_is_a_part_of_it() {
        // Beside it is a link with the name it has without the line break.
        for far in [false, true] {
            let server = Server::new();
            if far {
                server.shim("stat", "#!/bin/sh\n[ \"$2\" = %d ] && echo $$ && exit\nexec /usr/bin/stat \"$@\"\n");
            }
            let private = server.path("private");
            std::fs::create_dir(&private).unwrap();
            std::fs::write(format!("{private}/page"), "root's").unwrap();
            for name in ["site", "other"] {
                std::fs::create_dir(server.path(&format!("{name}\n"))).unwrap();
                std::os::unix::fs::symlink(&private, server.path(name)).unwrap();
            }
            let (from, to) = (server.path("site\n/page"), server.path("other\n/moved"));
            std::fs::write(&from, "mine").unwrap();
            for change in [RootChange::Rename { from: &from, to: &to }, RootChange::Copy { from: &to, to: &from }] {
                let out = server.change(change);
                assert_eq!(out.status, Some(0), "{}", String::from_utf8_lossy(&out.stderr));
            }
            assert_eq!(std::fs::read_to_string(&from).unwrap(), "mine");
            assert_eq!(std::fs::read_to_string(&to).unwrap(), "mine");
            assert_eq!(std::fs::read_to_string(format!("{private}/page")).unwrap(), "root's");
            assert_eq!(std::fs::read_dir(&private).unwrap().count(), 1);
            // Into itself is still told, with that name too.
            let whole = server.path("site\n");
            let out = server.change(RootChange::Rename { from: &whole, to: &format!("{whole}/inside") });
            assert!(matches!(failure(&out), GatewayError::Session(reason) if reason.contains("into itself")), "{}", String::from_utf8_lossy(&out.stderr));
            assert!(Path::new(&from).exists());
        }
    }

    #[test]
    fn root_upload_replaces_whole_files_only() {
        let server = Server::new();
        let target = server.path("index.html");
        std::fs::write(&target, "old").unwrap();
        std::fs::set_permissions(&target, std::fs::Permissions::from_mode(0o640)).unwrap();
        let script = upload_script();

        // The input is the password line, the size, then the file.
        let out = server.run_args(&script, &[&target], "", b"\n9\nnew file\n");
        assert_eq!(out.status, Some(0), "{}", String::from_utf8_lossy(&out.stderr));
        assert_eq!(std::fs::read_to_string(&target).unwrap(), "new file\n");
        // A file that was there keeps its mode.
        assert_eq!(std::fs::metadata(&target).unwrap().permissions().mode() & 0o777, 0o640);
        assert_eq!(server.temp_files(), 0);

        // A setuid file loses that bit when it is replaced.
        std::fs::set_permissions(&target, std::fs::Permissions::from_mode(0o4755)).unwrap();
        let out = server.run_args(&script, &[&target], "", b"\n2\nok");
        assert_eq!(out.status, Some(0), "{}", String::from_utf8_lossy(&out.stderr));
        assert_eq!(std::fs::metadata(&target).unwrap().permissions().mode() & 0o7777, 0o755);
        std::fs::write(&target, "new file\n").unwrap();

        // One that stopped part way leaves the file as it was.
        let out = server.run_args(&script, &[&target], "", b"\n100\nhalf");
        assert_eq!(out.status, Some(71));
        assert!(matches!(failure(&out), GatewayError::Session(reason) if reason.contains("stopped before the end")));
        assert_eq!(std::fs::read_to_string(&target).unwrap(), "new file\n");
        assert_eq!(server.temp_files(), 0);

        // A link put where the file goes is refused, and what it points at stays.
        let secret = server.path("secret");
        std::fs::write(&secret, "root only").unwrap();
        let link = server.path("link.html");
        std::os::unix::fs::symlink(&secret, &link).unwrap();
        let out = server.run_args(&script, &[&link], "", b"\n4\nevil");
        assert_eq!(out.status, Some(74), "{}", String::from_utf8_lossy(&out.stderr));
        assert!(matches!(failure(&out), GatewayError::Session(reason) if reason.contains("is a link")));
        assert_eq!(std::fs::read_to_string(&secret).unwrap(), "root only");
        assert_eq!(server.temp_files(), 0);

        // A new file arrives too.
        let fresh = server.path("fresh.txt");
        let out = server.run_args(&script, &[&fresh], "", b"\n2\nhi");
        assert_eq!(out.status, Some(0), "{}", String::from_utf8_lossy(&out.stderr));
        assert_eq!(std::fs::read_to_string(&fresh).unwrap(), "hi");
    }
}
