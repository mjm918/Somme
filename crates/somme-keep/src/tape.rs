//! What a shell printed, kept so a Somme that comes back can draw it again:
//! the screen as Somme last wrote it down, then everything since.

use std::collections::{BTreeMap, VecDeque};
use std::time::Instant;

use somme_application::ports::TermSize;

/// Output of one moment is kept together up to this much.
const PIECE: usize = 64 * 1024;

pub struct Screen {
    pub at: Instant,
    pub size: TermSize,
    pub bytes: Vec<u8>,
}

pub enum Item {
    Output { at: Instant, bytes: Vec<u8> },
    Size(TermSize),
}

pub struct Tape {
    most: usize,
    /// How Somme's marks begin in this shell, with the secret in them. None
    /// for a shell without.
    mark: Option<Vec<u8>>,
    pub screen: Option<Screen>,
    pub items: VecDeque<Item>,
    /// Bytes of output in `items`.
    held: usize,
    /// How many of those, at the start, stand for output that was let go of.
    lost: usize,
    /// Every byte the shell has printed so far, counted.
    pub end: u64,
    /// Output was left out, for there was too much.
    pub gap: bool,
}

impl Tape {
    /// `most` is how much output is kept.
    pub fn holding(size: TermSize, marks: Option<&str>, most: usize) -> Self {
        let mark = marks.map(|token| format!("\x1b]6973;{token};").into_bytes());
        Self { most, mark, screen: None, items: VecDeque::from([Item::Size(size)]), held: 0, lost: 0, end: 0, gap: false }
    }

    pub fn output(&mut self, new: &[u8]) {
        self.end += new.len() as u64;
        self.held += new.len();
        match self.items.back_mut() {
            Some(Item::Output { at, bytes }) if bytes.len() + new.len() <= PIECE && at.elapsed().as_secs() == 0 => bytes.extend_from_slice(new),
            _ => self.items.push_back(Item::Output { at: Instant::now(), bytes: new.to_vec() }),
        }
        if self.held > self.most {
            self.squeeze();
        }
    }

    pub fn size(&mut self, size: TermSize) {
        if let Some(Item::Size(last)) = self.items.back_mut() {
            *last = size;
        } else {
            self.items.push_back(Item::Size(size));
        }
    }

    /// What was printed after `from` bytes, by when. None when some of that is
    /// gone, or was never printed.
    pub fn since(&self, from: u64) -> Option<Vec<(Instant, &[u8])>> {
        let start = self.end - (self.held - self.lost) as u64;
        let mut skip = usize::try_from(from.checked_sub(start)?).ok()? + self.lost;
        if from > self.end {
            return None;
        }
        let mut rest = Vec::new();
        for item in &self.items {
            let Item::Output { at, bytes } = item else { continue };
            let known = skip.min(bytes.len());
            skip -= known;
            if known < bytes.len() {
                rest.push((*at, &bytes[known..]));
            }
        }
        Some(rest)
    }

    /// Somme wrote the screen down as it was after `at` bytes: what came
    /// before is in it, and goes.
    pub fn written(&mut self, at: u64, screen: Screen) {
        let whole = self.held - self.lost;
        let start = self.end - whole as u64;
        // One that says more than was printed, or less than is kept, is wrong.
        let Some(gone) = at.checked_sub(start).filter(|gone| *gone <= whole as u64) else { return };
        let mut gone = gone as usize + self.lost;
        self.held -= gone;
        self.lost = 0;
        while gone > 0 {
            match self.items.front_mut() {
                Some(Item::Output { bytes, .. }) if bytes.len() > gone => {
                    bytes.drain(..gone);
                    gone = 0;
                }
                Some(Item::Output { bytes, .. }) => {
                    gone -= bytes.len();
                    self.items.pop_front();
                }
                Some(Item::Size(_)) => {
                    self.items.pop_front();
                }
                None => break,
            }
        }
        self.screen = Some(screen);
        self.gap = false;
    }

    /// Lets go of the older half of the output, all but what the rest can't
    /// be understood without.
    fn squeeze(&mut self) {
        let mut old = Vec::new();
        let mut size = None;
        let mut at = Instant::now();
        while self.held > self.most / 2 {
            match self.items.pop_front() {
                Some(Item::Output { at: when, bytes }) => {
                    self.held -= bytes.len();
                    old.extend(bytes);
                    at = when;
                }
                Some(Item::Size(new)) => size = Some(new),
                None => break,
            }
        }
        // Not from the middle of a line, or of an escape.
        if let Some(Item::Output { bytes, .. }) = self.items.iter_mut().find(|item| matches!(item, Item::Output { .. })) {
            let cut = bytes.iter().position(|&byte| byte == b'\n').map(|at| at + 1).or_else(|| bytes.iter().position(|&byte| byte == 0x1b));
            let first: Vec<u8> = bytes.drain(..cut.unwrap_or(0)).collect();
            self.held -= first.len();
            old.extend(first);
        }
        let mut kept = skeleton(&old, self.mark.as_deref());
        // More commands than fit: the oldest of them go too.
        if kept.len() > self.most / 4 {
            let from = kept.len() - self.most / 4;
            let next = kept[from..].iter().position(|&byte| byte == 0x1b).map_or(kept.len(), |at| from + at);
            kept.drain(..next);
        }
        self.held += kept.len();
        self.lost = kept.len();
        self.items.push_front(Item::Output { at, bytes: kept });
        if let Some(size) = size {
            self.items.push_front(Item::Size(size));
        }
        self.gap = true;
    }
}

/// Somme's marks, which say where commands begin and end, and the modes a
/// program left on, like the full screen or the mouse. The text goes.
fn skeleton(bytes: &[u8], mark: Option<&[u8]>) -> Vec<u8> {
    let mut out = Vec::new();
    // A mode is on or off for the command that set it.
    let mut modes: BTreeMap<Vec<u8>, u8> = BTreeMap::new();
    let mut at = 0;
    while let Some(found) = bytes[at..].iter().position(|&byte| byte == 0x1b) {
        let start = at + found;
        let rest = &bytes[start..];
        at = start + 1;
        if mark.is_some_and(|mark| rest.starts_with(mark)) {
            if let Some(end) = rest.iter().take(PIECE).position(|&byte| byte == 0x07) {
                modes.clear();
                out.extend_from_slice(&rest[..=end]);
                at = start + end + 1;
            }
        } else if rest.starts_with(b"\x1b[?") {
            let digits = rest[3..].iter().take(64).take_while(|byte| byte.is_ascii_digit() || **byte == b';').count();
            if let Some(&end @ (b'h' | b'l')) = rest.get(3 + digits) {
                for mode in rest[3..3 + digits].split(|&byte| byte == b';') {
                    modes.insert(mode.to_vec(), end);
                }
                at = start + 4 + digits;
            }
        }
    }
    // Drawing is never left held back.
    modes.remove(&b"2026"[..]);
    out.extend_from_slice(b"\x1b[0m");
    for (mode, end) in modes {
        out.extend_from_slice(b"\x1b[?");
        out.extend_from_slice(&mode);
        out.push(end);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    const SIZE: TermSize = TermSize { cols: 80, rows: 24 };

    fn screen(text: &str) -> Screen {
        Screen { at: Instant::now(), size: SIZE, bytes: text.into() }
    }

    fn text(tape: &Tape) -> String {
        let bytes: Vec<u8> = tape
            .items
            .iter()
            .flat_map(|item| match item {
                Item::Output { bytes, .. } => bytes.clone(),
                Item::Size(size) => format!("<{}x{}>", size.cols, size.rows).into_bytes(),
            })
            .collect();
        String::from_utf8(bytes).unwrap()
    }

    #[test]
    fn keeps_output_and_sizes_in_order() {
        let mut tape = Tape::holding(SIZE, None, 1 << 20);
        tape.output(b"one ");
        tape.output(b"two ");
        tape.size(TermSize { cols: 100, rows: 30 });
        tape.size(TermSize { cols: 90, rows: 20 });
        tape.output(b"three");
        assert_eq!(text(&tape), "<80x24>one two <90x20>three");
        assert_eq!(tape.end, 13);
    }

    #[test]
    fn a_screen_written_down_takes_the_place_of_what_is_in_it() {
        let mut tape = Tape::holding(SIZE, None, 1 << 20);
        tape.output(b"one ");
        tape.size(TermSize { cols: 90, rows: 20 });
        tape.output(b"two three");
        tape.written(8, screen("S"));
        assert_eq!(text(&tape), "three");
        // More comes, and it is written down again.
        tape.output(b" four");
        tape.written(18, screen("T"));
        assert_eq!(text(&tape), "");
        assert_eq!(tape.screen.as_ref().unwrap().bytes, b"T");
        // One about output that never came, or that is gone, changes nothing.
        tape.output(b"five");
        tape.written(99, screen("X"));
        tape.written(3, screen("X"));
        assert_eq!(text(&tape), "five");
        assert_eq!(tape.screen.as_ref().unwrap().bytes, b"T");
    }

    #[test]
    fn too_much_output_loses_its_oldest_text_but_not_marks_or_modes() {
        let mut tape = Tape::holding(SIZE, Some("tok"), 1000);
        tape.output(b"\x1b]6973;tok;C;top\x07\x1b[?1049h\x1b[?25l\x1b[?2026h");
        for n in 0..200 {
            tape.output(format!("line {n}\r\n").as_bytes());
        }
        let left = text(&tape);
        assert!(tape.gap);
        assert!(left.len() < 1200, "{}", left.len());
        assert!(left.contains("\x1b]6973;tok;C;top\x07\x1b[0m\x1b[?1049h\x1b[?25l"), "{left:?}");
        assert!(!left.contains("2026"), "{left:?}");
        assert!(left.ends_with("line 199\r\n"));
        // It goes on from the start of a line.
        let after = &left[left.rfind("\x1b[?25l").unwrap() + 6..];
        assert!(after.starts_with("line "), "{after:?}");
        // And what is written down next still finds its place.
        let end = tape.end;
        tape.output(b"rest");
        tape.written(end, screen(""));
        assert_eq!(text(&tape), "rest");
        assert!(!tape.gap);
    }

    #[test]
    fn goes_on_from_any_byte_that_is_still_there() {
        let since = |tape: &Tape, from| {
            tape.since(from).map(|rest| rest.into_iter().flat_map(|(_, bytes)| bytes.to_vec()).collect::<Vec<u8>>()).map(|all| String::from_utf8(all).unwrap())
        };
        let mut tape = Tape::holding(SIZE, Some("tok"), 1000);
        tape.output(b"one ");
        tape.size(TermSize { cols: 90, rows: 20 });
        tape.output(b"two");
        assert_eq!(since(&tape, 0).unwrap(), "one two");
        assert_eq!(since(&tape, 2).unwrap(), "e two");
        assert_eq!(since(&tape, 5).unwrap(), "wo");
        assert_eq!(since(&tape, 7).unwrap(), "");
        assert_eq!(since(&tape, 8), None, "that was never printed");
        for n in 0..200 {
            tape.output(format!("\x1b]6973;tok;C;{n}\x07line {n}\r\n").as_bytes());
        }
        assert_eq!(since(&tape, 7), None, "that is gone");
        // The marks kept of what is gone are not sent for new.
        assert_eq!(since(&tape, tape.end - 10).unwrap(), "line 199\r\n");
        let whole = (tape.held - tape.lost) as u64;
        assert_eq!(since(&tape, tape.end - whole).unwrap().len() as u64, whole);
        assert_eq!(since(&tape, tape.end - whole - 1), None);
        // Nor what is in a screen that was written down.
        let end = tape.end;
        tape.written(end - 4, screen(""));
        assert_eq!(since(&tape, end - 4).unwrap(), "99\r\n");
        assert_eq!(since(&tape, end - 5), None);
    }

    #[test]
    fn marks_can_not_fill_it() {
        // A program that poses as the shell, and a shell with no end of commands.
        for (token, left) in [("fake", 0), ("tok", 250)] {
            let mut tape = Tape::holding(SIZE, Some("tok"), 1000);
            for n in 0..500 {
                tape.output(format!("\x1b]6973;{token};C;{n}\x07").as_bytes());
                assert!(tape.held <= 1000 + 30, "{}", tape.held);
            }
            assert!(tape.lost <= left + 10, "{token}: {}", tape.lost);
        }
    }

    #[test]
    fn modes_of_a_command_that_ended_are_not_kept() {
        let kept = skeleton(b"a\x1b[?1049h\x1b]6973;tok;A;0;\x07b\x1b[?2004h", Some(b"\x1b]6973;tok;"));
        assert_eq!(String::from_utf8(kept).unwrap(), "\x1b]6973;tok;A;0;\x07\x1b[0m\x1b[?2004h");
    }
}
