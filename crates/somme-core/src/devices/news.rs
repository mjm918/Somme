//! What goes on at a computer, for a phone of the same account that looks
//! on: questions that wait for the user, and the runs of automations. The
//! phone can answer a question, and start or stop a run.
//!
//! All of it is said anew each time something changes. It is small, and a
//! phone that lost the link needs all of it anyway.

use std::time::Duration;

use anyhow::Result;
use iroh::endpoint::{Connection, RecvStream};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use somme_application::ports::GatewayError;
use tokio::sync::{mpsc, watch};

use super::dial::fail;
use super::wire::{self, Answer, Kind};
use super::{Devices, dial, serve};

/// The most letters of a script, and of any other text, that are sent.
pub const MOST_SCRIPT: usize = 20_000;
const MOST_ASKS: usize = 20;
const MOST_RUNS: usize = 40;

/// Asks for the news, and for each change after that.
#[derive(Debug, Clone, Copy, Serialize, Deserialize)]
pub struct Look {}

/// Something waits for the user's yes.
#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
pub struct Question {
    /// What the computer knows it by.
    pub id: u64,
    /// Who wants it: an agent's name, or an automation's.
    pub who: String,
    /// Where it runs.
    pub host: String,
    pub script: String,
    /// Why there is a question.
    pub reason: String,
    /// A step's own question, in place of "Allow this command?".
    #[serde(default)]
    pub question: Option<String>,
    /// The names of the secrets it would get, and where they come from.
    #[serde(default)]
    pub secrets: Vec<String>,
    #[serde(default)]
    pub secrets_from: Option<String>,
    /// When it was asked, in ms.
    pub since: i64,
    /// It is so long that part of it is left out. A phone can say no to it,
    /// but not yes: nobody can allow what they can't read.
    #[serde(default)]
    pub cut: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct News {
    /// Oldest first.
    pub asks: Vec<Question>,
    /// Runs of automations, newest first, as the app draws them.
    pub runs: Vec<Value>,
}

impl News {
    /// Small enough for one frame.
    fn cut(mut self) -> Self {
        self.asks.truncate(MOST_ASKS);
        for ask in &mut self.asks {
            for text in [&mut ask.script, &mut ask.reason] {
                if let Some((end, _)) = text.char_indices().nth(MOST_SCRIPT) {
                    text.truncate(end);
                    text.push_str("\n…");
                    ask.cut = true;
                }
            }
        }
        self.runs.truncate(MOST_RUNS);
        while !self.runs.is_empty() && serde_json::to_vec(&self).is_ok_and(|all| all.len() > wire::MOST / 2) {
            self.runs.pop();
        }
        self
    }

    /// Why a phone that was told this may not say `what`. It says yes only to
    /// what it was shown, and shown whole.
    fn refuses(&self, what: &Say) -> Option<&'static str> {
        let Say::Answer { id, allow: true } = what else { return None };
        match self.asks.iter().find(|ask| ask.id == *id) {
            Some(ask) if ask.cut => Some("It is too long to show whole on a phone. Allow it on the computer."),
            Some(_) => None,
            None => Some("It was answered already, or waited too long."),
        }
    }
}

/// What the phone's user says to it.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(tag = "say", rename_all = "camelCase")]
pub enum Say {
    /// Yes or no to a question.
    Answer { id: u64, allow: bool },
    /// Runs an automation there.
    Start { automation: String },
    /// Stops a run.
    Stop { run: String },
}

/// Where a computer keeps what goes on.
#[async_trait::async_trait]
pub trait Desk: Send + Sync {
    fn news(&self) -> News;
    /// Its number goes up with each change.
    fn changes(&self) -> watch::Receiver<u64>;
    /// `from` is the name of the phone. The error is for the person there.
    async fn say(&self, what: Say, from: &str) -> Result<(), String>;
}

/// Several changes at once are said as one.
const PAUSE: Duration = Duration::from_millis(120);
/// How often it is looked at whether the phone still may.
const RECHECK: Duration = Duration::from_secs(5);

impl serve::Caller {
    /// Tells a phone the news until it hangs up, or may not know any more.
    pub(super) async fn news(mut self) -> Result<()> {
        let device = match serve::let_in(&self.devices, &self.from, serve::Want::News).await {
            Ok(device) => device,
            Err(no) => return self.last_word(Kind::Answer, &no).await,
        };
        let Some(desk) = self.devices.desk() else {
            let why = format!("{} has nothing to tell here.", self.devices.name());
            return self.last_word(Kind::Answer, &Answer::no(why)).await;
        };
        let mut changes = desk.changes();
        changes.mark_unchanged();
        let mut said = desk.news().cut();
        wire::write_json(&mut self.send, Kind::NewsList, &said).await?;
        // What was heard goes through a task of its own: reading a frame may
        // not be broken off halfway.
        let (heard_to, mut heard) = mpsc::channel(8);
        let mut recv = self.recv;
        let reader = tokio::spawn(async move {
            while let Ok(Some(frame)) = wire::read(&mut recv).await {
                if heard_to.send(frame).await.is_err() {
                    break;
                }
            }
        });
        let mut recheck = tokio::time::interval(RECHECK);
        loop {
            tokio::select! {
                changed = changes.changed() => {
                    if changed.is_err() {
                        break;
                    }
                    tokio::time::sleep(PAUSE).await;
                    changes.mark_unchanged();
                }
                _ = recheck.tick() => {}
                frame = heard.recv() => match frame {
                    Some((Kind::Say, body)) if self.devices.may_look(&self.from) => {
                        let answer = match wire::json::<Say>(&body) {
                            Ok(say) => match said.refuses(&say) {
                                Some(why) => Answer::no(why),
                                None => match desk.say(say, &device).await {
                                    Ok(()) => Answer::Yes { hooks: false, files: false },
                                    Err(why) => Answer::no(why),
                                },
                            },
                            Err(_) => Answer::no(format!("Somme on {} is older than this one. Update it.", self.devices.name())),
                        };
                        wire::write_json(&mut self.send, Kind::Answer, &answer).await?;
                    }
                    Some(_) => {}
                    None => break,
                }
            }
            if !self.devices.may_look(&self.from) {
                break;
            }
            let now = desk.news().cut();
            if now != said {
                wire::write_json(&mut self.send, Kind::NewsList, &now).await?;
                said = now;
            }
        }
        reader.abort();
        self.link.close(0u32.into(), b"done");
        Ok(())
    }
}

/// What a computer tells a phone that looks on.
#[derive(Debug, Clone, PartialEq)]
pub enum Told {
    News(News),
    /// What was said last was done, or why not.
    Done(Option<String>),
    /// The link is gone. Nothing follows.
    Gone,
}

/// Why a computer tells nothing.
#[derive(Debug)]
pub enum NoNews {
    /// The person there has to say Always first.
    Asks,
    Failed(GatewayError),
}

/// A look at a computer. It ends when this is dropped.
pub struct Watch {
    link: Connection,
    say: mpsc::UnboundedSender<Say>,
}

impl Watch {
    pub fn say(&self, what: Say) -> Result<(), GatewayError> {
        self.say.send(what).map_err(|_| fail("the link was lost"))
    }
}

impl Drop for Watch {
    fn drop(&mut self) {
        self.link.close(0u32.into(), b"closed");
    }
}

impl Devices {
    /// Follows what goes on at another computer.
    pub async fn watch(&self, device: &str, tell: impl Fn(Told) + Send + Sync + 'static) -> Result<Watch, NoNews> {
        let asked = self.ask(device, Kind::News, &Look {}, dial::QUIET_TIME).await.map_err(NoNews::Failed)?;
        let dial::Asked { known, link, mut send, recv, kind, body } = asked;
        let odd = || NoNews::Failed(fail(format!("{} said something this Somme doesn't know.", known.name)));
        match kind {
            Kind::NewsList => tell(Told::News(wire::json(&body).map_err(|_| odd())?)),
            Kind::Answer => {
                link.close(0u32.into(), b"read");
                return Err(match wire::json(&body) {
                    Ok(Answer::No { asks: true, .. }) => NoNews::Asks,
                    Ok(Answer::No { why, .. }) => NoNews::Failed(fail(why)),
                    _ => odd(),
                });
            }
            _ => return Err(odd()),
        }
        let (say, mut to_say) = mpsc::unbounded_channel::<Say>();
        tokio::spawn(async move {
            while let Some(what) = to_say.recv().await {
                if wire::write_json(&mut send, Kind::Say, &what).await.is_err() {
                    return;
                }
            }
            let _ = send.finish();
        });
        tokio::spawn(async move {
            listen(recv, &tell).await;
            tell(Told::Gone);
        });
        Ok(Watch { link, say })
    }
}

async fn listen(mut recv: RecvStream, tell: &(impl Fn(Told) + Sync)) {
    while let Ok(Some((kind, body))) = wire::read(&mut recv).await {
        match kind {
            Kind::NewsList => {
                let Ok(news) = wire::json(&body) else { return };
                tell(Told::News(news));
            }
            Kind::Answer => tell(Told::Done(match wire::json(&body) {
                Ok(Answer::No { why, .. }) => Some(why),
                _ => None,
            })),
            _ => {}
        }
    }
}
