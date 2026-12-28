use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, OnceLock};

use dashmap::DashMap;
use somme_domain::{Id, new_id};

use crate::error::{AppError, AppResult};
use crate::ports::{
    ConnectContext, DeviceGateway, GatewayError, OutputSink, PtyGateway, RemoteFs, Replay, ShellOptions, SshGateway, TermSize,
    Terminal,
};
use crate::services::{ConnectionPlanner, SnippetService};

type Sessions = Arc<DashMap<Id, Arc<dyn Terminal>>>;

struct TrackedSink {
    id: Id,
    inner: Arc<dyn OutputSink>,
    sessions: Sessions,
}

impl OutputSink for TrackedSink {
    fn data(&self, bytes: &[u8]) {
        self.inner.data(bytes);
    }

    fn closed(&self, reason: Option<String>) {
        self.sessions.remove(&self.id);
        self.inner.closed(reason);
    }

    fn replay(&self, piece: Replay) {
        self.inner.replay(piece);
    }
}

pub struct SessionService {
    planner: Arc<ConnectionPlanner>,
    snippets: Arc<SnippetService>,
    ssh: Arc<dyn SshGateway>,
    pty: Arc<dyn PtyGateway>,
    ctx: ConnectContext,
    sessions: Sessions,
    devices: OnceLock<Arc<dyn DeviceGateway>>,
    /// Somme ends, and its kept shells go on: closing one only lets go of it.
    leaving: AtomicBool,
}

impl SessionService {
    pub fn new(
        planner: Arc<ConnectionPlanner>,
        snippets: Arc<SnippetService>,
        ssh: Arc<dyn SshGateway>,
        pty: Arc<dyn PtyGateway>,
        ctx: ConnectContext,
    ) -> Self {
        Self {
            planner,
            snippets,
            ssh,
            pty,
            ctx,
            sessions: Arc::new(DashMap::new()),
            devices: OnceLock::new(),
            leaving: AtomicBool::new(false),
        }
    }

    /// Where shells on the user's other computers come from. Set once.
    pub fn set_devices(&self, devices: Arc<dyn DeviceGateway>) {
        let _ = self.devices.set(devices);
    }

    /// Opens a shell on another computer of the same account.
    pub async fn open_device<F>(&self, device: &str, size: TermSize, marks: Option<&str>, make_sink: F) -> AppResult<Id>
    where
        F: FnOnce(Id) -> Arc<dyn OutputSink>,
    {
        let id = new_id();
        let sink = self.track(id, make_sink(id));
        let terminal = self.devices()?.shell(device, size, marks, sink).await?;
        self.sessions.insert(id, terminal);
        Ok(id)
    }

    /// Joins a terminal already open on another computer of the same account.
    pub async fn join_device<F>(&self, device: &str, tab: u64, size: TermSize, marks: &str, make_sink: F) -> AppResult<Id>
    where
        F: FnOnce(Id) -> Arc<dyn OutputSink>,
    {
        let id = new_id();
        let sink = self.track(id, make_sink(id));
        let terminal = self.devices()?.join(device, tab, size, marks, sink).await?;
        self.sessions.insert(id, terminal);
        Ok(id)
    }

    fn devices(&self) -> Result<&Arc<dyn DeviceGateway>, GatewayError> {
        self.devices
            .get()
            .ok_or_else(|| GatewayError::Connection("terminals on other computers are not available here".into()))
    }

    /// Opens a shell on a host. `marks` is the secret for Somme's shell hooks.
    pub async fn open_ssh<F>(&self, host_id: Id, size: TermSize, marks: Option<&str>, root: bool, make_sink: F) -> AppResult<Id>
    where
        F: FnOnce(Id) -> Arc<dyn OutputSink>,
    {
        let (host, plan) = self.planner.plan(host_id).await?;
        let id = new_id();
        let sink = self.track(id, make_sink(id));
        let terminal = self.ssh.shell(plan, self.ctx.clone(), size, marks, root, sink).await?;
        self.sessions.insert(id, Arc::clone(&terminal));
        // Not into a root shell: sudo may still be asking for the password,
        // and the snippet was written to run as the user.
        if !root
            && let Some(snippet_id) = host.startup_snippet_id
            && let Some(snippet) = self.snippets.get(snippet_id).await? {
                terminal.write(format!("{}\n", snippet.script).as_bytes()).await?;
            }
        Ok(id)
    }

    pub fn open_local<F>(&self, size: TermSize, options: ShellOptions<'_>, make_sink: F) -> AppResult<Id>
    where
        F: FnOnce(Id) -> Arc<dyn OutputSink>,
    {
        let id = new_id();
        let sink = self.track(id, make_sink(id));
        let terminal = self.pty.spawn(size, options, sink)?;
        self.sessions.insert(id, terminal);
        Ok(id)
    }

    /// Shells an earlier Somme left running, with none showing them.
    pub fn waiting(&self) -> Vec<String> {
        self.pty.waiting()
    }

    /// Goes on with one of them.
    pub fn resume_local<F>(&self, kept: &str, make_sink: F) -> AppResult<Id>
    where
        F: FnOnce(Id) -> Arc<dyn OutputSink>,
    {
        let id = new_id();
        let sink = self.track(id, make_sink(id));
        let terminal = self.pty.resume(kept, sink)?;
        self.sessions.insert(id, terminal);
        Ok(id)
    }

    /// The name of a shell that goes on when Somme ends, to resume it by.
    pub fn kept(&self, id: Id) -> Option<String> {
        self.sessions.get(&id)?.kept().map(str::to_owned)
    }

    pub fn keep_screen(&self, id: Id, at: u64, size: TermSize, screen: &[u8]) {
        if let Ok(terminal) = self.get(id) {
            terminal.keep_screen(at, size, screen);
        }
    }

    pub fn keep_memo(&self, id: Id, memo: &str) {
        if let Ok(terminal) = self.get(id) {
            terminal.keep_memo(memo);
        }
    }

    /// From here on, closing lets kept shells go on: the next Somme resumes them.
    pub fn leave_kept(&self) {
        self.leaving.store(true, Ordering::SeqCst);
    }

    /// Ends every kept shell, those no one shows too.
    pub fn end_kept(&self) {
        self.pty.end_all();
    }

    /// A shell on this computer with administrator rights. The system asks
    /// the user for them, so this may wait for the answer.
    pub async fn open_local_admin<F>(&self, size: TermSize, options: ShellOptions<'_>, make_sink: F) -> AppResult<Id>
    where
        F: FnOnce(Id) -> Arc<dyn OutputSink>,
    {
        let id = new_id();
        let sink = self.track(id, make_sink(id));
        let terminal = self.pty.spawn_admin(size, options, sink).await?;
        self.sessions.insert(id, terminal);
        Ok(id)
    }

    /// The folder a local shell is in now.
    pub fn cwd(&self, id: Id) -> Option<PathBuf> {
        self.sessions.get(&id)?.cwd()
    }

    /// Whether the session's shell loads Somme's hooks, so marks will come.
    pub fn has_hooks(&self, id: Id) -> bool {
        self.sessions.get(&id).is_some_and(|terminal| terminal.has_hooks())
    }

    /// Files on the server an SSH session runs on.
    pub async fn files(&self, id: Id) -> Option<Arc<dyn RemoteFs>> {
        let terminal = self.get(id).ok()?;
        terminal.files().await
    }

    pub async fn write(&self, id: Id, data: &[u8]) -> AppResult<()> {
        Ok(self.get(id)?.write(data).await?)
    }

    pub async fn resize(&self, id: Id, size: TermSize) -> AppResult<()> {
        Ok(self.get(id)?.resize(size).await?)
    }

    pub async fn close(&self, id: Id) {
        if let Some((_, terminal)) = self.sessions.remove(&id) {
            if terminal.kept().is_some() && self.leaving.load(Ordering::SeqCst) {
                return;
            }
            terminal.close().await;
        }
    }

    pub async fn close_all(&self) {
        let ids: Vec<Id> = self.sessions.iter().map(|e| *e.key()).collect();
        for id in ids {
            self.close(id).await;
        }
    }

    fn get(&self, id: Id) -> AppResult<Arc<dyn Terminal>> {
        self.sessions
            .get(&id)
            .map(|t| Arc::clone(t.value()))
            .ok_or(AppError::NotFound("session"))
    }

    fn track(&self, id: Id, inner: Arc<dyn OutputSink>) -> Arc<dyn OutputSink> {
        Arc::new(TrackedSink {
            id,
            inner,
            sessions: Arc::clone(&self.sessions),
        })
    }
}
