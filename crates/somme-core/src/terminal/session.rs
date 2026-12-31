//! One terminal: the emulator state plus the live connection behind it.
//!
//! Nothing here draws. The screen is told when something changed, then asks
//! for a frame (`terminal::frame`) and the rows it needs.

mod past;
pub mod share;

use std::future::Future;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Weak};
use std::time::{Duration, Instant};

use alacritty_terminal::event::{Event as TermEvent, EventListener, WindowSize};
use alacritty_terminal::grid::Dimensions;
use alacritty_terminal::index::{Column, Line, Point as GridPoint, Side};
use alacritty_terminal::selection::{Selection, SelectionType};
use alacritty_terminal::term::{Config as TermConfig, Term, TermMode};
use alacritty_terminal::vte::ansi::Processor;
use futures::StreamExt as _;
use futures::channel::mpsc;
use parking_lot::Mutex;
use somme_application::error::AppError;
use somme_application::ports::{GatewayError, OutputSink, Replay, ShellOptions, TermSize};
use somme_application::services::OnServer;
use somme_domain::Id;
use tokio::sync::mpsc as io_mpsc;
use tokio::task::JoinHandle;

use crate::github::repo::{self, Repo};
use crate::runtime;
use crate::services::Services;
use crate::settings::SettingsStore;
use crate::terminal::blocks::{self, Block, BlockState, GitInfo};
use crate::terminal::colors;
use crate::terminal::disk::Disk;
use crate::terminal::keys::{self, Keystroke, Modifiers};
use crate::terminal::log::{self, SessionLog};
use crate::terminal::marks::{Mark, MarkScanner, Piece};
use crate::terminal::mask::{self, Masker};
use crate::terminal::mouse::{self, ReportButton, ReportKind};
use crate::terminal::snapshot::Unfinished;
use past::Past;
use share::Guest;

/// How long a new terminal waits for the shell hooks before showing a classic screen.
pub const HOOKS_WAIT: Duration = Duration::from_secs(3);

#[derive(Clone, Copy, Debug)]
pub struct GridSize {
    pub columns: usize,
    pub lines: usize,
    pub cell_width: f32,
    pub cell_height: f32,
}

impl Default for GridSize {
    fn default() -> Self {
        Self {
            columns: 80,
            lines: 24,
            cell_width: 8.,
            cell_height: 17.,
        }
    }
}

impl GridSize {
    fn term_size(self) -> TermSize {
        TermSize {
            cols: self.columns as u16,
            rows: self.lines as u16,
        }
    }
}

impl Dimensions for GridSize {
    fn total_lines(&self) -> usize {
        self.lines
    }

    fn screen_lines(&self) -> usize {
        self.lines
    }

    fn columns(&self) -> usize {
        self.columns
    }
}

/// Collects events the emulator raises while parsing, handled right after.
#[derive(Clone, Default)]
pub struct Listener(Arc<Mutex<Vec<TermEvent>>>);

impl EventListener for Listener {
    fn send_event(&self, event: TermEvent) {
        self.0.lock().push(event);
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SessionTarget {
    Local,
    Ssh { host_id: Id, label: String },
    /// A shell on another of the user's computers, by its id. With `tab`, the
    /// one already open there in that tab; else a new one.
    Device { id: String, label: String, tab: Option<u64> },
    /// A recorded session played back from its log file. Nothing is sent anywhere.
    Replay { label: String, file: String },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Status {
    Connecting,
    Connected,
    Closed(Option<String>),
    Failed(String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SessionEvent {
    TitleChanged,
    Bell,
    StatusChanged,
    /// A command started, or the shell is back at its prompt.
    PhaseChanged,
    /// The shell moved in or out of a GitHub repository.
    RepoChanged,
    /// A command is done after running this many seconds. Not said of one on
    /// another of the user's computers, which says it itself.
    CommandEnded { seconds: u32 },
}

/// Whoever shows the terminal. Calls come from background threads and must
/// return quickly.
pub trait SessionWatcher: Send + Sync + 'static {
    /// Something on screen changed. Not called again until a frame is taken.
    fn changed(&self);
    fn event(&self, event: SessionEvent);
    /// A program on the other side put text in the clipboard, and the user allows it.
    fn clipboard(&self, text: String);
}

/// Command blocks for a shell that runs Somme's hooks.
#[derive(Default)]
pub struct Blocks {
    pub list: Vec<Block>,
    /// Set once the shell's first prompt mark arrives.
    pub ready: bool,
    /// The shell's folder at its last prompt. On a server it is the server's folder.
    pub cwd: Option<PathBuf>,
    pub git: Option<GitInfo>,
    /// The GitHub repository `origin` points at, for the shell's folder.
    pub repo: Option<Repo>,
    /// The shell's PATH, for completing command names.
    pub path: Option<String>,
    /// The user's home folder where the shell runs.
    pub home: Option<PathBuf>,
    /// The command sent from the editor, until the shell starts it.
    pending: Option<String>,
    /// Since when the view waits for the hooks' first mark. Unset when the
    /// shell runs without them.
    waiting_since: Option<Instant>,
}

impl Blocks {
    pub fn live(&self) -> Option<&Block> {
        self.list.last().filter(|block| block.is_live())
    }

    fn live_mut(&mut self) -> Option<&mut Block> {
        self.list.last_mut().filter(|block| block.is_live())
    }

    /// Lets go of the oldest finished blocks while the finished ones hold
    /// more than `limit` rows: the session keeps as much history as the
    /// scrollback setting says, as a terminal does. True when any went.
    pub fn trim(&mut self, limit: usize) -> bool {
        let mut kept: usize = self.list.iter().filter(|block| !block.is_live()).map(Block::rows).sum();
        let mut gone = 0;
        // The newest finished block always stays, however big.
        while kept > limit && gone + 1 < self.list.iter().filter(|block| !block.is_live()).count() {
            kept -= self.list[gone].rows();
            gone += 1;
        }
        if gone == 0 {
            return false;
        }
        self.list.drain(..gone);
        true
    }
}

enum Output {
    Data(Vec<u8>),
    Replay(Replay),
    Lost(String),
    Closed(Option<String>),
}

enum Io {
    Write(Vec<u8>),
    Resize(TermSize),
    /// The screen written down, for a shell that goes on without Somme.
    Screen { at: u64, size: TermSize, bytes: Vec<u8> },
    Memo(zeroize::Zeroizing<String>),
}

struct ChannelSink(mpsc::UnboundedSender<Output>);

impl OutputSink for ChannelSink {
    fn data(&self, bytes: &[u8]) {
        let _ = self.0.unbounded_send(Output::Data(bytes.to_vec()));
    }

    fn closed(&self, reason: Option<String>) {
        let _ = self.0.unbounded_send(Output::Closed(reason));
    }

    fn lost(&self, reason: String) {
        let _ = self.0.unbounded_send(Output::Lost(reason));
    }

    fn replay(&self, piece: Replay) {
        let _ = self.0.unbounded_send(Output::Replay(piece));
    }
}

/// Which screen of a session something is about: the one output goes to now,
/// or one command block.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScreenRef {
    Main,
    Block(u64),
}

/// What to tell the watcher once the state is unlocked again.
enum Effect {
    Event(SessionEvent),
    Clipboard(String),
}

/// Keeps the branch and changes up to date while files change.
struct GitWatch {
    root: PathBuf,
    _watcher: Option<notify::RecommendedWatcher>,
    task: JoinHandle<()>,
}

impl Drop for GitWatch {
    fn drop(&mut self) {
        self.task.abort();
    }
}

/// How long changes settle before the branch and changes are read again.
const GIT_SETTLE: Duration = Duration::from_millis(600);
/// Where watching a whole repo costs too much, it is read this often.
const GIT_POLL: Duration = Duration::from_secs(4);

/// Whether a change at `path` can change what `git diff HEAD` says.
fn moves_git(root: &Path, path: &Path) -> bool {
    let Ok(inside) = path.strip_prefix(root) else { return false };
    let mut parts = inside.components().map(|part| part.as_os_str().to_string_lossy());
    match parts.next().as_deref() {
        // A commit or a branch switch; the rest of .git is git's own work.
        Some(".git") => matches!(parts.next().as_deref(), Some("HEAD" | "refs" | "packed-refs")),
        Some(_) => !inside.components().any(|part| matches!(part.as_os_str().to_str(), Some("target" | "node_modules"))),
        None => false,
    }
}

/// Secrets loaded into a shell: from where, and their names.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LoadedSecrets {
    /// Like `wren · Production`.
    pub label: String,
    pub names: Vec<String>,
}

/// Why secrets could not go into a shell.
#[derive(Debug, Clone, Copy, PartialEq, Eq, thiserror::Error)]
pub enum LoadError {
    #[error("This terminal has ended.")]
    NotRunning,
    #[error("Secrets load into zsh and bash with Somme's shell hooks. This terminal has none.")]
    NoHooks,
    #[error("A command is running. Load secrets at the prompt.")]
    Busy,
    #[error("This tab runs on your other computer. Load secrets into it there.")]
    Elsewhere,
}

/// The part of a session that changes, behind one lock.
pub struct State {
    me: Weak<Shared>,
    services: Arc<Services>,
    settings: Arc<SettingsStore>,
    effects: Vec<Effect>,
    touched: bool,
    pub target: SessionTarget,
    /// The shell has administrator rights: root's, through `sudo`, on this
    /// computer or a server; an elevated one on Windows.
    pub admin: bool,
    /// A shell that goes on from an earlier run of Somme, and this session's
    /// tie to it.
    past: Past,
    /// Where a local shell starts. Unset means the home folder.
    start_dir: Option<PathBuf>,
    pub status: Status,
    pub started_at: Instant,
    title: Option<String>,
    /// The block whose command set that title.
    title_by: Option<u64>,
    /// The name the user gave its tab, for other computers to see.
    pub name: Option<String>,
    /// The folder the system last said a local shell is in, and when. For
    /// shells that never say it themselves, as cmd.exe and PowerShell.
    dir_seen: Mutex<Option<(Instant, Option<PathBuf>)>>,
    term: Term<Listener>,
    parser: Processor,
    listener: Listener,
    /// What the emulator holds back, for a computer that joins meanwhile.
    unfinished: Unfinished,
    /// The size of the screen. Other than `view` only while another computer
    /// shows this terminal too.
    size: GridSize,
    /// What fits the window here.
    view: GridSize,
    /// Computers that joined, and the one whose window gives the size. None:
    /// the window here does.
    guests: Vec<Guest>,
    next_guest: u64,
    leader: Option<u64>,
    here_name: String,
    /// The other computer whose window the size fits, if it isn't this one's.
    pub sized_for: Option<String>,
    /// The other computer says which size this screen has.
    led: bool,
    io: Option<io_mpsc::UnboundedSender<Io>>,
    session_id: Option<Id>,
    log: Option<SessionLog>,
    /// Bytes typed since the last newline, used to record shell history.
    line_buffer: String,
    pub history: Vec<String>,
    scanner: MarkScanner,
    /// Swaps loaded secrets' values for their names in what is printed.
    masker: Masker,
    /// The secrets loaded into this shell, if any.
    pub secrets: Option<LoadedSecrets>,
    /// Set when command blocks are on; used once the shell's hooks report in.
    pub blocks: Option<Blocks>,
    git_watch: Option<GitWatch>,
    /// Goes up with every change, so the screen can tell frames apart.
    pub generation: u64,
    /// Goes up when rows the screen already has may be wrong: a new width,
    /// or blocks taken away.
    pub layout_epoch: u64,
    /// The screen that holds the selection, if there is one.
    pub selected: Option<ScreenRef>,
    /// Every block's output is selected, after Select All.
    pub selected_all: bool,
}

struct Shared {
    state: Mutex<State>,
    /// Set while the watcher has been told of a change it has not looked at yet.
    told: AtomicBool,
    watcher: Arc<dyn SessionWatcher>,
}

impl Shared {
    /// Runs `work` on the state, then tells the watcher what came of it.
    fn with<T>(&self, work: impl FnOnce(&mut State) -> T) -> T {
        let mut state = self.state.lock();
        let out = work(&mut state);
        let effects = std::mem::take(&mut state.effects);
        let touched = std::mem::take(&mut state.touched);
        if touched {
            state.generation += 1;
        }
        drop(state);
        for effect in effects {
            match effect {
                Effect::Event(event) => self.watcher.event(event),
                Effect::Clipboard(text) => self.watcher.clipboard(text),
            }
        }
        if touched && !self.told.swap(true, Ordering::AcqRel) {
            self.watcher.changed();
        }
        out
    }
}

/// A handle to one terminal. Cheap to copy; the terminal closes when the
/// last copy is dropped.
#[derive(Clone)]
pub struct Session(Arc<Shared>);

static NEXT_BLOCK: AtomicU64 = AtomicU64::new(1);

/// A new id for a command block, unlike any other in this run of the app.
pub fn next_block_id() -> u64 {
    NEXT_BLOCK.fetch_add(1, Ordering::Relaxed)
}

impl Session {
    pub fn open(
        target: SessionTarget,
        start_dir: Option<PathBuf>,
        services: Arc<Services>,
        settings: Arc<SettingsStore>,
        watcher: Arc<dyn SessionWatcher>,
    ) -> Self {
        Self::start(target, false, None, start_dir, services, settings, watcher)
    }

    /// Like [`Session::open`], for a shell with administrator rights. The
    /// system asks for them in the terminal; nothing of that is kept.
    pub fn open_admin(
        target: SessionTarget,
        start_dir: Option<PathBuf>,
        services: Arc<Services>,
        settings: Arc<SettingsStore>,
        watcher: Arc<dyn SessionWatcher>,
    ) -> Self {
        Self::start(target, true, None, start_dir, services, settings, watcher)
    }

    /// Goes on with a shell of this computer that an earlier Somme left
    /// running, by the name [`State::kept`] gave there. Reconnecting after it
    /// ended starts a new one in `start_dir`.
    pub fn resume(
        kept: String,
        start_dir: Option<PathBuf>,
        services: Arc<Services>,
        settings: Arc<SettingsStore>,
        watcher: Arc<dyn SessionWatcher>,
    ) -> Self {
        Self::start(SessionTarget::Local, false, Some(kept), start_dir, services, settings, watcher)
    }

    /// Goes on with a shell a server holds, by the name [`State::kept`] gave
    /// before. Reconnecting after it ended starts a new one.
    pub fn resume_ssh(
        host_id: Id,
        label: String,
        kept: String,
        services: Arc<Services>,
        settings: Arc<SettingsStore>,
        watcher: Arc<dyn SessionWatcher>,
    ) -> Self {
        Self::start(SessionTarget::Ssh { host_id, label }, false, Some(kept), None, services, settings, watcher)
    }

    /// Finds out in the background whether the connection still works, as
    /// after the phone slept. One that doesn't ends.
    pub fn check(&self) {
        let (services, id) = self.look_only(|state| (state.services.clone(), state.session_id));
        if let Some(id) = id {
            runtime::handle().spawn(async move { services.sessions.check(id).await });
        }
    }

    fn start(
        target: SessionTarget,
        admin: bool,
        resume: Option<String>,
        start_dir: Option<PathBuf>,
        services: Arc<Services>,
        settings: Arc<SettingsStore>,
        watcher: Arc<dyn SessionWatcher>,
    ) -> Self {
        let (scrollback, log_sessions, command_blocks) =
            settings.read(|s| (s.scrollback_lines, s.log_sessions, s.command_blocks));
        let replay = matches!(target, SessionTarget::Replay { .. });
        let joins = matches!(target, SessionTarget::Device { tab: Some(_), .. });
        let config = TermConfig {
            // Keep the whole recording, up to the emulator's limit.
            scrolling_history: if replay { 100_000 } else { scrollback },
            ..TermConfig::default()
        };
        // A joined tab is written down where it runs.
        let log = (log_sessions && !replay && !joins)
            .then(|| SessionLog::create(&services.data_dir, &target))
            .flatten();
        let listener = Listener::default();
        let size = GridSize::default();
        // A joined tab shows blocks when it does where it runs.
        let blocks = (!replay && (command_blocks || joins)).then(Blocks::default);
        let shared = Arc::new_cyclic(|me| Shared {
            state: Mutex::new(State {
                me: me.clone(),
                services,
                settings,
                effects: Vec::new(),
                touched: false,
                target,
                admin,
                past: Past::of(resume),
                start_dir,
                status: Status::Connecting,
                started_at: Instant::now(),
                title: None,
                title_by: None,
                name: None,
                dir_seen: Mutex::new(None),
                term: Term::new(config, &size, listener.clone()),
                parser: Processor::new(),
                listener,
                unfinished: Unfinished::default(),
                size,
                view: size,
                guests: Vec::new(),
                next_guest: 0,
                leader: None,
                here_name: String::new(),
                sized_for: None,
                led: false,
                io: None,
                session_id: None,
                log,
                line_buffer: String::new(),
                history: Vec::new(),
                scanner: MarkScanner::default(),
                masker: Masker::default(),
                secrets: None,
                blocks,
                git_watch: None,
                generation: 0,
                layout_epoch: 0,
                selected: None,
                selected_all: false,
            }),
            told: AtomicBool::new(false),
            watcher,
        });
        let session = Self(shared);
        session.connect();
        session
    }

    /// Runs `work` with the state locked. Keep it short: output waits meanwhile.
    pub fn with<T>(&self, work: impl FnOnce(&mut State) -> T) -> T {
        self.0.with(work)
    }

    /// Like [`Session::with`] for looking only. Also notes that the watcher
    /// has seen the latest change, so the next one is announced again.
    pub fn look<T>(&self, work: impl FnOnce(&State) -> T) -> T {
        self.0.told.store(false, Ordering::Release);
        work(&self.0.state.lock())
    }

    /// Looks, and leaves what the watcher was told as it is: for questions
    /// that are not about the screen.
    pub fn look_only<T>(&self, work: impl FnOnce(&State) -> T) -> T {
        work(&self.0.state.lock())
    }

    /// Opens (or reopens) the connection. Screen contents are kept.
    pub fn connect(&self) {
        self.0.with(State::connect);
    }

    /// Where this shell's files are. On a server, this opens file access over
    /// the session's connection; None when the server offers none.
    pub fn disk(&self) -> impl Future<Output = Option<Disk>> + Send + 'static + use<> {
        self.0.state.lock().disk()
    }
}

impl State {
    fn emit(&mut self, event: SessionEvent) {
        // What happened before is not news. All of it is told at its end.
        if self.past.replaying {
            return;
        }
        self.effects.push(Effect::Event(event));
        self.touched = true;
    }

    fn notify(&mut self) {
        self.touched = true;
    }

    pub fn title(&self) -> String {
        if let SessionTarget::Replay { label, .. } = &self.target {
            return format!("Log: {label}");
        }
        // A local shell's folder says more than the title it sets. So does
        // that of a tab joined from another computer.
        if self.is_joined()
            && let Some(blocks) = self.blocks.as_ref().filter(|blocks| blocks.ready)
            && let Some(cwd) = blocks.cwd.as_deref()
        {
            return blocks::short_path(cwd, blocks.home.as_deref());
        }
        if let SessionTarget::Local = self.target {
            let home = self.blocks.as_ref().and_then(|blocks| blocks.home.clone());
            if let Some(cwd) = self.blocks.as_ref().and_then(|blocks| blocks.cwd.as_deref()) {
                return blocks::short_path(cwd, home.as_deref());
            }
            // cmd.exe calls itself C:\WINDOWS\system32\cmd.exe: the system knows
            // its folder.
            if let Some(dir) = self.seen_dir() {
                return blocks::short_path(&dir, home.or_else(dirs::home_dir).as_deref());
            }
        }
        if let Some(title) = self.title.as_ref().filter(|t| !t.trim().is_empty()) {
            return title.clone();
        }
        self.host_label()
    }

    pub fn host_label(&self) -> String {
        match &self.target {
            SessionTarget::Local if self.admin => "Administrator".to_owned(),
            SessionTarget::Local => "Local Terminal".to_owned(),
            SessionTarget::Ssh { label, .. } | SessionTarget::Device { label, .. } | SessionTarget::Replay { label, .. } => {
                label.clone()
            }
        }
    }

    /// The screen output goes to now: the running block's, or the main one.
    pub fn term(&self) -> &Term<Listener> {
        match self.blocks.as_ref().and_then(Blocks::live) {
            Some(block) => &block.term,
            None => &self.term,
        }
    }

    pub fn term_mut(&mut self) -> &mut Term<Listener> {
        match self.blocks.as_mut().and_then(Blocks::live_mut) {
            Some(block) => &mut block.term,
            None => &mut self.term,
        }
    }

    /// The screen `screen` names, if it is still there.
    pub fn screen(&self, screen: ScreenRef) -> Option<&Term<Listener>> {
        match screen {
            ScreenRef::Main => Some(self.term()),
            ScreenRef::Block(id) => self.block(id).map(|block| &block.term),
        }
    }

    fn screen_mut(&mut self, screen: ScreenRef) -> Option<&mut Term<Listener>> {
        match screen {
            ScreenRef::Main => Some(self.term_mut()),
            ScreenRef::Block(id) => self
                .blocks
                .as_mut()
                .and_then(|blocks| blocks.list.iter_mut().find(|block| block.id == id))
                .map(|block| &mut block.term),
        }
    }

    pub fn block(&self, id: u64) -> Option<&Block> {
        self.blocks.as_ref().and_then(|blocks| blocks.list.iter().find(|block| block.id == id))
    }

    /// Whether the view shows command blocks instead of one screen. Full-screen
    /// programs like vim still get the whole screen.
    pub fn shows_blocks(&self) -> bool {
        match &self.blocks {
            None => false,
            Some(blocks) if blocks.ready => !self.term().mode().contains(TermMode::ALT_SCREEN),
            Some(blocks) => self.is_running() && blocks.waiting_since.is_some_and(|since| since.elapsed() < HOOKS_WAIT),
        }
    }

    /// The view still waits for the shell hooks to report in.
    pub fn waits_for_hooks(&self) -> bool {
        self.blocks.as_ref().is_some_and(|blocks| !blocks.ready) && self.shows_blocks()
    }

    /// The shell waits at its prompt, so the editor can take a command.
    pub fn at_prompt(&self) -> bool {
        self.is_running() && self.blocks.as_ref().is_some_and(|b| b.ready && b.live().is_none())
    }

    pub fn size(&self) -> GridSize {
        self.size
    }

    pub fn mode(&self) -> TermMode {
        *self.term().mode()
    }

    pub fn is_running(&self) -> bool {
        matches!(self.status, Status::Connecting | Status::Connected)
    }

    /// The folder a live local shell is in now. Windows says C:\Users\ann\
    /// for C:\Users\ann; this is without the last separator.
    pub fn current_dir(&self) -> Option<PathBuf> {
        match (&self.target, self.session_id) {
            (SessionTarget::Local, Some(id)) if self.is_running() => {
                self.services.sessions.cwd(id).map(|dir| dir.components().collect())
            }
            _ => None,
        }
    }

    /// [`State::current_dir`], asked at most once a second: titles are read
    /// for every frame.
    fn seen_dir(&self) -> Option<PathBuf> {
        let mut seen = self.dir_seen.lock();
        if let Some((at, dir)) = seen.as_ref()
            && at.elapsed() < Duration::from_secs(1)
        {
            return dir.clone();
        }
        let dir = self.current_dir();
        *seen = Some((Instant::now(), dir.clone()));
        dir
    }

    pub fn is_replay(&self) -> bool {
        matches!(self.target, SessionTarget::Replay { .. })
    }

    /// Whether the shell runs on this computer, so its folders are local ones.
    pub fn is_local(&self) -> bool {
        matches!(self.target, SessionTarget::Local)
    }

    pub fn disk(&self) -> impl Future<Output = Option<Disk>> + Send + 'static + use<> {
        let local = self.is_local();
        let id = self.session_id.filter(|_| self.is_running());
        let home = self.blocks.as_ref().and_then(|blocks| blocks.home.clone());
        let services = self.services.clone();
        async move {
            if local {
                return Some(Disk::Local);
            }
            let id = id?;
            let files = runtime::io(async move { services.sessions.files(id).await }).await?;
            Some(Disk::Remote { files, home })
        }
    }

    pub fn connect(&mut self) {
        if let SessionTarget::Replay { file, .. } = &self.target {
            self.load_replay(file.clone());
            return;
        }
        let (output_tx, output_rx) = mpsc::unbounded();
        let (io_tx, io_rx) = io_mpsc::unbounded_channel();
        self.io = Some(io_tx);
        self.session_id = None;
        self.status = Status::Connecting;
        // The screen stays, and so does all that is known of it.
        let goes_on = self.past.will_go_on();
        if !goes_on {
            self.started_at = Instant::now();
            self.unfinished = Unfinished::default();
            self.led = false;
            self.sized_for = None;
            self.set_size(self.view);
        }
        let resume = self.past.start();
        // A new secret for each shell, so output from programs cannot fake marks.
        let token = (self.blocks.is_some() && resume.is_none()).then(|| uuid::Uuid::new_v4().simple().to_string());
        if !goes_on {
            self.scanner = token.as_deref().map(MarkScanner::new).unwrap_or_default();
        }
        let size = self.size;
        if let Some(blocks) = self.blocks.as_mut().filter(|_| !goes_on) {
            if let Some(block) = blocks.live_mut() {
                block.finish(-1, size);
            }
            blocks.ready = false;
            blocks.waiting_since = Some(Instant::now());
        }
        self.emit(SessionEvent::StatusChanged);

        let me = self.me.clone();
        runtime::handle().spawn(async move {
            let mut batches = output_rx.ready_chunks(256);
            while let Some(batch) = batches.next().await {
                let Some(shared) = me.upgrade() else { break };
                let holding = shared.with(|state| {
                    for output in batch {
                        state.handle_output(output);
                    }
                    // So the Logs page can open a session that is still running.
                    if let Some(log) = state.log.as_mut() {
                        log.flush();
                    }
                    state.notify();
                    state.keep_soon();
                    state.masker.holding()
                });
                // The start of a secret came last: show it if no rest follows.
                if holding {
                    let me = me.clone();
                    runtime::handle().spawn(async move {
                        tokio::time::sleep(std::time::Duration::from_millis(40)).await;
                        if let Some(shared) = me.upgrade() {
                            shared.with(State::flush_masked);
                        }
                    });
                }
            }
        });

        let services = self.services.clone();
        let target = self.target.clone();
        let resumed = resume.is_some();
        let admin = self.admin;
        let start_dir = self.start_dir.clone();
        let size = self.view.term_size();
        let me = self.me.clone();
        runtime::handle().spawn(async move {
            let sink: Arc<dyn OutputSink> = Arc::new(ChannelSink(output_tx));
            let sessions = services.sessions.clone();
            let opened = match target {
                SessionTarget::Local if let Some(resume) = &resume => sessions.resume_local(&resume.kept, move |_| sink),
                SessionTarget::Local => {
                    // A shell with administrator rights looks for programs
                    // where root does, and nowhere else: folders of the
                    // user's, like Homebrew's, can be changed by any program.
                    let options = ShellOptions {
                        dir: start_dir.as_deref(),
                        marks: token.as_deref(),
                        admin,
                    };
                    if admin {
                        sessions.open_local_admin(size, options, move |_| sink).await
                    } else {
                        sessions.open_local(size, options, move |_| sink)
                    }
                }
                SessionTarget::Ssh { host_id, .. } => {
                    let resume = resume.as_ref().map(|resume| (&*resume.kept, resume.from));
                    let how = OnServer { size, marks: token.as_deref(), root: admin, resume };
                    sessions.open_ssh(host_id, how, move |_| sink).await
                }
                SessionTarget::Device { id, tab: Some(tab), .. } => {
                    sessions.join_device(&id, tab, size, token.as_deref().unwrap_or_default(), move |_| sink).await
                }
                SessionTarget::Device { id, .. } => sessions.open_device(&id, size, token.as_deref(), move |_| sink).await,
                SessionTarget::Replay { .. } => unreachable!("replays never connect"),
            };
            let Some(shared) = me.upgrade() else {
                // Closed while it was still connecting.
                if let Ok(id) = opened {
                    services.sessions.close(id).await;
                }
                return;
            };
            shared.with(|state| {
                match opened {
                    Ok(id) => {
                        state.session_id = Some(id);
                        let kept = services.sessions.kept(id);
                        state.past.kept = kept.is_some();
                        state.past.writes = state.past.kept && state.is_local();
                        state.past.name = kept.filter(|_| !state.is_local());
                        // Values hidden before stay hidden in a new shell.
                        if !resumed && !state.masker.is_empty() {
                            state.keep_memo();
                        }
                        if state.status == Status::Connecting {
                            state.status = Status::Connected;
                        }
                        // A shell with administrator rights asks for the password
                        // first: the screen shows at once, and the blocks come
                        // with the first prompt.
                        state.wait_for_hooks(services.sessions.has_hooks(id) && !state.admin && !resumed);
                        // The size may have changed while it was connecting.
                        if !state.is_joined() && !state.past.replaying {
                            state.ask_size();
                        } else if state.blocks.as_ref().is_some_and(|blocks| blocks.ready) {
                            // The folder came before its files could be asked for.
                            state.refresh_repo();
                        }
                        runtime::handle().spawn(write_loop(services, id, io_rx));
                    }
                    // The server was restarted, or it was ended there.
                    Err(AppError::Gateway(GatewayError::Ended)) if resumed => {
                        state.closed(Some("This terminal ended while Somme was away.".into()));
                    }
                    Err(err) => {
                        state.io = None;
                        if state.is_local() {
                            state.past.end();
                        } else {
                            state.past.failed(matches!(err, AppError::Gateway(GatewayError::Connection(_))));
                        }
                        state.status = Status::Failed(err.to_string());
                        if let Some(log) = state.log.as_mut() {
                            log.note(&format!("Connection failed: {err}"));
                        }
                    }
                }
                state.emit(SessionEvent::StatusChanged);
            });
        });
    }

    /// Waits a little for the hooks' first mark, or shows the classic screen
    /// right away when the shell runs without them.
    fn wait_for_hooks(&mut self, hooks: bool) {
        let Some(blocks) = self.blocks.as_mut().filter(|blocks| !blocks.ready) else { return };
        blocks.waiting_since = hooks.then(Instant::now);
        if hooks {
            let me = self.me.clone();
            runtime::handle().spawn(async move {
                tokio::time::sleep(HOOKS_WAIT + Duration::from_millis(20)).await;
                if let Some(shared) = me.upgrade() {
                    shared.with(State::notify);
                }
            });
        }
    }

    fn load_replay(&mut self, file: String) {
        self.status = Status::Closed(None);
        let data_dir = self.services.data_dir.clone();
        let me = self.me.clone();
        runtime::handle().spawn(async move {
            let bytes = tokio::task::spawn_blocking(move || log::read(&data_dir, &file)).await;
            let Some(shared) = me.upgrade() else { return };
            shared.with(|state| {
                match bytes {
                    Ok(Ok(bytes)) => state.replay(&bytes),
                    Ok(Err(err)) => state.status = Status::Failed(format!("Could not read the log: {err}")),
                    Err(err) => state.status = Status::Failed(format!("Could not read the log: {err}")),
                }
                state.emit(SessionEvent::StatusChanged);
            });
        });
    }

    /// Plays a log back at the sizes it was recorded at, then fits it to this view.
    fn replay(&mut self, bytes: &[u8]) {
        let view_size = self.view;
        self.term.resize(GridSize::default());
        for chunk in log::chunks(bytes) {
            match chunk {
                log::Chunk::Output(bytes) => self.parser.advance(&mut self.term, bytes),
                log::Chunk::Size { columns, lines } => self.term.resize(GridSize {
                    columns,
                    lines,
                    ..view_size
                }),
            }
        }
        self.term.resize(view_size);
        self.size = view_size;
        self.layout_epoch += 1;
        // Replies the recording asks for have nowhere to go.
        self.listener.0.lock().clear();
    }

    fn handle_output(&mut self, output: Output) {
        match output {
            Output::Replay(piece) => self.on_replay(piece),
            Output::Data(bytes) => {
                self.past.printed(bytes.len());
                let bytes = if self.masker.is_empty() { bytes } else { self.masker.mask(&bytes) };
                self.take_output(bytes);
            }
            Output::Closed(reason) => {
                let held = self.masker.flush();
                if !held.is_empty() {
                    self.take_output(held);
                }
                self.closed(reason);
            }
            Output::Lost(reason) => self.lost(reason),
        }
    }

    /// Bytes held back for the rest of a secret, shown once none came.
    fn flush_masked(&mut self) {
        let held = self.masker.flush();
        if !held.is_empty() {
            self.take_output(held);
            self.notify();
        }
    }

    fn take_output(&mut self, bytes: Vec<u8>) {
        if bytes.is_empty() {
            return;
        }
        if self.status == Status::Connecting {
            self.status = Status::Connected;
            self.emit(SessionEvent::StatusChanged);
        }
        if let Some(log) = self.log.as_mut().filter(|_| !self.past.replaying || self.past.goes_on) {
            log.write(&bytes);
        }
        if self.blocks.is_some() {
            let mut scanner = std::mem::take(&mut self.scanner);
            scanner.scan(&bytes, |piece| match piece {
                Piece::Output(bytes) => self.feed(bytes),
                Piece::Mark(mark) => self.on_mark(mark),
            });
            self.scanner = scanner;
        } else {
            self.feed(&bytes);
        }
    }

    fn closed(&mut self, reason: Option<String>) {
        self.past.end();
        self.io = None;
        self.session_id = None;
        let size = self.size;
        if let Some(block) = self.blocks.as_mut().and_then(Blocks::live_mut) {
            block.finish(0, size);
        }
        if let Some(log) = self.log.as_mut() {
            log.note(reason.as_deref().unwrap_or("Session closed"));
        }
        self.end_sharing(reason.as_deref());
        self.led = false;
        self.status = Status::Closed(reason);
        self.set_size(self.view);
        self.emit(SessionEvent::StatusChanged);
    }

    fn feed(&mut self, bytes: &[u8]) {
        self.unfinished.follow(bytes);
        self.share_output(bytes);
        let term = match self.blocks.as_mut().and_then(Blocks::live_mut) {
            Some(block) => &mut block.term,
            None => &mut self.term,
        };
        self.parser.advance(term, bytes);
        self.drain_term_events();
    }

    fn new_block_term(&self) -> Term<Listener> {
        let config = TermConfig {
            scrolling_history: self.settings.read(|s| s.scrollback_lines),
            ..TermConfig::default()
        };
        Term::new(config, &self.size, self.listener.clone())
    }

    fn on_mark(&mut self, mark: Mark) {
        if !matches!(mark, Mark::Prompt { .. } | Mark::Accepted | Mark::Command(_) | Mark::Path(_) | Mark::Home(_)) {
            return self.on_shared_mark(mark);
        }
        self.share_mark(&mark);
        let size = self.size;
        let fresh = self.new_block_term();
        let keep_history = self.settings.read(|s| s.keep_history);
        let history = self.settings.read(|s| s.scrollback_lines).max(1_000);
        let now = self.past.now();
        let mut ended = None;
        let Some(blocks) = self.blocks.as_mut() else { return };
        match mark {
            Mark::Prompt { exit, cwd } => {
                if !blocks.ready {
                    blocks.ready = true;
                    // What the shell printed so far, like a server's welcome
                    // message, becomes the first block. The main screen then only
                    // holds hidden prompts, so it needs no history.
                    let config = TermConfig {
                        scrolling_history: 0,
                        ..TermConfig::default()
                    };
                    let startup = std::mem::replace(&mut self.term, Term::new(config, &size, self.listener.clone()));
                    blocks.list.extend(Block::startup(startup, size));
                }
                if let Some(block) = blocks.live_mut() {
                    block.finish_at(exit, size, now);
                    if let BlockState::Done { took, .. } = block.state {
                        ended = u32::try_from(took.as_secs()).ok();
                    }
                    if blocks::clears_screen(&block.command) {
                        blocks.list.clear();
                        self.layout_epoch += 1;
                        self.selected = None;
                        self.selected_all = false;
                    } else if blocks.trim(history) {
                        // The oldest output went: the view lays out again.
                        self.layout_epoch += 1;
                        self.selected = None;
                    }
                }
                blocks.pending = None;
                let moved = blocks.cwd != cwd;
                blocks.cwd = cwd;
                if moved {
                    blocks.git = None;
                    // The tab names the folder, so it changes too.
                    self.emit(SessionEvent::TitleChanged);
                    self.refresh_repo();
                }
                self.refresh_git();
            }
            Mark::Accepted => {
                if blocks.live().is_some() {
                    // The shell asked for more of the line and got it.
                    return;
                }
                let command = blocks.pending.take().unwrap_or_default();
                let branch = blocks.git.as_ref().map(|git| git.branch.clone());
                let mut block = Block::new(command, blocks.cwd.clone(), branch, BlockState::Accepted, fresh);
                block.started = now;
                blocks.list.push(block);
            }
            Mark::Path(path) => {
                blocks.path = Some(path);
                return;
            }
            Mark::Home(home) => {
                blocks.home = Some(home);
                return;
            }
            Mark::Command(command) => {
                match blocks.live_mut() {
                    Some(block) if block.state == BlockState::Accepted => {
                        // Drop the shell's redraw of the line; the block shows the command itself.
                        block.term = fresh;
                        block.state = BlockState::Running;
                        block.started = now;
                        if !command.is_empty() {
                            block.command = command.clone();
                        }
                    }
                    Some(_) => {}
                    None => {
                        let branch = blocks.git.as_ref().map(|git| git.branch.clone());
                        let mut block = Block::new(command.clone(), blocks.cwd.clone(), branch, BlockState::Running, fresh);
                        block.started = now;
                        blocks.list.push(block);
                    }
                }
                if keep_history && !command.trim().is_empty() && self.history.last() != Some(&command) {
                    self.history.push(command);
                }
            }
            // Taken care of above.
            _ => return,
        }
        self.emit(SessionEvent::PhaseChanged);
        if let Some(seconds) = ended.filter(|_| matches!(self.target, SessionTarget::Local | SessionTarget::Ssh { .. })) {
            self.emit(SessionEvent::CommandEnded { seconds });
        }
    }

    /// Looks up the branch and changes for the shell's folder in the background.
    fn refresh_git(&mut self) {
        if !self.is_local() || self.past.replaying {
            return;
        }
        let Some(dir) = self.blocks.as_ref().and_then(|b| b.cwd.clone()) else { return };
        let me = self.me.clone();
        runtime::handle().spawn(async move {
            let lookup = dir.clone();
            let Ok(git) = tokio::task::spawn_blocking(move || blocks::git_info(&lookup)).await else { return };
            let Some(shared) = me.upgrade() else { return };
            shared.with(|state| {
                if let Some(blocks) = state.blocks.as_mut()
                    && blocks.cwd.as_ref() == Some(&dir)
                {
                    let root = git.as_ref().map(|git| git.root.clone());
                    if blocks.git != git {
                        blocks.git = git;
                        state.notify();
                    }
                    state.watch_repo(root);
                }
            });
        });
    }

    /// Reads the branch and changes again whenever files in `root` change.
    fn watch_repo(&mut self, root: Option<PathBuf>) {
        if self.git_watch.as_ref().map(|watch| &watch.root) == root.as_ref() {
            return;
        }
        let Some(root) = root else {
            self.git_watch = None;
            return;
        };
        let (changes, mut changed) = mpsc::unbounded::<()>();
        // Linux watches each folder on its own, too many in a big repo.
        let watcher = if cfg!(target_os = "linux") {
            None
        } else {
            let inside = root.clone();
            notify::recommended_watcher(move |event: notify::Result<notify::Event>| {
                if let Ok(event) = event
                    && event.paths.iter().any(|path| moves_git(&inside, path))
                {
                    let _ = changes.unbounded_send(());
                }
            })
            .and_then(|mut watcher| {
                use notify::Watcher as _;
                watcher.watch(&root, notify::RecursiveMode::Recursive).map(|()| watcher)
            })
            .map_err(|err| tracing::warn!(%err, "the shell's git changes can't follow edits"))
            .ok()
        };
        let polls = watcher.is_none();
        let me = self.me.clone();
        let task = runtime::handle().spawn(async move {
            loop {
                if polls {
                    tokio::time::sleep(GIT_POLL).await;
                } else {
                    if changed.next().await.is_none() {
                        break;
                    }
                    tokio::time::sleep(GIT_SETTLE).await;
                    while changed.try_recv().is_ok() {}
                }
                let Some(shared) = me.upgrade() else { break };
                shared.with(State::refresh_git);
            }
        });
        self.git_watch = Some(GitWatch { root, _watcher: watcher, task });
    }

    /// Looks up the GitHub repository of the shell's folder, here or on the server.
    fn refresh_repo(&mut self) {
        if self.past.replaying {
            return;
        }
        let Some(dir) = self.blocks.as_ref().and_then(|b| b.cwd.clone()) else { return };
        let disk = self.disk();
        let me = self.me.clone();
        runtime::handle().spawn(async move {
            let lookup = dir.clone();
            let found = match disk.await {
                Some(disk) => disk.run(move |disk| repo::find(disk, &lookup)).await,
                None => None,
            };
            let Some(shared) = me.upgrade() else { return };
            shared.with(|state| {
                if let Some(blocks) = state.blocks.as_mut()
                    && blocks.cwd.as_ref() == Some(&dir)
                    && blocks.repo != found
                {
                    blocks.repo = found;
                    state.emit(SessionEvent::RepoChanged);
                }
            });
        });
    }

    /// Runs a command typed in the editor. Returns the bytes sent.
    pub fn run_command(&mut self, command: &str) -> Vec<u8> {
        self.lead(None);
        if let Some(blocks) = self.blocks.as_mut() {
            blocks.pending = Some(command.to_owned());
        }
        // Ctrl-U first drops anything stray in the shell's own line.
        let bytes = if self.term.mode().contains(TermMode::BRACKETED_PASTE) {
            format!("\x15\x1b[200~{}\x1b[201~\r", command.replace('\x1b', ""))
        } else {
            format!("\x15{}\r", command.replace("\r\n", "\r").replace('\n', "\r"))
        };
        let bytes = bytes.into_bytes();
        self.send(bytes.clone());
        self.notify();
        bytes
    }

    /// Runs a line: through the editor path at a blocks prompt, typed otherwise.
    pub fn run(&mut self, text: &str) {
        if self.at_prompt() {
            self.run_command(text.trim_end_matches(['\r', '\n']));
            return;
        }
        let mut bytes = text.replace("\r\n", "\r").replace('\n', "\r").into_bytes();
        if bytes.last() != Some(&b'\r') {
            bytes.push(b'\r');
        }
        self.input(bytes);
    }

    /// Sets secrets in the shell, unseen: Somme's hooks read them from keys
    /// only they take, so nothing is shown, kept in history or written to a
    /// file. From then on their values show as their names. Only at a
    /// prompt of a shell with Somme's hooks, zsh or bash.
    pub fn load_secrets(&mut self, label: &str, pairs: &[(String, zeroize::Zeroizing<String>)]) -> Result<(), LoadError> {
        self.can_load()?;
        let pairs: Vec<(&str, &str)> = pairs.iter().map(|(n, v)| (n.as_str(), v.as_str())).collect();
        self.masker.add(pairs.iter().copied());
        let mut text = zeroize::Zeroizing::new(mask::export_text(pairs.iter().copied()));
        // Names loaded before and not now go.
        let gone: Vec<String> = self
            .secrets
            .as_ref()
            .map(|s| s.names.iter().filter(|n| !pairs.iter().any(|(m, _)| m == n)).cloned().collect())
            .unwrap_or_default();
        if !gone.is_empty() {
            text.push_str(";unset ");
            text.push_str(&gone.join(" "));
        }
        if text.is_empty() {
            text.push(':');
        }
        let keys = zeroize::Zeroizing::new(mask::hook_keys(&text));
        self.secrets = Some(LoadedSecrets { label: label.to_owned(), names: pairs.iter().map(|(n, _)| (*n).to_owned()).collect() });
        // Before the shell has them, so no Somme finds them there unhidden.
        self.keep_memo();
        self.send(keys.to_vec());
        self.emit(SessionEvent::StatusChanged);
        self.notify();
        Ok(())
    }

    /// Takes the loaded secrets out of the shell. Their values stay hidden
    /// in what it prints.
    pub fn unload_secrets(&mut self) -> Result<(), LoadError> {
        let Some(loaded) = self.secrets.as_ref() else { return Ok(()) };
        self.can_load()?;
        let text = format!("unset {}", loaded.names.join(" "));
        self.send(mask::hook_keys(&text));
        self.secrets = None;
        self.keep_memo();
        self.emit(SessionEvent::StatusChanged);
        self.notify();
        Ok(())
    }

    fn can_load(&self) -> Result<(), LoadError> {
        if self.is_replay() || !self.is_running() {
            return Err(LoadError::NotRunning);
        }
        if self.is_joined() {
            return Err(LoadError::Elsewhere);
        }
        // PowerShell takes no hidden keys yet.
        if cfg!(windows) && matches!(self.target, SessionTarget::Local) {
            return Err(LoadError::NoHooks);
        }
        match self.blocks.as_ref() {
            Some(blocks) if blocks.ready => {}
            _ => return Err(LoadError::NoHooks),
        }
        if !self.at_prompt() {
            return Err(LoadError::Busy);
        }
        Ok(())
    }

    /// Removes finished blocks.
    pub fn clear_blocks(&mut self) {
        if let Some(blocks) = self.blocks.as_mut() {
            blocks.list.retain(Block::is_live);
            self.layout_epoch += 1;
            self.selected = None;
            self.selected_all = false;
            self.write_down(None);
            // What was cleared must not come back with the shell.
            self.keep_screen();
            self.notify();
        }
    }

    fn drain_term_events(&mut self) {
        let events = std::mem::take(&mut *self.listener.0.lock());
        // The Somme a joined tab runs in answers the program's questions.
        // What was asked before Somme came back is answered or forgotten.
        let replaying = self.past.replaying;
        let answers = !self.is_joined() && !replaying;
        for event in events {
            match event {
                TermEvent::PtyWrite(_) | TermEvent::ColorRequest(..) | TermEvent::TextAreaSizeRequest(_) if !answers => {}
                TermEvent::PtyWrite(text) => self.send(text.into_bytes()),
                TermEvent::Title(title) => {
                    self.title = Some(title);
                    self.title_by = self.blocks.as_ref().and_then(Blocks::live).map(|block| block.id);
                    self.emit(SessionEvent::TitleChanged);
                }
                TermEvent::ResetTitle => {
                    self.title = None;
                    self.emit(SessionEvent::TitleChanged);
                }
                TermEvent::Bell => self.emit(SessionEvent::Bell),
                // Old logs never touch the clipboard; live servers only when allowed.
                TermEvent::ClipboardStore(_, text) => {
                    if !self.is_replay() && !replaying && self.settings.read(|s| s.remote_clipboard_write) {
                        self.effects.push(Effect::Clipboard(text));
                    }
                }
                // A server may copy into the clipboard but never read it: it could hold a password.
                TermEvent::ClipboardLoad(..) => {}
                TermEvent::ColorRequest(index, format) => {
                    let theme = colors::current();
                    let color = self.term().colors()[index].unwrap_or_else(|| match index {
                        256 => theme.foreground,
                        257 => theme.background,
                        258 => theme.cursor,
                        i if i < 16 => theme.ansi[i],
                        i => colors::resolve(
                            alacritty_terminal::vte::ansi::Color::Indexed(i as u8),
                            self.term().colors(),
                            theme,
                        ),
                    });
                    self.send(format(color).into_bytes());
                }
                TermEvent::TextAreaSizeRequest(format) => {
                    let size = WindowSize {
                        num_lines: self.size.lines as u16,
                        num_cols: self.size.columns as u16,
                        cell_width: self.size.cell_width as u16,
                        cell_height: self.size.cell_height as u16,
                    };
                    self.send(format(size).into_bytes());
                }
                _ => {}
            }
        }
    }

    /// Sends raw bytes to the remote side.
    pub fn send(&mut self, bytes: Vec<u8>) {
        if let Some(io) = &self.io {
            let _ = io.send(Io::Write(bytes));
        }
    }

    /// Sends what the user typed and records shell history.
    pub fn input(&mut self, bytes: Vec<u8>) {
        if !self.is_running() {
            return;
        }
        // With blocks, the shell reports each command itself.
        if self.blocks.is_none() && self.settings.read(|s| s.keep_history) {
            self.track_history(&bytes);
        }
        self.clear_selection();
        self.lead(None);
        self.send(bytes);
        self.notify();
    }

    /// Sends a key that does not type plain text, like an arrow or Ctrl-C.
    /// False when the key types text, which comes through [`State::input`].
    pub fn key(&mut self, key: &Keystroke) -> bool {
        let option_as_meta = self.settings.read(|s| s.option_as_meta);
        match keys::to_esc_str(key, &self.mode(), option_as_meta) {
            Some(bytes) => {
                self.input(bytes.into_owned().into_bytes());
                true
            }
            None => false,
        }
    }

    /// Tells the running program about the mouse, when it asked to hear of it.
    pub fn mouse(&mut self, kind: ReportKind, button: ReportButton, modifiers: &Modifiers, column: usize, line: usize) -> bool {
        match mouse::encode(&self.mode(), kind, button, modifiers, column, line) {
            Some(bytes) => {
                self.lead(None);
                self.send(bytes);
                true
            }
            None => false,
        }
    }

    pub fn paste(&mut self, text: &str) {
        let text = text.replace("\r\n", "\r").replace('\n', "\r");
        let bytes = if self.term().mode().contains(TermMode::BRACKETED_PASTE) {
            let clean = text.replace('\x1b', "");
            format!("\x1b[200~{clean}\x1b[201~").into_bytes()
        } else {
            text.into_bytes()
        };
        self.input(bytes);
    }

    fn track_history(&mut self, bytes: &[u8]) {
        // What is typed into a shell with administrator rights may be the
        // password: none of it is kept. Its commands still come by the hooks.
        if self.admin || self.term().mode().contains(TermMode::ALT_SCREEN) {
            return;
        }
        for &byte in bytes {
            match byte {
                b'\r' | b'\n' => {
                    let line = std::mem::take(&mut self.line_buffer);
                    let line = line.trim();
                    if !line.is_empty() && self.history.last().map(String::as_str) != Some(line) {
                        self.history.push(line.to_owned());
                    }
                }
                0x7f | 0x08 => {
                    self.line_buffer.pop();
                }
                0x03 | 0x15 => self.line_buffer.clear(),
                0x1b => self.line_buffer.clear(),
                byte if byte >= 0x20 => {
                    if let Ok(text) = std::str::from_utf8(&[byte]) {
                        self.line_buffer.push_str(text);
                    } else {
                        self.line_buffer.push(char::from(byte));
                    }
                }
                _ => {}
            }
        }
    }

    /// The window here fits this much now.
    pub fn resize(&mut self, view: GridSize) {
        if view.columns == 0 || view.lines == 0 {
            return;
        }
        let changed = view.columns != self.view.columns || view.lines != self.view.lines;
        self.view = view;
        if self.past.replaying {
            // It takes this size once it is up to date.
            self.past.viewed = true;
            return;
        }
        if changed && self.is_joined() {
            self.ask_size();
        }
        if self.led {
            // The size comes back from the computer the tab runs on.
            self.size.cell_width = view.cell_width;
            self.size.cell_height = view.cell_height;
            return;
        }
        // Sized, the window here is the one in use.
        self.follow(self.leader.filter(|_| !changed));
    }

    /// Gives the screen another size. False when it has it already.
    fn set_size(&mut self, size: GridSize) -> bool {
        let changed = size.columns != self.size.columns || size.lines != self.size.lines;
        self.size = size;
        if !changed {
            return false;
        }
        self.term.resize(size);
        if let Some(blocks) = self.blocks.as_mut() {
            for block in &mut blocks.list {
                block.resize(size);
            }
        }
        if let Some(log) = self.log.as_mut().filter(|_| !self.past.replaying || self.past.goes_on) {
            log.resize(size.columns, size.lines);
        }
        if let Some(io) = self.io.as_ref().filter(|_| !self.is_joined() && !self.past.replaying) {
            let _ = io.send(Io::Resize(size.term_size()));
        }
        self.tell_sizes();
        self.layout_epoch += 1;
        self.notify();
        true
    }

    pub fn clear_scrollback(&mut self) {
        if self.shows_blocks() {
            self.clear_blocks();
            return;
        }
        self.term_mut().grid_mut().clear_history();
        self.write_down(None);
        self.keep_screen();
        // Ask the shell to redraw its prompt on a clean screen.
        self.send(b"\x0c".to_vec());
        self.layout_epoch += 1;
        self.notify();
    }

    /// Starts a selection on `screen` at `point`. Any other selection goes.
    pub fn start_selection(&mut self, screen: ScreenRef, kind: SelectionType, point: GridPoint, side: Side) {
        self.clear_selection();
        if let Some(term) = self.screen_mut(screen) {
            term.selection = Some(Selection::new(kind, point, side));
            self.selected = Some(screen);
        }
        self.notify();
    }

    pub fn update_selection(&mut self, point: GridPoint, side: Side) {
        let Some(screen) = self.selected else { return };
        if let Some(selection) = self.screen_mut(screen).and_then(|term| term.selection.as_mut()) {
            selection.update(point, side);
        }
        self.notify();
    }

    pub fn select_all(&mut self, screen: ScreenRef) {
        self.clear_selection();
        let Some(term) = self.screen_mut(screen) else { return };
        let start = GridPoint::new(term.topmost_line(), Column(0));
        let end = GridPoint::new(term.bottommost_line(), term.last_column());
        let mut selection = Selection::new(SelectionType::Simple, start, Side::Left);
        selection.update(end, Side::Right);
        term.selection = Some(selection);
        self.selected = Some(screen);
        self.notify();
    }

    /// Selects the output of every block. Copy then joins them.
    pub fn select_all_blocks(&mut self) {
        self.clear_selection();
        let Some(blocks) = self.blocks.as_mut() else { return };
        for block in &mut blocks.list {
            let rows = block.rows();
            if rows == 0 {
                continue;
            }
            let first = block.first_line();
            let last_column = block.term.last_column();
            let mut selection = Selection::new(SelectionType::Simple, GridPoint::new(first, Column(0)), Side::Left);
            selection.update(GridPoint::new(first + (rows - 1) as i32, last_column), Side::Right);
            block.term.selection = Some(selection);
        }
        self.selected_all = true;
        self.notify();
    }

    pub fn clear_selection(&mut self) {
        if std::mem::take(&mut self.selected_all) {
            if let Some(blocks) = self.blocks.as_mut() {
                for block in &mut blocks.list {
                    block.term.selection = None;
                }
            }
            self.notify();
        }
        if let Some(screen) = self.selected.take() {
            if let Some(term) = self.screen_mut(screen) {
                term.selection = None;
            }
            self.notify();
        }
    }

    pub fn selection_text(&self) -> Option<String> {
        if self.selected_all {
            let parts: Vec<String> = self
                .blocks
                .as_ref()?
                .list
                .iter()
                .filter_map(|block| block.term.selection_to_string())
                .filter(|text| !text.is_empty())
                .collect();
            return (!parts.is_empty()).then(|| parts.join("\n"));
        }
        let term = self.screen(self.selected?)?;
        term.selection_to_string().filter(|text| !text.is_empty())
    }

    /// The visible text of the screen output goes to, used for tests.
    pub fn visible_text(&self) -> String {
        let grid = self.term().grid();
        let mut out = String::new();
        for line in 0..grid.screen_lines() as i32 {
            let row = &grid[Line(line)];
            let text: String = (0..grid.columns().min(row.len())).map(|col| row[Column(col)].c).collect();
            out.push_str(text.trim_end());
            out.push('\n');
        }
        out
    }
}

impl Drop for State {
    fn drop(&mut self) {
        // Dropping the sender ends the write loop, which then closes the session.
        self.io = None;
    }
}

async fn write_loop(services: Arc<Services>, id: Id, mut rx: io_mpsc::UnboundedReceiver<Io>) {
    while let Some(message) = rx.recv().await {
        let result = match message {
            Io::Write(bytes) => services.sessions.write(id, &bytes).await,
            Io::Resize(size) => services.sessions.resize(id, size).await,
            Io::Screen { at, size, bytes } => {
                services.sessions.keep_screen(id, at, size, &bytes);
                Ok(())
            }
            Io::Memo(memo) => {
                services.sessions.keep_memo(id, &memo);
                Ok(())
            }
        };
        if let Err(err) = result {
            tracing::debug!(%err, "terminal write failed");
        }
    }
    services.sessions.close(id).await;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_changes_git_can_see_wake_the_watch() {
        let root = Path::new("/work/app");
        assert!(moves_git(root, Path::new("/work/app/src/main.rs")));
        assert!(moves_git(root, Path::new("/work/app/.git/HEAD")));
        assert!(moves_git(root, Path::new("/work/app/.git/refs/heads/main")));
        assert!(!moves_git(root, Path::new("/work/app/.git/index.lock")));
        assert!(!moves_git(root, Path::new("/work/app/target/debug/app")));
        assert!(!moves_git(root, Path::new("/elsewhere/file")));
    }
}
