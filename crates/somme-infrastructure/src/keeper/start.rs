//! Starts a keeper, so that it lives on when Somme ends.

use std::io;
use std::path::{Path, PathBuf};

use super::KEEP_ARG;

/// What to start a keeper from.
#[derive(Clone, Debug)]
pub enum How {
    /// Somme's own program, with this version, and the data folder when it is
    /// not the usual one.
    Program { program: PathBuf, test_dir: Option<PathBuf> },
    /// On a thread of this program. For tests.
    Thread,
}

/// The app a keeper runs from: a copy beside the shells, as an update takes
/// the real one away. macOS checks a running program against its file when
/// it asks for Documents or Desktop; with the file gone, shells still open
/// would lose them. On the Mac's disk a copy takes no room until the app
/// changes, and is made in a moment. A program that is no app runs as it is.
///
/// Where no such copy can be made, as with the app on another disk, no keeper
/// starts: after an update the next Somme would not know it as its own.
#[cfg(target_os = "macos")]
fn stay_put(program: &Path, dir: &Path, name: &str) -> io::Result<PathBuf> {
    // …/Somme.app/Contents/MacOS/Somme
    let bundle = program.ancestors().nth(3).filter(|at| at.extension().is_some_and(|kind| kind == "app"));
    let Some((bundle, inside)) = bundle.and_then(|bundle| Some((bundle, program.strip_prefix(bundle).ok()?))) else {
        return Ok(program.to_path_buf());
    };
    // Not called .app, so the Mac doesn't list it as one more app.
    let copy = dir.join(format!("{name}.copy"));
    let made = copy.join(inside);
    if same(program, &made) {
        return Ok(made);
    }
    let _ = std::fs::remove_dir_all(&copy);
    somme_apart::clone_folder(bundle, &copy).inspect_err(|_| {
        let _ = std::fs::remove_dir_all(&copy);
    })?;
    Ok(made)
}

/// The copy is of this very app: a copy keeps the time of its file.
#[cfg(target_os = "macos")]
fn same(program: &Path, copy: &Path) -> bool {
    let stamp = |path: &Path| std::fs::metadata(path).ok().and_then(|meta| Some((meta.len(), meta.modified().ok()?)));
    stamp(copy).is_some_and(|made| Some(made) == stamp(program))
}

#[cfg(not(target_os = "macos"))]
fn stay_put(program: &Path, _: &Path, _: &str) -> io::Result<PathBuf> {
    Ok(program.to_path_buf())
}

/// Takes away copies no keeper runs from any more.
pub fn clean(dir: &Path, current: &str) {
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let file = entry.file_name();
        let Some(name) = file.to_str().and_then(|file| file.strip_suffix(".copy")) else { continue };
        if name == current {
            continue;
        }
        let lock = dir.join(format!("{name}.lock"));
        // Held while it goes, so no keeper of that name starts from it.
        if let Ok(Some(_held)) = somme_apart::hold(&lock) {
            let _ = std::fs::remove_dir_all(entry.path());
            let _ = std::fs::remove_file(dir.join(format!("{name}.sock")));
            let _ = std::fs::remove_file(&lock);
        }
    }
}

/// Starts `program --keep-shells name`, on its own.
pub fn start(program: &Path, test_dir: Option<&Path>, dir: &Path, name: &str) -> io::Result<()> {
    let program = stay_put(program, dir, name)?;
    let mut vars: Vec<(std::ffi::OsString, std::ffi::OsString)> = std::env::vars_os().collect();
    if let Some(test_dir) = test_dir {
        vars.retain(|(name, _)| name != "SOMME_DATA_DIR");
        vars.push(("SOMME_DATA_DIR".into(), test_dir.into()));
    }
    somme_apart::start(&program, &[KEEP_ARG, name], &vars)
}
