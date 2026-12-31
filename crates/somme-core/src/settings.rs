use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use parking_lot::{Mutex, RwLock};
use serde::{Deserialize, Serialize};
use somme_ai::guard::{Rule, Strictness};

const FILE_NAME: &str = "desktop-settings.json";

/// Themes Somme no longer has, and the ones that took their place.
const RETIRED_THEMES: &[(&str, &str)] = &[("Termius", "Somme Dark")];

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum CursorShapeSetting {
    #[default]
    Block,
    Bar,
    Underline,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum Appearance {
    #[default]
    Dark,
    Light,
    System,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum BellSetting {
    #[default]
    Visual,
    Sound,
    Off,
}

/// How much the app moves when screens and panels change.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum MotionSetting {
    /// Springs, slides and fades, as on a Mac.
    #[default]
    Full,
    /// The same moves in half the time.
    Quick,
    /// Quick fades only: nothing slides or grows.
    Fades,
    /// Changes land at once.
    Off,
}

/// The id of the provider made from settings saved before there could be
/// more than one. Its key keeps its old place.
pub const FIRST_PROVIDER: &str = "llm";

/// One LLM service the user set up. Its key is sealed apart, by its id.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct LlmProvider {
    /// Stays when it is renamed, and names its key.
    pub id: String,
    /// What the user calls it, like "OpenAI" or "Ollama at work".
    pub name: String,
    /// An OpenAI-compatible server, up to the version, like `https://api.openai.com/v1`.
    pub base_url: String,
    /// The model it uses unless another is picked.
    pub model: String,
    /// The models it listed the last time it was asked, to pick from.
    pub models: Vec<String>,
}

impl LlmProvider {
    /// A new provider with an id no other has.
    pub fn new(taken: &[LlmProvider]) -> Self {
        let at = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |since| since.as_millis());
        let mut id = format!("p{at}");
        while taken.iter().any(|provider| provider.id == id) {
            id.push('x');
        }
        Self { id, ..Self::default() }
    }

    /// Its name, or where it is when it has none.
    pub fn label(&self) -> String {
        if !self.name.trim().is_empty() {
            return self.name.trim().to_owned();
        }
        if let Some(preset) = somme_ai::llm::preset_for(&self.base_url) {
            return preset.name.to_owned();
        }
        let host = self.base_url.split_once("://").map_or(self.base_url.as_str(), |(_, rest)| rest).split('/').next().unwrap_or_default();
        if host.is_empty() { "New provider".to_owned() } else { host.to_owned() }
    }

    /// Its own model first, then the others it listed.
    pub fn all_models(&self) -> Vec<String> {
        let mut models: Vec<String> = Vec::new();
        for model in std::iter::once(&self.model).chain(&self.models).map(|model| model.trim()) {
            if !model.is_empty() && !models.iter().any(|known| known == model) {
                models.push(model.to_owned());
            }
        }
        models
    }
}

/// The master switch, one switch per feature, and the providers. API keys
/// are not here: they are sealed with the vault (see `ai`).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct AiSettings {
    /// Off: no AI feature runs and nothing is sent to any AI service.
    pub on: bool,
    /// Jev or the LLM checks agents' and automations' actions against the
    /// guard rules. The quick local check runs either way.
    pub guard: bool,
    /// Decide steps in automations.
    pub decide: bool,
    /// Write steps in automations.
    pub write: bool,
    /// Building automations by chatting.
    pub builder: bool,
    /// The builder may run commands that only look, on this computer and
    /// saved servers, to see what is really there. What they show goes to
    /// the LLM, with secrets taken out.
    pub builder_looks: bool,
    /// Agent steps that run commands on their own.
    pub agent: bool,
    /// Agent steps may control this computer. Off until turned on by itself.
    pub computer: bool,
    /// A question typed after `>` in a terminal's command box comes back as
    /// a command.
    pub ask: bool,
    /// The LLM services set up, each with its own key.
    pub providers: Vec<LlmProvider>,
    /// The provider everything uses unless a use picks another, by id.
    /// Empty or gone: the first.
    pub main_provider: String,
    /// The one LLM saved before there could be more: read once, into `providers`.
    #[serde(skip_serializing)]
    llm_base_url: String,
    #[serde(skip_serializing)]
    llm_model: String,
    pub jev_model: String,
    /// A provider and model for one use each: the chat, Decide, Write and
    /// Agent steps. An empty provider is the main one; an empty model is
    /// the provider's own.
    pub builder_provider: String,
    pub builder_model: String,
    pub decide_provider: String,
    pub decide_model: String,
    pub write_provider: String,
    pub write_model: String,
    pub agent_provider: String,
    pub agent_model: String,
    pub ask_provider: String,
    pub ask_model: String,
    /// AI calls one automation run may make.
    pub run_ai_calls: u32,
    /// The web search service agents use, by its id, like `brave`. Empty: none.
    pub search: String,
    /// The SearXNG server's address, when that is the service.
    pub search_address: String,
}

/// AI calls a run may make, unless the user picks another number. Agents
/// that do whole jobs need many.
const RUN_AI_CALLS: u32 = 200;
/// What it was before, kept by settings saved then.
const OLD_RUN_AI_CALLS: u32 = 80;

impl AiSettings {
    pub fn provider(&self, id: &str) -> Option<&LlmProvider> {
        self.providers.iter().find(|provider| provider.id == id)
    }

    pub fn provider_mut(&mut self, id: &str) -> Option<&mut LlmProvider> {
        self.providers.iter_mut().find(|provider| provider.id == id)
    }

    /// The main provider: the one picked, else the first.
    pub fn main(&self) -> Option<&LlmProvider> {
        self.provider(&self.main_provider).or(self.providers.first())
    }

    /// Turns the one LLM saved before into the first provider.
    fn move_old_llm(&mut self) {
        let base_url = std::mem::take(&mut self.llm_base_url);
        let model = std::mem::take(&mut self.llm_model);
        if !self.providers.is_empty() || base_url.trim().is_empty() {
            return;
        }
        self.providers.push(LlmProvider { id: FIRST_PROVIDER.to_owned(), base_url, model, ..LlmProvider::default() });
        self.main_provider = FIRST_PROVIDER.to_owned();
    }
}

impl Default for AiSettings {
    fn default() -> Self {
        Self {
            on: false,
            guard: true,
            decide: true,
            write: true,
            builder: true,
            builder_looks: true,
            agent: true,
            computer: false,
            ask: true,
            providers: Vec::new(),
            main_provider: String::new(),
            llm_base_url: String::new(),
            llm_model: String::new(),
            jev_model: somme_ai::jev::DEFAULT_MODEL.to_owned(),
            builder_provider: String::new(),
            builder_model: String::new(),
            decide_provider: String::new(),
            decide_model: String::new(),
            write_provider: String::new(),
            write_model: String::new(),
            agent_provider: String::new(),
            agent_model: String::new(),
            ask_provider: String::new(),
            ask_model: String::new(),
            run_ai_calls: RUN_AI_CALLS,
            search: String::new(),
            search_address: String::new(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Settings {
    pub appearance: Appearance,
    /// App theme used in dark mode, by name.
    pub dark_theme: String,
    /// App theme used in light mode, by name.
    pub light_theme: String,
    /// Looks the user keeps: made by chat or loaded from a file. `dark_theme`
    /// and `light_theme` may name one. Read one by one and made safe, so a
    /// broken look costs nothing else.
    #[serde(deserialize_with = "crate::looks::read_kept")]
    pub looks: Vec<crate::looks::Look>,
    /// Shows the snippets and themes panel next to terminals.
    pub side_panel: bool,
    /// Shows the small map of the whole board in a board's corner.
    pub board_map: bool,
    /// Terminals use the app theme's own colors. When off, `terminal_theme` is used.
    pub terminal_matches_theme: bool,
    pub font_family: String,
    /// The terminal font is used for the whole app, not only terminals.
    pub font_everywhere: bool,
    /// Terminal text size.
    pub font_size: f32,
    /// Base text size for the rest of the app. Menus, lists and forms scale with it.
    pub ui_font_size: f32,
    /// How much the app moves.
    pub motion: MotionSetting,
    /// Names the user gave groups in the tab list, by the group's key
    /// (`dir <path>`, `host <id>`, ...). A group not here shows its folder,
    /// server or computer.
    pub group_names: std::collections::BTreeMap<String, String>,
    /// Servers that may hold on to terminals or not, by `user@host:port`, as
    /// the user said when asked.
    pub keep_on: std::collections::BTreeMap<String, bool>,
    pub line_height: f32,
    pub terminal_theme: String,
    pub cursor_shape: CursorShapeSetting,
    pub cursor_blink: bool,
    pub scrollback_lines: usize,
    /// Local terminals show each command as a block, with a text editor for typing commands.
    pub command_blocks: bool,
    pub copy_on_select: bool,
    pub paste_on_right_click: bool,
    /// Lets a server set the clipboard (OSC 52), as tmux and vim do over SSH.
    pub remote_clipboard_write: bool,
    pub option_as_meta: bool,
    pub bell: BellSetting,
    pub log_sessions: bool,
    pub confirm_close_tab: bool,
    pub keep_history: bool,
    pub auto_lock_minutes: u32,
    /// Folders where the file editor may start language servers. Servers can run
    /// code from the project, like build scripts, so each folder is trusted by hand.
    pub trusted_folders: Vec<String>,
    /// Opens the editor files left open last time, scratch files too.
    pub reopen_files: bool,
    /// Terminals go on while Somme is updated or force quit, and it opens
    /// them again. Off, they end with it.
    pub resume_terminals: bool,
    /// A double click on a file in Files opens it in the editor. Off, it is
    /// copied to the other side, as FileZilla does.
    pub edit_on_double_click: bool,
    /// The columns Files shows for this computer, by name, like `size`.
    /// Unset, it shows the ones FileZilla shows.
    pub files_columns_local: Option<Vec<String>>,
    /// The columns Files shows for a host.
    pub files_columns_remote: Option<Vec<String>>,
    /// Files shows the folder tree above each list.
    pub files_tree: bool,
    /// Lists Somme in the system's "Open With" for text files and folders.
    /// Unset until the user is asked, which is only on Windows and Linux.
    pub open_with: Option<bool>,
    /// Shows who last changed the line the cursor is on, and when.
    pub line_blame: bool,
    /// Lets agents connect over MCP and run scripts on saved hosts.
    pub agent_access: bool,
    /// Keeps a background service taking agents while the app is closed.
    pub agent_service: bool,
    /// Keeps the background service running scheduled automations while the
    /// app is closed.
    pub automation_service: bool,
    /// The user was asked once whether to turn `automation_service` on.
    pub automation_service_asked: bool,
    /// Asks GitHub for a new version of Somme every few hours.
    pub check_updates: bool,
    /// The version put off with Later. Only a newer one shows again.
    pub update_later: Option<String>,
    /// Downloads a new version as soon as it is found, and puts it in place
    /// when Somme quits.
    pub auto_update: bool,
    /// The Whisper model voice typing uses.
    pub voice_model: crate::voice::VoiceModel,
    /// The language spoken, by Whisper's code, or "auto".
    pub voice_language: String,
    /// AI features. Nothing runs and nothing is sent until the user turns AI on.
    pub ai: AiSettings,
    /// What the guard stops or asks about before an agent's or automation's
    /// action runs, in the user's own words.
    pub guard_rules: Vec<Rule>,
    pub guard_strictness: Strictness,
}

impl Settings {
    /// Whether the background service should start at login.
    pub fn wants_service(&self) -> bool {
        self.agent_service || self.automation_service
    }

    /// Whether the background worker has something to do now.
    pub fn wants_worker(&self) -> bool {
        (self.agent_service && self.agent_access) || self.automation_service
    }
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            appearance: Appearance::Dark,
            dark_theme: "Somme Dark".to_owned(),
            light_theme: "Somme Light".to_owned(),
            looks: Vec::new(),
            side_panel: false,
            board_map: true,
            terminal_matches_theme: true,
            font_family: crate::fonts::BUNDLED.to_owned(),
            font_everywhere: false,
            font_size: 12.,
            ui_font_size: 14.,
            motion: MotionSetting::Full,
            group_names: std::collections::BTreeMap::new(),
            keep_on: std::collections::BTreeMap::new(),
            line_height: 1.25,
            terminal_theme: "Somme Dark".to_owned(),
            cursor_shape: CursorShapeSetting::Block,
            cursor_blink: true,
            scrollback_lines: 10_000,
            command_blocks: true,
            copy_on_select: false,
            paste_on_right_click: false,
            remote_clipboard_write: false,
            option_as_meta: true,
            bell: BellSetting::Visual,
            log_sessions: false,
            confirm_close_tab: true,
            keep_history: true,
            auto_lock_minutes: 0,
            trusted_folders: Vec::new(),
            reopen_files: true,
            resume_terminals: true,
            edit_on_double_click: false,
            files_columns_local: None,
            files_columns_remote: None,
            files_tree: true,
            open_with: None,
            line_blame: true,
            agent_access: false,
            agent_service: false,
            automation_service: false,
            automation_service_asked: false,
            check_updates: true,
            update_later: None,
            auto_update: true,
            voice_model: crate::voice::VoiceModel::default(),
            voice_language: "auto".to_owned(),
            ai: AiSettings::default(),
            guard_rules: somme_ai::guard::default_rules(),
            guard_strictness: Strictness::default(),
        }
    }
}

impl Settings {
    pub fn load(dir: &Path) -> Self {
        let mut settings: Self = std::fs::read_to_string(dir.join(FILE_NAME))
            .ok()
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_default();
        settings.replace_retired_themes();
        if settings.ai.run_ai_calls == OLD_RUN_AI_CALLS {
            settings.ai.run_ai_calls = RUN_AI_CALLS;
        }
        settings.ai.move_old_llm();
        settings
    }

    /// Swaps a chosen theme Somme no longer has for the one that took its place.
    pub fn replace_retired_themes(&mut self) {
        for name in [&mut self.dark_theme, &mut self.light_theme, &mut self.terminal_theme] {
            if let Some((_, now)) = RETIRED_THEMES.iter().find(|(old, _)| *old == name.as_str()) {
                *name = (*now).to_owned();
            }
        }
    }

    /// Writes the settings to the folder `dir`.
    pub fn save(&self, dir: &Path) {
        match serde_json::to_string_pretty(self) {
            Ok(raw) => {
                if let Err(err) = std::fs::write(dir.join(FILE_NAME), raw) {
                    tracing::warn!(%err, "could not save settings");
                }
            }
            Err(err) => tracing::warn!(%err, "could not encode settings"),
        }
    }
}

/// Settings that stay on one computer, by their name in the settings file.
/// Every other setting follows the account (see `settings_sync`).
pub const LOCAL_ONLY: &[&str] = &[
    // Folders and paths of this computer.
    "groupNames",
    // Somme puts a program there: each device asks for itself.
    "keepOn",
    "trustedFolders",
    "openWith",
    // What runs on this computer, and its updates.
    "agentAccess",
    "agentService",
    "automationService",
    "automationServiceAsked",
    "checkUpdates",
    "updateLater",
    "autoUpdate",
    // A model downloaded to this computer.
    "voiceModel",
    // Safety settings. Whoever can write to the account must not be able to
    // weaken them on every computer, nor point an AI key, which the account
    // holds sealed, at a server of their own.
    "ai",
    "guardRules",
    "guardStrictness",
    "autoLockMinutes",
    "remoteClipboardWrite",
    "logSessions",
];

/// The settings that follow the account, by name, as JSON.
pub fn synced_values(settings: &Settings) -> serde_json::Map<String, serde_json::Value> {
    let mut values = match serde_json::to_value(settings) {
        Ok(serde_json::Value::Object(values)) => values,
        _ => serde_json::Map::new(),
    };
    values.retain(|name, _| !LOCAL_ONLY.contains(&name.as_str()));
    values
}

/// The settings in use, shared by every part of the app. A change is saved
/// to the settings file right away, and a change to one that follows the
/// account is noted until `settings_sync` puts it there.
pub struct SettingsStore {
    dir: PathBuf,
    value: RwLock<Settings>,
    /// Synced settings changed here and not yet on the account: name, and
    /// when (ms).
    changes: Mutex<BTreeMap<String, i64>>,
    changed: tokio::sync::Notify,
}

impl somme_application::ports::KeepBook for SettingsStore {
    fn said(&self, server: &str) -> Option<bool> {
        self.read(|settings| settings.keep_on.get(server).copied())
    }

    fn say(&self, server: &str, keeps: bool) {
        self.update(|settings| {
            settings.keep_on.insert(server.to_owned(), keeps);
        });
    }
}

impl SettingsStore {
    pub fn load(dir: &Path) -> Self {
        Self {
            dir: dir.to_owned(),
            value: RwLock::new(Settings::load(dir)),
            changes: Mutex::new(BTreeMap::new()),
            changed: tokio::sync::Notify::new(),
        }
    }

    /// A copy of the settings as they are now.
    pub fn get(&self) -> Settings {
        self.value.read().clone()
    }

    /// Reads one thing without copying the rest.
    pub fn read<T>(&self, read: impl FnOnce(&Settings) -> T) -> T {
        read(&self.value.read())
    }

    /// Changes settings and saves them.
    pub fn update(&self, change: impl FnOnce(&mut Settings)) -> Settings {
        let mut value = self.value.write();
        let before = synced_values(&value);
        change(&mut value);
        self.note(&before, &value);
        value.save(&self.dir);
        value.clone()
    }

    /// Puts whole new settings in place and saves them.
    pub fn replace(&self, settings: Settings) {
        let mut value = self.value.write();
        let before = synced_values(&value);
        *value = settings;
        self.note(&before, &value);
        value.save(&self.dir);
    }

    /// Notes the synced settings that differ from `before`. Call holding the
    /// write lock, so the note and the change are one step.
    fn note(&self, before: &serde_json::Map<String, serde_json::Value>, after: &Settings) {
        let after = synced_values(after);
        let at = somme_domain::now();
        let mut changes = self.changes.lock();
        let mut any = false;
        for (name, value) in &after {
            if before.get(name) != Some(value) {
                changes.insert(name.clone(), at);
                any = true;
            }
        }
        drop(changes);
        if any {
            self.changed.notify_one();
        }
    }

    /// Waits for a synced setting to change here.
    pub async fn changed(&self) {
        self.changed.notified().await;
    }

    /// Takes the noted changes, to put them on the account.
    pub fn take_changes(&self) -> BTreeMap<String, i64> {
        std::mem::take(&mut *self.changes.lock())
    }

    /// Gives back changes that could not be put on the account, for the next
    /// try. A newer note of the same setting stays.
    pub fn put_back(&self, changes: BTreeMap<String, i64>) {
        let mut noted = self.changes.lock();
        for (name, at) in changes {
            noted.entry(name).or_insert(at);
        }
    }

    /// Notes the synced settings here that differ from a new install's, so
    /// they go to the account. Skips `except`.
    pub fn note_chosen(&self, except: &BTreeMap<String, serde_json::Value>) {
        let here = synced_values(&self.value.read());
        let fresh = synced_values(&Settings::default());
        let at = somme_domain::now();
        let mut changes = self.changes.lock();
        for (name, value) in here {
            if fresh.get(&name) != Some(&value) && !except.contains_key(&name) {
                changes.entry(name).or_insert(at);
            }
        }
    }

    /// Uses settings that came from the account. Leaves out the ones stay on
    /// this computer, ones changed here and not yet sent (those are newer),
    /// and any this version cannot read. True when something changed.
    pub fn apply_synced(&self, incoming: BTreeMap<String, serde_json::Value>) -> bool {
        let mut value = self.value.write();
        let changes = self.changes.lock();
        let Ok(mut current) = serde_json::to_value(&*value) else { return false };
        let mut any = false;
        for (name, incoming) in incoming {
            if LOCAL_ONLY.contains(&name.as_str()) || changes.contains_key(&name) {
                continue;
            }
            let Some(fields) = current.as_object_mut() else { return false };
            if fields.get(&name) == Some(&incoming) {
                continue;
            }
            let old = fields.insert(name.clone(), incoming);
            // One a newer version wrote in a shape this one cannot read
            // stays as it is here.
            if serde_json::from_value::<Settings>(current.clone()).is_ok() {
                any = true;
            } else if let Some(fields) = current.as_object_mut() {
                match old {
                    Some(old) => fields.insert(name, old),
                    None => fields.remove(&name),
                };
            }
        }
        drop(changes);
        if !any {
            return false;
        }
        let Ok(mut settings) = serde_json::from_value::<Settings>(current) else { return false };
        // Another device may still have a theme this version dropped.
        settings.replace_retired_themes();
        if *value == settings {
            return false;
        }
        *value = settings;
        value.save(&self.dir);
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_retired_theme_becomes_the_one_in_its_place() {
        let mut settings = Settings {
            dark_theme: "Termius".to_owned(),
            terminal_theme: "Termius".to_owned(),
            ..Settings::default()
        };
        settings.replace_retired_themes();
        assert_eq!((settings.dark_theme.as_str(), settings.terminal_theme.as_str()), ("Somme Dark", "Somme Dark"));
        assert_eq!(settings.light_theme, Settings::default().light_theme);
    }

    #[test]
    fn the_one_llm_saved_before_becomes_the_first_provider() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(dir.path().join(FILE_NAME), r#"{"ai": {"llmBaseUrl": "https://api.openai.com/v1", "llmModel": "gpt-4o", "writeModel": "gpt-4o-mini"}}"#).unwrap();
        let settings = Settings::load(dir.path());
        let main = settings.ai.main().unwrap();
        assert_eq!((main.id.as_str(), main.base_url.as_str(), main.model.as_str()), (FIRST_PROVIDER, "https://api.openai.com/v1", "gpt-4o"));
        assert_eq!(main.label(), "OpenAI");
        assert_eq!(settings.ai.write_model, "gpt-4o-mini");
        // Saved again, it is a provider only, and stays one.
        settings.save(dir.path());
        let raw = std::fs::read_to_string(dir.path().join(FILE_NAME)).unwrap();
        assert!(!raw.contains("llmBaseUrl"), "{raw}");
        assert_eq!(Settings::load(dir.path()).ai.providers, settings.ai.providers);
    }

    #[test]
    fn a_provider_lists_its_own_model_first_once() {
        let provider = LlmProvider { model: "b".into(), models: vec!["a".into(), "b".into(), " ".into()], ..LlmProvider::default() };
        assert_eq!(provider.all_models(), ["b", "a"]);
        let taken = [LlmProvider { id: "p1".into(), ..LlmProvider::default() }];
        assert_ne!(LlmProvider::new(&taken).id, "p1");
    }
}
