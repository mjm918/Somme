use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use async_trait::async_trait;
use somme_application::ports::{EventPublisher, GatewayError, SyncGateway, SyncOutcome, SyncState, VaultData};
use somme_domain::now;
use tokio::sync::{Mutex as AsyncMutex, Notify};

use crate::db::config::{DataPaths, SyncConfig};
use crate::db::migrations::holds_vault_items;
use crate::db::repository::SqlRepository;
use crate::db::store::{Backend, NO_TOKEN, Store, StoreError, TokenSource};

/// How often to look for changes from other devices while Somme is in
/// front, or was busy a moment ago. Short, so a setting changed on one shows
/// on the others within seconds. A look that finds nothing new is one small
/// request, and shows nothing on screen.
///
/// Not turso's long poll: its sync library sends one request at a time, so
/// while a pull waits on the server for changes, a change made here could
/// not go out until the wait ends.
const PULL_INTERVAL: Duration = Duration::from_secs(3);
/// How often to look while Somme sits behind other windows and nothing has
/// changed for a while. Coming to the front looks at once.
const IDLE_PULL_INTERVAL: Duration = Duration::from_secs(60);
/// How long after the last change, made here or arriving, to keep looking
/// often.
const BUSY_FOR: Duration = Duration::from_secs(120);
/// How often a look that changed nothing still tells the app when it last
/// looked, for "Last synced".
const QUIET_REPORT: Duration = Duration::from_secs(60);
/// turso turns off its own checkpoints for a synced database, so its write
/// log only grows until Somme folds it in. Each saved setting added about
/// 0.4 MB, and a looping device grew it past 800 MB.
const FOLD_LOG_AT: u64 = 32 * 1024 * 1024;
/// How long to wait after a change here before sending it, so a few in a
/// row go together.
const PUSH_DEBOUNCE: Duration = Duration::from_millis(300);
/// How often to try again while the synced database won't open.
const RETRY_INTERVAL: Duration = Duration::from_secs(10);
/// How long sync may fail to reach its server before the app says so. Most
/// of these end within seconds, as when the computer wakes or changes
/// networks, and the next look gets through.
const QUIET_FAILURE: Duration = Duration::from_secs(60);
/// What the user reads when the server can't be reached.
const NO_SERVER: &str = "Can't reach the sync server. Your changes are safe on this computer, and Somme keeps trying.";

/// Whether a sync got stuck on its way to the server, rather than going wrong
/// there or here.
fn on_the_way(err: &str) -> bool {
    ["http request failed", "error reading response body", NO_TOKEN].iter().any(|sign| err.contains(sign))
}

/// What the user reads when a sync fails.
fn sync_error(err: &str) -> String {
    if on_the_way(err) { NO_SERVER.into() } else { err.to_owned() }
}

/// Whether a failed sync says nothing yet. When the user asked for it, they
/// always hear.
fn holds_back(run: Run, on_the_way: bool, failing_for: Duration) -> bool {
    run != Run::Shown && on_the_way && failing_for < QUIET_FAILURE
}

/// Sends what changed here, and brings what changed elsewhere. True when
/// something did.
async fn exchange(db: &turso::sync::Database) -> turso::Result<bool> {
    db.push().await?;
    db.pull().await
}

fn gateway_error(err: impl std::fmt::Display) -> GatewayError {
    GatewayError::Connection(err.to_string())
}

/// How long to wait before looking for changes again.
fn pull_interval(in_front: bool, since_change: Duration) -> Duration {
    if in_front || since_change < BUSY_FOR {
        PULL_INTERVAL
    } else {
        IDLE_PULL_INTERVAL
    }
}

/// What started a sync, which says how much of it shows.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Run {
    /// The user asked, or signed in: "Syncing…" shows.
    Shown,
    /// Something changed here and goes out: "Syncing…" shows.
    Sent,
    /// A look for changes from other devices: quiet unless it finds some.
    Look,
}

/// Whether a sync that went well tells the app.
fn tell_after(run: Run, changed: bool, had_error: bool, since_told: Duration) -> bool {
    run != Run::Look || changed || had_error || since_told >= QUIET_REPORT
}

pub struct TursoSync {
    store: Arc<Store>,
    paths: DataPaths,
    tokens: Arc<dyn TokenSource>,
    config: Mutex<SyncConfig>,
    state: Mutex<SyncState>,
    running: AsyncMutex<()>,
    events: OnceLock<Arc<dyn EventPublisher>>,
    /// Wakes the background loop to try now.
    retry: Notify,
    /// Somme's window is in front.
    in_front: AtomicBool,
    /// When something last changed, here or from another device.
    busy_at: Mutex<Instant>,
    /// When the app was last told the sync state.
    told_at: Mutex<Instant>,
    /// Since when every sync failed. None while it works.
    failing_since: Mutex<Option<Instant>>,
}

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(std::sync::PoisonError::into_inner)
}

/// What the user reads when the synced database won't open.
fn open_error(err: &impl std::fmt::Display) -> String {
    let err = err.to_string();
    if err.contains("ocking") {
        "Another copy of Somme has your synced data open. Somme keeps trying and syncs as soon as it is free.".into()
    } else if on_the_way(&err) {
        NO_SERVER.into()
    } else {
        format!("could not open synced database: {err}")
    }
}

/// From when the local database's rows were saved while the synced one could
/// not open. Older versions kept no note of it, so then it goes by the sync
/// engine's own file, which changes each time it syncs.
fn local_since(paths: &DataPaths, config: &SyncConfig, url: &str) -> Option<i64> {
    config.opened_at.or_else(|| {
        let info = std::fs::metadata(format!("{}-info", paths.synced_db(url).display())).ok()?;
        let at = info.modified().ok()?.duration_since(std::time::UNIX_EPOCH).ok()?;
        i64::try_from(at.as_millis()).ok()
    })
}

/// Brings what the local database got while the synced one could not open.
async fn bring_local_changes(source: &turso::Connection, since: Option<i64>, synced: &Backend) -> Result<(), StoreError> {
    let Some(since) = since else { return Ok(()) };
    let copied = synced.copy_changes_from(source, since).await?;
    if copied > 0 {
        tracing::info!(copied, "brought over what was saved while sync could not start");
    }
    Ok(())
}

impl TursoSync {
    pub async fn open(paths: DataPaths, tokens: Arc<dyn TokenSource>) -> Result<Arc<Self>, StoreError> {
        let mut config = SyncConfig::load(&paths);
        let mut last_error = None;
        let backend = match config.url.clone() {
            Some(url) => {
                let since = local_since(&paths, &config, &url);
                match Backend::open_synced(&paths.synced_db(&url), &url, Arc::clone(&tokens)).await {
                    Ok(backend) => {
                        let local = paths.local_db();
                        let brought = if since.is_some() && local.exists() {
                            match Backend::open_local(&local).await {
                                Ok(source) => bring_local_changes(source.conn(), since, &backend).await,
                                Err(err) => Err(err),
                            }
                        } else {
                            Ok(())
                        };
                        match brought {
                            Ok(()) => {
                                config.opened_at = Some(now());
                                if let Err(err) = config.save(&paths) {
                                    tracing::warn!(%err, "could not note when sync opened");
                                }
                            }
                            Err(err) => tracing::warn!(%err, "could not bring over local changes"),
                        }
                        backend
                    }
                    Err(err) => {
                        tracing::error!(%err, "could not open synced database, using local one until it can");
                        last_error = Some(open_error(&err));
                        Backend::open_local(&paths.local_db()).await?
                    }
                }
            }
            None => Backend::open_local(&paths.local_db()).await?,
        };
        // Stays on while the synced database won't open, so the app shows the
        // problem and the background loop keeps trying.
        let enabled = config.enabled && config.url.is_some();
        let state = SyncState {
            enabled,
            url: config.url.clone(),
            syncing: false,
            last_sync_at: None,
            last_error,
        };
        Ok(Arc::new(Self {
            store: Arc::new(Store::new(backend)),
            paths,
            tokens,
            config: Mutex::new(config),
            state: Mutex::new(state),
            running: AsyncMutex::new(()),
            events: OnceLock::new(),
            retry: Notify::new(),
            in_front: AtomicBool::new(true),
            busy_at: Mutex::new(Instant::now()),
            told_at: Mutex::new(Instant::now()),
            failing_since: Mutex::new(None),
        }))
    }

    /// Somme's window came to the front, or went behind other windows.
    /// Coming to the front looks for changes at once; behind, and with
    /// nothing changing, it looks less often.
    pub fn set_in_front(&self, yes: bool) {
        let was = self.in_front.swap(yes, Ordering::Relaxed);
        if yes && !was {
            self.retry.notify_one();
        }
    }

    fn pull_interval(&self) -> Duration {
        pull_interval(self.in_front.load(Ordering::Relaxed), lock(&self.busy_at).elapsed())
    }

    fn busy(&self) {
        *lock(&self.busy_at) = Instant::now();
    }

    /// Whether sync is set up here but its database did not open, so the
    /// local one stands in for now.
    pub fn waiting(&self) -> bool {
        self.config().url.is_some() && self.store.backend().synced().is_none()
    }

    /// Tries to open the synced database now, if it is still waiting, as when
    /// another Somme just let go of it.
    pub fn retry_soon(&self) {
        self.retry.notify_one();
    }

    pub fn store(&self) -> Arc<Store> {
        Arc::clone(&self.store)
    }

    /// Syncs in the background from now on. Only the first call starts it.
    pub fn start(self: &Arc<Self>, events: Arc<dyn EventPublisher>) {
        if self.events.set(events).is_err() {
            return;
        }
        let this = Arc::clone(self);
        tokio::spawn(async move {
            loop {
                let wait = if this.waiting() { RETRY_INTERVAL } else { this.pull_interval() };
                let run = tokio::select! {
                    () = tokio::time::sleep(wait) => Run::Look,
                    () = this.store.changed() => {
                        tokio::time::sleep(PUSH_DEBOUNCE).await;
                        this.busy();
                        Run::Sent
                    }
                    () = this.retry.notified() => Run::Look,
                };
                if this.state().enabled
                    && let Err(err) = this.run(run).await {
                        tracing::debug!(%err, "background sync failed");
                    }
            }
        });
    }

    async fn run(&self, run: Run) -> Result<(), GatewayError> {
        let _guard = self.running.lock().await;
        let reopened = self.waiting();
        if reopened && let Err(err) = self.open_again().await {
            self.update(|s| {
                s.syncing = false;
                s.last_error = Some(err.clone());
            });
            return Err(GatewayError::Connection(err));
        }
        let backend = self.store.backend();
        let Some(db) = backend.synced() else {
            return Err(GatewayError::Connection("sync is not configured".into()));
        };
        if run != Run::Look {
            self.update(|s| s.syncing = true);
        }
        let mut result = exchange(db).await;
        // The connection it kept may be gone, as after the computer slept or
        // changed networks. After a failure turso opens a new one, so the
        // second try gets through unless there really is no way there.
        if let Err(err) = &result
            && on_the_way(&err.to_string()) {
                tracing::debug!(%err, "sync did not get through, trying once more");
                result = exchange(db).await;
            }
        match result {
            Ok(changed) => {
                *lock(&self.failing_since) = None;
                if changed {
                    self.busy();
                }
                let had_error = self.state().last_error.is_some();
                let tell = reopened || tell_after(run, changed, had_error, lock(&self.told_at).elapsed());
                self.set(
                    |s| {
                        s.syncing = false;
                        s.last_sync_at = Some(now());
                        s.last_error = None;
                    },
                    tell,
                );
                if (changed || reopened)
                    && let Some(events) = self.events.get() {
                        events.data_changed();
                    }
                self.fold_log(db).await;
                Ok(())
            }
            Err(err) => {
                let raw = err.to_string();
                let said = sync_error(&raw);
                let failing_for = lock(&self.failing_since).get_or_insert_with(Instant::now).elapsed();
                let quiet = holds_back(run, on_the_way(&raw), failing_for);
                // Offline, each look fails the same way: said once.
                let tell = run != Run::Look || (!quiet && self.state().last_error.as_deref() != Some(said.as_str()));
                tracing::debug!(err = %raw, quiet, "sync failed");
                self.set(
                    |s| {
                        s.syncing = false;
                        if !quiet {
                            s.last_error = Some(said.clone());
                        }
                    },
                    tell,
                );
                Err(GatewayError::Connection(said))
            }
        }
    }

    /// Folds turso's write log into the database once it has grown. The
    /// app's queries wait meanwhile: a synced connection fails rather than
    /// waits while turso checkpoints. Call holding `running`.
    async fn fold_log(&self, db: &turso::sync::Database) {
        let size = match db.stats().await {
            Ok(stats) => stats.main_wal_size,
            Err(err) => {
                tracing::warn!(%err, "could not read the sync log's size");
                return;
            }
        };
        if size < FOLD_LOG_AT {
            return;
        }
        let _turn = self.store.conn().await;
        match db.checkpoint().await {
            Ok(()) => tracing::info!(size, "folded the sync log into the database"),
            Err(err) => tracing::warn!(%err, size, "could not fold the sync log into the database"),
        }
    }

    /// Opens the synced database that did not open before, and brings over
    /// what the local one got in the meantime. Call holding `running`.
    async fn open_again(&self) -> Result<(), String> {
        let config = self.config();
        let Some(url) = config.url.clone() else {
            return Err("sync is not configured".into());
        };
        let since = local_since(&self.paths, &config, &url);
        let next = Backend::open_synced(&self.paths.synced_db(&url), &url, Arc::clone(&self.tokens))
            .await
            .map_err(|err| open_error(&err))?;
        bring_local_changes(&*self.store.conn().await, since, &next)
            .await
            .map_err(|err| format!("could not bring over what was saved meanwhile: {err}"))?;
        self.store.replace(next);
        self.save_config(SyncConfig {
            opened_at: Some(now()),
            ..config
        })
        .map_err(|err| err.to_string())?;
        tracing::info!("the synced database opened");
        Ok(())
    }

    fn update(&self, change: impl FnOnce(&mut SyncState)) {
        self.set(change, true);
    }

    /// Changes the sync state, and tells the app when `tell`.
    fn set(&self, change: impl FnOnce(&mut SyncState), tell: bool) {
        let snapshot = {
            let mut state = lock(&self.state);
            change(&mut state);
            state.clone()
        };
        if tell && let Some(events) = self.events.get() {
            *lock(&self.told_at) = Instant::now();
            events.sync_status(snapshot);
        }
    }

    fn save_config(&self, config: SyncConfig) -> Result<(), GatewayError> {
        config.save(&self.paths).map_err(|e| GatewayError::Io(e.to_string()))?;
        *self.config.lock().unwrap_or_else(std::sync::PoisonError::into_inner) = config;
        Ok(())
    }

    fn config(&self) -> SyncConfig {
        self.config
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .clone()
    }

    fn current_url(&self) -> Option<String> {
        self.config().url
    }
}

#[async_trait]
impl SyncGateway for TursoSync {
    fn state(&self) -> SyncState {
        self.state
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .clone()
    }

    async fn connect(&self, url: &str) -> Result<SyncOutcome, GatewayError> {
        let guard = self.running.lock().await;
        let current = self.store.backend();
        let same_target = current.synced().is_some() && self.current_url().as_deref() == Some(url);
        let mut previous = self.config().previous;
        let outcome = if same_target {
            SyncOutcome::RemoteKept
        } else {
            let next = Backend::open_synced(&self.paths.synced_db(url), url, Arc::clone(&self.tokens))
                .await
                .map_err(gateway_error)?;
            let outcome = if next.has_vault().await.map_err(gateway_error)? {
                if holds_vault_items(&*self.store.conn().await).await.map_err(gateway_error)? {
                    previous = Some(current.path().to_owned());
                }
                SyncOutcome::RemoteKept
            } else {
                next.copy_from(&*self.store.conn().await).await.map_err(gateway_error)?;
                SyncOutcome::Merged
            };
            if let Some(db) = next.synced() {
                db.push().await.map_err(gateway_error)?;
            }
            self.store.replace(next);
            outcome
        };
        self.save_config(SyncConfig {
            url: Some(url.to_owned()),
            enabled: true,
            previous,
            opened_at: Some(now()),
        })?;
        self.update(|s| {
            s.enabled = true;
            s.url = Some(url.to_owned());
            s.last_error = None;
        });
        drop(guard);
        self.run(Run::Shown).await?;
        Ok(outcome)
    }

    async fn disconnect(&self) -> Result<(), GatewayError> {
        let _guard = self.running.lock().await;
        self.save_config(SyncConfig {
            enabled: false,
            ..self.config()
        })?;
        self.update(|s| {
            s.enabled = false;
            s.syncing = false;
        });
        Ok(())
    }

    async fn sync_now(&self) -> Result<(), GatewayError> {
        if !self.state().enabled {
            return Err(GatewayError::Connection("sync is not enabled".into()));
        }
        self.run(Run::Shown).await
    }

    async fn previous_data(&self) -> Result<Option<Arc<dyn VaultData>>, GatewayError> {
        let Some(path) = self.config().previous.filter(|path| path.exists()) else {
            return Ok(None);
        };
        let backend = Backend::open_local(&path).await.map_err(gateway_error)?;
        Ok(Some(Arc::new(SqlRepository::new(Arc::new(Store::new(backend))))))
    }

    async fn forget_previous_data(&self) -> Result<(), GatewayError> {
        self.save_config(SyncConfig {
            previous: None,
            ..self.config()
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db::store::StaticToken;

    #[test]
    fn looks_often_in_front_or_just_after_a_change_else_seldom() {
        assert_eq!(pull_interval(true, Duration::from_secs(3600)), PULL_INTERVAL);
        assert_eq!(pull_interval(false, Duration::from_secs(10)), PULL_INTERVAL);
        assert_eq!(pull_interval(false, BUSY_FOR), IDLE_PULL_INTERVAL);
    }

    #[test]
    fn a_look_that_finds_nothing_stays_quiet() {
        let soon = Duration::from_secs(3);
        assert!(!tell_after(Run::Look, false, false, soon), "a look every 3 s must not flash Syncing");
        assert!(tell_after(Run::Look, true, false, soon), "changes from another device show");
        assert!(tell_after(Run::Look, false, true, soon), "a problem that went away shows");
        assert!(tell_after(Run::Look, false, false, QUIET_REPORT), "Last synced stays roughly right");
        assert!(tell_after(Run::Sent, false, false, soon));
        assert!(tell_after(Run::Shown, false, false, soon));
    }

    #[test]
    fn a_line_that_dropped_is_said_plainly_and_only_when_it_lasts() {
        let dropped = "sync engine operation failed: database sync engine error: http request failed: client error (SendRequest)";
        assert_eq!(sync_error(dropped), NO_SERVER);
        assert_eq!(sync_error("sync failed: no such table: hosts"), "sync failed: no such table: hosts");

        let (soon, long) = (Duration::from_secs(5), QUIET_FAILURE);
        assert!(holds_back(Run::Look, true, soon));
        assert!(holds_back(Run::Sent, true, soon), "the next look sends it");
        assert!(!holds_back(Run::Shown, true, soon), "Sync Now always answers");
        assert!(!holds_back(Run::Look, true, long));
        assert!(!holds_back(Run::Look, false, soon), "a real problem shows at once");
    }

    #[tokio::test]
    async fn sync_stays_on_and_says_why_while_its_database_will_not_open() {
        // As the app does when it starts: turso's worker needs one picked.
        let _ = rustls::crypto::aws_lc_rs::default_provider().install_default();
        let dir = tempfile::tempdir().unwrap();
        let paths = DataPaths::new(dir.path()).unwrap();
        SyncConfig {
            // Nothing listens here, so the synced database can't be made.
            url: Some("http://127.0.0.1:9".into()),
            enabled: true,
            ..SyncConfig::default()
        }
        .save(&paths)
        .unwrap();
        let sync = TursoSync::open(paths, Arc::new(StaticToken(String::new()))).await.unwrap();
        assert!(sync.waiting());
        let state = sync.state();
        assert!(state.enabled, "the app must still show sync, with its problem");
        assert!(state.last_error.is_some());

        // Trying again fails the same way, and the local database stays.
        assert!(sync.sync_now().await.is_err());
        assert!(sync.waiting());
        assert!(sync.state().last_error.is_some());
        assert!(!sync.state().syncing);
    }
}
