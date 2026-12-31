//! The keeper itself. It starts shells, passes on what is typed and printed,
//! and holds on to them while no Somme is there.

use std::collections::HashMap;
use std::io;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::Path;
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use somme_application::ports::{GatewayError, OutputSink, TermSize, Terminal};

use crate::Place;
use crate::tape::{Item, Screen, Tape};
use crate::wire::{self, Here, Kind, Live, Spawn, Started, Which};

/// With no shell left and no Somme there, it goes after this long.
const IDLE: Duration = Duration::from_secs(30);
/// How often it looks for shells no one comes back to.
const LOOK: Duration = Duration::from_secs(60);

/// Starts a shell as asked; its output goes to the sink.
pub type Start = Box<dyn Fn(&Spawn, Arc<dyn OutputSink>) -> Result<Arc<dyn Terminal>, GatewayError> + Send + Sync>;

pub struct Rules {
    /// Output kept for one shell, in bytes.
    pub most: usize,
    /// A Somme that reads nothing for this long is let go of: it hangs, or
    /// its link does. The shell waits for it that long.
    pub stuck: Duration,
    /// A shell in which nothing runs ends once no Somme showed it for this
    /// long. None: it stays.
    pub alone: Option<Duration>,
    /// Whether nothing runs in the shell of this process.
    pub is_idle: fn(u32) -> bool,
}

impl Rules {
    /// On the user's own computer. Somme writes the screen down long before
    /// so much output came, so it fills only while Somme is away.
    pub const HERE: Self = Self { most: 16 * 1024 * 1024, stuck: Duration::from_secs(60), alone: None, is_idle: |_| false };
}

fn lock<T>(what: &Mutex<T>) -> MutexGuard<'_, T> {
    what.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The Somme that shows a shell.
struct Viewer {
    link: u64,
    out: UnixStream,
}

struct State {
    tape: Tape,
    memo: Option<String>,
    viewer: Option<Viewer>,
    /// When a Somme last showed it.
    seen: Instant,
    /// The shell ended, and why.
    ended: Option<Option<String>>,
}

impl State {
    /// A Somme shows it. One that is gone doesn't count, though what it typed
    /// last may still wait for the shell to take it.
    fn is_shown(&mut self) -> bool {
        if self.viewer.as_ref().is_some_and(|viewer| somme_apart::hung_up(&viewer.out)) {
            self.viewer = None;
        }
        if self.viewer.is_some() {
            self.seen = Instant::now();
        }
        self.viewer.is_some()
    }

    /// Sends a frame to the Somme that shows this shell, or lets go of it.
    fn tell(&mut self, kind: Kind, body: &[u8]) {
        if let Some(viewer) = &mut self.viewer
            && let Err(err) = wire::write(&mut viewer.out, kind, body)
        {
            tracing::info!(%err, "Somme went away");
            let _ = viewer.out.shutdown(std::net::Shutdown::Both);
            self.viewer = None;
            self.seen = Instant::now();
        }
    }
}

struct Shell {
    id: String,
    marks: Option<String>,
    state: Mutex<State>,
    /// The link of the Somme that shows it, outside the state: that may wait
    /// for this very link.
    link: Mutex<Option<UnixStream>>,
    keeper: std::sync::Weak<Keeper>,
}

impl OutputSink for Shell {
    fn data(&self, bytes: &[u8]) {
        let mut state = lock(&self.state);
        state.tape.output(bytes);
        state.tell(Kind::Output, bytes);
    }

    fn closed(&self, reason: Option<String>) {
        let told = {
            let mut state = lock(&self.state);
            state.ended = Some(reason.clone());
            state.tell(Kind::Closed, &serde_json::to_vec(&reason).unwrap_or_default());
            state.viewer.is_some()
        };
        // With no one there, how it ended waits for the next Somme.
        if told && let Some(keeper) = self.keeper.upgrade() {
            lock(&keeper.shells).remove(&self.id);
        }
    }
}

type Kept = (Arc<Shell>, Arc<dyn Terminal>);

struct Keeper {
    shells: Mutex<HashMap<String, Kept>>,
    links: AtomicUsize,
    next_link: AtomicU64,
    start: Start,
    rules: Rules,
}

/// One link that is open, counted until it goes, however it does.
struct Open(Arc<Keeper>);

impl Open {
    fn new(keeper: &Arc<Keeper>) -> Self {
        keeper.links.fetch_add(1, Ordering::SeqCst);
        Self(keeper.clone())
    }
}

impl Drop for Open {
    fn drop(&mut self) {
        self.0.links.fetch_sub(1, Ordering::SeqCst);
    }
}

/// Runs until there is nothing left to keep. `place` names it.
pub fn run(place: &Place, start: Start, rules: Rules) -> io::Result<()> {
    std::fs::create_dir_all(place.dir())?;
    private(place.dir())?;
    // One keeper of a name at a time. The lock goes with the process.
    let Some(_mark) = somme_apart::hold(&place.lock())? else { return Ok(()) };
    somme_apart::know_self();
    let socket = place.socket();
    let _ = std::fs::remove_file(&socket);
    let listener = UnixListener::bind(&socket)?;
    let keeper = Arc::new(Keeper { shells: Mutex::default(), links: AtomicUsize::new(0), next_link: AtomicU64::new(1), start, rules });
    let watched = keeper.clone();
    let path = socket.clone();
    std::thread::spawn(move || {
        let mut busy = Instant::now();
        let mut looked = Instant::now();
        loop {
            std::thread::sleep(Duration::from_secs(1));
            if looked.elapsed() > LOOK {
                looked = Instant::now();
                watched.end_alone();
            }
            if watched.links.load(Ordering::SeqCst) > 0 || !lock(&watched.shells).is_empty() {
                busy = Instant::now();
            } else if busy.elapsed() > IDLE {
                // A Somme that comes in this moment sees the socket gone, or
                // the link end, and starts another.
                let _ = std::fs::remove_file(&path);
                std::process::exit(0);
            }
        }
    });
    for link in listener.incoming() {
        let Ok(link) = link else {
            std::thread::sleep(Duration::from_millis(50));
            continue;
        };
        let open = Open::new(&keeper);
        std::thread::spawn(move || {
            if let Err(err) = open.0.serve(link) {
                tracing::info!(%err, "a link to Somme ended");
            }
        });
    }
    Ok(())
}

/// Only this user may look into the folder.
pub fn private(dir: &Path) -> io::Result<()> {
    use std::os::unix::fs::PermissionsExt as _;
    std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))
}

/// These calls never wait for anything but the shell taking the bytes.
fn wait<T>(work: impl Future<Output = T>) -> T {
    let mut work = std::pin::pin!(work);
    let mut context = std::task::Context::from_waker(std::task::Waker::noop());
    loop {
        if let std::task::Poll::Ready(done) = work.as_mut().poll(&mut context) {
            return done;
        }
        std::thread::sleep(Duration::from_millis(1));
    }
}

impl Keeper {
    fn serve(self: &Arc<Self>, mut link: UnixStream) -> io::Result<()> {
        link.set_write_timeout(Some(self.rules.stuck))?;
        let Some((kind, body)) = wire::read(&mut link)? else { return Ok(()) };
        // Asked now, not before: the system names the one that sent this.
        if !somme_apart::is_ours(&link) {
            return Err(io::Error::new(io::ErrorKind::PermissionDenied, "another program asked for the shells"));
        }
        match kind {
            Kind::Spawn => {
                let ask: Spawn = wire::json(&body)?;
                match self.spawn(&ask, &link) {
                    Ok((shell, terminal)) => self.stay(&shell, &terminal, link),
                    Err(why) => wire::write(&mut link, Kind::No, why.as_bytes()),
                }
            }
            Kind::Attach => {
                let which: Which = wire::json(&body)?;
                let found = lock(&self.shells).get(&which.id).cloned();
                let Some((shell, terminal)) = found else {
                    return wire::write(&mut link, Kind::No, wire::ENDED.as_bytes());
                };
                if which.take {
                    // Its link first: the shell may wait for that one to
                    // read, with the state in its hands.
                    if let Some(old) = lock(&shell.link).take() {
                        let _ = old.shutdown(std::net::Shutdown::Both);
                    }
                    lock(&shell.state).viewer = None;
                }
                if !self.attach(&shell, &terminal, &link, which.from)? {
                    return wire::write(&mut link, Kind::No, b"Another Somme shows that terminal.");
                }
                self.stay(&shell, &terminal, link)
            }
            Kind::List => {
                // Never both locks at once in this order: others take the
                // shell's first.
                let shells: Vec<Arc<Shell>> = lock(&self.shells).values().map(|(shell, _)| shell.clone()).collect();
                let here: Vec<Here> = shells.iter().map(|shell| Here { id: shell.id.clone(), taken: lock(&shell.state).is_shown() }).collect();
                wire::write_json(&mut link, Kind::Shells, &here)
            }
            Kind::End | Kind::EndAll => {
                let ids: Vec<String> = if kind == Kind::EndAll {
                    let shells: Vec<Arc<Shell>> = lock(&self.shells).values().map(|(shell, _)| shell.clone()).collect();
                    shells.iter().filter(|shell| !lock(&shell.state).is_shown()).map(|shell| shell.id.clone()).collect()
                } else {
                    vec![wire::json::<Which>(&body)?.id]
                };
                ids.iter().for_each(|id| self.end(id));
                wire::write_json(&mut link, Kind::Shells, &Vec::<Here>::new())
            }
            _ => Ok(()),
        }
    }

    /// Ends the shells no one comes back to and in which nothing runs.
    fn end_alone(&self) {
        let Some(alone) = self.rules.alone else { return };
        let shells: Vec<Kept> = lock(&self.shells).values().cloned().collect();
        for (shell, terminal) in shells {
            let left = {
                let mut state = lock(&shell.state);
                !state.is_shown() && state.seen.elapsed() > alone
            };
            if left && terminal.shell_pid().is_none_or(self.rules.is_idle) {
                self.end(&shell.id);
            }
        }
    }

    fn end(&self, id: &str) {
        let gone = lock(&self.shells).remove(id);
        if let Some((_, terminal)) = gone {
            wait(terminal.close());
        }
    }

    fn viewer(&self, link: &UnixStream) -> io::Result<Viewer> {
        Ok(Viewer { link: self.next_link.fetch_add(1, Ordering::SeqCst), out: link.try_clone()? })
    }

    fn spawn(self: &Arc<Self>, ask: &Spawn, link: &UnixStream) -> Result<Kept, String> {
        let size: TermSize = ask.size.into();
        let shell = Arc::new(Shell {
            id: uuid::Uuid::new_v4().simple().to_string(),
            marks: ask.marks.clone(),
            state: Mutex::new(State {
                tape: Tape::holding(size, ask.marks.as_deref(), self.rules.most),
                memo: None,
                viewer: None,
                seen: Instant::now(),
                ended: None,
            }),
            link: Mutex::new(link.try_clone().ok()),
            keeper: Arc::downgrade(self),
        });
        // Nothing it prints goes out before Somme knows it started.
        let mut state = lock(&shell.state);
        let terminal = (self.start)(ask, shell.clone()).map_err(|err| err.to_string())?;
        lock(&self.shells).insert(shell.id.clone(), (shell.clone(), terminal.clone()));
        let started = started(&shell, &terminal, None, false);
        state.viewer = Some(self.viewer(link).map_err(|err| err.to_string())?);
        state.tell(Kind::Started, &serde_json::to_vec(&started).unwrap_or_default());
        drop(state);
        Ok((shell, terminal))
    }

    /// Tells a Somme that came back all that happened, or what came after
    /// `from` when it knows the rest. False when another one shows the shell.
    fn attach(&self, shell: &Arc<Shell>, terminal: &Arc<dyn Terminal>, link: &UnixStream, from: Option<u64>) -> io::Result<bool> {
        let mut guard = lock(&shell.state);
        let state = &mut *guard;
        if state.is_shown() {
            return Ok(false);
        }
        let mut viewer = self.viewer(link)?;
        let out = &mut viewer.out;
        let new = from.and_then(|from| state.tape.since(from));
        let goes_on = new.is_some();
        wire::write_json(out, Kind::Started, &started(shell, terminal, state.memo.clone(), goes_on))?;
        for (at, bytes) in new.into_iter().flatten() {
            wire::write(out, Kind::Age, &(at.elapsed().as_millis() as u64).to_be_bytes())?;
            wire::write(out, Kind::Printed, bytes)?;
        }
        if let Some(screen) = state.tape.screen.as_ref().filter(|_| !goes_on) {
            wire::write(out, Kind::Age, &(screen.at.elapsed().as_millis() as u64).to_be_bytes())?;
            wire::write(out, Kind::Before, &wire::numbered(wire::pack(screen.size), &screen.bytes))?;
        }
        for item in state.tape.items.iter().filter(|_| !goes_on) {
            match item {
                Item::Output { at, bytes } => {
                    wire::write(out, Kind::Age, &(at.elapsed().as_millis() as u64).to_be_bytes())?;
                    wire::write(out, Kind::Printed, bytes)?;
                }
                Item::Size(size) => wire::write(out, Kind::Sized, &wire::pack(*size).to_be_bytes())?,
            }
        }
        wire::write_json(out, Kind::Live, &Live { gap: state.tape.gap && !goes_on, at: state.tape.end })?;
        if let Some(reason) = &state.ended {
            wire::write_json(out, Kind::Closed, reason)?;
            lock(&self.shells).remove(&shell.id);
        }
        *lock(&shell.link) = Some(link.try_clone()?);
        state.viewer = Some(viewer);
        Ok(true)
    }

    /// Does what Somme says about one shell, until it goes away.
    fn stay(&self, shell: &Arc<Shell>, terminal: &Arc<dyn Terminal>, mut link: UnixStream) -> io::Result<()> {
        let mine = lock(&shell.state).viewer.as_ref().map(|viewer| viewer.link);
        let result = loop {
            let (kind, body) = match wire::read(&mut link) {
                Ok(Some(frame)) => frame,
                Ok(None) => break Ok(()),
                Err(err) => break Err(err),
            };
            match kind {
                Kind::Input => {
                    let _ = wait(terminal.write(&body));
                }
                Kind::Resize => {
                    if let Ok(size) = wire::json::<wire::Size>(&body) {
                        let size: TermSize = size.into();
                        lock(&shell.state).tape.size(size);
                        let _ = wait(terminal.resize(size));
                    }
                }
                Kind::Screen => {
                    // The place in the output, the size, and the screen.
                    if let Some((at, rest)) = wire::split_number(&body)
                        && let Some((size, bytes)) = wire::split_number(rest)
                    {
                        lock(&shell.state).tape.written(at, Screen { at: Instant::now(), size: wire::unpack(size), bytes: bytes.to_vec() });
                    }
                }
                Kind::Memo => lock(&shell.state).memo = String::from_utf8(body).ok(),
                Kind::End => self.end(&shell.id),
                _ => {}
            }
        };
        let mut state = lock(&shell.state);
        if state.viewer.as_ref().map(|viewer| viewer.link) == mine {
            state.viewer = None;
            state.seen = Instant::now();
        }
        result
    }
}

fn started(shell: &Shell, terminal: &Arc<dyn Terminal>, memo: Option<String>, goes_on: bool) -> Started {
    Started { id: shell.id.clone(), hooks: terminal.has_hooks(), marks: shell.marks.clone(), pid: terminal.shell_pid(), memo, goes_on }
}
