//! What agents may add to Somme: servers, secrets, automations and boards.
//! They only add: nothing the user has is changed or taken away, and a name
//! that is in use is refused. Somme asks the user before it keeps a server,
//! a secret or an automation. A board is only drawn in a new tab.

use std::collections::BTreeSet;

use futures::channel::oneshot;
use serde_json::Value;
use somme_application::AppError;
use somme_application::dto::{AutomationInput, GroupInput, HostInput, HostView, SecretInput, SecretProjectInput, SecretUpdate, SecretsView};
use somme_application::services::{ENVIRONMENTS, is_secret_name};
use somme_automation::schema::{Automation, Input, Missed, Node, Scope, Start, vault_names};
use somme_automation::{dry, schedule};
use somme_domain::Id;
use zeroize::Zeroizing;

use super::server::LOCKED;
use crate::ai::{self, Feature, GuardAsk};
use crate::automations::builder::{self, Facts};
use crate::board_format;
use crate::services::Services;
use crate::settings::Settings;

/// The most servers one call may add.
pub const MOST_HOSTS: usize = 50;
/// The most secrets one call may add.
pub const MOST_SECRETS: usize = 100;
/// The most things a board may start with.
pub const MOST_ITEMS: usize = 500;
const MOST_NAME: usize = 100;
const MOST_NOTE: usize = 500;
const MOST_VALUE: usize = 64 * 1024;

const NO_ONE: &str = "Somme asks the user before an agent adds something, and Somme is not open to ask them, so nothing was added. Ask the user to open Somme, then try again.";
const NO_ANSWER: &str = "Somme asked the user, and no answer came within 5 minutes, so nothing was added. Ask the user, then try again.";
const DENIED: &str = "The user said no, so nothing was added.";

/// A server to save. It holds a password, so it is never printed.
pub struct NewHost {
    name: String,
    address: String,
    port: u16,
    user: Option<String>,
    password: Option<Zeroizing<String>>,
    /// The name of a key the user has in Somme.
    key: Option<String>,
    group: Option<String>,
    tags: Vec<String>,
    /// The name of a saved server to go through.
    jump: Option<String>,
}

pub struct NewSecret {
    name: String,
    value: Zeroizing<String>,
    note: String,
}

pub struct NewSecrets {
    /// Its project's name; none is Everywhere.
    project: Option<String>,
    environments: Vec<String>,
    /// Agents may ask for them later.
    agents: bool,
    secrets: Vec<NewSecret>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct NewBoard {
    pub name: String,
    pub items: Vec<Value>,
}

/// What an agent wants to add, read and checked on its own. Whether it fits
/// with what the user has is checked when it is added.
pub enum Add {
    Hosts(Vec<NewHost>),
    Secrets(NewSecrets),
    Automation(Value),
    Board(NewBoard),
}

/// A board an agent made, for the app to draw. It answers how many things it
/// drew.
pub struct BoardAsk {
    pub who: String,
    pub board: NewBoard,
    pub answer: oneshot::Sender<Result<u32, String>>,
}

impl Add {
    /// Reads the arguments of the tool called `tool`. None is another tool.
    pub fn read(tool: &str, args: &Value) -> Option<Result<Self, String>> {
        Some(match tool {
            "add_hosts" => read_hosts(args).map(Self::Hosts),
            "add_secrets" => read_secrets(args).map(Self::Secrets),
            "add_automation" => {
                known(args, &["name", "description", "schedule", "missed", "inputs", "steps", "lines", "scope"]).and_then(|()| {
                    plain(args, "arguments")?;
                    line(args, "name", MOST_NAME)?.ok_or("`name` is required.")?;
                    Ok(Self::Automation(args.clone()))
                })
            }
            "add_board" => read_board(args).map(Self::Board),
            _ => return None,
        })
    }
}

/// Fields this version does not know are refused, not dropped, so an agent
/// never thinks it saved something it did not.
fn known(value: &Value, fields: &[&str]) -> Result<(), String> {
    let given = value.as_object().ok_or("The arguments must be an object.")?;
    match given.keys().find(|key| !fields.contains(&key.as_str())) {
        Some(other) => Err(format!("There is no field called \"{other}\". The fields are: {}.", fields.join(", "))),
        None => Ok(()),
    }
}

/// Characters that hide, look like nothing, or turn text around: with them,
/// what the user reads before saying yes could differ from what is saved.
pub(super) fn hides(c: char) -> bool {
    c.is_control()
        || matches!(c, '\u{ad}' | '\u{34f}' | '\u{61c}' | '\u{115f}' | '\u{1160}' | '\u{180e}' | '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}' | '\u{2060}'..='\u{206f}')
        || matches!(c, '\u{2800}' | '\u{3164}' | '\u{feff}' | '\u{ffa0}' | '\u{fff9}'..='\u{fffb}' | '\u{e0000}'..='\u{e0fff}')
}

/// Whether blank space in it is long enough to push the rest out of sight.
fn gap(text: &str) -> bool {
    text.split(|c: char| !c.is_whitespace()).any(|blank| blank.chars().count() > 200 || blank.matches('\n').count() > 5)
}

/// The fields of an automation that may have more than one line.
const MANY_LINES: &[&str] = &["about", "against", "body", "check", "command", "description", "goal", "headers", "message", "preview", "prompt", "undo", "value", "yes_no"];

/// Refuses texts, however deep, that would not read as what they are.
fn plain(value: &Value, field: &str) -> Result<(), String> {
    match value {
        Value::String(text) => {
            let many = MANY_LINES.contains(&field);
            if text.chars().any(|c| hides(c) && !(many && matches!(c, '\n' | '\t'))) {
                let may = if many { "can't have hidden characters, only line breaks and tabs" } else { "must be on one line, with no hidden characters" };
                return Err(format!("`{field}` {may}."));
            }
            if gap(text) {
                return Err(format!("`{field}` has too much blank space in one place."));
            }
            Ok(())
        }
        Value::Array(items) => items.iter().try_for_each(|item| plain(item, field)),
        Value::Object(fields) => fields.iter().try_for_each(|(field, value)| plain(value, field)),
        _ => Ok(()),
    }
}

/// Names a shell, the loader or a common tool reads to pick what it runs or
/// whom it trusts. Secrets are loaded into terminals as variables, so one
/// with such a name would do more than hold a value. No list has them all:
/// see [`usual`] for the rest.
fn steers(name: &str) -> bool {
    const NAMES: &[&str] = &[
        "PATH", "FPATH", "CDPATH", "MANPATH", "MODULE_PATH", "HOME", "SHELL", "USER", "LOGNAME", "PWD", "OLDPWD", "TMPDIR", "IFS", "ENV", "ZSH", "ZDOTDIR", "SHELLOPTS", "BASHOPTS", "PROMPT",
        "PROMPT2", "PROMPT3", "PROMPT4", "RPROMPT", "RPROMPT2", "SPROMPT", "PS0", "PS1", "PS2", "PS3", "PS4", "RPS1", "RPS2", "HISTFILE", "FCEDIT", "TERMINFO", "TERMCAP", "GCONV_PATH", "HOSTALIASES", "SVN_SSH", "CVS_SERVER", "PHPRC", "PHP_INI_SCAN_DIR", "NULLCMD", "READNULLCMD", "INPUTRC", "EDITOR", "VISUAL", "PAGER", "MANPAGER", "BROWSER", "LESS", "LESSOPEN", "LESSCLOSE", "LESSKEY", "LESSKEYIN", "LESSKEY_SYSTEM", "LESSKEY_CONTENT", "EXINIT", "VIMINIT",
        "NODE_PATH", "NODE_EXTRA_CA_CERTS", "NODE_TLS_REJECT_UNAUTHORIZED", "CLASSPATH", "JAVA_HOME", "GOPROXY", "CC", "CXX", "RUSTC", "CARGO_HOME", "RUSTUP_HOME",
        "SSL_CERT_FILE", "SSL_CERT_DIR", "CURL_HOME", "OPENSSL_CONF", "WGETRC", "KUBECONFIG",
        "DOCKER_HOST", "DOCKER_CONFIG", "AWS_CONFIG_FILE", "AWS_SHARED_CREDENTIALS_FILE",
    ];
    const STARTS: &[&str] = &[
        "LD_", "DYLD_", "BASH_", "ZSH_", "GIT_", "SSH_", "PYTHON", "PERL", "RUBY", "GEM_", "BUNDLE_", "LUA_", "ERL_", "NPM_CONFIG_", "YARN_", "PIP_", "UV_", "CARGO_BUILD_", "CARGO_TARGET_",
        "CARGO_ALIAS_", "STARSHIP_", "XDG_", "SOMME_", "__",
    ];
    const ENDS: &[&str] = &[
        "FLAGS", "_ASKPASS", "_BASE_URL", "_BROWSER", "_CA_BUNDLE", "_COMMAND", "_EDITOR", "_ENDPOINT_URL", "_FUNCTIONS", "_OPTIONS", "_OPTS", "_PAGER", "_PRELOAD", "_PROXY", "_RSH", "_WRAPPER",
    ];
    // What a real secret is called, like GIT_TOKEN or LD_SDK_KEY.
    const FINE: &[&str] = &["_KEY", "_PASSPHRASE", "_PASSWORD", "_SECRET", "_TOKEN", "_USERNAME"];
    let name = name.to_ascii_uppercase();
    NAMES.contains(&name.as_str())
        || name.starts_with("AWS_ENDPOINT_URL")
        || ENDS.iter().any(|end| name.ends_with(end))
        || (STARTS.iter().any(|start| name.starts_with(start)) && !FINE.iter().any(|end| name.ends_with(end)))
}

/// Whether a name is what a password or a key is usually called. Another one
/// may be a setting some program reads, so the user is told to look at it.
fn usual(name: &str) -> bool {
    const ENDS: &[&str] = &["KEY", "TOKEN", "SECRET", "PASSWORD", "PASSPHRASE", "CREDENTIALS", "DSN"];
    let name = name.to_ascii_uppercase();
    let last = name.rsplit('_').next().unwrap_or_default();
    ENDS.contains(&last) || matches!(name.as_str(), "DATABASE_URL" | "DB_URL" | "REDIS_URL")
}

/// A short text on one line. None when it was not given or is blank.
fn line(value: &Value, field: &str, most: usize) -> Result<Option<String>, String> {
    let text = match &value[field] {
        Value::Null => return Ok(None),
        Value::String(text) => text.trim(),
        _ => return Err(format!("`{field}` must be text.")),
    };
    if text.chars().any(hides) {
        return Err(format!("`{field}` must be on one line, with no hidden characters."));
    }
    if gap(text) {
        return Err(format!("`{field}` has too much blank space in one place."));
    }
    if text.chars().count() > most {
        return Err(format!("`{field}` can have {most} characters at most."));
    }
    Ok(Some(text.to_owned()).filter(|text| !text.is_empty()))
}

fn lines(value: &Value, field: &str, most: usize) -> Result<Vec<String>, String> {
    match &value[field] {
        Value::Null => Ok(Vec::new()),
        Value::Array(items) => items
            .iter()
            .map(|item| line(&serde_json::json!({ field: item }), field, most)?.ok_or(format!("`{field}` has an empty one.")))
            .collect(),
        _ => Err(format!("`{field}` must be a list of texts.")),
    }
}

fn list<'a>(args: &'a Value, field: &str, most: usize) -> Result<&'a Vec<Value>, String> {
    let items = args[field].as_array().filter(|items| !items.is_empty()).ok_or(format!("`{field}` must be a list with at least one in it."))?;
    if items.len() > most {
        return Err(format!("`{field}` can have {most} at most in one call."));
    }
    Ok(items)
}

fn read_hosts(args: &Value) -> Result<Vec<NewHost>, String> {
    known(args, &["hosts"])?;
    let mut names = BTreeSet::new();
    list(args, "hosts", MOST_HOSTS)?
        .iter()
        .map(|given| {
            known(given, &["name", "address", "port", "user", "password", "key", "group", "tags", "jump_host"])?;
            let name = line(given, "name", MOST_NAME)?.ok_or("Every server needs a `name`.")?;
            let wrong = |err: String| format!("Server \"{name}\": {err}");
            if !names.insert(name.to_lowercase()) {
                return Err(wrong("the name is there twice.".into()));
            }
            let address = line(given, "address", 253).map_err(wrong)?.ok_or_else(|| wrong("it needs an `address`.".into()))?;
            if address.chars().any(char::is_whitespace) {
                return Err(wrong("the address can't have spaces.".into()));
            }
            let port = match &given["port"] {
                Value::Null => 22,
                port => port.as_u64().and_then(|port| u16::try_from(port).ok()).filter(|port| *port > 0).ok_or_else(|| wrong("`port` must be a number from 1 to 65535.".into()))?,
            };
            let password = match &given["password"] {
                Value::Null => None,
                Value::String(text) if text.is_empty() => None,
                Value::String(text) if text.len() <= MOST_VALUE => Some(Zeroizing::new(text.clone())),
                _ => return Err(wrong("`password` is not a text Somme can keep.".into())),
            };
            Ok(NewHost {
                user: line(given, "user", MOST_NAME).map_err(wrong)?,
                key: line(given, "key", MOST_NAME).map_err(wrong)?,
                group: line(given, "group", MOST_NAME).map_err(wrong)?,
                tags: lines(given, "tags", MOST_NAME).map_err(wrong)?,
                jump: line(given, "jump_host", MOST_NAME).map_err(wrong)?,
                name: name.clone(),
                address,
                port,
                password,
            })
        })
        .collect()
}

fn read_secrets(args: &Value) -> Result<NewSecrets, String> {
    known(args, &["project", "environments", "agents_may_ask", "secrets"])?;
    let project = line(args, "project", MOST_NAME)?;
    let environments = lines(args, "environments", MOST_NAME)?;
    if let Some(odd) = environments.iter().find(|env| !ENVIRONMENTS.contains(&env.as_str())) {
        return Err(format!("\"{odd}\" is not an environment. Use development, staging or production."));
    }
    match (&project, environments.is_empty()) {
        (Some(_), true) => return Err("`environments` is required with `project`: development, staging or production.".into()),
        (None, false) => return Err("`environments` needs a `project`. Secrets with no project are kept Everywhere.".into()),
        _ => {}
    }
    let agents = match &args["agents_may_ask"] {
        Value::Null => false,
        Value::Bool(on) => *on,
        _ => return Err("`agents_may_ask` must be true or false.".into()),
    };
    let mut names = BTreeSet::new();
    let secrets = list(args, "secrets", MOST_SECRETS)?
        .iter()
        .map(|given| {
            known(given, &["name", "value", "note"])?;
            let name = line(given, "name", MOST_NAME)?.ok_or("Every secret needs a `name`.")?;
            if !is_secret_name(&name) {
                return Err(format!("\"{name}\" can't be a secret's name. Use letters, digits and _, not starting with a digit, like API_KEY."));
            }
            if steers(&name) {
                return Err(format!("{name} can't be added by an agent: shells and tools read it to pick what they run or trust, and secrets are loaded into terminals. Use another name, or ask the user to add it."));
            }
            if !names.insert(name.clone()) {
                return Err(format!("{name} is there twice."));
            }
            let value = given["value"].as_str().filter(|value| !value.is_empty()).ok_or(format!("{name} needs a `value`."))?;
            if value.len() > MOST_VALUE {
                return Err(format!("The value of {name} is over {} KB.", MOST_VALUE / 1024));
            }
            let note = line(given, "note", MOST_NOTE)?.unwrap_or_default();
            // The note is kept in sight, so a value must not end up in it.
            if value.len() >= 4 && note.contains(value) {
                return Err(format!("The note of {name} has its value in it. Take it out."));
            }
            Ok(NewSecret { name, value: Zeroizing::new(value.to_owned()), note })
        })
        .collect::<Result<Vec<_>, String>>()?;
    Ok(NewSecrets { project, environments, agents, secrets })
}

fn read_board(args: &Value) -> Result<NewBoard, String> {
    known(args, &["name", "items"])?;
    let name = line(args, "name", 60)?.ok_or("`name` is required.")?;
    let items = list(args, "items", MOST_ITEMS)?;
    let mut ids = BTreeSet::new();
    for (ix, item) in items.iter().enumerate() {
        let kind = item["kind"].as_str().unwrap_or_default();
        let id = item["id"].as_str().unwrap_or_default();
        let which = if id.is_empty() { format!("Item {}", ix + 1) } else { format!("Item \"{id}\"") };
        if !board_format::KINDS.contains(&kind) {
            return Err(format!("{which} needs a `kind`: {}.", board_format::KINDS.join(", ")));
        }
        // Things name each other by id, and only ones already drawn.
        let named: &[&str] = match kind {
            "arrow" => &["from", "to"],
            "mind" => &["parent"],
            "chart" => &["source"],
            _ => &[],
        };
        for field in named {
            match item[*field].as_str() {
                Some(other) if ids.contains(other) => {}
                Some(other) => return Err(format!("{which}: `{field}` is \"{other}\", and no item before it has that id.")),
                None if kind == "mind" => {}
                None => return Err(format!("{which} needs `{field}`: the id of an item before it.")),
            }
        }
        if !id.is_empty() && !ids.insert(id.to_owned()) {
            return Err(format!("Two items have the id \"{id}\"."));
        }
    }
    Ok(NewBoard { name, items: items.clone() })
}

/// `failed` for a store, in words an agent can pass on.
fn failed(err: AppError) -> String {
    match err {
        AppError::VaultLocked => LOCKED.to_owned(),
        other => other.to_string(),
    }
}

fn count(n: usize, one: &str) -> String {
    if n == 1 { format!("1 {one}") } else { format!("{n} {one}s") }
}

/// Adds servers, secrets or an automation, once the user says yes. `ask`
/// shows a question, and tells whether there was someone to show it to.
/// Boards need the app's window: see [`BoardAsk`].
pub async fn add(services: &Services, agent: &str, what: Add, ask: impl Fn(GuardAsk) -> bool) -> Result<String, String> {
    let ask = async |question: String, details: String| -> Result<(), String> {
        let (answer, answered) = oneshot::channel();
        let sent = ask(GuardAsk {
            who: agent.to_owned(),
            host: String::new(),
            script: details,
            reason: String::new(),
            question: Some(question),
            secrets: None,
            answer,
        });
        if !sent {
            return Err(NO_ONE.to_owned());
        }
        match tokio::time::timeout(ai::ASK_TIMEOUT, answered).await {
            Ok(Ok(true)) => Ok(()),
            Ok(Ok(false)) => Err(DENIED.to_owned()),
            Ok(Err(_)) => Err(NO_ONE.to_owned()),
            Err(_) => Err(NO_ANSWER.to_owned()),
        }
    };
    match what {
        Add::Hosts(hosts) => {
            fit_hosts(services, &hosts).await?;
            ask(format!("Add {}?", count(hosts.len(), "server")), hosts_text(&hosts)).await?;
            add_hosts(services, hosts).await
        }
        Add::Secrets(new) => {
            fit_secrets(&services.secrets.list().await.map_err(failed)?, &new)?;
            let place = place(&new);
            ask(format!("Add {} to {place}?", count(new.secrets.len(), "secret")), secrets_text(services, &new).await?).await?;
            add_secrets(services, new, &place).await
        }
        Add::Automation(args) => {
            let flow = builder::build(&args, &facts(services).await?)?;
            automation_name_free(services, &flow.name).await?;
            ask(format!("Add the automation \u{201c}{}\u{201d}?", flow.name), automation_text(&flow)).await?;
            // Asking took a while: the name may be in use by now.
            automation_name_free(services, &flow.name).await?;
            services.automations.save(AutomationInput { id: None, document: flow.to_json() }).await.map_err(failed)?;
            let mut left: Vec<&str> = Vec::new();
            if waits(&flow) {
                left.push("reads the steps you set up and presses Looks right on each");
            }
            if !flow.scope.is_empty() {
                left.push("approves what it may change");
            }
            let left = if left.is_empty() { String::new() } else { format!(" It does not run until the user {}, in Automations.", left.join(", and ")) };
            Ok(format!("Added the automation \"{}\".{left} To start it yourself, ask them to turn on \"AI agents can run this\" on it.", flow.name))
        }
        Add::Board(_) => Err(NO_ONE.to_owned()),
    }
}

/// Where a server's parts are, by the names an agent gave.
struct Places {
    group: Option<Id>,
    key: Option<Id>,
    jump: Option<Id>,
}

/// Checks new servers against what is saved, and finds their keys, groups
/// and jump hosts. A group that is not there yet has no id.
async fn fit_hosts(services: &Services, new: &[NewHost]) -> Result<Vec<Places>, String> {
    let saved = services.hosts.list().await.map_err(failed)?;
    let keys = services.keys.list().await.map_err(failed)?;
    let groups = services.groups.list().await.map_err(failed)?;
    let named = |host: &HostView, name: &str| host.label.eq_ignore_ascii_case(name);
    new.iter()
        .map(|host| {
            let wrong = |err: String| format!("Server \"{}\": {err}", host.name);
            if saved.iter().any(|other| named(other, &host.name)) {
                return Err(wrong("a server with that name is saved already. Pick another name.".into()));
            }
            let same = saved.iter().find(|other| {
                other.protocol == "ssh" && other.port == host.port && other.address.eq_ignore_ascii_case(&host.address) && other.username == host.user
            });
            if let Some(same) = same {
                return Err(wrong(format!("it is saved already, as \"{}\".", same.label)));
            }
            let key = match &host.key {
                None => None,
                Some(name) => {
                    let mut found = keys.iter().filter(|key| key.label.eq_ignore_ascii_case(name));
                    match (found.next(), found.next()) {
                        (Some(key), None) => Some(key.id),
                        (None, _) => return Err(wrong(format!("the user has no key called \"{name}\" in Somme. Leave `key` out, and the user can pick one."))),
                        (Some(_), Some(_)) => return Err(wrong(format!("the user has more than one key called \"{name}\". Leave `key` out, and the user can pick one."))),
                    }
                }
            };
            let jump = match &host.jump {
                None => None,
                Some(name) => {
                    let found = saved.iter().find(|other| other.protocol == "ssh" && named(other, name));
                    Some(found.ok_or_else(|| wrong(format!("no saved server is called \"{name}\", for `jump_host`. Add that one first.")))?.id)
                }
            };
            let group = host.group.as_ref().and_then(|name| groups.iter().find(|group| group.name.eq_ignore_ascii_case(name))).map(|group| group.id);
            Ok(Places { group, key, jump })
        })
        .collect()
}

/// The servers as the user reads them before saying yes.
fn hosts_text(hosts: &[NewHost]) -> String {
    hosts
        .iter()
        .map(|host| {
            let user = host.user.as_ref().map(|user| format!("{user}@")).unwrap_or_default();
            let mut text = format!("{}\n  {user}{}:{}", host.name, host.address, host.port);
            if host.password.is_some() {
                text.push_str("\n  with a password");
            }
            for (what, value) in [("key", &host.key), ("through", &host.jump), ("group", &host.group)] {
                if let Some(value) = value {
                    text.push_str(&format!("\n  {what}: {value}"));
                }
            }
            if !host.tags.is_empty() {
                text.push_str(&format!("\n  tags: {}", host.tags.join(", ")));
            }
            text
        })
        .collect::<Vec<_>>()
        .join("\n")
}

/// What was kept before something went wrong.
fn partly(added: &[String], err: String) -> String {
    if added.is_empty() { err } else { format!("Added {}, then stopped: {err}", added.join(", ")) }
}

async fn add_hosts(services: &Services, hosts: Vec<NewHost>) -> Result<String, String> {
    let mut added: Vec<String> = Vec::new();
    for host in hosts {
        // Looked up one by one: the one before may have made the group.
        let places = fit_hosts(services, std::slice::from_ref(&host)).await.map_err(|err| partly(&added, err))?.remove(0);
        let group_id = match (places.group, &host.group) {
            (None, Some(name)) => {
                let made = services.groups.save(GroupInput { id: None, name: name.clone(), parent_id: None }).await;
                Some(made.map_err(|err| partly(&added, failed(err)))?.id)
            }
            (found, _) => found,
        };
        let input = HostInput {
            id: None,
            label: host.name.clone(),
            address: host.address,
            port: host.port,
            group_id,
            identity_id: None,
            username: host.user,
            password: host.password.map_or(SecretUpdate::Keep, |password| SecretUpdate::Set(password.to_string())),
            key_id: places.key,
            jump_host_id: places.jump,
            startup_snippet_id: None,
            tags: host.tags,
            color: None,
            protocol: "ssh".into(),
            cert_pin: None,
        };
        services.hosts.save(input).await.map_err(|err| partly(&added, failed(err)))?;
        added.push(host.name);
    }
    Ok(format!(
        "Added {}. Before run_script works on a new server, the user connects to it once in Somme and checks its host key.",
        added.join(", ")
    ))
}

/// Where new secrets go, like "wren · Production, Staging".
fn place(new: &NewSecrets) -> String {
    match &new.project {
        None => "Everywhere".to_owned(),
        Some(project) => {
            let envs: Vec<String> = new.environments.iter().map(|env| format!("{}{}", env[..1].to_uppercase(), &env[1..])).collect();
            format!("{project} \u{b7} {}", envs.join(", "))
        }
    }
}

/// The project new secrets go in, if it is there already.
fn project_of(saved: &SecretsView, new: &NewSecrets) -> Option<Id> {
    let name = new.project.as_ref()?;
    saved.projects.iter().find(|project| project.name.eq_ignore_ascii_case(name)).map(|project| project.id)
}

fn fit_secrets(saved: &SecretsView, new: &NewSecrets) -> Result<Option<Id>, String> {
    let project = project_of(saved, new);
    if new.project.is_some() && project.is_none() {
        return Ok(None);
    }
    let taken = |name: &str| {
        saved.secrets.iter().any(|old| old.name == name && old.project == project && (project.is_none() || old.envs.iter().any(|env| new.environments.contains(env))))
    };
    match new.secrets.iter().find(|secret| taken(&secret.name)) {
        Some(secret) => Err(format!("{} is in {} already. Agents can't change a secret; ask the user to.", secret.name, place(new))),
        None => Ok(project),
    }
}

/// The names of new secrets, never their values. Ones that may be settings
/// come first, so a long list can't hide them.
async fn secrets_text(services: &Services, new: &NewSecrets) -> Result<String, String> {
    let saved = services.secrets.list().await.map_err(failed)?;
    let mut text: Vec<String> = Vec::new();
    if let Some(name) = new.project.as_ref().filter(|_| project_of(&saved, new).is_none()) {
        text.push(format!("Makes a new project: {name}"));
    }
    text.push(if new.agents { "Agents may ask for them later" } else { "Agents may not ask for them later" }.to_owned());
    text.push(String::new());
    let line = |secret: &NewSecret| if secret.note.is_empty() { secret.name.clone() } else { format!("{}  ({})", secret.name, secret.note) };
    let (keys, odd): (Vec<&NewSecret>, Vec<&NewSecret>) = new.secrets.iter().partition(|secret| usual(&secret.name));
    if !odd.is_empty() {
        text.push("Look at these first. They are not called what a secret usually is, and programs in your terminals may read them as settings:".to_owned());
        text.extend(odd.into_iter().map(line));
        if !keys.is_empty() {
            text.push(String::new());
        }
    }
    text.extend(keys.into_iter().map(line));
    Ok(text.join("\n"))
}

async fn add_secrets(services: &Services, new: NewSecrets, place: &str) -> Result<String, String> {
    let saved = services.secrets.list().await.map_err(failed)?;
    let project = match (fit_secrets(&saved, &new)?, &new.project) {
        (None, Some(name)) => {
            let input = SecretProjectInput { id: None, name: name.clone(), folder: None, auto: None };
            Some(services.secrets.save_project(input).await.map_err(failed)?.id)
        }
        (found, _) => found,
    };
    let mut added: Vec<String> = Vec::new();
    for secret in new.secrets {
        let input = SecretInput {
            id: None,
            name: secret.name.clone(),
            value: Some(secret.value.to_string()),
            project,
            envs: new.environments.clone(),
            note: secret.note,
            remind_at: None,
            agents: new.agents,
        };
        services.secrets.save(input).await.map_err(|err| partly(&added, failed(err)))?;
        added.push(secret.name);
    }
    let later = if new.agents {
        "You can name them in run_script's `secrets`; Somme asks the user each time."
    } else {
        "Agents can't ask for them until the user turns on \"Agents may ask for it\" on each."
    };
    Ok(format!("Added {} to {place}. {later}", added.join(", ")))
}

/// What a new automation may use: the saved servers, and the kinds of step
/// that are on.
async fn facts(services: &Services) -> Result<Facts, String> {
    let settings = Settings::load(&services.data_dir);
    let hosts = services.hosts.list().await.map_err(failed)?;
    Ok(Facts {
        hosts: hosts.into_iter().filter(|host| host.protocol == "ssh").map(|host| (host.label, host.tags)).collect(),
        decide: ai::allowed(&settings, Feature::Decide),
        write: ai::allowed(&settings, Feature::Write),
        agent: ai::allowed(&settings, Feature::Agent),
        screen: ai::allowed(&settings, Feature::Computer),
        ..Facts::default()
    })
}

/// How to write the steps of an automation, or the things on a board.
pub fn guide(services: &Services, what: &str) -> Result<String, String> {
    let settings = Settings::load(&services.data_dir);
    match what {
        "automation" => Ok(builder::agent_guide(&Facts {
            decide: ai::allowed(&settings, Feature::Decide),
            write: ai::allowed(&settings, Feature::Write),
            agent: ai::allowed(&settings, Feature::Agent),
            screen: ai::allowed(&settings, Feature::Computer),
            ..Facts::default()
        })),
        "board" => Ok(board_format::for_agents()),
        _ => Err("`what` must be automation or board.".into()),
    }
}

async fn automation_name_free(services: &Services, name: &str) -> Result<(), String> {
    let views = services.automations.list().await.map_err(failed)?;
    let taken = views.iter().filter_map(|view| Automation::from_json(&view.document).ok()).any(|other| other.name.eq_ignore_ascii_case(name));
    if taken { Err(format!("There is an automation called \"{name}\" already. Pick another name.")) } else { Ok(()) }
}

/// Whether it has a step the user must read first: one that runs, changes
/// or sends something. Without one, like only a notification, it can run at
/// once, and the user is not told otherwise.
fn waits(flow: &Automation) -> bool {
    flow.nodes.iter().any(|node| node.ai_wrote)
}

/// A value after its name. Its other lines are set in, so none of them can
/// pass for a line of Somme's own.
fn named(name: &str, value: &str) -> String {
    format!("{name}: {}", value.replace('\n', "\n      "))
}

/// A field's value in words.
fn words(value: &Value) -> String {
    match value {
        Value::Null => "none".to_owned(),
        Value::Bool(on) => if *on { "yes" } else { "no" }.to_owned(),
        Value::Number(n) => n.to_string(),
        Value::String(text) => text.clone(),
        Value::Array(items) => items.iter().map(words).collect::<Vec<_>>().join(", "),
        Value::Object(fields) => fields.iter().map(|(name, value)| format!("{} {}", name.replace('_', " "), words(value))).collect::<Vec<_>>().join("; "),
    }
}

/// A step with every field it is saved with, so none goes unseen: they come
/// from the saved form itself, not from a list kept here.
fn step_text(flow: &Automation, node: &Node, number: usize) -> String {
    let mut text = vec![format!("{number}. {} [{}]", node.title(), node.id)];
    if !node.label.trim().is_empty() {
        text.push(format!("   {}", node.kind.name()));
    }
    let saved = serde_json::to_value(node).unwrap_or_default();
    // Shown above, or set by Somme and not by the agent.
    let told = ["id", "type", "label", "at", "ai_wrote", "by_ai", "mode"];
    let mut fields: Vec<(&String, &Value)> = saved.as_object().into_iter().flatten().filter(|(name, _)| !told.contains(&name.as_str())).collect();
    fields.sort_by_key(|(name, _)| !name.starts_with("host"));
    for (name, value) in fields {
        let shown = match (name.as_str(), &value["tag"]) {
            ("host" | "hosts", Value::String(tag)) if value["names"].is_null() => named("on", &format!("every server tagged {tag}")),
            ("host" | "hosts", Value::String(tag)) => named("on", &format!("{}, and every server tagged {tag}", words(&value["names"]))),
            ("host" | "hosts", _) if value.is_object() => named("on", &words(&value["names"])),
            ("effects", _) => named("the agent says it", &words(value)),
            _ => named(&name.replace('_', " "), &words(value)),
        };
        text.push(format!("   {shown}"));
    }
    let many = node.kind.ports().len() > 1;
    let next = flow.edges.iter().filter(|edge| edge.from == node.id);
    let next: Vec<String> = next.map(|edge| if many { format!("{} \u{2192} {}", edge.port_of(&node.kind), edge.to) } else { edge.to.clone() }).collect();
    if !next.is_empty() {
        text.push(format!("   then: {}", next.join(", ")));
    }
    text.join("\n")
}

/// An automation as the user reads it before saying yes: when it runs and
/// what it may touch first, then every step.
fn automation_text(flow: &Automation) -> String {
    // Taken apart by name, so a field added later can't be left out here
    // unseen. An agent can't give a plan, or let agents start it.
    let Automation { schema: _, id: _, name: _, description, start, inputs, nodes: _, edges: _, plan: _, scope, scope_ok: _ } = flow;
    let Start { schedule, missed, agents: _ } = start;
    let Scope { paths, delete, sends, services, sudo, tools } = scope;
    let mut top: Vec<String> = Vec::new();
    top.push(match schedule.as_deref() {
        Some(when) => {
            let missed = match missed {
                Missed::RunOnce => "once when the computer wakes, if it slept through a run",
                Missed::Skip => "not for runs the computer slept through",
            };
            format!("Runs by itself: {} ({missed})", schedule::words(when))
        }
        None => "Runs only when started".to_owned(),
    });
    if waits(flow) || !flow.scope_approved() {
        top.push("It does not run until you have read its steps".to_owned());
    }
    if !description.is_empty() {
        top.push(named("About", description));
    }
    for Input { name, label, default } in inputs {
        let label = if label.is_empty() { String::new() } else { format!(" ({label})") };
        let default = if default.is_empty() { String::new() } else { format!(", at first \u{201c}{default}\u{201d}") };
        top.push(format!("Asks for {name}{label}{default}"));
    }
    let vault = vault_names(flow);
    if !vault.is_empty() {
        top.push(format!("Uses your vault values: {}", vault.into_iter().collect::<Vec<_>>().join(", ")));
    }
    let may = [
        (paths.join(", "), if *delete { "Wants to change and delete in" } else { "Wants to change files in" }),
        (sends.join(", "), "Wants to send to"),
        (services.join(", "), "Wants to stop or restart"),
        (tools.join(", "), "Wants to use"),
    ];
    top.extend(may.into_iter().filter(|(what, _)| !what.is_empty()).map(|(what, wants)| format!("{wants} {what}")));
    if *sudo {
        top.push("Wants to use sudo".to_owned());
    }
    // In the order they would run.
    let order = dry::dry_run(flow, &Default::default());
    let steps = order.iter().filter_map(|step| flow.node(&step.id)).enumerate().map(|(ix, node)| step_text(flow, node, ix + 1));
    format!("{}\n\n{}", top.join("\n"), steps.collect::<Vec<_>>().join("\n\n"))
}

#[cfg(test)]
mod tests {
    use parking_lot::Mutex;
    use serde_json::json;

    use super::*;

    const PASSWORD: &str = "hunter2-not-shown";

    struct Somme {
        services: Services,
        /// The questions asked, as title and details.
        asked: Mutex<Vec<(String, String)>>,
        _dir: tempfile::TempDir,
    }

    impl Somme {
        async fn open() -> Self {
            let dir = tempfile::tempdir().unwrap();
            let (events, _) = futures::channel::mpsc::unbounded();
            let services = Services::build_at(dir.path().to_owned(), true, events).await.unwrap();
            services.vault.setup("correct horse battery", false).await.unwrap();
            Self { services, asked: Mutex::default(), _dir: dir }
        }

        async fn add(&self, tool: &str, args: Value, says: Option<bool>) -> Result<String, String> {
            let what = Add::read(tool, &args).unwrap()?;
            add(&self.services, "test 1.0", what, |ask| {
                self.asked.lock().push((ask.question.unwrap(), ask.script));
                match says {
                    Some(yes) => ask.answer.send(yes).is_ok(),
                    None => false,
                }
            })
            .await
        }

        fn last(&self) -> (String, String) {
            self.asked.lock().last().cloned().unwrap()
        }
    }

    fn web() -> Value {
        json!({ "hosts": [{ "name": "web", "address": "10.0.0.5", "port": 2222, "user": "deploy", "password": PASSWORD, "group": "Prod", "tags": ["nginx"] }] })
    }

    #[tokio::test]
    async fn a_server_is_added_only_when_the_user_says_yes() {
        let somme = Somme::open().await;
        assert_eq!(somme.add("add_hosts", web(), Some(false)).await.unwrap_err(), DENIED);
        assert_eq!(somme.add("add_hosts", web(), None).await.unwrap_err(), NO_ONE);
        assert!(somme.services.hosts.list().await.unwrap().is_empty());
        assert!(somme.services.groups.list().await.unwrap().is_empty(), "a no leaves no group behind");

        let said = somme.add("add_hosts", web(), Some(true)).await.unwrap();
        assert!(said.starts_with("Added web."), "{said}");
        let (question, details) = somme.last();
        assert_eq!(question, "Add 1 server?");
        assert_eq!(details, "web\n  deploy@10.0.0.5:2222\n  with a password\n  group: Prod\n  tags: nginx");
        let host = somme.services.hosts.all().await.unwrap().remove(0);
        assert_eq!((host.label.as_str(), host.port, host.username.as_deref()), ("web", 2222, Some("deploy")));
        assert_eq!(somme.services.vault.open(host.password.as_ref().unwrap()).unwrap().as_str(), PASSWORD);
        assert_eq!(somme.services.groups.list().await.unwrap()[0].id, host.group_id.unwrap());

        // A second one goes in the group that is there now, through the first.
        let db = json!({ "hosts": [{ "name": "db", "address": "10.0.0.6", "group": "prod", "jump_host": "WEB" }] });
        somme.add("add_hosts", db, Some(true)).await.unwrap();
        assert_eq!(somme.services.groups.list().await.unwrap().len(), 1);
        assert!(somme.services.hosts.all().await.unwrap().iter().any(|h| h.label == "db" && h.jump_host_id == Some(host.id)));
    }

    #[tokio::test]
    async fn servers_that_do_not_fit_are_refused_without_asking() {
        let somme = Somme::open().await;
        somme.add("add_hosts", web(), Some(true)).await.unwrap();
        let asked = somme.asked.lock().len();
        for (host, why) in [
            (json!({ "name": "WEB", "address": "10.0.0.9" }), "saved already"),
            (json!({ "name": "again", "address": "10.0.0.5", "port": 2222, "user": "deploy" }), "as \"web\""),
            (json!({ "name": "x", "address": "a b" }), "spaces"),
            (json!({ "name": "x", "address": "a", "port": 70000 }), "65535"),
            (json!({ "name": "x", "address": "a", "key": "laptop" }), "no key called"),
            (json!({ "name": "x", "address": "a", "jump_host": "nowhere" }), "no saved server"),
            (json!({ "name": "x\n  root@safe:22", "address": "a" }), "one line"),
            (json!({ "name": "x\u{202e}bew", "address": "a" }), "hidden"),
            (json!({ "name": "x", "address": "a", "private_key": "-----BEGIN" }), "no field called \"private_key\""),
            (json!({ "address": "a" }), "`name`"),
        ] {
            let err = somme.add("add_hosts", json!({ "hosts": [host] }), Some(true)).await.unwrap_err();
            assert!(err.contains(why), "{err}");
        }
        assert_eq!(somme.asked.lock().len(), asked, "nobody is asked about what can't be added");
        assert_eq!(somme.services.hosts.list().await.unwrap().len(), 1);
    }

    #[tokio::test]
    async fn secrets_are_added_and_their_values_never_shown() {
        let somme = Somme::open().await;
        let args = json!({ "project": "wren", "environments": ["staging", "production"], "secrets": [
            { "name": "API_KEY", "value": PASSWORD, "note": "from the dashboard" }, { "name": "DB_URL", "value": "postgres://x" }
        ]});
        let said = somme.add("add_secrets", args.clone(), Some(true)).await.unwrap();
        let (question, details) = somme.last();
        assert_eq!(question, "Add 2 secrets to wren \u{b7} Staging, Production?");
        assert!(details.contains("Makes a new project: wren") && details.contains("API_KEY  (from the dashboard)"), "{details}");
        assert!(!format!("{said}{details}").contains(PASSWORD));
        let list = somme.services.secrets.list().await.unwrap();
        assert_eq!((list.projects.len(), list.secrets.len()), (1, 2));
        assert!(list.secrets.iter().all(|secret| !secret.agents), "agents may not ask for them unless that was asked");
        assert_eq!(somme.services.secrets.value(list.secrets[0].id).await.unwrap().as_str(), PASSWORD);

        // A name that may be a setting is put first, under a warning.
        assert!(!details.contains("Look at these first"), "{details}");
        let mixed = json!({ "secrets": [{ "name": "MAIL_TOKEN", "value": "x" }, { "name": "SOME_DIR", "value": "/x", "note": "a folder" }] });
        assert_eq!(somme.add("add_secrets", mixed, Some(false)).await.unwrap_err(), DENIED);
        let warned = somme.last().1;
        assert!(warned.contains("Look at these first.") && warned.ends_with("as settings:\nSOME_DIR  (a folder)\n\nMAIL_TOKEN"), "{warned}");

        // One that is there is not changed, not even with a yes.
        let again = json!({ "project": "WREN", "environments": ["production"], "agents_may_ask": true, "secrets": [{ "name": "API_KEY", "value": "other-value" }] });
        assert!(somme.add("add_secrets", again, Some(true)).await.unwrap_err().contains("already"));
        assert_eq!(somme.services.secrets.value(list.secrets[0].id).await.unwrap().as_str(), PASSWORD);

        // The same name fits in another environment, and Everywhere.
        let dev = json!({ "project": "wren", "environments": ["development"], "agents_may_ask": true, "secrets": [{ "name": "API_KEY", "value": "dev-value" }] });
        somme.add("add_secrets", dev, Some(true)).await.unwrap();
        assert!(somme.last().1.starts_with("Agents may ask for them later"));
        let everywhere = json!({ "secrets": [{ "name": "API_KEY", "value": "any-value" }] });
        somme.add("add_secrets", everywhere, Some(true)).await.unwrap();
        assert_eq!(somme.last().0, "Add 1 secret to Everywhere?");
        assert_eq!(somme.services.secrets.list().await.unwrap().projects.len(), 1);

        for (args, why) in [
            (json!({ "secrets": [{ "name": "1BAD", "value": "x" }] }), "can't be a secret's name"),
            (json!({ "secrets": [{ "name": "OK", "value": "" }] }), "needs a `value`"),
            (json!({ "secrets": [{ "name": "PATH", "value": "/tmp/x" }] }), "can't be added by an agent"),
            (json!({ "secrets": [{ "name": "OK", "value": "x", "note": format!("a{}b", " ".repeat(300)) }] }), "blank space"),
            (json!({ "secrets": [{ "name": "OK", "value": "tell-1234", "note": "it is tell-1234" }] }), "value in it"),
            (json!({ "project": "wren", "secrets": [{ "name": "OK", "value": "x" }] }), "`environments` is required"),
            (json!({ "project": "wren", "environments": ["prod"], "secrets": [{ "name": "OK", "value": "x" }] }), "not an environment"),
        ] {
            let err = somme.add("add_secrets", args, Some(true)).await.unwrap_err();
            assert!(err.contains(why), "{err}");
        }
    }

    #[test]
    fn names_that_steer_a_shell_are_not_secrets() {
        for name in ["PATH", "path", "BASH_ENV", "PROMPT_COMMAND", "LD_PRELOAD", "DYLD_INSERT_LIBRARIES", "GIT_SSH_COMMAND", "NODE_OPTIONS", "PYTHONSTARTUP", "precmd_functions", "https_proxy", "SSH_ASKPASS", "KUBE_EDITOR", "RUSTC_WRAPPER", "RSYNC_RSH", "SVN_SSH", "LUA_INIT_5_4", "ERL_AFLAGS", "CFLAGS", "BUNDLE_GEMFILE", "XDG_CONFIG_HOME", "ANTHROPIC_BASE_URL", "AWS_ENDPOINT_URL_S3"] {
            assert!(is_secret_name(name) && steers(name), "{name}");
        }
        for name in ["API_KEY", "DB_URL", "GIT_TOKEN", "GITHUB_TOKEN", "LD_SDK_KEY", "SSH_PASSWORD", "NODE_ENV", "NPM_TOKEN", "DATABASE_PATH", "USERNAME", "AWS_SECRET_ACCESS_KEY"] {
            assert!(!steers(name), "{name}");
        }
        assert!(["API_KEY", "GITHUB_TOKEN", "KEY", "sentry_dsn", "DB_URL"].iter().all(|name| usual(name)));
        assert!(["NODE_ENV", "DATABASE_PATH", "MONKEY", "MY_URL"].iter().all(|name| !usual(name)));
    }

    /// Everything an agent gives is either in what the user reads, or refused.
    #[tokio::test]
    async fn an_automation_is_shown_whole_or_refused() {
        let somme = Somme::open().await;
        somme.add("add_hosts", web(), Some(true)).await.unwrap();
        let args = json!({
            "name": "All of it", "description": "First line\n2. Notify [fake]", "schedule": "@daily", "missed": "skip",
            "inputs": [{ "name": "branch", "label": "Which branch", "default": "main" }],
            "steps": [
                { "id": "post", "type": "http", "label": "Say hi", "method": "POST", "url": "https://example.com/hook", "headers": "X-One: 1\nX-Two: 2", "body": "body-text", "retries": 3, "retry_wait_seconds": 7 },
                { "id": "clean", "type": "local", "command": "echo one\n9. Fake [fake]\n\tx", "dir": "~/app", "check": "check-text", "preview": "preview-text", "timeout_seconds": 41, "effects": { "writes": ["~/app/out"], "undo": "undo-text" } },
                { "id": "get", "type": "copy", "host": { "names": ["web"], "tag": "nginx" }, "direction": "download", "local": "~/a.txt", "remote": "/b.txt" },
                { "id": "ok", "type": "ask", "title": "Go on?", "message": "message-text" }
            ],
            "lines": [{ "from": "post", "to": "clean" }, { "from": "post", "to": "ok", "port": "failed" }, { "from": "clean", "to": "get" }],
            "scope": { "paths": ["~/app/out"], "sends": ["example.com"], "services": ["nginx"], "sudo": true, "tools": ["mcp__x__y"] }
        });
        somme.add("add_automation", args, Some(true)).await.unwrap();
        let text = somme.last().1;
        for shown in [
            "Runs by itself: ", "slept through", "About: First line\n      2. Notify [fake]", "Asks for branch (Which branch), at first \u{201c}main\u{201d}", "Wants to change files in ~/app/out",
            "Wants to send to example.com", "Wants to stop or restart nginx", "Wants to use mcp__x__y", "Wants to use sudo", "1. Say hi [post]\n   HTTP request", "url: https://example.com/hook",
            "headers: X-One: 1\n      X-Two: 2", "body: body-text", "retries: 3", "retry wait seconds: 7", "then: ok \u{2192} clean, failed \u{2192} ok", "command: echo one\n      9. Fake [fake]\n      \tx",
            "dir: ~/app", "check: check-text", "preview: preview-text", "timeout seconds: 41", "the agent says it: writes ~/app/out; undo undo-text", "on: web, and every server tagged nginx",
            "local: ~/a.txt", "remote: /b.txt", "direction: download", "message: message-text",
        ] {
            assert!(text.contains(shown), "{shown} in:\n{text}");
        }

        let step = |step: Value| json!({ "name": "X", "steps": [step] });
        for (args, why) in [
            (step(json!({ "id": "a", "type": "local", "command": "ls \u{202e}x" })), "`command` can't have hidden"),
            (step(json!({ "id": "a", "type": "local", "command": format!("ls{}rm x", "\n".repeat(40)) })), "blank space"),
            (step(json!({ "id": "a", "type": "local", "command": "ls", "label": "One\nTwo" })), "`label` must be on one line"),
            (step(json!({ "id": "a", "type": "local", "command": "ls", "effects": { "writes": ["a\nb"] } })), "`writes` must be on one line"),
            (step(json!({ "id": "a", "type": "local", "command": "ls", "sudo": true })), "`sudo`"),
            (step(json!({ "id": "a", "type": "local", "command": "rm x", "mode": "do" })), "`mode`"),
            (step(json!({ "id": "a", "type": "local", "command": "ls", "effects": { "nothing": true } })), "`effects.nothing`"),
            (json!({ "name": "X", "steps": [{ "id": "a", "type": "local", "command": "ls" }], "scope": { "paths": ["~/a"], "tools": ["*"] } }), "`scope.tools`"),
            (json!({ "name": "X", "steps": [{ "id": "a", "type": "local", "command": "ls" }], "inputs": [{ "label": "no name" }] }), "`inputs`"),
            (json!({ "name": "X", "steps": [{ "id": "a", "type": "local", "command": "ls" }], "lines": [{ "from": "a", "to": "a", "when": "x" }] }), "`when`"),
        ] {
            let before = somme.asked.lock().len();
            let err = somme.add("add_automation", args, Some(true)).await.unwrap_err();
            assert!(err.contains(why), "{why} in {err}");
            assert_eq!(somme.asked.lock().len(), before);
        }
    }

    #[tokio::test]
    async fn an_automation_is_added_marked_and_can_not_run_before_it_is_read() {
        let somme = Somme::open().await;
        somme.add("add_hosts", web(), Some(true)).await.unwrap();
        let args = json!({
            "name": "Disk check",
            "schedule": "0 * * * *",
            "steps": [
                { "id": "check", "type": "command", "hosts": { "names": ["web"] }, "command": "df -h /" },
                { "id": "clean", "type": "command", "hosts": { "names": ["web"] }, "command": "rm -rf /var/tmp/old" },
                { "id": "tell", "type": "http", "method": "POST", "url": "https://example.com/hook", "headers": "Authorization: {{vault.HOOK}}" }
            ],
            "lines": [{ "from": "check", "to": "clean" }, { "from": "check", "to": "tell", "port": "failed" }],
            "scope": { "paths": ["/var/tmp/old"], "delete": true, "sends": ["example.com"] }
        });
        assert_eq!(somme.add("add_automation", args.clone(), Some(false)).await.unwrap_err(), DENIED);
        assert!(somme.services.automations.list().await.unwrap().is_empty());
        let said = somme.add("add_automation", args.clone(), Some(true)).await.unwrap();
        assert!(said.contains("does not run until") && said.contains("approves"), "{said}");
        let (question, details) = somme.last();
        assert_eq!(question, "Add the automation \u{201c}Disk check\u{201d}?");
        for shown in ["Runs by itself: ", "Uses your vault values: HOOK", "Wants to change and delete in /var/tmp/old", "rm -rf /var/tmp/old", "https://example.com/hook"] {
            assert!(details.contains(shown), "{shown} in {details}");
        }
        let saved = somme.services.automations.list().await.unwrap().remove(0);
        let flow = Automation::from_json(&saved.document).unwrap();
        assert!(flow.nodes.iter().all(|node| node.ai_wrote) && !flow.scope_approved() && !flow.start.agents);
        assert!(!somme_automation::schema::problems(&flow).is_empty(), "Somme starts nothing with a problem");
        assert!(somme.add("add_automation", args, Some(true)).await.unwrap_err().contains("Pick another name"));

        // One that only tells the user something waits for nothing, and says no other.
        let tells = json!({ "name": "Stand up", "schedule": "@hourly", "steps": [{ "id": "tell", "type": "notify", "title": "Stand up" }] });
        let said = somme.add("add_automation", tells, Some(true)).await.unwrap();
        assert!(!said.contains("does not run") && !somme.last().1.contains("does not run"), "{said}");
        let documents = somme.services.automations.list().await.unwrap();
        let tells = documents.iter().map(|view| Automation::from_json(&view.document).unwrap()).find(|flow| flow.name == "Stand up").unwrap();
        assert!(somme_automation::schema::problems(&tells).is_empty());
    }

    #[tokio::test]
    async fn automations_that_do_not_fit_say_why() {
        let somme = Somme::open().await;
        let step = |step: Value| json!({ "name": "X", "steps": [step] });
        for (args, why) in [
            (json!({ "name": "X", "steps": [] }), "at least one step"),
            (step(json!({ "type": "local", "command": "ls" })), "needs an \"id\""),
            (step(json!({ "id": "Check-Disk", "type": "local", "command": "ls" })), "can't be a step's id"),
            (step(json!({ "id": "a", "type": "teleport" })), "no \"teleport\" step"),
            (step(json!({ "id": "a", "type": "local", "command": "" })), "no command"),
            (step(json!({ "id": "a", "type": "command", "hosts": { "names": ["db-9"] }, "command": "ls" })), "db-9"),
            (json!({ "name": "X", "schedule": "often", "steps": [{ "id": "a", "type": "local", "command": "ls" }] }), ""),
            (json!({ "name": "X", "steps": [{ "id": "a", "type": "local", "command": "ls" }], "lines": [{ "from": "a", "to": "b" }] }), "no step \"b\""),
            (json!({ "name": "X", "agents": true, "steps": [{ "id": "a", "type": "local", "command": "ls" }] }), "no field called \"agents\""),
        ] {
            let err = somme.add("add_automation", args, Some(true)).await.unwrap_err();
            assert!(err.contains(why), "{err}");
        }
        assert!(somme.asked.lock().is_empty());
    }

    #[tokio::test]
    async fn nothing_is_added_while_somme_is_locked() {
        let somme = Somme::open().await;
        somme.services.vault.lock().await.unwrap();
        let secret = json!({ "secrets": [{ "name": "A", "value": "x" }] });
        assert_eq!(somme.add("add_secrets", secret, Some(true)).await.unwrap_err(), LOCKED);
        assert!(somme.asked.lock().is_empty());
    }

    #[test]
    fn a_board_is_checked_before_it_is_drawn() {
        let read = |args: Value| match Add::read("add_board", &args).unwrap() {
            Ok(Add::Board(board)) => Ok(board),
            Ok(_) => unreachable!(),
            Err(err) => Err(err),
        };
        let good = json!({ "name": "Plan", "items": [
            { "id": "a", "kind": "sticky", "text": "One" }, { "id": "b", "kind": "shape", "text": "Two" }, { "kind": "arrow", "from": "a", "to": "b" }, { "id": "m", "kind": "mind", "text": "Top" }
        ]});
        assert_eq!(read(good).unwrap().items.len(), 4);
        for (items, why) in [
            (json!([]), "at least one"),
            (json!([{ "id": "a", "kind": "video" }]), "needs a `kind`"),
            (json!([{ "id": "a", "kind": "text" }, { "id": "a", "kind": "text" }]), "Two items"),
            (json!([{ "id": "a", "kind": "text" }, { "kind": "arrow", "from": "a", "to": "z" }]), "\"z\""),
            (json!([{ "kind": "chart" }]), "needs `source`"),
        ] {
            assert!(read(json!({ "name": "Plan", "items": items })).unwrap_err().contains(why));
        }
        assert!(read(json!({ "items": [{ "kind": "text" }] })).unwrap_err().contains("`name`"));
    }

    #[tokio::test]
    async fn the_guide_tells_both_formats() {
        let somme = Somme::open().await;
        let steps = guide(&somme.services, "automation").unwrap();
        assert!(steps.contains("- command:") && steps.contains("give a `schedule`") && !steps.contains("set_start"), "{steps}");
        assert!(guide(&somme.services, "board").unwrap().contains("- sticky:"));
        assert!(guide(&somme.services, "note").is_err());
    }
}
