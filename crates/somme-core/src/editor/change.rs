//! Changes to a whole file at once: the text tools, and a big paste. They
//! are worked out here, away from the screen. One may make a file too much
//! for the code editor, which then hands it to the one for big files.

use std::ops::Range;

use ropey::Rope;

use super::big::{BigText, byte_at};
use super::text::{Kind, too_much};
use super::tools::Tool;

/// A place in the code editor's text: a line, and UTF-16 units into it.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Spot {
    pub line: usize,
    pub at: usize,
}

pub enum How {
    Tool(Tool),
    Paste(String),
}

/// A change the code editor is about to make.
pub struct Change {
    /// The text before it, with the line breaks it is saved with.
    pub text: String,
    /// What it changes. None for all of the text.
    pub range: Option<(Spot, Spot)>,
    /// Where the cursor is. It stays there when a tool changes everything.
    pub cursor: Spot,
    pub how: How,
    pub kind: Kind,
    /// The text was changed before, and not saved.
    pub dirty: bool,
}

pub enum Changed {
    /// Nothing changes.
    Same,
    /// What to put there. The file stays in the code editor.
    Text(String),
    /// The whole text, changed. One undo takes the change back.
    Big(BigText),
}

/// Works out a change, or why it can't be made.
pub fn make(change: Change) -> Result<Changed, String> {
    let Change { text, range, cursor, how, kind, dirty } = change;
    let range = range.map_or(0..text.len(), |(from, to)| offset(&text, from)..offset(&text, to));
    let (new, tool) = match how {
        How::Tool(tool) => (tool.apply(&text[range.clone()])?, true),
        How::Paste(new) => (new, false),
    };
    // The code editor gives every line the file's own line break. So here,
    // whatever a paste brings.
    let new = if new.contains('\r') { new.replace("\r\n", "\n").replace('\r', "\n") } else { new };
    let put = with_breaks(new, if text.contains("\r\n") { "\r\n" } else if text.contains('\r') { "\r" } else { "\n" });
    if put == text[range.clone()] {
        return Ok(Changed::Same);
    }
    let made = [&text[..range.start], &put, &text[range.end..]].concat();
    if !too_much(&made, kind) {
        return Ok(Changed::Text(put));
    }
    let end = range.start + put.len();
    let select = if !tool {
        end..end
    } else if range == (0..text.len()) {
        let at = offset(&made, cursor);
        at..at
    } else {
        range.start..end
    };
    let mut big = BigText::from_text(&text);
    big.select(range.start, range.len());
    big.put(Rope::from(made), Some(select));
    if dirty {
        big.never_saved();
    }
    Ok(Changed::Big(big))
}

/// The byte a place is at. The code editor ends a line at `\r\n`, at `\n`
/// and at a lone `\r`.
fn offset(text: &str, spot: Spot) -> usize {
    let bytes = text.as_bytes();
    let mut start = 0;
    for _ in 0..spot.line {
        let Some(end) = memchr::memchr2(b'\n', b'\r', &bytes[start..]) else {
            return bytes.len();
        };
        start += end + if bytes[start + end..].starts_with(b"\r\n") { 2 } else { 1 };
    }
    let end = memchr::memchr2(b'\n', b'\r', &bytes[start..]).map_or(bytes.len(), |end| start + end);
    start + byte_at(&text[start..end], spot.at)
}

/// `new` with the line breaks of the file it goes in, unless it brings its own.
fn with_breaks(new: String, breaks: &str) -> String {
    if breaks == "\n" || new.contains('\r') { new } else { new.replace('\n', breaks) }
}

/// A new text, and what is selected in it. With None the cursor stays.
pub type Made = (Rope, Option<Range<usize>>);

/// Runs a tool over a part of a big text. None when nothing changes.
pub fn with_tool(text: &Rope, range: Range<usize>, tool: Tool) -> Result<Option<Made>, String> {
    let old = text.slice(range.clone()).to_string();
    let new = tool.apply(&old)?;
    let crlf = new.contains('\n') && text.chunks().any(|chunk| chunk.contains("\r\n"));
    let new = with_breaks(new, if crlf { "\r\n" } else { "\n" });
    if new == old {
        return Ok(None);
    }
    if range == (0..text.len()) {
        return Ok(Some((Rope::from(new), None)));
    }
    let mut text = text.clone();
    text.remove(range.clone());
    text.insert(range.start, &new);
    Ok(Some((text, Some(range.start..range.start + new.len()))))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn change(text: &str, how: How) -> Change {
        Change {
            text: text.into(),
            range: None,
            cursor: Spot::default(),
            how,
            kind: Kind::Plain,
            dirty: false,
        }
    }

    fn spot(line: usize, at: usize) -> Spot {
        Spot { line, at }
    }

    #[test]
    fn a_small_change_goes_back_to_the_code_editor() {
        let Ok(Changed::Text(text)) = make(change("[1,2]", How::Tool(Tool::FormatJson))) else { panic!() };
        assert_eq!(text, "[\n  1,\n  2\n]");
        assert!(matches!(make(change("[1,2]", How::Tool(Tool::MinifyJson))), Ok(Changed::Same)));
        assert!(make(change("[1,", How::Tool(Tool::FormatJson))).is_err());
        // Only what is picked.
        let picked = Change {
            range: Some((spot(1, 2), spot(1, 7))),
            ..change("x\né [1,2] y", How::Tool(Tool::FormatJson))
        };
        assert!(matches!(make(picked), Ok(Changed::Text(text)) if text.starts_with("[\n")));
    }

    #[test]
    fn format_json_may_hand_the_file_to_the_big_editor() {
        let numbers = (0..30_000).map(|n| n.to_string()).collect::<Vec<_>>().join(",");
        let text = format!("[{numbers}]\r\n");
        let Ok(Changed::Big(mut big)) = make(Change {
            cursor: spot(0, 1),
            ..change(&text, How::Tool(Tool::FormatJson))
        }) else {
            panic!("30,000 lines are too much for the code editor")
        };
        assert_eq!((big.lines(), big.cursor_position(), big.dirty()), (30_003, (0, 1), true));
        assert!(big.text().to_string().starts_with("[\r\n  0,\r\n  1,"), "it keeps its line breaks");
        big.undo();
        assert_eq!((big.text().to_string(), big.dirty()), (text, false));
    }

    #[test]
    fn a_big_paste_goes_where_the_selection_was() {
        let paste = "line\n".repeat(30_000);
        let Ok(Changed::Big(mut big)) = make(Change {
            range: Some((spot(0, 1), spot(1, 2))),
            dirty: true,
            ..change("ab\n🙂cd", How::Paste(paste.clone()))
        }) else {
            panic!("it is too much for the code editor")
        };
        assert_eq!(big.text().to_string(), format!("a{paste}cd"));
        assert_eq!(big.cursor_position(), (30_000, 0));
        big.undo();
        assert_eq!((big.text().to_string().as_str(), big.selected_text().as_str()), ("ab\n🙂cd", "b\n🙂"));
        assert!(big.dirty(), "it was changed before");
        // It takes on the line breaks of the file.
        for (file, breaks) in [("a\nb", "\n"), ("a\r\nb", "\r\n")] {
            for paste in ["x\r\ny\r", "x\ny\n"] {
                let cursor = (spot(1, 1), spot(1, 1));
                let small = Change { range: Some(cursor), ..change(file, How::Paste(paste.into())) };
                assert!(matches!(make(small), Ok(Changed::Text(text)) if text == format!("x{breaks}y{breaks}")));
                let large = Change { range: Some(cursor), ..change(file, How::Paste(paste.repeat(30_000))) };
                let Ok(Changed::Big(big)) = make(large) else { panic!("it is too much") };
                assert_eq!(big.text().to_string(), format!("a{breaks}b{}", format!("x{breaks}y{breaks}").repeat(30_000)));
            }
        }
    }

    #[test]
    fn places_are_counted_as_the_code_editor_does() {
        let text = "a\r\n🙂é!\rb\n\nc";
        let at = |line, units| offset(text, spot(line, units));
        assert_eq!([at(0, 0), at(0, 9), at(1, 0), at(1, 2), at(1, 3), at(1, 9)], [0, 1, 3, 7, 9, 10]);
        assert_eq!([at(2, 1), at(3, 0), at(4, 1), at(5, 0)], [12, 13, 15, 15]);
    }

    #[test]
    fn what_is_laid_out_already_stays_with_its_line_breaks() {
        let text = "[\r\n  1,\r\n  2\r\n]";
        assert!(matches!(make(change(text, How::Tool(Tool::FormatJson))), Ok(Changed::Same)));
        let rope = Rope::from(text);
        assert!(with_tool(&rope, 0..rope.len(), Tool::FormatJson).unwrap().is_none());
        let rope = Rope::from("x\r\n[1]");
        let (made, _) = with_tool(&rope, 3..6, Tool::FormatJson).unwrap().unwrap();
        assert_eq!(made.to_string(), "x\r\n[\r\n  1\r\n]");
    }

    #[test]
    fn a_tool_changes_a_big_text_or_a_part_of_it() {
        let text = Rope::from("é [1,2] x");
        let (made, select) = with_tool(&text, 3..8, Tool::FormatJson).unwrap().unwrap();
        assert_eq!((made.to_string().as_str(), select), ("é [\n  1,\n  2\n] x", Some(3..15)));
        assert!(with_tool(&text, 3..8, Tool::MinifyJson).unwrap().is_none());
        assert!(with_tool(&text, 0..text.len(), Tool::FormatJson).is_err());
    }
}
