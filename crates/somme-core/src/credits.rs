//! The open source work Somme is built from, for Settings › Credits. The
//! list is `credits.json`, made from `cargo metadata` and from the app's
//! Dart packages; a test fails when it no longer matches `Cargo.lock` and
//! `pubspec.lock`.

use std::sync::LazyLock;

use serde::{Deserialize, Serialize};

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Credits {
    /// Rust crates that ship in the app.
    libraries: Vec<Library>,
    /// Dart packages that ship in the app.
    packages: Vec<Library>,
    /// What only builds or tests the app, or comes with features it leaves
    /// off, as `name version`, so the test can tell a new library from one
    /// that never ships.
    not_shipped: Vec<String>,
    /// The same, for Dart packages.
    packages_not_shipped: Vec<String>,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Library {
    pub name: String,
    pub versions: Vec<String>,
    pub license: Option<String>,
    pub link: String,
}

/// Fonts, icons, logos, speech models and code taken in, which are not
/// libraries from crates.io or pub.dev: name, license, link.
pub const ARTWORK: &[(&str, &str, &str)] = &[
    ("Flutter and Dart, by Google", "BSD-3-Clause", "https://flutter.dev"),
    ("JetBrains Mono font", "OFL-1.1", "https://github.com/JetBrains/JetBrainsMono"),
    ("Lucide icons", "ISC", "https://lucide.dev"),
    ("Phosphor icons", "MIT", "https://phosphoricons.com"),
    ("Fluent Emoji, by Microsoft, for stickers", "MIT", "https://github.com/microsoft/fluentui-emoji"),
    ("Noto Animated Emoji, by Google, for moving stickers, made smaller", "CC-BY-4.0", "https://googlefonts.github.io/noto-emoji-animation"),
    ("Simple Icons, for system logos", "CC0-1.0", "https://simpleicons.org"),
    ("Whisper speech model, by OpenAI", "MIT", "https://github.com/openai/whisper"),
    ("Silero VAD, which finds speech", "MIT", "https://github.com/snakers4/silero-vad"),
    ("apply-patch from OpenAI Codex, changed for the Agent's file edits", "Apache-2.0", "https://github.com/openai/codex"),
];

static CREDITS: LazyLock<Credits> = LazyLock::new(|| serde_json::from_str(include_str!("../credits.json")).expect("credits.json is valid"));

/// The Rust crates that ship in the app, by name.
pub fn libraries() -> &'static [Library] {
    &CREDITS.libraries
}

/// The Dart packages that ship in the app, by name.
pub fn packages() -> &'static [Library] {
    &CREDITS.packages
}

#[cfg(test)]
mod tests {
    use std::collections::{BTreeMap, BTreeSet};
    use std::path::{Path, PathBuf};
    use std::process::Command;

    use serde_json::Value;

    use super::*;

    /// The crate that is built into the app.
    const ROOT: &str = "rust_lib_somme";
    const HINT: &str = "run `cargo test -p somme-core write_credits -- --ignored`";

    fn workspace() -> &'static Path {
        Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/../.."))
    }

    /// The Flutter app.
    fn app() -> PathBuf {
        workspace().join("app")
    }

    /// Package ids reachable from the app through dependencies of `kinds`
    /// (None is a normal dependency).
    fn reachable(meta: &Value, root: &str, kinds: &[Option<&str>]) -> BTreeSet<String> {
        let nodes: BTreeMap<&str, &Value> =
            meta["resolve"]["nodes"].as_array().unwrap().iter().map(|node| (node["id"].as_str().unwrap(), node)).collect();
        let mut seen = BTreeSet::new();
        let mut stack = vec![root.to_owned()];
        while let Some(id) = stack.pop() {
            if !seen.insert(id.clone()) {
                continue;
            }
            for dep in nodes[id.as_str()]["deps"].as_array().unwrap() {
                let wanted = dep["dep_kinds"].as_array().unwrap().iter().any(|kind| kinds.contains(&kind["kind"].as_str()));
                if wanted {
                    stack.push(dep["pkg"].as_str().unwrap().to_owned());
                }
            }
        }
        seen
    }

    fn metadata(all_features: bool) -> Value {
        let cargo = std::env::var("CARGO").unwrap_or_else(|_| "cargo".to_owned());
        let mut command = Command::new(cargo);
        // Nothing is fetched: what the lock file names is on this computer.
        command.args(["metadata", "--format-version", "1", "--locked", "--offline", "--manifest-path"]);
        command.arg(workspace().join("Cargo.toml"));
        if all_features {
            command.arg("--all-features");
        }
        let out = command.output().unwrap();
        assert!(out.status.success(), "cargo metadata failed: {}", String::from_utf8_lossy(&out.stderr));
        serde_json::from_slice(&out.stdout).unwrap()
    }

    /// The Rust crates: those that ship, and `name version` of the rest.
    fn crates() -> (Vec<Library>, Vec<String>) {
        let meta = metadata(false);
        // Cargo.lock holds what every feature could pull in.
        let every_feature = metadata(true);
        let packages: BTreeMap<&str, &Value> =
            every_feature["packages"].as_array().unwrap().iter().map(|package| (package["id"].as_str().unwrap(), package)).collect();
        let root = packages.values().find(|package| package["name"] == ROOT).unwrap()["id"].as_str().unwrap();
        // Our own crates have no source; copies in vendor/ are still others' work.
        let from_registry = |ids: BTreeSet<String>| -> Vec<&Value> {
            ids.iter()
                .map(|id| packages[id.as_str()])
                .filter(|package| !package["source"].is_null() || vendored(package["name"].as_str().unwrap()))
                .collect()
        };
        let shipped = reachable(&meta, root, &[None]);
        let everything = reachable(&every_feature, root, &[None, Some("build"), Some("dev")]);
        let not_shipped = everything.difference(&shipped).cloned().collect();

        let mut libraries: BTreeMap<String, Library> = BTreeMap::new();
        let mut shipped = from_registry(shipped);
        shipped.sort_by_key(|package| {
            let version = package["version"].as_str().unwrap();
            let numbers: Vec<u64> = version.split(['.', '-', '+']).map(|part| part.parse().unwrap_or(0)).collect();
            (package["name"].as_str().unwrap().to_lowercase(), numbers)
        });
        for package in shipped {
            let text = |key: &str| package[key].as_str().filter(|text| !text.is_empty()).map(str::to_owned);
            let name = text("name").unwrap();
            let link = text("repository").or_else(|| text("homepage")).unwrap_or_else(|| format!("https://crates.io/crates/{name}"));
            let library = libraries.entry(name.to_lowercase()).or_insert_with(|| Library {
                name: name.clone(),
                versions: Vec::new(),
                license: None,
                link: String::new(),
            });
            library.versions.push(text("version").unwrap());
            // The newest version's details win.
            library.license = text("license").or(library.license.take());
            library.link = link;
        }
        let mut not_shipped: Vec<String> = from_registry(not_shipped)
            .iter()
            .map(|package| format!("{} {}", package["name"].as_str().unwrap(), package["version"].as_str().unwrap()))
            .collect();
        not_shipped.sort();
        (libraries.into_values().collect(), not_shipped)
    }

    /// Whether a crate is someone else's, copied into vendor/ to change it.
    fn vendored(name: &str) -> bool {
        workspace().join("vendor").join(name).is_dir()
    }

    /// Every `name version` from crates.io, or copied from it into vendor/,
    /// that `Cargo.lock` reaches from the app.
    fn locked() -> BTreeSet<String> {
        let lock = std::fs::read_to_string(workspace().join("Cargo.lock")).unwrap();
        struct Locked {
            name: String,
            version: String,
            registry: bool,
            deps: Vec<String>,
        }
        let mut packages: Vec<Locked> = Vec::new();
        let mut in_deps = false;
        for line in lock.lines() {
            let unquote = |text: &str| text.trim().trim_end_matches(',').trim_matches('"').to_owned();
            if line == "[[package]]" {
                packages.push(Locked {
                    name: String::new(),
                    version: String::new(),
                    registry: false,
                    deps: Vec::new(),
                });
                in_deps = false;
            } else if let Some(package) = packages.last_mut() {
                if in_deps {
                    if line.starts_with(']') {
                        in_deps = false;
                    } else {
                        package.deps.push(unquote(line));
                    }
                } else if let Some(name) = line.strip_prefix("name = ") {
                    package.name = unquote(name);
                } else if let Some(version) = line.strip_prefix("version = ") {
                    package.version = unquote(version);
                } else if line.starts_with("source = ") {
                    package.registry = true;
                } else if line.starts_with("dependencies = [") {
                    in_deps = true;
                }
            }
        }
        let find = |dep: &str| -> usize {
            let mut words = dep.split(' ');
            let name = words.next().unwrap();
            let version = words.next();
            packages
                .iter()
                .position(|package| package.name == name && version.is_none_or(|version| package.version == version))
                .unwrap_or_else(|| panic!("{dep} is not in Cargo.lock"))
        };
        let mut seen = BTreeSet::new();
        let mut stack = vec![find(ROOT)];
        while let Some(ix) = stack.pop() {
            if seen.insert(ix) {
                stack.extend(packages[ix].deps.iter().map(|dep| find(dep)));
            }
        }
        seen.into_iter()
            .map(|ix| &packages[ix])
            .filter(|package| package.registry || vendored(&package.name))
            .map(|package| format!("{} {}", package.name, package.version))
            .collect()
    }

    /// The packages from pub.dev that `pubspec.lock` names, with their versions.
    fn pub_locked() -> BTreeMap<String, String> {
        let lock = std::fs::read_to_string(app().join("pubspec.lock")).unwrap();
        let mut found = BTreeMap::new();
        let mut name = String::new();
        let mut hosted = false;
        for line in lock.lines() {
            if let Some(key) = line.strip_prefix("  ").filter(|rest| !rest.starts_with(' ')) {
                // `sdks:` has lines like this too, but with a value after the colon.
                name = key.strip_suffix(':').unwrap_or_default().to_owned();
                hosted = false;
            } else if line == "    source: hosted" {
                hosted = true;
            } else if let Some(version) = line.strip_prefix("    version: ") {
                if hosted && !name.is_empty() {
                    found.insert(name.clone(), version.trim_matches('"').to_owned());
                }
            }
        }
        found
    }

    /// The names right under a top-level key of a pubspec, such as
    /// `dependencies`.
    fn section(pubspec: &str, key: &str) -> Vec<String> {
        let mut inside = false;
        let mut indent = None;
        let mut names = Vec::new();
        for line in pubspec.lines() {
            let text = line.trim_start();
            if text.is_empty() || text.starts_with('#') {
                continue;
            }
            let depth = line.len() - text.len();
            if depth == 0 {
                inside = line.split('#').next().unwrap_or_default().trim_end() == format!("{key}:");
                indent = None;
            } else if inside && depth == *indent.get_or_insert(depth) {
                if let Some((name, _)) = text.split_once(':') {
                    names.push(name.trim().to_owned());
                }
            }
        }
        names
    }

    /// A top-level link of a pubspec, such as `repository`.
    fn link(pubspec: &str, key: &str) -> Option<String> {
        let start = format!("{key}:");
        pubspec
            .lines()
            .find_map(|line| line.strip_prefix(&start))
            .map(|value| value.trim().trim_matches(['"', '\'']).to_owned())
            .filter(|value| value.starts_with("http"))
    }

    /// The license a package's own license file is, when it is a common one.
    fn license_of(folder: &Path) -> Option<String> {
        let text = ["LICENSE", "LICENSE.md", "LICENSE.txt", "COPYING"].iter().find_map(|name| std::fs::read_to_string(folder.join(name)).ok())?;
        let text = text.split_whitespace().collect::<Vec<_>>().join(" ");
        let has = |words: &str| text.contains(words);
        let name = if has("Apache License") && has("Version 2.0") {
            "Apache-2.0"
        } else if has("Mozilla Public License") && has("2.0") {
            "MPL-2.0"
        } else if has("Permission is hereby granted, free of charge") {
            "MIT"
        } else if has("Permission to use, copy, modify, and/or distribute this software") {
            "ISC"
        } else if has("Redistribution and use in source and binary forms") {
            if has("Neither the name") || has("endorse or promote") { "BSD-3-Clause" } else { "BSD-2-Clause" }
        } else {
            return None;
        };
        Some(name.to_owned())
    }

    /// The Dart packages: those that ship, and `name version` of the rest.
    /// Reads the packages where `flutter pub get` put them.
    fn dart_packages() -> (Vec<Library>, Vec<String>) {
        let config: Value = serde_json::from_str(
            &std::fs::read_to_string(app().join(".dart_tool/package_config.json")).expect("run `flutter pub get` in app/ first"),
        )
        .unwrap();
        let folders: BTreeMap<String, PathBuf> = config["packages"]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(|package| {
                let root = package["rootUri"].as_str()?.strip_prefix("file://")?;
                Some((package["name"].as_str()?.to_owned(), PathBuf::from(root)))
            })
            .collect();
        let pubspec = |folder: &Path| std::fs::read_to_string(folder.join("pubspec.yaml")).unwrap_or_default();
        // What the app needs to run, and what those need: packages only its
        // tests and tools use are left out.
        let mut seen = BTreeSet::new();
        let mut stack = section(&pubspec(&app()), "dependencies");
        while let Some(name) = stack.pop() {
            if !seen.insert(name.clone()) {
                continue;
            }
            if let Some(folder) = folders.get(&name) {
                stack.extend(section(&pubspec(folder), "dependencies"));
            }
        }
        let mut shipped = Vec::new();
        let mut not_shipped = Vec::new();
        for (name, version) in pub_locked() {
            if !seen.contains(&name) {
                not_shipped.push(format!("{name} {version}"));
                continue;
            }
            let folder = folders.get(&name).unwrap_or_else(|| panic!("{name} is not in package_config.json"));
            let text = pubspec(folder);
            shipped.push(Library {
                link: link(&text, "repository").or_else(|| link(&text, "homepage")).unwrap_or_else(|| format!("https://pub.dev/packages/{name}")),
                license: license_of(folder),
                versions: vec![version],
                name,
            });
        }
        (shipped, not_shipped)
    }

    #[test]
    fn credits_match_the_lock_files() {
        let mut credited: BTreeSet<String> = CREDITS.not_shipped.iter().cloned().collect();
        for library in &CREDITS.libraries {
            credited.extend(library.versions.iter().map(|version| format!("{} {version}", library.name)));
        }
        let locked = locked();
        let missing: Vec<_> = locked.difference(&credited).take(5).collect();
        let gone: Vec<_> = credited.difference(&locked).take(5).collect();
        assert!(missing.is_empty() && gone.is_empty(), "credits.json is out of date ({HINT}): new {missing:?}, removed {gone:?}");

        let mut credited: BTreeSet<String> = CREDITS.packages_not_shipped.iter().cloned().collect();
        for package in &CREDITS.packages {
            credited.extend(package.versions.iter().map(|version| format!("{} {version}", package.name)));
        }
        let locked: BTreeSet<String> = pub_locked().into_iter().map(|(name, version)| format!("{name} {version}")).collect();
        let missing: Vec<_> = locked.difference(&credited).take(5).collect();
        let gone: Vec<_> = credited.difference(&locked).take(5).collect();
        assert!(missing.is_empty() && gone.is_empty(), "credits.json is out of date ({HINT}): new packages {missing:?}, removed {gone:?}");

        assert!(CREDITS.libraries.iter().chain(&CREDITS.packages).all(|library| library.link.starts_with("http")));
        assert!(!CREDITS.libraries.is_empty() && !CREDITS.packages.is_empty());
    }

    #[test]
    fn a_pubspec_is_read() {
        let pubspec = "name: demo\nrepository: https://example.test/demo\n\ndependencies:\n  flutter:\n    sdk: flutter\n  # A note.\n  meta: ^1.0.0\n\ndev_dependencies:\n  test: any\n";
        assert_eq!(section(pubspec, "dependencies"), ["flutter", "meta"]);
        assert_eq!(section(pubspec, "dev_dependencies"), ["test"]);
        assert_eq!(link(pubspec, "repository").as_deref(), Some("https://example.test/demo"));
        assert_eq!(link(pubspec, "homepage"), None);
    }

    #[test]
    #[ignore = "rewrites credits.json from cargo metadata and the app's Dart packages"]
    fn write_credits() {
        let (libraries, not_shipped) = crates();
        let (packages, packages_not_shipped) = dart_packages();
        let credits = Credits {
            libraries,
            packages,
            not_shipped,
            packages_not_shipped,
        };
        let mut json = serde_json::to_string_pretty(&credits).unwrap();
        json.push('\n');
        std::fs::write(concat!(env!("CARGO_MANIFEST_DIR"), "/credits.json"), json).unwrap();
    }
}
