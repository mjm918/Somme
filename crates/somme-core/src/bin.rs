//! The system's Trash, or Recycle Bin.

use std::path::Path;

/// Moves a file or folder there, so it can be brought back.
#[cfg(not(any(target_os = "ios", target_os = "android")))]
pub fn throw_away(path: &Path) -> Result<(), String> {
    trash::delete(path).map_err(|err| err.to_string())
}

/// A phone has no Trash, and nothing there is deleted for good unasked.
#[cfg(any(target_os = "ios", target_os = "android"))]
pub fn throw_away(_: &Path) -> Result<(), String> {
    Err("a phone has no Trash".to_owned())
}
