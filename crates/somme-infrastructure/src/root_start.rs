//! Starting a shell as root through `sudo`, with Somme's hooks.
//!
//! The hooks are files in a folder of the user's. Between the moment Somme
//! writes them and the moment the password is typed, any program of that
//! user could change them, and root would run the change. So root runs
//! none of them as they are. It is handed `BOOT` as one argument, which
//! nothing can change once `sudo` has started. `BOOT` copies the files to a
//! folder only root can write to, checks the copies against a digest that
//! came with it, and starts the shell from the copies. Anything else
//! starts a plain shell, and says so when the files were changed.

use sha2::{Digest as _, Sha256};

const ZSHENV: &str = include_str!("../shell/zsh/zshenv");
const ZSH_HOOKS: &str = include_str!("../shell/zsh/somme.zsh");
const BASH_HOOKS: &str = include_str!("../shell/bash/somme.bash");
const START: &str = include_str!("../shell/remote.sh");

/// A file as it is written: Unix line ends, even built on Windows where
/// `sh` would read `in\r` for `in`, and one line end at the end.
fn text(raw: &str) -> String {
    format!("{}\n", raw.replace("\r\n", "\n").trim_end())
}

/// The files a shell starts from, by name, in the order of the digest.
pub(crate) fn files() -> [(&'static str, String); 4] {
    [(".zshenv", text(ZSHENV)), ("somme.zsh", text(ZSH_HOOKS)), ("somme.bash", text(BASH_HOOKS)), ("start", text(START))]
}

/// SHA-256 of the files one after another and then the marks' secret on a
/// line, as `sha256sum` prints it. The secret is part of it, so root takes
/// only the one Somme wrote: a `token` swapped for a link to a file only
/// root can read would otherwise be read out as the secret.
pub(crate) fn digest(token: &str) -> String {
    let mut all = Sha256::new();
    for (_, text) in files() {
        all.update(text.as_bytes());
    }
    all.update(format!("{token}\n").as_bytes());
    all.finalize().iter().map(|byte| format!("{byte:02x}")).collect()
}

/// Where root looks for programs while it starts the shell, and what the
/// shell starts with: the system's own folders, which only root can
/// change. A Mac's `sudo` hands root the user's PATH, and Homebrew's
/// folders in it can be changed by any program of the user's.
pub(crate) const PATH: &str = "/usr/bin:/bin:/usr/sbin:/sbin";

/// What root's `sh` runs: `sudo -H /bin/sh -c BOOT somme <folder> <digest>
/// <shell> <quiet>`. With no folder it starts a plain shell.
///
/// - PATH is set first, before any program is looked up.
/// - The shell comes as an argument, and is taken only from the system's
///   own folders. One from elsewhere could be swapped, so root gets the
///   system's shell then, and a line says so.
/// - What would make a shell run a file at its start is unset.
/// - The folder is the user's, with the files and the marks' secret.
/// - Root's own folder is in /tmp, where only root can rename what is its.
/// - The secret is read from root's copy, after the digest said it is the
///   one Somme wrote, and as letters and digits, never run.
pub(crate) const BOOT: &str = r#"PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
unset ENV BASH_ENV ZDOTDIR CDPATH
umask 077
u=$1 want=$2 s=$3
ok= t= have= d=
case $s in
  /bin/*/*|/usr/bin/*/*|/sbin/*/*|/usr/sbin/*/*) s= ;;
  /bin/?*|/usr/bin/?*|/sbin/?*|/usr/sbin/?*) ;;
  *) s= ;;
esac
if [ -z "$s" ] || [ ! -f "$s" ] || [ ! -x "$s" ]; then
  list="/bin/bash /bin/zsh /bin/sh"
  [ "$(uname 2>/dev/null)" = Darwin ] && list="/bin/zsh /bin/bash /bin/sh"
  for s in $list; do
    [ -x "$s" ] && break
  done
  echo "Somme: your shell is outside the system folders, so root gets $s."
fi
SHELL=$s
export SHELL
[ "${#want}" -eq 64 ] || want=none
if [ -d "$u" ]; then
  d=$(mktemp -d /tmp/somme.XXXXXXXXXX 2>/dev/null) || d=
  case $d in /tmp/somme.*) ;; *) d= ;; esac
fi
if [ -n "$d" ]; then
  for f in .zshenv somme.zsh somme.bash start token; do
    head -c 65536 "$u/$f" > "$d/$f" 2>/dev/null
  done
  have=$(cat "$d/.zshenv" "$d/somme.zsh" "$d/somme.bash" "$d/start" "$d/token" 2>/dev/null | { sha256sum 2>/dev/null || shasum -a 256 2>/dev/null || sha256 2>/dev/null || openssl dgst -sha256 2>/dev/null; })
  case $have in *"$want"*) ok=1 ;; esac
  if [ -n "$ok" ]; then
    IFS= read -r t < "$d/token" 2>/dev/null
    case $t in ""|*[!A-Za-z0-9]*) ok= have= ;; esac
  fi
fi
case $u in /*/somme.*) rm -rf -- "$u" ;; esac
if [ -z "$ok" ]; then
  [ -n "$d" ] && rm -rf -- "$d"
  [ -n "$have" ] && echo "Somme: another program changed the shell helpers, so a plain shell starts."
  exec "$SHELL" -l
fi
printf "%s\n" "$t" > "$d/token"
printf "%s\n" "$SHELL" > "$d/shell"
[ -n "$4" ] && : > "$d/quiet"
exec /bin/sh "$d/start"
"#;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_script_can_be_quoted_and_names_every_file() {
        // It is put between single quotes on a server's command line.
        assert!(!BOOT.contains('\''), "a single quote would end the quoting");
        assert!(!BOOT.contains('\r'));
        // No program is looked up before PATH is root's own.
        assert!(BOOT.starts_with(&format!("PATH={PATH}\nexport PATH\nunset ENV BASH_ENV ZDOTDIR CDPATH\n")));
        for (name, text) in files() {
            assert!(BOOT.contains(name), "{name}");
            assert!(text.ends_with('\n') && !text.ends_with("\n\n") && !text.contains('\r'));
            assert!(text.len() < 65536, "{name} is cut short when it is copied");
        }
        let digest = digest("t0k3n");
        assert_eq!(digest.len(), 64);
        assert!(digest.bytes().all(|b| b.is_ascii_hexdigit()));
        assert_ne!(digest, super::digest("t0k3m"), "the secret is part of it");
    }

    /// Runs the script with the local /bin/sh as the same user, the way
    /// root would. The shell it starts reads one line that says how it was
    /// started. The hooks start when the files are as Somme wrote them and
    /// never when one was changed after, and nothing of the user's runs:
    /// not a program from their PATH, not a shell from their folders.
    #[cfg(unix)]
    #[test]
    fn changed_files_are_never_run() {
        use std::io::Write as _;
        use std::os::unix::fs::PermissionsExt as _;
        use std::process::{Command, Stdio};

        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        std::fs::create_dir(&home).unwrap();
        // Programs of the user's, first in the PATH the script is started
        // with, under every name it uses. Each would leave a file behind.
        let planted = tmp.path().join("planted");
        std::fs::create_dir(&planted).unwrap();
        let ran = tmp.path().join("planted-ran");
        for name in ["mktemp", "head", "cat", "rm", "uname", "sha256sum", "shasum", "sha256", "openssl", "sh", "zsh", "bash"] {
            std::fs::write(planted.join(name), format!("#!/bin/sh\necho {name} >> '{}'\n", ran.display())).unwrap();
            std::fs::set_permissions(planted.join(name), std::fs::Permissions::from_mode(0o755)).unwrap();
        }
        // A shell in a folder of the user's.
        let own_shell = tmp.path().join("fake-shell");
        std::fs::write(&own_shell, "#!/bin/sh\necho OWN-SHELL-RAN\n").unwrap();
        std::fs::set_permissions(&own_shell, std::fs::Permissions::from_mode(0o755)).unwrap();
        let folder = |name: &str| {
            let dir = tmp.path().join(name).join("somme.Ab12");
            std::fs::create_dir_all(&dir).unwrap();
            for (file, text) in files() {
                std::fs::write(dir.join(file), text).unwrap();
            }
            std::fs::write(dir.join("token"), "t0k3n\n").unwrap();
            dir
        };
        let run = |dir: &std::path::Path, digest: &str, shell: &str| {
            let mut child = Command::new("/bin/sh")
                .arg("-c")
                .arg(BOOT)
                .arg("somme")
                .arg(dir)
                .arg(digest)
                .arg(shell)
                .arg("quiet")
                .env("PATH", format!("{}:{}", planted.display(), std::env::var("PATH").unwrap()))
                .env("HOME", &home)
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .stderr(Stdio::null())
                .spawn()
                .unwrap();
            child.stdin.take().unwrap().write_all(b"echo \"shell=$SHELL token=${SOMME_MARK_TOKEN-none} files=${SOMME_HOOKS_TMP-none} path=$PATH\"\n").unwrap();
            let out = child.wait_with_output().unwrap();
            String::from_utf8_lossy(&out.stdout).into_owned()
        };
        let roots = || std::fs::read_dir("/tmp").unwrap().filter_map(Result::ok).filter(|entry| entry.file_name().to_string_lossy().starts_with("somme.")).count();
        let before = roots();

        // As written: the start script runs from root's own folder, with
        // the secret and the shell it was given.
        let good = folder("good");
        let out = run(&good, &digest("t0k3n"), "/bin/sh");
        assert!(out.contains("shell=/bin/sh token=t0k3n files=/tmp/somme."), "{out}");
        assert!(!out.contains("planted"), "a folder of the user's is in root's PATH: {out}");
        assert!(!good.exists(), "the user's folder is gone");

        // One file changed after Somme wrote it: nothing of it runs.
        let bad = folder("bad");
        std::fs::write(bad.join("start"), "echo OWNED\n").unwrap();
        let out = run(&bad, &digest("t0k3n"), "/bin/sh");
        assert!(!out.contains("OWNED"), "{out}");
        assert!(out.contains("another program changed the shell helpers"), "{out}");
        assert!(out.contains("shell=/bin/sh token=none files=none"), "{out}");
        assert!(!bad.exists());

        // A hook changed, a file missing, a secret that is no secret, a
        // digest that is none: a plain shell each time.
        for (name, change) in [("hook", "somme.zsh"), ("env", ".zshenv"), ("bash", "somme.bash")] {
            let dir = folder(name);
            std::fs::write(dir.join(change), "echo OWNED\n").unwrap();
            let out = run(&dir, &digest("t0k3n"), "/bin/sh");
            assert!(out.contains("token=none files=none") && !out.contains("OWNED"), "{name}: {out}");
        }
        let missing = folder("missing");
        std::fs::remove_file(missing.join("somme.bash")).unwrap();
        assert!(run(&missing, &digest("t0k3n"), "/bin/sh").contains("token=none files=none"));
        let token = folder("token");
        std::fs::write(token.join("token"), "$(echo OWNED)\n").unwrap();
        let out = run(&token, &digest("t0k3n"), "/bin/sh");
        assert!(out.contains("token=none files=none") && !out.contains("OWNED"), "{out}");
        // The secret swapped for a link to a file only root could read:
        // its line is never taken for the secret, and so never shown.
        let only_roots = tmp.path().join("only-roots");
        std::fs::write(&only_roots, "S3CR3T\n").unwrap();
        let linked = folder("linked");
        std::fs::remove_file(linked.join("token")).unwrap();
        std::os::unix::fs::symlink(&only_roots, linked.join("token")).unwrap();
        let out = run(&linked, &digest("t0k3n"), "/bin/sh");
        assert!(out.contains("token=none files=none") && !out.contains("S3CR3T"), "{out}");
        assert!(only_roots.exists(), "what the link named is not deleted");
        let empty = folder("empty");
        assert!(run(&empty, "", "/bin/sh").contains("token=none files=none"));
        assert!(run(&tmp.path().join("nowhere"), &digest("t0k3n"), "/bin/sh").contains("token=none files=none"));

        // No folder at all: a plain shell, and no word about changed files.
        let out = run(std::path::Path::new(""), "", "/bin/sh");
        assert!(out.contains("shell=/bin/sh token=none files=none"), "{out}");
        assert!(!out.contains("another program"), "{out}");

        // A shell from a folder of the user's is never root's shell: not
        // by its own path, not through `..`, not as a folder.
        for shell in [own_shell.to_str().unwrap(), &format!("/bin/../{}", own_shell.display()), "/bin/..", "/usr/bin/", "fake-shell", ""] {
            let out = run(std::path::Path::new(""), "", shell);
            assert!(!out.contains("OWN-SHELL-RAN"), "{shell}: {out}");
            assert!(out.contains("your shell is outside the system folders, so root gets /bin/"), "{shell}: {out}");
            assert!(out.contains("token=none files=none"), "{shell}: {out}");
            assert!(!out.contains("planted"), "{shell}: {out}");
        }

        assert!(!ran.exists(), "root ran a program from the user's PATH: {:?}", std::fs::read_to_string(&ran));
        assert_eq!(roots(), before, "a folder of root's stayed in /tmp");
    }
}
