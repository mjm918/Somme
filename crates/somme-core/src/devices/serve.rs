//! This computer's side: another computer asks for a terminal here, a new
//! one or one already open.

use std::sync::{Arc, Weak};
use std::time::Duration;

use anyhow::{Result, bail};
use iroh::Endpoint;
use iroh::endpoint::{Connection, Incoming, RecvStream, SendStream};
use somme_application::ports::{PromptAnswer, PromptKind, ShellOptions, TermSize};
use tokio::sync::mpsc;
use tokio::time::timeout;
use tokio_util::sync::CancellationToken;

use super::files;
use super::wire::{self, Answer, Hello, Join, Kind, Size, Tab, TabList, Tabs};
use super::{Devices, MOST_VISITS, Waiting};
use crate::terminal::session::share::{self, Feed, ToGuest};

/// How long the other computer has to say what it wants.
const HELLO_TIME: Duration = Duration::from_secs(20);

/// What the shell here sends back.
pub(super) enum Out {
    Data(Vec<u8>),
    Closed(Option<String>),
}

pub(super) async fn accept_loop(devices: Weak<Devices>, endpoint: Endpoint) {
    while let Some(incoming) = endpoint.accept().await {
        let Some(devices) = devices.upgrade() else { break };
        tokio::spawn(async move {
            if let Err(err) = serve(devices, incoming).await {
                tracing::debug!("a terminal for another computer ended: {err:#}");
            }
        });
    }
}

async fn serve(devices: Arc<Devices>, incoming: Incoming) -> Result<()> {
    let link = incoming.await?;
    let from = link.remote_id().to_string();
    let (send, mut recv) = timeout(HELLO_TIME, link.accept_bi()).await??;
    let first = timeout(HELLO_TIME, wire::read(&mut recv)).await??;
    let caller = Caller { devices, link, send, recv, from };
    match first {
        Some((Kind::Hello, body)) => caller.shell(wire::json(&body)?).await,
        Some((Kind::Tabs, body)) => caller.tabs(wire::json(&body)?).await,
        Some((Kind::Join, body)) => caller.join(wire::json(&body)?).await,
        Some((Kind::News, _)) => caller.news().await,
        _ => bail!("no hello from {}", caller.from),
    }
}

/// Another computer, on a link of its own.
pub(super) struct Caller {
    pub(super) devices: Arc<Devices>,
    pub(super) link: Connection,
    pub(super) send: SendStream,
    pub(super) recv: RecvStream,
    pub(super) from: String,
}

impl Caller {
    /// Says one last thing, and lets it arrive before the link goes.
    pub(super) async fn last_word<T: serde::Serialize>(mut self, kind: Kind, word: &T) -> Result<()> {
        wire::write_json(&mut self.send, kind, word).await?;
        let _ = self.send.finish();
        let _ = timeout(Duration::from_secs(5), self.link.closed()).await;
        Ok(())
    }

    /// A new shell here.
    async fn shell(mut self, hello: Hello) -> Result<()> {
        let device = match let_in(&self.devices, &self.from, Want::Shell).await {
            Ok(device) => device,
            Err(no) => return self.last_word(Kind::Answer, &no).await,
        };
        let (out, shell_out) = mpsc::channel(64);
        let size = TermSize {
            cols: hello.cols.max(2),
            rows: hello.rows.max(2),
        };
        let options = ShellOptions {
            dir: None,
            marks: hello.marks.as_deref(),
            ..ShellOptions::default()
        };
        let terminal = match self.devices.pty.spawn(size, options, Arc::new(Waiting(out.clone()))) {
            Ok(terminal) => terminal,
            Err(err) => {
                let why = format!("The shell on {} didn't start: {err}", self.devices.name);
                return self.last_word(Kind::Answer, &Answer::no(why)).await;
            }
        };
        let answer = Answer::Yes {
            hooks: terminal.has_hooks(),
            files: true,
        };
        wire::write_json(&mut self.send, Kind::Answer, &answer).await?;
        let (visit, end) = self.devices.visit_started(&device, None);
        // Let in, so its requests for files here are answered too, for as long
        // as the link lasts.
        let files = tokio::spawn(files::serve(self.link.clone()));

        // The screen's bytes go back on their own task, so a slow link holds
        // the shell back, not the keys.
        let writer = tokio::spawn(write_out(self.send, shell_out));
        let ended_here = format!("{} ended it.", self.devices.name);
        loop {
            tokio::select! {
                () = end.cancelled() => {
                    let _ = out.send(Out::Closed(Some(ended_here.clone()))).await;
                    break;
                }
                frame = wire::read(&mut self.recv) => match frame {
                    Ok(Some((Kind::Input, keys))) => {
                        if terminal.write(&keys).await.is_err() {
                            break;
                        }
                    }
                    Ok(Some((Kind::Resize, body))) => {
                        if let Ok(size) = wire::json::<Size>(&body) {
                            let _ = terminal.resize(TermSize { cols: size.cols.max(2), rows: size.rows.max(2) }).await;
                        }
                    }
                    // The other computer closed it, or the link went.
                    Ok(None) | Err(_) => break,
                    Ok(Some(_)) => {}
                }
            }
        }
        terminal.close().await;
        drop(out);
        let _ = timeout(Duration::from_secs(5), writer).await;
        self.devices.visit_ended(visit);
        self.link.close(0u32.into(), b"done");
        files.abort();
        Ok(())
    }

    /// The terminals open here, for one that may join them.
    async fn tabs(self, ask: Tabs) -> Result<()> {
        if let Err(no) = let_in(&self.devices, &self.from, Want::Tabs { ask: ask.ask }).await {
            return self.last_word(Kind::Answer, &no).await;
        }
        let tabs = self
            .devices
            .tabs()
            .into_iter()
            .filter_map(|(id, session)| {
                let tab = session.with(|state| state.open_tab())?;
                Some(Tab {
                    id,
                    name: tab.name,
                    title: tab.title,
                    doing: tab.doing,
                    server: tab.server,
                })
            })
            .collect();
        self.last_word(Kind::TabList, &TabList { tabs }).await
    }

    /// One of the terminals open here. It goes on when the other computer
    /// leaves.
    async fn join(mut self, join: Join) -> Result<()> {
        let device = match let_in(&self.devices, &self.from, Want::Join).await {
            Ok(device) => device,
            Err(no) => return self.last_word(Kind::Answer, &no).await,
        };
        // Somme's own secrets are 32 letters. It goes into every mark sent.
        if join.marks.is_empty() || join.marks.len() > 64 || !join.marks.bytes().all(|byte| byte.is_ascii_alphanumeric()) {
            bail!("a bad secret for marks from {}", self.from);
        }
        let here = self.devices.name.clone();
        let asked = share::Join {
            name: device.clone(),
            here: here.clone(),
            token: join.marks,
            view: TermSize { cols: join.cols, rows: join.rows },
        };
        // The session itself is not kept here: a tab closed on this computer
        // ends, joined or not.
        let joined = match self.devices.tabs().into_iter().find(|(id, _)| *id == join.tab) {
            Some((_, session)) => session.join(asked),
            None => Err("That tab is closed."),
        };
        let (joined, feed) = match joined {
            Ok(joined) => joined,
            Err(why) => return self.last_word(Kind::Answer, &Answer::no(format!("{why} See what else is open on {here}."))).await,
        };
        let answer = Answer::Yes {
            hooks: joined.hooks,
            // The files here are of use only to a shell that runs here.
            files: joined.local,
        };
        wire::write_json(&mut self.send, Kind::Answer, &answer).await?;
        let (visit, end) = self.devices.visit_started(&device, Some(join.tab));
        let files = joined.local.then(|| tokio::spawn(files::serve(self.link.clone())));
        let stop = CancellationToken::new();
        let mut writer = tokio::spawn(write_feed(self.send, feed, stop.clone(), here.clone()));
        loop {
            tokio::select! {
                () = end.cancelled() => {
                    stop.cancel();
                    break;
                }
                // The tab was closed here, or its shell ended.
                _ = &mut writer => break,
                frame = wire::read(&mut self.recv) => match frame {
                    Ok(Some((Kind::Input, keys))) => joined.input(keys),
                    Ok(Some((Kind::Resize, body))) => {
                        if let Ok(size) = wire::json::<Size>(&body) {
                            joined.resize(TermSize { cols: size.cols, rows: size.rows });
                        }
                    }
                    // The other computer closed it, or the link went.
                    Ok(None) | Err(_) => break,
                    Ok(Some(_)) => {}
                }
            }
        }
        drop(joined);
        self.devices.visit_ended(visit);
        if !writer.is_finished() {
            let _ = timeout(Duration::from_secs(5), &mut writer).await;
            writer.abort();
        }
        self.link.close(0u32.into(), b"done");
        if let Some(files) = files {
            files.abort();
        }
        Ok(())
    }
}

/// Sends a joined terminal's screen, until it ends or `stop` is called.
async fn write_feed(mut send: SendStream, mut feed: Feed, stop: CancellationToken, here: String) {
    let why = loop {
        let next = tokio::select! {
            // First, since the feed ends too when the visit does.
            biased;
            () = stop.cancelled() => break format!("{here} ended it."),
            next = feed.next() => next,
        };
        match next {
            Some(ToGuest::Data(bytes)) => {
                for piece in bytes.chunks(PIECE) {
                    let sent = tokio::select! {
                        () = stop.cancelled() => return,
                        sent = wire::write(&mut send, Kind::Output, piece) => sent,
                    };
                    if sent.is_err() {
                        return;
                    }
                }
                feed.sent(bytes.len());
            }
            Some(ToGuest::Closed(reason)) => break reason.unwrap_or_default(),
            None => break format!("The tab was closed on {here}."),
        }
    };
    let _ = wire::write(&mut send, Kind::Exit, why.as_bytes()).await;
    let _ = send.finish();
    let _ = timeout(Duration::from_secs(5), send.stopped()).await;
}

/// Bytes of a joined terminal's screen in one frame.
const PIECE: usize = 64 * 1024;

async fn write_out(mut send: SendStream, mut shell_out: mpsc::Receiver<Out>) {
    let mut why = None;
    while let Some(out) = shell_out.recv().await {
        match out {
            Out::Data(bytes) => {
                if wire::write(&mut send, Kind::Output, &bytes).await.is_err() {
                    return;
                }
            }
            Out::Closed(reason) => {
                why = reason;
                break;
            }
        }
    }
    let _ = wire::write(&mut send, Kind::Exit, why.unwrap_or_default().as_bytes()).await;
    let _ = send.finish();
    // Closing the link drops what hasn't arrived yet, so this waits until
    // the other computer has read it all, the why of the end included.
    let _ = timeout(Duration::from_secs(5), send.stopped()).await;
}

/// What another computer came for.
#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum Want {
    /// A shell of its own.
    Shell,
    /// To know which terminals are open. With `ask`, the person here is asked
    /// when they have not said yes to that computer yet.
    Tabs { ask: bool },
    /// One of the open terminals.
    Join,
    /// To follow what goes on, and to answer questions. Only for one the
    /// person here said Always to: it goes on for as long as it likes.
    News,
}

/// The three checks, in order. The other computer's name when it may come
/// in; else why not, in words for the person over there.
pub(super) async fn let_in(devices: &Arc<Devices>, from: &str, want: Want) -> Result<String, Answer> {
    let here = devices.name.clone();
    if !devices.allowed() {
        return Err(Answer::no(format!(
            "Terminals from your other computers are off on {here}. Turn them on there, in Somme on the rail: Your computers."
        )));
    }
    let device = match devices.known(from) {
        Some(device) => device,
        None => {
            // It may have joined since the list was last read.
            let _ = devices.read_list().await;
            devices.known(from).ok_or_else(|| {
                Answer::no(format!(
                    "{here} doesn't know this computer as one of yours. Sign in to the same account with the same master password, and open Somme on both."
                ))
            })?
        }
    };
    if !matches!(want, Want::Tabs { .. } | Want::News) && devices.visits.lock().len() >= MOST_VISITS {
        return Err(Answer::no(format!("{here} has as many terminals open for other computers as it allows.")));
    }
    if devices.is_approved(from) {
        return Ok(device.name);
    }
    if want == Want::News {
        return Err(Answer::No {
            why: format!("The person at {here} has to say Always first."),
            asks: true,
        });
    }
    // Shown the list with a yes for this once: that yes is for one of its
    // terminals too.
    if want != Want::Shell && devices.once(from, want == Want::Join) {
        return Ok(device.name);
    }
    if want == (Want::Tabs { ask: false }) {
        return Err(Answer::No {
            why: format!("The person at {here} has to say yes first."),
            asks: true,
        });
    }
    let title = format!("Terminal from {}", device.name);
    let kind = PromptKind::Device {
        name: device.name.clone(),
        os: device.os.clone(),
        tabs: want != Want::Shell,
    };
    match devices.prompter.ask(&title, kind).await {
        PromptAnswer::Accept => {
            if matches!(want, Want::Tabs { .. }) {
                devices.allow_once(from);
            }
            Ok(device.name)
        }
        PromptAnswer::Answers(answers) if answers.iter().any(|answer| answer == "always") => {
            devices.approve(from).map_err(|err| Answer::no(err.to_string()))?;
            Ok(device.name)
        }
        _ => Err(Answer::no(format!("{here} said no."))),
    }
}
