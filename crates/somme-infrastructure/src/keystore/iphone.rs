//! The iPhone's Keychain. Nothing here goes into a backup or to another
//! device, and all of it needs the phone to be unlocked.

use security_framework::access_control::{ProtectionMode, SecAccessControl};
use security_framework::passwords::{self, AccessControlOptions, PasswordOptions};
use somme_application::ports::CryptoError;
use zeroize::Zeroizing;

use super::{Guard, SERVICE};

/// `errSecItemNotFound`.
const NOT_FOUND: i32 = -25300;

fn failed(err: impl std::fmt::Display) -> CryptoError {
    CryptoError::KeyStore(err.to_string())
}

fn place(user: &str) -> PasswordOptions {
    PasswordOptions::new_generic_password(SERVICE, user)
}

/// Asks for Face ID or Touch ID by itself when the secret was kept with
/// [`Guard::Person`]. A "no" there is an error, like any other.
pub fn read(user: &str) -> Result<Option<Zeroizing<String>>, CryptoError> {
    match passwords::generic_password(place(user)) {
        Ok(bytes) => {
            let bytes = Zeroizing::new(bytes);
            Ok(Some(Zeroizing::new(std::str::from_utf8(&bytes).map_err(failed)?.to_owned())))
        }
        Err(err) if err.code() == NOT_FOUND => Ok(None),
        Err(err) => Err(failed(err)),
    }
}

pub fn write(user: &str, secret: &str, guard: Guard) -> Result<(), CryptoError> {
    // Made new each time: changing one that wants a face asks for the face.
    delete(user)?;
    let flags = match guard {
        // Only the faces and fingers known now: with a new one added, the
        // key is gone and the master password is asked for.
        Guard::Person => AccessControlOptions::BIOMETRY_CURRENT_SET.bits(),
        Guard::Device => 0,
    };
    let access = SecAccessControl::create_with_protection(Some(ProtectionMode::AccessibleWhenUnlockedThisDeviceOnly), flags).map_err(failed)?;
    let mut options = place(user);
    options.set_access_control(access);
    passwords::set_generic_password_options(secret.as_bytes(), options).map_err(failed)
}

pub fn delete(user: &str) -> Result<(), CryptoError> {
    match passwords::delete_generic_password_options(place(user)) {
        Err(err) if err.code() != NOT_FOUND => Err(failed(err)),
        _ => Ok(()),
    }
}
