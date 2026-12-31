//! Files too big for the code editor. Their text stays in the core, and
//! the app asks only for the lines on screen, so a log of a gigabyte is as
//! smooth as a short note.

use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Arc;

use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use somme_core::editor::big::{self, BigText, Delete, Move, Query};
use somme_core::editor::{change, text};

use super::app::ApiError;
use super::editor::{disk_of, refusal, run_jq, JqOutcome, TextTool};

/// The big files open in an editor, by the number the app knows each by.
static OPEN: Mutex<Option<HashMap<u64, Arc<Mutex<BigText>>>>> = Mutex::new(None);
static NEXT: AtomicU64 = AtomicU64::new(1);
/// The searches still running, by the number the app gave each.
static SEARCHES: Mutex<Option<HashMap<u64, Arc<AtomicBool>>>> = Mutex::new(None);

/// Keeps a big file's text, and gives the number to ask for it by.
#[frb(ignore)]
pub(crate) fn big_keep(text: BigText) -> u64 {
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    OPEN.lock().get_or_insert_with(HashMap::new).insert(id, Arc::new(Mutex::new(text)));
    id
}

fn kept(id: u64) -> Option<Arc<Mutex<BigText>>> {
    OPEN.lock().as_ref()?.get(&id).cloned()
}

/// Changes the text or the cursor, and says where things are after.
fn change(id: u64, act: impl FnOnce(&mut BigText)) -> Option<BigState> {
    let kept = kept(id)?;
    let mut text = kept.lock();
    act(&mut text);
    Some(state(&text))
}

fn small(count: usize) -> u32 {
    u32::try_from(count).unwrap_or(u32::MAX)
}

/// Where a big file's cursor is, and what can be done with it.
pub struct BigState {
    pub lines: u32,
    /// The cursor's line, counting from zero.
    pub cursor_line: u32,
    /// The cursor's place in its line, in characters.
    pub cursor_char: u32,
    /// The cursor's column on screen: a tab is four.
    pub cursor_column: u32,
    /// Some text is selected.
    pub selected: bool,
    /// Changed since it was last saved.
    pub dirty: bool,
    pub can_undo: bool,
    pub can_redo: bool,
    /// Goes up with each change to the text.
    pub changes: u64,
    pub bytes: u64,
    /// Bytes of the selection, and the lines it starts and ends on.
    pub selected_bytes: u64,
    pub from_line: u32,
    pub to_line: u32,
}

fn state(text: &BigText) -> BigState {
    let (line, at) = text.cursor_position();
    let (from, to) = text.selected_lines();
    BigState {
        lines: small(text.lines()),
        cursor_line: small(line),
        cursor_char: small(at),
        cursor_column: small(text.cursor_column()),
        selected: !text.selection().is_empty(),
        dirty: text.dirty(),
        can_undo: text.can_undo(),
        can_redo: text.can_redo(),
        changes: text.changes(),
        bytes: text.len() as u64,
        selected_bytes: text.selection().len() as u64,
        from_line: small(from),
        to_line: small(to),
    }
}

/// One line as the screen shows it. Places in `text` are in UTF-16 units,
/// as the app counts them.
pub struct BigRow {
    /// The line, counting from zero.
    pub line: u32,
    /// The laid out part, with tabs as spaces.
    pub text: String,
    /// Columns before the laid out part. Not zero only far into a long line.
    pub skip: u32,
    /// The selected part, or -1 for both when none of it is.
    pub sel_start: i32,
    pub sel_end: i32,
    /// The line break after it is selected.
    pub sel_break: bool,
    /// Where the cursor is, or -1 when it is not on this line.
    pub caret: i32,
    /// What the find bar found: a start and an end for each.
    pub hits: Vec<u32>,
}

fn signed(at: usize) -> i32 {
    i32::try_from(at).unwrap_or(i32::MAX)
}

#[frb(sync)]
pub fn big_state(id: u64) -> Option<BigState> {
    change(id, |_| {})
}

/// What the find bar looks for.
pub struct BigQuery {
    pub text: String,
    /// Capital and small letters are not the same.
    pub match_case: bool,
    /// `text` is a regular expression.
    pub pattern: bool,
}

impl From<BigQuery> for Query {
    fn from(query: BigQuery) -> Self {
        Self { text: query.text, case: query.match_case, pattern: query.pattern }
    }
}

/// Whether a query can be looked for. False for a pattern that is not valid.
#[frb(sync)]
pub fn big_query_ok(query: BigQuery) -> bool {
    Query::from(query).finder().is_some()
}

/// The lines from `first` on, `count` of them at most. `skip` columns are
/// off screen to the left and `take` fit across; `query` is what the find
/// bar looks for.
#[frb(sync)]
pub fn big_rows(id: u64, first: u32, count: u32, skip: u32, take: u32, query: Option<BigQuery>) -> Vec<BigRow> {
    let Some(kept) = kept(id) else { return Vec::new() };
    let query = query.map(Query::from);
    let text = kept.lock();
    text.rows(first as usize, count as usize, skip as usize, take as usize, query.as_ref())
        .into_iter()
        .map(|row| BigRow {
            line: small(row.line),
            skip: small(row.skip),
            sel_start: row.selected.map_or(-1, |(from, _)| signed(from)),
            sel_end: row.selected.map_or(-1, |(_, to)| signed(to)),
            sel_break: row.break_selected,
            caret: row.caret.map_or(-1, signed),
            hits: row.hits.iter().flat_map(|(from, to)| [small(*from), small(*to)]).collect(),
            text: row.text,
        })
        .collect()
}

/// Where the cursor can go with a key.
pub enum BigMove {
    Left,
    Right,
    WordLeft,
    WordRight,
    LineStart,
    LineEnd,
    Up,
    Down,
    PageUp,
    PageDown,
    Start,
    End,
}

/// Moves the cursor as a key does. With `select` the selection grows.
/// `page` is how many rows a page key moves by.
#[frb(sync)]
pub fn big_move(id: u64, to: BigMove, select: bool, page: u32) -> Option<BigState> {
    let to = match to {
        BigMove::Left => Move::Left,
        BigMove::Right => Move::Right,
        BigMove::WordLeft => Move::WordLeft,
        BigMove::WordRight => Move::WordRight,
        BigMove::LineStart => Move::LineStart,
        BigMove::LineEnd => Move::LineEnd,
        BigMove::Up => Move::Up,
        BigMove::Down => Move::Down,
        BigMove::PageUp => Move::PageUp(page as usize),
        BigMove::PageDown => Move::PageDown(page as usize),
        BigMove::Start => Move::Start,
        BigMove::End => Move::End,
    };
    change(id, |text| text.step(to, select))
}

/// What a key deletes when nothing is selected.
pub enum BigDelete {
    Back,
    Forward,
    WordBack,
    WordForward,
    /// From the cursor back to the start of its line.
    LineBack,
}

#[frb(sync)]
pub fn big_delete(id: u64, how: BigDelete) -> Option<BigState> {
    let how = match how {
        BigDelete::Back => Delete::Back,
        BigDelete::Forward => Delete::Forward,
        BigDelete::WordBack => Delete::WordBack,
        BigDelete::WordForward => Delete::WordForward,
        BigDelete::LineBack => Delete::LineBack,
    };
    change(id, |text| text.delete(how))
}

/// Puts text where the cursor or the selection is. `typed` text joins what
/// was typed just before, so one undo takes it all back.
#[frb(sync)]
pub fn big_insert(id: u64, text: String, typed: bool) -> Option<BigState> {
    change(id, |big| big.insert(&text, typed))
}

#[frb(sync)]
pub fn big_undo(id: u64) -> Option<BigState> {
    change(id, BigText::undo)
}

#[frb(sync)]
pub fn big_redo(id: u64) -> Option<BigState> {
    change(id, BigText::redo)
}

#[frb(sync)]
pub fn big_select_all(id: u64) -> Option<BigState> {
    change(id, BigText::select_all)
}

/// Lets go of the selection, leaving the cursor where it is.
#[frb(sync)]
pub fn big_deselect(id: u64) -> Option<BigState> {
    change(id, BigText::deselect)
}

/// A click `at` UTF-16 units into the laid out part of `line`, as
/// [`big_rows`] gave it for the same `skip` and `take`. Once puts the
/// cursor there, twice picks the word, three times the line. With `extend`
/// the selection reaches to there.
#[frb(sync)]
pub fn big_click(id: u64, line: u32, at: u32, skip: u32, take: u32, count: u8, extend: bool) -> Option<BigState> {
    change(id, |text| text.click(line as usize, at as usize, skip as usize, take as usize, count, extend))
}

/// The pointer moved with the button down: the selection reaches to there.
#[frb(sync)]
pub fn big_drag(id: u64, line: u32, at: u32, skip: u32, take: u32) -> Option<BigState> {
    change(id, |text| text.drag(line as usize, at as usize, skip as usize, take as usize))
}

/// Takes hold of the selection's start, or of its end: [`big_drag`] moves
/// that one, and the other stays.
#[frb(sync)]
pub fn big_hold(id: u64, start: bool) -> Option<BigState> {
    change(id, |text| text.hold(start))
}

/// Puts the cursor at the start of `line`, counting from 1.
#[frb(sync)]
pub fn big_go_to_line(id: u64, line: u32) -> Option<BigState> {
    change(id, |text| text.go_to_line(line as usize))
}

/// The selected text, for the clipboard. None when nothing is selected.
pub async fn big_copy(id: u64) -> Option<String> {
    let kept = kept(id)?;
    let (text, range) = {
        let text = kept.lock();
        (text.text().clone(), text.selection())
    };
    if range.is_empty() {
        return None;
    }
    tokio::task::spawn_blocking(move || text.slice(range).to_string()).await.ok()
}

/// Takes the selected text out and gives it, for the clipboard.
pub async fn big_cut(id: u64) -> Option<String> {
    let kept = kept(id)?;
    tokio::task::spawn_blocking(move || kept.lock().cut()).await.ok().flatten()
}

/// A short selection on one line, as what to find when the find bar opens.
#[frb(sync)]
pub fn big_selected_line(id: u64) -> Option<String> {
    let kept = kept(id)?;
    let text = kept.lock();
    let selected = text.selection();
    (!selected.is_empty() && selected.len() <= 200).then(|| text.selected_text()).filter(|text| !text.contains('\n'))
}

fn search(run: u64) -> Arc<AtomicBool> {
    let cancel = Arc::new(AtomicBool::new(false));
    SEARCHES.lock().get_or_insert_with(HashMap::new).insert(run, cancel.clone());
    cancel
}

fn search_done(run: u64) {
    if let Some(searches) = SEARCHES.lock().as_mut() {
        searches.remove(&run);
    }
}

/// Selects the next match of `query`, or the one before, wrapping around.
/// A `fresh` query starts from where the selection starts, so typing more
/// of a word stays on the same match. True when one was found. None when
/// stopped with [`big_search_stop`], which `run` names it for.
pub async fn big_find(id: u64, run: u64, query: BigQuery, forward: bool, fresh: bool) -> Option<bool> {
    let kept = kept(id)?;
    let (text, from, changes) = {
        let text = kept.lock();
        let selected = text.selection();
        let from = if fresh || !forward { selected.start } else { selected.end };
        (text.text().clone(), from, text.changes())
    };
    let cancel = search(run);
    let stop = cancel.clone();
    let query = Query::from(query);
    let found = tokio::task::spawn_blocking(move || big::find(&text, &query, from, forward, &stop)).await;
    search_done(run);
    if cancel.load(Ordering::Relaxed) {
        return None;
    }
    let found = found.ok()?;
    let mut text = kept.lock();
    // The text changed while it was searched: the place may be wrong now.
    if text.changes() != changes {
        return None;
    }
    let Some(found) = found else { return Some(false) };
    text.select(found.start, found.len());
    Some(true)
}

/// How many matches of `query` the whole text has. None when stopped.
pub async fn big_count(id: u64, run: u64, query: BigQuery) -> Option<u32> {
    let query = Query::from(query);
    let text = kept(id)?.lock().text().clone();
    let cancel = search(run);
    let count = tokio::task::spawn_blocking(move || big::count_matches(&text, &query, &cancel)).await;
    search_done(run);
    count.ok().flatten().map(small)
}

/// Puts `new` in place of the match that is selected. Nothing changes when
/// what is selected is no match.
#[frb(sync)]
pub fn big_replace(id: u64, query: BigQuery, new: String) -> Option<BigState> {
    change(id, |text| text.replace_match(&query.into(), &new))
}

/// Puts `new` in place of every match of `query`, as one change to undo,
/// and says how many there were. None when stopped, or when the text
/// changed while it ran.
pub async fn big_replace_all(id: u64, run: u64, query: BigQuery, new: String) -> Option<u32> {
    let kept = kept(id)?;
    let (text, changes) = {
        let text = kept.lock();
        (text.text().clone(), text.changes())
    };
    let query = Query::from(query);
    let cancel = search(run);
    let made = tokio::task::spawn_blocking(move || big::replace_all(&text, &query, &new, &cancel)).await;
    search_done(run);
    let (made, count) = made.ok().flatten()?;
    let mut text = kept.lock();
    if text.changes() != changes {
        return None;
    }
    if count > 0 {
        text.put(made, None);
    }
    Some(small(count))
}

/// Tells a running search to stop.
#[frb(sync)]
pub fn big_search_stop(run: u64) {
    if let Some(cancel) = SEARCHES.lock().as_ref().and_then(|searches| searches.get(&run)) {
        cancel.store(true, Ordering::Relaxed);
    }
}

/// Saves a big file's text. With `sudo` it is written as root on the server.
pub async fn big_save(id: u64, disk: u64, path: String, sudo: bool, password: Option<String>) -> Result<(), ApiError> {
    let kept = kept(id).ok_or_else(|| ApiError::new("gone", "The file is not open any more."))?;
    let disk = disk_of(disk)?;
    let can_sudo = disk.can_sudo() && !sudo;
    let (rope, version) = {
        let text = kept.lock();
        (text.text().clone(), text.version())
    };
    disk.run(move |disk| {
        let path = Path::new(&path);
        if sudo { text::write_big_as_root(disk, path, &rope, password.as_deref()) } else { text::write_big(disk, path, &rope) }
    })
    .await
    .map_err(|err| refusal(err, can_sudo))?;
    kept.lock().mark_saved(version);
    Ok(())
}

/// Runs a text tool over the selection, or over the whole text when
/// nothing is selected, as one change to undo.
pub async fn big_tool(id: u64, tool: TextTool) -> Result<(), ApiError> {
    let kept = kept(id).ok_or_else(|| ApiError::new("gone", "The file is not open any more."))?;
    let (rope, range, changes) = {
        let text = kept.lock();
        let selected = text.selection();
        let range = if selected.is_empty() { 0..text.len() } else { selected };
        (text.text().clone(), range, text.changes())
    };
    let tool = tool.into();
    // The new text is made beside the one on screen, which stays as quick
    // as ever.
    let made = tokio::task::spawn_blocking(move || change::with_tool(&rope, range, tool))
        .await
        .map_err(|_| ApiError::new("tool", "The tool stopped."))?
        .map_err(|why| ApiError::new("tool", why))?;
    let Some((made, select)) = made else { return Ok(()) };
    let mut text = kept.lock();
    if text.changes() != changes {
        return Err(ApiError::new("tool", "The text changed while the tool ran. Try again."));
    }
    text.put(made, select);
    Ok(())
}

/// Runs a jq filter over a big JSON or JSON Lines file. See `editor_jq`.
pub async fn big_jq(id: u64, run: u64, filter: String, slurp: bool) -> Result<JqOutcome, ApiError> {
    let rope = kept(id).ok_or_else(|| ApiError::new("gone", "The file is not open any more."))?.lock().text().clone();
    run_jq(run, filter, slurp, move || rope.to_string()).await
}

/// Lets go of a big file's text once its editor closes.
#[frb(sync)]
pub fn big_close(id: u64) {
    if let Some(open) = OPEN.lock().as_mut() {
        open.remove(&id);
    }
}
