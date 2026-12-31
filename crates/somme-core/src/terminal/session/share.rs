//! A terminal shown on two computers at once. The shell runs in the Somme
//! that opened the tab; another of the user's computers joins it, sees what
//! it sees and types into the same shell.
//!
//! The one that joins gets the screen as it is, written down as terminal
//! output, then every byte as it comes. It keeps a screen of its own from
//! that, so it scrolls, selects and finds by itself.
//!
//! Both screens have one size, since the program running draws for one. It
//! is the size of the window last typed in; the other window shows all of
//! it, drawn smaller when it must be.
//!
//! The shell never waits for a computer that reads too slowly. That one
//! misses what it can't keep up with, then gets the whole screen anew.

use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Weak};

use alacritty_terminal::term::{Config as TermConfig, Term};
use alacritty_terminal::vte::ansi::Processor;
use futures::StreamExt as _;
use futures::channel::mpsc;
use somme_application::ports::TermSize;

use super::{Blocks, Effect, GridSize, Io, Session, SessionEvent, SessionTarget, Shared, State, Status};
use crate::terminal::blocks::{Block, BlockState};
use crate::terminal::marks::{Mark, PastBlock, PastKind};
use crate::terminal::snapshot;

/// Bytes that may wait for one computer before it has to start over.
const MOST_WAITING: usize = 4 * 1024 * 1024;
/// The most a screen written down may take, and how many of its rows.
const MOST_BYTES: usize = 3 * 1024 * 1024;
const MOST_ROWS: usize = 5_000;

/// A window smaller than this does not squeeze the program any further: it
/// shows it smaller instead.
const LEAST: TermSize = TermSize { cols: 40, rows: 10 };
/// Nor does one ask for more than this.
const MOST: TermSize = TermSize { cols: 600, rows: 300 };

/// What a computer that joined gets.
#[derive(Debug, PartialEq, Eq)]
pub enum ToGuest {
    Data(Vec<u8>),
    /// The shell ended, and why.
    Closed(Option<String>),
}

/// How far behind the other computer is.
struct Line {
    /// Bytes on their way.
    waiting: AtomicUsize,
    /// How many may be.
    most: AtomicUsize,
    /// Too many were: nothing more goes to it until it has read all of them.
    behind: AtomicBool,
}

/// Another computer that joined this terminal.
pub(super) struct Guest {
    id: u64,
    name: String,
    /// The secret its marks carry.
    token: String,
    view: TermSize,
    out: mpsc::UnboundedSender<ToGuest>,
    line: Arc<Line>,
}

impl Guest {
    fn send(&self, bytes: Vec<u8>) {
        if bytes.is_empty() || self.line.behind.load(Ordering::SeqCst) {
            return;
        }
        let waiting = self.line.waiting.fetch_add(bytes.len(), Ordering::SeqCst) + bytes.len();
        let _ = self.out.unbounded_send(ToGuest::Data(bytes));
        if waiting > self.line.most.load(Ordering::SeqCst) {
            self.line.behind.store(true, Ordering::SeqCst);
            // All of it was read in this very moment: nothing is left whose
            // end would bring the screen anew.
            if self.line.waiting.load(Ordering::SeqCst) == 0 {
                self.line.behind.store(false, Ordering::SeqCst);
            }
        }
    }

    /// Sends the whole screen. However big it is, it is not what makes the
    /// other computer fall behind.
    fn send_whole(&self, bytes: Vec<u8>) {
        self.line.most.store(MOST_WAITING + bytes.len(), Ordering::SeqCst);
        self.line.behind.store(false, Ordering::SeqCst);
        self.send(bytes);
    }

    fn mark(&self, mark: &Mark) {
        self.send(mark.encode(&self.token));
    }
}

/// Who joins, and how.
pub struct Join {
    /// The computer's name, as the person here knows it.
    pub name: String,
    /// This computer's name, for the one that joins.
    pub here: String,
    pub token: String,
    pub view: TermSize,
}

/// A computer's hold on a terminal it joined. Dropped, it has left.
pub struct Joined {
    session: Weak<Shared>,
    id: u64,
    /// The shell runs Somme's hooks, so command blocks show.
    pub hooks: bool,
    /// The shell runs on this computer, not on a server.
    pub local: bool,
}

impl Joined {
    /// Types into the shell.
    pub fn input(&self, bytes: Vec<u8>) {
        if let Some(shared) = self.session.upgrade() {
            shared.with(|state| {
                state.lead(Some(self.id));
                state.send(bytes);
            });
        }
    }

    /// Its window has another size.
    pub fn resize(&self, view: TermSize) {
        if let Some(shared) = self.session.upgrade() {
            shared.with(|state| {
                let Some(guest) = state.guests.iter_mut().find(|guest| guest.id == self.id) else { return };
                guest.view = view;
                // Its window was sized, so it is the one in use.
                state.follow(Some(self.id));
            });
        }
    }
}

impl Drop for Joined {
    fn drop(&mut self) {
        if let Some(shared) = self.session.upgrade() {
            shared.with(|state| {
                state.guests.retain(|guest| guest.id != self.id);
                if state.leader == Some(self.id) {
                    state.lead(None);
                }
                state.notify();
            });
        }
    }
}

/// What goes to a computer that joined, in order.
pub struct Feed {
    session: Weak<Shared>,
    id: u64,
    from: mpsc::UnboundedReceiver<ToGuest>,
    line: Arc<Line>,
}

impl Feed {
    /// The next piece. None once the tab is closed here, or the other
    /// computer left.
    pub async fn next(&mut self) -> Option<ToGuest> {
        self.from.next().await
    }

    /// Says a piece of this many bytes is on its way, so more may come.
    pub fn sent(&self, bytes: usize) {
        let left = self.line.waiting.fetch_sub(bytes, Ordering::SeqCst) - bytes;
        if left == 0
            && self.line.behind.load(Ordering::SeqCst)
            && let Some(shared) = self.session.upgrade()
        {
            shared.with(|state| state.write_down(Some(self.id)));
        }
    }
}

/// A terminal here that another computer may join.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OpenTab {
    /// The name the user gave its tab.
    pub name: Option<String>,
    /// The folder, or the server.
    pub title: String,
    /// What runs in it now: the program's own title, or its command.
    pub doing: Option<String>,
    /// The server it is on, if it is on one.
    pub server: Option<String>,
}

impl Session {
    /// Lets another computer see this terminal and type in it.
    pub fn join(&self, join: Join) -> Result<(Joined, Feed), &'static str> {
        self.0.with(|state| {
            if state.open_tab().is_none() {
                return Err("That tab has ended.");
            }
            state.next_guest += 1;
            let id = state.next_guest;
            let (out, from) = mpsc::unbounded();
            let line = Arc::new(Line {
                waiting: AtomicUsize::new(0),
                most: AtomicUsize::new(MOST_WAITING),
                // Nothing goes to it before the whole screen does.
                behind: AtomicBool::new(true),
            });
            state.here_name = join.here;
            state.guests.push(Guest {
                id,
                name: join.name,
                token: join.token,
                view: join.view,
                out,
                line: line.clone(),
            });
            // The screen takes its size first, so it is written down once.
            state.follow(Some(id));
            state.write_down(Some(id));
            let joined = Joined {
                session: state.me.clone(),
                id,
                hooks: state.blocks.as_ref().is_some_and(|blocks| blocks.ready) || state.waits_for_hooks(),
                local: state.is_local(),
            };
            let feed = Feed { session: state.me.clone(), id, from, line };
            Ok((joined, feed))
        })
    }
}

impl State {
    /// What another computer sees of this terminal before joining it. None
    /// when it can't: a recording, one that ended, one that is itself joined
    /// from elsewhere, or one with administrator rights. Those were given to
    /// who sits here, by password, and a yes to another computer says nothing
    /// of them.
    pub fn open_tab(&self) -> Option<OpenTab> {
        if self.status != Status::Connected || self.admin || self.is_replay() || self.is_joined() {
            return None;
        }
        let blocks = self.blocks.as_ref().filter(|blocks| blocks.ready);
        // What it calls itself says more than how it was started.
        let doing = blocks.and_then(Blocks::live).filter(|block| block.state == BlockState::Running).map(|block| {
            let own = self.title.as_deref().map(str::trim).filter(|title| !title.is_empty() && self.title_by == Some(block.id));
            own.unwrap_or_else(|| block.command.lines().next().unwrap_or_default().trim()).to_owned()
        });
        let folder = blocks.and_then(|blocks| Some(crate::terminal::blocks::short_path(blocks.cwd.as_deref()?, blocks.home.as_deref())));
        let title = folder.unwrap_or_else(|| self.title());
        Some(OpenTab {
            name: self.name.clone(),
            doing: doing.filter(|text| !text.is_empty() && *text != title),
            server: match &self.target {
                SessionTarget::Ssh { label, .. } | SessionTarget::Device { label, .. } => Some(label.clone()),
                _ => None,
            },
            title,
        })
    }

    /// This terminal is a tab of another computer's, joined from here.
    pub fn is_joined(&self) -> bool {
        matches!(self.target, SessionTarget::Device { tab: Some(_), .. })
    }

    /// More than one computer shows this terminal.
    pub fn is_shared(&self) -> bool {
        !self.guests.is_empty() || self.is_joined()
    }

    /// The names of the computers that joined.
    pub fn guest_names(&self) -> Vec<String> {
        self.guests.iter().map(|guest| guest.name.clone()).collect()
    }

    /// Someone uses the window here, or that of a computer that joined: the
    /// screen takes its size.
    pub(super) fn lead(&mut self, who: Option<u64>) {
        if self.leader != who {
            self.follow(who);
        }
    }

    /// Fits the screen to the window here, as typing in it would.
    pub fn fit_here(&mut self) {
        if self.is_joined() {
            self.ask_size();
        } else {
            self.lead(None);
        }
    }

    /// Fits the screen to one window, and tells everyone.
    pub(super) fn follow(&mut self, who: Option<u64>) {
        let changed = self.leader != who;
        self.leader = who;
        let leader = who.and_then(|id| self.guests.iter().find(|guest| guest.id == id));
        self.sized_for = leader.map(|guest| guest.name.clone());
        let size = match leader {
            Some(guest) => GridSize {
                columns: guest.view.cols.clamp(LEAST.cols, MOST.cols).into(),
                lines: guest.view.rows.clamp(LEAST.rows, MOST.rows).into(),
                ..self.view
            },
            None => self.view,
        };
        if !self.set_size(size) && changed {
            self.tell_sizes();
        }
        if changed {
            self.notify();
        }
    }

    pub(super) fn tell_sizes(&self) {
        for guest in &self.guests {
            guest.mark(&self.size_mark(guest));
        }
    }

    /// The size, and whose window it fits, as one computer is told.
    fn size_mark(&self, guest: &Guest) -> Mark {
        let sized_for = match self.leader {
            Some(id) if id == guest.id => None,
            Some(id) => self.guests.iter().find(|other| other.id == id).map(|other| other.name.clone()),
            None => Some(self.here_name.clone()),
        };
        Mark::Size { columns: self.size.columns, lines: self.size.lines, sized_for }
    }

    /// Passes output on to the computers that joined.
    pub(super) fn share_output(&self, bytes: &[u8]) {
        for guest in &self.guests {
            guest.send(bytes.to_vec());
        }
    }

    /// Passes a mark of the shell's on, with each one's own secret.
    pub(super) fn share_mark(&self, mark: &Mark) {
        for guest in &self.guests {
            guest.mark(mark);
        }
    }

    /// The shell ended: the others hear why, and have left.
    pub(super) fn end_sharing(&mut self, reason: Option<&str>) {
        for guest in self.guests.drain(..) {
            let _ = guest.out.unbounded_send(ToGuest::Closed(reason.map(ToOwned::to_owned)));
        }
        self.leader = None;
        self.sized_for = None;
    }

    /// Sends the whole screen as it is now, to one computer or to all.
    pub(super) fn write_down(&mut self, only: Option<u64>) {
        let whose = |guest: &Guest| match only {
            Some(id) => guest.id == id,
            // One that is behind gets it once it has read the rest.
            None => !guest.line.behind.load(Ordering::SeqCst),
        };
        if !self.guests.iter().any(whose) {
            return;
        }
        let parts = self.written();
        for guest in self.guests.iter().filter(|guest| whose(guest)) {
            let mut all = Mark::Fresh.encode(&guest.token);
            all.extend(self.size_mark(guest).encode(&guest.token));
            all.extend(join_parts(&parts, &guest.token));
            guest.send_whole(all);
        }
    }

    /// The whole screen as it is now, as output that draws it again.
    pub(super) fn written(&mut self) -> Vec<Part> {
        // Drawing held back until the program says it is done shows now.
        let term = match self.blocks.as_mut().and_then(Blocks::live_mut) {
            Some(block) => &mut block.term,
            None => &mut self.term,
        };
        self.parser.stop_sync(term);

        // Written once, with marks set apart: each computer has its own secret.
        let mut parts: Vec<Part> = Vec::new();
        if let Some(title) = &self.title {
            parts.push(Part::Text(format!("\x1b]2;{title}\x1b\\")));
        }
        let mut rows = MOST_ROWS;
        let mut bytes = MOST_BYTES;
        let ready = self.blocks.as_ref().is_some_and(|blocks| blocks.ready);
        if let Some(blocks) = &self.blocks {
            if let Some(home) = &blocks.home {
                parts.push(Part::Mark(Mark::Home(home.clone())));
            }
            if let Some(path) = &blocks.path {
                parts.push(Part::Mark(Mark::Path(path.clone())));
            }
            if ready {
                parts.push(Part::Mark(Mark::Ready { cwd: blocks.cwd.clone() }));
            }
        }
        let mut main = String::new();
        snapshot::screen(&mut main, &mut self.term, if ready { 0 } else { rows });
        parts.push(Part::Text(main));
        if let Some(blocks) = self.blocks.as_mut().filter(|_| ready) {
            // The newest matter most: the oldest are left out when it is too much.
            let mut newest: Vec<[Part; 3]> = Vec::new();
            for block in blocks.list.iter_mut().rev() {
                if rows == 0 || bytes == 0 {
                    break;
                }
                let written = write_block(block, rows);
                rows = rows.saturating_sub(block.rows().max(1));
                bytes = bytes.saturating_sub(written.iter().map(Part::len).sum());
                newest.push(written);
            }
            parts.extend(newest.into_iter().rev().flatten());
        }
        parts.push(Part::Bytes(self.unfinished.bytes().to_vec()));
        parts
    }

    // ---- the side that joined

    /// Takes a mark only the Somme of a joined tab sends.
    pub(super) fn on_shared_mark(&mut self, mark: Mark) {
        // Somme's own screen, written down for a shell that goes on without
        // it, has these too. No other local shell may send them.
        if !self.is_joined() && !self.past.drawing {
            return;
        }
        let now = self.past.now();
        match mark {
            Mark::Fresh => self.start_over(),
            Mark::Size { columns, lines, sized_for } => {
                self.led = true;
                self.sized_for = sized_for;
                let size = GridSize {
                    columns: columns.clamp(2, MOST_GRID),
                    lines: lines.clamp(1, MOST_GRID),
                    ..self.view
                };
                self.set_size(size);
                self.notify();
            }
            Mark::Ready { cwd } => {
                let term = self.new_term(0);
                let Some(blocks) = self.blocks.as_mut() else { return };
                blocks.ready = true;
                blocks.cwd = cwd;
                self.term = term;
                self.emit(SessionEvent::TitleChanged);
                self.emit_once(SessionEvent::PhaseChanged);
                self.refresh_repo();
            }
            Mark::Block(past) => {
                let term = self.new_block_term();
                let Some(blocks) = self.blocks.as_mut() else { return };
                let state = if past.kind == PastKind::Accepted { BlockState::Accepted } else { BlockState::Running };
                let mut block = Block::new(past.command, past.cwd, None, state, term);
                block.startup = past.kind == PastKind::Startup;
                block.started = now.checked_sub(past.age).unwrap_or(now);
                blocks.list.push(block);
                self.emit_once(SessionEvent::PhaseChanged);
            }
            Mark::Done { exit, took } => {
                let size = self.size;
                if let Some(block) = self.blocks.as_mut().and_then(Blocks::live_mut) {
                    block.finish(exit, size);
                    block.state = BlockState::Done { exit, took };
                }
                self.emit_once(SessionEvent::PhaseChanged);
            }
            _ => {}
        }
    }

    /// Many marks come at once: the watcher need not hear of each.
    fn emit_once(&mut self, event: SessionEvent) {
        if !matches!(self.effects.last(), Some(Effect::Event(last)) if *last == event) {
            self.emit(event);
        }
    }

    /// Empties the screen: all of it comes anew.
    pub(super) fn start_over(&mut self) {
        let history = self.settings.read(|s| s.scrollback_lines);
        self.term = self.new_term(history);
        self.parser = Processor::new();
        if let Some(blocks) = self.blocks.as_mut() {
            *blocks = Blocks::default();
        }
        self.selected = None;
        self.selected_all = false;
        self.layout_epoch += 1;
        self.notify();
    }

    fn new_term(&self, history: usize) -> Term<super::Listener> {
        let config = TermConfig { scrolling_history: history, ..TermConfig::default() };
        Term::new(config, &self.size, self.listener.clone())
    }

    /// Tells the other computer the size of the window here.
    pub(super) fn ask_size(&self) {
        if let Some(io) = &self.io {
            let _ = io.send(Io::Resize(self.view.term_size()));
        }
    }
}

/// The largest screen a joined tab may ask this computer to hold.
const MOST_GRID: usize = 1_000;

pub(super) enum Part {
    Mark(Mark),
    Text(String),
    Bytes(Vec<u8>),
    Nothing,
}

impl Part {
    fn len(&self) -> usize {
        match self {
            Self::Text(text) => text.len(),
            Self::Bytes(bytes) => bytes.len(),
            Self::Mark(_) | Self::Nothing => 64,
        }
    }
}

/// The parts as one piece of output, with marks that carry `token`.
pub(super) fn join_parts(parts: &[Part], token: &str) -> Vec<u8> {
    let mut all = Vec::new();
    for part in parts {
        match part {
            Part::Mark(mark) => all.extend(mark.encode(token)),
            Part::Text(text) => all.extend(text.as_bytes()),
            Part::Bytes(bytes) => all.extend(bytes),
            Part::Nothing => {}
        }
    }
    all
}

/// One block, with its last `most` rows at the most.
fn write_block(block: &mut Block, most: usize) -> [Part; 3] {
    let kind = match block.state {
        _ if block.startup => PastKind::Startup,
        BlockState::Accepted => PastKind::Accepted,
        _ => PastKind::Command,
    };
    let begin = Part::Mark(Mark::Block(PastBlock {
        kind,
        age: block.started.elapsed(),
        cwd: block.cwd.clone(),
        command: block.command.clone(),
    }));
    let mut text = String::new();
    let end = match block.state {
        BlockState::Done { exit, took } => {
            let count = block.rows();
            let left_out = count.saturating_sub(most);
            snapshot::finished(&mut text, block.term.grid(), block.first_line() + left_out as i32, count - left_out);
            Part::Mark(Mark::Done { exit, took })
        }
        _ => {
            snapshot::screen(&mut text, &mut block.term, most);
            Part::Nothing
        }
    };
    [begin, Part::Text(text), end]
}

#[cfg(test)]
pub(super) mod tests;
