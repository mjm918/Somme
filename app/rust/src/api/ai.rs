//! Settings → AI: the LLM providers and their keys, Jev, web search, tool
//! servers, skills, and what the assistant remembers. The switches
//! themselves travel with the other settings.

use std::time::Duration;

use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use somme_ai::jev::Jev;
use somme_ai::llm::{self, Llm, LlmConfig, PRESETS, Region};
use somme_automation::web::{self, Service};
use somme_core::ai::{self, Feature, KeyName};
use somme_core::automations::{mcp_tools, memory, skill_install, skills};
use somme_core::settings::{AiSettings, LlmProvider};
use somme_core::APP_NAME;

use super::app::ApiError;
use crate::state;

/// Tool names shown for a running server.
const SHOWN_TOOLS: usize = 8;
/// Lines of a found skill shown before it is installed.
const SHOWN_LINES: usize = 30;

/// Skills found at a link, waiting for the user to read and install them.
static FOUND: Mutex<Vec<skill_install::Found>> = Mutex::new(Vec::new());

fn failed(err: impl ToString) -> ApiError {
    ApiError::new("failed", err.to_string())
}

/// A test may only talk to servers on this computer: its own stand-ins.
fn only_here(address: &str) -> Result<(), ApiError> {
    if state::test_mode() && !llm::is_local(address) {
        return Err(ApiError::new("failed", "A test can't reach the web."));
    }
    Ok(())
}

/// `jev`, `search`, or an LLM provider's id.
fn key_name(name: &str) -> KeyName {
    match name {
        "jev" => KeyName::Jev,
        "search" => KeyName::Search,
        id => KeyName::Llm(id.to_owned()),
    }
}

/// A well-known LLM service.
pub struct AiPresetDto {
    pub name: String,
    pub base_url: String,
    /// Servers on this computer need no key.
    pub needs_key: bool,
    /// `Popular`, `China` or `On this computer`.
    pub group: String,
}

/// The well-known LLM services, in the order to show them.
#[frb(sync)]
pub fn ai_presets() -> Vec<AiPresetDto> {
    let group = |title: &str, region: Region| {
        PRESETS.iter().filter(move |preset| preset.region == region).map({
            let title = title.to_owned();
            move |preset| AiPresetDto {
                name: preset.name.to_owned(),
                base_url: preset.base_url.to_owned(),
                needs_key: preset.needs_key,
                group: title.clone(),
            }
        })
    };
    group("Popular", Region::Global).chain(group("China", Region::China)).chain(group("On this computer", Region::Local)).collect()
}

/// What an address is, for the form under it.
pub struct AiAddressDto {
    /// The well-known service's name, if it is one.
    pub preset: Option<String>,
    /// On this computer, so nothing leaves it and no key is needed.
    pub local: bool,
    /// Where text goes, in plain words. Empty for an empty address.
    pub said: String,
}

#[frb(sync)]
pub fn ai_address(base_url: String) -> AiAddressDto {
    let address = base_url.trim();
    let local = llm::is_local(address);
    let said = if address.is_empty() {
        String::new()
    } else if local {
        "This server is on this computer, so nothing leaves it.".to_owned()
    } else {
        let host = address.split_once("://").map_or(address, |(_, rest)| rest).split('/').next().unwrap_or_default();
        format!("Commands and text go to {host}. {APP_NAME} hides the passwords and keys it knows first.")
    };
    AiAddressDto { preset: llm::preset_for(address).map(|preset| preset.name.to_owned()), local, said }
}

pub struct AiProviderDto {
    pub id: String,
    /// What the user called it. May be empty.
    pub name: String,
    /// Its name, or where it is when it has none.
    pub label: String,
    pub base_url: String,
    pub model: String,
    /// Its own model and those it listed, to pick from.
    pub models: Vec<String>,
    pub has_key: bool,
    /// It has an address, a model, and a key if it needs one.
    pub ready: bool,
    pub main: bool,
}

/// The provider and model one use has picked.
pub struct AiUseDto {
    /// `builder`, `decide`, `write`, `agent` or `ask`.
    pub name: String,
    /// Empty with an empty model: the main model.
    pub provider: String,
    pub model: String,
}

pub struct AiStateDto {
    pub providers: Vec<AiProviderDto>,
    pub uses: Vec<AiUseDto>,
    pub jev_key: bool,
    pub search_key: bool,
    /// The default Jev model, shown when none is typed.
    pub jev_default: String,
    /// AI is on and an LLM is ready.
    pub configured: bool,
}

fn uses() -> [(&'static str, Feature); 5] {
    [("builder", Feature::Builder), ("decide", Feature::Decide), ("write", Feature::Write), ("agent", Feature::Agent), ("ask", Feature::Ask)]
}

/// Where a use keeps its provider and model.
fn slots(ai: &mut AiSettings, feature: Feature) -> Option<(&mut String, &mut String)> {
    match feature {
        Feature::Builder => Some((&mut ai.builder_provider, &mut ai.builder_model)),
        Feature::Decide => Some((&mut ai.decide_provider, &mut ai.decide_model)),
        Feature::Write => Some((&mut ai.write_provider, &mut ai.write_model)),
        Feature::Agent | Feature::Computer => Some((&mut ai.agent_provider, &mut ai.agent_model)),
        Feature::Ask => Some((&mut ai.ask_provider, &mut ai.ask_model)),
        // These use the main model.
        Feature::Guard | Feature::Looks => None,
    }
}

/// What a use has picked. A model saved without a provider was the main
/// provider's; a provider since removed is no pick.
fn picked(ai: &AiSettings, feature: Feature) -> (String, String) {
    let mut copy = ai.clone();
    let Some((provider, model)) = slots(&mut copy, feature).map(|(provider, model)| (provider.trim().to_owned(), model.trim().to_owned())) else {
        return Default::default();
    };
    let owner = match (provider.is_empty(), model.is_empty()) {
        (true, true) => None,
        (true, false) => ai.main(),
        (false, _) => ai.provider(&provider),
    };
    owner.map_or_else(Default::default, |owner| (owner.id.clone(), if model.is_empty() { owner.model.trim().to_owned() } else { model }))
}

/// Everything the page shows that is not a plain setting.
pub async fn ai_state() -> Result<AiStateDto, ApiError> {
    let app = state::app()?;
    let settings = app.settings.get();
    let services = app.services.clone();
    let saved = {
        let settings = settings.clone();
        somme_core::runtime::io(async move { ai::saved_keys(&services, &settings).await }).await
    };
    let main = settings.ai.main().map(|main| main.id.clone());
    let providers = settings
        .ai
        .providers
        .iter()
        .map(|provider| AiProviderDto {
            id: provider.id.clone(),
            name: provider.name.clone(),
            label: provider.label(),
            base_url: provider.base_url.clone(),
            model: provider.model.clone(),
            models: provider.all_models(),
            has_key: saved.llm.contains(&provider.id),
            ready: ai::is_ready(provider, &saved),
            main: main.as_deref() == Some(provider.id.as_str()),
        })
        .collect();
    let uses = uses()
        .into_iter()
        .map(|(name, feature)| {
            let (provider, model) = picked(&settings.ai, feature);
            AiUseDto { name: name.to_owned(), provider, model }
        })
        .collect();
    Ok(AiStateDto {
        providers,
        uses,
        jev_key: saved.jev,
        search_key: saved.search,
        jev_default: somme_ai::jev::DEFAULT_MODEL.to_owned(),
        configured: ai::is_configured(&settings, &saved),
    })
}

/// Adds an empty provider and gives its id. The first one is the main one.
#[frb(sync)]
pub fn ai_add_provider() -> Result<String, ApiError> {
    let app = state::app()?;
    let mut id = String::new();
    app.settings.update(|settings| {
        let provider = LlmProvider::new(&settings.ai.providers);
        id = provider.id.clone();
        if settings.ai.providers.is_empty() {
            settings.ai.main_provider = provider.id.clone();
        }
        settings.ai.providers.push(provider);
    });
    Ok(id)
}

/// Saves a provider's name, address and model.
#[frb(sync)]
pub fn ai_set_provider(id: String, name: String, base_url: String, model: String) -> Result<(), ApiError> {
    state::app()?.settings.update(|settings| {
        if let Some(provider) = settings.ai.provider_mut(&id) {
            provider.name = name.trim().to_owned();
            provider.base_url = base_url.trim().trim_end_matches('/').to_owned();
            provider.model = model.trim().to_owned();
        }
    });
    Ok(())
}

/// Removes a provider and its key. Uses that picked it go back to the main one.
pub async fn ai_remove_provider(id: String) -> Result<(), ApiError> {
    let app = state::app()?;
    app.settings.update(|settings| {
        settings.ai.providers.retain(|provider| provider.id != id);
        if settings.ai.main_provider == id {
            settings.ai.main_provider = settings.ai.providers.first().map(|provider| provider.id.clone()).unwrap_or_default();
        }
    });
    let services = app.services.clone();
    let removed = somme_core::runtime::io(async move { ai::save_key(&services, &KeyName::Llm(id), "").await }).await;
    if let Err(err) = removed {
        tracing::warn!(%err, "could not remove a provider's key");
    }
    Ok(())
}

/// Picks the provider and model for one use: `builder`, `decide`, `write`,
/// `agent` or `ask`. Both empty: the main model.
#[frb(sync)]
pub fn ai_pick(name: String, provider: String, model: String) -> Result<(), ApiError> {
    let Some((_, feature)) = uses().into_iter().find(|(known, _)| *known == name) else {
        return Err(ApiError::new("validation", "No such use."));
    };
    state::app()?.settings.update(|settings| {
        if let Some((kept_provider, kept_model)) = slots(&mut settings.ai, feature) {
            *kept_provider = provider;
            *kept_model = model;
        }
    });
    Ok(())
}

/// Saves a key, sealed with the master password. An empty key removes it.
/// `name` is `jev`, `search`, or an LLM provider's id.
pub async fn ai_save_key(name: String, key: String) -> Result<(), ApiError> {
    let services = state::app()?.services.clone();
    somme_core::runtime::io(async move { ai::save_key(&services, &key_name(&name), key.trim()).await })
        .await
        .map_err(|err| failed(format!("Could not save the key: {err:#}")))
}

/// The models a provider's server lists. They are kept, for the chat and
/// each use to pick from.
pub async fn ai_models(id: String) -> Result<Vec<String>, ApiError> {
    let app = state::app()?;
    let settings = app.settings.get();
    let provider = settings.ai.provider(&id).cloned().ok_or_else(|| failed("Only an LLM lists models."))?;
    if provider.base_url.trim().is_empty() {
        return Err(failed("Pick a provider or type the address first."));
    }
    only_here(&provider.base_url)?;
    let services = app.services.clone();
    let models = somme_core::runtime::io(async move {
        let keys = ai::keys(&services, &settings).await;
        let config = LlmConfig { base_url: provider.base_url.clone(), api_key: keys.llm.get(&provider.id).cloned(), model: provider.model.clone() };
        Llm::new(&config).models().await
    })
    .await
    .map_err(failed)?;
    app.settings.update(|settings| {
        if let Some(provider) = settings.ai.provider_mut(&id) {
            provider.models = models.clone();
        }
    });
    Ok(models)
}

/// Tries a service with what is saved, and says how it went. `name` is
/// `jev`, `search`, or an LLM provider's id.
pub async fn ai_test(name: String) -> Result<String, ApiError> {
    let app = state::app()?;
    let settings = app.settings.get();
    let services = app.services.clone();
    match key_name(&name) {
        KeyName::Llm(id) => {
            let provider = settings.ai.provider(&id).cloned().ok_or_else(|| failed("That provider is gone."))?;
            only_here(&provider.base_url)?;
            somme_core::runtime::io(async move {
                let keys = ai::keys(&services, &settings).await;
                let config = ai::config_of(&provider, &provider.model, &keys).ok_or("Pick a model first.")?;
                let answer = Llm::new(&config).test().await.map_err(|err| err.to_string())?;
                Ok(format!("It works. The model said \u{201c}{answer}\u{201d}."))
            })
            .await
            .map_err(|err: String| failed(err))
        }
        KeyName::Jev => {
            only_here("")?;
            somme_core::runtime::io(async move {
                let key = ai::key(&services, &KeyName::Jev).await.ok_or("Paste your Jev key first.")?;
                Jev::new(key, settings.ai.jev_model.clone()).test().await.map_err(|err| err.to_string())?;
                Ok("It works.".to_owned())
            })
            .await
            .map_err(|err: String| failed(err))
        }
        KeyName::Search => {
            let service = Service::from_id(&settings.ai.search).ok_or_else(|| failed("Pick a search service first."))?;
            only_here(if service == Service::Searxng { &settings.ai.search_address } else { "" })?;
            somme_core::runtime::io(async move {
                let key = ai::key(&services, &KeyName::Search).await;
                let searcher = web::Searcher { service, key, address: settings.ai.search_address.clone() };
                let found = web::search(&searcher, &format!("{APP_NAME} SSH client"), 3, Duration::from_secs(30)).await?;
                Ok(match found.len() {
                    1 => "It works. The search found 1 result.".to_owned(),
                    count => format!("It works. The search found {count} results."),
                })
            })
            .await
            .map_err(|err: String| failed(err))
        }
    }
}

/// A web search service agents can use.
pub struct AiSearchDto {
    pub id: String,
    pub name: String,
    pub needs_key: bool,
    /// It needs its server's address.
    pub needs_address: bool,
    pub help: String,
}

#[frb(sync)]
pub fn ai_search_services() -> Vec<AiSearchDto> {
    Service::ALL
        .into_iter()
        .map(|service| AiSearchDto {
            id: service.id().to_owned(),
            name: service.name().to_owned(),
            needs_key: service.needs_key(),
            needs_address: service == Service::Searxng,
            help: service.help().to_owned(),
        })
        .collect()
}

/// What the assistant remembers about the user, newest first.
#[frb(sync)]
pub fn ai_memory() -> Result<Vec<String>, ApiError> {
    let data_dir = state::app()?.services.data_dir.clone();
    Ok(memory::load(&data_dir).into_iter().rev().map(|fact| fact.text).collect())
}

#[frb(sync)]
pub fn ai_forget(text: String) -> Result<(), ApiError> {
    memory::forget(&state::app()?.services.data_dir, &text);
    Ok(())
}

/// Whether agents can use this computer's screen.
pub struct AiScreenDto {
    pub ready: bool,
    pub said: String,
    /// The system can be asked for access.
    pub can_ask: bool,
}

#[frb(sync)]
pub fn ai_screen() -> AiScreenDto {
    let ready = somme_core::computer::platform().and_then(|platform| platform.ready());
    let can_ask = ready.is_err() && cfg!(target_os = "macos") && !state::test_mode();
    match ready {
        Ok(()) => AiScreenDto { ready: true, said: format!("{APP_NAME} can see the screen, click and type here."), can_ask },
        Err(err) => AiScreenDto { ready: false, said: err, can_ask },
    }
}

/// Asks the system to let Somme see and use the screen.
#[frb(sync)]
pub fn ai_screen_ask() {
    if state::test_mode() {
        return;
    }
    if let Ok(platform) = somme_core::computer::platform() {
        platform.ask_for_access();
    }
}

/// One MCP server agents get tools from.
pub struct AiToolServerDto {
    pub name: String,
    /// How it is started or reached, on one line.
    pub line: String,
    pub on: bool,
    /// How it is doing, in plain words.
    pub said: String,
    /// `said` is why it did not start.
    pub bad: bool,
}

#[frb(sync)]
pub fn ai_tool_servers() -> Result<Vec<AiToolServerDto>, ApiError> {
    let data_dir = state::app()?.services.data_dir.clone();
    Ok(mcp_tools::states(&data_dir)
        .into_iter()
        .map(|(server, state)| {
            let (said, bad) = match (&state, server.on) {
                (_, false) => ("Off: agents don't get its tools.".to_owned(), false),
                (mcp_tools::State::Waiting, true) => ("Starts when an agent first needs it.".to_owned(), false),
                (mcp_tools::State::Ready(tools), true) => {
                    let mut names: Vec<&str> = tools.iter().map(String::as_str).take(SHOWN_TOOLS).collect();
                    if tools.len() > SHOWN_TOOLS {
                        names.push("\u{2026}");
                    }
                    let count = if tools.len() == 1 { "1 tool".to_owned() } else { format!("{} tools", tools.len()) };
                    (format!("Running, {count}: {}", names.join(", ")), false)
                }
                (mcp_tools::State::Failed(err), true) => (err.lines().take(6).collect::<Vec<_>>().join("\n"), true),
            };
            AiToolServerDto { line: server.line(), name: server.name, on: server.on, said, bad }
        })
        .collect())
}

/// Adds the servers in pasted setup text, and gives their names.
#[frb(sync)]
pub fn ai_tool_add(text: String) -> Result<Vec<String>, ApiError> {
    mcp_tools::add(&state::app()?.services.data_dir, &text).map_err(failed)
}

/// Starts every server that is on, to show its tools. Says how it went;
/// `ok` is false when some did not start.
pub struct AiToolStartDto {
    pub ok: bool,
    pub said: String,
}

pub async fn ai_tool_start() -> Result<AiToolStartDto, ApiError> {
    let services = state::app()?.services.clone();
    let data_dir = services.data_dir.clone();
    somme_core::runtime::io(async move { mcp_tools::restart(&services).await }).await;
    let states = mcp_tools::states(&data_dir);
    let running = states.iter().filter(|(_, state)| matches!(state, mcp_tools::State::Ready(_))).count();
    let failed = states.iter().filter(|(_, state)| matches!(state, mcp_tools::State::Failed(_))).count();
    Ok(match (running, failed) {
        (_, 0) => AiToolStartDto { ok: true, said: format!("{running} running.") },
        (0, _) => AiToolStartDto { ok: false, said: "None of them started. See why under each.".into() },
        _ => AiToolStartDto { ok: false, said: format!("{running} running, {failed} did not start.") },
    })
}

#[frb(sync)]
pub fn ai_tool_set_on(name: String, on: bool) -> Result<(), ApiError> {
    mcp_tools::set_on(&state::app()?.services.data_dir, &name, on).map_err(failed)
}

#[frb(sync)]
pub fn ai_tool_remove(name: String) -> Result<(), ApiError> {
    mcp_tools::remove(&state::app()?.services.data_dir, &name).map_err(failed)
}

/// The file the tool servers are kept in, made if it is not there yet.
#[frb(sync)]
pub fn ai_tool_file() -> Result<String, ApiError> {
    let file = mcp_tools::file(&state::app()?.services.data_dir);
    if !file.exists() {
        if let Some(folder) = file.parent() {
            let _ = std::fs::create_dir_all(folder);
        }
        std::fs::write(&file, "{\n  \"mcpServers\": {}\n}\n").map_err(failed)?;
    }
    Ok(file.to_string_lossy().into_owned())
}

pub struct AiSkillDto {
    pub name: String,
    pub description: String,
}

pub struct AiSkillsDto {
    /// How many come with Somme.
    pub built_in: u32,
    /// The user's own.
    pub own: Vec<AiSkillDto>,
    /// The folder the user's own are kept in.
    pub folder: String,
}

#[frb(sync)]
pub fn ai_skills() -> Result<AiSkillsDto, ApiError> {
    let data_dir = state::app()?.services.data_dir.clone();
    Ok(AiSkillsDto {
        built_in: skills::built_in().len() as u32,
        own: skills::own(&data_dir).into_iter().map(|skill| AiSkillDto { name: skill.name, description: skill.description }).collect(),
        folder: skills::folder(&data_dir).to_string_lossy().into_owned(),
    })
}

/// The skills folder, made if it is not there yet.
#[frb(sync)]
pub fn ai_skills_folder() -> Result<String, ApiError> {
    let folder = skills::folder(&state::app()?.services.data_dir);
    std::fs::create_dir_all(&folder).map_err(failed)?;
    Ok(folder.to_string_lossy().into_owned())
}

/// A skill found at a link, to read before it is installed.
pub struct AiFoundSkillDto {
    pub name: String,
    pub description: String,
    /// The start of its text.
    pub shown: String,
    pub files: u32,
    pub from: String,
}

/// Looks for skills at a link. They wait here until installed or let go.
pub async fn ai_skill_find(link: String) -> Result<Vec<AiFoundSkillDto>, ApiError> {
    state::app()?;
    if state::test_mode() && !(link.contains("://") && llm::is_local(&link)) {
        return Err(ApiError::new("failed", "A test can't reach the web."));
    }
    let found = somme_core::runtime::io(async move { skill_install::find(link.trim()).await }).await.map_err(failed)?;
    let shown = found
        .iter()
        .map(|skill| {
            let lines: Vec<&str> = skill.text.lines().collect();
            let mut shown = lines.iter().take(SHOWN_LINES).copied().collect::<Vec<_>>().join("\n");
            if lines.len() > SHOWN_LINES {
                shown.push_str(&format!("\n({} more lines)", lines.len() - SHOWN_LINES));
            }
            AiFoundSkillDto { name: skill.name.clone(), description: skill.description.clone(), shown, files: skill.files.len() as u32, from: skill.from.clone() }
        })
        .collect();
    *FOUND.lock() = found;
    Ok(shown)
}

/// Installs the skills last found, and gives their names.
#[frb(sync)]
pub fn ai_skill_install() -> Result<Vec<String>, ApiError> {
    let data_dir = state::app()?.services.data_dir.clone();
    let mut found = FOUND.lock();
    let names = skill_install::install(&data_dir, &found).map_err(failed)?;
    found.clear();
    Ok(names)
}

/// Lets go of the skills last found.
#[frb(sync)]
pub fn ai_skill_cancel() {
    FOUND.lock().clear();
}

/// Moves one of the user's skills to the trash.
#[frb(sync)]
pub fn ai_skill_remove(name: String) -> Result<(), ApiError> {
    skills::remove(&state::app()?.services.data_dir, &name).map_err(failed)
}
