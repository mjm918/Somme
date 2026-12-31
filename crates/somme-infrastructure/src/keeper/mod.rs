//! Keeps this computer's shells going while Somme is away.
//!
//! A shell started by Somme itself ends when Somme does: after an update, a
//! crash or a force quit, everything that ran in its terminals is gone. So
//! the shells belong to a small program of their own, the keeper, started
//! by Somme from its own file with `--keep-shells`. It holds on to each
//! shell and to what it printed. The next Somme finds them, draws their
//! screens again and goes on where the last one was.
//!
//! - A keeper is of one version of Somme. After an update the old one keeps
//!   the shells it has, new shells go to a new one, and the old one ends
//!   with its last shell.
//! - Quitting Somme ends its shells, as ever (see [`KeptPtyGateway::end_all`]).
//! - A shell with administrator rights is never kept: root's shell must not
//!   run on with no window that shows it.
//! - What is typed goes through, and is not kept. What is printed is kept in
//!   memory only, never in a file.

mod client;
mod start;
#[cfg(test)]
mod tests;

use std::path::Path;

use somme_application::ports::{PtyGateway as _, ShellOptions};
use somme_keep::server::{self, Rules};

use crate::pty::NativePtyGateway;

pub use client::KeptPtyGateway;
pub use somme_keep::Place;
pub use start::How;

/// The first argument that makes Somme run as a keeper.
pub const KEEP_ARG: &str = "--keep-shells";

fn keep(place: &Place) -> std::io::Result<()> {
    let start: server::Start = Box::new(|ask, sink| {
        let options = ShellOptions { dir: ask.dir.as_deref().map(Path::new), marks: ask.marks.as_deref(), ..ShellOptions::default() };
        NativePtyGateway.spawn(ask.size.into(), options, sink)
    });
    server::run(place, start, Rules::HERE)
}

/// `Somme --keep-shells <version>`. Gives the exit code.
pub fn run(data_dir: &Path, name: &str) -> i32 {
    if !Place::is_name(name) {
        return 2;
    }
    match keep(&Place::new(data_dir, name)) {
        Ok(()) => 0,
        Err(err) => {
            tracing::error!(%err, "cannot keep shells");
            1
        }
    }
}
