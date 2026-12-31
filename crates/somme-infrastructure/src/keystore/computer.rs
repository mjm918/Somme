//! The keychain of a computer: Keychain on a Mac, Credential Manager on
//! Windows, Secret Service on Linux.

use keyring::Entry;
use somme_application::ports::CryptoError;
use zeroize::Zeroizing;

use super::{Guard, SERVICE};

fn entry(user: &str) -> Result<Entry, CryptoError> {
    Entry::new(SERVICE, user).map_err(|e| CryptoError::KeyStore(e.to_string()))
}

pub fn read(user: &str) -> Result<Option<Zeroizing<String>>, CryptoError> {
    match entry(user)?.get_password() {
        Ok(secret) => Ok(Some(Zeroizing::new(secret))),
        Err(keyring::Error::NoEntry) => Ok(None),
        Err(e) => Err(CryptoError::KeyStore(e.to_string())),
    }
}

/// The system decides itself when to ask the person, so `Guard` says nothing
/// here.
pub fn write(user: &str, secret: &str, _: Guard) -> Result<(), CryptoError> {
    entry(user)?.set_password(secret).map_err(|e| CryptoError::KeyStore(e.to_string()))
}

pub fn delete(user: &str) -> Result<(), CryptoError> {
    match entry(user)?.delete_credential() {
        Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
        Err(e) => Err(CryptoError::KeyStore(e.to_string())),
    }
}
