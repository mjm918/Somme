//! Shells that a server holds on to, so that they go on when the connection
//! ends. A phone puts Somme to sleep whenever it is not looked at, and then
//! every connection ends; what ran in the terminals would end too.
//!
//! The shells belong to a small program there, `somme-keep`, talked to over a
//! channel of its own instead of a terminal. Somme puts it into the user's
//! own folder once the user said yes for this server. Anything unexpected
//! gives a plain shell, which ends with its connection.

use std::sync::LazyLock;
use std::time::Duration;

use russh::client::Msg;
use russh::{Channel, ChannelMsg};
use sha2::{Digest as _, Sha256};
use somme_application::ports::{ConnectContext, Endpoint, GatewayError, KeepBook, PromptAnswer, PromptKind, ServerShell, TermSize};
use somme_keep::wire::{self, Frames, Kind, Spawn, Started, Which};
use somme_keep::{HELLO, Place};

use crate::ssh::connect::Connection;
use crate::ssh::{connection_error, exec, session_error};

/// For each question to the server.
const ANSWER: Duration = Duration::from_secs(15);
/// For the program to get there, over a slow connection too.
const PUT: Duration = Duration::from_secs(120);
/// What login scripts may print before the program does.
const MOST_NOISE: usize = 256 * 1024;

/// The programs, by what a server says it is.
const X86_64: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/keep-x86_64"));
const AARCH64: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/keep-aarch64"));

/// They are named by what is in them, so a server may have several versions,
/// each with shells of its own.
static NAME: LazyLock<String> = LazyLock::new(|| {
    let digest = Sha256::new().chain_update(X86_64).chain_update(AARCH64).finalize();
    digest.iter().take(6).map(|byte| format!("{byte:02x}")).collect()
});

/// In the user's home folder on the server.
const FOLDER: &str = ".local/share/somme/keep";

/// Said instead of [`HELLO`] where the program is not there.
const NONE: &str = "SOMME-NONE ";
const PUT_DONE: &str = "SOMME-PUT";

fn program_for(system: &str) -> Option<&'static [u8]> {
    let program = match system {
        "Linux x86_64" | "Linux amd64" => X86_64,
        "Linux aarch64" | "Linux arm64" => AARCH64,
        _ => return None,
    };
    (!program.is_empty()).then_some(program)
}

/// A shell the server holds, and the channel to it.
pub struct Link {
    pub channel: Channel<Msg>,
    pub frames: Frames,
    pub started: Started,
    /// Its name for the next connection.
    pub kept: String,
}

enum Found {
    Program(Channel<Msg>, Frames),
    /// It is not there, on a server that says it is this.
    None(String),
}

/// The names of the program and the shell in `kept`, when both can stand in a
/// command.
fn parts(kept: &str) -> Option<(&str, &str)> {
    kept.split_once(':').filter(|(name, id)| Place::is_name(name) && !id.is_empty() && id.bytes().all(|byte| byte.is_ascii_alphanumeric()))
}

/// Starts a shell that goes on without the connection. None where the server
/// can't, or the user does not want it: a plain one it is then.
pub async fn start(conn: &Connection, target: &Endpoint, ctx: &ConnectContext, shell: ServerShell<'_>, book: &dyn KeepBook) -> Option<Link> {
    // The user's shell there may be no shell at all, as on network gear.
    let server = conn.server_id()?.to_ascii_lowercase();
    if !(server.contains("openssh") || server.contains("dropbear")) {
        return None;
    }
    let address = target.address();
    let said = book.said(&address);
    if said == Some(false) {
        return None;
    }
    let made = async {
        let (channel, frames) = match find(conn, &NAME).await? {
            Found::Program(channel, frames) => (channel, frames),
            Found::None(system) => {
                let Some(program) = program_for(&system) else { return Ok(None) };
                if said.is_none() {
                    match ctx.prompter.ask(&target.title, PromptKind::Keep { host: target.host.clone() }).await {
                        PromptAnswer::Accept => book.say(&address, true),
                        PromptAnswer::Answers(_) => {
                            book.say(&address, false);
                            return Ok(None);
                        }
                        PromptAnswer::Cancel => return Ok(None),
                    }
                }
                put(conn, program).await?;
                match find(conn, &NAME).await? {
                    Found::Program(channel, frames) => (channel, frames),
                    Found::None(_) => return Err(GatewayError::Session("the program does not run there".into())),
                }
            }
        };
        let ask = Spawn { size: shell.size.into(), dir: None, marks: shell.marks.map(str::to_owned), vars: None };
        enter(channel, frames, &NAME, Kind::Spawn, &ask).await.map(Some)
    };
    made.await.unwrap_or_else(|err: GatewayError| {
        tracing::warn!(%err, "this server can not keep the terminal");
        None
    })
}

/// Goes on with a shell of an earlier connection.
pub async fn resume(conn: &Connection, kept: &str, from: Option<u64>) -> Result<Link, GatewayError> {
    let (name, id) = parts(kept).ok_or(GatewayError::Ended)?;
    let Found::Program(channel, frames) = find(conn, name).await? else { return Err(GatewayError::Ended) };
    enter(channel, frames, name, Kind::Attach, &Which { id: id.to_owned(), from, take: true }).await
}

/// Ends one that nothing shows any more.
pub async fn end(conn: &Connection, kept: &str) -> Result<(), GatewayError> {
    let Some((name, id)) = parts(kept) else { return Ok(()) };
    exec::run(conn, &format!("/bin/sh -c 'f=\"$HOME/{FOLDER}/{name}\"; [ ! -x \"$f\" ] || \"$f\" end {id}'"), ANSWER, 1024).await?;
    Ok(())
}

async fn within<T>(wait: Duration, work: impl Future<Output = Result<T, GatewayError>>) -> Result<T, GatewayError> {
    tokio::time::timeout(wait, work).await.map_err(|_| GatewayError::Connection("the server gave no answer".into()))?
}

/// Runs the program there, if it is there.
async fn find(conn: &Connection, name: &str) -> Result<Found, GatewayError> {
    within(ANSWER, async {
        let mut channel = conn.target().channel_open_session().await.map_err(connection_error)?;
        // Not all shells know this language, but all can start one that does.
        let command = format!("/bin/sh -c 'f=\"$HOME/{FOLDER}/{name}\"; if [ -x \"$f\" ]; then exec \"$f\" link; fi; echo {NONE}$(uname -s) $(uname -m)'");
        channel.exec(true, command).await.map_err(session_error)?;
        let mut out = Vec::new();
        loop {
            match channel.wait().await {
                Some(ChannelMsg::Data { data }) => out.extend_from_slice(&data),
                Some(ChannelMsg::Failure | ChannelMsg::Close) => return Err(GatewayError::Session("the server runs no commands".into())),
                None => return Err(GatewayError::Connection("the connection was lost".into())),
                Some(_) => continue,
            }
            if let Some(at) = out.windows(HELLO.len()).position(|piece| piece == HELLO) {
                let mut frames = Frames::default();
                frames.push(&out[at + HELLO.len()..]);
                return Ok(Found::Program(channel, frames));
            }
            if let Some(system) = said_none(&out) {
                let _ = channel.close().await;
                return Ok(Found::None(system));
            }
            if out.len() > MOST_NOISE {
                return Err(GatewayError::Session("the server prints something else".into()));
            }
        }
    })
    .await
}

/// The system, from a whole line that says the program is not there.
fn said_none(out: &[u8]) -> Option<String> {
    let text = String::from_utf8_lossy(out);
    let (whole, _) = text.rsplit_once('\n')?;
    whole.lines().find_map(|line| line.trim_end().strip_prefix(NONE)).map(|system| system.trim().to_owned())
}

/// Puts the program there. It takes its name only once it is whole.
async fn put(conn: &Connection, program: &[u8]) -> Result<(), GatewayError> {
    within(PUT, async {
        let mut channel = conn.target().channel_open_session().await.map_err(connection_error)?;
        let (name, size) = (&*NAME, program.len());
        let command = format!(
            "/bin/sh -c 'umask 077; d=\"$HOME/{FOLDER}\"; f=\"$d/.new.$$\"; \
             mkdir -p \"$d\" && cat > \"$f\" && [ $(wc -c < \"$f\") -eq {size} ] && chmod 700 \"$f\" && mv \"$f\" \"$d/{name}\" && echo {PUT_DONE} || rm -f \"$f\"'"
        );
        channel.exec(true, command).await.map_err(session_error)?;
        channel.data(program).await.map_err(session_error)?;
        channel.eof().await.map_err(session_error)?;
        let mut out = Vec::new();
        while let Some(msg) = channel.wait().await {
            match msg {
                ChannelMsg::Data { data } if out.len() < MOST_NOISE => out.extend_from_slice(&data),
                ChannelMsg::Failure | ChannelMsg::Close => break,
                _ => {}
            }
        }
        if !String::from_utf8_lossy(&out).contains(PUT_DONE) {
            return Err(GatewayError::Session("the program could not be put there".into()));
        }
        Ok(())
    })
    .await
}

/// Says which shell this channel is for, and waits until it is.
async fn enter(mut channel: Channel<Msg>, mut frames: Frames, name: &str, kind: Kind, what: &impl serde::Serialize) -> Result<Link, GatewayError> {
    within(ANSWER, async {
        channel.data(&frame(kind, &serde_json::to_vec(what).map_err(session_error)?)[..]).await.map_err(session_error)?;
        loop {
            while let Some((kind, body)) = frames.next().map_err(session_error)? {
                match kind {
                    Kind::Started => {
                        let started: Started = wire::json(&body).map_err(session_error)?;
                        let kept = format!("{name}:{}", started.id);
                        return Ok(Link { channel, frames, started, kept });
                    }
                    Kind::No if body == wire::ENDED.as_bytes() => return Err(GatewayError::Ended),
                    Kind::No => return Err(GatewayError::Session(String::from_utf8_lossy(&body).into_owned())),
                    _ => {}
                }
            }
            match channel.wait().await {
                Some(ChannelMsg::Data { data }) => frames.push(&data),
                Some(ChannelMsg::Close) => return Err(GatewayError::Session("the program on the server stopped".into())),
                None => return Err(GatewayError::Connection("the connection was lost".into())),
                Some(_) => {}
            }
        }
    })
    .await
}

pub fn frame(kind: Kind, body: &[u8]) -> Vec<u8> {
    let mut all = Vec::with_capacity(5 + body.len());
    let _ = wire::write(&mut all, kind, body);
    all
}

pub fn resize(size: TermSize) -> Vec<u8> {
    frame(Kind::Resize, &serde_json::to_vec(&wire::Size::from(size)).unwrap_or_default())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_plain_names_get_into_a_command() {
        assert_eq!(parts("a1b2:3c4d"), Some(("a1b2", "3c4d")));
        for bad in ["", "a", "a:", ":b", "a/b:c", "a:b c", "a:b'", "$x:c", ".a:b", "..:b"] {
            assert_eq!(parts(bad), None, "{bad}");
        }
        assert!(Place::is_name(&NAME) && NAME.len() == 12);
    }

    #[test]
    fn a_server_without_the_program_says_what_it_is() {
        assert_eq!(said_none(b"Welcome!\nSOMME-NONE Linux x86_64\n").as_deref(), Some("Linux x86_64"));
        assert_eq!(said_none(b"SOMME-NONE Linux x86"), None, "the line is not whole");
        assert!(program_for("Darwin arm64").is_none() && program_for("Linux armv7l").is_none());
    }
}
