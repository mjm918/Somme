//! Starting the core, its events, the vault, and the questions it asks.

use std::future::Future;
use std::sync::Arc;

use flutter_rust_bridge::frb;
use futures::channel::mpsc;
use futures::StreamExt as _;
use somme_application::dto::VaultStatus;
use somme_application::ports::{PromptAnswer, PromptKind, SyncState};
use somme_application::AppError;
use somme_core::phone::PHONE;
use somme_core::runtime;
use somme_core::services::{BackendEvent, Services};
use somme_core::settings::SettingsStore;

use crate::frb_generated::StreamSink;
use crate::state::{self, App};

/// Why a call failed, in words a person can read.
#[derive(Debug, Clone)]
pub struct ApiError {
    /// A short code screens can tell apart, like `wrong_password`.
    pub kind: String,
    pub message: String,
}

impl ApiError {
    pub(crate) fn new(kind: &str, message: impl Into<String>) -> Self {
        Self { kind: kind.to_owned(), message: message.into() }
    }
}

impl From<AppError> for ApiError {
    fn from(err: AppError) -> Self {
        Self::new(err.kind(), err.to_string())
    }
}

impl From<anyhow::Error> for ApiError {
    fn from(err: anyhow::Error) -> Self {
        Self::new("failed", format!("{err:#}"))
    }
}

/// Runs backend work on the core's own threads and waits for it.
pub(crate) async fn run<T, F>(work: F) -> T
where
    F: Future<Output = T> + Send + 'static,
    T: Send + 'static,
{
    runtime::io(work).await
}

pub(crate) fn parse_id(id: &str) -> Result<somme_domain::Id, ApiError> {
    uuid::Uuid::parse_str(id).map_err(|_| ApiError::new("validation", "That item no longer exists."))
}

pub(crate) fn parse_opt_id(id: Option<String>) -> Result<Option<somme_domain::Id>, ApiError> {
    id.filter(|id| !id.is_empty()).map(|id| parse_id(&id)).transpose()
}

pub struct SyncStatusDto {
    pub enabled: bool,
    pub url: Option<String>,
    pub syncing: bool,
    pub last_sync_at: Option<i64>,
    pub last_error: Option<String>,
}

impl From<SyncState> for SyncStatusDto {
    fn from(s: SyncState) -> Self {
        Self {
            enabled: s.enabled,
            url: s.url,
            syncing: s.syncing,
            last_sync_at: s.last_sync_at,
            last_error: s.last_error,
        }
    }
}

pub struct KeyboardPromptDto {
    pub text: String,
    /// Show what is typed. Off for passwords.
    pub echo: bool,
}

/// A question the backend is waiting on.
pub enum PromptKindDto {
    Password { username: String, host: String },
    Passphrase { key_label: String },
    KeyboardInteractive { name: String, instructions: String, prompts: Vec<KeyboardPromptDto> },
    HostKey { host: String, port: u16, key_type: String, fingerprint: String, previous_fingerprint: Option<String> },
    /// Another computer of the same account asks to open a terminal here.
    /// Reply `Accept` for this once, `Answers(["always"])` for good.
    Device { name: String, os: String, tabs: bool },
    /// Whether this server may hold on to terminals while Somme is away. For
    /// that Somme puts a small program there. Reply `Accept` for yes,
    /// `Answers(["never"])` for no, and `Cancel` for not this time.
    Keep { host: String },
}

impl From<PromptKind> for PromptKindDto {
    fn from(kind: PromptKind) -> Self {
        match kind {
            PromptKind::Password { username, host } => Self::Password { username, host },
            PromptKind::Passphrase { key_label } => Self::Passphrase { key_label },
            PromptKind::KeyboardInteractive { name, instructions, prompts } => Self::KeyboardInteractive {
                name,
                instructions,
                prompts: prompts.into_iter().map(|p| KeyboardPromptDto { text: p.text, echo: p.echo }).collect(),
            },
            PromptKind::HostKey { host, port, key_type, fingerprint, previous_fingerprint } => {
                Self::HostKey { host, port, key_type, fingerprint, previous_fingerprint }
            }
            PromptKind::Device { name, os, tabs } => Self::Device { name, os, tabs },
            PromptKind::Keep { host } => Self::Keep { host },
        }
    }
}

/// What a terminal wants the app to know, apart from "draw me again".
pub enum TermSignal {
    TitleChanged,
    Bell,
    StatusChanged,
    PhaseChanged,
    RepoChanged,
}

/// Something the backend wants the app to know about.
pub enum AppEvent {
    /// Saved hosts, keys or snippets changed: read the lists again.
    DataChanged,
    SyncStatus(SyncStatusDto),
    ForwardStopped { rule_id: String, reason: Option<String> },
    Prompt { id: u64, title: String, kind: PromptKindDto },
    /// A terminal has something new to draw.
    TermChanged { id: u64 },
    TermSignal { id: u64, signal: TermSignal },
    /// A program on a server put text in the clipboard.
    TermClipboard { id: u64, text: String },
    /// What is known about a newer Somme changed: ask `update_shown` again.
    UpdateChanged,
    /// Voice typing started, stopped or downloaded more: ask `voice_state` again.
    VoiceChanged,
    /// The user's other computers, or their terminals here, changed: ask
    /// `devices_now` again.
    DevicesChanged,
    /// On a phone: show this page inside the app, as to sign in with GitHub.
    /// None: the page is done, close it.
    OpenPage { url: Option<String> },
}

pub struct StartInfo {
    /// Where Somme keeps its files.
    pub data_dir: String,
    pub version: String,
    /// The user's home folder.
    pub home: Option<String>,
}

/// Starts the core. Safe to call again: later calls only report.
///
/// `test_dir` is for tests: everything is kept in that folder and nothing
/// touches the system keychain.
pub async fn start(test_dir: Option<String>) -> Result<StartInfo, ApiError> {
    if !state::started() {
        let _ = tracing_subscriber::fmt()
            .with_env_filter(tracing_subscriber::EnvFilter::from_default_env())
            .try_init();
        runtime::init().map_err(|err| ApiError::new("failed", format!("Could not start: {err}")))?;
        let (events_tx, mut events_rx) = mpsc::unbounded();
        let test_dir = test_dir.filter(|dir| !dir.is_empty());
        state::TEST_MODE.store(test_dir.is_some(), std::sync::atomic::Ordering::Relaxed);
        // A test keeps everything in its own folder: the agents' lock and
        // socket too, and its background service is only written down.
        if let Some(dir) = &test_dir {
            somme_core::services::use_test_folder(std::path::PathBuf::from(dir));
        }
        // Before the database opens, so only one Somme has it. A phone runs
        // one Somme anyway, and has no background service.
        let claimed = PHONE || runtime::handle().spawn_blocking(somme_core::mcp::claim).await.unwrap_or(false);
        let services = Arc::new(match test_dir {
            Some(dir) => run(Services::build_at(std::path::PathBuf::from(dir), true, events_tx)).await?,
            None => run(Services::build(events_tx)).await?,
        });
        let settings = Arc::new(SettingsStore::load(&services.data_dir));
        // A phone puts Somme to sleep whenever it is not looked at.
        if somme_core::phone::PHONE {
            services.sessions.set_keeps(settings.clone());
        }
        apply_terminal_theme(&settings, None, true);
        if state::set_app(App::new(services, settings)) {
            runtime::handle().spawn(async move {
                while let Some(event) = events_rx.next().await {
                    pass_on(event);
                }
            });
            if let Ok(app) = state::app() {
                if PHONE {
                    somme_core::show_pages(|page| state::events().send(AppEvent::OpenPage { url: page.map(ToOwned::to_owned) }));
                } else {
                    super::agents::start(app);
                    super::automations::start(app);
                    super::update::start(app);
                    super::voice::start(app);
                    super::news::start(app);
                    app.services.devices.set_tabs(super::devices::open_tabs());
                }
                super::settings::start(app);
            }
            // The background service kept the database: take it over once
            // it lets go, so sync and the schedules start here then.
            if !claimed {
                somme_core::mcp::keep_claiming(|| {
                    if let Ok(app) = state::app() {
                        app.services.retry_sync();
                    }
                    super::automations::run_schedules();
                });
            }
        }
    }
    let app = state::app()?;
    Ok(StartInfo {
        data_dir: app.services.data_dir.display().to_string(),
        version: env!("CARGO_PKG_VERSION").to_owned(),
        home: std::env::var_os("HOME")
            .or_else(|| std::env::var_os("USERPROFILE"))
            .map(|home| home.to_string_lossy().into_owned()),
    })
}

fn pass_on(event: BackendEvent) {
    let hub = state::events();
    match event {
        BackendEvent::DataChanged => {
            hub.send(AppEvent::DataChanged);
            // A sync may have brought another computer, or this one's
            // place in the list may be gone.
            if let Ok(app) = state::app() {
                if !state::test_mode() {
                    let devices = app.services.devices.clone();
                    somme_core::runtime::handle().spawn(async move {
                        let _ = devices.refresh().await;
                    });
                }
            }
        }
        BackendEvent::DevicesChanged => hub.send(AppEvent::DevicesChanged),
        BackendEvent::SyncStatus(sync) => hub.send(AppEvent::SyncStatus(sync.into())),
        BackendEvent::ForwardStopped { rule_id, reason } => {
            hub.send(AppEvent::ForwardStopped { rule_id: rule_id.to_string(), reason });
        }
        BackendEvent::Prompt(request) => {
            let Ok(app) = state::app() else { return };
            let id = app.next_id();
            app.prompts.lock().insert(id, request.answer);
            hub.send(AppEvent::Prompt { id, title: request.title, kind: request.kind.into() });
        }
    }
}

/// The colors terminals use follow the app theme, unless the user picked others.
pub(crate) fn apply_terminal_theme(settings: &SettingsStore, app_theme: Option<&str>, app_is_dark: bool) {
    use somme_core::terminal::colors;
    let theme = settings.read(|s| {
        // A look the user keeps brings its own terminal colors, by its name.
        colors::set_looks(s.looks.iter().map(somme_core::looks::terminal_theme).collect());
        let app_theme = app_theme.unwrap_or(if app_is_dark { s.dark_theme.as_str() } else { s.light_theme.as_str() });
        colors::active_theme(s.terminal_matches_theme, &s.terminal_theme, app_theme, app_is_dark)
    });
    colors::set_current(theme);
}

/// Where events from the backend arrive. Call once, right after `start`.
pub fn events(sink: StreamSink<AppEvent>) {
    state::events().attach(sink);
}

/// Closes every terminal and port forward. Call before the app quits. With
/// `keep_terminals` the shells of this computer go on, for the next Somme to
/// open again: an update takes this one's place.
pub async fn shutdown(keep_terminals: bool) {
    let Ok(app) = state::app() else { return };
    super::agents::agents_stop();
    super::automations::stop();
    super::voice::stop();
    super::open_with::stop();
    let services = app.services.clone();
    if keep_terminals {
        services.sessions.leave_kept();
    }
    app.terminals.lock().clear();
    run(async move {
        services.shutdown().await;
        if !keep_terminals {
            services.sessions.end_kept();
        }
    })
    .await;
}

// ---------------------------------------------------------------- vault

pub struct VaultStatusDto {
    /// A master password has been set.
    pub initialized: bool,
    pub unlocked: bool,
}

impl From<VaultStatus> for VaultStatusDto {
    fn from(v: VaultStatus) -> Self {
        Self { initialized: v.initialized, unlocked: v.unlocked }
    }
}

/// Reads the vault's state. This is the first thing to touch the system
/// keychain, which may stop and ask the user.
pub async fn vault_status() -> Result<VaultStatusDto, ApiError> {
    let vault = state::app()?.services.vault.clone();
    Ok(run(async move { vault.status().await }).await?.into())
}

pub async fn vault_setup(password: String, remember: bool) -> Result<VaultStatusDto, ApiError> {
    let vault = state::app()?.services.vault.clone();
    Ok(run(async move { vault.setup(&password, remember).await }).await?.into())
}

pub async fn vault_unlock(password: String, remember: bool) -> Result<VaultStatusDto, ApiError> {
    let vault = state::app()?.services.vault.clone();
    Ok(run(async move { vault.unlock(&password, remember).await }).await?.into())
}

/// What moved into the account from the data this device had before.
pub struct MergeDto {
    pub added: u32,
    /// Saved passwords and keys that use another master password, so they
    /// stayed behind.
    pub secrets_lost: u32,
}

/// What this device had before it joined the account moves in, now that the
/// account's vault is open. Call right after an unlock, with its password.
pub async fn vault_merge_previous(password: String) -> Result<MergeDto, ApiError> {
    let sync = state::app()?.services.sync.clone();
    let report = run(async move { sync.merge_previous(&password).await }).await?;
    Ok(MergeDto { added: report.added as u32, secrets_lost: report.secrets_lost as u32 })
}

pub async fn vault_lock() -> Result<VaultStatusDto, ApiError> {
    let vault = state::app()?.services.vault.clone();
    Ok(run(async move { vault.lock().await }).await?.into())
}

/// Closes the vault and keeps what the system holds for it, so
/// `vault_status` opens it again with a face or a finger. For a phone that
/// was put away for a while.
pub async fn vault_rest() -> Result<VaultStatusDto, ApiError> {
    let vault = state::app()?.services.vault.clone();
    Ok(run(async move { vault.rest().await }).await?.into())
}

// ---------------------------------------------------------------- prompts

pub enum PromptReply {
    /// One answer per question asked, in order.
    Answers { answers: Vec<String> },
    /// Yes to a new or changed host key.
    Accept,
    Cancel,
}

/// Answers a question from an `AppEvent::Prompt`.
#[frb(sync)]
pub fn answer_prompt(id: u64, reply: PromptReply) {
    let Ok(app) = state::app() else { return };
    let Some(answer) = app.prompts.lock().remove(&id) else { return };
    let _ = answer.send(match reply {
        PromptReply::Answers { answers } => PromptAnswer::Answers(answers),
        PromptReply::Accept => PromptAnswer::Accept,
        PromptReply::Cancel => PromptAnswer::Cancel,
    });
}
