//! The GitHub token for pull requests: traded for a new one before it stops
//! working, and thrown away only when GitHub is done with it.

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

use async_trait::async_trait;
use somme_application::ports::{
    CloudAccounts, CloudAlert, CloudError, CloudProfile, CloudSession, CryptoError, EventPublisher, GatewayError, GitHubAccess,
    KeyStore, MasterKey, PhoneAlerts, SecretStore, SessionStore, SyncCredentials, SyncState,
};
use somme_application::services::{SyncService, VaultService};
use somme_domain::Id;
use somme_infrastructure::crypto::XChaChaVaultCrypto;
use somme_infrastructure::db::{DataPaths, SqlRepository, StaticToken, TursoSync};
use zeroize::Zeroizing;

/// What the cloud answers when asked for a new token.
#[derive(Clone, Copy)]
enum Answer {
    New,
    Over,
    Unreachable,
}

struct Cloud {
    answer: Mutex<Answer>,
    /// Seconds a token lasts, and whether one can be traded.
    lasts: Option<i64>,
    renewed: AtomicUsize,
}

fn access(n: usize, lasts: Option<i64>) -> GitHubAccess {
    GitHubAccess {
        token: Zeroizing::new(format!("token-{n}")),
        scope: "repo".into(),
        expires_in: lasts,
        refresh: lasts.map(|_| Zeroizing::new(format!("refresh-{n}"))),
    }
}

#[async_trait]
impl CloudAccounts for Cloud {
    async fn sign_in_with_github(&self) -> Result<CloudSession, CloudError> {
        unimplemented!()
    }

    async fn logout(&self, _: &CloudSession) -> Result<(), CloudError> {
        Ok(())
    }

    async fn credentials(&self, _: &CloudSession) -> Result<SyncCredentials, CloudError> {
        unimplemented!()
    }

    async fn avatar(&self, _: &str) -> Result<Vec<u8>, CloudError> {
        unimplemented!()
    }

    async fn github_access(&self, _: &CloudSession) -> Result<GitHubAccess, CloudError> {
        tokio::time::sleep(std::time::Duration::from_millis(30)).await;
        Ok(access(0, self.lasts))
    }

    async fn renew_github_access(&self, _: &CloudSession, refresh: &str) -> Result<GitHubAccess, CloudError> {
        // Slow enough for two that ask at once to meet here.
        tokio::time::sleep(std::time::Duration::from_millis(30)).await;
        let answer = *self.answer.lock().unwrap();
        match answer {
            Answer::New => {
                let n = self.renewed.fetch_add(1, Ordering::SeqCst);
                assert_eq!(refresh, format!("refresh-{n}"), "each one trades once");
                Ok(access(n + 1, Some(28_800)))
            }
            Answer::Over => Err(CloudError::GitHubOver),
            Answer::Unreachable => Err(CloudError::Unreachable("no network".into())),
        }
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

/// Who is signed in to Somme. No one after `clear`.
#[derive(Default)]
struct SignedIn(Mutex<bool>);

impl SessionStore for SignedIn {
    fn load(&self) -> Option<CloudSession> {
        let gone = *self.0.lock().unwrap();
        (!gone).then(|| CloudSession { token: Zeroizing::new("session".into()), profile: CloudProfile::default() })
    }

    fn save(&self, _: &CloudSession) -> Result<(), GatewayError> {
        Ok(())
    }

    fn clear(&self) -> Result<(), GatewayError> {
        *self.0.lock().unwrap() = true;
        Ok(())
    }
}

/// The keychain. It can be locked.
#[derive(Default)]
struct Keychain {
    has: Mutex<Option<String>>,
    locked: Mutex<bool>,
}

impl SecretStore for Keychain {
    fn load(&self) -> Result<Option<Zeroizing<String>>, GatewayError> {
        if *self.locked.lock().unwrap() {
            return Err(GatewayError::Io("the keychain is locked".into()));
        }
        Ok(self.has.lock().unwrap().clone().map(Zeroizing::new))
    }

    fn save(&self, secret: &str) -> Result<(), GatewayError> {
        *self.has.lock().unwrap() = Some(secret.to_owned());
        Ok(())
    }

    fn clear(&self) -> Result<(), GatewayError> {
        *self.has.lock().unwrap() = None;
        Ok(())
    }
}

struct NoKeys;

impl KeyStore for NoKeys {
    fn load(&self) -> Option<MasterKey> {
        None
    }

    fn store(&self, _: &MasterKey) -> Result<(), CryptoError> {
        Ok(())
    }

    fn clear(&self) -> Result<(), CryptoError> {
        Ok(())
    }
}

struct NoEvents;

impl EventPublisher for NoEvents {
    fn data_changed(&self) {}
    fn sync_status(&self, _: SyncState) {}
    fn forward_stopped(&self, _: Id, _: Option<String>) {}
}

struct Setup {
    sync: SyncService,
    cloud: Arc<Cloud>,
    keychain: Arc<Keychain>,
    _dir: tempfile::TempDir,
}

/// Tokens last `lasts` seconds, or for ever.
async fn setup(lasts: Option<i64>, answer: Answer) -> Setup {
    let dir = tempfile::tempdir().unwrap();
    let cloud = Arc::new(Cloud { answer: Mutex::new(answer), lasts, renewed: AtomicUsize::new(0) });
    let keychain = Arc::new(Keychain::default());
    let gateway = TursoSync::open(DataPaths::new(dir.path()).unwrap(), Arc::new(StaticToken(String::new()))).await.unwrap();
    let repo = Arc::new(SqlRepository::new(gateway.store()));
    let vault = Arc::new(VaultService::new(repo.clone(), Arc::new(XChaChaVaultCrypto), Arc::new(NoKeys)));
    let sync = SyncService::new(gateway, cloud.clone(), Arc::new(SignedIn::default()), keychain.clone(), vault, Arc::new(NoEvents), repo);
    Setup { sync, cloud, keychain, _dir: dir }
}

async fn token(setup: &Setup) -> Option<String> {
    setup.sync.github_token().await.unwrap().map(|token| token.to_string())
}

#[tokio::test]
async fn a_token_that_lasts_is_used_as_it_is() {
    let at = setup(Some(28_800), Answer::New).await;
    assert_eq!(token(&at).await, None);
    at.sync.connect_github().await.unwrap();
    assert_eq!(token(&at).await.as_deref(), Some("token-0"));
    assert_eq!(at.cloud.renewed.load(Ordering::SeqCst), 0);
}

#[tokio::test]
async fn an_old_token_is_traded_once_however_many_ask() {
    let at = setup(Some(-5), Answer::New).await;
    at.sync.connect_github().await.unwrap();
    let (a, b, c) = tokio::join!(token(&at), token(&at), token(&at));
    assert_eq!([a, b, c].map(Option::unwrap), ["token-1"; 3]);
    assert_eq!(at.cloud.renewed.load(Ordering::SeqCst), 1);
    assert!(at.keychain.has.lock().unwrap().as_ref().unwrap().contains("refresh-1"), "the next trade is kept too");
}

#[tokio::test]
async fn with_no_network_nothing_is_thrown_away() {
    // Old in a moment: it still does.
    let at = setup(Some(60), Answer::Unreachable).await;
    at.sync.connect_github().await.unwrap();
    assert_eq!(token(&at).await.as_deref(), Some("token-0"));
    // Too old already: an error, not a sign-out.
    let at = setup(Some(-5), Answer::Unreachable).await;
    at.sync.connect_github().await.unwrap();
    assert!(at.sync.github_token().await.is_err());
    assert!(at.sync.has_github().unwrap());
    *at.cloud.answer.lock().unwrap() = Answer::New;
    assert_eq!(token(&at).await.as_deref(), Some("token-1"), "back with the network");
}

#[tokio::test]
async fn a_refused_token_is_traded_or_forgotten() {
    let at = setup(Some(28_800), Answer::New).await;
    at.sync.connect_github().await.unwrap();
    let next = at.sync.github_refused("token-0").await.unwrap();
    assert_eq!(next.unwrap().as_str(), "token-1");
    // One that was asked with the old token hears of the new one.
    let same = at.sync.github_refused("token-0").await.unwrap();
    assert_eq!(same.unwrap().as_str(), "token-1");
    assert_eq!(at.cloud.renewed.load(Ordering::SeqCst), 1);
    // GitHub is done with it: only now must the user connect again.
    *at.cloud.answer.lock().unwrap() = Answer::Over;
    assert!(at.sync.github_refused("token-1").await.unwrap().is_none());
    assert!(!at.sync.has_github().unwrap());
}

#[tokio::test]
async fn a_token_an_older_somme_saved_still_works() {
    let at = setup(None, Answer::New).await;
    at.keychain.save("gho_plain").unwrap();
    assert_eq!(token(&at).await.as_deref(), Some("gho_plain"));
    // Nothing trades for it, so the user must connect again. Should GitHub
    // take it later after all, it is still there.
    assert!(at.sync.github_refused("gho_plain").await.unwrap().is_none());
    assert_eq!(token(&at).await.as_deref(), Some("gho_plain"));
}

#[tokio::test]
async fn a_locked_keychain_is_not_signed_out() {
    let at = setup(None, Answer::New).await;
    at.sync.connect_github().await.unwrap();
    *at.keychain.locked.lock().unwrap() = true;
    assert!(at.sync.has_github().is_err());
    assert!(at.sync.github_token().await.is_err());
    *at.keychain.locked.lock().unwrap() = false;
    assert_eq!(token(&at).await.as_deref(), Some("token-0"));
}

#[tokio::test]
async fn signing_out_leaves_no_token_behind() {
    // While one is being traded.
    let at = setup(Some(-5), Answer::New).await;
    at.sync.connect_github().await.unwrap();
    let (_, out) = tokio::join!(at.sync.github_token(), at.sync.logout());
    out.unwrap();
    assert_eq!(at.cloud.renewed.load(Ordering::SeqCst), 1);
    assert_eq!(*at.keychain.has.lock().unwrap(), None);
    // While the browser is open to get the first one.
    let at = setup(None, Answer::New).await;
    let (connected, out) = tokio::join!(at.sync.connect_github(), at.sync.logout());
    out.unwrap();
    assert!(connected.is_err());
    assert_eq!(*at.keychain.has.lock().unwrap(), None);
}
