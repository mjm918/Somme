//! Takes the small programs for servers along, when they were built: see
//! `scripts/build-keep.sh` and `src/ssh/kept.rs`. Without them this builds
//! too, and terminals on servers end with their connection.

use std::path::{Path, PathBuf};

fn main() {
    println!("cargo::rerun-if-env-changed=SOMME_KEEP_DIR");
    let out = PathBuf::from(std::env::var_os("OUT_DIR").expect("cargo names it"));
    let built = std::env::var_os("SOMME_KEEP_DIR").map_or_else(|| Path::new(env!("CARGO_MANIFEST_DIR")).join("../../target/keep-linux"), PathBuf::from);
    for arch in ["x86_64", "aarch64"] {
        let program = built.join(arch);
        println!("cargo::rerun-if-changed={}", program.display());
        std::fs::write(out.join(format!("keep-{arch}")), std::fs::read(&program).unwrap_or_default()).expect("cargo's own folder can be written");
    }
}
