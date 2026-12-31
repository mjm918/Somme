//! The asking side: a terminal here whose shell runs on another computer,
//! one of its own or one already open there.

use std::str::FromStr;
use std::sync::Arc;
use std::time::Duration;

use async_trait::async_trait;
use iroh::EndpointId;
use iroh::endpoint::{Connection, RecvStream, SendStream};
use somme_application::ports::{DeviceGateway, GatewayError, OutputSink, RemoteFs, TermSize, Terminal};
use tokio::sync::mpsc;
use tokio::time::timeout;

use super::files::DeviceFiles;
use super::wire::{self, Answer, Hello, Join, Kind, Size, Tab, TabList, Tabs};
use super::{DIAL_TIME, Device, Devices};

/// How long the other computer may take to answer, the person there
/// clicking Allow included.
const ANSWER_TIME: Duration = Duration::from_secs(330);

/// How long it may take when nobody there is asked.
pub(super) const QUIET_TIME: Duration = Duration::from_secs(15);

/// What another computer says about the terminals open there.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum OpenThere {
    Tabs(Vec<Tab>),
    /// The person there has to say yes first, and was not asked.
    Asks,
}

enum Up {
    Keys(Vec<u8>),
    Size(Size),
}

struct DeviceTerminal {
    up: mpsc::UnboundedSender<Up>,
    link: Connection,
    hooks: bool,
    /// None when the other computer is on a Somme that doesn't share them.
    files: Option<Arc<DeviceFiles>>,
}

#[async_trait]
impl Terminal for DeviceTerminal {
    async fn write(&self, data: &[u8]) -> Result<(), GatewayError> {
        self.up
            .send(Up::Keys(data.to_vec()))
            .map_err(|_| GatewayError::Session("the terminal is closed".into()))
    }

    async fn resize(&self, size: TermSize) -> Result<(), GatewayError> {
        let size = Size {
            cols: size.cols,
            rows: size.rows,
        };
        self.up
            .send(Up::Size(size))
            .map_err(|_| GatewayError::Session("the terminal is closed".into()))
    }

    async fn close(&self) {
        self.link.close(0u32.into(), b"closed");
    }

    fn has_hooks(&self) -> bool {
        self.hooks
    }

    async fn files(&self) -> Option<Arc<dyn RemoteFs>> {
        self.files.clone().map(|files| files as Arc<dyn RemoteFs>)
    }
}

pub(super) fn fail(why: impl Into<String>) -> GatewayError {
    GatewayError::Connection(why.into())
}

/// A link to another computer that asked for something, and its answer.
pub(super) struct Asked {
    pub(super) known: Device,
    pub(super) link: Connection,
    pub(super) send: SendStream,
    pub(super) recv: RecvStream,
    pub(super) kind: Kind,
    pub(super) body: Vec<u8>,
}

impl Devices {
    /// Reaches another computer, asks it for something and waits for what
    /// it says.
    pub(super) async fn ask<T: serde::Serialize>(&self, device: &str, kind: Kind, ask: &T, wait: Duration) -> Result<Asked, GatewayError> {
        // Only to a computer whose seal opened here, so a name written into
        // the account by someone else leads nowhere.
        let known = self
            .known(device)
            .ok_or_else(|| fail("this computer isn't one of yours, or its list hasn't synced here yet"))?;
        let id = EndpointId::from_str(device).map_err(|_| fail("this computer's id is broken"))?;
        let me = self.me().ok_or_else(|| fail("Somme has closed"))?;
        let endpoint = me.endpoint().await.map_err(|err| fail(err.to_string()))?;
        let address = self.addresses.lock().get(&id).cloned();
        let dialed = match address {
            Some(address) => timeout(DIAL_TIME, endpoint.connect(address, wire::ALPN)).await,
            None => timeout(DIAL_TIME, endpoint.connect(id, wire::ALPN)).await,
        };
        let not_there = || {
            fail(format!(
                "{} didn't answer. Somme has to be open there, signed in to the same account.",
                known.name
            ))
        };
        let link = dialed.map_err(|_| not_there())?.map_err(|_| not_there())?;
        let (mut send, mut recv) = link.open_bi().await.map_err(|_| not_there())?;
        let lost = || {
            // An older Somme there knows how to open a terminal, not the rest.
            if kind == Kind::Hello {
                fail(format!("the link to {} was lost", known.name))
            } else {
                fail(format!("{} hung up. If Somme there is older than this one, update it.", known.name))
            }
        };
        wire::write_json(&mut send, kind, ask).await.map_err(|_| lost())?;
        let (kind, body) = match timeout(wait, wire::read(&mut recv)).await {
            Ok(Ok(Some(frame))) => frame,
            Err(_) => return Err(fail(format!("{} didn't answer in time.", known.name))),
            Ok(_) => return Err(lost()),
        };
        Ok(Asked { known, link, send, recv, kind, body })
    }

    /// The terminals open on another computer. Without `ask`, the person
    /// there is left alone, also when they would have to say yes first.
    pub async fn open_there(&self, device: &str, ask: bool) -> Result<OpenThere, GatewayError> {
        let wait = if ask { ANSWER_TIME } else { QUIET_TIME };
        let asked = self.ask(device, Kind::Tabs, &Tabs { ask }, wait).await?;
        let broken = |_| fail(format!("{} said something this Somme doesn't know.", asked.known.name));
        let said = match asked.kind {
            Kind::TabList => Ok(OpenThere::Tabs(wire::json::<TabList>(&asked.body).map_err(broken)?.tabs)),
            Kind::Answer => match wire::json::<Answer>(&asked.body).map_err(broken)? {
                Answer::No { asks: true, .. } => Ok(OpenThere::Asks),
                Answer::No { why, .. } => Err(fail(why)),
                Answer::Yes { .. } => Err(broken(anyhow::anyhow!("a yes to a list"))),
            },
            _ => Err(broken(anyhow::anyhow!("not a list"))),
        };
        asked.link.close(0u32.into(), b"read");
        said
    }
}

/// The terminal behind a link that was let in, its output going to `sink`.
fn run(asked: Asked, sink: Arc<dyn OutputSink>) -> Result<Arc<dyn Terminal>, GatewayError> {
    let Asked { known, link, send, mut recv, kind, body } = asked;
    let answer = if kind == Kind::Answer { wire::json::<Answer>(&body).ok() } else { None };
    let (hooks, files) = match answer {
        Some(Answer::Yes { hooks, files }) => (hooks, files.then(|| DeviceFiles::new(link.clone()))),
        Some(Answer::No { why, .. }) => {
            link.close(0u32.into(), b"no");
            return Err(fail(why));
        }
        None => return Err(fail(format!("the link to {} was lost", known.name))),
    };

    let (up, keys) = mpsc::unbounded_channel();
    tokio::spawn(send_up(send, keys));
    tokio::spawn(async move {
        let why = loop {
            match wire::read(&mut recv).await {
                Ok(Some((Kind::Output, bytes))) => sink.data(&bytes),
                Ok(Some((Kind::Exit, why))) => {
                    let why = String::from_utf8_lossy(&why).trim().to_owned();
                    break (!why.is_empty()).then_some(why);
                }
                Ok(Some(_)) => {}
                Ok(None) => break None,
                Err(_) => break Some(format!("The link to {} was lost.", known.name)),
            }
        };
        sink.closed(why);
    });
    Ok(Arc::new(DeviceTerminal { up, link, hooks, files }))
}

#[async_trait]
impl DeviceGateway for Devices {
    async fn shell(
        &self,
        device: &str,
        size: TermSize,
        marks: Option<&str>,
        sink: Arc<dyn OutputSink>,
    ) -> Result<Arc<dyn Terminal>, GatewayError> {
        let hello = Hello {
            cols: size.cols,
            rows: size.rows,
            marks: marks.map(ToOwned::to_owned),
        };
        run(self.ask(device, Kind::Hello, &hello, ANSWER_TIME).await?, sink)
    }

    async fn join(
        &self,
        device: &str,
        tab: u64,
        size: TermSize,
        marks: &str,
        sink: Arc<dyn OutputSink>,
    ) -> Result<Arc<dyn Terminal>, GatewayError> {
        let join = Join {
            tab,
            cols: size.cols,
            rows: size.rows,
            marks: marks.to_owned(),
        };
        run(self.ask(device, Kind::Join, &join, ANSWER_TIME).await?, sink)
    }
}

async fn send_up(mut send: SendStream, mut keys: mpsc::UnboundedReceiver<Up>) {
    while let Some(up) = keys.recv().await {
        let sent = match up {
            Up::Keys(keys) => wire::write(&mut send, Kind::Input, &keys).await,
            Up::Size(size) => wire::write_json(&mut send, Kind::Resize, &size).await,
        };
        if sent.is_err() {
            return;
        }
    }
    let _ = send.finish();
}
