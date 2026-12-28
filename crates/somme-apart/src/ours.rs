//! Who is at the other end of a link between two parts of Somme.

use std::os::unix::net::UnixStream;

/// Whether this user runs the program at the other end, and it is Somme.
///
/// Both ends ask. A shell that is kept holds secrets the user loaded, and may
/// read what the user let Somme read, so no other program may take it over;
/// and what is typed must not go to one that only poses as the keeper.
///
/// On the Mac Apple's signature tells. A build that has none, as in
/// development, can't ask it of others: there the user alone counts, as it
/// does on Linux.
pub fn is_ours(link: &UnixStream) -> bool {
    crate::peer(link) == Some(crate::user()) && signed(link)
}

/// Finds out whether this program is a released Somme. Call it early: once
/// its files are replaced, as by an update, macOS can't tell any more.
pub fn know_self() {
    #[cfg(target_os = "macos")]
    mac::is_release();
}

#[cfg(not(target_os = "macos"))]
fn signed(_: &UnixStream) -> bool {
    true
}

#[cfg(target_os = "macos")]
use mac::signed;

#[cfg(target_os = "macos")]
mod mac {
    use std::os::unix::net::UnixStream;
    use std::sync::LazyLock;

    use core_foundation::base::TCFType as _;
    use core_foundation::data::CFData;
    use security_framework::os::macos::code_signing::{Flags, GuestAttributes, SecCode, SecRequirement};

    /// Somme as it is released: signed by its maker, with an Apple certificate
    /// for apps outside the App Store.
    const RELEASED: &str = r#"identifier "app.somme.desktop" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "A72MDND9PT""#;

    /// What macOS says of a program with no signature, and of one that is
    /// signed by someone else or by no one in particular.
    const UNSIGNED: i32 = -67062;
    const NOT_AS_ASKED: i32 = -67050;

    /// Only those two make this program a build from development. Any other
    /// trouble does not: then it asks for a signature, and gets none.
    static RELEASE: LazyLock<bool> = LazyLock::new(|| {
        let checked = RELEASED
            .parse::<SecRequirement>()
            .and_then(|released| SecCode::for_self(Flags::NONE)?.check_validity(Flags::NONE, &released));
        !checked.is_err_and(|err| matches!(err.code(), UNSIGNED | NOT_AS_ASKED))
    });

    pub fn is_release() -> bool {
        *RELEASE
    }

    pub fn signed(link: &UnixStream) -> bool {
        !is_release() || meets(link, RELEASED)
    }

    /// Whether the program at the other end is signed as `requirement` says.
    pub fn meets(link: &UnixStream, requirement: &str) -> bool {
        let Ok(requirement) = requirement.parse::<SecRequirement>() else { return false };
        let Some(token) = crate::calls::peer_token(link) else { return false };
        let token = CFData::from_buffer(&token);
        let mut who = GuestAttributes::new();
        who.set_audit_token(token.as_concrete_TypeRef());
        SecCode::copy_guest_with_attribues(None, &who, Flags::NONE).is_ok_and(|code| code.check_validity(Flags::NONE, &requirement).is_ok())
    }

    #[cfg(test)]
    mod tests {
        use std::os::unix::net::UnixListener;
        use std::process::{Command, Stdio};

        use super::*;

        #[test]
        fn what_is_asked_of_others_can_be_read() {
            RELEASED.parse::<SecRequirement>().unwrap();
        }

        #[test]
        fn another_program_is_known_by_its_signature() {
            let dir = tempfile::tempdir_in("/tmp").unwrap();
            let listener = UnixListener::bind(dir.path().join("sock")).unwrap();
            // Apple signed this one.
            let mut other = Command::new("/usr/bin/nc").arg("-U").arg(dir.path().join("sock")).stdin(Stdio::piped()).spawn().unwrap();
            let (link, _) = listener.accept().unwrap();
            assert!(meets(&link, r#"anchor apple and identifier "com.apple.nc""#));
            assert!(!meets(&link, r#"anchor apple and identifier "com.apple.ls""#));
            assert!(!meets(&link, RELEASED), "it does not pass for Somme");
            // A test is no released Somme, so it asks for the user alone.
            assert!(crate::is_ours(&link));
            assert!(!crate::hung_up(&link));
            other.kill().unwrap();
            other.wait().unwrap();
            assert!(crate::hung_up(&link));
        }
    }
}
