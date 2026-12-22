//! Somme's MCP server, so agents like Claude Code can run scripts on the
//! user's saved servers. Agents start `Somme --mcp` (see `bridge`), which
//! talks to the running app, or to the background service while the app is
//! closed (see `service`). It is off until the user turns it on, and every
//! script is written to the script log before it runs.

mod adds;
mod bridge;
pub mod install;
mod log;
mod protocol;
mod server;
mod service;
pub mod transport;

use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::{Arc, OnceLock};

use futures::StreamExt as _;
use futures::channel::mpsc::{self, UnboundedSender};
use parking_lot::Mutex;

pub use adds::{BoardAsk, NewBoard};
use log::{Record, ScriptLog};
pub use log::{GuardNote, HostRef, Run, RunEnd};
pub use server::explain;

/// Agent connections the user said Always to, by connection and where the
/// secrets come from.
static TRUSTED: Mutex<Vec<(String, String)>> = Mutex::new(Vec::new());

/// The user said Always: the agent's connection gets secrets from there
/// without asking again, until it closes or Somme quits.
pub fn trust_secrets(trust: (String, String)) {
    let mut trusted = TRUSTED.lock();
    if !trusted.contains(&trust) {
        trusted.push(trust);
    }
}

pub fn trusts_secrets(trust: &(String, String)) -> bool {
    TRUSTED.lock().contains(trust)
}

use crate::ai::GuardAsk;
use crate::runtime;
use crate::services::Services;
use crate::settings::SettingsStore;

/// Runs kept in the app; the file keeps them all.
const SHOWN: usize = 200;

pub enum AgentEvent {
    Connections(usize),
    Record(Record),
    /// The guard wants the user to allow a script first, or an agent wants
    /// to add something.
    Ask(GuardAsk),
    /// An agent made a board, to be drawn in a new tab.
    Board(BoardAsk),
    /// An agent added a server, a secret or an automation.
    Added,
}

/// What agents are doing, for the settings page.
#[derive(Clone, Debug, Default)]
pub struct State {
    /// Newest first.
    pub runs: Vec<Run>,
    /// Runs started since Somme opened that have not ended.
    pub live: HashSet<String>,
    pub connections: usize,
    /// Agents can connect.
    pub on: bool,
    /// Why agents can not connect.
    pub problem: Option<String>,
    /// Agents keep working while Somme is closed.
    pub service_on: bool,
    /// The background service is being set up or removed.
    pub service_busy: bool,
    /// Why the background service could not be set up.
    pub service_problem: Option<String>,
}

/// What the app is told without asking.
pub enum Told {
    /// `Agents::state` gives something new.
    Changed,
    /// The settings were changed here: the background service could not
    /// be set up, so its switches went back.
    Settings,
    /// The guard wants the user to allow a script first, or an agent wants
    /// to add something.
    Ask(GuardAsk),
    /// An agent made a board, to be drawn in a new tab.
    Board(BoardAsk),
    /// An agent added a server, a secret or an automation.
    Added,
}

struct Inner {
    state: State,
    /// Whether the background service is set up, once known.
    service: Option<bool>,
    server: Option<server::Server>,
}

/// The agents' side of the app: the server they connect to, and what they ran.
pub struct Agents {
    inner: Mutex<Inner>,
    dir: PathBuf,
    log: Arc<ScriptLog>,
    services: Arc<Services>,
    settings: Arc<SettingsStore>,
    events: UnboundedSender<AgentEvent>,
    tell: Box<dyn Fn(Told) + Send + Sync>,
}

/// Holds the socket, the log and the lock. Only this user may open it.
fn dir(data_dir: &Path) -> PathBuf {
    data_dir.join("agents")
}

/// Takes the background service out of login, for `Somme --uninstall`.
pub fn remove_service(data_dir: &Path) -> anyhow::Result<()> {
    let dir = dir(data_dir);
    if !dir.exists() {
        return Ok(());
    }
    install::apply(&dir, false)
}

/// For `Somme --mcp`. Gives the exit code.
pub fn run_bridge() -> i32 {
    match crate::services::data_dir() {
        Ok(data_dir) => bridge::run(&dir(&data_dir)),
        Err(err) => {
            eprintln!("somme: {err}");
            1
        }
    }
}

/// For `Somme --service`.
pub fn run_service() -> i32 {
    service::run()
}

/// For `Somme --service-worker`.
pub fn run_worker() -> i32 {
    service::run_worker()
}

pub use service::{SERVICE_ARG, WORKER_ARG};

/// Held while the app runs, so the background service leaves the agents to it.
static APP_LOCK: OnceLock<std::fs::File> = OnceLock::new();

/// Whether this app holds the lock, so it, and not the worker, runs schedules.
pub fn holds_lock() -> bool {
    APP_LOCK.get().is_some()
}

/// Takes the agents from the background service, if it has them, so only one
/// Somme opens the database. Call before the database opens.
/// Whether it got it.
pub fn claim() -> bool {
    let Ok(data_dir) = crate::services::data_dir() else { return true };
    match service::claim(&dir(&data_dir)) {
        Some(lock) => APP_LOCK.set(lock).is_ok(),
        None => false,
    }
}

/// When [`claim`] gave up: keeps trying in the background, and calls
/// `claimed` once this app holds the lock.
pub fn keep_claiming(claimed: impl FnOnce() + Send + 'static) {
    let Ok(data_dir) = crate::services::data_dir() else { return };
    service::keep_claiming(dir(&data_dir), move |lock| {
        if APP_LOCK.set(lock).is_ok() {
            claimed();
        }
    });
}

impl Agents {
    /// Reads the script log and follows the settings as they are now. Call
    /// `sync` again whenever the settings change.
    pub fn start(services: Arc<Services>, settings: Arc<SettingsStore>, tell: impl Fn(Told) + Send + Sync + 'static) -> Arc<Self> {
        let dir = dir(&services.data_dir);
        let problem = make_private_dir(&dir).err().map(|err| format!("Could not make {}: {err}", dir.display()));
        let log = Arc::new(ScriptLog::new(&dir));
        let (events, mut incoming) = mpsc::unbounded();
        let agents = Arc::new(Self {
            inner: Mutex::new(Inner {
                state: State {
                    runs: log.recent(SHOWN),
                    problem,
                    ..State::default()
                },
                service: None,
                server: None,
            }),
            dir,
            log,
            services,
            settings,
            events,
            tell: Box::new(tell),
        });
        let weak = Arc::downgrade(&agents);
        runtime::handle().spawn(async move {
            while let Some(event) = incoming.next().await {
                let Some(agents) = weak.upgrade() else { break };
                agents.apply(event);
            }
        });
        agents.sync();
        agents
    }

    pub fn state(&self) -> State {
        self.inner.lock().state.clone()
    }

    pub fn log_path(&self) -> &Path {
        self.log.path()
    }

    /// Stops taking agents, as the app quits. Removes the socket, so
    /// `Somme --mcp` says plainly that Somme is closed.
    pub fn stop(&self) {
        drop(self.inner.lock().server.take());
    }

    /// Makes the server and the background service match the settings.
    pub fn sync(self: &Arc<Self>) {
        self.sync_server();
        self.sync_service();
    }

    /// Sets the background service up, or removes it, to match the setting.
    /// When that fails, the setting goes back.
    fn sync_service(self: &Arc<Self>) {
        let wanted = self.settings.read(|settings| settings.wants_service());
        {
            let mut inner = self.inner.lock();
            if inner.state.service_busy || inner.service == Some(wanted) {
                return;
            }
            inner.state.service_busy = true;
        }
        (self.tell)(Told::Changed);
        let agents = self.clone();
        runtime::handle().spawn_blocking(move || {
            let result = install::apply(&agents.dir, wanted);
            let failed = result.is_err() && wanted;
            {
                let mut inner = agents.inner.lock();
                inner.state.service_busy = false;
                match result {
                    Ok(()) => {
                        inner.service = Some(wanted);
                        inner.state.service_on = wanted;
                        inner.state.service_problem = None;
                    }
                    Err(err) => {
                        tracing::warn!("{err:#}");
                        inner.service = Some(!wanted);
                        inner.state.service_on = !wanted;
                        let doing = if wanted { "set up" } else { "remove" };
                        inner.state.service_problem = Some(format!("Could not {doing} the background service: {err:#}"));
                    }
                }
            }
            if failed {
                agents.settings.update(|settings| {
                    settings.agent_service = false;
                    settings.automation_service = false;
                });
                (agents.tell)(Told::Settings);
            }
            (agents.tell)(Told::Changed);
            // The setting may have changed meanwhile.
            agents.sync_service();
        });
    }

    /// Starts or stops taking agents, to match the setting.
    fn sync_server(&self) {
        let wanted = self.settings.read(|settings| settings.agent_access);
        {
            let mut inner = self.inner.lock();
            if wanted == inner.server.is_some() {
                return;
            }
            if wanted {
                match server::start(&self.dir, self.services.clone(), self.log.clone(), self.events.clone(), None) {
                    Ok(server) => {
                        inner.server = Some(server);
                        inner.state.problem = None;
                    }
                    Err(err) => inner.state.problem = Some(format!("Agents can not connect: {err}.")),
                }
            } else {
                inner.server = None;
                inner.state.connections = 0;
            }
            inner.state.on = inner.server.is_some();
        }
        (self.tell)(Told::Changed);
    }

    fn apply(&self, event: AgentEvent) {
        match event {
            AgentEvent::Ask(ask) => return (self.tell)(Told::Ask(ask)),
            AgentEvent::Board(board) => return (self.tell)(Told::Board(board)),
            AgentEvent::Added => return (self.tell)(Told::Added),
            AgentEvent::Connections(count) => {
                let mut inner = self.inner.lock();
                inner.state.connections = if inner.server.is_some() { count } else { 0 };
            }
            AgentEvent::Record(record) => {
                let mut inner = self.inner.lock();
                let state = &mut inner.state;
                let id = record.id().to_owned();
                match record {
                    Record::Start { .. } => {
                        state.live.insert(id);
                        if let Some(run) = Run::from_start(record) {
                            state.runs.insert(0, run);
                            state.runs.truncate(SHOWN);
                        }
                    }
                    Record::End { .. } => {
                        state.live.remove(&id);
                        if let Some(run) = state.runs.iter_mut().find(|run| run.id == id) {
                            run.finish(record);
                        }
                    }
                }
            }
        }
        (self.tell)(Told::Changed);
    }
}

#[cfg(unix)]
pub fn make_private_dir(dir: &Path) -> std::io::Result<()> {
    use std::os::unix::fs::{DirBuilderExt as _, PermissionsExt as _};
    std::fs::DirBuilder::new().recursive(true).mode(0o700).create(dir)?;
    std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))
}

#[cfg(not(unix))]
pub fn make_private_dir(dir: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(dir)
}
