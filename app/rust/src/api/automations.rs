//! Automations: saved flows of steps, their runs as they happen, and the
//! vault values they use. A flow travels as JSON, the same text it is saved
//! as, so the app can change any part of it.

use std::collections::{BTreeMap, HashMap};
use std::sync::Arc;

use flutter_rust_bridge::frb;
use futures::channel::mpsc;
use futures::StreamExt as _;
use parking_lot::Mutex;
use serde_json::{json, Value};
use somme_application::dto::AutomationInput;
use somme_automation::schema::{self, problems, Test};
use somme_automation::{dry, layout, readonly, schedule, templates, Automation, Edge, Node, NodeKind, RunRecord, RunStatus, StartedBy};
use somme_core::ai::{self, Feature};
use somme_core::automations::runner::{self, Runner, Update};
use somme_core::automations::{mcp_tools, scheduler, vault};
use somme_core::computer::Banner;
use somme_core::runtime;

use super::app::{run, ApiError};
use crate::frb_generated::StreamSink;
use crate::state;

/// Runs listed per automation.
const SHOWN_RUNS: usize = 20;

/// The kinds of step, in the order they are offered.
const KINDS: &[&str] = &["command", "local", "copy", "if", "wait", "ask", "notify", "http", "tls", "dns", "decide", "write", "agent"];

struct Live {
    /// Runs this session has seen, by run id: the running ones, and the last
    /// few that ended. Older ones are read from disk.
    runs: HashMap<String, RunRecord>,
    /// Runs that ended, oldest first.
    ended: std::collections::VecDeque<String>,
    /// The newest run of each automation, by automation id.
    latest: BTreeMap<String, RunRecord>,
}

static RUNNER: Mutex<Option<Arc<Runner>>> = Mutex::new(None);
static LIVE: Mutex<Option<Live>> = Mutex::new(None);

/// How many runs that ended are kept in memory, the rest being on disk.
const KEPT_ENDED: usize = 20;
static SINK: Mutex<Option<StreamSink<AutosEvent>>> = Mutex::new(None);

pub enum AutosEvent {
    /// A run started, moved on or ended.
    Runs,
    /// An automation has something to tell the user, as a notification.
    Note { title: String, body: String },
    /// An agent uses the screen now, or stopped. `who` is None when it stopped.
    Screen { who: Option<String> },
}

fn send(event: AutosEvent) {
    if let Some(sink) = SINK.lock().as_ref() {
        let _ = sink.add(event);
    }
}

fn failed(message: impl Into<String>) -> ApiError {
    ApiError::new("failed", message)
}

fn invalid(message: impl Into<String>) -> ApiError {
    ApiError::new("validation", message)
}

/// The stop of the agent that uses the screen now.
static SCREEN_STOP: Mutex<Option<Arc<std::sync::atomic::AtomicBool>>> = Mutex::new(None);

/// Starts the schedules here, once this app takes them from the background
/// service after starting.
#[frb(ignore)]
pub(crate) fn run_schedules() {
    if let Some(runner) = RUNNER.lock().clone() {
        runtime::handle().spawn(scheduler::run(runner));
    }
}

/// Starts the runner, and the schedules when this Somme is the one that
/// runs them. Called once, when the app starts.
#[frb(ignore)]
pub fn start(app: &state::App) {
    let (updates, mut incoming) = mpsc::unbounded();
    let (asks, mut asked) = mpsc::unbounded();
    let (notes, mut noted) = mpsc::unbounded::<(String, String)>();
    let (banner, mut banners) = mpsc::unbounded();
    let made = Runner::new(app.services.clone(), Some(updates), Some(asks), Some(notes), Some(banner));
    runner::share(made.clone());
    *LIVE.lock() = Some(Live { runs: HashMap::new(), ended: Default::default(), latest: made.history().latest() });
    // Another Somme holds the lock and runs the schedules.
    if somme_core::mcp::holds_lock() {
        runtime::handle().spawn(scheduler::run(made.clone()));
    }
    *RUNNER.lock() = Some(made);
    let handle = runtime::handle();
    handle.spawn(async move {
        while let Some(update) = incoming.next().await {
            if let Some(live) = LIVE.lock().as_mut() {
                match update {
                    Update::Started(head) => {
                        let record = RunRecord::new(head);
                        live.latest.insert(record.head.automation_id.clone(), record.clone());
                        live.runs.insert(record.head.id.clone(), record);
                    }
                    Update::Event { run, event } => {
                        if let Some(record) = live.runs.get_mut(&run) {
                            record.apply(&event);
                            live.latest.insert(record.head.automation_id.clone(), record.clone());
                            // An automation on a schedule runs all day: only the
                            // last runs that ended stay here.
                            if record.ended.is_some() && !live.ended.contains(&run) {
                                if record.status == RunStatus::Failed {
                                    crate::alerts::run_failed();
                                }
                                live.ended.push_back(run);
                                while live.ended.len() > KEPT_ENDED {
                                    if let Some(old) = live.ended.pop_front() {
                                        live.runs.remove(&old);
                                    }
                                }
                            }
                        }
                    }
                }
            }
            send(AutosEvent::Runs);
            super::news::changed();
        }
    });
    handle.spawn(async move {
        while let Some(ask) = asked.next().await {
            super::agents::ask(ask);
        }
    });
    handle.spawn(async move {
        while let Some((title, body)) = noted.next().await {
            send(AutosEvent::Note { title, body });
        }
    });
    handle.spawn(async move {
        while let Some(banner) = banners.next().await {
            match banner {
                Banner::Show { who, stop } => {
                    *SCREEN_STOP.lock() = Some(stop);
                    send(AutosEvent::Screen { who: Some(who) });
                }
                Banner::Hide => {
                    *SCREEN_STOP.lock() = None;
                    send(AutosEvent::Screen { who: None });
                }
            }
        }
    });
}

/// Stops every run, as the app quits.
#[frb(ignore)]
pub fn stop() {
    if let Some(runner) = RUNNER.lock().as_ref() {
        runner.cancel_all();
    }
}

fn runner() -> Result<Arc<Runner>, ApiError> {
    RUNNER.lock().clone().ok_or_else(|| failed("Somme is still starting."))
}

fn parse(document: &str) -> Result<Automation, ApiError> {
    Automation::from_json(document).map_err(invalid)
}

/// Runs and notes from automations, as they happen.
pub fn autos_events(sink: StreamSink<AutosEvent>) {
    *SINK.lock() = Some(sink);
}

/// Takes the screen back from the agent that uses it.
#[frb(sync)]
pub fn auto_screen_stop() {
    if let Some(stop) = SCREEN_STOP.lock().as_ref() {
        stop.store(true, std::sync::atomic::Ordering::SeqCst);
    }
}

// ---------------------------------------------------------------- saved

pub struct AutoDto {
    pub id: String,
    /// The flow, as JSON.
    pub document: String,
    pub updated_at: i64,
}

pub struct AutosDto {
    pub saved: Vec<AutoDto>,
    /// Saved ones that could not be read, like from a newer Somme.
    pub unreadable: u32,
}

pub async fn autos_list() -> Result<AutosDto, ApiError> {
    let services = state::app()?.services.clone();
    let views = run(async move { services.automations.list().await }).await?;
    let mut saved = Vec::new();
    let mut unreadable = 0;
    for view in views {
        match Automation::from_json(&view.document) {
            Ok(mut automation) => {
                automation.id = view.id.to_string();
                saved.push(AutoDto { id: automation.id.clone(), document: automation.to_json(), updated_at: view.updated_at });
            }
            Err(_) => unreadable += 1,
        }
    }
    Ok(AutosDto { saved, unreadable })
}

/// Saves a flow, new or changed, and gives back its id.
pub async fn auto_save(document: String) -> Result<String, ApiError> {
    let services = state::app()?.services.clone();
    let mut automation = parse(&document)?;
    let id = automation.id.parse::<somme_domain::Id>().ok();
    // The table's id is the one that counts.
    automation.id.clear();
    let input = AutomationInput { id, document: automation.to_json() };
    let view = run(async move { services.automations.save(input).await })
        .await
        .map_err(|err| failed(format!("Could not save the automation: {err}")))?;
    Ok(view.id.to_string())
}

/// Deletes a flow and its run history.
pub async fn auto_delete(id: String) -> Result<(), ApiError> {
    let services = state::app()?.services.clone();
    let parsed = super::app::parse_id(&id)?;
    runner()?.history().forget(&id);
    if let Some(live) = LIVE.lock().as_mut() {
        live.latest.remove(&id);
    }
    run(async move { services.automations.delete(parsed).await }).await?;
    Ok(())
}

/// An empty flow with this name.
#[frb(sync)]
pub fn auto_new(name: String) -> String {
    Automation::new(name).to_json()
}

/// What stops a flow from running, most important first.
#[frb(sync)]
pub fn auto_problems(document: String) -> Vec<String> {
    match Automation::from_json(&document) {
        Ok(automation) => problems(&automation),
        Err(err) => vec![err],
    }
}

/// The vault values a flow names, like `DB_PASSWORD` for `{{vault.DB_PASSWORD}}`.
#[frb(sync)]
pub fn auto_vault_used(document: String) -> Vec<String> {
    Automation::from_json(&document).map(|automation| schema::vault_names(&automation).into_iter().collect()).unwrap_or_default()
}

// ---------------------------------------------------------------- steps

/// One kind of step.
pub struct AutoKindDto {
    /// Its name in a flow's JSON, like `command`.
    pub kind: String,
    /// Its name for people, like `Run a command`.
    pub name: String,
    /// The ways out a line can leave from. A line with no way named takes the first.
    pub ports: Vec<String>,
    pub uses_ai: bool,
    /// It runs, changes or sends something.
    pub acts: bool,
    /// How long one try may take, in seconds, when the step sets none.
    pub default_timeout: u64,
    /// It can be added now: AI kinds need AI and their own switch on.
    pub offered: bool,
}

#[frb(sync)]
pub fn auto_kinds() -> Result<Vec<AutoKindDto>, ApiError> {
    let settings = state::app()?.settings.get();
    Ok(KINDS
        .iter()
        .filter_map(|name| {
            let kind = schema::blank(name)?;
            let offered = match *name {
                "decide" => ai::allowed(&settings, Feature::Decide),
                "write" => ai::allowed(&settings, Feature::Write),
                "agent" => ai::allowed(&settings, Feature::Agent),
                _ => true,
            };
            Some(AutoKindDto {
                kind: (*name).to_owned(),
                name: kind.name().to_owned(),
                ports: kind.ports().iter().map(|port| (*port).to_owned()).collect(),
                uses_ai: kind.uses_ai(),
                acts: kind.acts(),
                default_timeout: kind.default_timeout(),
                offered,
            })
        })
        .collect())
}

/// One test an If step can make.
pub struct AutoTestDto {
    /// Its name in a flow's JSON, like `not_contains`.
    pub value: String,
    /// Its words, like `does not contain`.
    pub words: String,
    /// It compares with a second value.
    pub needs_against: bool,
}

#[frb(sync)]
pub fn auto_tests() -> Vec<AutoTestDto> {
    Test::ALL
        .iter()
        .map(|test| AutoTestDto {
            value: serde_json::to_value(test).ok().and_then(|value| value.as_str().map(str::to_owned)).unwrap_or_default(),
            words: test.words().to_owned(),
            needs_against: test.needs_against(),
        })
        .collect()
}

/// A flow after a change, and the step the change made or picked.
pub struct AutoChangedDto {
    pub document: String,
    pub step: Option<String>,
}

fn id_base(kind: &NodeKind) -> &'static str {
    match kind {
        NodeKind::Command { .. } => "command",
        NodeKind::Local { .. } => "local",
        NodeKind::If { .. } => "check",
        NodeKind::Wait { .. } => "wait",
        NodeKind::Notify { .. } => "notify",
        NodeKind::Decide { .. } => "decide",
        NodeKind::Write { .. } => "write",
        NodeKind::Copy { .. } => "copy",
        NodeKind::Ask { .. } => "ask",
        NodeKind::Http { .. } => "http",
        NodeKind::Tls { .. } => "cert",
        NodeKind::Dns { .. } => "dns",
        NodeKind::Agent { .. } => "agent",
    }
}

/// Adds a step of this kind, placed under the step `after` and joined to it.
#[frb(sync)]
pub fn auto_add_step(document: String, kind: String, after: Option<String>) -> Result<AutoChangedDto, ApiError> {
    let mut draft = parse(&document)?;
    let after = after.filter(|id| draft.node(id).is_some());
    let kind = match schema::blank(&kind) {
        // A notification is named after its flow until it is given its own.
        Some(NodeKind::Notify { .. }) => NodeKind::Notify { title: draft.name.clone(), body: String::new() },
        Some(kind) => kind,
        None => return Err(invalid("Somme does not know that kind of step.")),
    };
    let id = schema::free_id(&draft, id_base(&kind));
    let mut node = Node::new(id.clone(), kind);
    // A check looks at what the step before it said.
    if let Some(after) = &after {
        let said = format!("{{{{nodes.{after}.output}}}}");
        match &mut node.kind {
            NodeKind::If { value, .. } => *value = said,
            NodeKind::Decide { about, .. } => *about = said,
            NodeKind::Write { prompt } => *prompt = format!("Say in 3 short lines what this means:\n{said}"),
            NodeKind::Ask { message, .. } => *message = said,
            _ => {}
        }
    }
    node.at = layout::place_new(&draft, after.as_deref());
    draft.nodes.push(node);
    if let Some(after) = after {
        draft.edges.push(Edge::new(after, id.clone()));
    }
    Ok(AutoChangedDto { document: draft.to_json(), step: Some(id) })
}

/// Joins the way out `port` of the step `from` to the step `to`.
#[frb(sync)]
pub fn auto_connect(document: String, from: String, port: String, to: String) -> Result<String, ApiError> {
    let mut draft = parse(&document)?;
    if from == to {
        return Ok(document);
    }
    let first = draft.node(&from).map(|node| node.kind.ports()[0]);
    let port = (first != Some(port.as_str())).then_some(port);
    let edge = Edge { from, port, to };
    if draft.edges.contains(&edge) {
        return Ok(document);
    }
    let looped = |automation: &Automation| problems(automation).iter().any(|problem| problem.contains("loop"));
    let had_loop = looped(&draft);
    draft.edges.push(edge);
    if looped(&draft) && !had_loop {
        return Err(invalid("That line would make a loop. A step can't lead back to a step before it."));
    }
    Ok(draft.to_json())
}

/// Lines the steps up.
#[frb(sync)]
pub fn auto_tidy(document: String) -> Result<String, ApiError> {
    let mut draft = parse(&document)?;
    layout::tidy(&mut draft);
    Ok(draft.to_json())
}

/// A schedule in words, like `Every day at 9:00`.
#[frb(sync)]
pub fn auto_schedule_words(schedule: String) -> String {
    schedule::words(&schedule)
}

/// Why a schedule can't be used, if it can't.
#[frb(sync)]
pub fn auto_schedule_problem(schedule: String) -> Option<String> {
    schedule::Cron::parse(&schedule).err()
}

/// A flow to start from.
pub struct AutoTemplateDto {
    pub name: String,
    pub description: String,
    /// Like `4 steps · Every hour · Uses AI`.
    pub meta: String,
    pub document: String,
}

#[frb(sync)]
pub fn auto_templates() -> Vec<AutoTemplateDto> {
    templates::all()
        .into_iter()
        .map(|template| {
            let when = match template.start.schedule.as_deref() {
                Some(schedule) => schedule::words(schedule),
                None => "By hand".to_owned(),
            };
            let steps = template.nodes.len();
            let ai = template.nodes.iter().any(|node| node.kind.uses_ai());
            AutoTemplateDto {
                meta: format!("{steps} steps \u{00b7} {when}{}", if ai { " \u{00b7} Uses AI" } else { "" }),
                name: template.name.clone(),
                description: template.description.clone(),
                document: template.to_json(),
            }
        })
        .collect()
}

/// When a flow runs next, in words.
pub struct AutoNextDto {
    pub text: String,
    /// The schedule can't be read, and `text` says why.
    pub bad: bool,
}

/// None when a flow has no schedule.
#[frb(sync)]
pub fn auto_next_run(document: String) -> Option<AutoNextDto> {
    let automation = Automation::from_json(&document).ok()?;
    Some(match scheduler::next_run(&automation)? {
        Ok(when) => AutoNextDto { text: format!("{when}."), bad: false },
        Err(problem) => AutoNextDto { text: problem, bad: true },
    })
}

/// A tool server's tool as people read it: `github: create_issue`.
fn tool_label(name: &str) -> String {
    match name.strip_prefix(mcp_tools::PREFIX).and_then(|rest| rest.split_once("__")) {
        Some((server, tool)) => format!("{server}: {tool}"),
        None => name.to_owned(),
    }
}

/// What a flow may change while it runs.
pub struct AutoScopeDto {
    pub lines: Vec<String>,
    /// The user said yes to exactly this.
    pub approved: bool,
}

/// None when a flow says nothing about what it may change.
#[frb(sync)]
pub fn auto_scope(document: String) -> Option<AutoScopeDto> {
    let automation = Automation::from_json(&document).ok()?;
    let scope = &automation.scope;
    if scope.is_empty() {
        return None;
    }
    let mut lines = Vec::new();
    if !scope.paths.is_empty() {
        let verb = if scope.delete { "Changes and deletes in" } else { "Changes files in" };
        lines.push(format!("{verb} {}", scope.paths.join(", ")));
    }
    if !scope.sends.is_empty() {
        lines.push(format!("Sends to {}", scope.sends.join(", ")));
    }
    if !scope.services.is_empty() {
        lines.push(format!("Restarts {}", scope.services.join(", ")));
    }
    if scope.sudo {
        lines.push("Uses sudo".into());
    }
    if !scope.tools.is_empty() {
        lines.push(format!("Uses {}", scope.tools.iter().map(|name| tool_label(name)).collect::<Vec<_>>().join(", ")));
    }
    Some(AutoScopeDto { lines, approved: automation.scope_approved() })
}

/// The user's yes to what a flow may change, as it is now.
#[frb(sync)]
pub fn auto_scope_approve(document: String) -> Result<String, ApiError> {
    let mut draft = parse(&document)?;
    draft.scope_ok = draft.scope.key();
    Ok(draft.to_json())
}

/// What a run wanted to do past what its flow may change.
pub struct AutoWantedDto {
    /// Like `change /etc/hosts`.
    pub what: String,
    /// The flow may do it by now.
    pub allowed: bool,
}

/// `kind` is `path`, `send`, `service`, `tool` or `delete`.
#[frb(sync)]
pub fn auto_wanted(document: String, kind: String, value: String) -> AutoWantedDto {
    let scope = Automation::from_json(&document).map(|automation| automation.scope).unwrap_or_default();
    let allowed = match kind.as_str() {
        "path" => scope.paths.contains(&value),
        "send" => scope.sends.contains(&value),
        "service" => scope.services.contains(&value),
        "tool" => scope.tools.contains(&value),
        "delete" => scope.delete,
        _ => false,
    };
    let what = match kind.as_str() {
        "path" => format!("change {value}"),
        "send" => format!("send to {value}"),
        "service" => format!("act on the service {value}"),
        "tool" => format!("use {}", tool_label(&value)),
        "delete" => "delete things".to_owned(),
        _ => "go past what it may change".to_owned(),
    };
    AutoWantedDto { what, allowed }
}

/// Lets a flow change what one of its runs wanted to, from now on. Asking
/// for it is the user's yes to the wider scope.
#[frb(sync)]
pub fn auto_scope_widen(document: String, kind: String, value: String) -> Result<String, ApiError> {
    let mut draft = parse(&document)?;
    let scope = &mut draft.scope;
    let value = value.trim().to_owned();
    match kind.as_str() {
        "path" if !value.is_empty() && !scope.paths.contains(&value) => scope.paths.push(value),
        "send" if !value.is_empty() && !scope.sends.contains(&value) => scope.sends.push(value),
        "service" if !value.is_empty() && !scope.services.contains(&value) => scope.services.push(value),
        "tool" if !value.is_empty() && !scope.tools.contains(&value) => scope.tools.push(value),
        "delete" => scope.delete = true,
        _ => return Ok(document),
    }
    draft.scope_ok = draft.scope.key();
    Ok(draft.to_json())
}

/// Whether a command only looks and changes nothing.
#[frb(sync)]
pub fn auto_only_looks(command: String) -> bool {
    readonly::check(&command).is_ok()
}

/// One step of a dry run.
pub struct AutoDryDto {
    pub title: String,
    /// What it would do, with its values filled in.
    pub does: String,
}

/// Every step with its values filled in. Runs nothing.
#[frb(sync)]
pub fn auto_dry_run(document: String, inputs: HashMap<String, String>) -> Vec<AutoDryDto> {
    let Ok(automation) = Automation::from_json(&document) else { return Vec::new() };
    let inputs: BTreeMap<String, String> = inputs.into_iter().collect();
    dry::dry_run(&automation, &inputs).into_iter().map(|step| AutoDryDto { title: step.title, does: step.does }).collect()
}

// ---------------------------------------------------------------- runs

/// Starts a run by hand and gives its id.
#[frb(sync)]
pub fn auto_run(document: String, inputs: HashMap<String, String>) -> Result<String, ApiError> {
    let automation = parse(&document)?;
    runner()?.start(automation, inputs.into_iter().collect(), StartedBy::You).map_err(invalid)
}

#[frb(sync)]
pub fn auto_cancel(run: String) {
    if let Some(runner) = RUNNER.lock().as_ref() {
        runner.cancel(&run);
    }
}

fn run_json(record: &RunRecord, runner: &Runner) -> Value {
    let mut value = serde_json::to_value(record).unwrap_or(Value::Null);
    if let Some(fields) = value.as_object_mut() {
        // A run Somme closed on still says it is running.
        fields.insert("live".into(), json!(runner.is_running(&record.head.id)));
        fields.insert("by_words".into(), json!(record.head.by.words()));
    }
    value
}

/// The runs a phone is shown, newest first: those of this session, and the
/// newest of each automation before it.
#[frb(ignore)]
pub(crate) fn news_runs() -> Vec<Value> {
    let Ok(runner) = runner() else { return Vec::new() };
    let live = LIVE.lock();
    let Some(live) = live.as_ref() else { return Vec::new() };
    let mut runs: Vec<&RunRecord> = live.runs.values().collect();
    for latest in live.latest.values() {
        if !live.runs.contains_key(&latest.head.id) {
            runs.push(latest);
        }
    }
    runs.sort_by(|a, b| b.started.cmp(&a.started).then_with(|| b.head.id.cmp(&a.head.id)));
    runs.into_iter().map(|record| brief(run_json(record, &runner))).collect()
}

/// A run without what its steps gave: that can be long, and a phone shows
/// how it went only.
fn brief(mut run: Value) -> Value {
    let steps = run.get_mut("steps").and_then(Value::as_object_mut);
    for step in steps.into_iter().flat_map(|steps| steps.values_mut()).filter_map(Value::as_object_mut) {
        step.remove("result");
        step.remove("notes");
        if let Some(Value::String(summary)) = step.get_mut("summary") {
            if let Some((end, _)) = summary.char_indices().nth(400) {
                summary.truncate(end);
            }
        }
    }
    if let Some(head) = run.get_mut("head").and_then(Value::as_object_mut) {
        head.remove("inputs");
    }
    run
}

/// Starts a saved automation, as the user said on their phone.
#[frb(ignore)]
pub(crate) async fn start_saved(id: &str) -> Result<(), String> {
    let services = state::app().map_err(|err| err.message)?.services.clone();
    let views = run(async move { services.automations.list().await }).await.map_err(|err| err.to_string())?;
    let view = views.into_iter().find(|view| view.id.to_string() == id).ok_or("That automation is not on this computer yet.")?;
    let mut automation = Automation::from_json(&view.document)?;
    automation.id = view.id.to_string();
    let runner = runner().map_err(|err| err.message)?;
    if runner.is_automation_running(&automation.id) {
        return Err(format!("“{}” runs already.", automation.name));
    }
    runner.start(automation, BTreeMap::new(), StartedBy::You).map(|_| ())
}

/// Stops a run, as the user said on their phone.
#[frb(ignore)]
pub(crate) fn stop_run(run: &str) -> Result<(), String> {
    let runner = runner().map_err(|err| err.message)?;
    if !runner.is_running(run) {
        return Err("It has ended already.".into());
    }
    runner.cancel(run);
    Ok(())
}

/// The newest run of each automation, as JSON: a map from automation id.
#[frb(sync)]
pub fn autos_latest() -> Result<String, ApiError> {
    let runner = runner()?;
    let live = LIVE.lock();
    let latest: serde_json::Map<String, Value> = live
        .as_ref()
        .map(|live| live.latest.iter().map(|(id, record)| (id.clone(), run_json(record, &runner))).collect())
        .unwrap_or_default();
    Ok(Value::Object(latest).to_string())
}

/// Past runs of one automation, newest first, with the live ones, as a JSON list.
#[frb(sync)]
pub fn auto_runs(id: String) -> Result<String, ApiError> {
    let runner = runner()?;
    // This session's runs as they are now, then the ones kept on disk.
    let mut runs: Vec<RunRecord> =
        LIVE.lock().as_ref().map(|live| live.runs.values().filter(|run| run.head.automation_id == id).cloned().collect()).unwrap_or_default();
    for run in runner.history().runs(&id, SHOWN_RUNS) {
        if !runs.iter().any(|live| live.head.id == run.head.id) {
            runs.push(run);
        }
    }
    runs.sort_by(|a, b| b.started.cmp(&a.started).then_with(|| b.head.id.cmp(&a.head.id)));
    runs.truncate(SHOWN_RUNS);
    Ok(Value::Array(runs.iter().map(|record| run_json(record, &runner)).collect()).to_string())
}

// ---------------------------------------------------------------- vault values

async fn vault_values() -> Result<BTreeMap<String, String>, ApiError> {
    let services = state::app()?.services.clone();
    run(async move { vault::load(&services).await }).await.map_err(failed)
}

async fn vault_keep(values: BTreeMap<String, String>) -> Result<Vec<String>, ApiError> {
    let services = state::app()?.services.clone();
    let names = values.keys().cloned().collect();
    run(async move { vault::save(&services, &values).await }).await.map_err(failed)?;
    Ok(names)
}

/// The vault values' names. The values themselves never leave the core.
pub async fn auto_vault_names() -> Result<Vec<String>, ApiError> {
    Ok(vault_values().await?.into_keys().collect())
}

/// Keeps a value under a name. A name that is already there gets the new value.
pub async fn auto_vault_set(name: String, value: String) -> Result<Vec<String>, ApiError> {
    let name = name.trim().to_owned();
    if let Some(problem) = vault::check(&name, &value) {
        return Err(invalid(problem));
    }
    let mut values = vault_values().await?;
    values.insert(name, value);
    vault_keep(values).await
}

pub async fn auto_vault_remove(name: String) -> Result<Vec<String>, ApiError> {
    let mut values = vault_values().await?;
    values.remove(&name);
    vault_keep(values).await
}
