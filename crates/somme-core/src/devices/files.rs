//! The files on the other computer, over the link its terminal came on, so
//! a terminal there gets what one on a server gets: past commands and hints
//! in the command box, file links, and the file tree.
//!
//! Only a link whose terminal the other computer let in is answered, and
//! only while that terminal is open. A shell there can read and change the
//! same files, so this lets nothing in that the terminal didn't.
//!
//! Each request takes a stream of its own: [`Ask`] as JSON, then for a write
//! the bytes in [`Kind::Chunk`] frames. The answer is [`Reply`] as JSON, then
//! for a read the bytes in the same way. The stream's end ends the bytes.

use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use async_trait::async_trait;
use iroh::endpoint::{Connection, RecvStream, SendStream};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use somme_application::ports::{GatewayError, RemoteEntry, RemoteFs, RemoteHit};
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::time::timeout;

use super::wire::{self, Kind, MOST};
use crate::search::{self, Find, Place};
use crate::terminal::disk::Disk;

/// How long a request, or the next piece of a file, may take.
const WAIT: Duration = Duration::from_secs(30);

/// Bytes read from a file for one frame.
const PIECE: usize = 256 * 1024;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(tag = "ask", rename_all = "camelCase")]
pub enum Ask {
    Home,
    List { path: String },
    /// Follows links.
    Stat { path: String },
    Mkdir { path: String },
    /// `mode` like `0o600`. Somme 0.7.8 and older don't know it, and hang up.
    Chmod { path: String, mode: u32 },
    Rename { from: String, to: String },
    Remove { path: String, dir: bool },
    /// Refused when the file is over `limit` bytes.
    Read { path: String, limit: u64 },
    /// The bytes follow.
    Write { path: String },
    Search { dir: String, query: String, text: bool, limit: usize },
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(tag = "reply", rename_all = "camelCase")]
pub enum Reply {
    Done,
    Home { path: String },
    Entries { entries: Vec<Entry> },
    Entry { entry: Entry },
    /// The bytes follow.
    Bytes,
    Hits { hits: Vec<Hit> },
    /// `denied`: the user may not.
    Failed { why: String, denied: bool },
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Entry {
    pub name: String,
    pub path: String,
    pub dir: bool,
    pub link: bool,
    pub size: u64,
    /// In ms since 1970.
    pub modified: Option<i64>,
    /// Like `rwxr-xr-x`.
    pub mode: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Hit {
    pub path: String,
    pub dir: bool,
    pub line: Option<(u32, String)>,
}

// ---------------------------------------------------------------- this side

/// The files of the computer the terminal runs on.
pub(super) struct DeviceFiles {
    link: Connection,
}

impl DeviceFiles {
    pub(super) fn new(link: Connection) -> Arc<Self> {
        Arc::new(Self { link })
    }

    /// Opens a stream and sends the request on it.
    async fn open(&self, ask: &Ask) -> Result<(SendStream, RecvStream), GatewayError> {
        let (mut send, recv) = timeout(WAIT, self.link.open_bi())
            .await
            .map_err(|_| lost())?
            .map_err(|_| lost())?;
        wire::write_json(&mut send, Kind::Ask, ask).await.map_err(|_| lost())?;
        Ok((send, recv))
    }

    /// Asks, and waits for the answer.
    async fn ask(&self, ask: &Ask) -> Result<Reply, GatewayError> {
        let (mut send, mut recv) = self.open(ask).await?;
        let _ = send.finish();
        reply(&mut recv).await
    }

    /// Asks for a file's bytes: the stream they come on, piece by piece.
    async fn start_read(&self, path: &str, limit: u64) -> Result<RecvStream, GatewayError> {
        let (mut send, mut recv) = self.open(&Ask::Read { path: path.to_owned(), limit }).await?;
        let _ = send.finish();
        match reply(&mut recv).await? {
            Reply::Bytes => Ok(recv),
            _ => Err(odd()),
        }
    }

    /// Starts sending a file's new bytes.
    async fn start_write(&self, path: &str) -> Result<(SendStream, RecvStream), GatewayError> {
        self.open(&Ask::Write { path: path.to_owned() }).await
    }
}

/// The next piece of a file being read. None at its end.
async fn next_piece(recv: &mut RecvStream) -> Result<Option<Vec<u8>>, GatewayError> {
    match timeout(WAIT, wire::read(recv)).await.map_err(|_| lost())?.map_err(|_| lost())? {
        Some((Kind::Chunk, bytes)) => Ok(Some(bytes)),
        Some(_) => Err(odd()),
        None => Ok(None),
    }
}

async fn send_piece(send: &mut SendStream, piece: &[u8]) -> Result<(), GatewayError> {
    for part in piece.chunks(MOST) {
        wire::write(send, Kind::Chunk, part).await.map_err(|_| lost())?;
    }
    Ok(())
}

/// Ends the bytes, and waits to hear they were taken.
async fn finish_write(mut send: SendStream, mut recv: RecvStream) -> Result<(), GatewayError> {
    let _ = send.finish();
    match reply(&mut recv).await? {
        Reply::Done => Ok(()),
        _ => Err(odd()),
    }
}

fn lost() -> GatewayError {
    GatewayError::Connection("the link to the other computer was lost".into())
}

fn odd() -> GatewayError {
    GatewayError::Transfer("the other computer answered something else".into())
}

/// The answer on a stream. A failure there comes back as an error here.
async fn reply(recv: &mut RecvStream) -> Result<Reply, GatewayError> {
    let reply = match timeout(WAIT, wire::read(recv)).await.map_err(|_| lost())?.map_err(|_| lost())? {
        Some((Kind::Reply, body)) => wire::json::<Reply>(&body).map_err(|_| odd())?,
        _ => return Err(lost()),
    };
    match reply {
        Reply::Failed { denied: true, .. } => Err(GatewayError::PermissionDenied),
        Reply::Failed { why, .. } => Err(GatewayError::Transfer(why)),
        reply => Ok(reply),
    }
}

impl From<Entry> for RemoteEntry {
    fn from(entry: Entry) -> Self {
        Self {
            name: entry.name,
            path: entry.path,
            is_dir: entry.dir,
            is_symlink: entry.link,
            size: entry.size,
            modified_at: entry.modified,
            permissions: entry.mode,
            owner: None,
        }
    }
}

#[async_trait]
impl RemoteFs for DeviceFiles {
    async fn home(&self) -> Result<String, GatewayError> {
        match self.ask(&Ask::Home).await? {
            Reply::Home { path } => Ok(path),
            _ => Err(odd()),
        }
    }

    async fn list(&self, path: &str) -> Result<Vec<RemoteEntry>, GatewayError> {
        match self.ask(&Ask::List { path: path.to_owned() }).await? {
            Reply::Entries { entries } => Ok(entries.into_iter().map(Into::into).collect()),
            _ => Err(odd()),
        }
    }

    async fn mkdir(&self, path: &str) -> Result<(), GatewayError> {
        self.ask(&Ask::Mkdir { path: path.to_owned() }).await.map(drop)
    }

    async fn chmod(&self, path: &str, mode: u32) -> Result<(), GatewayError> {
        self.ask(&Ask::Chmod { path: path.to_owned(), mode }).await.map(drop)
    }

    async fn rename(&self, from: &str, to: &str) -> Result<(), GatewayError> {
        self.ask(&Ask::Rename {
            from: from.to_owned(),
            to: to.to_owned(),
        })
        .await
        .map(drop)
    }

    async fn remove(&self, path: &str, is_dir: bool) -> Result<(), GatewayError> {
        self.ask(&Ask::Remove {
            path: path.to_owned(),
            dir: is_dir,
        })
        .await
        .map(drop)
    }

    async fn download(&self, remote: &str, local: &Path) -> Result<(), GatewayError> {
        let io = |err: std::io::Error| GatewayError::Io(err.to_string());
        let mut recv = self.start_read(remote, u64::MAX).await?;
        let mut file = tokio::fs::File::create(local).await.map_err(io)?;
        let copied: Result<(), GatewayError> = async {
            while let Some(piece) = next_piece(&mut recv).await? {
                file.write_all(&piece).await.map_err(io)?;
            }
            file.flush().await.map_err(io)
        }
        .await;
        if copied.is_err() {
            drop(file);
            let _ = tokio::fs::remove_file(local).await;
        }
        copied
    }

    async fn upload(&self, local: &Path, remote: &str) -> Result<(), GatewayError> {
        let io = |err: std::io::Error| GatewayError::Io(err.to_string());
        let mut file = tokio::fs::File::open(local).await.map_err(io)?;
        let (mut send, recv) = self.start_write(remote).await?;
        let mut piece = vec![0u8; PIECE];
        loop {
            let n = file.read(&mut piece).await.map_err(io)?;
            if n == 0 {
                break;
            }
            send_piece(&mut send, &piece[..n]).await?;
        }
        finish_write(send, recv).await
    }

    async fn stat(&self, path: &str) -> Result<RemoteEntry, GatewayError> {
        match self.ask(&Ask::Stat { path: path.to_owned() }).await? {
            Reply::Entry { entry } => Ok(entry.into()),
            _ => Err(odd()),
        }
    }

    async fn read(&self, path: &str, limit: u64) -> Result<Vec<u8>, GatewayError> {
        let mut recv = self.start_read(path, limit).await?;
        let mut out = Vec::new();
        while let Some(piece) = next_piece(&mut recv).await? {
            out.extend_from_slice(&piece);
            if out.len() as u64 > limit {
                return Err(GatewayError::Transfer("the file is too big".into()));
            }
        }
        Ok(out)
    }

    async fn write(&self, path: &str, data: &[u8]) -> Result<(), GatewayError> {
        let (mut send, recv) = self.start_write(path).await?;
        send_piece(&mut send, data).await?;
        finish_write(send, recv).await
    }

    async fn search(
        &self,
        dir: &str,
        query: &str,
        text: bool,
        _ignore_case: bool,
        limit: usize,
    ) -> Result<Vec<RemoteHit>, GatewayError> {
        let ask = Ask::Search {
            dir: dir.to_owned(),
            query: query.to_owned(),
            text,
            limit,
        };
        match self.ask(&ask).await? {
            Reply::Hits { hits } => Ok(hits
                .into_iter()
                .map(|hit| RemoteHit {
                    path: hit.path,
                    is_dir: hit.dir,
                    line: hit.line,
                })
                .collect()),
            _ => Err(odd()),
        }
    }

    /// The terminal's link stays: it closes with the terminal.
    async fn close(&self) {}
}

// ---------------------------------------------------------------- that side

/// Answers requests for files on `link` until it closes. Start it only once
/// the terminal on it was let in.
pub(super) async fn serve(link: Connection) {
    while let Ok((send, recv)) = link.accept_bi().await {
        tokio::spawn(async move {
            if let Err(err) = answer(send, recv).await {
                tracing::debug!("a request for files from another computer failed: {err:#}");
            }
        });
    }
}

async fn answer(mut send: SendStream, mut recv: RecvStream) -> anyhow::Result<()> {
    let ask: Ask = match timeout(WAIT, wire::read(&mut recv)).await?? {
        Some((Kind::Ask, body)) => from_home(wire::json(&body)?),
        _ => anyhow::bail!("no request"),
    };
    match ask {
        Ask::Read { path, limit } => send_file(&mut send, PathBuf::from(path), limit).await?,
        Ask::Write { path } => {
            let reply = match take_file(&mut recv, Path::new(&path)).await {
                Ok(()) => Reply::Done,
                Err(err) => failed(&err),
            };
            wire::write_json(&mut send, Kind::Reply, &reply).await?;
        }
        ask => {
            let reply = tokio::task::spawn_blocking(move || work(ask)).await?;
            wire::write_json(&mut send, Kind::Reply, &reply).await?;
        }
    }
    let _ = send.finish();
    // The answer must arrive before the stream goes.
    let _ = timeout(WAIT, send.stopped()).await;
    Ok(())
}

/// Paths that don't start with `/` start in the home folder, as over SFTP.
fn from_home(ask: Ask) -> Ask {
    let home = dirs::home_dir().unwrap_or_default();
    let full = |path: String| {
        if Path::new(&path).is_absolute() {
            path
        } else {
            home.join(path).to_string_lossy().into_owned()
        }
    };
    match ask {
        Ask::Home => Ask::Home,
        Ask::List { path } => Ask::List { path: full(path) },
        Ask::Stat { path } => Ask::Stat { path: full(path) },
        Ask::Mkdir { path } => Ask::Mkdir { path: full(path) },
        Ask::Chmod { path, mode } => Ask::Chmod { path: full(path), mode },
        Ask::Rename { from, to } => Ask::Rename { from: full(from), to: full(to) },
        Ask::Remove { path, dir } => Ask::Remove { path: full(path), dir },
        Ask::Read { path, limit } => Ask::Read { path: full(path), limit },
        Ask::Write { path } => Ask::Write { path: full(path) },
        Ask::Search { dir, query, text, limit } => Ask::Search {
            dir: full(dir),
            query,
            text,
            limit,
        },
    }
}

fn failed(err: &std::io::Error) -> Reply {
    Reply::Failed {
        why: err.to_string(),
        denied: err.kind() == std::io::ErrorKind::PermissionDenied,
    }
}

/// The requests that need no bytes to go with them.
fn work(ask: Ask) -> Reply {
    let result = match ask {
        Ask::Home => dirs::home_dir()
            .map(|home| Reply::Home {
                path: home.to_string_lossy().into_owned(),
            })
            .ok_or_else(|| std::io::Error::other("there is no home folder")),
        Ask::List { path } => list(&path).map(|entries| Reply::Entries { entries }),
        Ask::Stat { path } => {
            let link = std::fs::symlink_metadata(&path).map(|meta| meta.is_symlink()).unwrap_or(false);
            std::fs::metadata(&path).map(|meta| Reply::Entry {
                entry: entry(&path, &meta, link),
            })
        }
        Ask::Mkdir { path } => std::fs::create_dir(path).map(|()| Reply::Done),
        Ask::Chmod { path, mode } => chmod(Path::new(&path), mode).map(|()| Reply::Done),
        Ask::Rename { from, to } => std::fs::rename(from, to).map(|()| Reply::Done),
        Ask::Remove { path, dir: true } => std::fs::remove_dir_all(path).map(|()| Reply::Done),
        Ask::Remove { path, dir: false } => std::fs::remove_file(path).map(|()| Reply::Done),
        Ask::Search { dir, query, text, limit } => Ok(Reply::Hits {
            hits: find(&dir, &query, text, limit),
        }),
        Ask::Read { .. } | Ask::Write { .. } => Err(std::io::Error::other("not here")),
    };
    result.unwrap_or_else(|err| failed(&err))
}

#[cfg(unix)]
fn chmod(path: &Path, mode: u32) -> std::io::Result<()> {
    use std::os::unix::fs::PermissionsExt as _;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode & 0o7777))
}

/// Windows has no modes. What is in the user's own folder is closed to the
/// other people on the computer already; elsewhere Somme can't tell.
#[cfg(not(unix))]
fn chmod(path: &Path, mode: u32) -> std::io::Result<()> {
    let own = dirs::home_dir().is_some_and(|home| path.starts_with(home));
    if mode & 0o077 == 0 && own { Ok(()) } else { Err(std::io::ErrorKind::Unsupported.into()) }
}

fn list(path: &str) -> std::io::Result<Vec<Entry>> {
    let mut entries = Vec::new();
    for found in std::fs::read_dir(path)? {
        let found = found?;
        // A link shows as a link, as over SFTP.
        let Ok(meta) = std::fs::symlink_metadata(found.path()) else { continue };
        let name = found.file_name().to_string_lossy().into_owned();
        let full = format!("{}/{name}", path.trim_end_matches('/'));
        entries.push(entry(&full, &meta, meta.is_symlink()));
    }
    Ok(entries)
}

fn entry(path: &str, meta: &std::fs::Metadata, link: bool) -> Entry {
    let modified = meta
        .modified()
        .ok()
        .and_then(|at| at.duration_since(std::time::UNIX_EPOCH).ok())
        .and_then(|at| i64::try_from(at.as_millis()).ok());
    Entry {
        name: path.trim_end_matches('/').rsplit('/').next().unwrap_or_default().to_owned(),
        path: path.to_owned(),
        dir: meta.is_dir(),
        link,
        size: meta.len(),
        modified,
        mode: mode(meta),
    }
}

#[cfg(unix)]
fn mode(meta: &std::fs::Metadata) -> Option<String> {
    use std::os::unix::fs::PermissionsExt as _;
    let bits = meta.permissions().mode();
    let letters = ['r', 'w', 'x'];
    Some((0..9).map(|i| if bits & (1 << (8 - i)) != 0 { letters[i % 3] } else { '-' }).collect())
}

#[cfg(not(unix))]
fn mode(_meta: &std::fs::Metadata) -> Option<String> {
    None
}

fn find(dir: &str, query: &str, text: bool, limit: usize) -> Vec<Hit> {
    let hits = Mutex::new(Vec::new());
    let stop = AtomicBool::new(false);
    let place = Place::Folder(PathBuf::from(dir));
    let how = if text { Find::Text } else { Find::Names };
    let _ = search::search(&Disk::Local, &place, how, query, &stop, &|hit| {
        let mut hits = hits.lock();
        if hits.len() >= limit {
            stop.store(true, Ordering::Relaxed);
            return;
        }
        hits.push(Hit {
            path: hit.path.to_string_lossy().into_owned(),
            dir: hit.folder,
            line: hit.line,
        });
    });
    hits.into_inner()
}

async fn send_file(send: &mut SendStream, path: PathBuf, limit: u64) -> anyhow::Result<()> {
    let opened = async {
        let file = tokio::fs::File::open(&path).await?;
        let meta = file.metadata().await?;
        if meta.is_dir() {
            return Err(std::io::Error::other("it is a folder"));
        }
        if meta.len() > limit {
            return Err(std::io::Error::other("the file is too big"));
        }
        Ok(file)
    }
    .await;
    let mut file = match opened {
        Ok(file) => file,
        Err(err) => return wire::write_json(send, Kind::Reply, &failed(&err)).await,
    };
    wire::write_json(send, Kind::Reply, &Reply::Bytes).await?;
    let mut piece = vec![0u8; PIECE];
    let mut sent = 0u64;
    loop {
        let n = file.read(&mut piece).await?;
        if n == 0 {
            return Ok(());
        }
        sent += n as u64;
        // It grew while being read.
        if sent > limit {
            anyhow::bail!("the file grew past the limit");
        }
        wire::write(send, Kind::Chunk, &piece[..n]).await?;
    }
}

/// Takes a file's new bytes from the stream. They go to a file beside it
/// first, which then takes its place, so a lost link leaves the old file
/// whole. The file keeps its permissions. The file beside it has a name no
/// one can guess and is only ever new: a link someone left in its place is
/// refused, not followed.
async fn take_file(recv: &mut RecvStream, path: &Path) -> std::io::Result<()> {
    // Writes go through a link to the file it points at.
    let path = tokio::fs::canonicalize(path).await.unwrap_or_else(|_| path.to_owned());
    let dir = path.parent().ok_or_else(|| std::io::Error::other("no folder"))?.to_owned();
    let name = path.file_name().ok_or_else(|| std::io::Error::other("no name"))?.to_string_lossy().into_owned();
    let temp = dir.join(format!(".{name}.somme-{}", uuid::Uuid::new_v4().simple()));
    let mut file = tokio::fs::OpenOptions::new().write(true).create_new(true).open(&temp).await?;
    let written = async {
        loop {
            let frame = timeout(WAIT, wire::read(recv))
                .await
                .map_err(|_| std::io::Error::other("the other computer stopped sending"))?
                .map_err(std::io::Error::other)?;
            match frame {
                Some((Kind::Chunk, bytes)) => file.write_all(&bytes).await?,
                Some(_) => return Err(std::io::Error::other("something else came")),
                None => break,
            }
        }
        file.flush().await?;
        if let Ok(old) = tokio::fs::metadata(&path).await {
            file.set_permissions(old.permissions()).await?;
        }
        file.sync_all().await?;
        tokio::fs::rename(&temp, &path).await
    }
    .await;
    drop(file);
    if written.is_err() {
        let _ = tokio::fs::remove_file(&temp).await;
    }
    written
}
