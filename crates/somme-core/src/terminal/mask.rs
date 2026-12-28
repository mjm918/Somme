//! Hides secret values in what a terminal prints: each shows as its name,
//! as ‹NAME›. It runs on the bytes as they come, before the screen, the
//! blocks and the session log see them, so a value is never drawn, copied
//! or saved. A value split between two reads is held back until the rest
//! comes, or a moment passes.

use zeroize::Zeroize;

/// Shorter values would hide ordinary words.
pub const SHORTEST: usize = 6;

#[derive(Default)]
pub struct Masker {
    /// Each value, and what shows instead; the longest first.
    secrets: Vec<(Vec<u8>, Vec<u8>)>,
    /// The end of the last read, which may be the start of a value.
    held: Vec<u8>,
}

impl Masker {
    /// Adds values to hide, by name. Kept until the terminal closes: a
    /// value unloaded may still be printed from a file.
    pub fn add<'a>(&mut self, pairs: impl IntoIterator<Item = (&'a str, &'a str)>) {
        for (name, value) in pairs {
            if value.len() < SHORTEST || self.secrets.iter().any(|(v, _)| v == value.as_bytes()) {
                continue;
            }
            self.secrets.push((value.as_bytes().to_vec(), format!("‹{name}›").into_bytes()));
        }
        self.secrets.sort_by(|a, b| b.0.len().cmp(&a.0.len()));
    }

    pub fn is_empty(&self) -> bool {
        self.secrets.is_empty()
    }

    /// Each value, by its name.
    pub fn pairs(&self) -> impl Iterator<Item = (&str, &str)> {
        self.secrets.iter().filter_map(|(value, shown)| {
            let name = std::str::from_utf8(shown).ok()?.strip_prefix('‹')?.strip_suffix('›')?;
            Some((name, std::str::from_utf8(value).ok()?))
        })
    }

    /// Bytes are held back, waiting for the rest of a value.
    pub fn holding(&self) -> bool {
        !self.held.is_empty()
    }

    /// The bytes to show for `input`, values swapped for names.
    pub fn mask(&mut self, input: &[u8]) -> Vec<u8> {
        if self.secrets.is_empty() {
            return input.to_vec();
        }
        let mut data = std::mem::take(&mut self.held);
        data.extend_from_slice(input);
        let mut out = Vec::with_capacity(data.len());
        let mut i = 0;
        'scan: while i < data.len() {
            let rest = &data[i..];
            for (value, shown) in &self.secrets {
                if rest.starts_with(value) {
                    out.extend_from_slice(shown);
                    i += value.len();
                    continue 'scan;
                }
            }
            if self.secrets.iter().any(|(value, _)| value.len() > rest.len() && value.starts_with(rest)) {
                self.held = rest.to_vec();
                break;
            }
            out.push(data[i]);
            i += 1;
        }
        data.zeroize();
        out
    }

    /// What was held back, once no more came: it was not a value.
    pub fn flush(&mut self) -> Vec<u8> {
        std::mem::take(&mut self.held)
    }
}

impl Drop for Masker {
    fn drop(&mut self) {
        for (value, _) in &mut self.secrets {
            value.zeroize();
        }
        self.held.zeroize();
    }
}

/// Shell text that sets each value, for zsh and bash: a value is written
/// as $'…' with every byte but letters and digits as \xHH, so the text is
/// plain ASCII and nothing in it is read as shell.
pub fn export_text<'a>(pairs: impl IntoIterator<Item = (&'a str, &'a str)>) -> String {
    let mut text = String::new();
    for (name, value) in pairs {
        if !text.is_empty() {
            text.push(';');
        }
        text.push_str("export ");
        text.push_str(name);
        text.push_str("=$'");
        for byte in value.bytes() {
            if byte.is_ascii_alphanumeric() {
                text.push(byte as char);
            } else {
                text.push_str(&format!("\\x{byte:02x}"));
            }
        }
        text.push('\'');
    }
    text
}

/// The keys that hand shell text to Somme's hooks: they read it unseen.
pub fn hook_keys(text: &str) -> Vec<u8> {
    let mut keys = format!("\x1b[6973~{}:", text.len()).into_bytes();
    keys.extend_from_slice(text.as_bytes());
    keys
}

#[cfg(test)]
mod tests {
    use super::*;

    fn masker() -> Masker {
        let mut m = Masker::default();
        m.add([("DB", "postgres://u:hunter2@db"), ("KEY", "sk_live_123456"), ("SHORT", "abc")]);
        m
    }

    #[test]
    fn values_show_as_their_names() {
        let mut m = masker();
        let out = m.mask(b"url=postgres://u:hunter2@db key sk_live_123456 abc\n");
        assert_eq!(String::from_utf8(out).unwrap(), "url=‹DB› key ‹KEY› abc\n");
    }

    #[test]
    fn a_value_split_between_reads_is_still_hidden() {
        let mut m = masker();
        let first = m.mask(b"key sk_li");
        assert_eq!(first, b"key ");
        assert!(m.holding());
        let second = m.mask(b"ve_123456 done");
        assert_eq!(String::from_utf8(second).unwrap(), "‹KEY› done");
        // A start that never goes on comes out once nothing more does.
        assert_eq!(m.mask(b"x sk_"), b"x ");
        assert_eq!(m.flush(), b"sk_");
    }

    #[test]
    fn nothing_loaded_changes_nothing() {
        let mut m = Masker::default();
        assert_eq!(m.mask(b"anything"), b"anything");
    }

    #[test]
    fn export_text_is_plain_ascii() {
        let text = export_text([("A", "p@ss w'rd\"$x`\\ é")]);
        assert!(text.is_ascii());
        assert!(text.starts_with("export A=$'p\\x40ss\\x20w\\x27rd"));
        assert_eq!(hook_keys("ab"), b"\x1b[6973~2:ab");
    }
}
