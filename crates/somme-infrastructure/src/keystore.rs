use std::sync::{Mutex, PoisonError};

use base64::Engine;
use base64::engine::general_purpose::STANDARD;
use somme_application::ports::{CryptoError, GatewayError, KeyStore, MasterKey, SecretStore};
use zeroize::Zeroizing;

#[cfg(not(any(target_os = "ios", target_os = "android")))]
#[path = "keystore/computer.rs"]
mod chain;
#[cfg(target_os = "ios")]
#[path = "keystore/iphone.rs"]
mod chain;
#[cfg(target_os = "android")]
#[path = "keystore/android.rs"]
mod chain;
#[cfg(target_os = "android")]
pub use chain::begin;

#[cfg(not(target_os = "android"))]
const SERVICE: &str = "app.somme.vault";
const MASTER_KEY_USER: &str = "master-key";
const GITHUB_TOKEN_USER: &str = "github-token";

/// Forgets everything kept for Somme. A phone keeps these when the app is
/// deleted, so one that starts anew takes them away first: they belong to
/// data that is gone.
pub fn forget_all() -> Result<(), CryptoError> {
    [MASTER_KEY_USER, GITHUB_TOKEN_USER, crate::cloud::SESSION_USER].into_iter().try_for_each(chain::delete)
}

/// Who has to be there for a secret to be read, on a phone.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Guard {
    /// The phone has to be unlocked.
    Device,
    /// The person has to show their face or finger each time.
    Person,
}

/// One secret in the system's keychain.
pub struct KeyringStore {
    user: String,
}

impl KeyringStore {
    pub fn master_key() -> Self {
        Self::new(MASTER_KEY_USER)
    }

    pub fn new(user: &str) -> Self {
        Self { user: user.to_owned() }
    }

    /// The master key opens everything, so on a phone it takes a face or a
    /// finger. The rest is needed while nobody looks, as to sync.
    fn guard(&self) -> Guard {
        if self.user == MASTER_KEY_USER { Guard::Person } else { Guard::Device }
    }

    pub fn get_secret(&self) -> Option<Zeroizing<String>> {
        self.read_secret().ok().flatten()
    }

    /// Like [`Self::get_secret`], but tells a keychain that did not answer
    /// from one that has no such secret.
    pub fn read_secret(&self) -> Result<Option<Zeroizing<String>>, CryptoError> {
        chain::read(&self.user)
    }

    pub fn set_secret(&self, secret: &str) -> Result<(), CryptoError> {
        chain::write(&self.user, secret, self.guard())
    }

    pub fn delete_secret(&self) -> Result<(), CryptoError> {
        chain::delete(&self.user)
    }
}

impl KeyStore for KeyringStore {
    fn load(&self) -> Option<MasterKey> {
        let encoded = self.get_secret()?;
        let bytes = Zeroizing::new(STANDARD.decode(encoded.as_bytes()).ok()?);
        let array: [u8; 32] = bytes.as_slice().try_into().ok()?;
        Some(MasterKey::from_bytes(array))
    }

    fn store(&self, key: &MasterKey) -> Result<(), CryptoError> {
        let encoded = Zeroizing::new(STANDARD.encode(key.as_bytes()));
        self.set_secret(&encoded)
    }

    fn clear(&self) -> Result<(), CryptoError> {
        self.delete_secret()
    }
}

/// One secret in the keychain, read once and then kept in memory, since a
/// keychain read can make the system ask the user.
pub struct KeyringSecret {
    keyring: KeyringStore,
    cached: Mutex<Option<Option<Zeroizing<String>>>>,
}

impl KeyringSecret {
    /// The GitHub token for pull requests and issues.
    pub fn github_token() -> Self {
        Self {
            keyring: KeyringStore::new(GITHUB_TOKEN_USER),
            cached: Mutex::new(None),
        }
    }

    fn cache(&self) -> std::sync::MutexGuard<'_, Option<Option<Zeroizing<String>>>> {
        self.cached.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

impl SecretStore for KeyringSecret {
    fn load(&self) -> Result<Option<Zeroizing<String>>, GatewayError> {
        let mut cache = self.cache();
        if let Some(known) = &*cache {
            return Ok(known.clone());
        }
        // Only an answer is kept: a keychain that was locked is asked again.
        let read = self.keyring.read_secret().map_err(|err| GatewayError::Io(err.to_string()))?;
        *cache = Some(read.clone());
        Ok(read)
    }

    fn save(&self, secret: &str) -> Result<(), GatewayError> {
        // Used for as long as Somme runs, also when the keychain won't take it.
        *self.cache() = Some(Some(Zeroizing::new(secret.to_owned())));
        self.keyring.set_secret(secret).map_err(|err| GatewayError::Io(err.to_string()))
    }

    fn clear(&self) -> Result<(), GatewayError> {
        self.keyring.delete_secret().map_err(|err| GatewayError::Io(err.to_string()))?;
        *self.cache() = Some(None);
        Ok(())
    }
}
