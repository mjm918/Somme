//! Somme's side: shells that a keeper holds, used like any other.

use std::io;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use async_trait::async_trait;
use serde::Serialize;
use somme_application::ports::{GatewayError, OutputSink, PtyGateway, Replay, ShellOptions, StartingShell, TermSize, Terminal};

use somme_keep::server::private;
use somme_keep::wire::{self, Here, Kind, Live, Spawn, Started, Which};

use super::{How, Place, start};
use crate::pty::{NativePtyGateway, process_cwd};

/// How long a keeper may take to start.
const START: Duration = Duration::from_secs(5);
/// How often a keeper may fail to start before shells do without.
const TRIES: usize = 2;

/// Shells on this computer that go on without Somme. When no keeper can be
/// had, a shell is started by Somme itself, as one that ends with it.
pub struct KeptPtyGateway {
    place: Place,
    how: How,
    /// Off: new shells end with Somme.
    wanted: Box<dyn Fn() -> bool + Send + Sync>,
    /// One keeper is started at a time.
    starting: Mutex<()>,
    /// How often none would start. It is not tried for ever, as each time
    /// takes a while.
    failed: AtomicUsize,
}

fn session_error(err: impl std::fmt::Display) -> GatewayError {
    GatewayError::Session(err.to_string())
}

/// A link to the keeper of a place, if it is one.
fn connect(place: &Place) -> io::Result<UnixStream> {
    let link = UnixStream::connect(place.socket())?;
    if !somme_apart::is_ours(&link) {
        return Err(io::Error::new(io::ErrorKind::PermissionDenied, "another program poses as the keeper"));
    }
    Ok(link)
}

impl KeptPtyGateway {
    pub fn new(place: Place, how: How, wanted: impl Fn() -> bool + Send + Sync + 'static) -> Self {
        somme_apart::know_self();
        Self { place, how, wanted: Box::new(wanted), starting: Mutex::new(()), failed: AtomicUsize::new(0) }
    }

    /// A link to the keeper of this version, started when there is none.
    fn link(&self) -> io::Result<UnixStream> {
        if let Ok(link) = connect(&self.place) {
            return Ok(link);
        }
        let _one = self.starting.lock().unwrap_or_else(PoisonError::into_inner);
        if let Ok(link) = connect(&self.place) {
            return Ok(link);
        }
        std::fs::create_dir_all(self.place.dir())?;
        private(self.place.dir())?;
        match &self.how {
            How::Program { program, test_dir } => start::start(program, test_dir.as_deref(), self.place.dir(), &self.place.name)?,
            How::Thread => {
                let place = self.place.clone();
                std::thread::spawn(move || super::keep(&place));
            }
        }
        let began = Instant::now();
        loop {
            match connect(&self.place) {
                Ok(link) => return Ok(link),
                Err(err) if began.elapsed() > START => return Err(err),
                Err(_) => std::thread::sleep(Duration::from_millis(5)),
            }
        }
    }

    /// Asks for one thing, on a link of its own.
    fn ask(place: &Place, kind: Kind, what: &impl Serialize) -> io::Result<Vec<Here>> {
        let mut link = connect(place)?;
        link.set_read_timeout(Some(START))?;
        wire::write_json(&mut link, kind, what)?;
        match wire::read(&mut link)? {
            Some((Kind::Shells, body)) => wire::json(&body),
            _ => Err(io::Error::other("the keeper gave no answer")),
        }
    }

    /// Sends the first frame, and stays with the shell it is about.
    fn stay(place: &Place, mut link: UnixStream, kind: Kind, what: &impl Serialize, sink: Arc<dyn OutputSink>) -> io::Result<Arc<KeptTerminal>> {
        link.set_read_timeout(Some(Duration::from_secs(30)))?;
        wire::write_json(&mut link, kind, what)?;
        let started: Started = match wire::read(&mut link)? {
            Some((Kind::Started, body)) => wire::json(&body)?,
            Some((Kind::No, why)) => return Err(io::Error::other(String::from_utf8_lossy(&why).into_owned())),
            _ => return Err(io::Error::new(io::ErrorKind::UnexpectedEof, "the keeper went away")),
        };
        link.set_read_timeout(None)?;
        let terminal = Arc::new(KeptTerminal { place: place.clone(), out: Mutex::new(link.try_clone()?), started: started.clone() });
        #[cfg(test)]
        LINKS.lock().unwrap().push((started.id.clone(), link.try_clone()?));
        let back = kind == Kind::Attach;
        std::thread::spawn(move || {
            if back {
                sink.replay(Replay::Begin { marks: started.marks, hooks: started.hooks, memo: started.memo, goes_on: started.goes_on });
            }
            listen(link, &*sink);
        });
        Ok(terminal)
    }

    /// The shells that run with no Somme to show them, of any version.
    pub fn waiting(&self) -> Vec<String> {
        let here = self.place.all().into_iter().filter_map(|place| Self::ask(&place, Kind::List, &()).ok()).flatten();
        let waiting = here.filter(|shell| !shell.taken).map(|shell| shell.id).collect();
        // Asked once, at the start: a good moment to take away what older
        // versions left.
        start::clean(self.place.dir(), &self.place.name);
        waiting
    }

    /// Goes on with a shell the last Somme left.
    pub fn resume(&self, id: &str, sink: Arc<dyn OutputSink>) -> Result<Arc<dyn Terminal>, GatewayError> {
        let which = Which { id: id.to_owned(), ..Which::default() };
        for place in self.place.all() {
            let Ok(here) = Self::ask(&place, Kind::List, &()) else { continue };
            if !here.iter().any(|shell| shell.id == id) {
                continue;
            }
            let link = connect(&place).map_err(session_error)?;
            let terminal = Self::stay(&place, link, Kind::Attach, &which, sink).map_err(session_error)?;
            return Ok(terminal);
        }
        Err(session_error("That terminal has ended."))
    }

    /// Ends every kept shell that no Somme shows: Somme was quit, or taken off.
    pub fn end_all(&self) {
        for place in self.place.all() {
            let _ = Self::ask(&place, Kind::EndAll, &());
        }
    }

}

/// Passes on what comes from the keeper, until the shell or the keeper ends.
fn listen(mut link: UnixStream, sink: &dyn OutputSink) {
    let mut age = Duration::ZERO;
    let reason = loop {
        let Ok(Some((kind, body))) = wire::read(&mut link) else {
            break Some("The part of Somme that keeps terminals going has stopped.".to_owned());
        };
        match kind {
            Kind::Output => sink.data(&body),
            Kind::Closed => break wire::json(&body).ok().flatten(),
            Kind::Age => age = wire::split_number(&body).map(|(ms, _)| Duration::from_millis(ms)).unwrap_or_default(),
            Kind::Before => {
                if let Some((size, bytes)) = wire::split_number(&body) {
                    sink.replay(Replay::Screen { age, size: wire::unpack(size), bytes: bytes.to_vec() });
                }
            }
            Kind::Printed => sink.replay(Replay::Output { age, bytes: body }),
            Kind::Sized => {
                if let Some((size, _)) = wire::split_number(&body) {
                    sink.replay(Replay::Size(wire::unpack(size)));
                }
            }
            Kind::Live => {
                let live = wire::json(&body).unwrap_or(Live { gap: false, at: 0 });
                sink.replay(Replay::Live { gap: live.gap, at: live.at });
            }
            _ => {}
        }
    };
    sink.closed(reason);
}

struct KeptTerminal {
    place: Place,
    out: Mutex<UnixStream>,
    started: Started,
}

impl KeptTerminal {
    fn tell(&self, kind: Kind, body: &[u8]) -> Result<(), GatewayError> {
        let mut out = self.out.lock().map_err(session_error)?;
        wire::write(&mut *out, kind, body).map_err(session_error)
    }
}

#[async_trait]
impl Terminal for KeptTerminal {
    async fn write(&self, data: &[u8]) -> Result<(), GatewayError> {
        self.tell(Kind::Input, data)
    }

    async fn resize(&self, size: TermSize) -> Result<(), GatewayError> {
        let body = serde_json::to_vec(&wire::Size::from(size)).map_err(session_error)?;
        self.tell(Kind::Resize, &body)
    }

    /// On a link of its own: this one may wait for a program that reads
    /// nothing.
    async fn close(&self) {
        let which = Which { id: self.started.id.clone(), ..Which::default() };
        if let Err(err) = KeptPtyGateway::ask(&self.place, Kind::End, &which) {
            // The keeper takes no new link from a Somme whose files changed
            // while it was open. This one it has.
            tracing::info!(%err, "ending a kept shell on its own link");
            let _ = self.tell(Kind::End, &[]);
        }
    }

    fn cwd(&self) -> Option<PathBuf> {
        let shell = self.started.pid?;
        somme_apart::front(shell).and_then(process_cwd).or_else(|| process_cwd(shell))
    }

    fn has_hooks(&self) -> bool {
        self.started.hooks
    }

    fn shell_pid(&self) -> Option<u32> {
        self.started.pid
    }

    fn kept(&self) -> Option<&str> {
        Some(&self.started.id)
    }

    fn keep_screen(&self, at: u64, size: TermSize, screen: &[u8]) {
        let _ = self.tell(Kind::Screen, &wire::numbered(at, &wire::numbered(wire::pack(size), screen)));
    }

    fn keep_memo(&self, memo: &str) {
        let _ = self.tell(Kind::Memo, memo.as_bytes());
    }
}

impl PtyGateway for KeptPtyGateway {
    fn spawn(&self, size: TermSize, options: ShellOptions<'_>, sink: Arc<dyn OutputSink>) -> Result<Arc<dyn Terminal>, GatewayError> {
        if options.admin || self.failed.load(Ordering::Relaxed) >= TRIES || !(self.wanted)() {
            return NativePtyGateway.spawn(size, options, sink);
        }
        let ask = Spawn {
            size: size.into(),
            dir: options.dir.and_then(Path::to_str).map(str::to_owned),
            marks: options.marks.map(str::to_owned),
            vars: None,
        };
        // Once more when the keeper was just going.
        for _ in 0..2 {
            let link = match self.link() {
                Ok(link) => link,
                Err(err) => {
                    tracing::warn!(%err, "no keeper starts: shells end with Somme");
                    self.failed.fetch_add(1, Ordering::Relaxed);
                    break;
                }
            };
            match Self::stay(&self.place, link, Kind::Spawn, &ask, sink.clone()) {
                Ok(terminal) => return Ok(terminal),
                Err(err) => tracing::warn!(%err, "no keeper for this shell"),
            }
        }
        NativePtyGateway.spawn(size, options, sink)
    }

    fn spawn_admin<'a>(&'a self, size: TermSize, options: ShellOptions<'a>, sink: Arc<dyn OutputSink>) -> StartingShell<'a> {
        NativePtyGateway.spawn_admin(size, options, sink)
    }

    fn waiting(&self) -> Vec<String> {
        KeptPtyGateway::waiting(self)
    }

    fn resume(&self, id: &str, sink: Arc<dyn OutputSink>) -> Result<Arc<dyn Terminal>, GatewayError> {
        KeptPtyGateway::resume(self, id, sink)
    }

    fn end_all(&self) {
        KeptPtyGateway::end_all(self);
    }
}

/// Links that are open, by their shell, for tests to cut.
#[cfg(test)]
static LINKS: Mutex<Vec<(String, UnixStream)>> = Mutex::new(Vec::new());

/// Ends the link to a shell without a word, as a Somme that is force quit does.
#[cfg(test)]
pub(super) fn cut(id: &str) {
    let mut links = LINKS.lock().unwrap();
    let at = links.iter().position(|(shell, _)| shell == id).unwrap();
    links.swap_remove(at).1.shutdown(std::net::Shutdown::Both).unwrap();
}
