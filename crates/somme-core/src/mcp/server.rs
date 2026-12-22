//! Takes agents' connections (see `transport`) and links the tools to the
//! saved hosts.

use std::collections::BTreeMap;
use std::path::Path;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};

use async_trait::async_trait;
use futures::channel::mpsc::UnboundedSender;
use serde_json::Value;
use somme_ai::guard::{self, Action, HostFacts};
use somme_application::AppError;
use somme_application::ports::GatewayError;
use somme_automation::{Automation, RunRecord, RunStatus, StartedBy};
use somme_automation::history::StepStatus;
use somme_domain::Id;
use tokio::io::{AsyncBufReadExt as _, AsyncReadExt as _, AsyncWriteExt as _, BufReader};
use tokio::task::JoinSet;

use super::AgentEvent;
use super::adds::{self, Add, BoardAsk};
use super::log::{GuardNote, HostRef, Record, ScriptLog, kept};
use crate::ai::{self, GuardAsk, Outcome, SecretAsk};
use futures::channel::oneshot;
use somme_application::services::ENVIRONMENTS;
use zeroize::Zeroizing;
use super::protocol::{self, AutomationInfo, Backend, HostInfo, ScriptRun, SecretInfo, SecretWant, Session};
use crate::automations::runner;
use crate::settings::Settings;
use super::transport::{Listener, Mark, Stream};
use crate::runtime;
use crate::services::Services;

/// Room for a 1 MB script, written out as JSON.
const MAX_MESSAGE: usize = 4 * 1024 * 1024;
/// Output an agent gets back from each stream.
const OUTPUT_LIMIT: usize = 256 * 1024;

pub(super) const LOCKED: &str = "Somme is locked. Ask the user to unlock it with their master password, then try again.";
const AGENTS_OFF: &str = "Agents are turned off in Somme. Ask the user to turn on Settings \u{2192} Agents \u{2192} Let agents run scripts.";
/// Step output an agent gets back, at most.
const STEP_OUTPUT: usize = 4000;
/// How long the app may take to draw a board.
const DRAWS_IN: Duration = Duration::from_secs(60);
const NO_ONE_TO_DRAW: &str = "Somme is not open, so there is nowhere to show the board. Ask the user to open Somme, then try again.";
const NO_ANSWER: &str = "The user's guard rules say to ask first, and the user did not answer in Somme within 5 minutes, so the script did not run. Ask the user, then try again.";
const NO_ONE_TO_ASK: &str = "The user's guard rules say to ask first, and Somme is not open to ask them, so the script did not run. Ask the user to open Somme, then try again.";
const NO_ONE_FOR_SECRETS: &str = "Somme asks the user before an agent gets secrets, and Somme is not open to ask them, so the script did not run. Ask the user to open Somme, then try again.";

/// What the Somme app sends the background service to take over from it.
pub const YIELD: &str = r#"{"somme":"yield"}"#;

/// The running server. Dropping it stops it: agents are cut off, and their
/// running scripts are stopped and logged as such.
pub struct Server {
    task: tokio::task::JoinHandle<()>,
    mark: Mark,
}

impl Drop for Server {
    fn drop(&mut self) {
        // Removed now, before another server can bind the same name.
        self.mark.remove();
        self.task.abort();
    }
}

#[derive(Clone)]
struct Shared {
    services: Arc<Services>,
    log: Arc<ScriptLog>,
    events: UnboundedSender<AgentEvent>,
    connections: Arc<AtomicUsize>,
    /// Told when the app asks for the agents back. Only the service has one.
    yields: Option<UnboundedSender<()>>,
}

/// Starts taking agents for the agents folder `dir`.
pub fn start(
    dir: &Path,
    services: Arc<Services>,
    log: Arc<ScriptLog>,
    events: UnboundedSender<AgentEvent>,
    yields: Option<UnboundedSender<()>>,
) -> std::io::Result<Server> {
    let handle = runtime::handle();
    let (listener, mark) = {
        let _entered = handle.enter();
        Listener::bind(dir)?
    };
    let shared = Shared {
        services,
        log,
        events,
        connections: Arc::default(),
        yields,
    };
    let task = handle.spawn(accept(listener, shared));
    Ok(Server { task, mark })
}

async fn accept(listener: Listener, shared: Shared) {
    // Dropping the set, when this task is stopped, ends every connection.
    let mut connections = JoinSet::new();
    loop {
        tokio::select! {
            accepted = listener.accept() => match accepted {
                Ok(Some(incoming)) => {
                    let shared = shared.clone();
                    connections.spawn(async move {
                        if let Some(stream) = incoming.admit().await {
                            connection(stream, shared).await;
                        }
                    });
                }
                Ok(None) => {}
                Err(err) => {
                    tracing::warn!(%err, "agent connection failed");
                    tokio::time::sleep(Duration::from_millis(200)).await;
                }
            },
            Some(_) = connections.join_next() => {}
        }
    }
}

async fn connection(stream: Stream, shared: Shared) {
    let count = shared.connections.fetch_add(1, Ordering::SeqCst) + 1;
    let _ = shared.events.unbounded_send(AgentEvent::Connections(count));
    let (read, mut write) = tokio::io::split(stream);
    let (answers, mut outbox) = tokio::sync::mpsc::unbounded_channel::<Value>();
    let writer = tokio::spawn(async move {
        while let Some(answer) = outbox.recv().await {
            let Ok(mut line) = serde_json::to_vec(&answer) else { continue };
            line.push(b'\n');
            if write.write_all(&line).await.is_err() {
                break;
            }
        }
    });
    let session = Arc::new(Session::default());
    let backend: Arc<dyn Backend> = Arc::new(shared.clone());
    // Each request runs on its own, so a long script does not hold up the rest.
    let mut requests = JoinSet::new();
    let mut reader = BufReader::new(read);
    let mut line = Vec::new();
    loop {
        line.clear();
        let limit = (MAX_MESSAGE + 1) as u64;
        match (&mut reader).take(limit).read_until(b'\n', &mut line).await {
            Ok(0) | Err(_) => break,
            Ok(_) if line.len() > MAX_MESSAGE => {
                let _ = answers.send(protocol::error(Value::Null, -32600, "Message too large"));
                break;
            }
            Ok(_) => {}
        }
        if line.iter().all(u8::is_ascii_whitespace) {
            continue;
        }
        if line.trim_ascii() == YIELD.as_bytes() {
            if let Some(yields) = &shared.yields {
                let _ = yields.unbounded_send(());
            }
            continue;
        }
        let message = match serde_json::from_slice(&line) {
            Ok(message) => message,
            Err(_) => {
                let _ = answers.send(protocol::error(Value::Null, -32700, "Parse error"));
                continue;
            }
        };
        let (session, backend, answers) = (session.clone(), backend.clone(), answers.clone());
        requests.spawn(async move {
            if let Some(answer) = session.handle(backend.as_ref(), message).await {
                let _ = answers.send(answer);
            }
        });
    }
    // Scripts keep going when the agent leaves, so they end in the log.
    drop(answers);
    while requests.join_next().await.is_some() {}
    let _ = writer.await;
    let count = shared.connections.fetch_sub(1, Ordering::SeqCst) - 1;
    let _ = shared.events.unbounded_send(AgentEvent::Connections(count));
}

impl Shared {
    /// The background worker listens while agents are off, so the app can
    /// ask for the lock back. Agents are refused then.
    fn agents_on(&self) -> Result<(), String> {
        if Settings::load(&self.services.data_dir).agent_access { Ok(()) } else { Err(AGENTS_OFF.to_owned()) }
    }

    /// The saved automations agents may start, opened.
    async fn allowed_automations(&self) -> Result<Vec<Automation>, String> {
        self.agents_on()?;
        if !self.unlocked().await {
            return Err(LOCKED.to_owned());
        }
        let views = self.services.automations.list().await.map_err(|err| format!("Somme could not read the automations: {err}"))?;
        Ok(views
            .iter()
            .filter_map(|view| {
                let mut automation = Automation::from_json(&view.document).ok()?;
                automation.id = view.id.to_string();
                automation.start.agents.then_some(automation)
            })
            .collect())
    }

    /// Unlocks with a remembered master password, the first time.
    async fn unlocked(&self) -> bool {
        let _ = self.services.vault.status().await;
        self.services.vault.is_unlocked()
    }

    fn record(&self, record: Record) {
        if let Err(err) = self.log.write(&record) {
            tracing::error!(%err, "could not write the script log");
        }
        let _ = self.events.unbounded_send(AgentEvent::Record(record));
    }

    /// The values of the secrets an agent wants for a script, once the user
    /// lets it have them, or the user said Always before.
    async fn secret_values(&self, agent: &str, host: &HostInfo, script: &str, want: &SecretWant) -> Result<Vec<(String, Zeroizing<String>)>, String> {
        let secrets = &self.services.secrets;
        let failed = |err: AppError| format!("Somme could not read its secrets: {err}");
        let list = secrets.list().await.map_err(failed)?;
        let project = match &want.project {
            None => None,
            Some(wanted) => Some(
                list.projects
                    .iter()
                    .find(|p| p.id.to_string() == *wanted || p.name.eq_ignore_ascii_case(wanted))
                    .ok_or(format!("No secrets project is called \"{wanted}\". Call list_secrets to see them."))?,
            ),
        };
        let env = match (&project, &want.environment) {
            (None, _) => None,
            (Some(_), None) => return Err("`secrets_environment` is required with `secrets_project`.".into()),
            (Some(_), Some(env)) => Some(
                ENVIRONMENTS
                    .iter()
                    .find(|e| e.eq_ignore_ascii_case(env.trim()))
                    .ok_or(format!("\"{env}\" is not an environment. Use development, staging or production."))?
                    .to_string(),
            ),
        };
        let mut allowed = secrets.for_agents(project.map(|p| p.id), env.as_deref()).await.map_err(failed)?;
        let from = match (&project, &env) {
            (Some(p), Some(env)) => format!("{} · {}{}", p.name, env[..1].to_uppercase(), &env[1..]),
            _ => "Everywhere".to_owned(),
        };
        if let Some(missing) = want.names.iter().find(|name| !allowed.iter().any(|(n, _)| n == *name)) {
            return Err(format!("{missing} is not a secret agents may ask for in {from}. Call list_secrets to see them."));
        }
        allowed.retain(|(name, _)| want.names.contains(name));
        // Always holds for this connection only: an agent's name is its own
        // to pick, and another program could give the same one.
        let trust = (format!("{agent}#{}", want.session), project.map_or_else(String::new, |p| p.id.to_string()));
        if super::trusts_secrets(&trust) {
            return Ok(allowed);
        }
        let (answer, answered) = oneshot::channel();
        let ask = GuardAsk {
            who: agent.to_owned(),
            host: host.name.clone(),
            script: script.to_owned(),
            reason: String::new(),
            question: None,
            secrets: Some(SecretAsk { names: want.names.clone(), from: from.clone(), project: project.map(|p| p.name.clone()), trust }),
            answer,
        };
        if self.events.unbounded_send(AgentEvent::Ask(ask)).is_err() {
            return Err(NO_ONE_FOR_SECRETS.to_owned());
        }
        match tokio::time::timeout(ai::ASK_TIMEOUT, answered).await {
            Ok(Ok(true)) => Ok(allowed),
            Ok(Ok(false)) => Err(format!("The user did not let you have {} from {from}, so the script did not run.", want.names.join(", "))),
            Ok(Err(_)) => Err(NO_ONE_FOR_SECRETS.to_owned()),
            Err(_) => Err("Somme asked the user for the secrets, and no answer came within 5 minutes, so the script did not run.".to_owned()),
        }
    }
}

/// Sets secrets for a script: `export NAME='value'` lines first.
fn with_secrets(secrets: &[(String, Zeroizing<String>)], script: &str) -> Zeroizing<String> {
    let mut text = Zeroizing::new(String::new());
    for (name, value) in secrets {
        let quoted = Zeroizing::new(value.replace('\'', r"'\''"));
        text.push_str("export ");
        text.push_str(name);
        text.push_str("='");
        text.push_str(&quoted);
        text.push_str("'\n");
    }
    text.push_str(script);
    text
}

/// Each secret's value in `text`, as it is or quoted, shown as ‹NAME›.
fn hide_secrets(secrets: &[(String, Zeroizing<String>)], text: &str) -> String {
    let mut pairs: Vec<(String, &str)> = secrets
        .iter()
        .filter(|(_, value)| value.len() >= 4)
        .flat_map(|(name, value)| somme_ai::clean::with_quoted(value).into_iter().map(move |v| (v, name.as_str())))
        .collect();
    // Longest first, so a value that holds another goes whole.
    pairs.sort_by_key(|(value, _)| std::cmp::Reverse(value.len()));
    let mut text = text.to_owned();
    for (value, name) in pairs {
        if text.contains(&value) {
            text = text.replace(&value, &format!("‹{name}›"));
        }
    }
    text
}

/// Logs a run's end when it is dropped before it ends, as when agents are
/// turned off or the app takes over from the background service.
struct Unfinished<'a> {
    shared: &'a Shared,
    id: Option<String>,
}

impl Drop for Unfinished<'_> {
    fn drop(&mut self) {
        let Some(id) = self.id.take() else { return };
        self.shared.record(Record::End {
            id,
            at: now_ms(),
            exit_status: None,
            exit_signal: None,
            timed_out: false,
            error: Some("Somme stopped it before it ended: agents were turned off, or Somme quit or took over.".into()),
            stdout: String::new(),
            stderr: String::new(),
        });
    }
}

#[async_trait]
impl Backend for Shared {
    async fn hosts(&self) -> Result<Vec<HostInfo>, String> {
        self.agents_on()?;
        if !self.unlocked().await {
            return Err(LOCKED.to_owned());
        }
        let failed = |err: AppError| format!("Somme could not read the saved servers: {err}");
        let hosts = self.services.hosts.list().await.map_err(failed)?;
        let groups = self.services.groups.list().await.map_err(failed)?;
        let identities = self.services.identities.list().await.map_err(failed)?;
        Ok(hosts
            .into_iter()
            // An FTP server has files, not a shell to run things in.
            .filter(|host| host.protocol == "ssh")
            .map(|host| HostInfo {
                id: host.id.to_string(),
                user: host
                    .identity_id
                    .and_then(|id| identities.iter().find(|i| i.id == id))
                    .map(|i| i.username.clone())
                    .or(host.username),
                group: host.group_id.and_then(|id| groups.iter().find(|g| g.id == id)).map(|g| g.name.clone()),
                name: host.label,
                address: host.address,
                port: host.port,
                tags: host.tags,
            })
            .collect())
    }

    async fn secrets(&self) -> Result<Vec<SecretInfo>, String> {
        self.agents_on()?;
        if !self.unlocked().await {
            return Err(LOCKED.to_owned());
        }
        let list = self.services.secrets.list().await.map_err(|err| format!("Somme could not read its secrets: {err}"))?;
        Ok(list
            .secrets
            .into_iter()
            .filter(|s| s.agents)
            .map(|s| SecretInfo {
                project: s.project.and_then(|id| list.projects.iter().find(|p| p.id == id)).map(|p| p.name.clone()),
                name: s.name,
                environments: s.envs,
            })
            .collect())
    }

    async fn run(&self, agent: &str, host: &HostInfo, script: &str, timeout: Duration, secrets: Option<&SecretWant>) -> Result<ScriptRun, String> {
        self.agents_on()?;
        if !self.unlocked().await {
            return Err(LOCKED.to_owned());
        }
        let host_id: Id = host.id.parse().map_err(|_| "That server id is not valid.".to_owned())?;
        let facts = HostFacts { name: host.name.clone(), address: host.address.clone(), tags: host.tags.clone() };
        let action = Action::command(script, Some(facts), agent);
        // The background service has no one to send it to.
        let checked = ai::check(&self.services, action, &host.name, |ask| self.events.unbounded_send(AgentEvent::Ask(ask)).is_ok()).await;
        let (verdict, answer) = (&checked.verdict, checked.answer());
        let mut values_for_run: Vec<(String, Zeroizing<String>)> = Vec::new();
        let refused = match checked.outcome {
            Outcome::Run | Outcome::Allowed => None,
            Outcome::Blocked => Some(guard::refusal(verdict, false)),
            Outcome::Denied => Some(guard::refusal(verdict, true)),
            Outcome::NoAnswer => Some(NO_ANSWER.to_owned()),
            Outcome::NoOne => Some(NO_ONE_TO_ASK.to_owned()),
        };
        let id = uuid::Uuid::new_v4().to_string();
        let start = Record::Start {
            id: id.clone(),
            at: now_ms(),
            agent: agent.to_owned(),
            host: HostRef {
                id: host.id.clone(),
                name: host.name.clone(),
                address: match &host.user {
                    Some(user) => format!("{user}@{}:{}", host.address, host.port),
                    None => format!("{}:{}", host.address, host.port),
                },
            },
            script: script.to_owned(),
            timeout_seconds: timeout.as_secs(),
            guard: GuardNote::from(verdict, answer),
        };
        // The guard has passed it: now the user says whether the agent may
        // have the secrets it named.
        let refused = match (refused, secrets) {
            (None, Some(want)) => match self.secret_values(agent, host, script, want).await {
                Ok(values) => {
                    values_for_run = values;
                    None
                }
                Err(refused) => Some(refused),
            },
            (refused, _) => refused,
        };
        if let Some(refused) = refused {
            self.record(start);
            self.record(Record::End {
                id,
                at: now_ms(),
                exit_status: None,
                exit_signal: None,
                timed_out: false,
                error: Some(refused.clone()),
                stdout: String::new(),
                stderr: String::new(),
            });
            return Err(refused);
        }
        // No log, no run.
        self.log
            .write(&start)
            .map_err(|err| format!("Somme could not write its script log ({err}), so the script did not run."))?;
        let _ = self.events.unbounded_send(AgentEvent::Record(start));
        let mut unfinished = Unfinished {
            shared: self,
            id: Some(id.clone()),
        };

        let began = Instant::now();
        let result = if values_for_run.is_empty() {
            self.services.scripts.run(host_id, script, timeout, OUTPUT_LIMIT).await
        } else {
            self.services.scripts.run(host_id, &with_secrets(&values_for_run, script), timeout, OUTPUT_LIMIT).await
        };
        let seconds = began.elapsed().as_secs_f64();
        unfinished.id = None;
        let (end, answer) = match result {
            Ok(out) => {
                let run = ScriptRun {
                    exit_status: out.exit_status,
                    exit_signal: out.exit_signal,
                    timed_out: out.timed_out,
                    stdout: hide_secrets(&values_for_run, &String::from_utf8_lossy(&out.stdout)),
                    stderr: hide_secrets(&values_for_run, &String::from_utf8_lossy(&out.stderr)),
                    seconds,
                };
                let end = Record::End {
                    id,
                    at: now_ms(),
                    exit_status: run.exit_status,
                    exit_signal: run.exit_signal.clone(),
                    timed_out: run.timed_out,
                    error: None,
                    stdout: kept(&run.stdout),
                    stderr: kept(&run.stderr),
                };
                (end, Ok(run))
            }
            Err(err) => {
                let message = explain(&err, &host.name);
                let end = Record::End {
                    id,
                    at: now_ms(),
                    exit_status: None,
                    exit_signal: None,
                    timed_out: false,
                    error: Some(message.clone()),
                    stdout: String::new(),
                    stderr: String::new(),
                };
                (end, Err(message))
            }
        };
        self.record(end);
        answer
    }

    async fn add(&self, agent: &str, what: Add) -> Result<String, String> {
        self.agents_on()?;
        // A board is no secret: it is drawn with the vault locked too.
        if let Add::Board(board) = what {
            let name = board.name.clone();
            let (answer, answered) = oneshot::channel();
            if self.events.unbounded_send(AgentEvent::Board(BoardAsk { who: agent.to_owned(), board, answer })).is_err() {
                return Err(NO_ONE_TO_DRAW.to_owned());
            }
            return match tokio::time::timeout(DRAWS_IN, answered).await {
                Ok(Ok(Ok(drawn))) => Ok(format!("Drew \"{name}\" in a new tab in Somme, with {drawn} things on it. The user can save it where they like.")),
                Ok(Ok(Err(why))) => Err(why),
                Ok(Err(_)) => Err(NO_ONE_TO_DRAW.to_owned()),
                Err(_) => Err("Somme did not draw the board in time. Ask the user whether it is there before you try again.".to_owned()),
            };
        }
        if !self.unlocked().await {
            return Err(LOCKED.to_owned());
        }
        let added = adds::add(&self.services, agent, what, |ask| self.events.unbounded_send(AgentEvent::Ask(ask)).is_ok()).await;
        // Also after a failure: some of it may be saved.
        let _ = self.events.unbounded_send(AgentEvent::Added);
        added
    }

    fn guide(&self, what: &str) -> Result<String, String> {
        self.agents_on()?;
        adds::guide(&self.services, what)
    }

    async fn automations(&self) -> Result<Vec<AutomationInfo>, String> {
        Ok(self
            .allowed_automations()
            .await?
            .into_iter()
            .map(|automation| AutomationInfo {
                id: automation.id,
                name: automation.name,
                description: automation.description,
                inputs: automation.inputs.into_iter().map(|input| (input.name, input.default)).collect(),
            })
            .collect())
    }

    async fn run_automation(&self, agent: &str, id: &str, inputs: BTreeMap<String, String>) -> Result<String, String> {
        let automation = self.allowed_automations().await?.into_iter().find(|automation| automation.id == id);
        let automation = automation.ok_or("The user has not let agents run that automation.")?;
        let runner = runner::shared().ok_or("Somme can't run automations right now.")?;
        runner.start(automation, inputs, StartedBy::Agent(agent.to_owned()))
    }

    async fn automation_status(&self, run: &str) -> Result<(bool, String), String> {
        let allowed = self.allowed_automations().await?;
        let runner = runner::shared().ok_or("Somme can't run automations right now.")?;
        let record = runner.history().find(run).filter(|record| allowed.iter().any(|a| a.id == record.head.automation_id));
        let mut record = record.ok_or("No run of an automation agents may run has that id.")?;
        let live = runner.is_running(run);
        if live {
            record.status = RunStatus::Running;
            record.error = None;
        }
        let automation = allowed.iter().find(|a| a.id == record.head.automation_id);
        Ok((!live, run_report(&record, automation)))
    }
}

/// A run in words, step by step, for an agent.
fn run_report(record: &RunRecord, automation: Option<&Automation>) -> String {
    let how = match record.status {
        RunStatus::Running => "still running",
        RunStatus::Ok => "done",
        RunStatus::Failed => "failed",
        RunStatus::Cancelled => "stopped",
    };
    let mut text = format!("Run {} of \"{}\": {how}.", record.head.id, record.head.automation_name);
    if let Some(error) = &record.error {
        text.push_str(&format!(" {error}"));
    }
    let mut steps: Vec<(&String, &somme_automation::history::StepRecord)> = record.steps.iter().collect();
    steps.sort_by_key(|(_, step)| step.started.unwrap_or(i64::MAX));
    for (id, step) in steps {
        let title = automation.and_then(|a| a.node(id)).map_or_else(|| id.clone(), |node| node.title());
        let state = match step.status {
            StepStatus::Running => "running".to_owned(),
            StepStatus::Done => format!("ended by {}", step.port.as_deref().unwrap_or("ok")),
            StepStatus::Failed => "failed".to_owned(),
            StepStatus::Skipped => "skipped".to_owned(),
        };
        text.push_str(&format!("\n\n{title} [{id}]: {state}"));
        let said = step.summary.trim();
        if !said.is_empty() {
            let cut: String = said.chars().take(STEP_OUTPUT).collect();
            text.push_str(&format!("\n{cut}"));
            if cut.len() < said.len() {
                text.push_str("\n[\u{2026}]");
            }
        }
    }
    text
}

/// Why a script could not start, in words an agent can pass on.
pub fn explain(err: &AppError, host: &str) -> String {
    match err {
        AppError::VaultLocked => LOCKED.to_owned(),
        AppError::Gateway(GatewayError::HostKeyRejected) => format!(
            "Somme does not trust {host}'s host key yet, or the key changed. Ask the user to connect to {host} once in Somme and check the key."
        ),
        AppError::Gateway(GatewayError::Cancelled) => format!(
            "{host} asked for a password, passphrase or code that is not saved in Somme. Ask the user to save it in the host, or use a key."
        ),
        AppError::Gateway(GatewayError::AuthFailed(who)) => {
            format!("{host} refused the login for {who}. The saved password or key does not work.")
        }
        other => format!("Could not run the script on {host}: {other}"),
    }
}

fn now_ms() -> i64 {
    chrono::Utc::now().timestamp_millis()
}

#[cfg(test)]
mod secret_tests {
    use super::*;

    #[test]
    fn secrets_go_in_quoted_and_come_out_as_names() {
        let secrets = vec![("KEY".to_owned(), Zeroizing::new("it's-s3cret".to_owned()))];
        let script = with_secrets(&secrets, "echo \"$KEY\"");
        assert_eq!(script.as_str(), "export KEY='it'\\''s-s3cret'\necho \"$KEY\"");
        assert_eq!(hide_secrets(&secrets, "got it's-s3cret and 'it'\\''s-s3cret'"), "got ‹KEY› and '‹KEY›'");
    }
}
