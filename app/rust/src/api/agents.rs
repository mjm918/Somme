//! Agents: the MCP server agents like Claude Code connect to, the scripts
//! they ran, and the guard that checks each one first.

use std::collections::{BTreeMap, HashMap};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;

use flutter_rust_bridge::frb;
use futures::channel::oneshot;
use parking_lot::Mutex;
use somme_ai::guard::{self, Action, CheckedBy, Decision, Rule, RuleAction};
use somme_core::ai::{self, GuardAsk};
use somme_core::devices::news::Question;
use somme_core::mcp::{Agents, BoardAsk, GuardNote, Run, Told};
use somme_core::APP_NAME;

use super::app::{ApiError, AppEvent};
use crate::frb_generated::StreamSink;
use crate::state;

static AGENTS: Mutex<Option<Arc<Agents>>> = Mutex::new(None);
static SINK: Mutex<Option<StreamSink<AgentsEvent>>> = Mutex::new(None);
/// Questions the guard waits on, by the number the app knows each by.
static ASKS: Mutex<BTreeMap<u64, Waiting>> = Mutex::new(BTreeMap::new());

/// A question, as a phone is told of it too, and who waits for the answer.
struct Waiting {
    question: Question,
    answer: oneshot::Sender<bool>,
}
static NEXT: AtomicU64 = AtomicU64::new(1);
/// Boards agents made, waiting to be drawn, by a number too.
static BOARDS: Mutex<Option<HashMap<u64, oneshot::Sender<Result<u32, String>>>>> = Mutex::new(None);
/// What Always trusts, for questions about secrets, by the same number.
static TRUST: Mutex<Option<HashMap<u64, (String, String)>>> = Mutex::new(None);

/// An agent asks for secrets to put in a script.
pub struct SecretAskDto {
    pub names: Vec<String>,
    /// Like "wren · Production", or "Everywhere".
    pub from: String,
    /// The project's name, for "Always for wren". None for Everywhere.
    pub project: Option<String>,
}

/// The guard wants the user to allow something first.
pub struct GuardAskDto {
    pub id: u64,
    /// Who wants it: an agent's name, or an automation's.
    pub who: String,
    /// Where it runs.
    pub host: String,
    pub script: String,
    /// Why the guard asks.
    pub reason: String,
    /// A step's own question, or an agent's that wants to add something,
    /// asked in place of "Allow this command?".
    pub question: Option<String>,
    /// The secrets an agent asks for, when it asks for some.
    pub secrets: Option<SecretAskDto>,
}

/// A board an agent made. The app draws it in a new tab, then says so with
/// `agent_board_drawn`.
pub struct AgentBoardDto {
    pub id: u64,
    /// The agent's name.
    pub who: String,
    pub name: String,
    /// The things on it, one JSON object a line, as `board_ai` gives them.
    pub lines: String,
}

pub enum AgentsEvent {
    /// `agents_state` gives something new.
    Changed,
    /// The settings were changed by the core. Read them again.
    Settings,
    Ask(GuardAskDto),
    /// A question was answered on the user's phone, whose name is `by`.
    Answered { id: u64, allow: bool, by: String },
    Board(AgentBoardDto),
    /// An agent added a server, a secret or an automation.
    Added,
}

fn send(event: AgentsEvent) {
    if let Some(sink) = SINK.lock().as_ref() {
        let _ = sink.add(event);
    }
}

/// Keeps a question until the user answers it, and tells the app.
#[frb(ignore)]
pub fn ask(ask: GuardAsk) {
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    let question = Question {
        id,
        who: ask.who.clone(),
        host: ask.host.clone(),
        script: ask.script.clone(),
        reason: ask.reason.clone(),
        question: ask.question.clone(),
        secrets: ask.secrets.as_ref().map(|s| s.names.clone()).unwrap_or_default(),
        secrets_from: ask.secrets.as_ref().map(|s| s.from.clone()),
        since: now_ms(),
        cut: false,
    };
    ASKS.lock().insert(id, Waiting { question, answer: ask.answer });
    super::news::changed();
    crate::alerts::asked(move || ASKS.lock().get(&id).is_some_and(|waiting| !waiting.answer.is_canceled()));
    let secrets = ask.secrets.map(|s| {
        TRUST.lock().get_or_insert_with(HashMap::new).insert(id, s.trust);
        SecretAskDto { names: s.names, from: s.from, project: s.project }
    });
    send(AgentsEvent::Ask(GuardAskDto { id, who: ask.who, host: ask.host, script: ask.script, reason: ask.reason, question: ask.question, secrets }));
}

/// Hands a board to the app to draw. Without a window there is none to draw
/// it, and the agent is told so.
fn draw(ask: BoardAsk) {
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    let lines = ask.board.items.iter().map(ToString::to_string).collect::<Vec<_>>().join("\n");
    BOARDS.lock().get_or_insert_with(HashMap::new).insert(id, ask.answer);
    send(AgentsEvent::Board(AgentBoardDto { id, who: ask.who, name: ask.board.name, lines }));
}

/// A board from an agent is drawn, with this many things, or why it is not.
#[frb(sync)]
pub fn agent_board_drawn(id: u64, things: u32, problem: Option<String>) {
    let waiting = BOARDS.lock().as_mut().and_then(|boards| boards.remove(&id));
    if let Some(answer) = waiting {
        let _ = answer.send(problem.map_or(Ok(things), Err));
    }
}

/// Starts the agents' side of the app. Called once, when the app starts.
#[frb(ignore)]
pub fn start(app: &state::App) {
    let agents = Agents::start(app.services.clone(), app.settings.clone(), |told| match told {
        Told::Changed => send(AgentsEvent::Changed),
        Told::Settings => send(AgentsEvent::Settings),
        Told::Ask(asked) => ask(asked),
        Told::Board(board) => draw(board),
        Told::Added => {
            state::events().send(AppEvent::DataChanged);
            send(AgentsEvent::Added);
        }
    });
    *AGENTS.lock() = Some(agents);
}

/// Makes the server and the background service match the settings again.
#[frb(ignore)]
pub fn settings_changed() {
    let agents = AGENTS.lock().clone();
    if let Some(agents) = agents {
        agents.sync();
    }
}

/// Stops taking agents, as the app quits.
#[frb(sync)]
pub fn agents_stop() {
    let agents = AGENTS.lock().clone();
    if let Some(agents) = agents {
        agents.stop();
    }
}

fn agents() -> Result<Arc<Agents>, ApiError> {
    AGENTS.lock().clone().ok_or_else(|| ApiError::new("failed", "Somme is still starting."))
}

/// What agents do, and questions for the user, as they happen.
pub fn agents_events(sink: StreamSink<AgentsEvent>) {
    *SINK.lock() = Some(sink);
}

/// The user's answer to a question from the guard.
#[frb(sync)]
pub fn guard_answer(id: u64, allow: bool) {
    TRUST.lock().as_mut().map(|trust| trust.remove(&id));
    let waiting = ASKS.lock().remove(&id);
    if let Some(waiting) = waiting {
        let _ = waiting.answer.send(allow);
        super::news::changed();
    }
}

fn now_ms() -> i64 {
    let since = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default();
    i64::try_from(since.as_millis()).unwrap_or(i64::MAX)
}

/// The questions still waited on, oldest first.
#[frb(ignore)]
pub(crate) fn waiting() -> Vec<Question> {
    let mut asks = ASKS.lock();
    // Those that waited too long are no longer listened for.
    asks.retain(|_, waiting| !waiting.answer.is_canceled());
    asks.values().map(|waiting| waiting.question.clone()).collect()
}

/// The user's answer, given on their phone. False when it came too late.
#[frb(ignore)]
pub(crate) fn answer_from(id: u64, allow: bool, by: &str) -> bool {
    if !ASKS.lock().get(&id).is_some_and(|waiting| !waiting.answer.is_canceled()) {
        return false;
    }
    guard_answer(id, allow);
    send(AgentsEvent::Answered { id, allow, by: by.to_owned() });
    true
}

/// The user said Always to an agent asking for secrets: it gets them from
/// there without asking again, until Somme quits. Allows this one.
#[frb(sync)]
pub fn guard_answer_always(id: u64) {
    if let Some(trust) = TRUST.lock().as_mut().and_then(|trust| trust.remove(&id)) {
        somme_core::mcp::trust_secrets(trust);
    }
    guard_answer(id, true);
}

/// How one script went.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum RunOutcome {
    Running,
    /// Somme closed before it ended.
    Unknown,
    /// The guard or the user stopped it.
    Blocked,
    /// It could not be started.
    Failed,
    TimedOut,
    /// It ended with an error.
    Error,
    Ok,
}

fn outcome(run: &Run, live: bool) -> RunOutcome {
    if run.guard.as_ref().is_some_and(|guard| !guard.allowed()) {
        return RunOutcome::Blocked;
    }
    let Some(end) = &run.end else {
        return if live { RunOutcome::Running } else { RunOutcome::Unknown };
    };
    if end.error.is_some() {
        RunOutcome::Failed
    } else if end.timed_out {
        RunOutcome::TimedOut
    } else if end.exit_status == Some(0) {
        RunOutcome::Ok
    } else {
        RunOutcome::Error
    }
}

/// One or two words, for a list.
fn word(outcome: RunOutcome, run: &Run) -> String {
    let end = run.end.as_ref();
    match outcome {
        RunOutcome::Running => "Running".into(),
        RunOutcome::Unknown => "No end".into(),
        RunOutcome::Blocked if run.guard.as_ref().is_some_and(|guard| guard.answer == Some(false)) => "Denied".into(),
        RunOutcome::Blocked => "Blocked".into(),
        RunOutcome::Failed => "Did not run".into(),
        RunOutcome::TimedOut => "Timed out".into(),
        RunOutcome::Ok => "Exit 0".into(),
        RunOutcome::Error => match end.and_then(|end| end.exit_status) {
            Some(code) => format!("Exit {code}"),
            None => end.and_then(|end| end.exit_signal.clone()).map_or("Stopped".into(), |signal| format!("Signal {signal}")),
        },
    }
}

/// The full sentence, for the details.
fn sentence(outcome: RunOutcome, run: &Run) -> String {
    let end = run.end.as_ref();
    match outcome {
        RunOutcome::Running => "Running now.".into(),
        RunOutcome::Unknown => format!("{APP_NAME} closed before the script ended."),
        RunOutcome::Blocked | RunOutcome::Failed => end.and_then(|end| end.error.clone()).unwrap_or_default(),
        RunOutcome::TimedOut => format!("Stopped after its {} s limit.", run.timeout_seconds),
        RunOutcome::Ok => "Ended with exit code 0.".into(),
        RunOutcome::Error => word(outcome, run),
    }
}

fn checked_by(by: CheckedBy) -> &'static str {
    match by {
        CheckedBy::Nothing => "No rules are set.",
        CheckedBy::Local => "Caught by the quick check on this computer.",
        CheckedBy::Jev => "Checked by Jev.",
        CheckedBy::Llm => "Checked by your LLM.",
        CheckedBy::LocalOnly => "Only the quick check ran.",
        CheckedBy::Failed => "Jev and the LLM did not answer.",
    }
}

/// What the guard said, for the details.
fn guard_sentence(guard: &GuardNote) -> String {
    let what = match (guard.decision, guard.answer) {
        (Decision::Run, _) => "Passed the guard.",
        (Decision::Ask, Some(true)) => "You allowed it.",
        (Decision::Ask, Some(false)) => "You denied it.",
        (Decision::Ask, None) => "Needed your OK, which it did not get.",
        (Decision::Block, _) => "Blocked.",
    };
    let sure = guard.percent.map(|percent| format!(" {percent}% sure the rule applies.")).unwrap_or_default();
    format!("{what} {} {}{sure}", guard.reason, checked_by(guard.by))
}

/// One script an agent ran, or tried to.
pub struct AgentRunDto {
    pub id: String,
    pub outcome: RunOutcome,
    /// One or two words for how it went, like `Exit 0`.
    pub word: String,
    /// The same as a sentence.
    pub sentence: String,
    /// What the guard said. None when it was not asked.
    pub guard: Option<String>,
    pub agent: String,
    pub host_name: String,
    pub host_address: String,
    pub script: String,
    /// When it started and ended, in milliseconds since 1970.
    pub started: i64,
    pub ended: Option<i64>,
    pub timeout_seconds: u64,
    pub stdout: String,
    pub stderr: String,
}

pub struct AgentsStateDto {
    /// Agents can connect.
    pub on: bool,
    /// Why agents can not connect.
    pub problem: Option<String>,
    pub connections: u32,
    /// Agents keep working while Somme is closed.
    pub service_on: bool,
    /// The background service is being set up or removed.
    pub service_busy: bool,
    pub service_problem: Option<String>,
    /// How many scripts are listed, and when the newest started.
    pub runs: u32,
    pub last_started: Option<i64>,
    /// The file every script is written to.
    pub log_path: String,
}

#[frb(sync)]
pub fn agents_state() -> Result<AgentsStateDto, ApiError> {
    let agents = agents()?;
    let state = agents.state();
    Ok(AgentsStateDto {
        on: state.on,
        problem: state.problem,
        connections: state.connections as u32,
        service_on: state.service_on,
        service_busy: state.service_busy,
        service_problem: state.service_problem,
        runs: state.runs.len() as u32,
        last_started: state.runs.first().map(|run| run.started),
        log_path: agents.log_path().to_string_lossy().into_owned(),
    })
}

/// The scripts agents ran, newest first.
#[frb(sync)]
pub fn agents_runs() -> Result<Vec<AgentRunDto>, ApiError> {
    let state = agents()?.state();
    Ok(state
        .runs
        .iter()
        .map(|run| {
            let outcome = outcome(run, state.live.contains(&run.id));
            AgentRunDto {
                id: run.id.clone(),
                outcome,
                word: word(outcome, run),
                sentence: sentence(outcome, run),
                guard: run.guard.as_ref().map(guard_sentence),
                agent: run.agent.clone(),
                host_name: run.host.name.clone(),
                host_address: run.host.address.clone(),
                script: run.script.clone(),
                started: run.started,
                ended: run.end.as_ref().map(|end| end.at),
                timeout_seconds: run.timeout_seconds,
                stdout: run.end.as_ref().map(|end| end.stdout.clone()).unwrap_or_default(),
                stderr: run.end.as_ref().map(|end| end.stderr.clone()).unwrap_or_default(),
            }
        })
        .collect())
}

/// What to paste into an agent's setup.
pub struct AgentsConnectDto {
    /// A command for a terminal, for Claude Code.
    pub claude: String,
    /// JSON for another agent's MCP settings.
    pub json: String,
}

/// `text` in single quotes, for a shell.
fn quoted(text: &str) -> String {
    format!("'{}'", text.replace('\'', r"'\''"))
}

#[frb(sync)]
pub fn agents_connect() -> AgentsConnectDto {
    let exe = std::env::current_exe().map(|path| path.display().to_string()).unwrap_or_else(|_| APP_NAME.to_owned());
    // Test runs keep their data elsewhere, and the agent needs to find it too.
    let data_dir = somme_core::services::test_data_dir().map(|dir| dir.display().to_string());
    let env_flag = data_dir.as_ref().map(|dir| format!(" -e SOMME_DATA_DIR={}", quoted(dir))).unwrap_or_default();
    let claude = format!("claude mcp add somme{env_flag} -- {} --mcp", quoted(&exe));
    let mut server = serde_json::json!({ "command": exe, "args": ["--mcp"] });
    if let Some(dir) = data_dir {
        server["env"] = serde_json::json!({ "SOMME_DATA_DIR": dir });
    }
    let json = serde_json::to_string_pretty(&serde_json::json!({ "mcpServers": { "somme": server } })).unwrap_or_default();
    AgentsConnectDto { claude, json }
}

/// One guard rule, in the user's own words.
pub struct GuardRuleDto {
    pub text: String,
    /// It asks the user first. Otherwise it blocks.
    pub asks: bool,
}

fn rules_dto(rules: &[Rule]) -> Vec<GuardRuleDto> {
    rules.iter().map(|rule| GuardRuleDto { text: rule.text.clone(), asks: rule.action == RuleAction::Ask }).collect()
}

#[frb(sync)]
pub fn guard_rules() -> Result<Vec<GuardRuleDto>, ApiError> {
    Ok(state::app()?.settings.read(|settings| rules_dto(&settings.guard_rules)))
}

/// Saves the rules as typed, one per line, keeping the Block or Ask picked
/// for the ones that did not change.
#[frb(sync)]
pub fn guard_save(text: String) -> Result<Vec<GuardRuleDto>, ApiError> {
    let settings = state::app()?.settings.update(|settings| {
        settings.guard_rules = guard::parse_rules(&text, &settings.guard_rules);
    });
    Ok(rules_dto(&settings.guard_rules))
}

/// Goes back to the rules Somme starts with.
#[frb(sync)]
pub fn guard_reset() -> Result<Vec<GuardRuleDto>, ApiError> {
    let settings = state::app()?.settings.update(|settings| settings.guard_rules = guard::default_rules());
    Ok(rules_dto(&settings.guard_rules))
}

/// Switches one rule between Block and Ask.
#[frb(sync)]
pub fn guard_flip(index: u32) -> Result<Vec<GuardRuleDto>, ApiError> {
    let settings = state::app()?.settings.update(|settings| {
        if let Some(rule) = settings.guard_rules.get_mut(index as usize) {
            rule.action = match rule.action {
                RuleAction::Block => RuleAction::Ask,
                RuleAction::Ask => RuleAction::Block,
            };
        }
    });
    Ok(rules_dto(&settings.guard_rules))
}

/// What the guard would do with a command.
pub struct GuardVerdictDto {
    /// `run`, `ask` or `block`.
    pub decision: String,
    pub reason: String,
    /// Who checked it, and how sure, as a sentence.
    pub by: String,
}

/// Checks a command against the rules as typed, as an agent's would be.
pub async fn guard_check(command: String, rules: String) -> Result<GuardVerdictDto, ApiError> {
    let app = state::app()?;
    let mut settings = app.settings.get();
    settings.guard_rules = guard::parse_rules(&rules, &settings.guard_rules);
    let services = app.services.clone();
    let verdict = somme_core::runtime::io(async move {
        let action = Action::command(command.trim().to_owned(), None, "you, trying a rule");
        ai::guard_with(&services, &settings, action).await
    })
    .await;
    let sure = verdict.probability.map(|sure| format!(" {:.0}% sure the rule applies.", sure * 100.0)).unwrap_or_default();
    Ok(GuardVerdictDto {
        decision: match verdict.decision {
            Decision::Run => "run",
            Decision::Ask => "ask",
            Decision::Block => "block",
        }
        .to_owned(),
        reason: verdict.reason,
        by: format!("{}{sure}", checked_by(verdict.by)),
    })
}
