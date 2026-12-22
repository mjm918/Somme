//! Secrets: values a terminal needs, like API keys, kept sealed with the
//! vault. A secret is in a project, or Everywhere, and in one or more of a
//! project's environments. A terminal loads a project's environment: the
//! secrets there, and the ones kept Everywhere.

use std::collections::BTreeMap;
use std::sync::Arc;

use serde::{Deserialize, Serialize};
use somme_domain::{DomainError, Id, Repository, Secret, new_id, now};
use zeroize::Zeroizing;

use crate::dto::{SecretInput, SecretProjectInput, SecretProjectView, SecretView, SecretsView};
use crate::error::{AppError, AppResult};
use crate::services::VaultService;

/// A project's environments, in the order they are shown.
pub const ENVIRONMENTS: [&str; 3] = ["development", "staging", "production"];

/// What one sealed row holds.
#[derive(Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
enum Document {
    Project {
        name: String,
        #[serde(default)]
        folder: Option<String>,
        /// The environment a terminal in its folder loads by itself.
        #[serde(default)]
        auto: Option<String>,
    },
    Secret {
        name: String,
        value: String,
        /// None: Everywhere.
        #[serde(default)]
        project: Option<Id>,
        #[serde(default)]
        envs: Vec<String>,
        #[serde(default)]
        note: String,
        /// When to change it, ms.
        #[serde(default)]
        remind_at: Option<i64>,
        /// Agents may ask for it, and the user says yes or no each time.
        #[serde(default)]
        agents: bool,
    },
}

impl Drop for Document {
    fn drop(&mut self) {
        if let Document::Secret { value, .. } = self {
            zeroize::Zeroize::zeroize(value);
        }
    }
}

struct Row {
    id: Id,
    doc: Document,
    created_at: i64,
    updated_at: i64,
}

pub struct SecretService {
    repo: Arc<dyn Repository<Secret>>,
    vault: Arc<VaultService>,
}

/// A name a shell takes for a variable.
pub fn is_secret_name(name: &str) -> bool {
    let mut chars = name.chars();
    matches!(chars.next(), Some(c) if c == '_' || c.is_ascii_alphabetic()) && chars.all(|c| c == '_' || c.is_ascii_alphanumeric())
}

fn invalid(text: impl Into<String>) -> AppError {
    AppError::Domain(DomainError::Invalid(text.into()))
}

fn env_label(env: &str) -> &str {
    match env {
        "development" => "Development",
        "staging" => "Staging",
        "production" => "Production",
        other => other,
    }
}

impl SecretService {
    pub fn new(repo: Arc<dyn Repository<Secret>>, vault: Arc<VaultService>) -> Self {
        Self { repo, vault }
    }

    async fn rows(&self) -> AppResult<Vec<Row>> {
        if !self.vault.is_unlocked() {
            return Err(AppError::VaultLocked);
        }
        let mut rows = Vec::new();
        for item in self.repo.list().await? {
            let Ok(text) = self.vault.open(&item.document) else { continue };
            let Ok(doc) = serde_json::from_str::<Document>(&text) else { continue };
            rows.push(Row { id: item.id, doc, created_at: item.created_at, updated_at: item.updated_at });
        }
        Ok(rows)
    }

    async fn write(&self, id: Option<Id>, doc: &Document) -> AppResult<(Id, i64, i64)> {
        let stamp = now();
        let existing = match id {
            Some(id) => self.repo.get(id).await?,
            None => None,
        };
        let text = Zeroizing::new(serde_json::to_string(doc).map_err(|e| invalid(e.to_string()))?);
        let item = Secret {
            id: existing.as_ref().map(|s| s.id).or(id).unwrap_or_else(new_id),
            document: self.vault.seal(&text)?,
            created_at: existing.as_ref().map_or(stamp, |s| s.created_at),
            updated_at: stamp,
        };
        self.repo.save(&item).await?;
        Ok((item.id, item.created_at, item.updated_at))
    }

    /// Every project and secret, without values. Names in order.
    pub async fn list(&self) -> AppResult<SecretsView> {
        let mut projects = Vec::new();
        let mut secrets = Vec::new();
        for row in self.rows().await? {
            match &row.doc {
                Document::Project { name, folder, auto } => projects.push(SecretProjectView {
                    id: row.id,
                    name: name.clone(),
                    folder: folder.clone(),
                    auto: auto.clone(),
                    created_at: row.created_at,
                    updated_at: row.updated_at,
                }),
                Document::Secret { name, project, envs, note, remind_at, agents, .. } => secrets.push(SecretView {
                    id: row.id,
                    name: name.clone(),
                    project: *project,
                    envs: envs.clone(),
                    note: note.clone(),
                    remind_at: *remind_at,
                    agents: *agents,
                    created_at: row.created_at,
                    updated_at: row.updated_at,
                }),
            }
        }
        projects.sort_by_key(|p| p.name.to_lowercase());
        secrets.sort_by(|a, b| a.name.cmp(&b.name));
        Ok(SecretsView { projects, secrets })
    }

    pub async fn save_project(&self, input: SecretProjectInput) -> AppResult<SecretProjectView> {
        let name = input.name.trim().to_owned();
        if name.is_empty() {
            return Err(AppError::Domain(DomainError::Required("name")));
        }
        let rows = self.rows().await?;
        if rows.iter().any(|r| Some(r.id) != input.id && matches!(&r.doc, Document::Project { name: n, .. } if n.eq_ignore_ascii_case(&name))) {
            return Err(AppError::Conflict(format!("There is a project called {name} already.")));
        }
        if let Some(auto) = &input.auto
            && !ENVIRONMENTS.contains(&auto.as_str())
        {
            return Err(invalid(format!("{auto} is not an environment")));
        }
        let folder = input.folder.map(|f| f.trim().trim_end_matches('/').to_owned()).filter(|f| !f.is_empty());
        let doc = Document::Project { name: name.clone(), folder: folder.clone(), auto: input.auto.clone() };
        let (id, created_at, updated_at) = self.write(input.id, &doc).await?;
        Ok(SecretProjectView { id, name, folder, auto: input.auto, created_at, updated_at })
    }

    /// Deletes a project and every secret in it.
    pub async fn delete_project(&self, id: Id) -> AppResult<()> {
        for row in self.rows().await? {
            if matches!(&row.doc, Document::Secret { project: Some(p), .. } if *p == id) {
                self.repo.delete(row.id).await?;
            }
        }
        Ok(self.repo.delete(id).await?)
    }

    pub async fn save(&self, input: SecretInput) -> AppResult<SecretView> {
        let name = input.name.trim().to_owned();
        if !is_secret_name(&name) {
            return Err(invalid("A name has letters, digits and _, and does not start with a digit, like API_KEY."));
        }
        let rows = self.rows().await?;
        if let Some(project) = input.project
            && !rows.iter().any(|r| r.id == project && matches!(r.doc, Document::Project { .. }))
        {
            return Err(AppError::NotFound("project"));
        }
        // Everywhere has no environments: it is in every one.
        let envs: Vec<String> = if input.project.is_none() {
            Vec::new()
        } else {
            ENVIRONMENTS.iter().filter(|e| input.envs.iter().any(|x| x == *e)).map(|e| (*e).to_owned()).collect()
        };
        if input.project.is_some() && envs.is_empty() {
            return Err(invalid("Pick at least one environment."));
        }
        let old_value = rows.iter().find_map(|r| match &r.doc {
            Document::Secret { value, .. } if Some(r.id) == input.id => Some(Zeroizing::new(value.clone())),
            _ => None,
        });
        if input.id.is_some() && old_value.is_none() {
            return Err(AppError::NotFound("secret"));
        }
        // One value per name in each place.
        for row in &rows {
            if Some(row.id) == input.id {
                continue;
            }
            if let Document::Secret { name: n, project, envs: theirs, .. } = &row.doc
                && *n == name
                && *project == input.project
            {
                match envs.iter().find(|e| theirs.contains(e)) {
                    Some(env) => return Err(AppError::Conflict(format!("{name} is in {} already.", env_label(env)))),
                    None if input.project.is_none() => return Err(AppError::Conflict(format!("{name} is kept Everywhere already."))),
                    None => {}
                }
            }
        }
        let value = match input.value {
            Some(v) => Zeroizing::new(v),
            None => old_value.ok_or(AppError::Domain(DomainError::Required("value")))?,
        };
        if value.is_empty() {
            return Err(AppError::Domain(DomainError::Required("value")));
        }
        let doc = Document::Secret {
            name: name.clone(),
            value: value.to_string(),
            project: input.project,
            envs: envs.clone(),
            note: input.note.trim().to_owned(),
            remind_at: input.remind_at,
            agents: input.agents,
        };
        let (id, created_at, updated_at) = self.write(input.id, &doc).await?;
        Ok(SecretView {
            id,
            name,
            project: input.project,
            envs,
            note: input.note.trim().to_owned(),
            remind_at: input.remind_at,
            agents: input.agents,
            created_at,
            updated_at,
        })
    }

    pub async fn delete(&self, id: Id) -> AppResult<()> {
        Ok(self.repo.delete(id).await?)
    }

    /// Empties Everywhere, or one environment of a project. A project's
    /// secret also kept for other environments stays in those. Returns how
    /// many it took out.
    pub async fn delete_all(&self, project: Option<Id>, env: Option<&str>) -> AppResult<usize> {
        if project.is_some() && env.is_none_or(|e| !ENVIRONMENTS.contains(&e)) {
            return Err(invalid("Pick an environment."));
        }
        let mut gone = 0;
        for row in self.rows().await? {
            let Document::Secret { project: p, envs, .. } = &row.doc else { continue };
            if *p != project {
                continue;
            }
            match env {
                Some(env) if !envs.iter().any(|e| e == env) => continue,
                Some(env) if envs.len() > 1 => {
                    let mut doc = row.doc.clone();
                    if let Document::Secret { envs, .. } = &mut doc {
                        envs.retain(|e| e != env);
                    }
                    self.write(Some(row.id), &doc).await?;
                }
                _ => self.repo.delete(row.id).await?,
            }
            gone += 1;
        }
        Ok(gone)
    }

    /// One secret's value, to show or copy.
    pub async fn value(&self, id: Id) -> AppResult<Zeroizing<String>> {
        for row in self.rows().await? {
            if let Document::Secret { value, .. } = &row.doc
                && row.id == id
            {
                return Ok(Zeroizing::new(value.clone()));
            }
        }
        Err(AppError::NotFound("secret"))
    }

    /// Every value kept, to take out of text sent to AI.
    pub async fn every_value(&self) -> AppResult<Vec<Zeroizing<String>>> {
        Ok(self
            .rows()
            .await?
            .iter()
            .filter_map(|r| match &r.doc {
                Document::Secret { value, .. } => Some(Zeroizing::new(value.clone())),
                Document::Project { .. } => None,
            })
            .collect())
    }

    /// What a terminal loads for a project's environment, by name: the
    /// secrets kept Everywhere, then the project's, which win.
    pub async fn values_for(&self, project: Option<Id>, env: Option<&str>) -> AppResult<Vec<(String, Zeroizing<String>)>> {
        self.pick(project, env, |_| true).await
    }

    /// The same, of only the secrets agents may ask for.
    pub async fn for_agents(&self, project: Option<Id>, env: Option<&str>) -> AppResult<Vec<(String, Zeroizing<String>)>> {
        self.pick(project, env, |agents| agents).await
    }

    async fn pick(&self, project: Option<Id>, env: Option<&str>, keep: impl Fn(bool) -> bool) -> AppResult<Vec<(String, Zeroizing<String>)>> {
        let mut found: BTreeMap<String, Zeroizing<String>> = BTreeMap::new();
        let rows = self.rows().await?;
        // Everywhere first, then the project's, which win.
        for row in &rows {
            if let Document::Secret { name, value, project: None, agents, .. } = &row.doc
                && keep(*agents)
            {
                found.insert(name.clone(), Zeroizing::new(value.clone()));
            }
        }
        if let (Some(project), Some(env)) = (project, env) {
            for row in &rows {
                if let Document::Secret { name, value, project: Some(p), envs, agents, .. } = &row.doc
                    && *p == project
                    && keep(*agents)
                    && envs.iter().any(|e| e == env)
                {
                    found.insert(name.clone(), Zeroizing::new(value.clone()));
                }
            }
        }
        Ok(found.into_iter().collect())
    }

    /// Reads a `.env` text into a project's environments, or Everywhere. A
    /// name there already gets the new value. Returns how many it kept.
    pub async fn import_env(&self, project: Option<Id>, envs: Vec<String>, text: &str) -> AppResult<usize> {
        let pairs = parse_env(text);
        if pairs.is_empty() {
            return Err(invalid("No NAME=value lines in it."));
        }
        let rows = self.rows().await?;
        let mut kept = 0;
        for (name, value) in pairs {
            let same = rows.iter().find_map(|r| match &r.doc {
                Document::Secret { name: n, project: p, envs: theirs, note, remind_at, agents, .. }
                    if *n == name && *p == project && (project.is_none() || envs.iter().any(|e| theirs.contains(e))) =>
                {
                    Some((r.id, theirs.clone(), note.clone(), *remind_at, *agents))
                }
                _ => None,
            });
            let input = match same {
                Some((id, theirs, note, remind_at, agents)) => SecretInput {
                    id: Some(id),
                    name,
                    value: Some(value.to_string()),
                    project,
                    envs: theirs,
                    note,
                    remind_at,
                    agents,
                },
                None => SecretInput { id: None, name, value: Some(value.to_string()), project, envs: envs.clone(), note: String::new(), remind_at: None, agents: false },
            };
            // A name taken in only some of the chosen environments is left as it is.
            if self.save(input).await.is_ok() {
                kept += 1;
            }
        }
        Ok(kept)
    }

    /// A project's environment as a `.env` text.
    pub async fn export_env(&self, project: Option<Id>, env: Option<&str>) -> AppResult<Zeroizing<String>> {
        let mut text = String::new();
        for (name, value) in self.values_for(project, env).await? {
            text.push_str(&name);
            text.push('=');
            text.push_str(&quote_env(&value));
            text.push('\n');
        }
        Ok(Zeroizing::new(text))
    }
}

/// `NAME=value` lines of a `.env` text: `export` before, `#` comments and
/// quotes as dotenv takes them.
pub fn parse_env(text: &str) -> Vec<(String, Zeroizing<String>)> {
    let mut out = Vec::new();
    for line in text.lines() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let line = line.strip_prefix("export ").map_or(line, str::trim_start);
        let Some((name, raw)) = line.split_once('=') else { continue };
        let name = name.trim();
        if !is_secret_name(name) {
            continue;
        }
        let raw = raw.trim();
        let value = if let Some(rest) = raw.strip_prefix('"') {
            let body = rest.rfind('"').map_or(rest, |end| &rest[..end]);
            body.replace("\\n", "\n").replace("\\\"", "\"").replace("\\\\", "\\")
        } else if let Some(rest) = raw.strip_prefix('\'') {
            rest.rfind('\'').map_or(rest, |end| &rest[..end]).to_owned()
        } else {
            // A comment after a space ends a bare value.
            raw.split(" #").next().unwrap_or(raw).trim().to_owned()
        };
        out.push((name.to_owned(), Zeroizing::new(value)));
    }
    out
}

fn quote_env(value: &str) -> String {
    let bare = !value.is_empty() && value.chars().all(|c| c.is_ascii_alphanumeric() || "_-./:@+,%".contains(c));
    if bare {
        return value.to_owned();
    }
    let escaped = value.replace('\\', "\\\\").replace('"', "\\\"").replace('\n', "\\n");
    format!("\"{escaped}\"")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn env_text_reads_as_dotenv_does() {
        let text = "# keys\nexport API_KEY=abc123\nDB=\"postgres://u:p@h/db\" \nQUOTED='a b # c'\nBARE=x # note\nbad name=1\nMULTI=\"one\\ntwo\"\n";
        let pairs: Vec<(String, String)> = parse_env(text).into_iter().map(|(n, v)| (n, v.to_string())).collect();
        assert_eq!(
            pairs,
            vec![
                ("API_KEY".into(), "abc123".into()),
                ("DB".into(), "postgres://u:p@h/db".into()),
                ("QUOTED".into(), "a b # c".into()),
                ("BARE".into(), "x".into()),
                ("MULTI".into(), "one\ntwo".into()),
            ]
        );
    }

    #[test]
    fn values_quote_back_to_what_they_were() {
        for value in ["abc", "p@ss w\"rd\\", "one\ntwo", ""] {
            let line = format!("K={}", quote_env(value));
            assert_eq!(parse_env(&line)[0].1.as_str(), value);
        }
    }

    #[test]
    fn names_are_shell_names() {
        assert!(is_secret_name("API_KEY") && is_secret_name("_x1"));
        assert!(!is_secret_name("1A") && !is_secret_name("A-B") && !is_secret_name(""));
    }
}
