//! What waits for the user and what runs, told from their computers to their
//! phone, and the phone's answers.

use std::collections::HashMap;
use std::sync::{Arc, LazyLock};

use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use somme_core::devices::news::{Desk, News, NoNews, Say, Told, Watch};
use tokio::sync::watch;

use super::app::ApiError;
use crate::frb_generated::StreamSink;
use crate::state;

// ------------------------------------------------------- on a computer

static CHANGES: LazyLock<watch::Sender<u64>> = LazyLock::new(|| watch::channel(0).0);

/// A question or a run is new, moved on or gone.
#[frb(ignore)]
pub(crate) fn changed() {
    CHANGES.send_modify(|count| *count += 1);
}

/// This computer's questions and runs.
struct Here;

#[async_trait::async_trait]
impl Desk for Here {
    fn news(&self) -> News {
        News { asks: super::agents::waiting(), runs: super::automations::news_runs() }
    }

    fn changes(&self) -> watch::Receiver<u64> {
        CHANGES.subscribe()
    }

    async fn say(&self, what: Say, from: &str) -> Result<(), String> {
        match what {
            Say::Answer { id, allow } if super::agents::answer_from(id, allow, from) => Ok(()),
            Say::Answer { .. } => Err("It was answered already, or waited too long.".into()),
            Say::Start { automation } => super::automations::start_saved(&automation).await,
            Say::Stop { run } => super::automations::stop_run(&run),
        }
    }
}

/// Lets the user's phones follow what goes on here.
#[frb(ignore)]
pub fn start(app: &state::App) {
    app.services.devices.set_desk(Arc::new(Here));
}

// --------------------------------------------------------- on a phone

pub enum NewsEvent {
    /// All that waits and runs there, as JSON.
    News { json: String },
    /// What was said to it last was done, or why not.
    Done { why: Option<String> },
    /// The person there has to say Always to this phone first.
    Asks,
    /// The link could not be made, or is gone. Nothing follows.
    Gone { why: Option<String> },
}

/// The computers followed now. The number tells an old look from a new one.
/// No watch yet: the link is being made.
static WATCHES: LazyLock<Mutex<HashMap<String, (u64, Option<Watch>)>>> = LazyLock::new(Mutex::default);

/// Follows what goes on at a computer, until `news_stop` or the link is gone.
pub async fn news_watch(device: String, sink: StreamSink<NewsEvent>) -> Result<(), ApiError> {
    static LOOKS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);
    let look = LOOKS.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let devices = state::app()?.services.devices.clone();
    WATCHES.lock().insert(device.clone(), (look, None));
    let sink = Arc::new(sink);
    let told = {
        let (sink, device) = (sink.clone(), device.clone());
        move |one| {
            let event = match one {
                Told::News(news) => NewsEvent::News { json: serde_json::to_string(&news).unwrap_or_default() },
                Told::Done(why) => NewsEvent::Done { why },
                Told::Gone => {
                    drop_look(&device, look);
                    NewsEvent::Gone { why: None }
                }
            };
            let _ = sink.add(event);
        }
    };
    let id = device.clone();
    let got = somme_core::runtime::io(async move { devices.watch(&id, told).await }).await;
    match got {
        Ok(watch) => {
            // Nobody wants it any more when it was stopped meanwhile: it
            // hangs up as it is dropped.
            if let Some((at, slot)) = WATCHES.lock().get_mut(&device) {
                if *at == look {
                    *slot = Some(watch);
                }
            }
        }
        Err(NoNews::Asks) => {
            drop_look(&device, look);
            let _ = sink.add(NewsEvent::Asks);
        }
        Err(NoNews::Failed(why)) => {
            drop_look(&device, look);
            let _ = sink.add(NewsEvent::Gone { why: Some(why.to_string()) });
        }
    }
    Ok(())
}

fn drop_look(device: &str, look: u64) {
    let mut watches = WATCHES.lock();
    if watches.get(device).is_some_and(|(at, _)| *at == look) {
        watches.remove(device);
    }
}

/// Says something to a computer that is followed: an answer to a question,
/// or to start or stop an automation, as JSON.
#[frb(sync)]
pub fn news_say(device: String, what: String) -> Result<(), ApiError> {
    let what = serde_json::from_str(&what).map_err(|err| ApiError::new("validation", err.to_string()))?;
    let watches = WATCHES.lock();
    let watch = watches.get(&device).and_then(|(_, watch)| watch.as_ref()).ok_or_else(|| ApiError::new("failed", "The link to that computer is gone."))?;
    watch.say(what).map_err(|err| ApiError::new("failed", err.to_string()))
}

/// Follows a computer no longer.
#[frb(sync)]
pub fn news_stop(device: String) {
    WATCHES.lock().remove(&device);
}

#[cfg(test)]
mod tests {
    use futures::channel::oneshot;
    use somme_core::ai::GuardAsk;

    use super::*;

    #[tokio::test]
    async fn a_question_is_told_and_answered_once() {
        let mut changes = Here.changes();
        changes.mark_unchanged();
        let (answer, answered) = oneshot::channel();
        super::super::agents::ask(GuardAsk {
            who: "An agent".into(),
            host: "web-1".into(),
            script: "reboot".into(),
            reason: "It restarts the server.".into(),
            question: None,
            secrets: None,
            answer,
        });
        assert!(changes.has_changed().unwrap());
        let asks = Here.news().asks;
        let ask = asks.iter().find(|ask| ask.script == "reboot").expect("the question");
        assert_eq!((ask.who.as_str(), ask.host.as_str()), ("An agent", "web-1"));
        assert!(ask.since > 0);

        let say = Say::Answer { id: ask.id, allow: true };
        Here.say(say.clone(), "Phone").await.unwrap();
        assert!(answered.await.unwrap());
        assert!(Here.news().asks.iter().all(|left| left.id != ask.id));
        assert!(Here.say(say, "Phone").await.is_err());

        // One nobody waits for any more is not shown, and takes no answer.
        let (answer, gone) = oneshot::channel();
        super::super::agents::ask(GuardAsk {
            who: "An agent".into(),
            host: String::new(),
            script: "ls".into(),
            reason: String::new(),
            question: Some("Go on?".into()),
            secrets: None,
            answer,
        });
        let id = Here.news().asks.iter().find(|ask| ask.script == "ls").expect("the question").id;
        drop(gone);
        assert!(Here.say(Say::Answer { id, allow: true }, "Phone").await.is_err());
        assert!(Here.news().asks.iter().all(|left| left.id != id));
    }
}
