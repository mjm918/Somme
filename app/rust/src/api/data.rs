//! Saved things: hosts, groups, keys, identities, snippets, port forwards
//! and known hosts. Each list is read whole; the app reads them again after
//! `AppEvent::DataChanged`.

use somme_application::dto::{
    AccountStatus, GroupInput, GroupView, HostInput, HostView, IdentityInput, IdentityView, KeyGenerateInput, KeyImportInput,
    KeyView, KnownHostView, PortForwardInput, PortForwardView, SecretUpdate, SnippetInput, SnippetView,
};

use flutter_rust_bridge::frb;
use somme_core::filter;

use super::app::{parse_id, parse_opt_id, run, ApiError, AppEvent, SyncStatusDto};
use crate::state;

/// Says saved things changed, so the app reads its lists again. The core
/// itself only says so when a change comes in from another device.
pub(crate) fn changed<T>(value: T) -> T {
    state::events().send(AppEvent::DataChanged);
    value
}

/// What to do with a saved secret when saving its owner.
pub enum SecretChange {
    Keep,
    Clear,
    Set { value: String },
}

impl From<SecretChange> for SecretUpdate {
    fn from(change: SecretChange) -> Self {
        match change {
            SecretChange::Keep => Self::Keep,
            SecretChange::Clear => Self::Clear,
            SecretChange::Set { value } => Self::Set(value),
        }
    }
}

// ---------------------------------------------------------------- groups

pub struct GroupDto {
    pub id: String,
    pub name: String,
    pub parent_id: Option<String>,
}

impl From<GroupView> for GroupDto {
    fn from(g: GroupView) -> Self {
        Self { id: g.id.to_string(), name: g.name, parent_id: g.parent_id.map(|id| id.to_string()) }
    }
}

pub async fn groups_list() -> Result<Vec<GroupDto>, ApiError> {
    let groups = state::app()?.services.groups.clone();
    Ok(run(async move { groups.list().await }).await?.into_iter().map(Into::into).collect())
}

pub async fn group_save(id: Option<String>, name: String, parent_id: Option<String>) -> Result<GroupDto, ApiError> {
    let groups = state::app()?.services.groups.clone();
    let input = GroupInput { id: parse_opt_id(id)?, name, parent_id: parse_opt_id(parent_id)? };
    Ok(changed(run(async move { groups.save(input).await }).await?.into()))
}

pub async fn group_delete(id: String) -> Result<(), ApiError> {
    let groups = state::app()?.services.groups.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { groups.delete(id).await }).await?))
}

// ---------------------------------------------------------------- hosts

pub struct HostDto {
    pub id: String,
    pub label: String,
    pub address: String,
    pub port: u16,
    pub group_id: Option<String>,
    pub identity_id: Option<String>,
    pub username: Option<String>,
    pub has_password: bool,
    pub key_id: Option<String>,
    pub jump_host_id: Option<String>,
    pub startup_snippet_id: Option<String>,
    pub tags: Vec<String>,
    pub color: Option<String>,
    /// The system the host runs, as a logo name like `ubuntu`. None until
    /// the first login found out.
    pub system: Option<String>,
    /// That system's brand color as `0xRRGGBB`, when it has one that shows.
    pub system_color: Option<u32>,
    pub created_at: i64,
    pub updated_at: i64,
    /// ssh, ftp, ftps (TLS asked for) or ftps-implicit (TLS from the start).
    pub protocol: String,
    /// For FTPS: the SHA-256 of a certificate the user said to trust.
    pub cert_pin: Option<String>,
}

impl From<HostView> for HostDto {
    fn from(h: HostView) -> Self {
        let system = state::app().ok().and_then(|app| app.systems.of(&h.id.to_string()));
        Self {
            system_color: system.as_deref().and_then(somme_core::host_os::color),
            system,
            id: h.id.to_string(),
            label: h.label,
            address: h.address,
            port: h.port,
            group_id: h.group_id.map(|id| id.to_string()),
            identity_id: h.identity_id.map(|id| id.to_string()),
            username: h.username,
            has_password: h.has_password,
            key_id: h.key_id.map(|id| id.to_string()),
            jump_host_id: h.jump_host_id.map(|id| id.to_string()),
            startup_snippet_id: h.startup_snippet_id.map(|id| id.to_string()),
            tags: h.tags,
            color: h.color,
            created_at: h.created_at,
            updated_at: h.updated_at,
            protocol: h.protocol,
            cert_pin: h.cert_pin,
        }
    }
}

pub struct HostDraft {
    /// None makes a new host.
    pub id: Option<String>,
    pub label: String,
    pub address: String,
    pub port: u16,
    pub group_id: Option<String>,
    pub identity_id: Option<String>,
    pub username: Option<String>,
    pub password: SecretChange,
    pub key_id: Option<String>,
    pub jump_host_id: Option<String>,
    pub startup_snippet_id: Option<String>,
    pub tags: Vec<String>,
    pub color: Option<String>,
    /// ssh, ftp, ftps or ftps-implicit. None keeps what the host has; a new
    /// host is SSH.
    pub protocol: Option<String>,
    /// None keeps the trusted certificate; empty forgets it.
    pub cert_pin: Option<String>,
}

pub async fn hosts_list() -> Result<Vec<HostDto>, ApiError> {
    let hosts = state::app()?.services.hosts.clone();
    Ok(run(async move { hosts.list().await }).await?.into_iter().map(Into::into).collect())
}

pub async fn host_save(draft: HostDraft) -> Result<HostDto, ApiError> {
    let hosts = state::app()?.services.hosts.clone();
    let input = HostInput {
        id: parse_opt_id(draft.id)?,
        label: draft.label,
        address: draft.address,
        port: draft.port,
        group_id: parse_opt_id(draft.group_id)?,
        identity_id: parse_opt_id(draft.identity_id)?,
        username: draft.username,
        password: draft.password.into(),
        key_id: parse_opt_id(draft.key_id)?,
        jump_host_id: parse_opt_id(draft.jump_host_id)?,
        startup_snippet_id: parse_opt_id(draft.startup_snippet_id)?,
        tags: draft.tags,
        color: draft.color,
        protocol: draft.protocol.unwrap_or_default(),
        cert_pin: draft.cert_pin,
    };
    Ok(changed(run(async move { hosts.save(input).await }).await?.into()))
}

/// Trusts an FTPS server's certificate, by its SHA-256, for this host. None
/// forgets the one trusted before.
pub async fn host_pin_certificate(id: String, pin: Option<String>) -> Result<HostDto, ApiError> {
    let hosts = state::app()?.services.hosts.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { hosts.pin_certificate(id, pin).await }).await?.into()))
}

/// Where typed text like `user@host:2222` or `ssh -p 2222 user@host` points.
pub struct QuickTarget {
    pub user: Option<String>,
    pub address: String,
    pub port: u16,
}

/// Reads typed text as a server to connect to. None when it is not one.
#[frb(sync)]
pub fn quick_target(text: String) -> Option<QuickTarget> {
    let (user, address, port) = filter::parse_quick_connect(&text)?;
    Some(QuickTarget { user, address, port })
}

/// Saves typed text like `user@host:2222` as a new host, ready to connect to.
pub async fn host_quick_save(text: String, group_id: Option<String>) -> Result<HostDto, ApiError> {
    let hosts = state::app()?.services.hosts.clone();
    let Some((user, address, port)) = filter::parse_quick_connect(&text) else {
        return Err(ApiError::new("invalid", "That is not a server address."));
    };
    let input = HostInput {
        id: None,
        label: match &user {
            Some(user) => format!("{user}@{address}"),
            None => address.clone(),
        },
        address,
        port,
        group_id: parse_opt_id(group_id)?,
        identity_id: None,
        username: user,
        password: SecretUpdate::Keep,
        key_id: None,
        jump_host_id: None,
        startup_snippet_id: None,
        tags: Vec::new(),
        color: None,
        protocol: String::new(),
        cert_pin: None,
    };
    Ok(changed(run(async move { hosts.save(input).await }).await?.into()))
}

/// One text that matched a search, and how well.
pub struct Ranked {
    /// Its place in the list that was searched.
    pub index: u32,
    pub score: i32,
}

/// Which of `texts` match what was typed, best first. All typed letters must
/// be there in order. Equal scores keep their order.
#[frb(sync)]
pub fn rank(query: String, texts: Vec<String>) -> Vec<Ranked> {
    let mut found: Vec<Ranked> = texts
        .iter()
        .enumerate()
        .filter_map(|(index, text)| {
            let score = filter::fuzzy_score(&query, text)?;
            Some(Ranked { index: index as u32, score })
        })
        .collect();
    if !query.trim().is_empty() {
        found.sort_by_key(|ranked| std::cmp::Reverse(ranked.score));
    }
    found
}

pub async fn host_delete(id: String) -> Result<(), ApiError> {
    let hosts = state::app()?.services.hosts.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { hosts.delete(id).await }).await?))
}

/// Adds the hosts in `~/.ssh/config` that are not saved yet. Gives how many.
pub async fn import_ssh_config() -> Result<u32, ApiError> {
    let import = state::app()?.services.import.clone();
    Ok(changed(run(async move { import.import_ssh_config().await }).await? as u32))
}

// ---------------------------------------------------------------- identities

pub struct IdentityDto {
    pub id: String,
    pub label: String,
    pub username: String,
    pub has_password: bool,
    pub key_id: Option<String>,
}

impl From<IdentityView> for IdentityDto {
    fn from(i: IdentityView) -> Self {
        Self {
            id: i.id.to_string(),
            label: i.label,
            username: i.username,
            has_password: i.has_password,
            key_id: i.key_id.map(|id| id.to_string()),
        }
    }
}

pub async fn identities_list() -> Result<Vec<IdentityDto>, ApiError> {
    let identities = state::app()?.services.identities.clone();
    Ok(run(async move { identities.list().await }).await?.into_iter().map(Into::into).collect())
}

pub async fn identity_save(
    id: Option<String>,
    label: String,
    username: String,
    password: SecretChange,
    key_id: Option<String>,
) -> Result<IdentityDto, ApiError> {
    let identities = state::app()?.services.identities.clone();
    let input = IdentityInput { id: parse_opt_id(id)?, label, username, password: password.into(), key_id: parse_opt_id(key_id)? };
    Ok(changed(run(async move { identities.save(input).await }).await?.into()))
}

pub async fn identity_delete(id: String) -> Result<(), ApiError> {
    let identities = state::app()?.services.identities.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { identities.delete(id).await }).await?))
}

// ---------------------------------------------------------------- keys

pub struct KeyDto {
    pub id: String,
    pub label: String,
    pub algorithm: String,
    pub public_key: String,
    pub fingerprint: String,
    pub has_passphrase: bool,
    pub created_at: i64,
}

impl From<KeyView> for KeyDto {
    fn from(k: KeyView) -> Self {
        Self {
            id: k.id.to_string(),
            label: k.label,
            algorithm: k.algorithm,
            public_key: k.public_key,
            fingerprint: k.fingerprint,
            has_passphrase: k.has_passphrase,
            created_at: k.created_at,
        }
    }
}

pub async fn keys_list() -> Result<Vec<KeyDto>, ApiError> {
    let keys = state::app()?.services.keys.clone();
    Ok(run(async move { keys.list().await }).await?.into_iter().map(Into::into).collect())
}

pub async fn key_import(label: String, private_key: String, passphrase: Option<String>) -> Result<KeyDto, ApiError> {
    let keys = state::app()?.services.keys.clone();
    let input = KeyImportInput { label, private_key, passphrase: passphrase.filter(|p| !p.is_empty()) };
    Ok(changed(run(async move { keys.import(input).await }).await?.into()))
}

/// Makes a new key. `algorithm` is `ed25519`, `rsa` or `ecdsa`.
pub async fn key_generate(label: String, algorithm: String) -> Result<KeyDto, ApiError> {
    let keys = state::app()?.services.keys.clone();
    let input = KeyGenerateInput { label, algorithm };
    Ok(changed(run(async move { keys.generate(input).await }).await?.into()))
}

pub async fn key_rename(id: String, label: String) -> Result<KeyDto, ApiError> {
    let keys = state::app()?.services.keys.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { keys.rename(id, &label).await }).await?.into()))
}

pub async fn key_delete(id: String) -> Result<(), ApiError> {
    let keys = state::app()?.services.keys.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { keys.delete(id).await }).await?))
}

// ---------------------------------------------------------------- snippets

pub struct SnippetDto {
    pub id: String,
    pub label: String,
    pub script: String,
}

impl From<SnippetView> for SnippetDto {
    fn from(s: SnippetView) -> Self {
        Self { id: s.id.to_string(), label: s.label, script: s.script }
    }
}

pub async fn snippets_list() -> Result<Vec<SnippetDto>, ApiError> {
    let snippets = state::app()?.services.snippets.clone();
    Ok(run(async move { snippets.list().await }).await?.into_iter().map(Into::into).collect())
}

pub async fn snippet_save(id: Option<String>, label: String, script: String) -> Result<SnippetDto, ApiError> {
    let snippets = state::app()?.services.snippets.clone();
    let input = SnippetInput { id: parse_opt_id(id)?, label, script };
    Ok(changed(run(async move { snippets.save(input).await }).await?.into()))
}

pub async fn snippet_delete(id: String) -> Result<(), ApiError> {
    let snippets = state::app()?.services.snippets.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { snippets.delete(id).await }).await?))
}

// ---------------------------------------------------------------- port forwards

pub struct ForwardDto {
    pub id: String,
    pub label: String,
    pub host_id: String,
    /// `local`, `remote` or `dynamic`.
    pub kind: String,
    pub bind_address: String,
    pub bind_port: u16,
    pub target_host: Option<String>,
    pub target_port: Option<u16>,
    /// It is running now.
    pub active: bool,
}

fn forward_dto(p: PortForwardView, active: &[somme_domain::Id]) -> ForwardDto {
    ForwardDto {
        active: active.contains(&p.id),
        id: p.id.to_string(),
        label: p.label,
        host_id: p.host_id.to_string(),
        kind: p.kind,
        bind_address: p.bind_address,
        bind_port: p.bind_port,
        target_host: p.target_host,
        target_port: p.target_port,
    }
}

pub struct ForwardDraft {
    pub id: Option<String>,
    pub label: String,
    pub host_id: String,
    pub kind: String,
    pub bind_address: String,
    pub bind_port: u16,
    pub target_host: Option<String>,
    pub target_port: Option<u16>,
}

pub async fn forwards_list() -> Result<Vec<ForwardDto>, ApiError> {
    let forwards = state::app()?.services.forwards.clone();
    let list = run({
        let forwards = forwards.clone();
        async move { forwards.list().await }
    })
    .await?;
    let active = forwards.active();
    Ok(list.into_iter().map(|p| forward_dto(p, &active)).collect())
}

pub async fn forward_save(draft: ForwardDraft) -> Result<ForwardDto, ApiError> {
    let forwards = state::app()?.services.forwards.clone();
    let input = PortForwardInput {
        id: parse_opt_id(draft.id)?,
        label: draft.label,
        host_id: parse_id(&draft.host_id)?,
        kind: draft.kind,
        bind_address: draft.bind_address,
        bind_port: draft.bind_port,
        target_host: draft.target_host.filter(|h| !h.trim().is_empty()),
        target_port: draft.target_port,
    };
    let saved = run({
        let forwards = forwards.clone();
        async move { forwards.save(input).await }
    })
    .await?;
    Ok(changed(forward_dto(saved, &forwards.active())))
}

pub async fn forward_delete(id: String) -> Result<(), ApiError> {
    let forwards = state::app()?.services.forwards.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { forwards.delete(id).await }).await?))
}

pub async fn forward_start(id: String) -> Result<(), ApiError> {
    let forwards = state::app()?.services.forwards.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { forwards.start(id).await }).await?))
}

pub async fn forward_stop(id: String) -> Result<(), ApiError> {
    let forwards = state::app()?.services.forwards.clone();
    let id = parse_id(&id)?;
    run(async move { forwards.stop(id).await }).await;
    Ok(changed(()))
}

// ---------------------------------------------------------------- known hosts

pub struct KnownHostDto {
    pub id: String,
    pub host: String,
    pub port: u16,
    pub key_type: String,
    pub fingerprint: String,
    pub created_at: i64,
}

impl From<KnownHostView> for KnownHostDto {
    fn from(k: KnownHostView) -> Self {
        Self {
            id: k.id.to_string(),
            host: k.host,
            port: k.port,
            key_type: k.key_type,
            fingerprint: k.fingerprint,
            created_at: k.created_at,
        }
    }
}

pub async fn known_hosts_list() -> Result<Vec<KnownHostDto>, ApiError> {
    let known = state::app()?.services.known_hosts.clone();
    Ok(run(async move { known.list().await }).await?.into_iter().map(Into::into).collect())
}

pub async fn known_host_delete(id: String) -> Result<(), ApiError> {
    let known = state::app()?.services.known_hosts.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { known.delete(id).await }).await?))
}

// ---------------------------------------------------------------- account and sync

pub struct AccountDto {
    pub signed_in: bool,
    /// The GitHub username.
    pub login: Option<String>,
    pub name: Option<String>,
    pub avatar_url: Option<String>,
}

impl From<AccountStatus> for AccountDto {
    fn from(a: AccountStatus) -> Self {
        Self { signed_in: a.signed_in, login: a.login, name: a.name, avatar_url: a.avatar_url }
    }
}

/// Who is signed in, from the saved profile. Does not touch the keychain.
pub async fn account() -> Result<AccountDto, ApiError> {
    let sync = state::app()?.services.sync.clone();
    Ok(run(async move { sync.account() }).await.into())
}

/// Reads the sign-in from the keychain and starts background sync. Call
/// once the vault is first used, since the keychain may ask the user.
pub async fn account_load() -> Result<AccountDto, ApiError> {
    let services = state::app()?.services.clone();
    Ok(run(async move {
        services.start_sync();
        services.sync.load_session()
    })
    .await
    .into())
}

/// Opens GitHub in the browser and waits for the sign-in to finish.
pub async fn sign_in_with_github() -> Result<AccountDto, ApiError> {
    let services = state::app()?.services.clone();
    Ok(run(async move {
        // Sync must be running to take the account's data in.
        services.start_sync();
        services.sync.sign_in_with_github().await
    })
    .await?
    .into())
}

pub fn cancel_sign_in() -> Result<(), ApiError> {
    state::app()?.services.sync.cancel_sign_in();
    Ok(())
}

pub async fn sign_out() -> Result<AccountDto, ApiError> {
    let sync = state::app()?.services.sync.clone();
    Ok(run(async move { sync.logout().await }).await?.into())
}

/// The signed-in user's GitHub picture, as image bytes.
pub async fn account_avatar() -> Result<Option<Vec<u8>>, ApiError> {
    let sync = state::app()?.services.sync.clone();
    Ok(run(async move { sync.avatar().await }).await?)
}

pub async fn sync_status() -> Result<SyncStatusDto, ApiError> {
    let view = state::app()?.services.sync.status();
    Ok(SyncStatusDto {
        enabled: view.enabled,
        url: view.url,
        syncing: view.syncing,
        last_sync_at: view.last_sync_at,
        last_error: view.last_error,
    })
}

/// Somme's window came to the front, or went behind other windows. In
/// front, sync looks for changes every few seconds and at once on coming
/// back; behind, and with nothing changing, about once a minute.
#[frb(sync)]
pub fn sync_in_front(yes: bool) {
    if let Ok(app) = state::app() {
        app.services.sync_in_front(yes);
    }
}

pub async fn sync_now() -> Result<SyncStatusDto, ApiError> {
    let sync = state::app()?.services.sync.clone();
    let view = run(async move { sync.sync_now().await }).await?;
    Ok(SyncStatusDto {
        enabled: view.enabled,
        url: view.url,
        syncing: view.syncing,
        last_sync_at: view.last_sync_at,
        last_error: view.last_error,
    })
}

// ---------------------------------------------------------------- pinned tabs

/// A terminal tab that comes back at the next start: a saved host, or a
/// shell on this computer in the folder it was last in.
pub struct PinnedTab {
    pub host_id: Option<String>,
    pub dir: Option<String>,
}

pub async fn pinned_load() -> Result<Vec<PinnedTab>, ApiError> {
    let app = state::app()?;
    let dir = app.services.data_dir.clone();
    Ok(somme_core::pinned::load(&dir)
        .into_iter()
        .map(|pin| match pin {
            somme_core::pinned::Pinned::Local { dir } => PinnedTab {
                host_id: None,
                dir: dir.map(|dir| dir.to_string_lossy().into_owned()),
            },
            somme_core::pinned::Pinned::Ssh { host } => PinnedTab {
                host_id: Some(host.to_string()),
                dir: None,
            },
        })
        .collect())
}

pub async fn pinned_save(tabs: Vec<PinnedTab>) -> Result<(), ApiError> {
    let app = state::app()?;
    let mut pins = Vec::with_capacity(tabs.len());
    for tab in tabs {
        pins.push(match tab.host_id {
            Some(host) => somme_core::pinned::Pinned::Ssh { host: parse_id(&host)? },
            None => somme_core::pinned::Pinned::Local { dir: tab.dir.map(std::path::PathBuf::from) },
        });
    }
    somme_core::pinned::save(&app.services.data_dir, &pins);
    Ok(())
}

/// The terminal tabs of a Somme that was updated or force quit, as
/// `open_tabs_save` got them.
#[frb(sync)]
pub fn open_tabs_load() -> Option<String> {
    somme_core::pinned::load_open(&state::app().ok()?.services.data_dir)
}

/// Writes the open terminal tabs down. None when nothing is to come back.
#[frb(sync)]
pub fn open_tabs_save(tabs: Option<String>) {
    if let Ok(app) = state::app() {
        somme_core::pinned::save_open(&app.services.data_dir, tabs.as_deref());
    }
}

// ---------------------------------------------------------------- session logs

/// One recorded terminal session.
pub struct LogDto {
    pub file: String,
    pub label: String,
    pub host_id: Option<String>,
    /// When it started, in seconds since 1970.
    pub started_at: i64,
    /// The size of the recording, in bytes.
    pub size: i64,
}

/// The recorded sessions of one host, or of this computer's own terminals
/// when `host_id` is None. Newest first.
pub async fn logs_list(host_id: Option<String>) -> Result<Vec<LogDto>, ApiError> {
    use somme_core::terminal::log;
    let dir = state::app()?.services.data_dir.clone();
    Ok(run(async move {
        tokio::task::spawn_blocking(move || {
            log::list(&dir)
                .into_iter()
                .filter(|entry| entry.host_id == host_id)
                .map(|entry| LogDto {
                    size: i64::try_from(log::size(&dir, &entry)).unwrap_or(i64::MAX),
                    file: entry.file,
                    label: entry.label,
                    host_id: entry.host_id,
                    started_at: entry.started_at,
                })
                .collect::<Vec<_>>()
        })
        .await
        .unwrap_or_default()
    })
    .await)
}

/// Deletes recordings by their file names. They cannot be brought back.
pub async fn logs_delete(files: Vec<String>) -> Result<(), ApiError> {
    use somme_core::terminal::log;
    let dir = state::app()?.services.data_dir.clone();
    run(async move {
        tokio::task::spawn_blocking(move || {
            let all = log::list(&dir);
            for entry in all.iter().filter(|entry| files.contains(&entry.file)) {
                log::delete(&dir, entry)?;
            }
            Ok::<_, std::io::Error>(())
        })
        .await
        .map_err(std::io::Error::other)?
    })
    .await
    .map_err(|err| ApiError::new("io", format!("Could not delete the log: {err}")))
}
