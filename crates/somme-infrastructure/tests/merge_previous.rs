use std::path::Path;
use std::sync::{Arc, Mutex};

use async_trait::async_trait;
use somme_application::ports::{
    CloudAccounts, CloudAlert, CloudError, CloudSession, CryptoError, EventPublisher, GatewayError, GitHubAccess, KeyStore,
    MasterKey, PhoneAlerts, SecretStore, SessionStore, SyncCredentials, SyncState,
};
use somme_application::services::{SyncService, VaultService};
use somme_application::dto::{BoardChange, SecretInput};
use somme_application::services::{BoardService, SecretService};
use somme_domain::{Host, Id, Note, Protocol, Repository, Snippet, SshKey, new_id, now};
use somme_infrastructure::crypto::XChaChaVaultCrypto;
use somme_infrastructure::db::{Backend, DataPaths, SqlRepository, StaticToken, Store, SyncConfig, TursoSync};

#[derive(Default)]
struct MemoryKeys(Mutex<Option<MasterKey>>);

impl KeyStore for MemoryKeys {
    fn load(&self) -> Option<MasterKey> {
        self.0.lock().unwrap().clone()
    }

    fn store(&self, key: &MasterKey) -> Result<(), CryptoError> {
        *self.0.lock().unwrap() = Some(key.clone());
        Ok(())
    }

    fn clear(&self) -> Result<(), CryptoError> {
        *self.0.lock().unwrap() = None;
        Ok(())
    }
}

struct NoCloud;

#[async_trait]
impl CloudAccounts for NoCloud {
    async fn sign_in_with_github(&self) -> Result<CloudSession, CloudError> {
        unimplemented!()
    }

    async fn logout(&self, _: &CloudSession) -> Result<(), CloudError> {
        unimplemented!()
    }

    async fn credentials(&self, _: &CloudSession) -> Result<SyncCredentials, CloudError> {
        unimplemented!()
    }

    async fn avatar(&self, _: &str) -> Result<Vec<u8>, CloudError> {
        unimplemented!()
    }

    async fn github_access(&self, _: &CloudSession) -> Result<GitHubAccess, CloudError> {
        unimplemented!()
    }

    async fn renew_github_access(&self, _: &CloudSession, _: &str) -> Result<GitHubAccess, CloudError> {
        unimplemented!()
    }

    async fn github_access_page(&self) -> Result<String, CloudError> {
        unimplemented!()
    }

    async fn alert(&self, _: &CloudSession, _: &CloudAlert) -> Result<usize, CloudError> {
        unimplemented!()
    }

    async fn keep_phone(&self, _: &CloudSession, _: &PhoneAlerts) -> Result<(), CloudError> {
        unimplemented!()
    }

    async fn forget_phone(&self, _: &CloudSession, _: &str) -> Result<(), CloudError> {
        unimplemented!()
    }
}

struct NoSessions;

impl SessionStore for NoSessions {
    fn load(&self) -> Option<CloudSession> {
        None
    }

    fn save(&self, _: &CloudSession) -> Result<(), GatewayError> {
        Ok(())
    }

    fn clear(&self) -> Result<(), GatewayError> {
        Ok(())
    }
}

struct NoSecret;

impl SecretStore for NoSecret {
    fn load(&self) -> Result<Option<zeroize::Zeroizing<String>>, GatewayError> {
        Ok(None)
    }

    fn save(&self, _: &str) -> Result<(), GatewayError> {
        Ok(())
    }

    fn clear(&self) -> Result<(), GatewayError> {
        Ok(())
    }
}

struct NoEvents;

impl EventPublisher for NoEvents {
    fn data_changed(&self) {}
    fn sync_status(&self, _: SyncState) {}
    fn forward_stopped(&self, _: Id, _: Option<String>) {}
}

fn vault(repo: Arc<SqlRepository>) -> VaultService {
    VaultService::new(repo, Arc::new(XChaChaVaultCrypto), Arc::new(MemoryKeys::default()))
}

/// Fills a device's own vault with a host password, a key, a snippet, a
/// note, a kept secret and a board with one thing on it.
async fn old_device(path: &Path, password: &str) -> (Host, SshKey, Snippet, Note) {
    let repo = Arc::new(SqlRepository::new(Arc::new(Store::new(Backend::open_local(path).await.unwrap()))));
    let vault = Arc::new(vault(repo.clone()));
    vault.setup(password, false).await.unwrap();
    let host = Host {
        id: new_id(),
        label: "db".into(),
        address: "10.0.0.5".into(),
        port: 22,
        group_id: None,
        identity_id: None,
        username: Some("root".into()),
        password: Some(vault.seal("host secret").unwrap()),
        key_id: None,
        jump_host_id: None,
        startup_snippet_id: None,
        tags: vec![],
        color: None,
        created_at: now(),
        updated_at: now(),
        protocol: Protocol::Ssh,
        cert_pin: None,
    };
    let key = SshKey {
        id: new_id(),
        label: "laptop".into(),
        algorithm: "ssh-ed25519".into(),
        public_key: "ssh-ed25519 AAAA".into(),
        fingerprint: "SHA256:x".into(),
        private_key: vault.seal("PRIVATE KEY").unwrap(),
        passphrase: Some(vault.seal("key phrase").unwrap()),
        created_at: now(),
        updated_at: now(),
    };
    let snippet = Snippet {
        id: new_id(),
        label: "uptime".into(),
        script: "uptime".into(),
        created_at: now(),
        updated_at: now(),
    };
    repo.save(&host).await.unwrap();
    repo.save(&key).await.unwrap();
    repo.save(&snippet).await.unwrap();
    let note = Note {
        id: new_id(),
        title: "release".into(),
        body: "- [ ] tag it".into(),
        color: String::new(),
        pinned: false,
        floating: false,
        folded: false,
        archived: false,
        hosts: vec![],
        folder: None,
        created_at: now(),
        updated_at: now(),
    };
    repo.save(&note).await.unwrap();
    let input = SecretInput {
        id: None,
        name: "API_TOKEN".into(),
        value: Some("kept secret value".into()),
        project: None,
        envs: vec![],
        note: String::new(),
        remind_at: None,
        agents: false,
    };
    SecretService::new(repo.clone(), vault.clone()).save(input).await.unwrap();
    let change = BoardChange {
        name: Some("Order flow".into()),
        order: vec!["a1".into()],
        put: vec![("a1".into(), r#"{"id":"a1","text":"pay the bill"}"#.into())],
        drop: vec![],
    };
    BoardService::new(repo.clone(), repo.clone(), vault.clone()).change(new_id(), change).await.unwrap();
    (host, key, snippet, note)
}

/// A device that joined an account whose vault uses `account_password`.
async fn joined(dir: &Path, old_db: &Path, account_password: &str) -> (Arc<SqlRepository>, Arc<VaultService>, SyncService) {
    let paths = DataPaths::new(dir.join("new")).unwrap();
    SyncConfig {
        url: None,
        enabled: false,
        previous: Some(old_db.to_owned()),
        ..SyncConfig::default()
    }
    .save(&paths)
    .unwrap();
    let gateway = TursoSync::open(paths, Arc::new(StaticToken(String::new()))).await.unwrap();
    let repo = Arc::new(SqlRepository::new(gateway.store()));
    let vault = Arc::new(vault(repo.clone()));
    vault.setup(account_password, false).await.unwrap();
    let sync = SyncService::new(
        gateway,
        Arc::new(NoCloud),
        Arc::new(NoSessions),
        Arc::new(NoSecret),
        vault.clone(),
        Arc::new(NoEvents),
        repo.clone(),
    );
    (repo, vault, sync)
}

#[tokio::test]
async fn same_master_password_moves_secrets_into_the_account_vault() {
    let dir = tempfile::tempdir().unwrap();
    let old_db = dir.path().join("old.db");
    let (host, key, snippet, note) = old_device(&old_db, "same master password").await;
    let (repo, vault, sync) = joined(dir.path(), &old_db, "same master password").await;

    let report = sync.merge_previous("same master password").await.unwrap();
    assert_eq!((report.added, report.secrets_lost), (7, 0));
    assert_eq!(Repository::<Note>::get(&*repo, note.id).await.unwrap().unwrap().body, "- [ ] tag it");
    let secrets = SecretService::new(repo.clone(), vault.clone());
    let kept = secrets.list().await.unwrap().secrets;
    assert_eq!(kept[0].name, "API_TOKEN");
    assert_eq!(secrets.value(kept[0].id).await.unwrap().as_str(), "kept secret value");

    let boards = BoardService::new(repo.clone(), repo.clone(), vault.clone());
    let board = boards.list().await.unwrap().remove(0);
    assert_eq!(board.name, "Order flow");
    assert!(boards.open(board.id).await.unwrap().unwrap().items[0].contains("pay the bill"));

    let moved: Host = repo.get(host.id).await.unwrap().unwrap();
    assert_eq!(vault.open(moved.password.as_ref().unwrap()).unwrap().as_str(), "host secret");
    let moved: SshKey = repo.get(key.id).await.unwrap().unwrap();
    assert_eq!(vault.open(&moved.private_key).unwrap().as_str(), "PRIVATE KEY");
    assert_eq!(vault.open(moved.passphrase.as_ref().unwrap()).unwrap().as_str(), "key phrase");
    assert!(Repository::<Snippet>::get(&*repo, snippet.id).await.unwrap().is_some());

    let again = sync.merge_previous("same master password").await.unwrap();
    assert_eq!(again.added, 0);
}

#[tokio::test]
async fn other_master_password_keeps_secrets_out() {
    let dir = tempfile::tempdir().unwrap();
    let old_db = dir.path().join("old.db");
    let (host, key, snippet, note) = old_device(&old_db, "this device password").await;
    let (repo, _vault, sync) = joined(dir.path(), &old_db, "the account password").await;

    let report = sync.merge_previous("the account password").await.unwrap();
    // The key, the kept secret and the board can't be opened with the
    // account's vault. What was on the board is not counted again.
    assert_eq!((report.added, report.secrets_lost), (3, 4));
    assert!(Repository::<Note>::get(&*repo, note.id).await.unwrap().is_some());
    let moved: Host = repo.get(host.id).await.unwrap().unwrap();
    assert!(moved.password.is_none());
    assert!(Repository::<SshKey>::get(&*repo, key.id).await.unwrap().is_none());
    assert!(Repository::<Snippet>::get(&*repo, snippet.id).await.unwrap().is_some());
}

#[derive(Default)]
struct MemorySessions(Mutex<Option<CloudSession>>);

impl SessionStore for MemorySessions {
    fn load(&self) -> Option<CloudSession> {
        self.0.lock().unwrap().clone()
    }

    fn save(&self, session: &CloudSession) -> Result<(), GatewayError> {
        *self.0.lock().unwrap() = Some(session.clone());
        Ok(())
    }

    fn clear(&self) -> Result<(), GatewayError> {
        *self.0.lock().unwrap() = None;
        Ok(())
    }
}

/// Lets in everyone, to a database that is not there.
struct LostCloud;

#[async_trait]
impl CloudAccounts for LostCloud {
    async fn sign_in_with_github(&self) -> Result<CloudSession, CloudError> {
        Ok(CloudSession {
            token: zeroize::Zeroizing::new("token".into()),
            profile: somme_application::ports::CloudProfile { login: "someone".into(), name: None, avatar_url: None },
        })
    }

    async fn logout(&self, _: &CloudSession) -> Result<(), CloudError> {
        Ok(())
    }

    async fn credentials(&self, _: &CloudSession) -> Result<SyncCredentials, CloudError> {
        Ok(SyncCredentials {
            url: "http://127.0.0.1:1".into(),
            token: zeroize::Zeroizing::new("token".into()),
            expires_at: i64::MAX,
        })
    }

    async fn avatar(&self, _: &str) -> Result<Vec<u8>, CloudError> {
        unimplemented!()
    }

    async fn github_access(&self, _: &CloudSession) -> Result<GitHubAccess, CloudError> {
        unimplemented!()
    }

    async fn renew_github_access(&self, _: &CloudSession, _: &str) -> Result<GitHubAccess, CloudError> {
        unimplemented!()
    }

    async fn github_access_page(&self) -> Result<String, CloudError> {
        unimplemented!()
    }

    async fn alert(&self, _: &CloudSession, _: &CloudAlert) -> Result<usize, CloudError> {
        unimplemented!()
    }

    async fn keep_phone(&self, _: &CloudSession, _: &PhoneAlerts) -> Result<(), CloudError> {
        unimplemented!()
    }

    async fn forget_phone(&self, _: &CloudSession, _: &str) -> Result<(), CloudError> {
        unimplemented!()
    }
}

#[tokio::test]
async fn a_sign_in_without_the_accounts_data_does_not_stay() {
    let dir = tempfile::tempdir().unwrap();
    let paths = DataPaths::new(dir.path().join("new")).unwrap();
    let gateway = TursoSync::open(paths, Arc::new(StaticToken(String::new()))).await.unwrap();
    let repo = Arc::new(SqlRepository::new(gateway.store()));
    let sync = SyncService::new(
        gateway,
        Arc::new(LostCloud),
        Arc::new(MemorySessions::default()),
        Arc::new(NoSecret),
        Arc::new(vault(repo.clone())),
        Arc::new(NoEvents),
        repo.clone(),
    );
    assert!(sync.sign_in_with_github().await.is_err());
    assert!(!sync.account().signed_in);
    assert!(!sync.status().enabled);
}
