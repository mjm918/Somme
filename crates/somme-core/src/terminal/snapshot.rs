//! Writes a running terminal's screen down as ordinary terminal output, so a
//! second terminal that reads it shows the same: text, colors, links, the
//! cursor, and what the program running there asked for, like the mouse.
//!
//! The reader must be a new, empty terminal of the same size.

use std::fmt::Write as _;

use alacritty_terminal::event::EventListener;
use alacritty_terminal::grid::{Cursor, Dimensions as _, Grid};
use alacritty_terminal::index::{Column, Line};
use alacritty_terminal::term::cell::{Cell, Flags, Hyperlink};
use alacritty_terminal::term::{Term, TermMode};
use alacritty_terminal::vte::ansi::{
    CharsetIndex, Color, CursorShape, CursorStyle, Handler as _, NamedColor, NamedPrivateMode, PrivateMode, StandardCharset,
};

const PLAIN_FG: Color = Color::Named(NamedColor::Foreground);
const PLAIN_BG: Color = Color::Named(NamedColor::Background);

/// How text is written now.
#[derive(Clone, PartialEq)]
struct Pen {
    fg: Color,
    bg: Color,
    flags: Flags,
    underline: Option<Color>,
    link: Option<Hyperlink>,
}

impl Pen {
    fn plain() -> Self {
        Self {
            fg: PLAIN_FG,
            bg: PLAIN_BG,
            flags: Flags::empty(),
            underline: None,
            link: None,
        }
    }

    fn of(cell: &Cell) -> Self {
        let look = Flags::BOLD
            | Flags::DIM
            | Flags::ITALIC
            | Flags::INVERSE
            | Flags::HIDDEN
            | Flags::STRIKEOUT
            | Flags::ALL_UNDERLINES;
        Self {
            fg: cell.fg,
            bg: cell.bg,
            flags: cell.flags & look,
            underline: cell.underline_color(),
            link: cell.hyperlink(),
        }
    }

    /// Changes to `next`, writing only what differs.
    fn change(&mut self, next: Self, out: &mut String) {
        if *self == next {
            return;
        }
        if self.link != next.link {
            match &next.link {
                Some(link) => {
                    let _ = write!(out, "\x1b]8;id={};{}\x1b\\", link.id(), link.uri());
                }
                None => out.push_str("\x1b]8;;\x1b\\"),
            }
        }
        out.push_str("\x1b[0");
        for (flag, code) in [
            (Flags::BOLD, "1"),
            (Flags::DIM, "2"),
            (Flags::ITALIC, "3"),
            (Flags::UNDERLINE, "4"),
            (Flags::DOUBLE_UNDERLINE, "4:2"),
            (Flags::UNDERCURL, "4:3"),
            (Flags::DOTTED_UNDERLINE, "4:4"),
            (Flags::DASHED_UNDERLINE, "4:5"),
            (Flags::INVERSE, "7"),
            (Flags::HIDDEN, "8"),
            (Flags::STRIKEOUT, "9"),
        ] {
            if next.flags.contains(flag) {
                out.push(';');
                out.push_str(code);
            }
        }
        color(out, next.fg, 30);
        color(out, next.bg, 40);
        if let Some(line) = next.underline {
            color(out, line, 50);
        }
        out.push('m');
        *self = next;
    }
}

/// One color, for the text (30), behind it (40) or for its underline (50).
fn color(out: &mut String, color: Color, base: usize) {
    let _ = match color {
        Color::Named(name) => match name as usize {
            n @ 0..8 if base < 50 => write!(out, ";{}", base + n),
            n @ 8..16 if base < 50 => write!(out, ";{}", base + 60 + n - 8),
            n @ 0..16 => write!(out, ";58;5;{n}"),
            // The plain color, which the reset before this already set.
            _ => Ok(()),
        },
        Color::Indexed(n) => write!(out, ";{};5;{n}", base + 8),
        Color::Spec(rgb) => write!(out, ";{};2;{};{};{}", base + 8, rgb.r, rgb.g, rgb.b),
    };
}

/// The cell is as nothing was ever written there.
fn is_blank(cell: &Cell) -> bool {
    matches!(cell.c, ' ' | '\0')
        && !cell.flags.intersects(Flags::WIDE_CHAR_SPACER | Flags::LEADING_WIDE_CHAR_SPACER)
        && Pen::of(cell) == Pen::plain()
}

fn put(cell: &Cell, out: &mut String) {
    out.push(if cell.c.is_control() { ' ' } else { cell.c });
    for &mark in cell.zerowidth().into_iter().flatten() {
        out.push(mark);
    }
}

/// `count` rows from `first` down, each on its own line. A line that ran on
/// into the next row does so again, so a new width still joins them.
pub fn rows(out: &mut String, grid: &Grid<Cell>, first: Line, count: usize) {
    let columns = grid.columns();
    let last = Column(columns - 1);
    let mut pen = Pen::plain();
    let mut runs_on = false;
    for n in 0..count {
        let row = &grid[Line(first.0 + n as i32)];
        let goes_on = n + 1 < count && row[last].flags.contains(Flags::WRAPLINE);
        let mut used = if goes_on {
            columns
        } else {
            (0..columns).rev().find(|&col| !is_blank(&row[Column(col)])).map_or(0, |col| col + 1)
        };
        if runs_on {
            // The line only runs on once something is written here.
            used = used.max(1);
        }
        for col in 0..used {
            let cell = &row[Column(col)];
            if cell.flags.contains(Flags::WIDE_CHAR_SPACER) {
                continue;
            }
            if cell.flags.contains(Flags::LEADING_WIDE_CHAR_SPACER) {
                // Left by a wide character that did not fit. It comes back
                // by itself, when that character still follows.
                let next = &grid[Line(first.0 + n as i32 + 1)][Column(0)];
                if goes_on && next.flags.contains(Flags::WIDE_CHAR) {
                    continue;
                }
            }
            pen.change(Pen::of(cell), out);
            put(cell, out);
            if cell.c == '\t' && col + 1 < columns {
                // A tab stays in the cell it started from, and copying text
                // brings it back. It moves the cursor, which has to return.
                let _ = write!(out, "\x1b[D\t\x1b[{}G", col + 2);
            }
        }
        // A row that scrolls in takes the color behind the text of that moment.
        pen.change(Pen::plain(), out);
        if runs_on && used < columns {
            out.push_str("\x1b[K");
        }
        if n + 1 < count && !goes_on {
            out.push_str("\r\n");
        }
        runs_on = goes_on;
    }
}

/// The rows of a finished block, and where its cursor stopped.
pub fn finished(out: &mut String, grid: &Grid<Cell>, first: Line, count: usize) {
    if count == 0 {
        return;
    }
    rows(out, grid, first, count);
    // The rows a block keeps also depend on where its cursor stopped.
    let cursor = grid.cursor.point;
    let below = cursor.line.0 - first.0 - (count as i32 - 1);
    if below > 0 {
        for _ in 0..below {
            out.push_str("\r\n");
        }
    } else if below < 0 {
        let _ = write!(out, "\x1b[{}A", -below);
    }
    let _ = write!(out, "\x1b[{}G", cursor.column.0 + 1);
}

fn cursor_to(out: &mut String, line: i32, column: usize) {
    let _ = write!(out, "\x1b[{};{}H", line + 1, column + 1);
}

/// How the text after the cursor will look.
fn template(out: &mut String, cursor: &Cursor<Cell>) {
    Pen::plain().change(Pen::of(&cursor.template), out);
    for (index, slot) in [
        (CharsetIndex::G0, '('),
        (CharsetIndex::G1, ')'),
        (CharsetIndex::G2, '*'),
        (CharsetIndex::G3, '+'),
    ] {
        if cursor.charsets[index] == StandardCharset::SpecialCharacterAndLineDrawing {
            let _ = write!(out, "\x1b{slot}0");
        }
    }
}

/// Puts the cursor where it is in `grid`. `top` is the line its rows are
/// counted from.
fn place(out: &mut String, grid: &Grid<Cell>, top: i32) {
    let cursor = &grid.cursor;
    let (line, column) = (cursor.point.line, cursor.point.column.0);
    if cursor.input_needs_wrap {
        // The cursor waits past the last column. It only gets there by
        // writing that column again.
        let row = &grid[line];
        let at = if row[Column(column)].flags.contains(Flags::WIDE_CHAR_SPACER) { column.saturating_sub(1) } else { column };
        cursor_to(out, line.0 - top, at);
        let mut pen = Pen::plain();
        pen.change(Pen::of(&row[Column(at)]), out);
        put(&row[Column(at)], out);
        pen.change(Pen::plain(), out);
    } else {
        cursor_to(out, line.0 - top, column);
    }
    template(out, cursor);
}

/// The lines that scroll, first and one past the last. The emulator keeps
/// them to itself, but its cursor stays inside them when asked to.
fn scrolling_lines<T: EventListener>(term: &mut Term<T>) -> (i32, i32) {
    let cursor = term.grid().cursor.clone();
    let origin = PrivateMode::Named(NamedPrivateMode::Origin);
    let was = term.mode().contains(TermMode::ORIGIN);
    term.set_private_mode(origin);
    term.goto(0, 0);
    let top = term.grid().cursor.point.line.0;
    term.goto(i32::from(i16::MAX), 0);
    let bottom = term.grid().cursor.point.line.0 + 1;
    if !was {
        term.unset_private_mode(origin);
    }
    term.grid_mut().cursor = cursor;
    (top, bottom)
}

/// Everything about a screen a program may still be drawing on, with up to
/// `history` lines from above it.
pub fn screen<T: EventListener>(out: &mut String, term: &mut Term<T>, history: usize) {
    let lines = term.screen_lines();
    if term.mode().contains(TermMode::ALT_SCREEN) {
        // The screen under the program's own comes first. Going there and
        // back empties the program's, so it is put back as it was.
        let selection = term.selection.take();
        let own = term.grid().clone();
        term.swap_alt();
        let grid = term.grid();
        let above = grid.history_size().min(history);
        rows(out, grid, Line(-(above as i32)), above + lines);
        place(out, grid, 0);
        term.swap_alt();
        *term.grid_mut() = own;
        term.selection = selection;
        // Only the cursor's own look goes with it to the other screen.
        out.push_str("\x1b[?1049h\x1b[0m\x1b(B\x1b[H");
        rows(out, term.grid(), Line(0), lines);
    } else {
        let grid = term.grid();
        let above = grid.history_size().min(history);
        rows(out, grid, Line(-(above as i32)), above + lines);
    }

    let saved = &term.grid().saved_cursor;
    let (line, column) = (saved.point.line.0, saved.point.column.0);
    if line != 0 || column != 0 || Pen::of(&saved.template) != Pen::plain() {
        cursor_to(out, line, column);
        template(out, saved);
        out.push_str("\x1b7\x1b[0m\x1b]8;;\x1b\\\x1b(B\x1b)B\x1b*B\x1b+B");
    }

    let (top, bottom) = scrolling_lines(term);
    if top > 0 || bottom < lines as i32 {
        let _ = write!(out, "\x1b[{};{bottom}r", top + 1);
    }
    let mode = *term.mode();
    let origin = mode.contains(TermMode::ORIGIN);
    if origin {
        out.push_str("\x1b[?6h");
    }
    place(out, term.grid(), if origin { top } else { 0 });

    for (flag, on) in [
        (TermMode::APP_CURSOR, "\x1b[?1h"),
        (TermMode::APP_KEYPAD, "\x1b="),
        (TermMode::MOUSE_REPORT_CLICK, "\x1b[?1000h"),
        (TermMode::MOUSE_DRAG, "\x1b[?1002h"),
        (TermMode::MOUSE_MOTION, "\x1b[?1003h"),
        (TermMode::FOCUS_IN_OUT, "\x1b[?1004h"),
        (TermMode::UTF8_MOUSE, "\x1b[?1005h"),
        (TermMode::SGR_MOUSE, "\x1b[?1006h"),
        (TermMode::BRACKETED_PASTE, "\x1b[?2004h"),
        (TermMode::INSERT, "\x1b[4h"),
        (TermMode::LINE_FEED_NEW_LINE, "\x1b[20h"),
    ] {
        if mode.contains(flag) {
            out.push_str(on);
        }
    }
    for (flag, off) in [
        (TermMode::SHOW_CURSOR, "\x1b[?25l"),
        (TermMode::LINE_WRAP, "\x1b[?7l"),
        (TermMode::ALTERNATE_SCROLL, "\x1b[?1007l"),
    ] {
        if !mode.contains(flag) {
            out.push_str(off);
        }
    }
    let style = term.cursor_style();
    if style != CursorStyle::default() {
        let steady = usize::from(!style.blinking);
        let shape = match style.shape {
            CursorShape::Underline => 3,
            CursorShape::Beam => 5,
            _ => 1,
        };
        let _ = write!(out, "\x1b[{} q", shape + steady);
    }
    // Colors the program changed.
    for index in 0..=258 {
        if let Some(rgb) = term.colors()[index] {
            let _ = match index {
                0..256 => write!(out, "\x1b]4;{index};"),
                _ => write!(out, "\x1b]{};", index - 246),
            };
            let _ = write!(out, "rgb:{:02x}/{:02x}/{:02x}\x1b\\", rgb.r, rgb.g, rgb.b);
        }
    }
}

/// The end of the output so far, when a read cut an escape or a character in
/// half: the emulator holds it back, so it is on no screen yet.
#[derive(Default)]
pub struct Unfinished(Vec<u8>);

impl Unfinished {
    pub fn bytes(&self) -> &[u8] {
        &self.0
    }

    /// Follows output as it goes to the emulator.
    pub fn follow(&mut self, bytes: &[u8]) {
        let mut seen = self.0.len();
        let new = match memchr::memrchr(0x1b, bytes) {
            // An escape ends whatever was open before it.
            Some(at) => {
                self.0.clear();
                seen = 0;
                &bytes[at..]
            }
            None if self.0.is_empty() => &bytes[cut_character(bytes)..],
            None => bytes,
        };
        if new.is_empty() {
            return;
        }
        self.0.extend_from_slice(new);
        if self.0[0] != 0x1b {
            let from = cut_character(&self.0);
            self.0.drain(..from);
        } else if let Some(end) = escape_end(&self.0, seen) {
            // What follows is text.
            let from = end + cut_character(&self.0[end..]);
            self.0.drain(..from);
        }
    }
}

/// Where the escape at the start of `data` ends. None while more must come.
/// The first `seen` bytes were looked at before.
fn escape_end(data: &[u8], seen: usize) -> Option<usize> {
    let from = seen.max(2);
    let find = |ends: fn(u8) -> bool| {
        let at = data.get(from..)?.iter().position(|&byte| ends(byte) || matches!(byte, 0x18 | 0x1a))?;
        Some(from + at + 1)
    };
    match *data.get(1)? {
        b'[' => find(|byte| (0x40..=0x7e).contains(&byte)),
        b']' => find(|byte| byte == 0x07),
        // These end with an escape of their own.
        b'P' | b'X' | b'^' | b'_' => find(|_| false),
        0x20..=0x2f => find(|byte| (0x30..=0x7e).contains(&byte)),
        _ => Some(2),
    }
}

/// Where a character that is not whole yet starts, at the end of `text`;
/// the end when there is none.
fn cut_character(text: &[u8]) -> usize {
    let end = text.len();
    for at in (end.saturating_sub(3)..end).rev() {
        let whole = match text[at] {
            0x80..=0xbf => continue,
            0xc2..=0xdf => 2,
            0xe0..=0xef => 3,
            0xf0..=0xf4 => 4,
            _ => 1,
        };
        return if end - at < whole { at } else { end };
    }
    end
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::terminal::session::{GridSize, Listener};
    use alacritty_terminal::term::Config;
    use alacritty_terminal::vte::ansi::Processor;

    struct Screen {
        term: Term<Listener>,
        parser: Processor,
    }

    impl Screen {
        fn new(columns: usize, lines: usize) -> Self {
            let size = GridSize { columns, lines, ..GridSize::default() };
            Self {
                term: Term::new(Config::default(), &size, Listener::default()),
                parser: Processor::new(),
            }
        }

        fn feed(&mut self, bytes: &[u8]) {
            self.parser.advance(&mut self.term, bytes);
        }
    }

    /// All that shows, with how it looks, and all that steers what comes next.
    fn all(term: &mut Term<Listener>) -> String {
        let (top, bottom) = scrolling_lines(term);
        let grid = term.grid();
        let mut out = String::new();
        for line in -(grid.history_size() as i32)..grid.screen_lines() as i32 {
            let _ = write!(out, "{line}: ");
            for col in 0..grid.columns() {
                let cell = &grid[Line(line)][Column(col)];
                if is_blank(cell) {
                    out.push('.');
                    continue;
                }
                let _ = write!(
                    out,
                    "[{:?} {:?} {:?} {:?} {:?} {:?} {:?}]",
                    cell.c,
                    cell.fg,
                    cell.bg,
                    cell.flags - Flags::WRAPLINE,
                    cell.zerowidth(),
                    cell.underline_color(),
                    cell.hyperlink()
                );
            }
            if grid[Line(line)][Column(grid.columns() - 1)].flags.contains(Flags::WRAPLINE) {
                out.push('>');
            }
            out.push('\n');
        }
        let cursor = &grid.cursor;
        let _ = write!(
            out,
            "cursor {:?} waits={} {:?} {:?} {:?}\nmode {:?} lines {top}..{bottom} style {:?}",
            cursor.point,
            cursor.input_needs_wrap,
            cursor.template.fg,
            cursor.template.bg,
            cursor.template.flags,
            term.mode(),
            term.cursor_style()
        );
        for index in 0..=258 {
            if let Some(rgb) = term.colors()[index] {
                let _ = write!(out, "\ncolor {index} {rgb}");
            }
        }
        out
    }

    /// A copy made after `before` looks the same, and stays the same as
    /// `after` comes to both.
    fn follows(what: &str, columns: usize, lines: usize, before: &str, after: &str) {
        let mut real = Screen::new(columns, lines);
        real.feed(before.as_bytes());
        let was = all(&mut real.term);
        let mut out = String::new();
        screen(&mut out, &mut real.term, 10_000);
        assert_eq!(all(&mut real.term), was, "{what}: writing it down changed it");
        let mut copy = Screen::new(columns, lines);
        copy.feed(out.as_bytes());
        assert_eq!(all(&mut copy.term), was, "{what}: the copy, from {out:?}");
        for step in [after, "\x1b[?1049l", "\r\nend\x1b8x"] {
            real.feed(step.as_bytes());
            copy.feed(step.as_bytes());
            assert_eq!(all(&mut copy.term), all(&mut real.term), "{what}: after {step:?}");
        }
        let size = GridSize { columns: columns + 7, lines: lines + 2, ..GridSize::default() };
        real.term.resize(size);
        copy.term.resize(size);
        assert_eq!(all(&mut copy.term), all(&mut real.term), "{what}: at another size");
    }

    #[test]
    fn a_copy_shows_the_same_and_goes_on_the_same() {
        let many: String = (0..40).map(|n| format!("line {n}\r\n")).collect();
        for (what, before, after) in [
            ("nothing", "", "hello"),
            ("text", "one\r\ntwo\r\n\r\nthree", " more\r\n"),
            ("history", many.as_str(), "next\r\nand next"),
            ("a line that runs on", "0123456789012345678901234567890123456789\r\nx", "y"),
            ("wide characters", "a日本語日本語日本語日本語 e\u{301} 👍🏽\r\n", "日"),
            ("tabs", "a\tb\tc\r\n", "\td"),
            ("looks", "\x1b[1;3;31mred\x1b[0m \x1b[4:3;58;5;9mcurl\x1b[0m \x1b[38;2;1;2;3;48;5;200mrgb\x1b[7;9;2mx", "still"),
            ("a colored end of line", "\x1b[44mblue\x1b[K\r\nnext\x1b[0m\r\n", "a"),
            ("a colored line that runs on", "\x1b[41m0123456789012345678901234\x1b[0m\r\n", "b"),
            ("a link", "\x1b]8;id=a;https://example.com/x\x1b\\here\x1b]8;;\x1b\\ there", "!"),
            ("the cursor waits past the edge", "01234567890123456789", "z"),
            ("the cursor waits past the edge, wide", "012345678901234567日", "z"),
            ("lines that scroll", "\x1b[2;5r\x1b[3;4Hhere", "\r\n\r\n\r\n\r\nthere"),
            ("lines that scroll, counted from the first", "\x1b[2;5r\x1b[?6h\x1b[2;4Hhere", "\x1b[1;1Htop"),
            ("a saved cursor", "ab\x1b[32mc\x1b7\x1b[0m\r\n\r\nd", "\x1b8e"),
            ("line drawing", "\x1b(0lqk", "x"),
            ("a program with the screen", "shell\r\n$ vim\x1b[?1049h\x1b[2J\x1b[Hfile\x1b[5;3H\x1b[7mbar\x1b[0m\x1b[?25l", "\x1b[2;2Hmore"),
            ("a program that listens", "\x1b[?1h\x1b=\x1b[?1002h\x1b[?1006h\x1b[?2004h\x1b[?1004h\x1b[5 q", "x"),
            ("changed colors", "\x1b]4;3;rgb:10/20/30\x1b\\\x1b]11;rgb:01/02/03\x1b\\hi", "x"),
            ("typing that pushes text along", "abc\x1b[4h\r", "X"),
            ("no lines that run on", "\x1b[?7l0123456789012345678901234567890", "Q"),
        ] {
            follows(what, 20, 6, before, after);
        }
    }

    #[test]
    fn a_long_history_is_cut_from_the_top() {
        let mut real = Screen::new(20, 5);
        for n in 0..100 {
            real.feed(format!("line {n}\r\n").as_bytes());
        }
        let mut out = String::new();
        screen(&mut out, &mut real.term, 10);
        let mut copy = Screen::new(20, 5);
        copy.feed(out.as_bytes());
        assert_eq!(copy.term.grid().history_size(), 10);
        assert!(out.starts_with("line 86"), "{out:?}");
    }

    #[test]
    fn a_cut_escape_or_character_is_kept_until_it_is_whole() {
        let text = "plain é 日本 👍 \x1b[1;31mred\x1b[0m \x1b]2;a title é\x07 \x1b]8;id=q;x\x1b\\y \x1bPq12\x1b\\z \x1b(B \x1bM end";
        let bytes = text.as_bytes();
        for cut in 0..=bytes.len() {
            let mut unfinished = Unfinished::default();
            unfinished.follow(&bytes[..cut]);
            // What was held back, and the rest, read as if never cut: a
            // copy that starts here with an empty screen shows only what
            // comes after.
            let mut whole = Screen::new(60, 4);
            whole.feed(&bytes[..cut]);
            let mut out = String::new();
            screen(&mut out, &mut whole.term, 100);
            let mut copy = Screen::new(60, 4);
            copy.feed(out.as_bytes());
            copy.feed(unfinished.bytes());
            whole.feed(&bytes[cut..]);
            copy.feed(&bytes[cut..]);
            assert_eq!(all(&mut copy.term), all(&mut whole.term), "cut at {cut}: {:?}", unfinished.bytes());
            // Byte by byte comes to the same.
            let mut slowly = Unfinished::default();
            for byte in &bytes[..cut] {
                slowly.follow(std::slice::from_ref(byte));
            }
            assert_eq!(slowly.bytes(), unfinished.bytes(), "cut at {cut}");
        }
    }
}
