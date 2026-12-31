use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use anyhow::Context as _;
use async_trait::async_trait;
use futures::channel::{mpsc, oneshot};
use somme_application::ports::{
    PtyGateway,
    CloudAccounts, CloudSession, ConnectContext, CryptoError, EventPublisher, GatewayError, KeyStore, MasterKey,
    PromptAnswer, PromptKind, Prompter, SecretStore, SessionStore, SshGateway, SyncState,
};
use somme_application::services::{
    AutomationService, BoardService, ConnectionPlanner, ForwardService, GroupService, HostService, IdentityService, ImportService, KeyService,
    KnownHostService, KnownHostsVerifier, Links, NoteService, PreferenceService, SecretService, ScriptService, SessionService, SftpService, SnippetService,
    SyncService, VaultService,
};
use somme_domain::Id;
use somme_infrastructure::cloud::{DEFAULT_CLOUD_URL, HttpCloudClient, KeyringSessionStore, ManagedTokens};
use somme_infrastructure::crypto::XChaChaVaultCrypto;
use somme_infrastructure::db::{DataPaths, SqlRepository, TursoSync};
use somme_infrastructure::keystore::{KeyringSecret, KeyringStore};
use somme_infrastructure::keytool::RusshKeyTool;
#[cfg(unix)]
use somme_infrastructure::keeper;
use somme_infrastructure::pty::NativePtyGateway;
use somme_infrastructure::ssh::RusshGateway;
use somme_infrastructure::ssh_config::OpenSshConfigSource;

/// Kept from the first release, so an existing vault keeps working.
const APP_IDENTIFIER: &str = "app.somme.desktop";
const PROMPT_TIMEOUT: Duration = Duration::from_secs(300);

/// Something the backend wants the UI to know about.
pub enum BackendEvent {
    DataChanged,
    /// The user's other computers, or the terminals they have open here,
    /// changed.
    DevicesChanged,
    SyncStatus(SyncState),
    ForwardStopped { rule_id: Id, reason: Option<String> },
    Prompt(PromptRequest),
}

/// A question the backend is waiting on, like a password or a new host key.
pub struct PromptRequest {
    pub title: String,
    pub kind: PromptKind,
    pub answer: oneshot::Sender<PromptAnswer>,
}

struct ChannelEvents(mpsc::UnboundedSender<BackendEvent>);

impl EventPublisher for ChannelEvents {
    fn data_changed(&self) {
        let _ = self.0.unbounded_send(BackendEvent::DataChanged);
    }

    fn sync_status(&self, state: SyncState) {
        let _ = self.0.unbounded_send(BackendEvent::SyncStatus(state));
    }

    fn forward_stopped(&self, rule_id: Id, reason: Option<String>) {
        let _ = self.0.unbounded_send(BackendEvent::ForwardStopped { rule_id, reason });
    }
}

struct ChannelPrompter(mpsc::UnboundedSender<BackendEvent>);

#[async_trait]
impl Prompter for ChannelPrompter {
    async fn ask(&self, title: &str, kind: PromptKind) -> PromptAnswer {
        let (answer, receiver) = oneshot::channel();
        let request = PromptRequest {
            title: title.to_owned(),
            kind,
            answer,
        };
        if self.0.unbounded_send(BackendEvent::Prompt(request)).is_err() {
            return PromptAnswer::Cancel;
        }
        match tokio::time::timeout(PROMPT_TIMEOUT, receiver).await {
            Ok(Ok(answer)) => answer,
            _ => PromptAnswer::Cancel,
        }
    }
}

/// Keeps secrets in memory only. Used when `SOMME_DATA_DIR` points at a test
/// folder, so test runs never read or replace the real keychain entries.
#[derive(Default)]
struct MemoryKeyStore(parking_lot::Mutex<Option<[u8; 32]>>);

impl KeyStore for MemoryKeyStore {
    fn load(&self) -> Option<MasterKey> {
        (*self.0.lock()).map(MasterKey::from_bytes)
    }

    fn store(&self, key: &MasterKey) -> Result<(), CryptoError> {
        *self.0.lock() = Some(*key.as_bytes());
        Ok(())
    }

    fn clear(&self) -> Result<(), CryptoError> {
        *self.0.lock() = None;
        Ok(())
    }
}

#[derive(Default)]
struct MemorySecret(parking_lot::Mutex<Option<String>>);

impl SecretStore for MemorySecret {
    fn load(&self) -> Result<Option<zeroize::Zeroizing<String>>, GatewayError> {
        Ok(self.0.lock().clone().map(zeroize::Zeroizing::new))
    }

    fn save(&self, secret: &str) -> Result<(), GatewayError> {
        *self.0.lock() = Some(secret.to_owned());
        Ok(())
    }

    fn clear(&self) -> Result<(), GatewayError> {
        *self.0.lock() = None;
        Ok(())
    }
}

#[derive(Default)]
struct MemorySessionStore(parking_lot::Mutex<Option<CloudSession>>);

impl SessionStore for MemorySessionStore {
    fn load(&self) -> Option<CloudSession> {
        self.0.lock().clone()
    }

    fn save(&self, session: &CloudSession) -> Result<(), GatewayError> {
        *self.0.lock() = Some(session.clone());
        Ok(())
    }

    fn clear(&self) -> Result<(), GatewayError> {
        *self.0.lock() = None;
        Ok(())
    }
}

/// Shells on this computer. They belong to a program of their own, so they go
/// on when Somme is updated or force quit. A test run by a test tool leaves
/// nothing running behind it, so its shells are its own.
fn local_shells(data_dir: &std::path::Path) -> Arc<dyn PtyGateway> {
    #[cfg(unix)]
    if !crate::phone::PHONE
        && (test_data_dir().is_none() || std::env::var_os("SOMME_DATA_DIR").is_some())
        && let Ok(program) = std::env::current_exe()
    {
        let dir = data_dir.to_owned();
        let how = keeper::How::Program { program, test_dir: test_data_dir() };
        let place = keeper::Place::new(data_dir, env!("CARGO_PKG_VERSION"));
        return Arc::new(keeper::KeptPtyGateway::new(place, how, move || crate::settings::Settings::load(&dir).resume_terminals));
    }
    let _ = data_dir;
    Arc::new(NativePtyGateway)
}

/// `Somme --keep-shells <version>`: holds this computer's shells while no
/// Somme is open. Gives the exit code.
pub const KEEP_ARG: &str = "--keep-shells";

pub fn run_keeper(args: &[String]) -> i32 {
    #[cfg(unix)]
    if let (Ok(dir), [name]) = (data_dir(), args) {
        return keeper::run(&dir, name);
    }
    let _ = args;
    2
}

/// Ends every shell that goes on without Somme: it is being taken off.
pub fn end_kept_shells(data_dir: &std::path::Path) {
    local_shells(data_dir).end_all();
}

/// The folder a test keeps its data in, once a test gave one.
static TEST_FOLDER: std::sync::OnceLock<PathBuf> = std::sync::OnceLock::new();

/// Keeps everything in `dir`, a test's own folder, from here on: the data,
/// the agents' lock and socket, and the background service, which is then
/// only written down and never set up. Call before anything else.
pub fn use_test_folder(dir: PathBuf) {
    let _ = TEST_FOLDER.set(dir);
}

/// A test's own data folder: set with `SOMME_DATA_DIR`, or given by a test
/// with `use_test_folder`. None when the app runs for real.
pub fn test_data_dir() -> Option<PathBuf> {
    std::env::var_os("SOMME_DATA_DIR").map(PathBuf::from).or_else(|| TEST_FOLDER.get().cloned())
}

/// Whether the data folder is a test's own.
pub fn is_test_data_dir() -> bool {
    test_data_dir().is_some()
}

pub struct Services {
    pub data_dir: PathBuf,
    pub vault: Arc<VaultService>,
    pub groups: Arc<GroupService>,
    pub hosts: Arc<HostService>,
    pub identities: Arc<IdentityService>,
    pub keys: Arc<KeyService>,
    pub snippets: Arc<SnippetService>,
    pub notes: Arc<NoteService>,
    pub secrets: Arc<SecretService>,
    pub boards: Arc<BoardService>,
    pub automations: Arc<AutomationService>,
    pub forwards: Arc<ForwardService>,
    pub known_hosts: Arc<KnownHostService>,
    pub sessions: Arc<SessionService>,
    pub sftp: Arc<SftpService>,
    /// Scripts run for agents through the MCP server.
    pub scripts: Arc<ScriptService>,
    pub sync: Arc<SyncService>,
    pub import: Arc<ImportService>,
    pub preferences: Arc<PreferenceService>,
    /// Terminals on the user's other computers, and theirs here.
    pub devices: Arc<crate::devices::Devices>,
    sync_gateway: Arc<TursoSync>,
    publisher: Arc<dyn EventPublisher>,
}

pub fn data_dir() -> anyhow::Result<PathBuf> {
    if let Some(dir) = test_data_dir() {
        return Ok(dir);
    }
    let base = dirs::data_dir().context("cannot find the user data folder")?;
    Ok(base.join(APP_IDENTIFIER))
}

impl Services {
    pub async fn build(events: mpsc::UnboundedSender<BackendEvent>) -> anyhow::Result<Self> {
        Self::build_at(data_dir()?, is_test_data_dir(), events).await
    }

    /// Builds everything on the folder `data_dir`. In `test_mode` secrets stay
    /// in memory, so the real keychain entries are never read or replaced.
    pub async fn build_at(
        data_dir: PathBuf,
        test_mode: bool,
        events: mpsc::UnboundedSender<BackendEvent>,
    ) -> anyhow::Result<Self> {
        if test_mode {
            use_test_folder(data_dir.clone());
        }
        // Without this phone's own key the folder is new: what the keychain
        // still has is from before the app was deleted.
        if crate::phone::PHONE && !test_mode && !data_dir.join(crate::devices::KEY_FILE).exists() {
            somme_infrastructure::keystore::forget_all().context("cannot clear the keychain")?;
        }
        let paths = DataPaths::new(&data_dir).context("cannot create the app data folder")?;
        let cloud_url = std::env::var("SOMME_CLOUD_URL")
            .ok()
            .or_else(|| option_env!("SOMME_CLOUD_URL").map(ToOwned::to_owned))
            .unwrap_or_else(|| DEFAULT_CLOUD_URL.to_owned());
        let cloud: Arc<dyn CloudAccounts> = Arc::new(HttpCloudClient::new(&cloud_url)?);
        let cloud_sessions: Arc<dyn SessionStore> = if test_mode {
            Arc::new(MemorySessionStore::default())
        } else {
            Arc::new(KeyringSessionStore::new(data_dir.join("account.json")))
        };
        let github_token: Arc<dyn SecretStore> = if test_mode {
            Arc::new(MemorySecret::default())
        } else {
            Arc::new(KeyringSecret::github_token())
        };
        let master_key: Arc<dyn KeyStore> = if test_mode {
            Arc::new(MemoryKeyStore::default())
        } else {
            Arc::new(KeyringStore::master_key())
        };
        let tokens = Arc::new(ManagedTokens::new(cloud.clone(), cloud_sessions.clone()));
        let sync_gateway = TursoSync::open(paths, tokens)
            .await
            .context("cannot open the database")?;
        let repo = Arc::new(SqlRepository::new(sync_gateway.store()));

        let publisher: Arc<dyn EventPublisher> = Arc::new(ChannelEvents(events.clone()));
        let changes = events.clone();
        let prompter: Arc<dyn Prompter> = Arc::new(ChannelPrompter(events));
        let ssh: Arc<dyn SshGateway> = Arc::new(RusshGateway);

        let vault = Arc::new(VaultService::new(
            repo.clone(),
            Arc::new(XChaChaVaultCrypto),
            master_key,
        ));
        let links = Arc::new(Links::new(repo.clone(), repo.clone(), repo.clone()));
        let ctx = ConnectContext {
            prompter: prompter.clone(),
            verifier: Arc::new(KnownHostsVerifier::new(repo.clone(), prompter.clone())),
        };
        let planner = Arc::new(ConnectionPlanner::new(
            repo.clone(),
            repo.clone(),
            repo.clone(),
            vault.clone(),
        ));
        let forwards = Arc::new(ForwardService::new(
            repo.clone(),
            planner.clone(),
            ssh.clone(),
            ctx.clone(),
            publisher.clone(),
        ));
        let hosts = Arc::new(HostService::new(
            repo.clone(),
            vault.clone(),
            links.clone(),
            forwards.clone(),
        ));
        let keys = Arc::new(KeyService::new(
            repo.clone(),
            Arc::new(RusshKeyTool),
            vault.clone(),
            links.clone(),
        ));
        let snippets = Arc::new(SnippetService::new(repo.clone(), links.clone()));
        let sessions = Arc::new(SessionService::new(
            planner.clone(),
            snippets.clone(),
            ssh.clone(),
            local_shells(&data_dir),
            ctx.clone(),
        ));
        let preferences = Arc::new(PreferenceService::new(repo.clone()));
        // A copy someone runs on a folder of its own still reaches their
        // other computers; tests stay on this one.
        let network = if test_mode && std::env::var_os("SOMME_DATA_DIR").is_none() {
            crate::devices::Network::Loopback
        } else {
            crate::devices::Network::Internet
        };
        let devices = crate::devices::Devices::new(
            &data_dir,
            network,
            vault.clone(),
            preferences.clone(),
            Arc::new(NativePtyGateway),
            prompter,
            move || {
                let _ = changes.unbounded_send(BackendEvent::DevicesChanged);
            },
        )
        .context("cannot set up this computer's key")?;
        sessions.set_devices(devices.clone());
        let import = Arc::new(ImportService::new(
            Arc::new(OpenSshConfigSource::user_default()),
            hosts.clone(),
            keys.clone(),
        ));
        let sync = Arc::new(SyncService::new(
            sync_gateway.clone(),
            cloud,
            cloud_sessions,
            github_token,
            vault.clone(),
            publisher.clone(),
            repo.clone(),
        ));

        Ok(Self {
            data_dir,
            groups: Arc::new(GroupService::new(repo.clone(), links.clone())),
            identities: Arc::new(IdentityService::new(repo.clone(), vault.clone(), links)),
            preferences,
            devices,
            automations: Arc::new(AutomationService::new(repo.clone(), vault.clone())),
            notes: Arc::new(NoteService::new(repo.clone())),
            secrets: Arc::new(SecretService::new(repo.clone(), vault.clone())),
            boards: Arc::new(BoardService::new(repo.clone(), repo.clone(), vault.clone())),
            scripts: Arc::new(ScriptService::new(planner.clone(), ssh.clone(), repo.clone())),
            known_hosts: Arc::new(KnownHostService::new(repo)),
            sftp: Arc::new(SftpService::new(planner, ssh, Arc::new(somme_infrastructure::ftp::FtpConnector), ctx)),
            vault,
            hosts,
            keys,
            snippets,
            forwards,
            sessions,
            sync,
            import,
            sync_gateway,
            publisher,
        })
    }

    /// Starts background sync. It needs the GitHub sign-in from the keychain,
    /// so it waits until the vault or the account is first used. Runs on the
    /// IO runtime; later calls do nothing.
    pub fn start_sync(&self) {
        self.sync_gateway.start(self.publisher.clone());
    }

    /// Tries to open the synced database again now, as when another Somme
    /// just let go of it.
    pub fn retry_sync(&self) {
        self.sync_gateway.retry_soon();
    }

    /// Somme's window came to the front, or went behind other windows:
    /// sync looks for changes often only while it is in front or busy.
    pub fn sync_in_front(&self, yes: bool) {
        self.sync_gateway.set_in_front(yes);
    }

    /// Whether sync is set up but its database did not open, as when another
    /// Somme has it.
    pub fn sync_waiting(&self) -> bool {
        self.sync_gateway.waiting()
    }

    /// The database in use now: the synced one, or the local one without an
    /// account.
    pub fn database_path(&self) -> PathBuf {
        self.sync_gateway.store().backend().path().to_owned()
    }

    pub async fn shutdown(&self) {
        self.sessions.close_all().await;
        self.forwards.stop_all().await;
        self.devices.close().await;
    }
}
