//! This computer's side: another computer asks for a terminal here.

use std::sync::{Arc, Weak};
use std::time::Duration;

use anyhow::{Result, bail};
use iroh::Endpoint;
use iroh::endpoint::{Incoming, SendStream};
use somme_application::ports::{PromptAnswer, PromptKind, ShellOptions, TermSize};
use tokio::sync::mpsc;
use tokio::time::timeout;

use super::files;
use super::wire::{self, Answer, Hello, Kind, Size};
use super::{Devices, MOST_VISITS, Waiting};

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
    let (mut send, mut recv) = timeout(HELLO_TIME, link.accept_bi()).await??;
    let hello: Hello = match timeout(HELLO_TIME, wire::read(&mut recv)).await?? {
        Some((Kind::Hello, body)) => wire::json(&body)?,
        _ => bail!("no hello from {from}"),
    };
    let device = match let_in(&devices, &from).await {
        Ok(device) => device,
        Err(why) => {
            wire::write_json(&mut send, Kind::Answer, &Answer::No { why }).await?;
            let _ = send.finish();
            // Let the answer arrive before the link goes.
            let _ = timeout(Duration::from_secs(5), link.closed()).await;
            return Ok(());
        }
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
    let terminal = match devices.pty.spawn(size, options, Arc::new(Waiting(out.clone()))) {
        Ok(terminal) => terminal,
        Err(err) => {
            let why = format!("The shell on {} didn't start: {err}", devices.name);
            wire::write_json(&mut send, Kind::Answer, &Answer::No { why }).await?;
            let _ = send.finish();
            return Ok(());
        }
    };
    let answer = Answer::Yes {
        hooks: terminal.has_hooks(),
        files: true,
    };
    wire::write_json(&mut send, Kind::Answer, &answer).await?;
    let (visit, end) = devices.visit_started(&device);
    // Let in, so its requests for files here are answered too, for as long
    // as the link lasts.
    let files = tokio::spawn(files::serve(link.clone()));

    // The screen's bytes go back on their own task, so a slow link holds
    // the shell back, not the keys.
    let writer = tokio::spawn(write_out(send, shell_out));
    let ended_here = format!("{} ended it.", devices.name);
    loop {
        tokio::select! {
            () = end.cancelled() => {
                let _ = out.send(Out::Closed(Some(ended_here.clone()))).await;
                break;
            }
            frame = wire::read(&mut recv) => match frame {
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
    devices.visit_ended(visit);
    link.close(0u32.into(), b"done");
    files.abort();
    Ok(())
}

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

/// The three checks, in order. The other computer's name when it may come
/// in; else why not, in words for the person over there.
async fn let_in(devices: &Arc<Devices>, from: &str) -> Result<String, String> {
    let here = devices.name.clone();
    if !devices.allowed() {
        return Err(format!(
            "Terminals from your other computers are off on {here}. Turn them on there, in Somme on the rail: Your computers."
        ));
    }
    let device = match devices.known(from) {
        Some(device) => device,
        None => {
            // It may have joined since the list was last read.
            let _ = devices.read_list().await;
            devices.known(from).ok_or_else(|| {
                format!(
                    "{here} doesn't know this computer as one of yours. Sign in to the same account with the same master password, and open Somme on both."
                )
            })?
        }
    };
    if devices.visits.lock().len() >= MOST_VISITS {
        return Err(format!("{here} has as many terminals open for other computers as it allows."));
    }
    if devices.is_approved(from) {
        return Ok(device.name);
    }
    let title = format!("Terminal from {}", device.name);
    let kind = PromptKind::Device {
        name: device.name.clone(),
        os: device.os.clone(),
    };
    match devices.prompter.ask(&title, kind).await {
        PromptAnswer::Accept => Ok(device.name),
        PromptAnswer::Answers(answers) if answers.iter().any(|answer| answer == "always") => {
            devices.approve(from).map_err(|err| err.to_string())?;
            Ok(device.name)
        }
        _ => Err(format!("{here} said no.")),
    }
}
