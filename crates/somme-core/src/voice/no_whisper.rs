//! See `no_listen.rs`: a phone runs no speech model.

use std::path::Path;

pub struct Engine {
    never: std::convert::Infallible,
}

impl Engine {
    pub fn load(_: &Path) -> Result<Self, String> {
        Err("There is no voice model on a phone.".to_owned())
    }

    pub fn transcribe(&self, _: &[f32], _: &str, _: &Path) -> Result<String, String> {
        match self.never {}
    }
}
