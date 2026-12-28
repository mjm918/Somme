//! Starts a program that lives on when Somme ends, and the few system calls
//! that needs. Shells that outlive Somme belong to such a program: see
//! `somme_infrastructure::keeper`.

#[cfg(unix)]
#[allow(unsafe_code)]
mod calls;

#[cfg(unix)]
mod ours;

#[cfg(unix)]
pub use calls::*;
#[cfg(unix)]
pub use ours::{is_ours, know_self};
