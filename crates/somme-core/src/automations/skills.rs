//! Skills: know-how for kinds of jobs, kept out of the builder's prompt so
//! the prompt holds only ways of working. Each is a SKILL.md in the format
//! Hermes Agent, Claude and others share: a header with a name and a
//! description, then the text, and maybe more files beside it. The builder
//! sees every skill's name and description, and reads the ones that fit.
//! Somme comes with some; the user's own, in `<data dir>/skills`, come first
//! and replace Somme's of the same name. The user adds them from a link, and
//! the assistant saves what worked as one, with their OK.

use std::path::{Path, PathBuf};

use serde_json::{Value, json};
use somme_ai::llm::Tool;

/// Characters of a skill's text read at once.
const READ: usize = 12_000;
/// Characters of a description in the list.
const DESCRIBED: usize = 240;
/// Skills listed for the builder, at most.
const LISTED: usize = 60;
/// Bytes of one file read from the user's skills.
const FILE_LIMIT: u64 = 64 * 1024;
/// Other files read beside one skill, at most.
const FILES: usize = 12;
/// Folders gone into to find skills: a skill, or a group of them.
const DEPTH: usize = 3;

const BUILT_IN: &[&str] = &[
    include_str!("../../skills/freeing-disk-space/SKILL.md"),
    include_str!("../../skills/backups/SKILL.md"),
    include_str!("../../skills/databases/SKILL.md"),
    include_str!("../../skills/deploys/SKILL.md"),
    include_str!("../../skills/watching-and-alerts/SKILL.md"),
    include_str!("../../skills/certificates/SKILL.md"),
    include_str!("../../skills/reports/SKILL.md"),
    include_str!("../../skills/containers/SKILL.md"),
    include_str!("../../skills/git-repos/SKILL.md"),
    include_str!("../../skills/log-files/SKILL.md"),
    include_str!("../../skills/users-and-access/SKILL.md"),
];

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Skill {
    pub name: String,
    pub description: String,
    pub text: String,
    /// Other files beside it, like references/setup.md: path and text.
    pub files: Vec<(String, String)>,
    /// The user's, not Somme's.
    pub own: bool,
    /// Its folder, for the user's.
    pub dir: Option<PathBuf>,
}

/// The skills Somme comes with.
pub fn built_in() -> Vec<Skill> {
    BUILT_IN.iter().filter_map(|text| parse(text, "", false)).collect()
}

/// Where the user's skills go.
pub fn folder(data_dir: &Path) -> PathBuf {
    data_dir.join("skills")
}

/// The user's skills, then Somme's they don't replace.
pub fn all(data_dir: &Path) -> Vec<Skill> {
    let mut skills = own(data_dir);
    for skill in built_in() {
        if !skills.iter().any(|mine| mine.name.eq_ignore_ascii_case(&skill.name)) {
            skills.push(skill);
        }
    }
    skills
}

/// The user's skills: each folder with a SKILL.md, alone or in a group.
pub fn own(data_dir: &Path) -> Vec<Skill> {
    let mut found = Vec::new();
    gather(&folder(data_dir), DEPTH, &mut found);
    found.sort_by_key(|skill| skill.name.to_lowercase());
    found.dedup_by(|a, b| a.name.eq_ignore_ascii_case(&b.name));
    found
}

fn gather(dir: &Path, depth: usize, found: &mut Vec<Skill>) {
    let skill_file = dir.join("SKILL.md");
    if is_file(&skill_file) {
        if let Some(text) = read_text(&skill_file) {
            let name = dir.file_name().map(|name| name.to_string_lossy().into_owned()).unwrap_or_default();
            if let Some(mut skill) = parse(&text, &name, true) {
                skill.files = beside(dir);
                skill.dir = Some(dir.to_path_buf());
                found.push(skill);
            }
        }
        return;
    }
    if depth == 0 {
        return;
    }
    let Ok(entries) = std::fs::read_dir(dir) else { return };
    let mut dirs: Vec<PathBuf> = entries.filter_map(Result::ok).filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_dir())).map(|entry| entry.path()).collect();
    dirs.sort();
    for dir in dirs {
        gather(&dir, depth - 1, found);
    }
}

/// A plain file, not a link.
fn is_file(path: &Path) -> bool {
    std::fs::symlink_metadata(path).is_ok_and(|meta| meta.is_file())
}

fn read_text(path: &Path) -> Option<String> {
    let meta = std::fs::symlink_metadata(path).ok()?;
    if !meta.is_file() || meta.len() > FILE_LIMIT {
        return None;
    }
    String::from_utf8(std::fs::read(path).ok()?).ok()
}

/// The text files beside a skill, a folder deep at most.
fn beside(dir: &Path) -> Vec<(String, String)> {
    let mut files = Vec::new();
    let mut add = |path: &Path| {
        let wanted = path.extension().is_some_and(|ext| matches!(ext.to_string_lossy().to_lowercase().as_str(), "md" | "txt" | "sh" | "json" | "yaml" | "yml"));
        if !wanted || path.file_name().is_some_and(|name| name == "SKILL.md") || files.len() >= FILES {
            return;
        }
        if let (Ok(short), Some(text)) = (path.strip_prefix(dir), read_text(path)) {
            files.push((short.to_string_lossy().replace('\\', "/"), text));
        }
    };
    let Ok(entries) = std::fs::read_dir(dir) else { return Vec::new() };
    let mut paths: Vec<PathBuf> = entries.filter_map(Result::ok).map(|entry| entry.path()).collect();
    paths.sort();
    for path in paths {
        if std::fs::symlink_metadata(&path).is_ok_and(|meta| meta.is_dir()) {
            let Ok(inner) = std::fs::read_dir(&path) else { continue };
            let mut inner: Vec<PathBuf> = inner.filter_map(Result::ok).map(|entry| entry.path()).collect();
            inner.sort();
            for path in inner.iter().filter(|path| is_file(path)) {
                add(path);
            }
        } else if is_file(&path) {
            add(&path);
        }
    }
    files
}

/// A SKILL.md: the header's name and description, then the text. Without
/// a header, the folder names it and its first line describes it.
pub(crate) fn parse(text: &str, folder: &str, own: bool) -> Option<Skill> {
    let text = text.trim_start_matches('\u{feff}').replace("\r\n", "\n");
    let (header, body) = match text.strip_prefix("---\n").and_then(|rest| rest.split_once("\n---")) {
        Some((header, body)) => (header.to_owned(), body.split_once('\n').map_or("", |(_, body)| body).to_owned()),
        None => (String::new(), text.clone()),
    };
    let name = field(&header, "name").unwrap_or_else(|| folder.to_owned());
    let description = field(&header, "description").or_else(|| {
        body.lines().map(str::trim).find(|line| !line.is_empty() && !line.starts_with('#')).map(str::to_owned)
    })?;
    let name = name.trim().to_owned();
    if name.is_empty() || name.chars().count() > 64 {
        return None;
    }
    Some(Skill { name, description: description.trim().to_owned(), text: body.trim().to_owned(), files: Vec::new(), own, dir: None })
}

/// A top-level `key: value` from a YAML header, quoted or folded.
fn field(header: &str, key: &str) -> Option<String> {
    let mut lines = header.lines().peekable();
    while let Some(line) = lines.next() {
        let Some(value) = line.strip_prefix(key).and_then(|rest| rest.strip_prefix(':')) else { continue };
        let value = value.trim();
        if value.is_empty() || matches!(value, ">" | "|" | ">-" | "|-" | ">+" | "|+") {
            let mut folded = Vec::new();
            while let Some(next) = lines.next_if(|next| next.starts_with(' ') || next.starts_with('\t') || next.trim().is_empty()) {
                folded.push(next.trim());
            }
            let folded = folded.join(" ").trim().to_owned();
            return (!folded.is_empty()).then_some(folded);
        }
        let unquoted = value
            .strip_prefix('"')
            .and_then(|rest| rest.strip_suffix('"'))
            .or_else(|| value.strip_prefix('\'').and_then(|rest| rest.strip_suffix('\'')))
            .unwrap_or(value);
        return Some(unquoted.replace("\\\"", "\"").replace("''", "'"));
    }
    None
}

/// The list the builder sees: each skill's name and what it is for.
pub fn listed(skills: &[Skill]) -> String {
    skills
        .iter()
        .take(LISTED)
        .map(|skill| {
            let description: String = skill.description.chars().take(DESCRIBED).collect();
            format!("- {}: {description}", skill.name)
        })
        .collect::<Vec<_>>()
        .join("\n")
}

/// What `read_skill` gives back: a skill's text, or one file beside it.
pub fn read(skills: &[Skill], args: &Value) -> (Option<String>, String) {
    let wanted = args["name"].as_str().unwrap_or_default().trim();
    let Some(skill) = skills.iter().find(|skill| skill.name.eq_ignore_ascii_case(wanted)) else {
        let names: Vec<&str> = skills.iter().map(|skill| skill.name.as_str()).collect();
        return (None, format!("There is no skill called \u{201c}{wanted}\u{201d}. The skills are: {}.", names.join(", ")));
    };
    let file = args["file"].as_str().map(str::trim).filter(|file| !file.is_empty());
    let text = match file {
        Some(file) => match skill.files.iter().find(|(path, _)| path == file) {
            Some((_, text)) => cut(text),
            None => return (Some(skill.name.clone()), format!("{} has no file {file}.{}", skill.name, files_line(skill))),
        },
        None => format!("{}{}", cut(&skill.text), files_line(skill)),
    };
    (Some(skill.name.clone()), text)
}

fn files_line(skill: &Skill) -> String {
    let mut line = String::new();
    if !skill.files.is_empty() {
        let paths: Vec<&str> = skill.files.iter().map(|(path, _)| path.as_str()).collect();
        line.push_str(&format!("\n\nFiles beside it, read with read_skill and `file`: {}.", paths.join(", ")));
    }
    // Its scripts run from there.
    if let Some(dir) = &skill.dir
        && has_other_files(dir, dir, &skill.files, DEPTH)
    {
        line.push_str(&format!("\n\nIts folder, with its scripts and other files: {}", dir.display()));
    }
    line
}

/// Whether a skill's folder holds files read_skill doesn't give, like scripts.
fn has_other_files(root: &Path, dir: &Path, given: &[(String, String)], depth: usize) -> bool {
    let Ok(entries) = std::fs::read_dir(dir) else { return false };
    entries.filter_map(Result::ok).any(|entry| {
        let path = entry.path();
        if entry.file_type().is_ok_and(|kind| kind.is_dir()) {
            return depth > 0 && has_other_files(root, &path, given, depth - 1);
        }
        let short = path.strip_prefix(root).map(|short| short.to_string_lossy().replace('\\', "/")).unwrap_or_default();
        short != "SKILL.md" && !given.iter().any(|(file, _)| *file == short)
    })
}

/// The tool that reads a skill.
pub fn tool() -> Tool {
    Tool {
        name: "read_skill".into(),
        description: "Reads a skill: know-how for a kind of job, like what is safe to delete or how to deploy. With `file`, reads one of the files beside it.".into(),
        parameters: json!({
            "type": "object",
            "properties": { "name": { "type": "string" }, "file": { "type": "string", "description": "A file the skill lists." } },
            "required": ["name"]
        }),
    }
}

/// The tool that saves what worked as a skill.
pub fn save_tool() -> Tool {
    Tool {
        name: "save_skill".into(),
        description: "Saves know-how for next time as a skill: how to do a kind of job on this user's machines, the commands that worked, the checks, and what to avoid. Use it after a hard job works, or when the user corrects how you did it. With the name of a skill that exists, it replaces it: read it first and keep what still holds. The user OKs it.".into(),
        parameters: json!({
            "type": "object",
            "properties": {
                "name": { "type": "string", "description": "Lowercase words with dashes, like restarting-the-api." },
                "description": { "type": "string", "description": "What kind of job it is for, in one line, so it is found when it fits." },
                "text": { "type": "string", "description": "The know-how, in Markdown: steps, commands, checks and pitfalls. General, not today's file list." }
            },
            "required": ["name", "description", "text"]
        }),
    }
}

/// A skill's name as a folder: lowercase letters, digits and dashes.
pub fn folder_name(name: &str) -> String {
    let mut clean = String::new();
    for c in name.trim().to_lowercase().chars() {
        if c.is_ascii_alphanumeric() {
            clean.push(c);
        } else if !clean.ends_with('-') {
            clean.push('-');
        }
    }
    clean.trim_matches('-').chars().take(64).collect()
}

/// The SKILL.md for a name, a description and the text.
fn skill_file(name: &str, description: &str, text: &str) -> String {
    let description = description.split_whitespace().collect::<Vec<_>>().join(" ").replace('"', "'");
    format!("---\nname: {name}\ndescription: \"{description}\"\n---\n\n{}\n", text.trim())
}

/// What `save_skill` would save, for the user to OK.
pub fn save_preview(args: &Value) -> String {
    let text = |key: &str| args[key].as_str().unwrap_or_default().trim().to_owned();
    format!("Save the skill \u{201c}{}\u{201d}: {}\n\n{}", folder_name(&text("name")), text("description"), text("text"))
}

/// Saves a skill of the user's from `save_skill`'s arguments, over theirs
/// of the same name. Gives its name.
pub fn save(data_dir: &Path, args: &Value) -> Result<String, String> {
    let text = |key: &str| args[key].as_str().map(str::trim).filter(|text| !text.is_empty()).map(str::to_owned);
    let name = text("name").map(|name| folder_name(&name)).filter(|name| !name.is_empty()).ok_or("give it a name")?;
    let description = text("description").ok_or("give it a description")?;
    let body = text("text").ok_or("give it its text")?;
    let dir = own(data_dir).into_iter().find(|skill| skill.name.eq_ignore_ascii_case(&name)).and_then(|skill| skill.dir).unwrap_or_else(|| folder(data_dir).join(&name));
    std::fs::create_dir_all(&dir).map_err(|err| format!("Could not make {}: {err}", dir.display()))?;
    std::fs::write(dir.join("SKILL.md"), skill_file(&name, &description, &body)).map_err(|err| format!("Could not save it: {err}"))?;
    Ok(name)
}

/// Moves one of the user's skills to the trash.
pub fn remove(data_dir: &Path, name: &str) -> Result<(), String> {
    let dir = own(data_dir).into_iter().find(|skill| skill.name == name).and_then(|skill| skill.dir).ok_or_else(|| format!("There is no skill of yours called {name}."))?;
    to_trash(&dir).map_err(|err| format!("Could not remove it: {err}"))
}

/// Moves a skill's folder to the trash. A test's own data folder is not the
/// user's: there it is just deleted, so tests leave nothing in the trash.
pub(super) fn to_trash(dir: &Path) -> Result<(), String> {
    if crate::services::is_test_data_dir() {
        return std::fs::remove_dir_all(dir).map_err(|err| err.to_string());
    }
    crate::bin::throw_away(dir)
}

fn cut(text: &str) -> String {
    if text.chars().count() <= READ {
        return text.to_owned();
    }
    format!("{}\n(the rest was cut)", text.chars().take(READ).collect::<String>())
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn saved_skills_are_read_back_and_replace_by_name() {
        let dir = tempfile::tempdir().unwrap();
        let args = json!({ "name": "Restarting the API", "description": "Restart the API on web-1.\nSafely.", "text": "1. `systemctl restart api`\n2. Check `curl -sf localhost:8080/health`." });
        assert_eq!(save(dir.path(), &args).unwrap(), "restarting-the-api");
        let skills = own(dir.path());
        assert_eq!((skills[0].name.as_str(), skills[0].description.as_str()), ("restarting-the-api", "Restart the API on web-1. Safely."));
        assert!(skills[0].text.starts_with("1. `systemctl"));
        save(dir.path(), &json!({ "name": "restarting-the-api", "description": "New.", "text": "Use the deploy script." })).unwrap();
        let skills = own(dir.path());
        assert_eq!((skills.len(), skills[0].text.as_str()), (1, "Use the deploy script."));
        assert!(save(dir.path(), &json!({ "name": "!!", "description": "x", "text": "y" })).is_err());
        assert!(save_preview(&args).starts_with("Save the skill \u{201c}restarting-the-api\u{201d}"));
    }

    #[test]
    fn somme_skills_all_read() {
        let skills = built_in();
        assert_eq!(skills.len(), BUILT_IN.len());
        for skill in &skills {
            assert!(!skill.description.is_empty() && skill.text.len() > 200, "{}", skill.name);
            assert!(skill.name.chars().all(|c| c.is_ascii_lowercase() || c == '-'), "{}", skill.name);
        }
    }

    #[test]
    fn headers_are_read_quoted_folded_or_missing() {
        let skill = parse("---\nname: \"log-files\"\ndescription: >\n  Keep logs\n  small.\nversion: 1\n---\n# Logs\nBody.\n", "x", true).unwrap();
        assert_eq!((skill.name.as_str(), skill.description.as_str(), skill.text.as_str()), ("log-files", "Keep logs small.", "# Logs\nBody."));
        let bare = parse("# Title\n\nWhat it does.\n\nMore.", "my-skill", true).unwrap();
        assert_eq!((bare.name.as_str(), bare.description.as_str()), ("my-skill", "What it does."));
    }

    #[test]
    fn the_users_skills_come_first_and_replace_somme_s() {
        let dir = tempfile::tempdir().unwrap();
        let mine = folder(dir.path()).join("ops").join("backups");
        std::fs::create_dir_all(mine.join("references")).unwrap();
        std::fs::write(mine.join("SKILL.md"), "---\nname: backups\ndescription: Our backups go to the NAS.\n---\nUse rsync to nas-1.\n").unwrap();
        std::fs::write(mine.join("references").join("nas.md"), "nas-1 is at 10.0.0.5").unwrap();
        let skills = all(dir.path());
        let backups: Vec<&Skill> = skills.iter().filter(|skill| skill.name == "backups").collect();
        assert_eq!(backups.len(), 1);
        assert!(backups[0].own && skills[0].name == "backups");
        assert_eq!(read(&skills, &json!({ "name": "Backups" })).1, "Use rsync to nas-1.\n\nFiles beside it, read with read_skill and `file`: references/nas.md.");
        assert_eq!(read(&skills, &json!({ "name": "backups", "file": "references/nas.md" })).1, "nas-1 is at 10.0.0.5");
        assert!(read(&skills, &json!({ "name": "nope" })).1.starts_with("There is no skill called"));
        assert!(listed(&skills).contains("- backups: Our backups go to the NAS."));
    }
}
