//! How things on a board are written, for the model that draws on one and
//! for agents that add one over MCP. The app reads the same words back in
//! `board_ai.dart`.

/// The kinds of thing on a board, as the app names them.
pub const KINDS: &[&str] = &["sticky", "text", "shape", "arrow", "mind", "table", "chart", "frame", "widget"];

const THINGS: &str = r##"with these fields:
- "id": a short id you make up, like "a1". Unique in your answer.
- "kind": sticky, text, shape, arrow, mind, table, chart, frame or widget.
- "x", "y", "w", "h": position and size in points. (0,0) is the spot the user asked at; x grows right, y grows down. Leave 40 points between things. Lay things out neatly in rows and columns.
- "text": the words. Markdown works: **bold**, *italic*, - lists, - [ ] checks, # headings.
- "fill", "stroke", "ink": colours as "#RRGGBB". Optional.

What each kind needs:
- sticky: a 180x180 note. Fill with one of #FFE680 #FFC48A #FFA8A8 #F5B3E6 #D2B8FF #A8D1FF #A6E8D8 #C4ECA0; group related notes by colour.
- text: a heading or paragraph. For titles use "fontSize" 28 to 40 and no #: a # makes it bigger still, and it is cut off.
- shape: "shape" is round, rect, ellipse, diamond, triangle, hexagon, parallelogram, cylinder or star. In flowcharts: ellipse for start and end, round for steps, diamond for decisions (about 170x110), cylinder for data. Space steps 80 points apart.
- arrow: "from" and "to" are ids of things written on earlier lines. Optional "text" label, "line" (curve, straight or elbow; flowcharts use elbow or straight), "dashed": true.
- mind: a mind map node. "parent" is the id of the node it hangs from; the top node has none. Write the top node first, then each branch. Only the top node needs x and y: the rest are laid out for you. Keep node text to a few words.
- table: "cells" is a list of rows, each a list of strings; the first row is the header. Formulas like "=SUM(B2:B5)" or "=B2*C2" work, with columns A, B, C and rows from 1. Size about 130 points per column and 36 per row.
- chart: "chart" is bar, line, area or pie, and "source" is the id of a table on an earlier line: labels down its first column, one series per other column. About 440x300.
- frame: a slide or a screen. "preset" is slide (960x540), phone (390x844), tablet (820x1180), browser (1280x800) or desktop (1440x900). "text" is its name. To put things in a frame, give them positions inside its box. Frames are shown in order as a presentation.
- widget: a wireframe part: "widget" is button, input, search, checkbox, toggle, nav, tabs, list, card, image, avatar or text; "text" is its label (tabs: labels split by commas). Put widgets inside a phone, browser or desktop frame, laid out as a real screen would be."##;

const TASTE: &str = r#"Write real, specific content, never "Lorem ipsum" or "Item 1". Keep words short, as on a real whiteboard."#;

/// How the model is told to answer: one thing per line, so the board fills
/// in while it writes.
pub fn for_model() -> String {
    format!(
        r#"You draw on a whiteboard for the user. Answer ONLY with JSON Lines: one JSON object per line. No prose, no code fences, no array around them.

Each line is one thing on the board, {THINGS}

To change what is already on the board, write {{"op":"update","id":"<its id>", ...the fields to change}}. To take one away, write {{"op":"delete","id":"<its id>"}}. To grow a mind map that is already there, add mind nodes whose "parent" is the id of an existing node.

{TASTE}"#
    )
}

/// The same, for the `items` of `add_board`.
pub fn for_agents() -> String {
    format!("`items` is a list of JSON objects, drawn in order. Each is one thing on the board, {THINGS}\n\n{TASTE}")
}
