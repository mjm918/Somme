//! Terminals. The app is told when one changed (`AppEvent::TermChanged`),
//! then asks for a frame and the rows in view. Calls here are quick and run
//! right on the app's own thread, so typing never waits behind anything.

use std::collections::HashMap;
use std::future::Future;
use std::path::PathBuf;
use std::sync::Arc;

use alacritty_terminal::index::Side;
use alacritty_terminal::selection::SelectionType;
use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use somme_core::ai::{self, Feature};
use somme_core::terminal::ask;
use somme_core::terminal::colors;
use somme_core::terminal::complete;
use somme_core::terminal::disk::Disk;
use somme_core::terminal::drop;
use somme_core::terminal::history;
pub use somme_core::terminal::frame::{
    BlockInfo, BlockPhase, CursorKind, CursorView, FindHit, Frame, GitView, RowData, Run, SelectionView, StatusKind, TargetKind,
};
use somme_core::terminal::frame;
use somme_core::terminal::keys::{Keystroke, Modifiers};
use somme_core::terminal::links;
use somme_core::terminal::mouse::{ReportButton, ReportKind};
use somme_core::terminal::pick;
use somme_core::host_os;
use somme_core::terminal::tree;
use somme_core::terminal::session::{GridSize, ScreenRef, Session, SessionEvent, SessionTarget, SessionWatcher, Status};

use super::app::{apply_terminal_theme, parse_id, run, ApiError, AppEvent, TermSignal};
use crate::state;

// The shapes below repeat `somme_core::terminal::frame`, so the app gets the
// same types with no copying in between.

#[frb(mirror(Run))]
pub struct _Run {
    pub text: String,
    pub col: u16,
    pub cells: u16,
    pub fg: u32,
    pub bg: u32,
    pub flags: u8,
}

#[frb(mirror(RowData))]
pub struct _RowData {
    pub hash: u64,
    pub runs: Vec<Run>,
}

#[frb(mirror(StatusKind))]
pub enum _StatusKind {
    Connecting,
    Connected,
    Closed,
    Failed,
}

#[frb(mirror(TargetKind))]
pub enum _TargetKind {
    Local,
    Ssh,
    Device,
    Replay,
}

#[frb(mirror(BlockPhase))]
pub enum _BlockPhase {
    Accepted,
    Running,
    Done,
}

#[frb(mirror(BlockInfo))]
pub struct _BlockInfo {
    pub id: u64,
    pub command: String,
    pub cwd: Option<String>,
    pub branch: Option<String>,
    pub phase: BlockPhase,
    pub exit: i32,
    pub took_ms: u64,
    pub took: String,
    pub rows: u32,
    pub startup: bool,
}

#[frb(mirror(CursorKind))]
pub enum _CursorKind {
    Block,
    Bar,
    Underline,
}

#[frb(mirror(CursorView))]
pub struct _CursorView {
    pub block: Option<u64>,
    pub row: u32,
    pub col: u32,
    pub kind: CursorKind,
    pub text: String,
    pub wide: bool,
    pub blinks: bool,
}

#[frb(mirror(SelectionView))]
pub struct _SelectionView {
    pub block: Option<u64>,
    pub start_row: u32,
    pub start_col: u32,
    pub end_row: u32,
    pub end_col: u32,
    pub is_block: bool,
}

#[frb(mirror(FindHit))]
pub struct _FindHit {
    pub block: Option<u64>,
    pub start_row: u32,
    pub start_col: u32,
    pub end_row: u32,
    pub end_col: u32,
}

#[frb(mirror(GitView))]
pub struct _GitView {
    pub root: String,
    pub branch: String,
    pub files: u32,
    pub added: u32,
    pub removed: u32,
}

#[frb(mirror(Frame))]
pub struct _Frame {
    pub generation: u64,
    pub layout_epoch: u64,
    pub status: StatusKind,
    pub status_text: Option<String>,
    pub target: TargetKind,
    pub admin: bool,
    pub host_id: Option<String>,
    pub title: String,
    pub host_label: String,
    pub shows_blocks: bool,
    pub waiting: bool,
    pub at_prompt: bool,
    pub running: bool,
    pub alt_screen: bool,
    pub mouse_clicks: bool,
    pub mouse_motion: bool,
    pub mouse_hover: bool,
    pub alt_scroll: bool,
    pub columns: u32,
    pub lines: u32,
    pub main_rows: u32,
    pub cursor: Option<CursorView>,
    pub selection: Option<SelectionView>,
    pub all_selected: bool,
    pub blocks_len: u32,
    pub blocks: Vec<BlockInfo>,
    pub cwd: Option<String>,
    pub cwd_short: Option<String>,
    pub home: Option<String>,
    pub git: Option<GitView>,
    pub repo: Option<String>,
    pub shared: bool,
    pub sized_for: Option<String>,
    pub held: bool,
    pub finding: bool,
}

struct Watcher(u64);

impl SessionWatcher for Watcher {
    fn changed(&self) {
        state::events().send(AppEvent::TermChanged { id: self.0 });
    }

    fn event(&self, event: SessionEvent) {
        let signal = match event {
            SessionEvent::TitleChanged => TermSignal::TitleChanged,
            SessionEvent::Bell => TermSignal::Bell,
            SessionEvent::StatusChanged => {
                // Off this call: the session may still be held by its caller.
                let id = self.0;
                somme_core::runtime::handle().spawn(async move { learn_system(id).await });
                TermSignal::StatusChanged
            }
            SessionEvent::PhaseChanged => TermSignal::PhaseChanged,
            SessionEvent::RepoChanged => TermSignal::RepoChanged,
            SessionEvent::CommandEnded { seconds } => return crate::alerts::command_ended(std::time::Duration::from_secs(seconds.into())),
        };
        state::events().send(AppEvent::TermSignal { id: self.0, signal });
    }

    fn clipboard(&self, text: String) {
        state::events().send(AppEvent::TermClipboard { id: self.0, text });
    }
}

/// After a login to a server: finds out which system it runs, once a run,
/// so the host shows that system's logo.
async fn learn_system(id: u64) {
    let Ok(app) = state::app() else { return };
    let Some(session) = app.terminal(id) else { return };
    let found = session.look(|state| match (&state.target, &state.status) {
        (SessionTarget::Ssh { host_id, .. }, Status::Connected) => Some((host_id.to_string(), state.disk())),
        _ => None,
    });
    let Some((host, disk)) = found else { return };
    if !app.systems.start_check(&host) {
        return;
    }
    let Some(disk) = disk.await else { return };
    let Some(system) = disk.run(|disk| host_os::detect(disk)).await else { return };
    if app.systems.remember(&host, system) {
        state::events().send(AppEvent::DataChanged);
    }
}

fn open(target: SessionTarget, dir: Option<String>) -> Result<u64, ApiError> {
    open_as(target, dir, false)
}

fn open_as(target: SessionTarget, dir: Option<String>, admin: bool) -> Result<u64, ApiError> {
    let app = state::app()?;
    let id = app.next_id();
    let start = if admin { Session::open_admin } else { Session::open };
    let session = start(
        target,
        dir.filter(|dir| !dir.is_empty()).map(PathBuf::from),
        app.services.clone(),
        app.settings.clone(),
        Arc::new(Watcher(id)),
    );
    app.terminals.lock().insert(id, session);
    Ok(id)
}

/// Starts the user's shell on this computer, in `dir` or the home folder.
#[frb(sync)]
pub fn term_open_local(dir: Option<String>) -> Result<u64, ApiError> {
    open(SessionTarget::Local, dir)
}

/// The shells of this computer an earlier Somme left running, by name: it was
/// updated or force quit.
pub async fn term_waiting() -> Vec<String> {
    let Ok(app) = state::app() else { return Vec::new() };
    let sessions = app.services.sessions.clone();
    tokio::task::spawn_blocking(move || sessions.waiting()).await.unwrap_or_default()
}

/// Goes on with one of them, by its name. Its screen comes back as it was.
/// Should it end, reconnecting starts a new shell in `dir`.
#[frb(sync)]
pub fn term_resume(kept: String, dir: Option<String>) -> Result<u64, ApiError> {
    let app = state::app()?;
    let id = app.next_id();
    let dir = dir.filter(|dir| !dir.is_empty()).map(PathBuf::from);
    let session = Session::resume(kept, dir, app.services.clone(), app.settings.clone(), Arc::new(Watcher(id)));
    app.terminals.lock().insert(id, session);
    Ok(id)
}

/// Goes on with a shell a saved host holds, by its name from `term_kept`.
/// What it shows comes back, and what happened since.
#[frb(sync)]
pub fn term_resume_ssh(host_id: String, label: String, kept: String) -> Result<u64, ApiError> {
    let app = state::app()?;
    let host_id = parse_id(&host_id)?;
    let id = app.next_id();
    let session = Session::resume_ssh(host_id, label, kept, app.services.clone(), app.settings.clone(), Arc::new(Watcher(id)));
    app.terminals.lock().insert(id, session);
    Ok(id)
}

/// Finds out in the background whether a terminal's connection still works,
/// as after a phone slept. One that doesn't ends, and its frame says so.
#[frb(sync)]
pub fn term_check(id: u64) {
    if let Some(session) = session(id) {
        session.check();
    }
}

/// Ends a shell a saved host holds that no terminal here shows any more, by
/// its name from `term_kept`.
pub async fn term_end_held(host_id: String, kept: String) -> Result<(), ApiError> {
    let sessions = state::app()?.services.sessions.clone();
    let host_id = parse_id(&host_id)?;
    Ok(somme_core::runtime::io(async move { sessions.end_on_server(host_id, &kept).await }).await?)
}

/// Whether terminals on a saved host go on there without this device. None:
/// the user was not asked yet.
pub async fn term_keeps(host_id: String) -> Result<Option<bool>, ApiError> {
    let sessions = state::app()?.services.sessions.clone();
    let host_id = parse_id(&host_id)?;
    Ok(somme_core::runtime::io(async move { sessions.may_keep(host_id).await }).await?)
}

/// Lets new terminals on a saved host go on there without this device, or not.
pub async fn term_set_keeps(host_id: String, keeps: bool) -> Result<(), ApiError> {
    let sessions = state::app()?.services.sessions.clone();
    let host_id = parse_id(&host_id)?;
    Ok(somme_core::runtime::io(async move { sessions.let_keep(host_id, keeps).await }).await?)
}

/// The name a terminal's shell goes on under when Somme ends, for
/// `term_resume` and `term_resume_ssh`. None when it ends with Somme.
#[frb(sync)]
pub fn term_kept(id: u64) -> Option<String> {
    session(id)?.look_only(|state| state.kept())
}

/// Starts a shell on this computer with administrator rights, in `dir` or
/// the home folder. The system asks for the rights itself: `sudo` for the
/// password in the terminal, Windows with its own question. Somme never
/// sees the password, and keeps nothing typed there.
#[frb(sync)]
pub fn term_open_admin(dir: Option<String>) -> Result<u64, ApiError> {
    open_as(SessionTarget::Local, dir, true)
}

/// For tests: shells with administrator rights start through `program`,
/// a stand-in for `sudo`. A test can't give a real password.
#[frb(sync)]
pub fn term_test_sudo(program: Option<String>) {
    if state::test_mode() {
        somme_core::terminal::admin::use_test_sudo(program.map(PathBuf::from));
    }
}

/// Connects to a saved host. The connection is made in the background; the
/// frame's status says how it goes.
#[frb(sync)]
pub fn term_open_ssh(host_id: String, label: String) -> Result<u64, ApiError> {
    open(SessionTarget::Ssh { host_id: parse_id(&host_id)?, label }, None)
}

/// Connects to a saved host and opens root's shell there: the server's
/// `sudo` asks for the password in the terminal.
#[frb(sync)]
pub fn term_open_ssh_root(host_id: String, label: String) -> Result<u64, ApiError> {
    open_as(SessionTarget::Ssh { host_id: parse_id(&host_id)?, label }, None, true)
}

/// Opens a shell on another of the user's computers. The other computer
/// may ask its person first; the frame's status says how it goes.
#[frb(sync)]
pub fn term_open_device(device_id: String, label: String) -> Result<u64, ApiError> {
    open(SessionTarget::Device { id: device_id, label, tab: None }, None)
}

/// Joins a terminal already open on another of the user's computers: both
/// see the same screen and type into the same shell. Closing it here leaves
/// it running there.
#[frb(sync)]
pub fn term_open_joined(device_id: String, tab: u64, label: String) -> Result<u64, ApiError> {
    open(SessionTarget::Device { id: device_id, label, tab: Some(tab) }, None)
}

/// The name the user gave a terminal's tab, or none: other computers list
/// it by that.
#[frb(sync)]
pub fn term_set_name(id: u64, name: Option<String>) {
    if let Some(session) = session(id) {
        session.with(|state| state.name = name);
    }
}

/// Plays back a recorded session from its log file.
#[frb(sync)]
pub fn term_open_replay(label: String, file: String) -> Result<u64, ApiError> {
    open(SessionTarget::Replay { label, file }, None)
}

#[frb(sync)]
pub fn term_close(id: u64) {
    if let Ok(app) = state::app() {
        app.terminals.lock().remove(&id);
    }
    if let Some(all) = LISTINGS.lock().as_mut() {
        all.remove(&id);
    }
    if let Some(all) = PICKS.lock().as_mut() {
        all.remove(&id);
    }
}

/// Connects again after the session closed or failed. The screen is kept.
#[frb(sync)]
pub fn term_reconnect(id: u64) {
    // A played-back log has nothing to connect to: its text would show twice.
    if let Some(session) = session(id).filter(|session| !session.with(|state| state.is_replay())) {
        session.connect();
    }
}

fn session(id: u64) -> Option<Session> {
    state::app().ok()?.terminal(id)
}

fn screen(block: Option<u64>) -> ScreenRef {
    block.map_or(ScreenRef::Main, ScreenRef::Block)
}

/// How the terminal is now, with its blocks from index `from_block` on.
#[frb(sync)]
pub fn term_frame(id: u64, from_block: u32) -> Option<Frame> {
    let app = state::app().ok()?;
    let session = app.terminal(id)?;
    let (shape, blinks) = app.settings.read(|s| (s.cursor_shape, s.cursor_blink));
    Some(session.look(|state| frame::frame(state, from_block as usize, shape, blinks)))
}

/// Rows `first..first + count` of a block, or of the main screen.
#[frb(sync)]
pub fn term_rows(id: u64, block: Option<u64>, first: u32, count: u32) -> Vec<RowData> {
    match session(id) {
        Some(session) => session.look(|state| frame::rows(state, screen(block), first as usize, count as usize)),
        None => Vec::new(),
    }
}

/// Every place `query` shows on the screen or in the command blocks, in any
/// letter case, oldest first.
#[frb(sync)]
pub fn term_find(id: u64, query: String) -> Vec<FindHit> {
    match session(id) {
        Some(session) => session.look(|state| frame::find(state, &query)),
        None => Vec::new(),
    }
}

/// Everything a command printed, as plain text.
#[frb(sync)]
pub fn term_block_text(id: u64, block: u64) -> Option<String> {
    session(id)?.look(|state| frame::block_text(state, block))
}

/// Text the user typed.
#[frb(sync)]
pub fn term_text(id: u64, text: String) {
    if let Some(session) = session(id) {
        session.with(|state| state.input(text.into_bytes()));
    }
}

/// Raw bytes for the program on the other side.
#[frb(sync)]
pub fn term_send(id: u64, bytes: Vec<u8>) {
    if let Some(session) = session(id) {
        session.with(|state| state.input(bytes));
    }
}

/// A key that does not type plain text, like an arrow, Enter or Ctrl-C.
/// `key` is the key's name in lowercase: `a`, `enter`, `up`, `f5`, `space`.
/// False when the key types text, which should come through `term_text`.
#[frb(sync)]
pub fn term_key(id: u64, key: String, ctrl: bool, alt: bool, shift: bool, meta: bool) -> bool {
    let Some(session) = session(id) else { return false };
    let key = Keystroke { key, modifiers: Modifiers { control: ctrl, alt, shift, platform: meta } };
    session.with(|state| state.key(&key))
}

#[frb(sync)]
pub fn term_paste(id: u64, text: String) {
    if let Some(session) = session(id) {
        session.with(|state| state.paste(&text));
    }
}

/// Runs a line. At a blocks prompt it becomes a new block.
#[frb(sync)]
pub fn term_run(id: u64, text: String) {
    if let Some(session) = session(id) {
        session.with(|state| state.run(&text));
    }
}

#[frb(sync)]
pub fn term_resize(id: u64, columns: u32, lines: u32, cell_width: f32, cell_height: f32) {
    if let Some(session) = session(id) {
        session.with(|state| {
            state.resize(GridSize { columns: columns as usize, lines: lines as usize, cell_width, cell_height });
        });
    }
}

/// Fits a terminal that shows on two computers to the window here.
#[frb(sync)]
pub fn term_fit_here(id: u64) {
    if let Some(session) = session(id) {
        session.with(|state| state.fit_here());
    }
}

/// Removes finished blocks, or the scrollback of a classic screen.
#[frb(sync)]
pub fn term_clear(id: u64) {
    if let Some(session) = session(id) {
        session.with(|state| state.clear_scrollback());
    }
}

pub enum MouseKind {
    Press,
    Release,
    Motion,
}

pub enum MouseButton {
    Left,
    Middle,
    Right,
    None,
    WheelUp,
    WheelDown,
}

/// Tells the running program about the mouse. False when it did not ask to
/// hear of it, so the app can use the mouse itself.
#[frb(sync)]
pub fn term_mouse(id: u64, kind: MouseKind, button: MouseButton, ctrl: bool, alt: bool, shift: bool, column: u32, line: u32) -> bool {
    let Some(session) = session(id) else { return false };
    let kind = match kind {
        MouseKind::Press => ReportKind::Press,
        MouseKind::Release => ReportKind::Release,
        MouseKind::Motion => ReportKind::Motion,
    };
    let button = match button {
        MouseButton::Left => ReportButton::Left,
        MouseButton::Middle => ReportButton::Middle,
        MouseButton::Right => ReportButton::Right,
        MouseButton::None => ReportButton::NoButton,
        MouseButton::WheelUp => ReportButton::WheelUp,
        MouseButton::WheelDown => ReportButton::WheelDown,
    };
    let modifiers = Modifiers { control: ctrl, alt, shift, platform: false };
    session.with(|state| state.mouse(kind, button, &modifiers, column as usize, line as usize))
}

pub enum SelectKind {
    /// Letter by letter.
    Simple,
    /// Whole words, after a double click.
    Word,
    /// Whole lines, after a triple click.
    Line,
    /// A box of cells.
    Box,
}

/// Starts a selection at a row and column of a block or of the main screen.
/// `right_half` says the pointer is on the right half of the cell.
#[frb(sync)]
pub fn term_select_start(id: u64, block: Option<u64>, row: u32, col: u32, right_half: bool, kind: SelectKind) {
    let Some(session) = session(id) else { return };
    let kind = match kind {
        SelectKind::Simple => SelectionType::Simple,
        SelectKind::Word => SelectionType::Semantic,
        SelectKind::Line => SelectionType::Lines,
        SelectKind::Box => SelectionType::Block,
    };
    let side = if right_half { Side::Right } else { Side::Left };
    session.with(|state| {
        if let Some(point) = frame::point_at(state, screen(block), row, col) {
            state.start_selection(screen(block), kind, point, side);
        }
    });
}

/// Moves the end of the selection, on the screen it started on.
#[frb(sync)]
pub fn term_select_update(id: u64, row: u32, col: u32, right_half: bool) {
    let Some(session) = session(id) else { return };
    let side = if right_half { Side::Right } else { Side::Left };
    session.with(|state| {
        let Some(selected) = state.selected else { return };
        if let Some(point) = frame::point_at(state, selected, row, col) {
            state.update_selection(point, side);
        }
    });
}

#[frb(sync)]
pub fn term_select_all(id: u64, block: Option<u64>) {
    if let Some(session) = session(id) {
        session.with(|state| state.select_all(screen(block)));
    }
}

/// Selects the output of every block.
#[frb(sync)]
pub fn term_select_all_blocks(id: u64) {
    if let Some(session) = session(id) {
        session.with(|state| state.select_all_blocks());
    }
}

#[frb(sync)]
pub fn term_select_clear(id: u64) {
    if let Some(session) = session(id) {
        session.with(|state| state.clear_selection());
    }
}

#[frb(sync)]
pub fn term_selection_text(id: u64) -> Option<String> {
    session(id)?.look(|state| state.selection_text())
}

/// Commands run in this terminal, oldest first.
#[frb(sync)]
pub fn term_history(id: u64) -> Vec<String> {
    session(id).map(|session| session.look(|state| state.history.clone())).unwrap_or_default()
}

// ---------------------------------------------------------------- the command box

/// One way to finish the word being typed.
pub struct ChoiceDto {
    /// What the list shows.
    pub label: String,
    /// What goes into the line. A folder ends with `/` so typing can go on,
    /// other words end with a space.
    pub insert: String,
    pub dir: bool,
    /// A folder from a past `cd`, not one in the folder being typed.
    pub recent: bool,
}

/// Ways to finish the word before the cursor. `start` and `end` say which
/// part of the line a choice replaces, counted the way Dart counts letters.
pub struct CompletionDto {
    pub start: u32,
    pub end: u32,
    /// The start all choices share. Longer than the word when Tab can fill
    /// in more before a choice is made.
    pub common: String,
    pub choices: Vec<ChoiceDto>,
}

/// Dart counts in UTF-16 units, the core in bytes.
fn byte_offset(line: &str, utf16: u32) -> usize {
    let mut units = 0u32;
    for (at, c) in line.char_indices() {
        if units >= utf16 {
            return at;
        }
        units += c.len_utf16() as u32;
    }
    line.len()
}

fn utf16_offset(line: &str, byte: usize) -> u32 {
    line[..byte.min(line.len())].encode_utf16().count() as u32
}

fn completion_dto(line: &str, found: complete::Completion) -> CompletionDto {
    CompletionDto {
        start: utf16_offset(line, found.range.start),
        end: utf16_offset(line, found.range.end),
        common: found.common().unwrap_or_default(),
        choices: found
            .choices
            .iter()
            .map(|choice| ChoiceDto {
                label: choice.label.clone(),
                insert: complete::finished(choice),
                dir: choice.dir,
                recent: choice.recent,
            })
            .collect(),
    }
}

/// Folder names read for `cd` hints, kept for a moment per terminal.
static LISTINGS: Mutex<Option<HashMap<u64, Arc<complete::Listings>>>> = Mutex::new(None);

fn listings(id: u64) -> Arc<complete::Listings> {
    LISTINGS.lock().get_or_insert_with(HashMap::new).entry(id).or_default().clone()
}

/// Where the shell is, and what it needs to complete a word there.
fn shell_place(id: u64) -> Option<(Option<PathBuf>, Option<String>, impl Future<Output = Option<Disk>>)> {
    session(id)?.look(|state| {
        let blocks = state.blocks.as_ref();
        Some((blocks.and_then(|b| b.cwd.clone()), blocks.and_then(|b| b.path.clone()), state.disk()))
    })
}

/// Tab in the command box: command names, files and folders, read where the
/// shell runs. None when nothing fits.
pub async fn term_complete(id: u64, line: String, cursor: u32) -> Option<CompletionDto> {
    let (cwd, path_var, disk) = shell_place(id)?;
    run(async move {
        let disk = disk.await?;
        let cwd = cwd.or_else(|| disk.home()).unwrap_or_default();
        let quoting = complete::Quoting::in_dir(&cwd);
        let at = byte_offset(&line, cursor);
        let typed = line.clone();
        let found = disk.run(move |disk| complete::complete(&typed, at, &cwd, path_var.as_deref(), disk, quoting)).await?;
        Some(completion_dto(&line, found))
    })
    .await
}

/// Folders to go to while a `cd` is typed: the ones here first, then ones
/// that past `cd` commands went to. `commands` are past commands, newest first.
pub async fn term_suggest_folders(id: u64, line: String, cursor: u32, commands: Vec<String>) -> Option<CompletionDto> {
    let at = byte_offset(&line, cursor);
    let (cwd, _, disk) = shell_place(id)?;
    // PowerShell, in a Windows folder, keeps spaces with a backtick.
    let quoting = cwd.as_deref().map_or_else(Default::default, complete::Quoting::in_dir);
    if !complete::typing_folder(&line, at, quoting) {
        return None;
    }
    let listings = listings(id);
    run(async move {
        let disk = disk.await?;
        let cwd = cwd.or_else(|| disk.home()).unwrap_or_default();
        let recent = complete::cd_targets(commands.iter().map(String::as_str), quoting);
        let typed = line.clone();
        let found = disk.run(move |disk| complete::suggest_folders(&typed, at, &cwd, &recent, &listings, disk, quoting)).await?;
        Some(completion_dto(&line, found))
    })
    .await
}

/// A command ran, so folders may have changed: forget the names kept for hints.
#[frb(sync)]
pub fn term_forget_listings(id: u64) {
    if let Some(kept) = LISTINGS.lock().as_ref().and_then(|all| all.get(&id)) {
        kept.clear();
    }
}

/// A command from the shell's own history file.
pub struct PastCommand {
    pub command: String,
    /// When it ran, in seconds since 1970. Not every shell writes this down.
    pub time: Option<i64>,
}

/// Commands from the shell's own history file, oldest first: this computer's
/// zsh history for a local shell, the server's for a remote one.
pub async fn term_file_history(id: u64) -> Vec<PastCommand> {
    let Some((local, disk)) = session(id).map(|session| session.look(|state| (state.is_local(), state.disk()))) else {
        return Vec::new();
    };
    if local && state::test_mode() {
        return Vec::new();
    }
    run(async move {
        let entries = if local {
            tokio::task::spawn_blocking(history::load_zsh_history).await.unwrap_or_default()
        } else {
            match disk.await {
                Some(disk) => disk.run(history::load_server_history).await,
                None => Vec::new(),
            }
        };
        entries.into_iter().map(|entry| PastCommand { command: entry.command, time: entry.time }).collect()
    })
    .await
}

/// The folder a live local shell is in now.
#[frb(sync)]
pub fn term_current_dir(id: u64) -> Option<String> {
    session(id)?.look(|state| state.current_dir()).map(|dir| dir.display().to_string())
}

// ---------------------------------------------------------------- colors

/// A terminal color scheme. Colors are `0xRRGGBB`.
pub struct TermTheme {
    pub name: String,
    pub foreground: u32,
    pub background: u32,
    pub cursor: u32,
    pub selection: u32,
    /// The 16 ANSI colors.
    pub ansi: Vec<u32>,
}

pub(crate) fn theme_dto(theme: &colors::TerminalTheme) -> TermTheme {
    TermTheme {
        name: theme.name.to_owned(),
        foreground: colors::pack(theme.foreground),
        background: colors::pack(theme.background),
        cursor: colors::pack(theme.cursor),
        selection: colors::pack(theme.selection),
        ansi: theme.ansi.iter().map(|color| colors::pack(*color)).collect(),
    }
}

/// Every color scheme Somme has.
#[frb(sync)]
pub fn term_themes() -> Vec<TermTheme> {
    colors::THEMES.iter().map(theme_dto).collect()
}

/// Tells terminals which app theme is on, and gives the colors they now use.
#[frb(sync)]
pub fn term_use_app_theme(app_theme: String, app_is_dark: bool) -> TermTheme {
    if let Ok(app) = state::app() {
        apply_terminal_theme(&app.settings, Some(&app_theme), app_is_dark);
    }
    theme_dto(colors::current())
}

// ---------------------------------------------------------------- pick lists

/// The list a chip above the command box opens.
pub enum PickKind {
    /// What is in the shell's folder.
    Folders,
    /// The git branches there, and what can be done with the current one.
    Branches,
}

/// What the list's box takes in place of a search.
pub enum PickAsk {
    /// A message for a commit.
    Commit,
    /// A new name for the current branch.
    Rename,
}

/// Which picture a row gets.
pub enum PickMark {
    Parent,
    Commit,
    Stage,
    Push,
    Rename,
    Fetch,
    Create,
    Folder,
    File,
    /// The branch checked out now.
    Current,
    /// A branch that is only on a remote.
    Remote,
    Branch,
}

/// What picking a row does.
pub enum PickAct {
    /// Run this in the shell, as if it was typed.
    Run { command: String },
    /// Open this file.
    Open { path: String },
    /// Turn the box into one for a commit message or a branch name.
    Ask { ask: PickAsk },
    Nothing,
}

pub struct PickRow {
    pub mark: PickMark,
    pub title: String,
    pub act: PickAct,
}

/// What was read for a list.
pub struct PickInfo {
    /// The folder listed, or the folder git runs in.
    pub dir: String,
    /// The branch checked out there, when there is one.
    pub branch: Option<String>,
}

/// The list read last for each terminal.
static PICKS: Mutex<Option<HashMap<u64, Arc<pick::Listing>>>> = Mutex::new(None);

/// Reads the list for a chip: the shell's folder, or its git branches. The
/// rows come from [`term_pick_rows`]. None when the shell's folder is not
/// known.
pub async fn term_pick_open(id: u64, kind: PickKind) -> Option<PickInfo> {
    let (cwd, _, disk) = shell_place(id)?;
    let kind = match kind {
        PickKind::Folders => pick::Kind::Folders,
        PickKind::Branches => pick::Kind::Branches,
    };
    let list = run(async move {
        let disk = disk.await?;
        let dir = cwd.or_else(|| disk.home())?;
        Some(disk.run(move |disk| pick::read(kind, &dir, disk)).await)
    })
    .await?;
    let info = PickInfo {
        dir: list.dir.to_string_lossy().into_owned(),
        branch: list.git.current.clone(),
    };
    PICKS.lock().get_or_insert_with(HashMap::new).insert(id, Arc::new(list));
    Some(info)
}

/// The rows of the list read last, for what is typed in its box.
#[frb(sync)]
pub fn term_pick_rows(id: u64, typed: String, asking: Option<PickAsk>) -> Vec<PickRow> {
    let Some(list) = PICKS.lock().as_ref().and_then(|all| all.get(&id).cloned()) else {
        return Vec::new();
    };
    let asking = asking.map(|ask| match ask {
        PickAsk::Commit => pick::Ask::Commit,
        PickAsk::Rename => pick::Ask::Rename,
    });
    pick::rows(&list, &typed, asking)
        .into_iter()
        .map(|row| PickRow {
            mark: match row.mark {
                pick::Mark::Parent => PickMark::Parent,
                pick::Mark::Commit => PickMark::Commit,
                pick::Mark::Stage => PickMark::Stage,
                pick::Mark::Push => PickMark::Push,
                pick::Mark::Rename => PickMark::Rename,
                pick::Mark::Fetch => PickMark::Fetch,
                pick::Mark::Create => PickMark::Create,
                pick::Mark::Folder => PickMark::Folder,
                pick::Mark::File => PickMark::File,
                pick::Mark::Current => PickMark::Current,
                pick::Mark::Remote => PickMark::Remote,
                pick::Mark::Branch => PickMark::Branch,
            },
            title: row.title,
            act: match row.act {
                pick::Act::Run(command) => PickAct::Run { command },
                pick::Act::Open(path) => PickAct::Open { path: path.to_string_lossy().into_owned() },
                pick::Act::Ask(pick::Ask::Commit) => PickAct::Ask { ask: PickAsk::Commit },
                pick::Act::Ask(pick::Ask::Rename) => PickAct::Ask { ask: PickAsk::Rename },
                pick::Act::Nothing => PickAct::Nothing,
            },
        })
        .collect()
}

/// Forgets the list read for a terminal.
#[frb(sync)]
pub fn term_pick_close(id: u64) {
    if let Some(all) = PICKS.lock().as_mut() {
        all.remove(&id);
    }
}

/// A file or folder name as the shell needs it typed, with spaces and signs
/// made safe. None when it holds something that cannot be made safe.
#[frb(sync)]
pub fn shell_escape(text: String) -> Option<String> {
    complete::can_escape(&text).then(|| complete::escape(&text))
}

// ---------------------------------------------------------------- links

/// A file or folder name in a block's output.
pub struct LinkDto {
    /// None: on the screen a program fills.
    pub block: Option<u64>,
    /// The row, counted from the block's first shown row.
    pub row: u32,
    /// The columns it covers: from `start_col` up to, not with, `end_col`.
    pub start_col: u32,
    pub end_col: u32,
    /// The file or folder, or the web address.
    pub path: String,
    pub dir: bool,
    /// `path` is a web address, which opens in the browser.
    pub url: bool,
}

/// The column where the word under the mouse starts, when it may name a
/// file or is a web address. Moving inside one word needs no new look.
/// With no block, on the screen a program fills, only web addresses.
#[frb(sync)]
pub fn term_link_word(id: u64, block: Option<u64>, row: u32, col: u32) -> Option<u32> {
    session(id)?.look(|state| {
        if let Some((columns, _)) = links::url_at(state, block, row, col) {
            return Some(columns.start as u32);
        }
        links::lookup(state, block?, row, col).map(|found| found.word_start as u32)
    })
}

/// The file or folder named under the mouse, if the name is on the disk
/// where the shell runs.
pub async fn term_link_at(id: u64, block: Option<u64>, row: u32, col: u32) -> Option<LinkDto> {
    // A web address needs no look at the disk.
    if let Some((columns, url)) = session(id)?.look(|state| links::url_at(state, block, row, col)) {
        return Some(LinkDto {
            block,
            row,
            start_col: columns.start as u32,
            end_col: columns.end as u32,
            path: url,
            dir: false,
            url: true,
        });
    }
    // Names of files only in a block, where the shell's folder is known.
    let block = block?;
    let (found, disk) = session(id)?.look(|state| (links::lookup(state, block, row, col), state.disk()));
    let found = found?;
    run(async move {
        let disk = disk.await?;
        let link = disk.run(move |disk| links::check(&found, disk)).await?;
        Some(LinkDto {
            block: Some(block),
            row,
            start_col: link.columns.start as u32,
            end_col: link.columns.end as u32,
            path: link.path.to_string_lossy().into_owned(),
            dir: link.dir,
            url: false,
        })
    })
    .await
}

/// The command that goes into a linked folder from where the shell is now.
#[frb(sync)]
pub fn term_link_cd(id: u64, path: String) -> String {
    let cwd = session(id).and_then(|session| session.look(|state| state.blocks.as_ref().and_then(|blocks| blocks.cwd.clone())));
    links::cd_command(std::path::Path::new(&path), cwd.as_deref())
}

// ---- the files beside the terminal ----

/// A name in a folder of the file tree.
pub struct TreeEntry {
    pub name: String,
    pub dir: bool,
}

/// One folder as read. `entries` is None when it can't be read.
pub struct TreeFolder {
    pub dir: String,
    pub entries: Option<Vec<TreeEntry>>,
}

/// The disk the shell of a terminal runs on.
/// The home folder where the shell runs, to show paths short. None until
/// the shell has said it.
#[frb(sync)]
pub fn term_home(id: u64) -> Option<String> {
    session(id)?.look(|state| state.blocks.as_ref()?.home.as_ref().map(|home| home.to_string_lossy().into_owned()))
}

#[frb(ignore)]
pub(crate) async fn term_disk(id: u64) -> Result<Disk, ApiError> {
    let gone = || ApiError::new("gone", "The terminal is not connected.");
    let (_, _, disk) = shell_place(id).ok_or_else(gone)?;
    run(disk).await.ok_or_else(gone)
}

/// Reads folders for the file tree, where the shell runs: this computer or
/// the server. Nothing comes back when the shell is not connected.
pub async fn term_tree_read(id: u64, dirs: Vec<String>) -> Vec<TreeFolder> {
    let Ok(disk) = term_disk(id).await else { return Vec::new() };
    disk.run(move |disk| {
        dirs.into_iter()
            .map(|dir| {
                let entries = tree::read(disk, std::path::Path::new(&dir))
                    .map(|entries| entries.into_iter().map(|entry| TreeEntry { name: entry.name, dir: entry.dir }).collect());
                TreeFolder { dir, entries }
            })
            .collect()
    })
    .await
}

/// Gives a file or folder a new name, beside where it is.
pub async fn term_tree_rename(id: u64, from: String, name: String) -> Result<String, ApiError> {
    if let Some(why) = tree::bad_name(&name) {
        return Err(ApiError::new("name", why));
    }
    let from = PathBuf::from(from);
    let to = from.parent().ok_or_else(|| ApiError::new("name", "It has no folder."))?.join(&name);
    let disk = term_disk(id).await?;
    let target = to.clone();
    disk.run(move |disk| disk.rename(&from, &target)).await.map_err(|err| ApiError::new("disk", err.to_string()))?;
    Ok(to.to_string_lossy().into_owned())
}

/// Makes an empty file, or a folder, in `dir`.
pub async fn term_tree_create(id: u64, dir: String, name: String, folder: bool) -> Result<String, ApiError> {
    if let Some(why) = tree::bad_name(&name) {
        return Err(ApiError::new("name", why));
    }
    let path = PathBuf::from(dir).join(&name);
    let disk = term_disk(id).await?;
    let target = path.clone();
    disk.run(move |disk| disk.create(&target, folder)).await.map_err(|err| ApiError::new("disk", err.to_string()))?;
    Ok(path.to_string_lossy().into_owned())
}

/// Deletes a file or folder. On this computer it goes to the Trash.
pub async fn term_tree_remove(id: u64, path: String, dir: bool) -> Result<(), ApiError> {
    let disk = term_disk(id).await?;
    disk.run(move |disk| disk.remove(std::path::Path::new(&path), dir)).await.map_err(|err| ApiError::new("disk", err.to_string()))
}

/// Saves a copy of a server's file in Downloads. Returns where it is.
pub async fn term_tree_download(id: u64, path: String) -> Result<String, ApiError> {
    super::files::may_copy()?;
    let disk = term_disk(id).await?;
    disk.run(move |disk| tree::download(disk, std::path::Path::new(&path)))
        .await
        .map(|local| local.to_string_lossy().into_owned())
        .map_err(|err| ApiError::new("disk", err))
}

/// Shows a file of this computer in Finder, Explorer or the file manager.
pub async fn reveal_path(path: String) -> Result<(), ApiError> {
    run(async move {
        let path = PathBuf::from(path);
        let mut command;
        if cfg!(target_os = "macos") {
            command = std::process::Command::new("open");
            command.arg("-R").arg(&path);
        } else if cfg!(windows) {
            command = std::process::Command::new("explorer");
            command.arg(format!("/select,{}", path.display()));
        } else {
            // A file manager is asked for the folder: none of them agree on
            // how to point at one file.
            command = std::process::Command::new("xdg-open");
            command.arg(if path.is_dir() { path.as_path() } else { path.parent().unwrap_or(&path) });
        }
        command.spawn().map(drop).map_err(|err| ApiError::new("io", format!("Could not show it: {err}")))
    })
    .await
}

// ---------------------------------------------------------------- drops

/// What a path dropped on a terminal is.
pub enum DropKind {
    Folder,
    /// A file that reads as text, which opens in the editor.
    Text,
    Other,
}

/// One file or folder dropped on a terminal of this computer.
pub struct DroppedItem {
    pub kind: DropKind,
    pub path: String,
    /// The path as one word for the shell. None when no quoting keeps the
    /// shell from acting on the name.
    pub word: Option<String>,
}

/// Looks at what was dropped on a terminal of this computer.
pub async fn term_drop_sort(paths: Vec<String>) -> Vec<DroppedItem> {
    let sort = move || {
        paths
            .into_iter()
            .map(|path| {
                let (kind, path) = match drop::sort(PathBuf::from(path)) {
                    drop::Dropped::Folder(path) => (DropKind::Folder, path),
                    drop::Dropped::Text(path) => (DropKind::Text, path),
                    drop::Dropped::Other(path) => (DropKind::Other, path),
                };
                DroppedItem {
                    kind,
                    word: drop::shell_word(&path),
                    path: path.to_string_lossy().into_owned(),
                }
            })
            .collect()
    };
    tokio::task::spawn_blocking(sort).await.unwrap_or_default()
}

/// The command that makes the folder named by `word` the shell's folder.
#[frb(sync)]
pub fn term_cd_command(word: String) -> String {
    drop::cd_command(&word)
}

// ------------------------------------------------------------------- ask

/// A question asked before in the same terminal, and the command it got.
pub struct AskTurn {
    pub question: String,
    pub script: String,
}

/// The answer to a question typed after `>` in the command box.
pub struct AskAnswer {
    /// The command. Empty when the model had none to give.
    pub script: String,
    /// What the model said in place of a command.
    pub said: String,
    /// It only looks and changes nothing, so Enter may run it.
    pub looks_only: bool,
    /// What it does that is worth a read first. Empty when it only looks.
    pub warning: String,
    pub model: String,
}

/// The model that answers questions typed after `>`. None when that can't
/// work: AI or this use is off, or no LLM is ready.
pub async fn term_ask_model() -> Option<String> {
    let app = state::app().ok()?;
    let settings = app.settings.get();
    let services = app.services.clone();
    run(async move {
        let saved = ai::saved_keys(&services, &settings).await;
        ask::ready(&settings, &saved)
    })
    .await
}

/// Where a terminal's commands run, as the model is told it.
fn ask_place(id: u64) -> Option<ask::Place> {
    let app = state::app().ok()?;
    app.terminal(id)?.look(|state| ask::place(state, |host| app.systems.of(host)))
}

/// Asks the LLM for a command that does what `question` says, in terminal
/// `id`. `before` are earlier questions there, oldest first. Nothing runs.
pub async fn term_ask(id: u64, question: String, before: Vec<AskTurn>) -> Result<AskAnswer, ApiError> {
    let failed = |message: String| ApiError::new("failed", message);
    let app = state::app()?;
    let settings = app.settings.get();
    let place = ask_place(id).ok_or_else(|| failed("This terminal takes no commands.".into()))?;
    // A test may only talk to its own stand-in on this computer.
    if state::test_mode() && ai::pick_for(&settings, Feature::Ask).is_some_and(|(provider, _)| !somme_ai::llm::is_local(&provider.base_url)) {
        return Err(failed("A test can't reach the web.".into()));
    }
    let services = app.services.clone();
    let before: Vec<ask::Turn> = before.into_iter().map(|turn| ask::Turn { question: turn.question, script: turn.script }).collect();
    let answer = run(async move { ask::ask(&services, &settings, &place, &before, &question).await }).await.map_err(failed)?;
    Ok(AskAnswer { script: answer.script, said: answer.said, looks_only: answer.looks_only, warning: answer.warning, model: answer.model })
}

/// Whether the shell is at its prompt, not running a program. Without
/// Somme's hooks that is a guess: no full-screen program is open.
#[frb(sync)]
pub fn term_shell_waits(id: u64) -> bool {
    session(id).is_some_and(|session| {
        session.look(|state| match &state.blocks {
            Some(blocks) if blocks.ready => state.at_prompt(),
            _ => !state.mode().contains(alacritty_terminal::term::TermMode::ALT_SCREEN),
        })
    })
}

/// Puts pictures pasted from the clipboard, files on this computer, where the
/// shell runs. Gives their paths there, each as one word for the shell.
pub async fn term_place_pictures(id: u64, paths: Vec<String>) -> Result<Vec<String>, ApiError> {
    super::files::may_copy()?;
    let failed = |why: String| ApiError::new("paste", why);
    let (_, _, disk) = shell_place(id).ok_or_else(|| failed("The terminal is not connected.".to_owned()))?;
    let disk = run(disk).await.ok_or_else(|| failed("This server doesn't take files.".to_owned()))?;
    disk.run(move |disk| {
        paths
            .iter()
            .map(|path| {
                let there = disk.place_picture(std::path::Path::new(path)).map_err(|err| err.to_string())?;
                let word = if disk.is_local() { drop::shell_word(&there) } else { drop::server_word(&there) };
                word.ok_or_else(|| "Its name has characters the shell would act on.".to_owned())
            })
            .collect::<Result<Vec<_>, String>>()
    })
    .await
    .map_err(failed)
}

/// What an upload did.
pub struct Uploaded {
    pub files: u64,
    /// The folder on the server, in short.
    pub dir: String,
}

/// Copies files and folders from this computer into the shell's folder on
/// the server, or its home folder when the shell doesn't say where it is.
pub async fn term_upload(id: u64, paths: Vec<String>) -> Result<Uploaded, ApiError> {
    super::files::may_copy()?;
    let failed = |why: String| ApiError::new("upload", why);
    let (cwd, _, disk) = shell_place(id).ok_or_else(|| failed("The terminal is not connected.".to_owned()))?;
    let disk = run(disk).await.ok_or_else(|| failed("This server doesn't take files.".to_owned()))?;
    if disk.is_local() {
        return Err(failed("This is not a server.".to_owned()));
    }
    disk.run(move |disk| {
        let home = disk.find_home();
        let dir = cwd.or_else(|| home.clone()).ok_or_else(|| "Somme can't tell which folder the shell is in.".to_owned())?;
        let mut files = 0;
        for path in &paths {
            let path = std::path::Path::new(path);
            let name = path.file_name().map(|name| name.to_string_lossy().into_owned()).unwrap_or_default();
            files += disk.upload(path, &dir).map_err(|err| format!("{name}: {err}"))?;
        }
        Ok(Uploaded {
            files,
            dir: somme_core::terminal::blocks::short_path(&dir, home.as_deref()),
        })
    })
    .await
    .map_err(failed)
}
