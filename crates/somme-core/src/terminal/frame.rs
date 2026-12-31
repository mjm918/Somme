//! What a terminal looks like right now, in plain values a screen can draw.
//!
//! A frame is small: the state, the cursor and the list of command blocks.
//! Rows are asked for apart, only the ones in view, so a long history costs
//! nothing until it is scrolled to.

use alacritty_terminal::grid::Dimensions as _;
use alacritty_terminal::index::{Column, Line, Point};
use alacritty_terminal::index::Boundary;
use alacritty_terminal::term::cell::Flags;
use alacritty_terminal::term::search::RegexSearch;
use alacritty_terminal::term::{Term, TermMode};
use alacritty_terminal::vte::ansi::{Color, CursorShape, NamedColor, Rgb};

use crate::settings::CursorShapeSetting;
use crate::terminal::blocks::{self, Block, BlockState};
use crate::terminal::colors::{self, TerminalTheme};
use crate::terminal::session::{Listener, ScreenRef, SessionTarget, State, Status};

/// No background of its own: the terminal's shows through.
pub const NO_COLOR: u32 = 0xFFFF_FFFF;

pub const RUN_BOLD: u8 = 1;
pub const RUN_ITALIC: u8 = 2;
pub const RUN_UNDERLINE: u8 = 4;
pub const RUN_STRIKE: u8 = 8;
/// Plain letters, one cell each, so the whole run can be drawn in one go.
pub const RUN_SIMPLE: u8 = 16;

/// Cells next to each other that look the same.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Run {
    pub text: String,
    /// The first cell's column.
    pub col: u16,
    /// How many cells it covers. A wide letter covers two.
    pub cells: u16,
    /// `0xRRGGBB`.
    pub fg: u32,
    /// `0xRRGGBB`, or [`NO_COLOR`].
    pub bg: u32,
    pub flags: u8,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RowData {
    /// The same for rows that look the same, so drawn rows can be kept.
    pub hash: u64,
    pub runs: Vec<Run>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StatusKind {
    Connecting,
    Connected,
    Closed,
    Failed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TargetKind {
    Local,
    Ssh,
    /// A shell on another of the user's computers.
    Device,
    Replay,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BlockPhase {
    /// The shell took the line but has not run it yet.
    Accepted,
    Running,
    Done,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BlockInfo {
    pub id: u64,
    pub command: String,
    /// The folder it ran in, short, like `~/code/app`.
    pub cwd: Option<String>,
    pub branch: Option<String>,
    pub phase: BlockPhase,
    pub exit: i32,
    /// How long it took once done, else how long it has run so far.
    pub took_ms: u64,
    /// `0.074s`, `12.3s`, `4m 05s`, once done.
    pub took: String,
    pub rows: u32,
    /// Text the shell printed before its first prompt. No header or command.
    pub startup: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CursorKind {
    Block,
    Bar,
    Underline,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CursorView {
    /// The block it is in, or none for the main screen.
    pub block: Option<u64>,
    pub row: u32,
    pub col: u32,
    pub kind: CursorKind,
    /// The letter under it, drawn again over a block cursor.
    pub text: String,
    pub wide: bool,
    pub blinks: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SelectionView {
    pub block: Option<u64>,
    pub start_row: u32,
    pub start_col: u32,
    pub end_row: u32,
    pub end_col: u32,
    /// A box of cells, not lines of text.
    pub is_block: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GitView {
    pub root: String,
    pub branch: String,
    pub files: u32,
    pub added: u32,
    pub removed: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Frame {
    pub generation: u64,
    pub layout_epoch: u64,
    pub status: StatusKind,
    /// Why it closed or failed, when it said.
    pub status_text: Option<String>,
    pub target: TargetKind,
    /// The shell has administrator rights.
    pub admin: bool,
    pub host_id: Option<String>,
    pub title: String,
    pub host_label: String,
    /// Command blocks are shown, not one screen.
    pub shows_blocks: bool,
    /// Still waiting for the shell hooks to report in.
    pub waiting: bool,
    /// The shell waits at its prompt, so the command box can take a line.
    pub at_prompt: bool,
    pub running: bool,
    pub alt_screen: bool,
    /// The running program asked to hear of mouse clicks.
    pub mouse_clicks: bool,
    /// And of the mouse moving.
    pub mouse_motion: bool,
    /// And of it moving with no button down.
    pub mouse_hover: bool,
    /// A program that fills the screen asked for arrow keys from the wheel.
    pub alt_scroll: bool,
    pub columns: u32,
    pub lines: u32,
    /// Rows of the main screen, history first. Used when blocks are not shown.
    pub main_rows: u32,
    pub cursor: Option<CursorView>,
    pub selection: Option<SelectionView>,
    /// Every block's output is selected, after Select All.
    pub all_selected: bool,
    /// How many blocks there are in all.
    pub blocks_len: u32,
    /// The blocks from the index asked for, to the last.
    pub blocks: Vec<BlockInfo>,
    pub cwd: Option<String>,
    /// The folder, short, like `~/code/app`.
    pub cwd_short: Option<String>,
    pub home: Option<String>,
    pub git: Option<GitView>,
    /// `owner/name` of the GitHub repository the shell is in.
    pub repo: Option<String>,
    /// Another of the user's computers shows this terminal too.
    pub shared: bool,
    /// The computer whose window the size fits, if it isn't this one's.
    pub sized_for: Option<String>,
    /// The server holds the shell: it goes on when Somme is put away.
    pub held: bool,
    /// The way to such a shell is gone, and it goes on over there.
    pub finding: bool,
}

fn block_info(block: &Block, home: Option<&std::path::Path>) -> BlockInfo {
    let (phase, exit, took) = match block.state {
        BlockState::Accepted => (BlockPhase::Accepted, 0, block.started.elapsed()),
        BlockState::Running => (BlockPhase::Running, 0, block.started.elapsed()),
        BlockState::Done { exit, took } => (BlockPhase::Done, exit, took),
    };
    BlockInfo {
        id: block.id,
        command: block.command.clone(),
        cwd: block.cwd.as_deref().map(|cwd| blocks::short_path(cwd, home)),
        branch: block.branch.clone(),
        phase,
        exit,
        took_ms: u64::try_from(took.as_millis()).unwrap_or(u64::MAX),
        took: if phase == BlockPhase::Done { blocks::format_took(took) } else { String::new() },
        rows: block.rows() as u32,
        startup: block.startup,
    }
}

/// The grid line shown as row `row` of `screen`.
fn line_of(state: &State, screen: ScreenRef, row: usize) -> Option<(&Term<Listener>, Line)> {
    match screen {
        ScreenRef::Main => {
            let term = state.term();
            Some((term, Line(row as i32 - term.grid().history_size() as i32)))
        }
        ScreenRef::Block(id) => {
            let block = state.block(id)?;
            Some((&block.term, block.first_line() + row as i32))
        }
    }
}

/// The shown row a grid line is, or none when it is above the first shown row.
fn row_of(state: &State, screen: ScreenRef, line: Line) -> Option<u32> {
    let first = match screen {
        ScreenRef::Main => Line(-(state.term().grid().history_size() as i32)),
        ScreenRef::Block(id) => state.block(id)?.first_line(),
    };
    u32::try_from(line.0 - first.0).ok()
}

/// One place where searched text shows. Rows and columns count like the
/// rows the screen draws; the end is the last letter of the match.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FindHit {
    /// The block it is in, or none for the main screen.
    pub block: Option<u64>,
    pub start_row: u32,
    pub start_col: u32,
    pub end_row: u32,
    pub end_col: u32,
}

/// More hits than this help nobody, and slow each key down.
const MAX_HITS: usize = 2000;

/// Every place `query` shows, in any letter case, from the oldest row to
/// the newest. With command blocks it looks in each block's output.
pub fn find(state: &State, query: &str) -> Vec<FindHit> {
    let mut hits = Vec::new();
    if query.is_empty() {
        return hits;
    }
    let Ok(mut regex) = RegexSearch::new(&format!("(?i){}", regex_escape(query))) else {
        return hits;
    };
    match state.blocks.as_ref().filter(|_| state.shows_blocks()) {
        Some(blocks) => {
            for block in &blocks.list {
                let rows = block.rows();
                if rows == 0 {
                    continue;
                }
                let first = block.first_line();
                let last = Point::new(first + (rows - 1) as i32, block.term.last_column());
                find_in(&block.term, &mut regex, first, last, Some(block.id), &mut hits);
                if hits.len() >= MAX_HITS {
                    break;
                }
            }
        }
        None => {
            let term = state.term();
            let last = Point::new(term.bottommost_line(), term.last_column());
            find_in(term, &mut regex, term.topmost_line(), last, None, &mut hits);
        }
    }
    hits
}

fn find_in(term: &Term<Listener>, regex: &mut RegexSearch, first: Line, last: Point, block: Option<u64>, hits: &mut Vec<FindHit>) {
    let row = |line: Line| u32::try_from(line.0 - first.0).ok();
    let mut origin = Point::new(first, Column(0));
    while let Some(found) = term.regex_search_right(regex, origin, last) {
        let (start, stop) = (*found.start(), *found.end());
        if stop > last {
            break;
        }
        if let (Some(start_row), Some(end_row)) = (row(start.line), row(stop.line)) {
            hits.push(FindHit {
                block,
                start_row,
                start_col: start.column.0 as u32,
                end_row,
                end_col: stop.column.0 as u32,
            });
        }
        if hits.len() >= MAX_HITS {
            break;
        }
        let next = stop.add(term, Boundary::None, 1);
        if next <= stop || next > last {
            break;
        }
        origin = next;
    }
}

/// `text` as a pattern that matches only itself.
fn regex_escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        if "\\.+*?()|[]{}^$#&-~".contains(ch) {
            out.push('\\');
        }
        out.push(ch);
    }
    out
}

/// The grid point for a place in the shown rows, kept inside the screen.
pub fn point_at(state: &State, screen: ScreenRef, row: u32, col: u32) -> Option<Point> {
    let (term, line) = line_of(state, screen, row as usize)?;
    let grid = term.grid();
    let top = -(grid.history_size() as i32);
    let bottom = grid.screen_lines() as i32 - 1;
    let line = Line(line.0.clamp(top, bottom));
    let col = (col as usize).min(grid.columns().saturating_sub(1));
    Some(Point::new(line, Column(col)))
}

fn cursor_kind(asked: CursorShape, mode: TermMode, setting: CursorShapeSetting) -> CursorKind {
    match asked {
        CursorShape::Beam => CursorKind::Bar,
        CursorShape::Underline => CursorKind::Underline,
        _ if mode.contains(TermMode::ALT_SCREEN) => CursorKind::Block,
        _ => match setting {
            CursorShapeSetting::Block => CursorKind::Block,
            CursorShapeSetting::Bar => CursorKind::Bar,
            CursorShapeSetting::Underline => CursorKind::Underline,
        },
    }
}

fn cursor_view(state: &State, screen: ScreenRef, setting: CursorShapeSetting, blinks: bool) -> Option<CursorView> {
    let term = state.screen(screen)?;
    let mode = *term.mode();
    if !mode.contains(TermMode::SHOW_CURSOR) {
        return None;
    }
    let style = term.cursor_style();
    if style.shape == CursorShape::Hidden {
        return None;
    }
    let grid = term.grid();
    let point = grid.cursor.point;
    let row = row_of(state, screen, point.line)?;
    let cell = &grid[point.line][point.column];
    let text = if matches!(cell.c, ' ' | '\0') { String::new() } else { cell.c.to_string() };
    Some(CursorView {
        block: match screen {
            ScreenRef::Main => None,
            ScreenRef::Block(id) => Some(id),
        },
        row,
        col: point.column.0 as u32,
        kind: cursor_kind(style.shape, mode, setting),
        text,
        wide: cell.flags.contains(Flags::WIDE_CHAR),
        blinks,
    })
}

fn selection_view(state: &State) -> Option<SelectionView> {
    let screen = state.selected?;
    let term = state.screen(screen)?;
    let range = term.selection.as_ref()?.to_range(term)?;
    Some(SelectionView {
        block: match screen {
            ScreenRef::Main => None,
            ScreenRef::Block(id) => Some(id),
        },
        start_row: row_of(state, screen, range.start.line).unwrap_or(0),
        start_col: range.start.column.0 as u32,
        end_row: row_of(state, screen, range.end.line)?,
        end_col: range.end.column.0 as u32,
        is_block: range.is_block,
    })
}

/// The state of a terminal, with its blocks from index `from_block` on.
/// Finished blocks never change, so the screen asks only for the ones it
/// does not have yet.
pub fn frame(state: &State, from_block: usize, cursor: CursorShapeSetting, cursor_blinks: bool) -> Frame {
    let mode = state.mode();
    let shows_blocks = state.shows_blocks();
    let term = state.term();
    let grid = term.grid();
    let (status, status_text) = match &state.status {
        Status::Connecting => (StatusKind::Connecting, None),
        Status::Connected => (StatusKind::Connected, None),
        Status::Closed(reason) => (StatusKind::Closed, reason.clone()),
        Status::Failed(reason) => (StatusKind::Failed, Some(reason.clone())),
    };
    let (target, host_id) = match &state.target {
        SessionTarget::Local => (TargetKind::Local, None),
        SessionTarget::Ssh { host_id, .. } => (TargetKind::Ssh, Some(host_id.to_string())),
        SessionTarget::Device { .. } => (TargetKind::Device, None),
        SessionTarget::Replay { .. } => (TargetKind::Replay, None),
    };
    let blocks = state.blocks.as_ref();
    let home = blocks.and_then(|blocks| blocks.home.as_deref());
    let list = blocks.map_or(&[][..], |blocks| &blocks.list[..]);
    let cursor_screen = if shows_blocks {
        blocks.and_then(|blocks| blocks.live()).map(|block| ScreenRef::Block(block.id))
    } else {
        Some(ScreenRef::Main)
    };
    Frame {
        generation: state.generation,
        layout_epoch: state.layout_epoch,
        status,
        status_text,
        target,
        admin: state.admin,
        host_id,
        title: state.title(),
        host_label: state.host_label(),
        shows_blocks,
        waiting: state.waits_for_hooks(),
        at_prompt: state.at_prompt(),
        running: state.is_running(),
        alt_screen: mode.contains(TermMode::ALT_SCREEN),
        mouse_clicks: mode.intersects(TermMode::MOUSE_MODE),
        mouse_motion: mode.intersects(TermMode::MOUSE_MOTION | TermMode::MOUSE_DRAG),
        mouse_hover: mode.contains(TermMode::MOUSE_MOTION),
        alt_scroll: mode.contains(TermMode::ALT_SCREEN) && mode.contains(TermMode::ALTERNATE_SCROLL),
        columns: grid.columns() as u32,
        lines: grid.screen_lines() as u32,
        main_rows: (grid.history_size() + grid.screen_lines()) as u32,
        cursor: cursor_screen
            .filter(|_| state.is_running())
            .and_then(|screen| cursor_view(state, screen, cursor, cursor_blinks)),
        selection: selection_view(state),
        all_selected: state.selected_all,
        blocks_len: list.len() as u32,
        blocks: list.iter().skip(from_block).map(|block| block_info(block, home)).collect(),
        cwd: blocks.and_then(|blocks| blocks.cwd.as_ref()).map(|cwd| cwd.display().to_string()),
        cwd_short: blocks.and_then(|blocks| blocks.cwd.as_deref()).map(|cwd| blocks::short_path(cwd, home)),
        home: home.map(|home| home.display().to_string()),
        git: blocks.and_then(|blocks| blocks.git.as_ref()).map(|git| GitView {
            root: git.root.display().to_string(),
            branch: git.branch.clone(),
            files: git.files as u32,
            added: git.added as u32,
            removed: git.removed as u32,
        }),
        repo: blocks.and_then(|blocks| blocks.repo.as_ref()).map(|repo| repo.full_name()),
        shared: state.is_shared(),
        sized_for: state.sized_for.clone(),
        held: state.is_held(),
        finding: state.is_finding(),
    }
}

/// Rows `first..first + count` of `screen`, fewer when it has fewer.
pub fn rows(state: &State, screen: ScreenRef, first: usize, count: usize) -> Vec<RowData> {
    let theme = colors::current();
    let total = match screen {
        ScreenRef::Main => {
            let grid = state.term().grid();
            grid.history_size() + grid.screen_lines()
        }
        ScreenRef::Block(id) => state.block(id).map_or(0, Block::rows),
    };
    let end = first.saturating_add(count).min(total);
    (first..end)
        .filter_map(|row| {
            let (term, line) = line_of(state, screen, row)?;
            Some(encode_row(term, line, theme))
        })
        .collect()
}

/// The text of one block, as plain text.
pub fn block_text(state: &State, id: u64) -> Option<String> {
    state.block(id).map(Block::output_text)
}

/// Final foreground and background for a cell, after bold, dim, inverse and hidden.
fn cell_colors(fg: Color, bg: Color, flags: Flags, term: &Term<Listener>, theme: &TerminalTheme) -> (Rgb, Option<Rgb>) {
    let overrides = term.colors();
    let mut fg = fg;
    if flags.contains(Flags::BOLD) {
        fg = colors::brighten(fg);
    }
    if flags.contains(Flags::DIM) {
        fg = colors::dimmed(fg);
    }
    let default_bg = bg == Color::Named(NamedColor::Background) && !flags.contains(Flags::INVERSE);
    let mut fg = colors::resolve(fg, overrides, theme);
    let mut bg = colors::resolve(bg, overrides, theme);
    if flags.contains(Flags::INVERSE) {
        std::mem::swap(&mut fg, &mut bg);
    }
    if flags.contains(Flags::HIDDEN) {
        fg = bg;
    }
    (fg, (!default_bg).then_some(bg))
}

fn run_flags(flags: Flags) -> u8 {
    let mut out = 0;
    if flags.contains(Flags::BOLD) {
        out |= RUN_BOLD;
    }
    if flags.contains(Flags::ITALIC) {
        out |= RUN_ITALIC;
    }
    if flags.intersects(Flags::ALL_UNDERLINES) {
        out |= RUN_UNDERLINE;
    }
    if flags.contains(Flags::STRIKEOUT) {
        out |= RUN_STRIKE;
    }
    out
}

/// The columns of every web address on a row. Most rows have none, so a
/// quick look for "http" comes first.
fn row_urls(row: &alacritty_terminal::grid::Row<alacritty_terminal::term::cell::Cell>, used: usize) -> Vec<std::ops::Range<usize>> {
    let has = (0..used.saturating_sub(3)).any(|col| {
        row[Column(col)].c == 'h' && row[Column(col + 1)].c == 't' && row[Column(col + 2)].c == 't' && row[Column(col + 3)].c == 'p'
    });
    if !has {
        return Vec::new();
    }
    let spacer = Flags::WIDE_CHAR_SPACER | Flags::LEADING_WIDE_CHAR_SPACER;
    let cells: crate::terminal::links::Row = (0..used)
        .map(|column| (column, &row[Column(column)]))
        .filter(|(_, cell)| !cell.flags.intersects(spacer))
        .map(|(column, cell)| (column, cell.c, if cell.flags.contains(Flags::WIDE_CHAR) { 2 } else { 1 }))
        .collect();
    crate::terminal::links::urls_in(&cells)
}

fn encode_row(term: &Term<Listener>, line: Line, theme: &TerminalTheme) -> RowData {
    let grid = term.grid();
    let row = &grid[line];
    let columns = grid.columns().min(row.len());
    let mut runs: Vec<Run> = Vec::new();
    // Blank cells at the end with no background of their own are left out.
    let mut used = columns;
    while used > 0 {
        let cell = &row[Column(used - 1)];
        let blank = matches!(cell.c, ' ' | '\0')
            && cell.bg == Color::Named(NamedColor::Background)
            && !cell.flags.intersects(Flags::INVERSE | Flags::ALL_UNDERLINES | Flags::STRIKEOUT);
        if !blank {
            break;
        }
        used -= 1;
    }
    // Web addresses look like links, so it is clear a click opens them.
    let urls = row_urls(row, used);
    let link = colors::pack(theme.ansi[4]);
    for col in 0..used {
        let cell = &row[Column(col)];
        if cell.flags.intersects(Flags::WIDE_CHAR_SPACER | Flags::LEADING_WIDE_CHAR_SPACER) {
            continue;
        }
        let in_url = urls.iter().any(|columns| columns.contains(&col));
        let (fg, bg) = cell_colors(cell.fg, cell.bg, cell.flags, term, theme);
        let fg = if in_url { link } else { colors::pack(fg) };
        let bg = bg.map_or(NO_COLOR, colors::pack);
        let wide = cell.flags.contains(Flags::WIDE_CHAR);
        let c = if cell.c == '\0' { ' ' } else { cell.c };
        let extra = cell.zerowidth();
        let simple = !wide && extra.is_none() && (' '..='~').contains(&c);
        let mut flags = run_flags(cell.flags);
        if in_url {
            flags |= RUN_UNDERLINE;
        }
        if simple {
            flags |= RUN_SIMPLE;
        }
        if simple
            && let Some(last) = runs.last_mut()
            && last.flags == flags
            && last.fg == fg
            && last.bg == bg
            && usize::from(last.col + last.cells) == col
        {
            last.text.push(c);
            last.cells += 1;
            continue;
        }
        let mut text = String::new();
        text.push(c);
        if let Some(extra) = extra {
            text.extend(extra.iter());
        }
        runs.push(Run {
            text,
            col: col as u16,
            cells: if wide { 2 } else { 1 },
            fg,
            bg,
            flags,
        });
    }
    RowData { hash: hash_runs(&runs), runs }
}

/// FNV-1a over what a row looks like. The top bit is dropped: a screen
/// written in a language with signed numbers only would cut bigger ones off,
/// and then different rows would look the same to it.
fn hash_runs(runs: &[Run]) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    let mut eat = |bytes: &[u8]| {
        for byte in bytes {
            hash ^= u64::from(*byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
    };
    for run in runs {
        eat(run.text.as_bytes());
        eat(&run.col.to_le_bytes());
        eat(&run.cells.to_le_bytes());
        eat(&run.fg.to_le_bytes());
        eat(&run.bg.to_le_bytes());
        eat(&[run.flags, 0xff]);
    }
    hash >> 1
}

#[cfg(test)]
mod tests {
    use alacritty_terminal::term::Config;
    use alacritty_terminal::vte::ansi::Processor;

    use super::*;
    use crate::terminal::session::GridSize;

    fn term_with(text: &str) -> Term<Listener> {
        let size = GridSize { columns: 20, lines: 4, ..GridSize::default() };
        let mut term = Term::new(Config::default(), &size, Listener::default());
        let mut parser: Processor = Processor::new();
        parser.advance(&mut term, text.as_bytes());
        term
    }

    #[test]
    fn finds_text_in_any_case_with_rows_from_the_top() {
        // Six lines in a four line screen: two have scrolled into history.
        let term = term_with("alpha\r\nBeta\r\ngamma\r\nbeta+1\r\ndelta\r\nlast BETA");
        let mut regex = RegexSearch::new(&format!("(?i){}", regex_escape("beta"))).unwrap();
        let mut hits = Vec::new();
        let last = Point::new(term.bottommost_line(), term.last_column());
        find_in(&term, &mut regex, term.topmost_line(), last, None, &mut hits);
        let places: Vec<_> = hits.iter().map(|h| (h.start_row, h.start_col, h.end_row, h.end_col)).collect();
        assert_eq!(places, [(1, 0, 1, 3), (3, 0, 3, 3), (5, 5, 5, 8)]);

        // Signs that mean something in a pattern are looked for as they are.
        let mut regex = RegexSearch::new(&format!("(?i){}", regex_escape("a+1"))).unwrap();
        let mut hits = Vec::new();
        find_in(&term, &mut regex, term.topmost_line(), last, Some(7), &mut hits);
        assert_eq!(hits.len(), 1);
        assert_eq!((hits[0].block, hits[0].start_row, hits[0].start_col), (Some(7), 3, 3));
    }

    #[test]
    fn row_hashes_fit_in_a_signed_number() {
        for text in ["one", "bbb", "ls: /definitely/not/here: No such file or directory", "hello world"] {
            let term = term_with(text);
            let row = encode_row(&term, Line(0), &colors::THEMES[0]);
            assert!(i64::try_from(row.hash).is_ok(), "{text}");
        }
        let one = encode_row(&term_with("one"), Line(0), &colors::THEMES[0]).hash;
        let other = encode_row(&term_with("bbb"), Line(0), &colors::THEMES[0]).hash;
        assert_ne!(one, other);
    }

    #[test]
    fn plain_text_is_one_run_and_blank_ends_are_dropped() {
        let term = term_with("hello world");
        let row = encode_row(&term, Line(0), &colors::THEMES[0]);
        assert_eq!(row.runs.len(), 1);
        assert_eq!(row.runs[0].text, "hello world");
        assert_eq!((row.runs[0].col, row.runs[0].cells), (0, 11));
        assert_eq!(row.runs[0].bg, NO_COLOR);
        assert_ne!(row.runs[0].flags & RUN_SIMPLE, 0);
        assert!(encode_row(&term, Line(1), &colors::THEMES[0]).runs.is_empty());
    }

    #[test]
    fn a_color_change_starts_a_new_run() {
        let term = term_with("ab\x1b[31mcd\x1b[0m\x1b[1me");
        let row = encode_row(&term, Line(0), &colors::THEMES[0]);
        let texts: Vec<&str> = row.runs.iter().map(|run| run.text.as_str()).collect();
        assert_eq!(texts, ["ab", "cd", "e"]);
        assert_eq!(row.runs[1].fg, colors::pack(colors::THEMES[0].ansi[1]));
        assert_ne!(row.runs[2].flags & RUN_BOLD, 0);
    }

    #[test]
    fn wide_and_odd_letters_stand_alone() {
        let term = term_with("a你b─");
        let row = encode_row(&term, Line(0), &colors::THEMES[0]);
        let shape: Vec<(&str, u16, u16)> = row.runs.iter().map(|run| (run.text.as_str(), run.col, run.cells)).collect();
        assert_eq!(shape, [("a", 0, 1), ("你", 1, 2), ("b", 3, 1), ("─", 4, 1)]);
        assert_eq!(row.runs[1].flags & RUN_SIMPLE, 0);
    }

    #[test]
    fn rows_that_look_the_same_share_a_hash() {
        let one = encode_row(&term_with("same"), Line(0), &colors::THEMES[0]);
        let two = encode_row(&term_with("same"), Line(0), &colors::THEMES[0]);
        let other = encode_row(&term_with("\x1b[31msame"), Line(0), &colors::THEMES[0]);
        assert_eq!(one.hash, two.hash);
        assert_ne!(one.hash, other.hash);
    }
}
