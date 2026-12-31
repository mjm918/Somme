//! Terminals on the user's other computers: every computer signed in to the
//! same account, with the same master password.
//!
//! Computers reach each other with iroh, as ClipHop does: straight across
//! when they can, through iroh's public relays when they can't. Either way
//! the link is encrypted from end to end, and each side knows for certain
//! which computer is at the other end, by that computer's own key.
//!
//! Which computers are the user's: each one writes its key into the
//! account's synced data, sealed with the vault key, which only the master
//! password opens. The sync server, or someone with only the GitHub login,
//! can't add a computer of their own to that list.
//!
//! A computer lets a terminal in only when all three hold:
//!
//! 1. The other computer is on that list, and its seal opens here.
//! 2. "Let my other computers open terminals here" is on, here. It starts off.
//! 3. The person here said yes to that computer, this once or for good.
//!
//! The same three hold for seeing which terminals are open here, and for
//! joining one of them.

mod dial;
mod files;
pub mod news;
mod serve;
pub mod wire;

use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};
use std::sync::{Arc, OnceLock, Weak};
use std::time::{Duration, Instant};

use anyhow::{Context, Result, anyhow};
use iroh::endpoint::presets;
use iroh::{Endpoint, EndpointAddr, EndpointId, RelayMode, SecretKey};
use parking_lot::{Mutex, RwLock};
use serde::{Deserialize, Serialize};
use somme_application::ports::{OutputSink, Prompter, PtyGateway};
use somme_application::services::{PreferenceService, VaultService};
use somme_domain::Sealed;
use tokio_util::sync::CancellationToken;

use self::news::Desk;
use crate::terminal::session::Session;
pub use dial::OpenThere;
pub use wire::Tab;

/// The synced preference that lists the account's computers.
const LIST: &str = "devices";

/// What a computer seals to show it is one of the user's.
fn proof_text(id: &str, name: &str, os: &str) -> String {
    format!("somme-device-1\n{id}\n{name}\n{os}")
}

/// One computer as the synced list keeps it.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
struct Entry {
    name: String,
    os: String,
    /// When it last wrote itself down, in seconds since 1970.
    seen: i64,
    /// [`proof_text`] sealed with the vault key.
    proof: String,
}

/// One of the user's other computers.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Device {
    pub id: String,
    pub name: String,
    /// `macos`, `linux` or `windows`.
    pub os: String,
    /// When Somme last ran there and wrote itself down, in seconds since 1970.
    pub seen: i64,
}

/// A terminal another computer has open here.
#[derive(Debug, Clone)]
pub struct Visit {
    pub id: u64,
    pub device: String,
    pub since: i64,
    /// The terminal here it joined. None when it opened one of its own.
    pub tab: Option<u64>,
}

struct OpenVisit {
    visit: Visit,
    end: CancellationToken,
}

/// What this computer allows, kept on this computer only.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct Local {
    /// Other computers may open terminals here.
    #[serde(default)]
    allow: bool,
    /// Computers that need not ask again.
    #[serde(default)]
    approved: Vec<String>,
}

/// How a computer reaches the others.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Network {
    /// Over the internet, with iroh's relays and address lookup.
    Internet,
    /// On this computer only, for tests: no relays, nothing asked outside.
    Loopback,
}

/// The terminals open in this app, by number.
pub type OpenTabs = Box<dyn Fn() -> Vec<(u64, Session)> + Send + Sync>;

pub struct Devices {
    me: Weak<Devices>,
    data_dir: PathBuf,
    key: SecretKey,
    name: String,
    network: Network,
    vault: Arc<VaultService>,
    preferences: Arc<PreferenceService>,
    pty: Arc<dyn PtyGateway>,
    prompter: Arc<dyn Prompter>,
    changed: Box<dyn Fn() + Send + Sync>,
    endpoint: tokio::sync::Mutex<Option<Endpoint>>,
    known: RwLock<BTreeMap<String, Device>>,
    local: Mutex<Local>,
    visits: Mutex<Vec<OpenVisit>>,
    next_visit: Mutex<u64>,
    /// What others may join. Set once, by the app that has them.
    tabs: OnceLock<OpenTabs>,
    /// What phones may follow and answer. Set once, by the app that has it.
    desk: OnceLock<Arc<dyn Desk>>,
    /// Computers shown the open terminals with a yes for one time, and when.
    once: Mutex<HashMap<String, Instant>>,
    /// Where computers are, when told rather than looked up (tests).
    addresses: Mutex<HashMap<EndpointId, EndpointAddr>>,
    /// See [`Self::twin`].
    twin: Mutex<Option<Arc<Devices>>>,
}

impl Devices {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        data_dir: &Path,
        network: Network,
        vault: Arc<VaultService>,
        preferences: Arc<PreferenceService>,
        pty: Arc<dyn PtyGateway>,
        prompter: Arc<dyn Prompter>,
        changed: impl Fn() + Send + Sync + 'static,
    ) -> Result<Arc<Self>> {
        Self::named(computer_name(), data_dir, network, vault, preferences, pty, prompter, changed)
    }

    #[allow(clippy::too_many_arguments)]
    fn named(
        name: String,
        data_dir: &Path,
        network: Network,
        vault: Arc<VaultService>,
        preferences: Arc<PreferenceService>,
        pty: Arc<dyn PtyGateway>,
        prompter: Arc<dyn Prompter>,
        changed: impl Fn() + Send + Sync + 'static,
    ) -> Result<Arc<Self>> {
        let key = load_or_make_key(data_dir)?;
        let local = std::fs::read(data_dir.join("devices.json"))
            .ok()
            .and_then(|bytes| serde_json::from_slice(&bytes).ok())
            .unwrap_or_default();
        Ok(Arc::new_cyclic(|me| Self {
            me: me.clone(),
            data_dir: data_dir.to_owned(),
            key,
            name,
            network,
            vault,
            preferences,
            pty,
            prompter,
            changed: Box::new(changed),
            endpoint: tokio::sync::Mutex::new(None),
            known: RwLock::new(BTreeMap::new()),
            local: Mutex::new(local),
            visits: Mutex::new(Vec::new()),
            next_visit: Mutex::new(0),
            tabs: OnceLock::new(),
            desk: OnceLock::new(),
            once: Mutex::new(HashMap::new()),
            addresses: Mutex::new(HashMap::new()),
            twin: Mutex::new(None),
        }))
    }

    /// Another computer of the same account inside this process, for tests of
    /// the whole app: it lets this one in without asking. Only where links
    /// never leave this computer. Gives its id.
    pub async fn twin(self: &Arc<Self>, name: &str, tabs: OpenTabs) -> Result<String> {
        if self.network != Network::Loopback {
            return Err(anyhow!("only for tests"));
        }
        struct Yes;
        #[async_trait::async_trait]
        impl Prompter for Yes {
            async fn ask(&self, _: &str, _: somme_application::ports::PromptKind) -> somme_application::ports::PromptAnswer {
                somme_application::ports::PromptAnswer::Accept
            }
        }
        let dir = self.data_dir.join("twin");
        let here = self.me.clone();
        let changed = move || {
            if let Some(here) = here.upgrade() {
                (here.changed)();
            }
        };
        let twin = Self::named(
            name.to_owned(),
            &dir,
            self.network,
            self.vault.clone(),
            self.preferences.clone(),
            self.pty.clone(),
            Arc::new(Yes),
            changed,
        )?;
        twin.set_tabs(tabs);
        twin.set_allowed(true).await?;
        twin.read_list().await?;
        self.read_list().await?;
        twin.read_list().await?;
        self.learn(twin.address().await?);
        let id = twin.id();
        *self.twin.lock() = Some(twin);
        Ok(id)
    }

    fn me(&self) -> Option<Arc<Self>> {
        self.me.upgrade()
    }

    /// Says where the terminals others may join are.
    pub fn set_tabs(&self, tabs: OpenTabs) {
        let _ = self.tabs.set(tabs);
    }

    /// Says where what goes on here is kept, for phones that look on.
    pub fn set_desk(&self, desk: Arc<dyn Desk>) {
        let _ = self.desk.set(desk);
    }

    fn desk(&self) -> Option<Arc<dyn Desk>> {
        self.desk.get().cloned()
    }

    /// Whether another device may still follow what goes on here.
    fn may_look(&self, id: &str) -> bool {
        self.allowed() && self.is_approved(id) && self.known(id).is_some()
    }

    /// The terminals open here, oldest first.
    fn tabs(&self) -> Vec<(u64, Session)> {
        let mut tabs = self.tabs.get().map(|tabs| tabs()).unwrap_or_default();
        tabs.sort_by_key(|(id, _)| *id);
        tabs
    }

    /// Notes a yes for one time to a computer that asked what is open.
    fn allow_once(&self, id: &str) {
        self.once.lock().insert(id.to_owned(), Instant::now());
    }

    /// Whether a yes for one time still holds. `used` takes it back.
    fn once(&self, id: &str, used: bool) -> bool {
        let mut once = self.once.lock();
        once.retain(|_, since| since.elapsed() < ONCE_TIME);
        if used { once.remove(id).is_some() } else { once.contains_key(id) }
    }

    /// This computer's id, as the others know it.
    pub fn id(&self) -> String {
        self.key.public().to_string()
    }

    /// This computer's name, as the others see it.
    pub fn name(&self) -> &str {
        &self.name
    }

    /// The user's other computers whose seal opened here, by name.
    pub fn list(&self) -> Vec<Device> {
        let mut all: Vec<Device> = self.known.read().values().cloned().collect();
        all.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()).then(a.id.cmp(&b.id)));
        all
    }

    /// Whether other computers may open terminals here.
    pub fn allowed(&self) -> bool {
        self.local.lock().allow
    }

    /// Lets other computers open terminals here, or stops that. Stopping
    /// ends the ones open now.
    pub async fn set_allowed(self: &Arc<Self>, allow: bool) -> Result<()> {
        // Links that stay inside this process are only for tests.
        if allow && crate::phone::PHONE && self.network != Network::Loopback {
            return Err(anyhow!("nothing connects to a phone"));
        }
        self.edit_local(|local| local.allow = allow)?;
        if allow {
            self.endpoint().await?;
        } else {
            self.once.lock().clear();
            for visit in self.visits() {
                self.end_visit(visit.id);
            }
        }
        (self.changed)();
        Ok(())
    }

    /// The computers that need not ask again, as they are known now.
    pub fn approved(&self) -> Vec<Device> {
        let known = self.known.read();
        self.local
            .lock()
            .approved
            .iter()
            .map(|id| {
                known.get(id).cloned().unwrap_or_else(|| Device {
                    id: id.clone(),
                    name: "A computer no longer on your account".into(),
                    os: String::new(),
                    seen: 0,
                })
            })
            .collect()
    }

    /// Makes a computer ask again next time.
    pub fn forget(&self, id: &str) -> Result<()> {
        self.once.lock().remove(id);
        self.edit_local(|local| local.approved.retain(|known| known != id))?;
        (self.changed)();
        Ok(())
    }

    /// The terminals other computers have open here now.
    pub fn visits(&self) -> Vec<Visit> {
        let mut visits: Vec<Visit> = self.visits.lock().iter().map(|open| open.visit.clone()).collect();
        if let Some(twin) = self.twin.lock().as_ref() {
            visits.extend(twin.visits());
        }
        visits
    }

    /// Ends a terminal another computer has open here.
    pub fn end_visit(&self, id: u64) {
        if let Some(open) = self.visits.lock().iter().find(|open| open.visit.id == id) {
            open.end.cancel();
        }
        if let Some(twin) = self.twin.lock().as_ref() {
            twin.end_visit(id);
        }
    }

    /// Reads the account's list of computers again (see [`Self::read_list`]),
    /// and starts listening when terminals are allowed here.
    pub async fn refresh(self: &Arc<Self>) -> Result<()> {
        self.read_list().await?;
        if self.allowed() && self.vault.is_unlocked() {
            self.endpoint().await?;
        }
        Ok(())
    }

    /// Reads the account's list of computers again, keeps the ones whose seal
    /// opens, and writes this one down when it isn't there as it is now.
    /// Needs the vault open.
    async fn read_list(&self) -> Result<()> {
        if !self.vault.is_unlocked() {
            return Ok(());
        }
        let mut list: BTreeMap<String, Entry> = match self.preferences.get(LIST).await? {
            Some(text) => serde_json::from_str(&text).unwrap_or_default(),
            None => BTreeMap::new(),
        };
        let me = self.id();
        // On a phone, the other computer of a test is a Mac: phones leave each
        // other out of their lists.
        let twin = crate::phone::PHONE && self.network == Network::Loopback;
        let os = if twin { "macos" } else { std::env::consts::OS }.to_owned();
        let now = now();
        let fresh = list.get(&me).is_some_and(|entry| {
            entry.name == self.name && entry.os == os && now - entry.seen < 24 * 3600 && self.opens(&me, entry)
        });
        if !fresh {
            let proof = self.vault.seal(&proof_text(&me, &self.name, &os))?;
            list.insert(
                me.clone(),
                Entry {
                    name: self.name.clone(),
                    os,
                    seen: now,
                    proof: proof.into_inner(),
                },
            );
            self.preferences.set(LIST, &serde_json::to_string(&list)?).await?;
        }
        let known: BTreeMap<String, Device> = list
            .into_iter()
            .filter(|(id, entry)| *id != me && self.opens(id, entry))
            .map(|(id, entry)| {
                let device = Device {
                    id: id.clone(),
                    name: entry.name,
                    os: entry.os,
                    seen: entry.seen,
                };
                (id, device)
            })
            .collect();
        let differs = *self.known.read() != known;
        *self.known.write() = known;
        if differs {
            (self.changed)();
        }
        Ok(())
    }

    /// Whether an entry's seal opens with this vault, for that computer.
    fn opens(&self, id: &str, entry: &Entry) -> bool {
        self.vault
            .open(&Sealed::new(entry.proof.clone()))
            .is_ok_and(|text| *text == proof_text(id, &entry.name, &entry.os))
    }

    /// Stops listening and ends every terminal, on the way out.
    pub async fn close(&self) {
        for visit in self.visits() {
            self.end_visit(visit.id);
        }
        if let Some(endpoint) = self.endpoint.lock().await.take() {
            endpoint.close().await;
        }
    }

    /// This computer on the network, started the first time it's needed.
    async fn endpoint(self: &Arc<Self>) -> Result<Endpoint> {
        let mut slot = self.endpoint.lock().await;
        if let Some(endpoint) = slot.as_ref() {
            return Ok(endpoint.clone());
        }
        let endpoint = match self.network {
            Network::Internet => Endpoint::builder(presets::N0)
                .secret_key(self.key.clone())
                .alpns(vec![wire::ALPN.to_vec()])
                .bind()
                .await
                .map_err(|err| anyhow!("could not start networking: {err}"))?,
            Network::Loopback => Endpoint::builder(presets::Minimal)
                .secret_key(self.key.clone())
                .relay_mode(RelayMode::Disabled)
                .alpns(vec![wire::ALPN.to_vec()])
                .bind_addr("127.0.0.1:0")
                .map_err(|err| anyhow!("{err}"))?
                .bind()
                .await
                .map_err(|err| anyhow!("could not start networking: {err}"))?,
        };
        tokio::spawn(serve::accept_loop(Arc::downgrade(self), endpoint.clone()));
        *slot = Some(endpoint.clone());
        Ok(endpoint)
    }

    /// Where this computer can be reached, for a test to hand to another.
    pub async fn address(self: &Arc<Self>) -> Result<EndpointAddr> {
        Ok(self.endpoint().await?.addr())
    }

    /// Tells this computer where another one is, for tests.
    pub fn learn(&self, address: EndpointAddr) {
        self.addresses.lock().insert(address.id, address);
    }

    fn edit_local(&self, edit: impl FnOnce(&mut Local)) -> Result<()> {
        let mut local = self.local.lock();
        edit(&mut local);
        let path = self.data_dir.join("devices.json");
        std::fs::write(&path, serde_json::to_vec_pretty(&*local)?).with_context(|| format!("could not save {}", path.display()))
    }

    fn known(&self, id: &str) -> Option<Device> {
        self.known.read().get(id).cloned()
    }

    fn is_approved(&self, id: &str) -> bool {
        self.local.lock().approved.iter().any(|known| known == id)
    }

    fn approve(&self, id: &str) -> Result<()> {
        if self.is_approved(id) {
            return Ok(());
        }
        self.edit_local(|local| local.approved.push(id.to_owned()))?;
        (self.changed)();
        Ok(())
    }

    #[cfg(test)]
    pub fn approve_for_test(&self, id: &str) {
        self.approve(id).unwrap();
    }

    /// Writes down a terminal another computer opened here.
    fn visit_started(&self, device: &str, tab: Option<u64>) -> (u64, CancellationToken) {
        let id = {
            let mut next = self.next_visit.lock();
            *next += 1;
            *next
        };
        let end = CancellationToken::new();
        self.visits.lock().push(OpenVisit {
            visit: Visit {
                id,
                device: device.to_owned(),
                since: now(),
                tab,
            },
            end: end.clone(),
        });
        (self.changed)();
        (id, end)
    }

    fn visit_ended(&self, id: u64) {
        self.visits.lock().retain(|open| open.visit.id != id);
        (self.changed)();
    }
}

/// How long one try to reach another computer may take.
const DIAL_TIME: Duration = Duration::from_secs(25);

/// How long a yes for one time holds, from seeing the list to picking a
/// terminal from it.
const ONCE_TIME: Duration = Duration::from_secs(600);

/// The most terminals other computers may have open here at once.
const MOST_VISITS: usize = 8;

fn now() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |since| i64::try_from(since.as_secs()).unwrap_or(i64::MAX))
}

/// The file this computer's own key is in.
pub(crate) const KEY_FILE: &str = "device.key";

/// This computer's own key, made the first time and kept in the data folder,
/// readable by this user only. Whoever reads it can be this computer.
fn load_or_make_key(dir: &Path) -> Result<SecretKey> {
    let path = dir.join(KEY_FILE);
    if let Ok(bytes) = std::fs::read(&path) {
        if let Ok(bytes) = <[u8; 32]>::try_from(bytes.as_slice()) {
            owner_only(&path)?;
            return Ok(SecretKey::from_bytes(&bytes));
        }
        // Not a key: a new one takes its place.
        std::fs::remove_file(&path).with_context(|| format!("could not replace {}", path.display()))?;
    }
    let key = SecretKey::generate();
    std::fs::create_dir_all(dir)?;
    let mut options = std::fs::OpenOptions::new();
    // Made readable by this user only from the start, and never over a file
    // that is already there.
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(&path).with_context(|| format!("could not save {}", path.display()))?;
    std::io::Write::write_all(&mut file, &key.to_bytes())?;
    file.sync_all()?;
    Ok(key)
}

/// Makes a file readable by this user only, if it was made looser since.
/// On Windows the user's own app data folder already is.
fn owner_only(path: &Path) -> Result<()> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = std::fs::metadata(path)?.permissions().mode();
        if mode & 0o077 != 0 {
            std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
        }
    }
    #[cfg(not(unix))]
    let _ = path;
    Ok(())
}

/// The computer's name, as people know it. `SOMME_DEVICE_NAME` names it
/// otherwise, for a second copy run on the same computer to try things.
fn computer_name() -> String {
    if let Some(name) = std::env::var("SOMME_DEVICE_NAME").ok().map(|name| name.trim().to_owned()).filter(|name| !name.is_empty()) {
        return name.chars().take(64).collect();
    }
    let name = gethostname::gethostname().to_string_lossy().into_owned();
    let name = name.strip_suffix(".local").unwrap_or(&name).trim();
    if name.is_empty() { "Computer".to_owned() } else { name.chars().take(64).collect() }
}

/// A sink for a shell's output that can wait: the shell's reader is a thread
/// of its own, so a slow link holds the shell back instead of piling up.
struct Waiting(tokio::sync::mpsc::Sender<serve::Out>);

impl OutputSink for Waiting {
    fn data(&self, bytes: &[u8]) {
        let _ = self.0.blocking_send(serve::Out::Data(bytes.to_vec()));
    }

    fn closed(&self, reason: Option<String>) {
        let _ = self.0.try_send(serve::Out::Closed(reason));
    }
}

#[cfg(test)]
pub(crate) mod tests;
