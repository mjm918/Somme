//! A shell with administrator rights on Windows.
//!
//! Windows gives those rights only to a new program, after it asked the
//! user itself. So Somme starts itself once more that way, as a helper with
//! no window (`Somme --admin-shell <pipe>`). The helper runs the shell and
//! passes what is typed and printed over a private pipe to the app. Somme
//! never sees a password: the question on screen is Windows' own.
//!
//! The parts that talk over the pipe work on any system, so they are
//! tested everywhere. Only starting the helper and the pipe itself are
//! Windows' (`win`).

use std::io;
use std::sync::Arc;
use std::time::Duration;

use async_trait::async_trait;
use serde::{Deserialize, Serialize};
use somme_application::ports::{GatewayError, OutputSink, TermSize, Terminal};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::sync::mpsc;

#[cfg(windows)]
#[allow(unsafe_code)]
pub mod win;

/// The option the helper is started with, followed by the pipe's name.
pub const HELPER_ARG: &str = "--admin-shell";

/// No message is longer: a screen of text is far smaller.
const MAX_MESSAGE: usize = 4 * 1024 * 1024;

/// The helper gets this long to start the shell once it is connected.
const START_WAIT: Duration = Duration::from_secs(20);

/// How the shell should start, sent to the helper first. It goes over the
/// pipe and not in the helper's options, so the marks' secret never shows
/// in the list of running programs.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Hello {
    pub cols: u16,
    pub rows: u16,
    /// The folder to start in.
    pub dir: Option<String>,
    /// The secret for Somme's shell hooks, when they should load.
    pub marks: Option<String>,
}

/// One message on the pipe.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Message {
    /// App to helper, first: start the shell like this.
    Hello(Hello),
    /// Helper to app: the shell runs. Says whether the hooks load.
    Started { hooks: bool },
    /// Helper to app: the shell did not start, and why.
    Failed(String),
    /// What was typed, or what the shell printed.
    Data(Vec<u8>),
    /// App to helper: the terminal's new size.
    Resize { cols: u16, rows: u16 },
    /// The shell ended, with the reason when it went wrong. From the app:
    /// end it.
    Closed(Option<String>),
}

const HELLO: u8 = 1;
const STARTED: u8 = 2;
const FAILED: u8 = 3;
const DATA: u8 = 4;
const RESIZE: u8 = 5;
const CLOSED: u8 = 6;

fn bad(what: &str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, what.to_owned())
}

/// Writes one message: its kind, its length, then its bytes.
pub async fn write_message<W: AsyncWrite + Unpin>(to: &mut W, message: &Message) -> io::Result<()> {
    let (kind, body): (u8, Vec<u8>) = match message {
        Message::Hello(hello) => (HELLO, serde_json::to_vec(hello).map_err(io::Error::other)?),
        Message::Started { hooks } => (STARTED, vec![u8::from(*hooks)]),
        Message::Failed(why) => (FAILED, why.as_bytes().to_vec()),
        Message::Data(bytes) => (DATA, bytes.clone()),
        Message::Resize { cols, rows } => (RESIZE, [cols.to_le_bytes(), rows.to_le_bytes()].concat()),
        Message::Closed(reason) => (CLOSED, reason.as_deref().unwrap_or_default().as_bytes().to_vec()),
    };
    let length = u32::try_from(body.len()).map_err(|_| bad("message too long"))?;
    let mut head = [0u8; 5];
    head[0] = kind;
    head[1..].copy_from_slice(&length.to_le_bytes());
    to.write_all(&head).await?;
    to.write_all(&body).await?;
    to.flush().await
}

/// Reads one message. None when the other side closed the pipe between
/// messages.
pub async fn read_message<R: AsyncRead + Unpin>(from: &mut R) -> io::Result<Option<Message>> {
    let mut head = [0u8; 5];
    match from.read_exact(&mut head).await {
        Ok(_) => {}
        Err(err) if err.kind() == io::ErrorKind::UnexpectedEof => return Ok(None),
        // Windows says a closed pipe this way.
        Err(err) if err.kind() == io::ErrorKind::BrokenPipe => return Ok(None),
        Err(err) => return Err(err),
    }
    let length = u32::from_le_bytes([head[1], head[2], head[3], head[4]]) as usize;
    if length > MAX_MESSAGE {
        return Err(bad("message too long"));
    }
    let mut body = vec![0u8; length];
    from.read_exact(&mut body).await?;
    let text = |body: Vec<u8>| String::from_utf8_lossy(&body).into_owned();
    Ok(Some(match head[0] {
        HELLO => Message::Hello(serde_json::from_slice(&body).map_err(|_| bad("unreadable hello"))?),
        STARTED => Message::Started { hooks: body.first().is_some_and(|byte| *byte != 0) },
        FAILED => Message::Failed(text(body)),
        DATA => Message::Data(body),
        RESIZE if body.len() == 4 => Message::Resize { cols: u16::from_le_bytes([body[0], body[1]]), rows: u16::from_le_bytes([body[2], body[3]]) },
        CLOSED => Message::Closed(Some(text(body)).filter(|reason| !reason.is_empty())),
        _ => return Err(bad("unknown message")),
    }))
}

/// The app's end of the pipe, as a terminal like any other.
struct Remote {
    out: mpsc::UnboundedSender<Message>,
    hooks: bool,
}

#[async_trait]
impl Terminal for Remote {
    async fn write(&self, data: &[u8]) -> Result<(), GatewayError> {
        self.out.send(Message::Data(data.to_vec())).map_err(|_| GatewayError::Session("the administrator shell has ended".into()))
    }

    async fn resize(&self, size: TermSize) -> Result<(), GatewayError> {
        self.out
            .send(Message::Resize { cols: size.cols, rows: size.rows })
            .map_err(|_| GatewayError::Session("the administrator shell has ended".into()))
    }

    async fn close(&self) {
        let _ = self.out.send(Message::Closed(None));
    }

    fn has_hooks(&self) -> bool {
        self.hooks
    }
}

/// The app's side: tells the helper on `pipe` how to start the shell, and
/// gives back a terminal whose output goes to `sink`.
pub async fn attach<S>(pipe: S, hello: Hello, sink: Arc<dyn OutputSink>) -> Result<Arc<dyn Terminal>, GatewayError>
where
    S: AsyncRead + AsyncWrite + Send + 'static,
{
    let failed = |why: &str| GatewayError::Session(why.to_owned());
    let (mut reader, mut writer) = tokio::io::split(pipe);
    write_message(&mut writer, &Message::Hello(hello)).await.map_err(|err| failed(&format!("the administrator helper went away: {err}")))?;
    let hooks = match tokio::time::timeout(START_WAIT, read_message(&mut reader)).await {
        Ok(Ok(Some(Message::Started { hooks }))) => hooks,
        Ok(Ok(Some(Message::Failed(why)))) => return Err(failed(&why)),
        Ok(_) => return Err(failed("the administrator helper went away before the shell started")),
        Err(_) => return Err(failed("the administrator helper did not start the shell in time")),
    };
    let (out, mut queued) = mpsc::unbounded_channel::<Message>();
    tokio::spawn(async move {
        while let Some(message) = queued.recv().await {
            let last = matches!(message, Message::Closed(_));
            if write_message(&mut writer, &message).await.is_err() || last {
                break;
            }
        }
        let _ = writer.shutdown().await;
    });
    tokio::spawn(async move {
        let reason = loop {
            match read_message(&mut reader).await {
                Ok(Some(Message::Data(bytes))) => sink.data(&bytes),
                Ok(Some(Message::Closed(reason))) => break reason,
                Ok(Some(_)) => {}
                // The helper is gone, so the shell is too.
                Ok(None) | Err(_) => break None,
            }
        };
        sink.closed(reason);
    });
    Ok(Arc::new(Remote { out, hooks }))
}

/// Passes the shell's output on to the pipe.
struct ToPipe(mpsc::UnboundedSender<Message>);

impl OutputSink for ToPipe {
    fn data(&self, bytes: &[u8]) {
        let _ = self.0.send(Message::Data(bytes.to_vec()));
    }

    fn closed(&self, reason: Option<String>) {
        let _ = self.0.send(Message::Closed(reason));
    }
}

/// The helper's side: starts the shell with `spawn` as the app's first
/// message says, then passes everything along until the shell ends or the
/// app goes away. A shell never outlives the app.
pub async fn serve<S, F>(pipe: S, spawn: F) -> io::Result<()>
where
    S: AsyncRead + AsyncWrite + Send + 'static,
    F: FnOnce(&Hello, Arc<dyn OutputSink>) -> Result<Arc<dyn Terminal>, GatewayError>,
{
    let (mut reader, mut writer) = tokio::io::split(pipe);
    let Some(Message::Hello(hello)) = read_message(&mut reader).await? else {
        return Err(bad("the app did not say how to start the shell"));
    };
    let (out, mut queued) = mpsc::unbounded_channel::<Message>();
    let terminal = match spawn(&hello, Arc::new(ToPipe(out))) {
        Ok(terminal) => terminal,
        Err(err) => {
            // The app says "session error" itself.
            let why = match err {
                GatewayError::Session(why) => why,
                other => other.to_string(),
            };
            write_message(&mut writer, &Message::Failed(why)).await?;
            return writer.shutdown().await;
        }
    };
    write_message(&mut writer, &Message::Started { hooks: terminal.has_hooks() }).await?;
    // Ends once the shell did and the app was told.
    let mut writing = tokio::spawn(async move {
        while let Some(message) = queued.recv().await {
            let last = matches!(message, Message::Closed(_));
            if write_message(&mut writer, &message).await.is_err() || last {
                break;
            }
        }
        let _ = writer.shutdown().await;
    });
    loop {
        tokio::select! {
            _ = &mut writing => break,
            message = read_message(&mut reader) => match message {
                Ok(Some(Message::Data(bytes))) => {
                    let _ = terminal.write(&bytes).await;
                }
                Ok(Some(Message::Resize { cols, rows })) => {
                    let _ = terminal.resize(TermSize { cols, rows }).await;
                }
                Ok(Some(Message::Closed(_))) | Ok(None) | Err(_) => break,
                Ok(Some(_)) => {}
            },
        }
    }
    terminal.close().await;
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::sync::Mutex;

    use super::*;

    #[derive(Default)]
    struct Seen {
        data: Mutex<Vec<u8>>,
        closed: Mutex<Option<Option<String>>>,
    }

    impl OutputSink for Seen {
        fn data(&self, bytes: &[u8]) {
            self.data.lock().unwrap().extend_from_slice(bytes);
        }

        fn closed(&self, reason: Option<String>) {
            *self.closed.lock().unwrap() = Some(reason);
        }
    }

    /// A shell that says back what it is sent, in capitals, and ends at `exit`.
    struct Echo {
        sink: Arc<dyn OutputSink>,
        log: Arc<Mutex<Vec<String>>>,
    }

    #[async_trait]
    impl Terminal for Echo {
        async fn write(&self, data: &[u8]) -> Result<(), GatewayError> {
            if data == b"exit" {
                self.sink.closed(Some("shell exited with code 3".into()));
            } else {
                self.sink.data(&data.to_ascii_uppercase());
            }
            Ok(())
        }

        async fn resize(&self, size: TermSize) -> Result<(), GatewayError> {
            self.log.lock().unwrap().push(format!("resize {}x{}", size.cols, size.rows));
            Ok(())
        }

        async fn close(&self) {
            self.log.lock().unwrap().push("close".into());
        }

        fn has_hooks(&self) -> bool {
            true
        }
    }

    async fn until(what: impl Fn() -> bool) {
        for _ in 0..400 {
            if what() {
                return;
            }
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
        panic!("it never happened");
    }

    #[tokio::test]
    async fn every_message_comes_back_as_it_was_sent() {
        let (mut a, mut b) = tokio::io::duplex(64 * 1024);
        let all = [
            Message::Hello(Hello { cols: 120, rows: 40, dir: Some(r"C:\Users\ann".into()), marks: Some("t0k3n".into()) }),
            Message::Started { hooks: true },
            Message::Started { hooks: false },
            Message::Failed("no shell".into()),
            Message::Data(vec![0, 1, 2, 255]),
            Message::Data(Vec::new()),
            Message::Resize { cols: 300, rows: 7 },
            Message::Closed(None),
            Message::Closed(Some("shell exited with code 1".into())),
        ];
        for message in &all {
            write_message(&mut a, message).await.unwrap();
        }
        drop(a);
        for message in &all {
            assert_eq!(read_message(&mut b).await.unwrap().as_ref(), Some(message));
        }
        assert_eq!(read_message(&mut b).await.unwrap(), None, "a closed pipe ends it cleanly");
    }

    #[tokio::test]
    async fn a_message_that_is_too_long_or_unknown_is_refused() {
        let (mut a, mut b) = tokio::io::duplex(1024);
        a.write_all(&[DATA, 0xff, 0xff, 0xff, 0xff]).await.unwrap();
        assert!(read_message(&mut b).await.is_err());
        let (mut a, mut b) = tokio::io::duplex(1024);
        a.write_all(&[99, 0, 0, 0, 0]).await.unwrap();
        assert!(read_message(&mut b).await.is_err());
    }

    #[tokio::test]
    async fn typing_reaches_the_shell_and_its_output_comes_back() {
        let (app, helper) = tokio::io::duplex(64 * 1024);
        let log = Arc::new(Mutex::new(Vec::new()));
        let asked = Arc::new(Mutex::new(None));
        let served = tokio::spawn({
            let (log, asked) = (log.clone(), asked.clone());
            async move {
                serve(helper, move |hello, sink| {
                    *asked.lock().unwrap() = Some(hello.clone());
                    Ok(Arc::new(Echo { sink, log }) as Arc<dyn Terminal>)
                })
                .await
            }
        });
        let seen = Arc::new(Seen::default());
        let hello = Hello { cols: 100, rows: 30, dir: Some("C:\\work".into()), marks: Some("abc".into()) };
        let terminal = attach(app, hello.clone(), seen.clone()).await.unwrap();
        assert!(terminal.has_hooks());
        assert_eq!(asked.lock().unwrap().clone(), Some(hello));

        terminal.write(b"whoami").await.unwrap();
        terminal.resize(TermSize { cols: 90, rows: 20 }).await.unwrap();
        until(|| seen.data.lock().unwrap().as_slice() == b"WHOAMI").await;
        until(|| log.lock().unwrap().contains(&"resize 90x20".to_owned())).await;

        // The shell ends: the app hears why, and the helper is done.
        terminal.write(b"exit").await.unwrap();
        until(|| seen.closed.lock().unwrap().is_some()).await;
        assert_eq!(seen.closed.lock().unwrap().clone(), Some(Some("shell exited with code 3".into())));
        served.await.unwrap().unwrap();
        assert!(log.lock().unwrap().contains(&"close".to_owned()));
    }

    #[tokio::test]
    async fn the_shell_ends_when_the_app_goes_away() {
        let (app, helper) = tokio::io::duplex(64 * 1024);
        let log = Arc::new(Mutex::new(Vec::new()));
        let served = tokio::spawn({
            let log = log.clone();
            async move { serve(helper, move |_, sink| Ok(Arc::new(Echo { sink, log }) as Arc<dyn Terminal>)).await }
        });
        let seen = Arc::new(Seen::default());
        let terminal = attach(app, Hello::default(), seen.clone()).await.unwrap();
        // Closing the tab closes the shell.
        terminal.close().await;
        served.await.unwrap().unwrap();
        assert_eq!(log.lock().unwrap().as_slice(), ["close"]);
    }

    #[tokio::test]
    async fn a_shell_that_does_not_start_says_why() {
        let (app, helper) = tokio::io::duplex(64 * 1024);
        let served = tokio::spawn(async move { serve(helper, |_, _| Err(GatewayError::Session("no PowerShell here".into()))).await });
        let why = attach(app, Hello::default(), Arc::new(Seen::default())).await.err().map(|err| err.to_string());
        assert_eq!(why.as_deref(), Some("session error: no PowerShell here"));
        served.await.unwrap().unwrap();
    }
}
