use std::sync::Arc;
use std::time::Duration;

use async_trait::async_trait;
use russh::client::Msg;
use russh::{ChannelMsg, ChannelReadHalf, ChannelWriteHalf};
use somme_application::ports::{ConnectContext, ConnectPlan, GatewayError, Keep, OutputSink, RemoteFs, Replay, ServerShell, TermSize, Terminal};
use somme_keep::wire::{self, Frames, Kind, Live};
use tokio::sync::{Mutex, Notify, OnceCell};

use crate::ssh::connect::Connection;
use crate::ssh::sftp::SftpFs;
use crate::ssh::{connection_error, hooks, kept, session_error};

const TERM: &str = "xterm-256color";
/// A connection that gives no sign of life for this long is dead. Where the
/// shell goes on without it, less is enough: a mistake costs nothing.
const PULSE: Duration = Duration::from_secs(10);
const HELD_PULSE: Duration = Duration::from_secs(3);
/// How long the server may take to end a shell it holds.
const ENDING: Duration = Duration::from_secs(3);
/// What is typed goes to a kept shell in frames of at most this much.
const PIECE: usize = 32 * 1024;

pub struct SshTerminal {
    conn: Arc<Connection>,
    /// Held for as long as a frame takes: they must not get into each other.
    writer: Arc<Mutex<ChannelWriteHalf<Msg>>>,
    hooks: bool,
    /// The name of a shell the server holds. It is spoken to in frames.
    kept: Option<String>,
    /// The connection is dead, though no one said so.
    dead: Arc<Notify>,
    /// Nothing comes from the shell any more.
    over: Arc<Notify>,
    /// Opened on first use. None once the server refused it.
    files: OnceCell<Option<Arc<SftpFs>>>,
}

impl SshTerminal {
    /// Starts the login shell, with Somme's hooks when the server can take
    /// them. With `root` it is root's shell.
    pub async fn start(
        conn: Connection,
        plan: &ConnectPlan,
        ctx: &ConnectContext,
        shell: ServerShell<'_>,
        sink: Arc<dyn OutputSink>,
    ) -> Result<Self, GatewayError> {
        let link = match shell.keep {
            Keep::Resume { kept, from } => match kept::resume(&conn, kept, from).await {
                Ok(link) => Some((link, true)),
                Err(err) => {
                    conn.disconnect().await;
                    return Err(err);
                }
            },
            Keep::Yes(book) => match plan.target() {
                Some(target) => kept::start(&conn, target, ctx, shell, book).await.map(|link| (link, false)),
                None => None,
            },
            Keep::No => None,
        };
        match link {
            Some((link, back)) => Ok(Self::held(conn, link, back, sink)),
            None => Self::plain(conn, shell, sink).await,
        }
    }

    /// A shell that ends with the connection.
    async fn plain(conn: Connection, shell: ServerShell<'_>, sink: Arc<dyn OutputSink>) -> Result<Self, GatewayError> {
        let ServerShell { size, marks, root, .. } = shell;
        let start = match marks {
            Some(token) => hooks::prepare(&conn, token, root).await,
            None => None,
        };
        let hooked = start.is_some();
        // Root's shell without the hooks: a plain one, through sudo.
        let start = start.or_else(|| root.then(hooks::root_shell));
        let channel = conn
            .target()
            .channel_open_session()
            .await
            .map_err(connection_error)?;
        channel
            .request_pty(false, TERM, u32::from(size.cols), u32::from(size.rows), 0, 0, &[])
            .await
            .map_err(session_error)?;
        match &start {
            Some(command) => channel.exec(false, command.as_str()).await,
            None => channel.request_shell(false).await,
        }
        .map_err(session_error)?;
        greet(&conn, &*sink);
        let (mut reader, writer) = channel.split();
        let conn = Arc::new(conn);
        let watched = Arc::clone(&conn);
        let dead = Arc::new(Notify::new());
        let gone = Arc::clone(&dead);
        tokio::spawn(async move {
            let mut reason = Some("connection lost".to_owned());
            while let Some(msg) = next(&mut reader, &gone).await {
                match msg {
                    ChannelMsg::Data { data } | ChannelMsg::ExtendedData { data, .. } => sink.data(&data),
                    ChannelMsg::ExitStatus { exit_status } => {
                        reason = (exit_status != 0).then(|| format!("exited with code {exit_status}"));
                    }
                    ChannelMsg::Eof => {
                        if reason.as_deref() == Some("connection lost") {
                            reason = None;
                        }
                    }
                    ChannelMsg::Close => break,
                    _ => {}
                }
            }
            sink.closed(reason);
            watched.disconnect().await;
        });
        Ok(Self { conn, writer: Arc::new(Mutex::new(writer)), hooks: hooked, kept: None, dead, over: Arc::default(), files: OnceCell::new() })
    }

    /// A shell the server holds. `back`: it ran before this connection.
    fn held(conn: Connection, link: kept::Link, back: bool, sink: Arc<dyn OutputSink>) -> Self {
        let kept::Link { channel, frames, started, kept } = link;
        let hooks = started.hooks;
        if back {
            sink.replay(Replay::Begin { marks: started.marks, hooks, memo: started.memo, goes_on: started.goes_on });
        } else {
            greet(&conn, &*sink);
        }
        let (reader, writer) = channel.split();
        let conn = Arc::new(conn);
        let watched = Arc::clone(&conn);
        let dead = Arc::new(Notify::new());
        let gone = Arc::clone(&dead);
        let over = Arc::new(Notify::new());
        let ended = Arc::clone(&over);
        tokio::spawn(async move {
            match listen(reader, frames, &gone, &*sink).await {
                Some(reason) => sink.closed(reason),
                None => sink.lost("The connection was lost.".into()),
            }
            ended.notify_one();
            watched.disconnect().await;
        });
        Self { conn, writer: Arc::new(Mutex::new(writer)), hooks, kept: Some(kept), dead, over, files: OnceCell::new() }
    }
}

/// The server's words before the login, on the screen.
fn greet(conn: &Connection, sink: &dyn OutputSink) {
    let banner = conn.take_banner();
    if !banner.is_empty() {
        sink.data(screen_text(&banner).as_bytes());
    }
}

/// What comes next, until the connection ends or is found dead.
async fn next(reader: &mut ChannelReadHalf, dead: &Notify) -> Option<ChannelMsg> {
    tokio::select! {
        msg = reader.wait() => msg,
        () = dead.notified() => None,
    }
}

/// Passes on what comes from a kept shell. Gives why it ended, or None when
/// only the connection did.
async fn listen(mut reader: ChannelReadHalf, mut frames: Frames, dead: &Notify, sink: &dyn OutputSink) -> Option<Option<String>> {
    let mut age = Duration::ZERO;
    loop {
        while let Some((kind, body)) = frames.next().ok()? {
            match kind {
                Kind::Output => sink.data(&body),
                Kind::Closed => return Some(wire::json(&body).ok().flatten()),
                Kind::Age => age = wire::split_number(&body).map(|(ms, _)| Duration::from_millis(ms)).unwrap_or_default(),
                Kind::Printed => sink.replay(Replay::Output { age, bytes: body }),
                Kind::Before => {
                    if let Some((size, bytes)) = wire::split_number(&body) {
                        sink.replay(Replay::Screen { age, size: wire::unpack(size), bytes: bytes.to_vec() });
                    }
                }
                Kind::Sized => {
                    if let Some((size, _)) = wire::split_number(&body) {
                        sink.replay(Replay::Size(wire::unpack(size)));
                    }
                }
                Kind::Live => {
                    let live = wire::json(&body).unwrap_or(Live { gap: false, at: 0 });
                    sink.replay(Replay::Live { gap: live.gap, at: live.at });
                }
                _ => {}
            }
        }
        match next(&mut reader, dead).await? {
            ChannelMsg::Data { data } => frames.push(&data),
            ChannelMsg::Close => return None,
            _ => {}
        }
    }
}

#[async_trait]
impl Terminal for SshTerminal {
    async fn write(&self, data: &[u8]) -> Result<(), GatewayError> {
        if self.kept.is_none() {
            return self.writer.lock().await.data(data).await.map_err(session_error);
        }
        for piece in data.chunks(PIECE) {
            self.writer.lock().await.data(&kept::frame(Kind::Input, piece)[..]).await.map_err(session_error)?;
        }
        Ok(())
    }

    async fn resize(&self, size: TermSize) -> Result<(), GatewayError> {
        if self.kept.is_some() {
            return self.writer.lock().await.data(&kept::resize(size)[..]).await.map_err(session_error);
        }
        self.writer
            .lock()
            .await
            .window_change(u32::from(size.cols), u32::from(size.rows), 0, 0)
            .await
            .map_err(session_error)
    }

    async fn close(&self) {
        let writer = self.writer.lock().await;
        if self.kept.is_some() && writer.data(&kept::frame(Kind::End, &[])[..]).await.is_ok() {
            // Were the connection to end now, the server would drop this with it.
            let _ = tokio::time::timeout(ENDING, self.over.notified()).await;
        }
        let _ = writer.close().await;
        self.conn.disconnect().await;
    }

    fn has_hooks(&self) -> bool {
        self.hooks
    }

    fn kept(&self) -> Option<&str> {
        self.kept.as_deref()
    }

    fn keep_memo(&self, memo: &str) {
        // The secrets in it were loaded into that very shell.
        if self.kept.is_some() {
            let writer = Arc::clone(&self.writer);
            let memo = kept::frame(Kind::Memo, memo.as_bytes());
            tokio::spawn(async move {
                let _ = writer.lock().await.data(&memo[..]).await;
            });
        }
    }

    async fn check(&self) {
        let pulse = if self.kept.is_some() { HELD_PULSE } else { PULSE };
        let answered = tokio::time::timeout(pulse, self.conn.target().send_ping()).await;
        if !matches!(answered, Ok(Ok(()))) || self.conn.is_closed() {
            self.dead.notify_one();
        }
    }

    async fn files(&self) -> Option<Arc<dyn RemoteFs>> {
        let files = self
            .files
            .get_or_init(|| async {
                match SftpFs::beside(Arc::clone(&self.conn)).await {
                    Ok(files) => Some(Arc::new(files)),
                    Err(err) => {
                        tracing::info!(%err, "no file access beside the terminal");
                        None
                    }
                }
            })
            .await;
        files.clone().map(|files| files as Arc<dyn RemoteFs>)
    }
}

/// Server text made safe to print, the way OpenSSH prints a banner: control
/// characters other than tabs and line breaks are dropped, and each line ends
/// with a carriage return too, since no terminal driver adds one.
fn screen_text(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        match ch {
            '\n' => out.push_str("\r\n"),
            '\t' => out.push('\t'),
            ch if ch.is_control() => {}
            ch => out.push(ch),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn banner_text_cannot_steer_the_terminal() {
        assert_eq!(screen_text("Authorized use only\r\n\x1b]52;c;aGk=\x07\tbye\n"), "Authorized use only\r\n]52;c;aGk=\tbye\r\n");
    }
}
