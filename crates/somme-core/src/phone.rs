//! What is different when Somme runs on a phone.
//!
//! A phone shows terminals that run elsewhere: on the user's computers and
//! on servers. It has no shell of its own, no agents, no automations and no
//! voice typing, it is updated by its store, and nothing connects to it.

/// Somme runs on a phone.
pub const PHONE: bool = cfg!(any(target_os = "ios", target_os = "android"));

/// Android hands over the app before anything else runs: the keys and the
/// certificates need it, and so does the way to the user's computers.
#[cfg(target_os = "android")]
pub use {iroh::dns::install_android_jni_context as give_app_to_network, somme_infrastructure::keystore::begin as give_app_to_keys};

/// Files stay on the server. On a phone they can be made, opened, changed,
/// renamed and deleted there, and never copied to the phone or from it.
/// Everything that copies files asks here first.
pub fn may_copy_files() -> Result<(), &'static str> {
    copying(PHONE)
}

fn copying(phone: bool) -> Result<(), &'static str> {
    if phone { Err("Somme doesn't copy files to or from a phone.") } else { Ok(()) }
}

#[cfg(test)]
mod tests {
    #[test]
    fn only_a_phone_refuses_to_copy_files() {
        assert!(super::copying(true).is_err());
        assert!(super::copying(false).is_ok());
    }
}
