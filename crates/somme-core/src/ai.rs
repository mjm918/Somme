//! The AI features as Somme runs them: the keys, sealed with the vault in the
//! synced database, and the clients built from them. Every feature checks the
//! master switch and its own switch first, so turning AI off stops all of it.
//! Works in the app and in the background worker alike.
//!
//! Tests of the app never reach a real AI service: they have no keys.

use std::collections::{BTreeMap, BTreeSet};
use std::time::Duration;

use futures::channel::oneshot;
use somme_ai::clean::Cleaner;
use somme_ai::decide::{Asker, LlmAsker};
use somme_ai::guard::{self, Action, Decision, Verdict};
use somme_ai::jev::Jev;
use somme_ai::llm::{Llm, LlmConfig};
use somme_domain::Sealed;

use crate::services::Services;
use crate::settings::{FIRST_PROVIDER, LlmProvider, Settings};

/// Where the sealed keys are kept, in the synced preferences.
const LLM_KEY: &str = "ai.llmKey";
const JEV_KEY: &str = "ai.jevKey";
const SEARCH_KEY: &str = "ai.searchKey";

/// Which key.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum KeyName {
    /// An LLM provider's, by its id.
    Llm(String),
    Jev,
    /// The web search service's.
    Search,
}

impl KeyName {
    fn preference(&self) -> String {
        match self {
            // The first provider's key stays where the one LLM key was.
            Self::Llm(id) if id == FIRST_PROVIDER => LLM_KEY.to_owned(),
            Self::Llm(id) => format!("{LLM_KEY}.{id}"),
            Self::Jev => JEV_KEY.to_owned(),
            Self::Search => SEARCH_KEY.to_owned(),
        }
    }
}

/// One AI feature, each with its own switch.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Feature {
    Guard,
    Decide,
    Write,
    Builder,
    Agent,
    Computer,
    /// A question in a terminal's command box, answered with a command.
    Ask,
    /// Changing the app's look by chat. Only the look file is sent.
    Looks,
}

/// Whether `feature` may run: AI is on and the feature is on.
pub fn allowed(settings: &Settings, feature: Feature) -> bool {
    let ai = &settings.ai;
    ai.on
        && match feature {
            Feature::Guard => ai.guard,
            Feature::Decide => ai.decide,
            Feature::Write => ai.write,
            Feature::Builder => ai.builder,
            Feature::Agent => ai.agent,
            Feature::Computer => ai.agent && ai.computer,
            Feature::Ask => ai.ask,
            // Asked for by hand each time, so it has no switch of its own.
            Feature::Looks => true,
        }
}

/// The keys, opened. A key is missing when it is not saved or the vault is locked.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Keys {
    /// Each LLM provider's, by its id.
    pub llm: BTreeMap<String, String>,
    pub jev: Option<String>,
    pub search: Option<String>,
}

/// A key, opened.
pub async fn key(services: &Services, name: &KeyName) -> Option<String> {
    let stored = services.preferences.get(&name.preference()).await.ok().flatten()?;
    if stored.is_empty() {
        return None;
    }
    let opened = services.vault.open(&Sealed::new(stored)).ok()?;
    Some(opened.to_string()).filter(|key| !key.trim().is_empty())
}

/// Every key: Jev's, the search service's and each LLM provider's in `settings`.
pub async fn keys(services: &Services, settings: &Settings) -> Keys {
    let mut llm = BTreeMap::new();
    for provider in &settings.ai.providers {
        if let Some(opened) = key(services, &KeyName::Llm(provider.id.clone())).await {
            llm.insert(provider.id.clone(), opened);
        }
    }
    Keys { llm, jev: key(services, &KeyName::Jev).await, search: key(services, &KeyName::Search).await }
}

/// Whether a key is saved, without opening it.
pub async fn has_key(services: &Services, name: &KeyName) -> bool {
    services.preferences.get(&name.preference()).await.ok().flatten().is_some_and(|stored| !stored.is_empty())
}

/// Saves a key sealed with the vault, or removes it when `value` is empty.
pub async fn save_key(services: &Services, name: &KeyName, value: &str) -> anyhow::Result<()> {
    let value = value.trim();
    let stored = if value.is_empty() { String::new() } else { services.vault.seal(value)?.into_inner() };
    services.preferences.set(&name.preference(), &stored).await?;
    Ok(())
}

/// Which keys are saved, for screens that can't wait to ask.
#[derive(Clone, Debug, Default)]
pub struct SavedKeys {
    /// The LLM providers with a key, by id.
    pub llm: BTreeSet<String>,
    pub jev: bool,
    pub search: bool,
}

/// Looks up which keys are saved.
pub async fn saved_keys(services: &Services, settings: &Settings) -> SavedKeys {
    let mut llm = BTreeSet::new();
    for provider in &settings.ai.providers {
        if has_key(services, &KeyName::Llm(provider.id.clone())).await {
            llm.insert(provider.id.clone());
        }
    }
    SavedKeys {
        llm,
        jev: has_key(services, &KeyName::Jev).await,
        search: has_key(services, &KeyName::Search).await,
    }
}

/// Whether a provider can be asked: it has an address, a model and a key,
/// or needs none, being on this computer.
pub fn is_ready(provider: &LlmProvider, saved: &SavedKeys) -> bool {
    !provider.base_url.trim().is_empty()
        && !provider.model.trim().is_empty()
        && (saved.llm.contains(&provider.id) || somme_ai::llm::is_local(&provider.base_url))
}

/// Whether AI is on with something to ask: the main LLM provider, or Jev.
pub fn is_configured(settings: &Settings, saved: &SavedKeys) -> bool {
    let llm = settings.ai.main().is_some_and(|provider| is_ready(provider, saved));
    settings.ai.on && (llm || saved.jev)
}

/// The provider and model picked for `feature`. A use with no provider of
/// its own takes the main one, and a provider with no model picked uses its
/// own. A provider since removed counts as none.
pub fn pick_for(settings: &Settings, feature: Feature) -> Option<(&LlmProvider, String)> {
    let ai = &settings.ai;
    let (provider, model) = match feature {
        Feature::Builder => (&ai.builder_provider, &ai.builder_model),
        Feature::Decide => (&ai.decide_provider, &ai.decide_model),
        Feature::Write => (&ai.write_provider, &ai.write_model),
        Feature::Agent | Feature::Computer => (&ai.agent_provider, &ai.agent_model),
        Feature::Ask => (&ai.ask_provider, &ai.ask_model),
        Feature::Guard | Feature::Looks => return ai.main().map(|main| (main, main.model.trim().to_owned())),
    };
    let (provider, model) = match ai.provider(provider.trim()) {
        Some(own) => (own, model.trim()),
        // A model saved without a provider was the main provider's.
        None if provider.trim().is_empty() => (ai.main()?, model.trim()),
        None => (ai.main()?, ""),
    };
    Some((provider, if model.is_empty() { provider.model.trim().to_owned() } else { model.to_owned() }))
}

/// The LLM settings for one provider and model, with its key.
pub fn config_of(provider: &LlmProvider, model: &str, keys: &Keys) -> Option<LlmConfig> {
    let config = LlmConfig { base_url: provider.base_url.trim().to_owned(), api_key: keys.llm.get(&provider.id).cloned(), model: model.trim().to_owned() };
    config.is_set_up().then_some(config)
}

/// `llm_config` with the provider and model picked for `feature`.
pub fn llm_config_for(settings: &Settings, keys: &Keys, feature: Feature) -> Option<LlmConfig> {
    let (provider, model) = pick_for(settings, feature)?;
    config_of(provider, &model, keys)
}

/// The clients for one use, built from the settings and keys.
pub struct Clients {
    pub jev: Option<Jev>,
    pub llm: Option<Llm>,
    llm_asker: Option<LlmAsker>,
    pub cleaner: Cleaner,
}

impl Clients {
    /// The clients, with the LLM model picked for `feature`.
    pub async fn load(services: &Services, settings: &Settings, feature: Feature) -> Self {
        let keys = keys(services, settings).await;
        let jev = keys.jev.clone().map(|key| Jev::new(key, settings.ai.jev_model.clone()));
        let config = llm_config_for(settings, &keys, feature);
        let llm = config.as_ref().map(Llm::new);
        let llm_asker = config.as_ref().map(|config| LlmAsker::new(Llm::new(config)));
        let cleaner = Cleaner::new(saved_secrets(services, &keys).await);
        Self { jev, llm, llm_asker, cleaner }
    }

    /// Jev, then the LLM, for `feature`. Empty when AI or the feature is off.
    pub fn askers(&self, settings: &Settings, feature: Feature) -> Vec<&dyn Asker> {
        if !allowed(settings, feature) {
            return Vec::new();
        }
        let mut askers: Vec<&dyn Asker> = Vec::new();
        if let Some(jev) = &self.jev {
            askers.push(jev);
        }
        if let Some(llm) = &self.llm_asker {
            askers.push(llm);
        }
        askers
    }

    /// The LLM for `feature`, when AI and the feature are on.
    pub fn llm_for(&self, settings: &Settings, feature: Feature) -> Option<&Llm> {
        allowed(settings, feature).then_some(self.llm.as_ref()).flatten()
    }
}

/// Saved passwords and the AI keys themselves, to hide them exactly.
async fn saved_secrets(services: &Services, keys: &Keys) -> Vec<String> {
    let mut secrets: Vec<String> = keys.llm.values().cloned().chain(keys.jev.clone()).chain(keys.search.clone()).collect();
    if let Ok(hosts) = services.hosts.all().await {
        for password in hosts.iter().filter_map(|host| host.password.as_ref()) {
            if let Ok(opened) = services.vault.open(password) {
                secrets.push(opened.to_string());
            }
        }
    }
    if let Ok(values) = crate::automations::vault::load(services).await {
        secrets.extend(values.into_values());
    }
    if let Ok(values) = services.secrets.every_value().await {
        secrets.extend(values.iter().map(|value| value.to_string()));
    }
    secrets
}

/// Checks an action against the guard rules. Reads the settings from disk,
/// so the app and the background worker check the same way.
pub async fn guard(services: &Services, action: Action) -> Verdict {
    let settings = Settings::load(&services.data_dir);
    guard_with(services, &settings, action).await
}

pub async fn guard_with(services: &Services, settings: &Settings, mut action: Action) -> Verdict {
    if settings.guard_rules.is_empty() {
        return guard::check(&[], settings.guard_strictness, &action, &[]).await;
    }
    // A command that only looks gets the quick check: an AI call for each
    // look made agents slow. What the quick check doubts still goes to AI.
    if action.kind == "command" && somme_automation::readonly::check(&action.detail).is_ok() {
        let quick = guard::check(&settings.guard_rules, settings.guard_strictness, &action, &[]).await;
        if quick.decision != Decision::Ask {
            return quick;
        }
    }
    let clients = Clients::load(services, settings, Feature::Guard).await;
    action.detail = clients.cleaner.clean(&action.detail);
    let askers = clients.askers(settings, Feature::Guard);
    guard::check(&settings.guard_rules, settings.guard_strictness, &action, &askers).await
}

/// How long an action waits for the user to allow it.
pub const ASK_TIMEOUT: Duration = Duration::from_secs(5 * 60);

/// The guard wants the user to allow something first.
pub struct GuardAsk {
    /// Who wants it: an agent's name, or an automation's.
    pub who: String,
    /// Where it runs.
    pub host: String,
    pub script: String,
    /// Why the guard asks.
    pub reason: String,
    /// An Ask me step's own question, asked in place of "Allow this command?".
    pub question: Option<String>,
    /// An agent asks for secrets to put in the script.
    pub secrets: Option<SecretAsk>,
    /// True when the user allows it. Dropped when there is no one to ask.
    pub answer: oneshot::Sender<bool>,
}

/// Secrets an agent wants put in a script's environment.
#[derive(Clone, Debug)]
pub struct SecretAsk {
    pub names: Vec<String>,
    /// Where they come from, like "wren · Production", or "Everywhere".
    pub from: String,
    /// The project's name, for "Always for wren". None for Everywhere.
    pub project: Option<String>,
    /// What "Always" trusts: the agent and where the secrets come from.
    pub trust: (String, String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Outcome {
    Run,
    Allowed,
    Blocked,
    Denied,
    /// Asked, and no answer came in time.
    NoAnswer,
    /// Nobody to ask: the app is closed.
    NoOne,
}

pub struct Checked {
    pub verdict: Verdict,
    pub outcome: Outcome,
}

impl Checked {
    pub fn runs(&self) -> bool {
        matches!(self.outcome, Outcome::Run | Outcome::Allowed)
    }

    /// What the user said, when asked.
    pub fn answer(&self) -> Option<bool> {
        match self.outcome {
            Outcome::Allowed => Some(true),
            Outcome::Denied => Some(false),
            _ => None,
        }
    }
}

/// Checks `action` with the guard and, when it says to ask, asks the user
/// through `ask`. `ask` gives false when there is no one to send it to.
pub async fn check(services: &Services, action: Action, host: &str, ask: impl FnOnce(GuardAsk) -> bool) -> Checked {
    let script = action.detail.clone();
    let who = action.requested_by.clone();
    let verdict = guard(services, action).await;
    let outcome = match verdict.decision {
        Decision::Run => Outcome::Run,
        Decision::Block => Outcome::Blocked,
        Decision::Ask => {
            let (answer, answered) = oneshot::channel();
            let sent = ask(GuardAsk { who, host: host.to_owned(), script, reason: verdict.reason.clone(), question: None, secrets: None, answer });
            if sent {
                match tokio::time::timeout(ASK_TIMEOUT, answered).await {
                    Ok(Ok(true)) => Outcome::Allowed,
                    Ok(Ok(false)) => Outcome::Denied,
                    // Dropped without an answer: no window to ask in.
                    Ok(Err(_)) => Outcome::NoOne,
                    Err(_) => Outcome::NoAnswer,
                }
            } else {
                Outcome::NoOne
            }
        }
    };
    Checked { verdict, outcome }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn each_use_can_have_its_own_provider_and_model() {
        let mut settings = Settings::default();
        let provider = |id: &str, model: &str| LlmProvider { id: id.into(), base_url: format!("https://{id}.example/v1"), model: model.into(), ..LlmProvider::default() };
        settings.ai.providers = vec![provider("a", "big"), provider("b", "other")];
        settings.ai.write_model = " small ".into();
        settings.ai.agent_provider = "b".into();
        settings.ai.decide_provider = "gone".into();
        settings.ai.decide_model = "only-on-gone".into();
        let picked = |settings: &Settings, feature| pick_for(settings, feature).map(|(provider, model)| (provider.id.clone(), model));
        assert_eq!(picked(&settings, Feature::Write), Some(("a".into(), "small".into())));
        assert_eq!(picked(&settings, Feature::Guard), Some(("a".into(), "big".into())));
        assert_eq!(picked(&settings, Feature::Agent), Some(("b".into(), "other".into())));
        assert_eq!(picked(&settings, Feature::Decide), Some(("a".into(), "big".into())));
        settings.ai.main_provider = "b".into();
        assert_eq!(picked(&settings, Feature::Builder), Some(("b".into(), "other".into())));
        // Each provider's key is its own; the first keeps the old place.
        assert_eq!(KeyName::Llm(FIRST_PROVIDER.into()).preference(), "ai.llmKey");
        assert_eq!(KeyName::Llm("p1".into()).preference(), "ai.llmKey.p1");
    }

    #[test]
    fn the_master_switch_turns_every_feature_off() {
        let mut settings = Settings::default();
        for feature in [Feature::Guard, Feature::Decide, Feature::Write, Feature::Builder, Feature::Agent, Feature::Computer, Feature::Ask, Feature::Looks] {
            assert!(!allowed(&settings, feature), "{feature:?} runs with AI off");
        }
        settings.ai.on = true;
        assert!(allowed(&settings, Feature::Guard));
        assert!(allowed(&settings, Feature::Ask));
        assert!(allowed(&settings, Feature::Looks));
        // Computer control stays off until turned on by itself.
        assert!(!allowed(&settings, Feature::Computer));
        settings.ai.computer = true;
        assert!(allowed(&settings, Feature::Computer));
        settings.ai.agent = false;
        assert!(!allowed(&settings, Feature::Computer));
    }
}
