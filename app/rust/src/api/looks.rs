//! Looks: the app's colors and shape as one small file. Looks are kept in
//! the settings, shared as files and changed by chat. A look travels as
//! JSON, the same text its file holds.

use flutter_rust_bridge::frb;
use somme_core::ai::{self, Feature};
use somme_core::looks::{self, Look};
use somme_core::terminal::colors;

use super::app::{run, ApiError};
use super::terminal::{theme_dto, TermTheme};
use crate::state;

/// Something said earlier in the look chat, and what the model answered.
pub struct LookTurn {
    pub said: String,
    pub reply: String,
}

/// One thing a new look changed.
pub struct LookChange {
    /// Like `Accent`.
    pub what: String,
    /// Like `Blue`. May be empty when the colors say it all.
    pub now: String,
    /// Colors to show beside it, `0xRRGGBB`.
    pub colors: Vec<u32>,
}

/// The model's answer in the look chat.
pub struct LookReply {
    /// What it says it did, or why it did nothing.
    pub say: String,
    /// The new look as JSON, to try. None when nothing changed.
    pub look: Option<String>,
    pub changes: Vec<LookChange>,
    /// What Somme had to fix, like text too faint to read.
    pub notes: Vec<String>,
    pub model: String,
}

/// A look read from a file.
pub struct LookFile {
    /// The look as JSON, made safe to use.
    pub look: String,
    /// What Somme had to fix.
    pub notes: Vec<String>,
}

fn failed(message: String) -> ApiError {
    ApiError::new("failed", message)
}

fn parse(look: &str) -> Result<Look, ApiError> {
    serde_json::from_str::<Look>(look).map_err(|err| ApiError::new("validation", format!("Bad look: {err}")))
}

fn text_of(look: &Look) -> Result<String, ApiError> {
    serde_json::to_string(look).map_err(|err| failed(err.to_string()))
}

/// The model that changes the look by chat. None when that can't work: AI
/// is off, or no LLM is ready.
pub async fn look_model() -> Option<String> {
    let app = state::app().ok()?;
    let settings = app.settings.get();
    let services = app.services.clone();
    run(async move {
        let saved = ai::saved_keys(&services, &settings).await;
        looks::ready(&settings, &saved)
    })
    .await
}

/// Asks the LLM to change the look `now` (JSON) as `said` wants. `before`
/// is the chat so far, oldest first. `stickers` are the names of the ones
/// Somme comes with, `own` of the pictures the user added. The model gets
/// the look, the names and the words, nothing else. Nothing is saved: the
/// answer is a look to try.
pub async fn look_chat(now: String, said: String, before: Vec<LookTurn>, stickers: Vec<String>, own: Vec<String>) -> Result<LookReply, ApiError> {
    let app = state::app()?;
    let settings = app.settings.get();
    let now = parse(&now)?;
    // A test may only talk to its own stand-in on this computer.
    if state::test_mode() && ai::pick_for(&settings, Feature::Looks).is_some_and(|(provider, _)| !somme_ai::llm::is_local(&provider.base_url)) {
        return Err(failed("A test can't reach the web.".into()));
    }
    let services = app.services.clone();
    let before: Vec<looks::Turn> = before.into_iter().map(|turn| looks::Turn { said: turn.said, reply: turn.reply }).collect();
    let reply = run(async move { looks::chat(&services, &settings, &now, &before, &said, &looks::Art { stickers, own }).await }).await.map_err(failed)?;
    Ok(LookReply {
        say: reply.say,
        look: reply.look.as_ref().map(text_of).transpose()?,
        changes: reply.changes.into_iter().map(|change| LookChange { what: change.what, now: change.now, colors: change.colors }).collect(),
        notes: reply.notes,
        model: reply.model,
    })
}

/// Reads the text of a look file. The look comes back safe to use: numbers
/// in range, and text that would be too faint made stronger.
#[frb(sync)]
pub fn look_read(text: String) -> Result<LookFile, ApiError> {
    let (look, notes) = looks::read_file(&text).map_err(failed)?;
    Ok(LookFile { look: text_of(&look)?, notes })
}

/// A look (JSON) as the text of its file.
#[frb(sync)]
pub fn look_file(look: String) -> Result<String, ApiError> {
    Ok(looks::file_text(&parse(&look)?))
}

/// What a look file's name ends in, without the dot.
#[frb(sync)]
pub fn look_file_ext() -> String {
    looks::FILE_EXT.to_owned()
}

/// A look (JSON) made safe to use, with every terminal color filled in.
#[frb(sync)]
pub fn look_tidy(look: String) -> Result<String, ApiError> {
    text_of(&looks::tidy(parse(&look)?).0)
}

/// Terminals draw in this look's colors: for a look on trial, which is not
/// in the settings. `term_use_app_theme` puts the saved colors back.
#[frb(sync)]
pub fn look_try(look: String) -> Result<TermTheme, ApiError> {
    let theme = looks::terminal_theme(&parse(&look)?);
    colors::set_current(theme);
    Ok(theme_dto(theme))
}
