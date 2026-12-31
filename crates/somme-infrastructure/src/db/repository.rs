use std::sync::Arc;

use async_trait::async_trait;
use somme_domain::{
    BoardPart, BoardPartRepository, Id, KnownHost, KnownHostRepository, PreferenceRepository, Repository, RepositoryError, Sealed,
    VaultMeta, VaultRepository, now,
};
use turso::Value;

use crate::db::Store;
use crate::db::store::patiently;
use crate::db::records::{RowReader, SqlEntity};

const VAULT_ROW_ID: &str = "vault";

fn storage(err: turso::Error) -> RepositoryError {
    RepositoryError::Storage(err.to_string())
}

#[derive(Clone)]
pub struct SqlRepository {
    store: Arc<Store>,
}

impl SqlRepository {
    pub fn new(store: Arc<Store>) -> Self {
        Self { store }
    }

    async fn query<T: SqlEntity>(
        &self,
        clause: &str,
        params: Vec<Value>,
    ) -> Result<Vec<T>, RepositoryError> {
        let sql = format!("SELECT {} FROM {} {clause}", T::COLUMNS.join(", "), T::TABLE);
        let rows = self.rows(&sql, &params).await?;
        rows.iter().map(|row| T::from_row(&RowReader::new(T::TABLE, row))).collect()
    }

    /// Reads every row, waiting out a sync that holds the database.
    async fn rows(&self, sql: &str, params: &[Value]) -> Result<Vec<turso::Row>, RepositoryError> {
        patiently(|| async {
            let conn = self.store.conn().await;
            let mut rows = conn.query(sql, params.to_vec()).await?;
            let mut all = Vec::new();
            while let Some(row) = rows.next().await? {
                all.push(row);
            }
            Ok(all)
        })
        .await
        .map_err(storage)
    }

    /// Runs one write, waiting out a sync that holds the database, and
    /// says how many rows it touched.
    async fn write(&self, sql: &str, params: &[Value]) -> Result<u64, RepositoryError> {
        patiently(|| async { self.store.conn().await.execute(sql, params.to_vec()).await })
            .await
            .map_err(storage)
    }

    /// Updates the row, or adds it when there is none. A retry after a sync
    /// held the database runs both again, which comes to the same.
    async fn update_or_insert(&self, update: &str, insert: &str, params: &[Value]) -> Result<(), RepositoryError> {
        patiently(|| async {
            let conn = self.store.conn().await;
            if conn.execute(update, params.to_vec()).await? == 0 {
                conn.execute(insert, params.to_vec()).await?;
            }
            Ok(())
        })
        .await
        .map_err(storage)
    }

    async fn execute(&self, sql: &str, params: Vec<Value>) -> Result<(), RepositoryError> {
        self.write(sql, &params).await?;
        self.store.mark_changed();
        Ok(())
    }
}

/// Updates the row with the item's id. Each value is bound by its place in
/// `COLUMNS`, so the same values serve this and `insert_sql`.
fn update_sql<T: SqlEntity>() -> String {
    let at = |name: &str| T::COLUMNS.iter().position(|c| *c == name).map_or(0, |i| i + 1);
    let sets = T::COLUMNS
        .iter()
        .filter(|c| **c != "id")
        .map(|c| format!("{c} = ?{}", at(c)))
        .collect::<Vec<_>>()
        .join(", ");
    format!("UPDATE {} SET {sets} WHERE id = ?{}", T::TABLE, at("id"))
}

fn insert_sql<T: SqlEntity>() -> String {
    let columns = T::COLUMNS.join(", ");
    let placeholders = vec!["?"; T::COLUMNS.len()].join(", ");
    format!("INSERT INTO {} ({columns}) VALUES ({placeholders})", T::TABLE)
}

#[async_trait]
impl<T: SqlEntity> Repository<T> for SqlRepository {
    async fn list(&self) -> Result<Vec<T>, RepositoryError> {
        self.query("", vec![]).await
    }

    async fn get(&self, id: Id) -> Result<Option<T>, RepositoryError> {
        Ok(self
            .query("WHERE id = ?", vec![Value::Text(id.to_string())])
            .await?
            .into_iter()
            .next())
    }

    /// Updates first and inserts only a new row. Not one `INSERT ... ON
    /// CONFLICT DO UPDATE`: with sync on, turso 0.8.3 broke that on synced
    /// hosts ("TEXT value contains invalid UTF-8", "Payload too small for
    /// indicated header size") while a plain UPDATE of the same row worked.
    async fn save(&self, item: &T) -> Result<(), RepositoryError> {
        self.update_or_insert(&update_sql::<T>(), &insert_sql::<T>(), &item.values()).await?;
        self.store.mark_changed();
        Ok(())
    }

    async fn delete(&self, id: Id) -> Result<(), RepositoryError> {
        let sql = format!("DELETE FROM {} WHERE id = ?", T::TABLE);
        self.execute(&sql, vec![Value::Text(id.to_string())]).await
    }
}

#[async_trait]
impl BoardPartRepository for SqlRepository {
    async fn of_board(&self, board: Id, pictures: bool) -> Result<Vec<BoardPart>, RepositoryError> {
        self.query("WHERE board_id = ? AND picture = ?", vec![Value::Text(board.to_string()), Value::Integer(pictures.into())]).await
    }

    async fn picture_rows(&self, board: Id) -> Result<Vec<Id>, RepositoryError> {
        let rows = self
            .rows("SELECT id FROM board_parts WHERE board_id = ? AND picture = 1", &[Value::Text(board.to_string())])
            .await?;
        rows.iter().map(|row| RowReader::new("board_parts", row).id(0)).collect()
    }

    async fn delete_of(&self, board: Id) -> Result<(), RepositoryError> {
        self.execute("DELETE FROM board_parts WHERE board_id = ?", vec![Value::Text(board.to_string())]).await
    }
}

#[async_trait]
impl KnownHostRepository for SqlRepository {
    async fn find(&self, host: &str, port: u16) -> Result<Option<KnownHost>, RepositoryError> {
        Ok(self
            .query::<KnownHost>(
                "WHERE host = ? AND port = ?",
                vec![Value::Text(host.to_owned()), Value::Integer(port.into())],
            )
            .await?
            .into_iter()
            .next())
    }
}

#[async_trait]
impl PreferenceRepository for SqlRepository {
    async fn preference(&self, key: &str) -> Result<Option<String>, RepositoryError> {
        let rows = self.rows("SELECT value FROM preferences WHERE id = ?", &[Value::Text(key.into())]).await?;
        match rows.first() {
            Some(row) => Ok(Some(RowReader::new("preferences", row).text(0)?)),
            None => Ok(None),
        }
    }

    /// Updates first and inserts only a new key, as `save` does: on a synced
    /// database turso 0.8.3 failed the `ON CONFLICT DO UPDATE` form for
    /// some values ("Payload too small for indicated header size"), and the
    /// settings sync then tried again without end.
    async fn set_preference(&self, key: &str, value: &str) -> Result<(), RepositoryError> {
        self.update_or_insert(
            "UPDATE preferences SET value = ?2, updated_at = ?3 WHERE id = ?1",
            "INSERT INTO preferences (id, value, updated_at) VALUES (?1, ?2, ?3)",
            &[Value::Text(key.into()), Value::Text(value.into()), Value::Integer(now())],
        )
        .await?;
        self.store.mark_changed();
        Ok(())
    }
}

#[async_trait]
impl VaultRepository for SqlRepository {
    async fn load(&self) -> Result<Option<VaultMeta>, RepositoryError> {
        let rows = self
            .rows(
                "SELECT salt, check_blob, created_at FROM vault_meta WHERE id = ?",
                &[Value::Text(VAULT_ROW_ID.into())],
            )
            .await?;
        let Some(row) = rows.first() else {
            return Ok(None);
        };
        let r = RowReader::new("vault_meta", row);
        Ok(Some(VaultMeta {
            salt: r.text(0)?,
            check: Sealed::new(r.text(1)?),
            created_at: r.int(2)?,
        }))
    }

    async fn create(&self, meta: &VaultMeta) -> Result<bool, RepositoryError> {
        let added = self
            .write(
                "INSERT OR IGNORE INTO vault_meta (id, salt, check_blob, created_at) \
                 SELECT ?, ?, ?, ? WHERE NOT EXISTS (SELECT 1 FROM vault_meta)",
                &[
                    Value::Text(VAULT_ROW_ID.into()),
                    Value::Text(meta.salt.clone()),
                    Value::Text(meta.check.as_str().to_owned()),
                    Value::Integer(meta.created_at),
                ],
            )
            .await?;
        if added > 0 {
            self.store.mark_changed();
        }
        Ok(added > 0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db::store::Backend;
    use somme_domain::{Automation, Host, Note, Protocol, Snippet, new_id, now};

    async fn repo() -> (tempfile::TempDir, SqlRepository) {
        let dir = tempfile::tempdir().unwrap();
        let backend = Backend::open_local(&dir.path().join("t.db")).await.unwrap();
        (dir, SqlRepository::new(Arc::new(Store::new(backend))))
    }

    #[tokio::test]
    async fn upsert_get_list_delete() {
        let (_dir, repo) = repo().await;
        let mut snippet = Snippet {
            id: new_id(),
            label: "uptime".into(),
            script: "uptime".into(),
            created_at: now(),
            updated_at: now(),
        };
        Repository::<Snippet>::save(&repo, &snippet).await.unwrap();
        snippet.script = "uptime -p".into();
        Repository::<Snippet>::save(&repo, &snippet).await.unwrap();
        let all: Vec<Snippet> = repo.list().await.unwrap();
        assert_eq!(all, vec![snippet.clone()]);
        let one: Option<Snippet> = repo.get(snippet.id).await.unwrap();
        assert_eq!(one.unwrap().script, "uptime -p");
        Repository::<Snippet>::delete(&repo, snippet.id).await.unwrap();
        let none: Option<Snippet> = repo.get(snippet.id).await.unwrap();
        assert!(none.is_none());
    }

    #[tokio::test]
    async fn a_note_keeps_its_flags_hosts_and_folder() {
        let (_dir, repo) = repo().await;
        let mut note = Note {
            id: new_id(),
            title: "prod-db".into(),
            body: "- [ ] check backups\n`systemctl status pgbackrest`".into(),
            color: "yellow".into(),
            pinned: true,
            floating: false,
            folded: true,
            archived: false,
            hosts: vec![new_id(), new_id()],
            folder: Some("~/work/app".into()),
            created_at: 1,
            updated_at: 2,
        };
        Repository::<Note>::save(&repo, &note).await.unwrap();
        let loaded: Option<Note> = repo.get(note.id).await.unwrap();
        assert_eq!(loaded.unwrap(), note);
        note.floating = true;
        note.hosts.clear();
        note.folder = None;
        Repository::<Note>::save(&repo, &note).await.unwrap();
        let all: Vec<Note> = repo.list().await.unwrap();
        assert_eq!(all, vec![note]);
    }

    #[tokio::test]
    async fn automations_keep_their_sealed_document() {
        let (_dir, repo) = repo().await;
        let automation = Automation { id: new_id(), document: Sealed::new("v1:sealed"), created_at: 1, updated_at: 2 };
        Repository::<Automation>::save(&repo, &automation).await.unwrap();
        let loaded: Option<Automation> = repo.get(automation.id).await.unwrap();
        assert_eq!(loaded.unwrap(), automation);
    }

    #[tokio::test]
    async fn hosts_from_before_ftp_come_back_as_ssh() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("old.db");
        // A database as 0.4.0 made it: hosts with no protocol.
        {
            let db = turso::Builder::new_local(path.to_str().unwrap()).build().await.unwrap();
            let conn = db.connect().unwrap();
            conn.execute_batch(
                "CREATE TABLE hosts (id TEXT PRIMARY KEY NOT NULL, label TEXT NOT NULL, address TEXT NOT NULL, port INTEGER NOT NULL, group_id TEXT, identity_id TEXT, username TEXT, password TEXT, key_id TEXT, jump_host_id TEXT, startup_snippet_id TEXT, tags TEXT NOT NULL, color TEXT, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);
                 INSERT INTO hosts VALUES ('00000000-0000-0000-0000-000000000001', 'web', '10.0.0.1', 22, NULL, NULL, 'root', NULL, NULL, NULL, NULL, '[]', NULL, 1, 2);",
            )
            .await
            .unwrap();
        }
        // Opened by this version: the columns are added, twice is fine.
        let backend = Backend::open_local(&path).await.unwrap();
        drop(backend);
        let backend = Backend::open_local(&path).await.unwrap();
        let repo = SqlRepository::new(Arc::new(Store::new(backend)));
        let hosts: Vec<Host> = repo.list().await.unwrap();
        assert_eq!(hosts.len(), 1);
        assert_eq!(hosts[0].protocol, Protocol::Ssh);
        assert_eq!(hosts[0].cert_pin, None);
    }

    #[tokio::test]
    async fn host_round_trip_with_nulls_and_tags() {
        let (_dir, repo) = repo().await;
        let host = Host {
            id: new_id(),
            label: "db".into(),
            address: "10.0.0.5".into(),
            port: 2222,
            group_id: None,
            identity_id: Some(new_id()),
            username: Some("root".into()),
            password: Some(Sealed::new("v1:abc")),
            key_id: None,
            jump_host_id: None,
            startup_snippet_id: None,
            tags: vec!["prod".into(), "eu".into()],
            color: None,
            created_at: 1,
            updated_at: 2,
            protocol: Protocol::Ftps,
            cert_pin: Some("ab12".into()),
        };
        Repository::<Host>::save(&repo, &host).await.unwrap();
        let loaded: Option<Host> = repo.get(host.id).await.unwrap();
        assert_eq!(loaded.unwrap(), host);
    }

    #[tokio::test]
    async fn vault_meta_and_known_host_lookup() {
        let (_dir, repo) = repo().await;
        assert!(VaultRepository::load(&repo).await.unwrap().is_none());
        let meta = VaultMeta {
            salt: "c2FsdA==".into(),
            check: Sealed::new("v1:x"),
            created_at: 5,
        };
        assert!(VaultRepository::create(&repo, &meta).await.unwrap());
        assert_eq!(VaultRepository::load(&repo).await.unwrap(), Some(meta.clone()));
        // A second vault never replaces the first.
        let other = VaultMeta {
            salt: "b3RoZXI=".into(),
            check: Sealed::new("v1:y"),
            created_at: 9,
        };
        assert!(!VaultRepository::create(&repo, &other).await.unwrap());
        assert_eq!(VaultRepository::load(&repo).await.unwrap(), Some(meta.clone()));
        // Nor does one under any other name: one vault per database.
        repo.store
            .conn()
            .await
            .execute("UPDATE vault_meta SET id = 'older'", ())
            .await
            .unwrap();
        assert!(!VaultRepository::create(&repo, &other).await.unwrap());
        assert!(VaultRepository::load(&repo).await.unwrap().is_none());
        let known = KnownHost {
            id: new_id(),
            host: "example.com".into(),
            port: 22,
            key_type: "ssh-ed25519".into(),
            fingerprint: "SHA256:abc".into(),
            public_key: "AAAA".into(),
            created_at: 1,
        };
        Repository::<KnownHost>::save(&repo, &known).await.unwrap();
        assert_eq!(repo.find("example.com", 22).await.unwrap(), Some(known));
        assert_eq!(repo.find("example.com", 2222).await.unwrap(), None);
    }
}
