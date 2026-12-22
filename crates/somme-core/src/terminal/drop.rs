//! Files and folders dragged onto a terminal. On this computer, a text file
//! opens in the editor and a folder becomes the shell's folder; anything else
//! is typed in as a path, as other terminals do. On a server, all of it is
//! copied into the shell's folder there.

use std::io::Read as _;
use std::path::{Path, PathBuf};

use crate::editor::system_open;
use crate::terminal::complete;

/// What a dropped path is.
#[derive(Debug, PartialEq, Eq)]
pub enum Dropped {
    Folder(PathBuf),
    Text(PathBuf),
    Other(PathBuf),
}

/// Looks at what a path is. Reads the start of files, so keep it off the UI thread.
pub fn sort(path: PathBuf) -> Dropped {
    match std::fs::metadata(&path) {
        Ok(meta) if meta.is_dir() => Dropped::Folder(path),
        Ok(meta) if meta.is_file() && !system_open::opens_outside(&path) && looks_like_text(&path) => Dropped::Text(path),
        _ => Dropped::Other(path),
    }
}

/// Whether a file starts the way text does: no zero bytes, and UTF-8 but for
/// a character cut off at the end.
fn looks_like_text(path: &Path) -> bool {
    let Ok(file) = std::fs::File::open(path) else { return false };
    let mut head = Vec::new();
    if file.take(8192).read_to_end(&mut head).is_err() || head.contains(&0) {
        return false;
    }
    match std::str::from_utf8(&head) {
        Ok(_) => true,
        Err(err) => err.error_len().is_none(),
    }
}

/// `path` as one word for the shell on this computer, or `None` when no
/// quoting keeps the shell from acting on its name.
pub fn shell_word(path: &Path) -> Option<String> {
    word(path.to_str()?, cfg!(windows))
}

/// [`shell_word`] for a path on a server.
pub fn server_word(path: &Path) -> Option<String> {
    word(path.to_str()?, false)
}

fn word(text: &str, windows: bool) -> Option<String> {
    // Typed into a terminal these are keys, not text: Ctrl-U wipes the line
    // typed so far and Enter runs what follows.
    if !complete::can_escape(text) {
        return None;
    }
    if windows {
        // Somme's Windows terminals run PowerShell, but a drop can land in cmd
        // started from it. Double quotes keep & | < > ^ in both. A " would
        // end them (Windows names can't hold one, but don't count on it), cmd
        // still expands %…% inside, PowerShell expands $… and `…, and
        // PowerShell ends a string at a curly double quote too.
        let unsafe_signs = ['"', '%', '$', '`', '\u{201C}', '\u{201D}', '\u{201E}', '\u{201F}'];
        (!text.contains(unsafe_signs)).then(|| format!("\"{text}\""))
    } else {
        Some(complete::escape(text))
    }
}

/// The command that makes the folder named by `word` the shell's folder.
pub fn cd_command(word: &str) -> String {
    // PowerShell reads [ ] in a folder as a pattern, unless told not to.
    if cfg!(windows) && word.contains(['[', ']']) { format!("cd -LiteralPath {word}") } else { format!("cd {word}") }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dropped_things_are_told_apart() {
        let dir = tempfile::tempdir().unwrap();
        let (text, binary, image) = (dir.path().join("notes"), dir.path().join("app"), dir.path().join("logo.png"));
        std::fs::write(&text, "héllo\n").unwrap();
        std::fs::write(&binary, [0x7f, b'E', b'L', b'F', 0, 1]).unwrap();
        std::fs::write(&image, "not really a png").unwrap();
        assert!(matches!(sort(dir.path().to_owned()), Dropped::Folder(_)));
        assert!(matches!(sort(text), Dropped::Text(_)));
        assert!(matches!(sort(binary), Dropped::Other(_)));
        assert!(matches!(sort(image), Dropped::Other(_)));
        assert!(matches!(sort(dir.path().join("gone")), Dropped::Other(_)));
    }

    #[test]
    fn a_character_cut_off_at_the_end_is_still_text() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("long.txt");
        let mut text = "a".repeat(8191).into_bytes();
        text.extend("é".as_bytes());
        std::fs::write(&path, &text).unwrap();
        assert!(looks_like_text(&path));
        std::fs::write(&path, [b'a', 0xff, b'b']).unwrap();
        assert!(!looks_like_text(&path));
    }

    #[test]
    fn paths_are_one_word_each() {
        assert_eq!(word("/Users/me/My Files/a&b $(x).txt", false).unwrap(), r"/Users/me/My\ Files/a\&b\ \$\(x\).txt");
        assert_eq!(word(r"C:\Bob's Files\a&b|c.txt", true).unwrap(), r#""C:\Bob's Files\a&b|c.txt""#);
        // Ctrl-U and Enter would wipe the line and run the rest.
        assert_eq!(word("/tmp/x\u{15}rm -rf ~\r", false), None);
        assert_eq!(word("/tmp/line\nbreak", false), None);
        for name in [r"C:\$(calc)", r"C:\%PATH%", r"C:\`calc`", "C:\\a\u{201C}; calc; \u{201D}b", "C:\\a\"; calc; \"b"] {
            assert_eq!(word(name, true), None, "{name}");
        }
    }
}
