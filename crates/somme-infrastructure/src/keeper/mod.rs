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
mod server;
mod start;
mod tape;
#[cfg(test)]
mod tests;
mod wire;

use std::path::{Path, PathBuf};

pub use client::KeptPtyGateway;
pub use start::How;

/// The first argument that makes Somme run as a keeper.
pub const KEEP_ARG: &str = "--keep-shells";

/// Where a keeper of one version is found.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Place {
    dir: PathBuf,
    name: String,
}

impl Place {
    /// `data_dir` is Somme's data folder, `name` the version.
    pub fn new(data_dir: &Path, name: &str) -> Self {
        Self { dir: data_dir.join("shells"), name: name.to_owned() }
    }

    fn dir(&self) -> &Path {
        &self.dir
    }

    fn socket(&self) -> PathBuf {
        self.dir.join(format!("{}.sock", self.name))
    }

    fn lock(&self) -> PathBuf {
        self.dir.join(format!("{}.lock", self.name))
    }

    /// The keepers that may be there, of any version.
    fn all(&self) -> Vec<Self> {
        let mut all: Vec<Self> = std::fs::read_dir(&self.dir)
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|entry| entry.file_name().to_str()?.strip_suffix(".sock").map(|name| Self { dir: self.dir.clone(), name: name.to_owned() }))
            .collect();
        all.sort_by(|a, b| a.name.cmp(&b.name));
        all
    }
}

/// `Somme --keep-shells <version>`. Gives the exit code.
pub fn run(data_dir: &Path, name: &str) -> i32 {
    if name.is_empty() || !name.bytes().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'.' | b'-' | b'+')) {
        return 2;
    }
    match server::run(&Place::new(data_dir, name)) {
        Ok(()) => 0,
        Err(err) => {
            tracing::error!(%err, "cannot keep shells");
            1
        }
    }
}
