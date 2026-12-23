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

/// SHA-256 of the files one after another, as `sha256sum` prints it.
pub(crate) fn digest() -> String {
    let mut all = Sha256::new();
    for (_, text) in files() {
        all.update(text.as_bytes());
    }
    all.finalize().iter().map(|byte| format!("{byte:02x}")).collect()
}

/// What root's `sh` runs: `sudo -H /bin/sh -c BOOT somme <folder> <digest>
/// <shell> <quiet>`.
///
/// - The folder is the user's, with the files and the marks' secret.
/// - Root's own folder is in /tmp, where only root can rename what is its.
/// - The secret is read as letters and digits, never run.
/// - The shell comes as an argument, not from a file.
/// - Root's PATH stays as the system set it. No folder of the user's is
///   added: a program there could be swapped, and root would run it.
pub(crate) const BOOT: &str = r#"umask 077
u=$1 want=$2 SHELL=$3
export SHELL
ok= t= have=
[ "${#want}" -eq 64 ] || want=none
d=$(mktemp -d /tmp/somme.XXXXXXXXXX 2>/dev/null) || d=
case $d in /tmp/somme.*) ;; *) d= ;; esac
if [ -n "$d" ] && [ -d "$u" ]; then
  for f in .zshenv somme.zsh somme.bash start; do
    head -c 65536 "$u/$f" > "$d/$f" 2>/dev/null
  done
  have=$(cat "$d/.zshenv" "$d/somme.zsh" "$d/somme.bash" "$d/start" 2>/dev/null | { sha256sum 2>/dev/null || shasum -a 256 2>/dev/null || sha256 2>/dev/null || openssl dgst -sha256 2>/dev/null; })
  case $have in *"$want"*) ok=1 ;; esac
  if [ -n "$ok" ]; then
    IFS= read -r t < "$u/token" 2>/dev/null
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
        for (name, text) in files() {
            assert!(BOOT.contains(name), "{name}");
            assert!(text.ends_with('\n') && !text.ends_with("\n\n") && !text.contains('\r'));
            assert!(text.len() < 65536, "{name} is cut short when it is copied");
        }
        let digest = digest();
        assert_eq!(digest.len(), 64);
        assert!(digest.bytes().all(|b| b.is_ascii_hexdigit()));
    }

    /// Runs the script with the local /bin/sh as the same user, the way
    /// root would: the hooks start when the files are as Somme wrote them,
    /// and never when one was changed after.
    #[cfg(unix)]
    #[test]
    fn changed_files_are_never_run() {
        use std::process::Command;

        let tmp = tempfile::tempdir().unwrap();
        // The shell this starts says what it was given and stops.
        let shell = tmp.path().join("fake-shell");
        std::fs::write(&shell, "#!/bin/sh\necho \"shell args=$* token=${SOMME_MARK_TOKEN-none} files=${SOMME_HOOKS_TMP-none} path=$PATH\"\n").unwrap();
        std::fs::set_permissions(&shell, std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
        let folder = |name: &str| {
            let dir = tmp.path().join(name).join("somme.Ab12");
            std::fs::create_dir_all(&dir).unwrap();
            for (file, text) in files() {
                std::fs::write(dir.join(file), text).unwrap();
            }
            std::fs::write(dir.join("token"), "t0k3n\n").unwrap();
            dir
        };
        let run = |dir: &std::path::Path, digest: &str| {
            let out = Command::new("/bin/sh").arg("-c").arg(BOOT).arg("somme").arg(dir).arg(digest).arg(&shell).arg("quiet").output().unwrap();
            String::from_utf8_lossy(&out.stdout).into_owned()
        };
        let roots = || std::fs::read_dir("/tmp").unwrap().filter_map(Result::ok).filter(|entry| entry.file_name().to_string_lossy().starts_with("somme.")).count();
        let before = roots();

        // As written: the start script runs from root's own folder, with
        // the secret and the shell it was given, and the PATH it had.
        let good = folder("good");
        let out = run(&good, &digest());
        assert!(out.contains("token=t0k3n"), "{out}");
        assert!(out.contains("files=/tmp/somme."), "{out}");
        assert!(out.contains(&format!("path={}\n", std::env::var("PATH").unwrap())), "{out}");
        assert!(!good.exists(), "the user's folder is gone");

        // One file changed after Somme wrote it: nothing of it runs.
        let bad = folder("bad");
        std::fs::write(bad.join("start"), "echo OWNED\n").unwrap();
        let out = run(&bad, &digest());
        assert!(!out.contains("OWNED"), "{out}");
        assert!(out.contains("another program changed the shell helpers"), "{out}");
        assert!(out.contains("shell args=-l token=none files=none"), "{out}");
        assert!(!bad.exists());

        // A hook changed, a file missing, a secret that is no secret, a
        // digest that is none: a plain shell each time.
        for (name, change) in [("hook", "somme.zsh"), ("env", ".zshenv"), ("bash", "somme.bash")] {
            let dir = folder(name);
            std::fs::write(dir.join(change), "echo OWNED\n").unwrap();
            let out = run(&dir, &digest());
            assert!(out.contains("token=none files=none") && !out.contains("OWNED"), "{name}: {out}");
        }
        let missing = folder("missing");
        std::fs::remove_file(missing.join("somme.bash")).unwrap();
        assert!(run(&missing, &digest()).contains("token=none files=none"));
        let token = folder("token");
        std::fs::write(token.join("token"), "$(echo OWNED)\n").unwrap();
        let out = run(&token, &digest());
        assert!(out.contains("token=none files=none") && !out.contains("OWNED"), "{out}");
        let empty = folder("empty");
        assert!(run(&empty, "").contains("token=none files=none"));
        assert!(run(&tmp.path().join("nowhere"), &digest()).contains("token=none files=none"));

        assert_eq!(roots(), before, "a folder of root's stayed in /tmp");
    }
}
