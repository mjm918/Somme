//! Holds shells and what they printed while no Somme shows them. Two
//! programs do so:
//!
//! - on the user's computer Somme itself, see `somme_infrastructure::keeper`;
//! - on a server the small program of this crate, `somme-keep`, which Somme
//!   puts there once the user said yes, see `somme_infrastructure::ssh`.

pub mod hooks;
#[cfg(unix)]
pub mod server;
pub mod tape;
pub mod wire;

use std::path::{Path, PathBuf};

/// What `somme-keep link` prints before anything else.
pub const HELLO: &[u8] = b"SOMME-KEEP 1\n";

/// Where a keeper of one version is found.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Place {
    dir: PathBuf,
    pub name: String,
}

impl Place {
    /// `data_dir` is Somme's data folder, `name` the version.
    pub fn new(data_dir: &Path, name: &str) -> Self {
        Self { dir: data_dir.join("shells"), name: name.to_owned() }
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    pub fn socket(&self) -> PathBuf {
        self.dir.join(format!("{}.sock", self.name))
    }

    pub fn lock(&self) -> PathBuf {
        self.dir.join(format!("{}.lock", self.name))
    }

    /// The keepers that may be there, of any version.
    pub fn all(&self) -> Vec<Self> {
        let mut all: Vec<Self> = std::fs::read_dir(&self.dir)
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|entry| entry.file_name().to_str()?.strip_suffix(".sock").map(|name| Self { dir: self.dir.clone(), name: name.to_owned() }))
            .collect();
        all.sort_by(|a, b| a.name.cmp(&b.name));
        all
    }

    /// Whether `name` can name a file here.
    pub fn is_name(name: &str) -> bool {
        !name.is_empty() && !name.starts_with('.') && name.bytes().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'.' | b'-' | b'+'))
    }
}
