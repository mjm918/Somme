//! Shells with administrator rights: root's through `sudo` on a Mac, on
//! Linux and on servers, an elevated one on Windows. The system asks for the
//! rights itself, so Somme never sees a password, and a session keeps
//! nothing typed into such a shell (see `State::admin`).

use std::path::PathBuf;

pub use somme_elevate::HELPER_ARG;
use somme_infrastructure::pty;

/// `Somme --admin-shell <pipe>`, which Windows starts with administrator
/// rights after it asked the user. Gives the exit code.
pub fn run_helper(args: &[String]) -> i32 {
    pty::run_admin_helper(args)
}

/// For tests: shells with administrator rights start through `program`
/// and not the system's `sudo`.
pub fn use_test_sudo(program: Option<PathBuf>) {
    pty::use_test_sudo(program);
}
