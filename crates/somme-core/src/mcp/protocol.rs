//! MCP messages: JSON-RPC in, answers out. Agents get `list_hosts` and
//! `run_script`, and the automations the user lets them run:
//! `list_automations`, `run_automation` and `automation_status`. With
//! `add_hosts`, `add_secrets`, `add_automation` and `add_board` they add to
//! what the user has.

use std::collections::BTreeMap;
use std::time::Duration;

use async_trait::async_trait;
use serde::Serialize;
use serde_json::{Value, json};
use somme_application::services::ENVIRONMENTS;

use super::adds::{Add, MOST_HOSTS, MOST_ITEMS, MOST_SECRETS};

/// Newest first. An agent asking for another one gets the newest.
const VERSIONS: &[&str] = &["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];
const DEFAULT_TIMEOUT: u64 = 120;
const MAX_TIMEOUT: u64 = 60 * 60;
const MAX_SCRIPT: usize = 1024 * 1024;

const INSTRUCTIONS: &str = "Somme is the user's SSH app. list_hosts shows the servers they saved; \
run_script runs a shell script on one of them over SSH and returns the exit code and output. \
Scripts run without a terminal and get no input, so use non-interactive flags (for example `sudo -n`, `apt-get -y`). \
Somme writes every script to a log the user can see. \
list_automations shows the automations the user lets agents start; run_automation starts one and automation_status tells how it went. \
list_secrets shows the names of secrets the user lets agents ask for. To use them, name them in run_script's `secrets`: \
Somme asks the user, then sets them as environment variables for that script only. \
Their values show as ‹NAME› in the output. \
add_hosts, add_secrets and add_automation save something new for the user, who is asked first. add_board draws a board in a new tab. \
Nothing the user has can be changed or deleted. Call format_guide before add_automation or add_board.";

/// The longest run_automation waits for a run to end.
const MAX_WAIT: u64 = 10 * 60;

/// A saved server, as agents see it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct HostInfo {
    pub id: String,
    pub name: String,
    pub address: String,
    pub port: u16,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub user: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub group: Option<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub tags: Vec<String>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct ScriptRun {
    pub exit_status: Option<u32>,
    pub exit_signal: Option<String>,
    pub timed_out: bool,
    pub stdout: String,
    pub stderr: String,
    pub seconds: f64,
}

/// A secret agents may ask for, by name. Never its value.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct SecretInfo {
    pub name: String,
    /// Its project; none is Everywhere, kept for every project.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub project: Option<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub environments: Vec<String>,
}

/// Secrets an agent wants set for a script: names, from a project's
/// environment or from Everywhere.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SecretWant {
    pub names: Vec<String>,
    pub project: Option<String>,
    pub environment: Option<String>,
    /// The connection that asks, for what the user said Always to.
    pub session: u64,
}

/// The most secrets one script may ask for.
const MAX_SECRETS: usize = 20;

/// An automation agents may start.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct AutomationInfo {
    pub id: String,
    pub name: String,
    #[serde(skip_serializing_if = "String::is_empty")]
    pub description: String,
    /// Each input's name and default.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub inputs: BTreeMap<String, String>,
}

/// What the tools reach: the saved servers and SSH. Errors are written for
/// the agent to read.
#[async_trait]
pub trait Backend: Send + Sync {
    async fn hosts(&self) -> Result<Vec<HostInfo>, String>;
    /// Runs a script; with `secrets`, after the user lets the agent have
    /// them, set in its environment and hidden in its output.
    async fn run(&self, agent: &str, host: &HostInfo, script: &str, timeout: Duration, secrets: Option<&SecretWant>) -> Result<ScriptRun, String>;

    /// The secrets the user lets agents ask for.
    async fn secrets(&self) -> Result<Vec<SecretInfo>, String> {
        Ok(Vec::new())
    }

    /// Adds something, once the user lets the agent. Says what was added.
    async fn add(&self, _agent: &str, _what: Add) -> Result<String, String> {
        Err("Nothing can be added here.".into())
    }

    /// How an automation or a board is written.
    fn guide(&self, _what: &str) -> Result<String, String> {
        Err("There is no guide here.".into())
    }

    /// The automations the user lets agents start.
    async fn automations(&self) -> Result<Vec<AutomationInfo>, String> {
        Ok(Vec::new())
    }

    /// Starts one and gives the run's id.
    async fn run_automation(&self, _agent: &str, _id: &str, _inputs: BTreeMap<String, String>) -> Result<String, String> {
        Err("Automations are not available here.".into())
    }

    /// Whether a run ended, and how it went, as text.
    async fn automation_status(&self, _run: &str) -> Result<(bool, String), String> {
        Err("Automations are not available here.".into())
    }
}

/// One agent's connection.
pub struct Session {
    agent: parking_lot::Mutex<Option<String>>,
    /// This connection's own number. An agent picks its name, so only the
    /// connection itself can hold what the user said Always to.
    id: u64,
}

impl Default for Session {
    fn default() -> Self {
        static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);
        Self { agent: parking_lot::Mutex::default(), id: NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed) }
    }
}

impl Session {
    /// The agent's name and version, as it gave them.
    pub fn agent(&self) -> String {
        self.agent.lock().clone().unwrap_or_else(|| "unknown agent".to_owned())
    }

    /// The answer to one message or a batch. Notifications get none.
    pub async fn handle(&self, backend: &dyn Backend, message: Value) -> Option<Value> {
        match message {
            Value::Array(batch) if !batch.is_empty() => {
                let mut answers = Vec::new();
                for message in batch {
                    answers.extend(self.handle_one(backend, message).await);
                }
                (!answers.is_empty()).then_some(Value::Array(answers))
            }
            message => self.handle_one(backend, message).await,
        }
    }

    async fn handle_one(&self, backend: &dyn Backend, message: Value) -> Option<Value> {
        let Some(fields) = message.as_object() else {
            return Some(error(Value::Null, -32600, "Invalid request"));
        };
        let id = fields.get("id").cloned();
        let Some(method) = fields.get("method").and_then(Value::as_str) else {
            // An answer to a request; this server sends none.
            if fields.contains_key("result") || fields.contains_key("error") {
                return None;
            }
            return Some(error(id.unwrap_or(Value::Null), -32600, "Invalid request"));
        };
        // Notifications, like `notifications/initialized`, need nothing back.
        let id = id?;
        let params = fields.get("params").cloned().unwrap_or(Value::Null);
        let result = match method {
            "initialize" => Ok(self.initialize(&params)),
            "ping" => Ok(json!({})),
            "tools/list" => Ok(json!({ "tools": tools() })),
            "tools/call" => self.call(backend, &params).await,
            _ => Err((-32601, format!("Method not found: {method}"))),
        };
        Some(match result {
            Ok(result) => json!({ "jsonrpc": "2.0", "id": id, "result": result }),
            Err((code, message)) => error(id, code, &message),
        })
    }

    fn initialize(&self, params: &Value) -> Value {
        let client = &params["clientInfo"];
        let name = client["name"].as_str().unwrap_or("unknown agent");
        let agent = match client["version"].as_str() {
            Some(version) => format!("{name} {version}"),
            None => name.to_owned(),
        };
        // Names show in the log and in what Somme asks, so they stay short,
        // on one line, and as they read.
        *self.agent.lock() = Some(agent.chars().filter(|c| !super::adds::hides(*c)).take(80).collect());
        let asked = params["protocolVersion"].as_str().unwrap_or_default();
        let version = VERSIONS.iter().find(|v| **v == asked).unwrap_or(&VERSIONS[0]);
        json!({
            "protocolVersion": version,
            "capabilities": { "tools": { "listChanged": false } },
            "serverInfo": { "name": "somme", "title": "Somme", "version": env!("CARGO_PKG_VERSION") },
            "instructions": INSTRUCTIONS,
        })
    }

    async fn call(&self, backend: &dyn Backend, params: &Value) -> Result<Value, (i64, String)> {
        let args = &params["arguments"];
        match params["name"].as_str().unwrap_or_default() {
            "list_hosts" => Ok(tool_result(list_hosts(backend).await)),
            "list_secrets" => Ok(tool_result(list_secrets(backend).await)),
            "run_script" => Ok(tool_result(self.run_script(backend, args).await)),
            "list_automations" => Ok(tool_result(list_automations(backend).await)),
            "run_automation" => Ok(tool_result(self.run_automation(backend, args).await)),
            "automation_status" => Ok(tool_result(automation_status(backend, args).await)),
            "format_guide" => Ok(tool_result(backend.guide(args["what"].as_str().unwrap_or_default()))),
            other => match Add::read(other, args) {
                Some(Ok(what)) => Ok(tool_result(backend.add(&self.agent(), what).await)),
                Some(Err(wrong)) => Ok(tool_result(Err(wrong))),
                None => Err((-32602, format!("Unknown tool: {other}"))),
            },
        }
    }

    async fn run_script(&self, backend: &dyn Backend, args: &Value) -> Result<String, String> {
        let wanted = args["host"].as_str().map(str::trim).filter(|h| !h.is_empty());
        let wanted = wanted.ok_or("`host` is required: a server's name or id from list_hosts.")?;
        let script = args["script"].as_str().filter(|s| !s.trim().is_empty()).ok_or("`script` is required.")?;
        if script.len() > MAX_SCRIPT {
            return Err(format!("The script is over {} KB. Send a shorter one.", MAX_SCRIPT / 1024));
        }
        let seconds = match &args["timeout_seconds"] {
            Value::Null => DEFAULT_TIMEOUT,
            value => value
                .as_u64()
                .filter(|s| (1..=MAX_TIMEOUT).contains(s))
                .ok_or(format!("`timeout_seconds` must be a whole number from 1 to {MAX_TIMEOUT}."))?,
        };
        let secrets = secret_want(args)?.map(|want| SecretWant { session: self.id, ..want });
        let hosts = backend.hosts().await?;
        let host = resolve(&hosts, wanted)?;
        let run = backend.run(&self.agent(), host, script, Duration::from_secs(seconds), secrets.as_ref()).await?;
        Ok(report(&run, seconds))
    }
}

impl Session {
    async fn run_automation(&self, backend: &dyn Backend, args: &Value) -> Result<String, String> {
        let wanted = args["automation"].as_str().map(str::trim).filter(|a| !a.is_empty());
        let wanted = wanted.ok_or("`automation` is required: a name or id from list_automations.")?;
        let mut inputs = BTreeMap::new();
        match &args["inputs"] {
            Value::Null => {}
            Value::Object(fields) => {
                for (name, value) in fields {
                    let text = match value {
                        Value::String(text) => text.clone(),
                        Value::Null => String::new(),
                        other => other.to_string(),
                    };
                    inputs.insert(name.clone(), text);
                }
            }
            _ => return Err("`inputs` must be an object of names to values.".into()),
        }
        let wait = match &args["wait_seconds"] {
            Value::Null => 0,
            value => value.as_u64().filter(|s| *s <= MAX_WAIT).ok_or(format!("`wait_seconds` must be a whole number from 0 to {MAX_WAIT}."))?,
        };
        let automations = backend.automations().await?;
        let automation = automations
            .iter()
            .find(|a| a.id == wanted)
            .or_else(|| automations.iter().find(|a| a.name.eq_ignore_ascii_case(wanted)))
            .ok_or(format!("No automation agents may run is called \"{wanted}\". Call list_automations to see them."))?;
        if let Some(unknown) = inputs.keys().find(|name| !automation.inputs.contains_key(*name)) {
            return Err(format!("\"{}\" has no input called \"{unknown}\".", automation.name));
        }
        let run = backend.run_automation(&self.agent(), &automation.id, inputs).await?;
        let began = std::time::Instant::now();
        while began.elapsed().as_secs() < wait {
            let (done, text) = backend.automation_status(&run).await?;
            if done {
                return Ok(text);
            }
            tokio::time::sleep(Duration::from_millis(500)).await;
        }
        Ok(format!("Started run {run} of \"{}\". Call automation_status with this run id to see how it goes.", automation.name))
    }
}

async fn list_automations(backend: &dyn Backend) -> Result<String, String> {
    let automations = backend.automations().await?;
    if automations.is_empty() {
        return Ok("The user has not let agents run any automation. They can turn on \"AI agents can run this\" on one in Somme.".to_owned());
    }
    serde_json::to_string_pretty(&automations).map_err(|err| err.to_string())
}

async fn automation_status(backend: &dyn Backend, args: &Value) -> Result<String, String> {
    let run = args["run"].as_str().map(str::trim).filter(|r| !r.is_empty()).ok_or("`run` is required: the run id run_automation gave.")?;
    Ok(backend.automation_status(run).await?.1)
}

/// The secrets run_script asks for, if any.
fn secret_want(args: &Value) -> Result<Option<SecretWant>, String> {
    let names = match &args["secrets"] {
        Value::Null => return Ok(None),
        Value::Array(names) => names
            .iter()
            .map(|name| name.as_str().map(str::trim).filter(|n| !n.is_empty()).map(str::to_owned))
            .collect::<Option<Vec<String>>>()
            .ok_or("`secrets` must be a list of names from list_secrets.")?,
        _ => return Err("`secrets` must be a list of names from list_secrets.".into()),
    };
    if names.is_empty() {
        return Ok(None);
    }
    if names.len() > MAX_SECRETS {
        return Err(format!("Ask for at most {MAX_SECRETS} secrets at once."));
    }
    let text = |key: &str| args[key].as_str().map(str::trim).filter(|t| !t.is_empty()).map(str::to_owned);
    let project = text("secrets_project");
    let environment = text("secrets_environment");
    if project.is_some() && environment.is_none() {
        return Err("`secrets_environment` is required with `secrets_project`: development, staging or production.".into());
    }
    Ok(Some(SecretWant { names, project, environment, session: 0 }))
}

async fn list_secrets(backend: &dyn Backend) -> Result<String, String> {
    let secrets = backend.secrets().await?;
    if secrets.is_empty() {
        return Ok("The user has not let agents ask for any secret. They can turn on \"Agents may ask for it\" on one in Somme's Secrets.".to_owned());
    }
    serde_json::to_string_pretty(&secrets).map_err(|err| err.to_string())
}

async fn list_hosts(backend: &dyn Backend) -> Result<String, String> {
    let hosts = backend.hosts().await?;
    if hosts.is_empty() {
        return Ok("No servers are saved in Somme yet.".to_owned());
    }
    serde_json::to_string_pretty(&hosts).map_err(|err| err.to_string())
}

/// The host an agent means: by id, else by name, else by address.
fn resolve<'a>(hosts: &'a [HostInfo], wanted: &str) -> Result<&'a HostInfo, String> {
    if let Some(host) = hosts.iter().find(|h| h.id == wanted) {
        return Ok(host);
    }
    let named: Vec<&HostInfo> = hosts.iter().filter(|h| h.name.eq_ignore_ascii_case(wanted)).collect();
    let found = if named.is_empty() {
        hosts.iter().filter(|h| h.address.eq_ignore_ascii_case(wanted)).collect()
    } else {
        named
    };
    match found.as_slice() {
        [one] => Ok(one),
        [] => Err(format!("No saved server is called \"{wanted}\". Call list_hosts to see them.")),
        many => Err(format!(
            "{} servers are called \"{wanted}\". Use one of these ids: {}",
            many.len(),
            many.iter().map(|h| h.id.as_str()).collect::<Vec<_>>().join(", ")
        )),
    }
}

fn report(run: &ScriptRun, timeout: u64) -> String {
    let mut text = if run.timed_out {
        format!("Stopped: the script ran past its {timeout} s limit.")
    } else if let Some(code) = run.exit_status {
        format!("Exit code {code}.")
    } else if let Some(signal) = &run.exit_signal {
        format!("Stopped by signal {signal}.")
    } else {
        "The server did not say how the script ended.".to_owned()
    };
    text.push_str(&format!(" Took {:.1} s.", run.seconds));
    for (name, output) in [("stdout", &run.stdout), ("stderr", &run.stderr)] {
        if !output.is_empty() {
            text.push_str(&format!("\n\n{name}:\n{output}"));
        }
    }
    if run.stdout.is_empty() && run.stderr.is_empty() {
        text.push_str("\n\n(no output)");
    }
    text
}

fn tool_result(result: Result<String, String>) -> Value {
    let (text, failed) = match result {
        Ok(text) => (text, false),
        Err(text) => (text, true),
    };
    json!({ "content": [{ "type": "text", "text": text }], "isError": failed })
}

fn tools() -> Value {
    json!([
        {
            "name": "list_hosts",
            "title": "List servers",
            "description": "Lists the SSH servers saved in Somme: name, id, address, user, group and tags. Pass a server's name or id to run_script.",
            "inputSchema": { "type": "object", "properties": {}, "additionalProperties": false },
            "annotations": { "readOnlyHint": true, "openWorldHint": false }
        },
        {
            "name": "run_script",
            "title": "Run a script on a server",
            "description": "Runs a shell script on a saved server over SSH with the user's login shell, without a terminal and with no input. Returns the exit code, stdout and stderr; very long output is cut in the middle. Somme logs every script for the user.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "host": { "type": "string", "description": "The server's name or id, from list_hosts." },
                    "script": { "type": "string", "description": "The shell script to run." },
                    "timeout_seconds": {
                        "type": "integer",
                        "minimum": 1,
                        "maximum": MAX_TIMEOUT,
                        "default": DEFAULT_TIMEOUT,
                        "description": "Stop the script after this many seconds."
                    },
                    "secrets": {
                        "type": "array",
                        "items": { "type": "string" },
                        "maxItems": MAX_SECRETS,
                        "description": "Names of secrets from list_secrets to set as environment variables for this script. Somme asks the user first. Use them as $NAME; their values show as ‹NAME› in the output."
                    },
                    "secrets_project": { "type": "string", "description": "The project the secrets are in, from list_secrets. Leave it out for secrets kept Everywhere." },
                    "secrets_environment": { "type": "string", "enum": ["development", "staging", "production"], "description": "The project's environment to take them from." }
                },
                "required": ["host", "script"],
                "additionalProperties": false
            },
            "annotations": { "readOnlyHint": false, "destructiveHint": true, "openWorldHint": true }
        },
        {
            "name": "list_secrets",
            "title": "List secrets",
            "description": "Lists the names of secrets the user lets agents ask for, with their project and environments. Never their values. Name them in run_script's `secrets` to have them set for a script.",
            "inputSchema": { "type": "object", "properties": {}, "additionalProperties": false },
            "annotations": { "readOnlyHint": true, "openWorldHint": false }
        },
        {
            "name": "list_automations",
            "title": "List automations",
            "description": "Lists the Somme automations the user lets agents start: id, name, what it does and its inputs with their defaults.",
            "inputSchema": { "type": "object", "properties": {}, "additionalProperties": false },
            "annotations": { "readOnlyHint": true, "openWorldHint": false }
        },
        {
            "name": "run_automation",
            "title": "Run an automation",
            "description": "Starts one of the user's automations, from list_automations. Its steps run as the user built them, checked by the user's guard rules. Gives a run id for automation_status, or the result when it ends within wait_seconds.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "automation": { "type": "string", "description": "The automation's name or id, from list_automations." },
                    "inputs": { "type": "object", "additionalProperties": { "type": "string" }, "description": "Values for its inputs, by name. Missing ones use their defaults." },
                    "wait_seconds": { "type": "integer", "minimum": 0, "maximum": MAX_WAIT, "default": 0, "description": "Wait this long for the run to end and give its result." }
                },
                "required": ["automation"],
                "additionalProperties": false
            },
            "annotations": { "readOnlyHint": false, "destructiveHint": true, "openWorldHint": true }
        },
        {
            "name": "automation_status",
            "title": "How an automation run went",
            "description": "Tells whether a run started by run_automation is still going, and what each step said.",
            "inputSchema": {
                "type": "object",
                "properties": { "run": { "type": "string", "description": "The run id from run_automation." } },
                "required": ["run"],
                "additionalProperties": false
            },
            "annotations": { "readOnlyHint": true, "openWorldHint": false }
        },
        {
            "name": "add_hosts",
            "title": "Add servers",
            "description": "Saves new SSH servers in Somme. Somme shows them to the user first, who allows or denies them. A name or login that is saved already is refused. Before run_script works on a new server, the user connects to it once and checks its host key.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "hosts": {
                        "type": "array",
                        "minItems": 1,
                        "maxItems": MOST_HOSTS,
                        "items": {
                            "type": "object",
                            "properties": {
                                "name": { "type": "string", "description": "What the user calls it, like web-1." },
                                "address": { "type": "string", "description": "Its host name or IP address." },
                                "port": { "type": "integer", "minimum": 1, "maximum": 65535, "default": 22 },
                                "user": { "type": "string", "description": "The user name to log in with." },
                                "password": { "type": "string", "description": "Kept locked with the user's master password. Leave it out when a key is used, or when you don't have it: the user can type it in." },
                                "key": { "type": "string", "description": "The name of an SSH key the user has in Somme." },
                                "group": { "type": "string", "description": "The group to show it in. Made when it is not there." },
                                "tags": { "type": "array", "items": { "type": "string" } },
                                "jump_host": { "type": "string", "description": "The name of a saved server to connect through." }
                            },
                            "required": ["name", "address"],
                            "additionalProperties": false
                        }
                    }
                },
                "required": ["hosts"],
                "additionalProperties": false
            },
            "annotations": { "readOnlyHint": false, "destructiveHint": false, "openWorldHint": false }
        },
        {
            "name": "add_secrets",
            "title": "Add secrets",
            "description": "Saves new secrets, like API keys, in Somme's Secrets, locked with the user's master password. Somme shows the user their names first, never the values. One that is there already is refused, not changed. Give them all in one call, so the user is asked once.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "project": { "type": "string", "description": "The project they are for. Made when it is not there. Leave it out to keep them Everywhere, for every project." },
                    "environments": { "type": "array", "items": { "type": "string", "enum": ENVIRONMENTS }, "description": "The project's environments they are for. Required with `project`." },
                    "agents_may_ask": { "type": "boolean", "default": false, "description": "Let agents ask for these in run_script later. The user is asked each time." },
                    "secrets": {
                        "type": "array",
                        "minItems": 1,
                        "maxItems": MOST_SECRETS,
                        "items": {
                            "type": "object",
                            "properties": {
                                "name": { "type": "string", "description": "Letters, digits and _, like API_KEY." },
                                "value": { "type": "string" },
                                "note": { "type": "string", "description": "What it is for. Never the value." }
                            },
                            "required": ["name", "value"],
                            "additionalProperties": false
                        }
                    }
                },
                "required": ["secrets"],
                "additionalProperties": false
            },
            "annotations": { "readOnlyHint": false, "destructiveHint": false, "openWorldHint": false }
        },
        {
            "name": "add_automation",
            "title": "Add an automation",
            "description": "Saves a new automation (a workflow of steps) in Somme. Call format_guide with \"automation\" first, for how steps are written. Somme shows it to the user first. Steps that run, change or send something wait until the user has read them in Somme.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "name": { "type": "string" },
                    "description": { "type": "string", "description": "What it does, in a sentence." },
                    "steps": { "type": "array", "minItems": 1, "items": { "type": "object" }, "description": "The steps, as format_guide says." },
                    "lines": {
                        "type": "array",
                        "items": {
                            "type": "object",
                            "properties": {
                                "from": { "type": "string" },
                                "to": { "type": "string" },
                                "port": { "type": "string", "description": "Which way out of `from`. Without it, the first." }
                            },
                            "required": ["from", "to"]
                        },
                        "description": "Which step follows which, by their ids."
                    },
                    "schedule": { "type": "string", "description": "Cron, like \"0 9 * * 1-5\", or @hourly or @daily. Leave it out to run only when started." },
                    "missed": { "type": "string", "enum": ["run_once", "skip"], "description": "A run the computer slept through: run it once on waking, or skip it." },
                    "inputs": {
                        "type": "array",
                        "items": {
                            "type": "object",
                            "properties": { "name": { "type": "string" }, "default": { "type": "string" }, "label": { "type": "string" } },
                            "required": ["name"]
                        },
                        "description": "Values asked for at each run, used as {{input.<name>}}."
                    },
                    "scope": {
                        "type": "object",
                        "properties": {
                            "paths": { "type": "array", "items": { "type": "string" }, "description": "Globs it may write or delete in, as narrow as can be." },
                            "delete": { "type": "boolean" },
                            "sends": { "type": "array", "items": { "type": "string" }, "description": "Hosts it sends data to." },
                            "services": { "type": "array", "items": { "type": "string" }, "description": "Services it may stop, start or restart." },
                            "sudo": { "type": "boolean" }
                        },
                        "description": "What it may change. The user approves it in Somme."
                    }
                },
                "required": ["name", "steps"],
                "additionalProperties": false
            },
            "annotations": { "readOnlyHint": false, "destructiveHint": false, "openWorldHint": false }
        },
        {
            "name": "add_board",
            "title": "Draw a board",
            "description": "Draws a new board in a tab in Somme: notes, flowcharts, mind maps, tables, charts, slides or wireframes. Call format_guide with \"board\" first, for how things are written. Somme must be open.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "name": { "type": "string", "description": "The board's name, on its tab." },
                    "items": { "type": "array", "minItems": 1, "maxItems": MOST_ITEMS, "items": { "type": "object" }, "description": "The things on it, as format_guide says." }
                },
                "required": ["name", "items"],
                "additionalProperties": false
            },
            "annotations": { "readOnlyHint": false, "destructiveHint": false, "openWorldHint": false }
        },
        {
            "name": "format_guide",
            "title": "How to write an automation or a board",
            "description": "Tells how to write the steps of add_automation, or the items of add_board.",
            "inputSchema": {
                "type": "object",
                "properties": { "what": { "type": "string", "enum": ["automation", "board"] } },
                "required": ["what"],
                "additionalProperties": false
            },
            "annotations": { "readOnlyHint": true, "openWorldHint": false }
        }
    ])
}

pub fn error(id: Value, code: i64, message: &str) -> Value {
    json!({ "jsonrpc": "2.0", "id": id, "error": { "code": code, "message": message } })
}

#[cfg(test)]
mod tests {
    use parking_lot::Mutex;

    use super::*;

    /// An agent, an automation and its inputs.
    type Started = (String, String, BTreeMap<String, String>);

    #[derive(Default)]
    struct Fake {
        ran: Mutex<Vec<(String, String, String, u64)>>,
        started: Mutex<Vec<Started>>,
        wanted: Mutex<Option<SecretWant>>,
    }

    #[async_trait]
    impl Backend for Fake {
        async fn hosts(&self) -> Result<Vec<HostInfo>, String> {
            let host = |id: &str, name: &str| HostInfo {
                id: id.into(),
                name: name.into(),
                address: format!("{name}.example.test"),
                port: 22,
                user: Some("deploy".into()),
                group: None,
                tags: Vec::new(),
            };
            Ok(vec![host("1", "web"), host("2", "db"), host("3", "db")])
        }

        async fn run(&self, agent: &str, host: &HostInfo, script: &str, timeout: Duration, secrets: Option<&SecretWant>) -> Result<ScriptRun, String> {
            self.ran.lock().push((agent.into(), host.id.clone(), script.into(), timeout.as_secs()));
            *self.wanted.lock() = secrets.cloned();
            Ok(ScriptRun {
                exit_status: Some(0),
                stdout: "up 3 days\n".into(),
                seconds: 0.4,
                ..ScriptRun::default()
            })
        }

        async fn automations(&self) -> Result<Vec<AutomationInfo>, String> {
            Ok(vec![AutomationInfo {
                id: "a1".into(),
                name: "Deploy".into(),
                description: String::new(),
                inputs: BTreeMap::from([("branch".to_owned(), "main".to_owned())]),
            }])
        }

        async fn run_automation(&self, agent: &str, id: &str, inputs: BTreeMap<String, String>) -> Result<String, String> {
            self.started.lock().push((agent.into(), id.into(), inputs));
            Ok("r1".into())
        }

        async fn automation_status(&self, run: &str) -> Result<(bool, String), String> {
            Ok((true, format!("Run {run}: done.")))
        }
    }

    fn call(id: u64, name: &str, arguments: Value) -> Value {
        json!({ "jsonrpc": "2.0", "id": id, "method": "tools/call", "params": { "name": name, "arguments": arguments } })
    }

    fn text(answer: &Value) -> &str {
        answer["result"]["content"][0]["text"].as_str().unwrap()
    }

    #[tokio::test]
    async fn hello_then_tools() {
        let fake = Fake::default();
        let session = Session::default();
        let hello = json!({ "jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
            "protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": { "name": "claude-code", "version": "2.1.0" }
        }});
        let answer = session.handle(&fake, hello).await.unwrap();
        assert_eq!(answer["result"]["protocolVersion"], "2025-06-18");
        assert_eq!(answer["result"]["serverInfo"]["name"], "somme");
        assert_eq!(session.agent(), "claude-code 2.1.0");

        let note = json!({ "jsonrpc": "2.0", "method": "notifications/initialized" });
        assert!(session.handle(&fake, note).await.is_none());

        let list = session.handle(&fake, json!({ "jsonrpc": "2.0", "id": 2, "method": "tools/list" })).await.unwrap();
        let names: Vec<&str> = list["result"]["tools"].as_array().unwrap().iter().map(|t| t["name"].as_str().unwrap()).collect();
        assert_eq!(
            names,
            [
                "list_hosts", "run_script", "list_secrets", "list_automations", "run_automation", "automation_status",
                "add_hosts", "add_secrets", "add_automation", "add_board", "format_guide"
            ]
        );
    }

    #[tokio::test]
    async fn scripts_name_the_secrets_they_want() {
        let fake = Fake::default();
        let session = Session::default();
        let none = session.handle(&fake, call(1, "list_secrets", json!({}))).await.unwrap();
        assert!(text(&none).contains("Agents may ask for it"));
        let asked = json!({ "host": "web", "script": "deploy", "secrets": ["STRIPE_KEY"], "secrets_project": "wren", "secrets_environment": "production" });
        assert_eq!(session.handle(&fake, call(2, "run_script", asked)).await.unwrap()["result"]["isError"], false);
        let want = fake.wanted.lock().clone().unwrap();
        assert_eq!(want, SecretWant { names: vec!["STRIPE_KEY".into()], project: Some("wren".into()), environment: Some("production".into()), session: want.session });
        assert_ne!(want.session, Session::default().id, "each connection has its own number");
        // A project needs its environment.
        let half = json!({ "host": "web", "script": "deploy", "secrets": ["STRIPE_KEY"], "secrets_project": "wren" });
        assert_eq!(session.handle(&fake, call(3, "run_script", half)).await.unwrap()["result"]["isError"], true);
        let plain = json!({ "host": "web", "script": "uptime" });
        session.handle(&fake, call(4, "run_script", plain)).await.unwrap();
        assert!(fake.wanted.lock().is_none());
    }

    #[tokio::test]
    async fn runs_a_script_by_name() {
        let fake = Fake::default();
        let session = Session::default();
        let answer = session.handle(&fake, call(3, "run_script", json!({ "host": "WEB", "script": "uptime" }))).await.unwrap();
        assert_eq!(answer["result"]["isError"], false);
        assert!(text(&answer).starts_with("Exit code 0."));
        assert!(text(&answer).contains("stdout:\nup 3 days"));
        assert_eq!(fake.ran.lock()[0], ("unknown agent".into(), "1".into(), "uptime".into(), DEFAULT_TIMEOUT));
    }

    #[tokio::test]
    async fn agents_start_allowed_automations_by_name() {
        let fake = Fake::default();
        let session = Session::default();
        let list = session.handle(&fake, call(1, "list_automations", json!({}))).await.unwrap();
        assert!(text(&list).contains("\"Deploy\""));
        let wrong = session.handle(&fake, call(2, "run_automation", json!({ "automation": "deploy", "inputs": { "tag": "v2" } }))).await.unwrap();
        assert_eq!(wrong["result"]["isError"], true);
        let missing = session.handle(&fake, call(3, "run_automation", json!({ "automation": "Backup" }))).await.unwrap();
        assert!(text(&missing).contains("list_automations"));
        assert!(fake.started.lock().is_empty());
        let run = json!({ "automation": "deploy", "inputs": { "branch": "dev" }, "wait_seconds": 5 });
        let done = session.handle(&fake, call(4, "run_automation", run)).await.unwrap();
        assert_eq!(text(&done), "Run r1: done.");
        assert_eq!(fake.started.lock()[0], ("unknown agent".into(), "a1".into(), BTreeMap::from([("branch".to_owned(), "dev".to_owned())])));
    }

    #[tokio::test]
    async fn unclear_or_bad_requests_run_nothing() {
        let fake = Fake::default();
        let session = Session::default();
        let two = session.handle(&fake, call(4, "run_script", json!({ "host": "db", "script": "id" }))).await.unwrap();
        assert_eq!(two["result"]["isError"], true);
        assert!(text(&two).contains("2, 3"));
        let missing = session.handle(&fake, call(5, "run_script", json!({ "host": "mail", "script": "id" }))).await.unwrap();
        assert!(text(&missing).contains("No saved server"));
        let slow = json!({ "host": "web", "script": "id", "timeout_seconds": 0 });
        assert_eq!(session.handle(&fake, call(6, "run_script", slow)).await.unwrap()["result"]["isError"], true);
        let empty = session.handle(&fake, call(7, "run_script", json!({ "host": "web", "script": "  " }))).await.unwrap();
        assert_eq!(empty["result"]["isError"], true);
        assert!(fake.ran.lock().is_empty());

        let unknown = session.handle(&fake, call(8, "rm_rf", json!({}))).await.unwrap();
        assert_eq!(unknown["error"]["code"], -32602);
        let method = session.handle(&fake, json!({ "jsonrpc": "2.0", "id": 9, "method": "resources/list" })).await.unwrap();
        assert_eq!(method["error"]["code"], -32601);
    }
}
