//! AI for boards: a request in words becomes things on a board. The model
//! answers one thing per line, and each line is passed on as it comes, so
//! the board fills in while the model is still writing.

use parking_lot::Mutex;
use somme_ai::llm::{self, ChatRequest, Live, Llm, Message};
use somme_core::ai::{self, Feature};
use somme_core::runtime;

use crate::frb_generated::StreamSink;
use crate::state;

/// What comes back from a board request.
pub enum BoardAiEvent {
    /// More of the answer.
    Text(String),
    /// The answer is all here.
    Done,
    /// It could not be done, and why.
    Failed(String),
}

/// The request being answered, to stop it.
static RUNNING: Mutex<Option<tokio::task::AbortHandle>> = Mutex::new(None);

/// Asks the model picked for writing to draw on a board. `prompt` is the
/// request, with what it is about.
pub fn board_ai(prompt: String, sink: StreamSink<BoardAiEvent>) {
    let fail = |why: String| {
        let _ = sink.add(BoardAiEvent::Failed(why));
    };
    let app = match state::app() {
        Ok(app) => app,
        Err(err) => return fail(err.message),
    };
    let settings = app.settings.get();
    if !settings.ai.on {
        return fail("AI is off. Turn it on in Settings, AI.".to_owned());
    }
    let Some((provider, _)) = ai::pick_for(&settings, Feature::Write) else {
        return fail("Add an AI provider in Settings, AI first.".to_owned());
    };
    // A test talks only to its own stand-in on this computer.
    if state::test_mode() && !llm::is_local(&provider.base_url) {
        return fail("A test can't reach the web.".to_owned());
    }
    let services = app.services.clone();
    let task = runtime::handle().spawn(async move {
        let keys = ai::keys(&services, &settings).await;
        let Some(config) = ai::llm_config_for(&settings, &keys, Feature::Write) else {
            let _ = sink.add(BoardAiEvent::Failed("Pick a model in Settings, AI first.".to_owned()));
            return;
        };
        let request = ChatRequest {
            messages: vec![Message::system(somme_core::board_format::for_model()), Message::user(prompt)],
            max_tokens: Some(12_000),
            temperature: Some(0.5),
            ..Default::default()
        };
        let answer = Llm::new(&config)
            .chat_live(&request, |live| {
                if let Live::Text(text) = live {
                    let _ = sink.add(BoardAiEvent::Text(text.to_owned()));
                }
            })
            .await;
        let _ = sink.add(match answer {
            Ok(reply) if reply.text.trim().is_empty() => BoardAiEvent::Failed("The model said nothing. Try again, or pick another model.".to_owned()),
            Ok(_) => BoardAiEvent::Done,
            Err(err) => BoardAiEvent::Failed(err.to_string()),
        });
    });
    if let Some(old) = RUNNING.lock().replace(task.abort_handle()) {
        old.abort();
    }
}

/// Stops the board request being answered.
pub fn board_ai_stop() {
    if let Some(task) = RUNNING.lock().take() {
        task.abort();
    }
}
