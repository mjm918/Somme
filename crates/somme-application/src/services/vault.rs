use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, RwLock};

use somme_domain::{Sealed, VaultMeta, VaultRepository, now};
use zeroize::Zeroizing;

use crate::dto::VaultStatus;
use crate::error::{AppError, AppResult};
use crate::ports::{KeyStore, MasterKey, VaultCrypto};
use somme_domain::DomainError;

const CHECK_PLAINTEXT: &str = "somme-vault-check-v1";
const MIN_PASSWORD_LEN: usize = 8;

pub struct VaultService {
    repo: Arc<dyn VaultRepository>,
    crypto: Arc<dyn VaultCrypto>,
    keystore: Arc<dyn KeyStore>,
    key: RwLock<Option<MasterKey>>,
    auto_unlock_tried: AtomicBool,
}

impl VaultService {
    pub fn new(
        repo: Arc<dyn VaultRepository>,
        crypto: Arc<dyn VaultCrypto>,
        keystore: Arc<dyn KeyStore>,
    ) -> Self {
        Self {
            repo,
            crypto,
            keystore,
            key: RwLock::new(None),
            auto_unlock_tried: AtomicBool::new(false),
        }
    }

    pub async fn status(&self) -> AppResult<VaultStatus> {
        if !self.auto_unlock_tried.swap(true, Ordering::SeqCst) {
            self.auto_unlock().await?;
        }
        Ok(VaultStatus {
            initialized: self.repo.load().await?.is_some(),
            unlocked: self.is_unlocked(),
        })
    }

    pub fn is_unlocked(&self) -> bool {
        self.key.read().map(|k| k.is_some()).unwrap_or(false)
    }

    pub async fn setup(&self, password: &str, remember: bool) -> AppResult<VaultStatus> {
        // The screen can think no vault is set yet when it read too early,
        // as while sync was still bringing the account in. Then the password
        // already set simply opens it, and any other one is turned away.
        if let Some(meta) = self.repo.load().await? {
            return self.open_existing(&meta, password, remember).await;
        }
        if password.chars().count() < MIN_PASSWORD_LEN {
            return Err(DomainError::Invalid(format!(
                "master password must have at least {MIN_PASSWORD_LEN} characters"
            ))
            .into());
        }
        let salt = self.crypto.new_salt();
        let key = self.crypto.derive_key(password, &salt)?;
        let check = self.crypto.seal(&key, CHECK_PLAINTEXT)?;
        let made = self
            .repo
            .create(&VaultMeta {
                salt,
                check,
                created_at: now(),
            })
            .await?;
        if !made {
            // A vault was there after all, even if it did not read. It stays.
            let meta = self.repo.load().await?.ok_or(AppError::VaultAlreadyInitialized)?;
            return self.open_existing(&meta, password, remember).await;
        }
        self.activate(key, remember)?;
        self.status().await
    }

    /// Make vault found one already set: its own password opens it, any
    /// other is turned away. It is never replaced.
    async fn open_existing(&self, meta: &VaultMeta, password: &str, remember: bool) -> AppResult<VaultStatus> {
        let key = self.crypto.derive_key(password, &meta.salt)?;
        if !self.opens_check(&key, meta) {
            return Err(AppError::VaultAlreadyInitialized);
        }
        self.activate(key, remember)?;
        self.status().await
    }

    pub async fn unlock(&self, password: &str, remember: bool) -> AppResult<VaultStatus> {
        let meta = self.repo.load().await?.ok_or(AppError::VaultNotInitialized)?;
        let key = self.crypto.derive_key(password, &meta.salt)?;
        if !self.opens_check(&key, &meta) {
            return Err(AppError::WrongPassword);
        }
        self.activate(key, remember)?;
        self.status().await
    }

    async fn auto_unlock(&self) -> AppResult<()> {
        if self.is_unlocked() {
            return Ok(());
        }
        let Some(meta) = self.repo.load().await? else {
            return Ok(());
        };
        if let Some(key) = self.keystore.load() {
            if self.opens_check(&key, &meta) {
                self.set_key(Some(key));
            } else {
                self.keystore.clear()?;
            }
        }
        Ok(())
    }

    pub async fn lock(&self) -> AppResult<VaultStatus> {
        self.auto_unlock_tried.store(true, Ordering::SeqCst);
        self.set_key(None);
        self.keystore.clear()?;
        self.status().await
    }

    /// Forgets the open key, and leaves the one the system keeps: the next
    /// [`Self::status`] asks for that again. For a phone that was put away.
    pub async fn rest(&self) -> AppResult<VaultStatus> {
        self.set_key(None);
        let initialized = self.repo.load().await?.is_some();
        self.auto_unlock_tried.store(false, Ordering::SeqCst);
        Ok(VaultStatus { initialized, unlocked: false })
    }

    pub async fn revalidate(&self) -> AppResult<VaultStatus> {
        let still_valid = match (self.repo.load().await?, self.current_key()) {
            (Some(meta), Some(key)) => self.opens_check(&key, &meta),
            _ => false,
        };
        if !still_valid {
            self.set_key(None);
            self.keystore.clear()?;
        }
        self.status().await
    }

    pub fn seal(&self, plaintext: &str) -> AppResult<Sealed> {
        let key = self.current_key().ok_or(AppError::VaultLocked)?;
        Ok(self.crypto.seal(&key, plaintext)?)
    }

    pub fn open(&self, sealed: &Sealed) -> AppResult<Zeroizing<String>> {
        let key = self.current_key().ok_or(AppError::VaultLocked)?;
        Ok(self.crypto.open(&key, sealed)?)
    }

    pub(crate) fn key(&self) -> Option<MasterKey> {
        self.current_key()
    }

    pub(crate) fn opens(&self, key: &MasterKey, meta: &VaultMeta) -> bool {
        self.opens_check(key, meta)
    }

    pub(crate) fn key_for(&self, meta: &VaultMeta, password: &str) -> Option<MasterKey> {
        let key = self.crypto.derive_key(password, &meta.salt).ok()?;
        self.opens_check(&key, meta).then_some(key)
    }

    pub(crate) fn reseal(&self, from: &MasterKey, sealed: &Sealed) -> AppResult<Sealed> {
        let plain = self.crypto.open(from, sealed)?;
        self.seal(&plain)
    }

    fn opens_check(&self, key: &MasterKey, meta: &VaultMeta) -> bool {
        self.crypto
            .open(key, &meta.check)
            .map(|plain| plain.as_str() == CHECK_PLAINTEXT)
            .unwrap_or(false)
    }

    fn activate(&self, key: MasterKey, remember: bool) -> AppResult<()> {
        if remember {
            self.keystore.store(&key)?;
        } else {
            self.keystore.clear()?;
        }
        self.set_key(Some(key));
        Ok(())
    }

    fn current_key(&self) -> Option<MasterKey> {
        self.key.read().ok().and_then(|k| k.clone())
    }

    fn set_key(&self, key: Option<MasterKey>) {
        if let Ok(mut slot) = self.key.write() {
            *slot = key;
        }
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Mutex;

    use async_trait::async_trait;
    use somme_domain::RepositoryError;

    use super::*;
    use crate::ports::CryptoError;

    /// A saved vault. `hidden` makes it read as missing, as the wrong
    /// reading the app once got.
    #[derive(Default)]
    struct MemoryVault(Mutex<Option<VaultMeta>>, AtomicBool);

    impl MemoryVault {
        fn hide(&self, hidden: bool) {
            self.1.store(hidden, Ordering::SeqCst);
        }

        fn saved(&self) -> Option<VaultMeta> {
            self.0.lock().unwrap().clone()
        }
    }

    #[async_trait]
    impl VaultRepository for MemoryVault {
        async fn load(&self) -> Result<Option<VaultMeta>, RepositoryError> {
            if self.1.load(Ordering::SeqCst) {
                return Ok(None);
            }
            Ok(self.saved())
        }

        async fn create(&self, meta: &VaultMeta) -> Result<bool, RepositoryError> {
            let mut saved = self.0.lock().unwrap();
            if saved.is_some() {
                return Ok(false);
            }
            *saved = Some(meta.clone());
            Ok(true)
        }
    }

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

    struct TagCrypto;

    impl VaultCrypto for TagCrypto {
        fn new_salt(&self) -> String {
            "salt".into()
        }

        fn derive_key(&self, password: &str, salt: &str) -> Result<MasterKey, CryptoError> {
            let mut bytes = [0u8; 32];
            for (i, b) in password.bytes().chain(salt.bytes()).enumerate() {
                bytes[i % 32] ^= b;
            }
            Ok(MasterKey::from_bytes(bytes))
        }

        fn seal(&self, key: &MasterKey, plaintext: &str) -> Result<Sealed, CryptoError> {
            Ok(Sealed::new(format!("{:?}|{plaintext}", key.as_bytes())))
        }

        fn open(&self, key: &MasterKey, sealed: &Sealed) -> Result<Zeroizing<String>, CryptoError> {
            let (tag, plain) = sealed.as_str().split_once('|').ok_or(CryptoError::Decrypt)?;
            if tag == format!("{:?}", key.as_bytes()) {
                Ok(Zeroizing::new(plain.to_owned()))
            } else {
                Err(CryptoError::Decrypt)
            }
        }
    }

    fn service(repo: Arc<MemoryVault>, keys: Arc<MemoryKeys>) -> VaultService {
        VaultService::new(repo, Arc::new(TagCrypto), keys)
    }

    #[tokio::test]
    async fn setup_unlock_lock_cycle() {
        let repo = Arc::new(MemoryVault::default());
        let keys = Arc::new(MemoryKeys::default());
        let vault = service(repo.clone(), keys.clone());
        let status = vault.status().await.unwrap();
        assert!(!status.initialized && !status.unlocked);
        assert!(vault.setup("short", false).await.is_err());
        assert!(vault.setup("long password", false).await.unwrap().unlocked);
        assert!(matches!(vault.setup("other password", false).await, Err(AppError::VaultAlreadyInitialized)));
        let sealed = vault.seal("secret").unwrap();
        assert_eq!(vault.open(&sealed).unwrap().as_str(), "secret");
        assert!(!vault.lock().await.unwrap().unlocked);
        assert!(matches!(vault.seal("x"), Err(AppError::VaultLocked)));
        assert!(matches!(vault.unlock("wrong password", false).await, Err(AppError::WrongPassword)));
        assert!(vault.unlock("long password", false).await.unwrap().unlocked);
        assert!(keys.load().is_none());
    }

    #[tokio::test]
    async fn remembered_key_unlocks_on_first_status() {
        let repo = Arc::new(MemoryVault::default());
        let keys = Arc::new(MemoryKeys::default());
        service(repo.clone(), keys.clone())
            .setup("long password", true)
            .await
            .unwrap();
        assert!(keys.load().is_some());
        let restarted = service(repo, keys);
        assert!(restarted.status().await.unwrap().unlocked);
    }

    #[tokio::test]
    async fn a_vault_at_rest_opens_with_the_kept_key_only() {
        let repo = Arc::new(MemoryVault::default());
        let keys = Arc::new(MemoryKeys::default());
        let vault = service(repo.clone(), keys.clone());
        vault.setup("long password", true).await.unwrap();
        let status = vault.rest().await.unwrap();
        assert!(status.initialized && !status.unlocked && !vault.is_unlocked());
        assert!(matches!(vault.seal("x"), Err(AppError::VaultLocked)));
        assert!(vault.status().await.unwrap().unlocked, "the kept key opens it");

        // With no key kept, only the master password does.
        vault.unlock("long password", false).await.unwrap();
        vault.rest().await.unwrap();
        assert!(!vault.status().await.unwrap().unlocked);
        assert!(vault.unlock("long password", false).await.unwrap().unlocked);
    }

    /// The screen read "no vault yet" before sync brought the account's
    /// vault in, so the user typed their password to make one.
    #[tokio::test]
    async fn making_a_vault_that_came_in_meanwhile_opens_it() {
        let repo = Arc::new(MemoryVault::default());
        let keys = Arc::new(MemoryKeys::default());
        let vault = service(repo.clone(), keys.clone());
        assert!(!vault.status().await.unwrap().initialized);
        // Sync brings in the vault another computer made.
        let other = service(Arc::new(MemoryVault::default()), Arc::new(MemoryKeys::default()));
        other.setup("long password", false).await.unwrap();
        let sealed = other.seal("secret").unwrap();
        let meta = other.repo.load().await.unwrap().unwrap();
        assert!(repo.create(&meta).await.unwrap());

        assert!(matches!(vault.setup("other password", false).await, Err(AppError::VaultAlreadyInitialized)));
        assert_eq!(repo.load().await.unwrap().unwrap().check.as_str(), meta.check.as_str(), "the vault is not replaced");
        let status = vault.setup("long password", true).await.unwrap();
        assert!(status.initialized && status.unlocked);
        assert_eq!(vault.open(&sealed).unwrap().as_str(), "secret");
        assert!(keys.load().is_some(), "Keep unlocked is kept");
    }

    /// The worst case: the vault does not read at all, at every look, and
    /// the user makes a new one. Theirs must stay, or nothing saved opens.
    #[tokio::test]
    async fn a_vault_that_does_not_read_is_never_replaced() {
        let repo = Arc::new(MemoryVault::default());
        let keys = Arc::new(MemoryKeys::default());
        let vault = service(repo.clone(), keys.clone());
        vault.setup("long password", false).await.unwrap();
        let sealed = vault.seal("secret").unwrap();
        let theirs = repo.saved().unwrap();
        vault.lock().await.unwrap();

        repo.hide(true);
        assert!(matches!(vault.setup("other password", false).await, Err(AppError::VaultAlreadyInitialized)));
        assert!(matches!(vault.setup("long password", false).await, Err(AppError::VaultAlreadyInitialized)));
        assert!(!vault.is_unlocked());
        assert_eq!(repo.saved().unwrap().check.as_str(), theirs.check.as_str());
        assert_eq!(repo.saved().unwrap().salt, theirs.salt);

        // Once it reads again, their own password opens what was saved.
        repo.hide(false);
        vault.unlock("long password", false).await.unwrap();
        assert_eq!(vault.open(&sealed).unwrap().as_str(), "secret");
    }
}
