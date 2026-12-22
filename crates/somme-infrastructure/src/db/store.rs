use std::ops::Deref;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, Instant};

use arc_swap::ArcSwap;
use async_trait::async_trait;
use tokio::sync::{Mutex, MutexGuard, Notify};
use turso::{Connection, Value};

use crate::db::migrations::{DATA_TABLES, migrate};

const OPEN_TIMEOUT: Duration = Duration::from_secs(30);
/// Signed in, but Somme Cloud gave no new pass for the sync server, as when
/// this computer is offline.
pub const NO_TOKEN: &str = "could not get a sync token";
/// How long a query waits for turso to finish bringing in changes from
/// another device, or folding in its write log.
const BUSY_WAIT: Duration = Duration::from_secs(15);

/// While turso brings in changes from another device, or folds in its write
/// log, it fails the app's queries at once with "database is locked" rather
/// than making them wait. This waits and tries again, so a save is not lost
/// to a sync. Each try takes the connection itself, and lets go of it
/// between tries.
pub(crate) async fn patiently<T, F>(attempt: impl FnMut() -> F) -> turso::Result<T>
where
    F: Future<Output = turso::Result<T>>,
{
    patiently_for(BUSY_WAIT, attempt).await
}

async fn patiently_for<T, F>(limit: Duration, mut attempt: impl FnMut() -> F) -> turso::Result<T>
where
    F: Future<Output = turso::Result<T>>,
{
    let started = Instant::now();
    let mut pause = Duration::from_millis(5);
    loop {
        match attempt().await {
            Err(turso::Error::Busy(_)) if started.elapsed() < limit => {
                tokio::time::sleep(pause).await;
                pause = (pause * 2).min(Duration::from_millis(100));
            }
            done => return done,
        }
    }
}

#[derive(Debug, thiserror::Error)]
pub enum StoreError {
    #[error(transparent)]
    Turso(#[from] turso::Error),
    #[error("timed out while opening the database")]
    Timeout,
    #[error("invalid path: {0}")]
    Path(String),
}

#[async_trait]
pub trait TokenSource: Send + Sync {
    async fn token(&self) -> Option<String>;
    fn available(&self) -> bool;
}

pub struct StaticToken(pub String);

#[async_trait]
impl TokenSource for StaticToken {
    async fn token(&self) -> Option<String> {
        Some(self.0.clone())
    }

    fn available(&self) -> bool {
        true
    }
}

pub struct Backend {
    path: PathBuf,
    conn: Connection,
    synced: Option<turso::sync::Database>,
    _local: Option<turso::Database>,
}

impl Backend {
    pub async fn open_local(path: &Path) -> Result<Self, StoreError> {
        let file = path_str(path)?;
        let db = turso::Builder::new_local(&file).build().await?;
        let conn = db.connect()?;
        migrate(&conn).await?;
        Ok(Self {
            path: path.to_owned(),
            conn,
            synced: None,
            _local: Some(db),
        })
    }

    pub async fn open_synced(path: &Path, url: &str, tokens: Arc<dyn TokenSource>) -> Result<Self, StoreError> {
        let file = path_str(path)?;
        let builder = turso::sync::Builder::new_remote(&file)
            .with_remote_url(url)
            .with_client_name("somme")
            .with_auth_token_fn(move || {
                let tokens = Arc::clone(&tokens);
                async move {
                    let why = if tokens.available() { NO_TOKEN } else { "not signed in to Somme Cloud" };
                    tokens.token().await.ok_or_else(|| turso::Error::Misuse(why.into()))
                }
            });
        let db = tokio::time::timeout(OPEN_TIMEOUT, builder.build())
            .await
            .map_err(|_| StoreError::Timeout)??;
        let conn = db.connect().await?;
        migrate(&conn).await?;
        Ok(Self {
            path: path.to_owned(),
            conn,
            synced: Some(db),
            _local: None,
        })
    }

    pub fn conn(&self) -> &Connection {
        &self.conn
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn synced(&self) -> Option<&turso::sync::Database> {
        self.synced.as_ref()
    }

    pub async fn has_vault(&self) -> Result<bool, StoreError> {
        let mut rows = self.conn.query("SELECT COUNT(*) FROM vault_meta", ()).await?;
        let count = match rows.next().await? {
            Some(row) => row.get_value(0)?.as_integer().copied().unwrap_or(0),
            None => 0,
        };
        Ok(count > 0)
    }

    pub async fn copy_from(&self, source: &Connection) -> Result<u64, StoreError> {
        let mut copied = 0;
        for table in DATA_TABLES {
            let mut rows = source.query(format!("SELECT * FROM {table}"), ()).await?;
            let columns = rows.column_names();
            let placeholders = vec!["?"; columns.len()].join(", ");
            let sql = format!(
                "INSERT OR IGNORE INTO {table} ({}) VALUES ({placeholders})",
                columns.join(", ")
            );
            while let Some(row) = rows.next().await? {
                let values = (0..row.column_count())
                    .map(|i| row.get_value(i))
                    .collect::<Result<Vec<Value>, _>>()?;
                copied += self.conn.execute(&sql, values).await?;
            }
        }
        Ok(copied)
    }

    /// Brings over the rows `source` changed after `since` (ms) that are newer
    /// than the ones here. For a local database written to while this synced
    /// one could not open. Brings nothing when the two hold different vaults,
    /// since sealed values from one do not open with the other.
    pub async fn copy_changes_from(&self, source: &Connection, since: i64) -> Result<u64, StoreError> {
        if vault_of(source).await? != vault_of(&self.conn).await? {
            return Ok(0);
        }
        let mut copied = 0;
        for table in DATA_TABLES.iter().filter(|table| **table != "vault_meta") {
            let dated = if *table == "known_hosts" { "created_at" } else { "updated_at" };
            let mut rows = source
                .query(format!("SELECT * FROM {table} WHERE {dated} > ?"), vec![Value::Integer(since)])
                .await?;
            let columns = rows.column_names();
            let (Some(id_at), Some(dated_at)) = (
                columns.iter().position(|c| c == "id"),
                columns.iter().position(|c| c == dated),
            ) else {
                continue;
            };
            let placeholders = vec!["?"; columns.len()].join(", ");
            let sql = format!("INSERT OR REPLACE INTO {table} ({}) VALUES ({placeholders})", columns.join(", "));
            while let Some(row) = rows.next().await? {
                let values = (0..row.column_count())
                    .map(|i| row.get_value(i))
                    .collect::<Result<Vec<Value>, _>>()?;
                // The list of computers holds every computer in one row, and
                // each writes itself back in when it is missing.
                if *table == "preferences" && values[id_at] == Value::Text("devices".into()) {
                    continue;
                }
                let changed = values[dated_at].as_integer().copied().unwrap_or(0);
                let mut here = self
                    .conn
                    .query(format!("SELECT {dated} FROM {table} WHERE id = ?"), vec![values[id_at].clone()])
                    .await?;
                if let Some(mine) = here.next().await?
                    && mine.get_value(0)?.as_integer().copied().unwrap_or(0) >= changed
                {
                    continue;
                }
                copied += self.conn.execute(&sql, values).await?;
            }
        }
        Ok(copied)
    }
}

/// The vault a database holds, if any.
async fn vault_of(conn: &Connection) -> Result<Option<(String, String)>, StoreError> {
    let mut rows = conn.query("SELECT id, salt FROM vault_meta ORDER BY id LIMIT 1", ()).await?;
    let Some(row) = rows.next().await? else { return Ok(None) };
    let text = |value: Value| match value {
        Value::Text(text) => text,
        _ => String::new(),
    };
    Ok(Some((text(row.get_value(0)?), text(row.get_value(1)?))))
}

fn path_str(path: &Path) -> Result<String, StoreError> {
    path.to_str()
        .map(ToOwned::to_owned)
        .ok_or_else(|| StoreError::Path(path.display().to_string()))
}

pub struct Store {
    backend: ArcSwap<Backend>,
    /// Turso fails a query with "concurrent use forbidden" when another task is
    /// using the same connection, so queries take turns.
    turn: Mutex<()>,
    changed: Notify,
}

/// The connection, held until this is dropped. Keep it alive while reading rows.
pub struct Conn<'a> {
    conn: Connection,
    _turn: MutexGuard<'a, ()>,
}

impl Deref for Conn<'_> {
    type Target = Connection;

    fn deref(&self) -> &Connection {
        &self.conn
    }
}

impl Store {
    pub fn new(backend: Backend) -> Self {
        Self {
            backend: ArcSwap::from_pointee(backend),
            turn: Mutex::new(()),
            changed: Notify::new(),
        }
    }

    pub async fn conn(&self) -> Conn<'_> {
        let turn = self.turn.lock().await;
        Conn {
            conn: self.backend.load().conn.clone(),
            _turn: turn,
        }
    }

    pub fn backend(&self) -> Arc<Backend> {
        self.backend.load_full()
    }

    pub fn replace(&self, backend: Backend) {
        self.backend.store(Arc::new(backend));
    }

    pub fn mark_changed(&self) {
        self.changed.notify_one();
    }

    pub async fn changed(&self) {
        self.changed.notified().await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn a_query_waits_out_a_sync_then_gives_up() {
        let mut tries = 0;
        let done = patiently(|| {
            tries += 1;
            let busy = tries < 4;
            async move { if busy { Err(turso::Error::Busy("database is locked".into())) } else { Ok(tries) } }
        })
        .await;
        assert_eq!(done.unwrap(), 4, "tried again until the sync let go");

        let limit = Duration::from_millis(50);
        let started = Instant::now();
        let stuck = patiently_for(limit, || async { Err::<(), _>(turso::Error::Busy("database is locked".into())) }).await;
        assert!(matches!(stuck, Err(turso::Error::Busy(_))), "gives up in the end");
        assert!(started.elapsed() >= limit);

        let mut tries = 0;
        let other = patiently(|| {
            tries += 1;
            async { Err::<(), _>(turso::Error::Misuse("bad".into())) }
        })
        .await;
        assert!(other.is_err());
        assert_eq!(tries, 1, "only a busy database is worth waiting for");
    }

    async fn database(dir: &Path, name: &str, salt: &str) -> Backend {
        let db = Backend::open_local(&dir.join(name)).await.unwrap();
        db.conn()
            .execute(
                "INSERT INTO vault_meta (id, salt, check_blob, created_at) VALUES ('vault', ?, 'check', 1)",
                vec![Value::Text(salt.into())],
            )
            .await
            .unwrap();
        db
    }

    async fn set(db: &Backend, id: &str, value: &str, at: i64) {
        db.conn()
            .execute(
                "INSERT OR REPLACE INTO preferences (id, value, updated_at) VALUES (?, ?, ?)",
                vec![Value::Text(id.into()), Value::Text(value.into()), Value::Integer(at)],
            )
            .await
            .unwrap();
    }

    async fn get(db: &Backend, id: &str) -> Option<String> {
        let mut rows = db
            .conn()
            .query("SELECT value FROM preferences WHERE id = ?", vec![Value::Text(id.into())])
            .await
            .unwrap();
        let row = rows.next().await.unwrap()?;
        match row.get_value(0).unwrap() {
            Value::Text(text) => Some(text),
            _ => None,
        }
    }

    #[tokio::test]
    async fn only_what_changed_since_and_is_newer_goes_over() {
        let dir = tempfile::tempdir().unwrap();
        let synced = database(dir.path(), "synced.db", "salt").await;
        let local = database(dir.path(), "local.db", "salt").await;
        set(&synced, "look", "light", 100).await;
        set(&synced, "font", "mono", 500).await;
        set(&synced, "devices", "{\"other\":{}}", 100).await;
        // Saved while the synced database could not open, after 200.
        set(&local, "look", "dark", 300).await;
        set(&local, "font", "serif", 300).await;
        set(&local, "new", "yes", 300).await;
        set(&local, "devices", "{\"me\":{}}", 300).await;
        // From before, already dealt with.
        set(&local, "old", "stale", 150).await;

        let copied = synced.copy_changes_from(local.conn(), 200).await.unwrap();

        assert_eq!(copied, 2);
        assert_eq!(get(&synced, "look").await.as_deref(), Some("dark"));
        assert_eq!(get(&synced, "font").await.as_deref(), Some("mono"), "the newer one stays");
        assert_eq!(get(&synced, "new").await.as_deref(), Some("yes"));
        assert_eq!(get(&synced, "old").await, None);
        assert_eq!(get(&synced, "devices").await.as_deref(), Some("{\"other\":{}}"), "the list of computers is not replaced");
    }

    #[tokio::test]
    async fn nothing_goes_over_between_different_vaults() {
        let dir = tempfile::tempdir().unwrap();
        let synced = database(dir.path(), "synced.db", "one").await;
        let local = database(dir.path(), "local.db", "two").await;
        set(&local, "look", "dark", 300).await;
        assert_eq!(synced.copy_changes_from(local.conn(), 200).await.unwrap(), 0);
        assert_eq!(get(&synced, "look").await, None);
    }
}
