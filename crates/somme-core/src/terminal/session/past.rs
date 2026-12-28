//! A shell that goes on while Somme is away, and what lets the next Somme
//! draw it again. The shell itself is held by a program of its own: see
//! `somme_infrastructure::keeper`.
//!
//! That program keeps what the shell printed. So that it need not keep all
//! of it, the screen is written down here now and then, as for a computer
//! that joins (`share`), and handed over. A Somme that comes back plays both
//! back: the screen, then what came after it.

use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use somme_application::ports::Replay;

use super::share::join_parts;
use super::{Io, LoadedSecrets, SessionEvent, State, Status};
use crate::runtime;
use crate::terminal::marks::{Mark, MarkScanner};

/// The screen is written down after this much new output,
const AFTER: usize = 1024 * 1024;
/// and this long after it came, so a flood of it is written down seldom.
const SETTLE: Duration = Duration::from_secs(2);
/// Not in the middle of a drawing, or of a secret: a moment later.
const RETRY: Duration = Duration::from_millis(100);

#[derive(Default)]
pub(super) struct Past {
    /// The shell to go on with, until that was tried.
    pub resume: Option<String>,
    /// The shell goes on when Somme ends.
    pub kept: bool,
    /// What happened before is being played back. No program sees it.
    pub replaying: bool,
    /// The window said its size since. Until then the shell keeps the size
    /// it has, so nothing in it draws anew for a window no one has seen.
    pub viewed: bool,
    /// Of that, the screen Somme wrote down itself.
    pub drawing: bool,
    /// How long ago what is played back happened.
    age: Duration,
    /// Bytes the shell printed in its whole life.
    at: u64,
    /// Of those, the ones since the screen was written down.
    since: usize,
    /// It will be written down in a moment.
    soon: bool,
}

impl Past {
    pub fn of(resume: Option<String>) -> Self {
        Self { resume, ..Self::default() }
    }

    /// A new connection. Gives the shell to go on with, once.
    pub fn start(&mut self) -> Option<String> {
        let resume = self.resume.take();
        *self = Self { replaying: resume.is_some(), soon: self.soon, ..Self::default() };
        resume
    }

    pub fn end(&mut self) {
        *self = Self { soon: self.soon, ..Self::default() };
    }

    pub fn printed(&mut self, bytes: usize) {
        self.at += bytes as u64;
        self.since += bytes;
    }

    /// When what is played back now happened, or now.
    pub fn now(&self) -> Instant {
        let now = Instant::now();
        now.checked_sub(self.age).unwrap_or(now)
    }
}

/// What Somme must know again of a shell, beyond its screen. The values of
/// secrets are in it, to go on hiding them. It is only ever in memory.
#[derive(Default, Serialize, Deserialize)]
struct Memo {
    /// Where the secrets loaded now are from, and their names.
    label: Option<String>,
    names: Vec<String>,
    /// Every value to hide, by name.
    hide: Vec<(String, String)>,
}

impl Drop for Memo {
    fn drop(&mut self) {
        use zeroize::Zeroize as _;
        self.hide.iter_mut().for_each(|(_, value)| value.zeroize());
    }
}

impl State {
    /// The name of this shell for the next Somme, if it goes on without this one.
    pub fn kept(&self) -> Option<String> {
        self.services.sessions.kept(self.session_id.filter(|_| self.is_running())?)
    }

    /// Plays back one piece of what happened before Somme came back.
    pub(super) fn on_replay(&mut self, piece: Replay) {
        match piece {
            Replay::Begin { marks, memo, .. } => {
                self.past.replaying = true;
                self.scanner = marks.as_deref().filter(|_| self.blocks.is_some()).map(MarkScanner::new).unwrap_or_default();
                if let Some(memo) = memo.and_then(|memo| serde_json::from_str::<Memo>(&memo).ok()) {
                    self.masker.add(memo.hide.iter().map(|(name, value)| (name.as_str(), value.as_str())));
                    self.secrets = memo.label.clone().map(|label| LoadedSecrets { label, names: memo.names.clone() });
                }
            }
            Replay::Screen { age, size, bytes } => {
                self.past.age = age;
                self.replay_size(size);
                self.past.drawing = true;
                self.take_output(bytes);
                self.past.drawing = false;
            }
            Replay::Output { age, bytes } => {
                self.past.age = age;
                self.past.since += bytes.len();
                let bytes = if self.masker.is_empty() { bytes } else { self.masker.mask(&bytes) };
                self.take_output(bytes);
            }
            Replay::Size(size) => self.replay_size(size),
            Replay::Live { gap, at } => {
                self.past.at = at;
                self.past.age = Duration::ZERO;
                self.past.replaying = false;
                if self.status == Status::Connecting {
                    self.status = Status::Connected;
                }
                if gap {
                    // A program that fills the screen draws it whole when the
                    // size changes: what it drew before is not all here.
                    let mut other = self.view;
                    other.lines = other.lines.saturating_sub(1).max(1);
                    self.set_size(other);
                    self.ask_size_of(other);
                }
                self.set_size(self.view);
                self.ask_size();
                self.layout_epoch += 1;
                for event in [SessionEvent::StatusChanged, SessionEvent::TitleChanged, SessionEvent::PhaseChanged] {
                    self.emit(event);
                }
                self.refresh_repo();
                self.refresh_git();
                self.keep_soon();
            }
        }
    }

    fn replay_size(&mut self, size: somme_application::ports::TermSize) {
        let size = super::GridSize { columns: usize::from(size.cols).max(2), lines: usize::from(size.rows).max(1), ..self.view };
        if !self.past.viewed {
            self.view = size;
        }
        self.set_size(size);
    }

    fn ask_size_of(&self, size: super::GridSize) {
        if let Some(io) = &self.io {
            let _ = io.send(Io::Resize(size.term_size()));
        }
    }

    /// Has the screen written down in a moment, once enough was printed.
    pub(super) fn keep_soon(&mut self) {
        if self.past.kept && !self.past.replaying && self.past.since >= AFTER {
            self.keep_in(SETTLE);
        }
    }

    fn keep_in(&mut self, wait: Duration) {
        if std::mem::replace(&mut self.past.soon, true) {
            return;
        }
        let me = self.me.clone();
        runtime::handle().spawn(async move {
            tokio::time::sleep(wait).await;
            if let Some(shared) = me.upgrade() {
                shared.with(|state| {
                    state.past.soon = false;
                    state.keep_screen();
                });
            }
        });
    }

    /// Writes the screen down for the next Somme, in place of the output so far.
    pub(super) fn keep_screen(&mut self) {
        if !self.past.kept || self.past.replaying || self.io.is_none() {
            return;
        }
        if self.masker.holding() || self.parser.sync_bytes_count() > 0 {
            self.keep_in(RETRY);
            return;
        }
        let parts = self.written();
        let (token, half) = self.scanner.state();
        let mut bytes = Mark::Fresh.encode(token);
        bytes.extend(join_parts(&parts, token));
        // A mark that came only in part goes on with the output that follows.
        bytes.extend_from_slice(half);
        let screen = Io::Screen { at: self.past.at, size: self.size.term_size(), bytes };
        self.past.since = 0;
        if let Some(io) = &self.io {
            let _ = io.send(screen);
        }
    }

    /// Keeps the loaded secrets' names, and the values to hide, with the shell.
    pub(super) fn keep_memo(&self) {
        let Some(io) = self.io.as_ref().filter(|_| self.past.kept) else { return };
        let memo = Memo {
            label: self.secrets.as_ref().map(|secrets| secrets.label.clone()),
            names: self.secrets.as_ref().map(|secrets| secrets.names.clone()).unwrap_or_default(),
            hide: self.masker.pairs().map(|(name, value)| (name.to_owned(), value.to_owned())).collect(),
        };
        if let Ok(memo) = serde_json::to_string(&memo) {
            let _ = io.send(Io::Memo(memo.into()));
        }
    }
}

#[cfg(all(test, unix))]
mod tests;
