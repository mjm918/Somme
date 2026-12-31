//! Files on this computer and on hosts, behind the file screen.

use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use somme_application::dto::SftpEntryView;
use somme_core::files::{self, Endpoint, FileSend, Sudo};
use somme_core::terminal::disk::DiskError;

use super::app::{parse_id, run, ApiError};
use super::editor::{linger_or_close, refusal};
use crate::frb_generated::StreamSink;
use crate::state;

/// Where files live: this computer, or a host with an open file session.
#[derive(Debug, Clone)]
pub enum Place {
    Local,
    Remote { session: String },
}

impl Place {
    fn endpoint(&self) -> Result<Endpoint, ApiError> {
        Ok(match self {
            Place::Local => Endpoint::Local,
            Place::Remote { session } => Endpoint::Remote(parse_id(session)?),
        })
    }
}

#[derive(Debug, Clone)]
pub struct FileEntry {
    pub name: String,
    pub path: String,
    pub is_dir: bool,
    pub is_symlink: bool,
    pub size: u64,
    /// Milliseconds since 1970.
    pub modified_at: Option<i64>,
    /// Like `drwxr-xr-x`, `rwxr-xr-x` or `0755`, as the place gives it.
    pub permissions: Option<String>,
    /// Who owns it, like `www-data www-data` or `1000 1000`.
    pub owner: Option<String>,
}

impl From<SftpEntryView> for FileEntry {
    fn from(e: SftpEntryView) -> Self {
        Self {
            name: e.name,
            path: e.path,
            is_dir: e.is_dir,
            is_symlink: e.is_symlink,
            size: e.size,
            modified_at: e.modified_at,
            permissions: e.permissions,
            owner: e.owner,
        }
    }
}

impl From<FileEntry> for SftpEntryView {
    fn from(e: FileEntry) -> Self {
        Self {
            name: e.name,
            path: e.path,
            is_dir: e.is_dir,
            is_symlink: e.is_symlink,
            size: e.size,
            modified_at: e.modified_at,
            permissions: e.permissions,
            owner: e.owner,
        }
    }
}

/// How a change is made: as the login user, or as root with sudo on a
/// server. `password` is for when sudo asks for one.
#[derive(Debug, Clone)]
pub struct AsRoot {
    pub password: Option<String>,
}

fn sudo_of(as_root: Option<AsRoot>) -> Option<Sudo> {
    as_root.map(|root| Sudo { password: root.password })
}

/// A refusal the app can act on: `denied` when sudo may still do it, then
/// `password` and `password-wrong` while sudo wants the password.
fn refused(err: DiskError, endpoint: Endpoint, sudo: bool) -> ApiError {
    let can_sudo = !sudo && state::app().is_ok_and(|app| endpoint.has_sudo(&app.services));
    refusal(err, can_sudo)
}

/// An open file session on a host.
pub struct FileSession {
    pub id: String,
    /// The folder the host starts in.
    pub home: String,
    /// Changes refused to the login user can be made with sudo.
    pub has_sudo: bool,
}

/// Connects to a host for files. May ask for a password or to trust its key.
pub async fn files_open(host_id: String) -> Result<FileSession, ApiError> {
    let sftp = state::app()?.services.sftp.clone();
    let host_id = parse_id(&host_id)?;
    let opened = run(async move { sftp.open(host_id).await }).await?;
    let has_sudo = state::app()?.services.sftp.fs(opened.sftp_id).is_ok_and(|fs| fs.has_sudo());
    Ok(FileSession { id: opened.sftp_id.to_string(), home: opened.home, has_sudo })
}

/// Closes a file session. One whose files are open in an editor stays
/// connected until the editor lets go of them.
pub async fn files_close(session: String) -> Result<(), ApiError> {
    let sftp = state::app()?.services.sftp.clone();
    let id = parse_id(&session)?;
    if let Some(fs) = sftp.take(id) {
        run(linger_or_close(fs)).await;
    }
    Ok(())
}

/// The user's home folder on this computer.
#[frb(sync)]
pub fn files_home() -> String {
    files::local_home()
}

/// `name` inside `dir`, written the way that place writes paths.
#[frb(sync)]
pub fn files_join(place: Place, dir: String, name: String) -> String {
    place.endpoint().map_or_else(|_| format!("{dir}/{name}"), |endpoint| endpoint.join(&dir, &name))
}

/// The folder above `path`. None at the top.
#[frb(sync)]
pub fn files_parent(place: Place, path: String) -> Option<String> {
    place.endpoint().ok()?.parent(&path)
}

/// Describes a file on this computer, such as one dropped onto the window.
#[frb(sync)]
pub fn files_local_entry(path: String) -> Option<FileEntry> {
    files::local_entry(Path::new(&path)).map(Into::into)
}

pub async fn files_list(place: Place, path: String) -> Result<Vec<FileEntry>, ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    let entries = run(async move { endpoint.list(&services, &path).await }).await.map_err(|err| refusal(err, false))?;
    Ok(entries.into_iter().map(Into::into).collect())
}

/// Everything inside a folder, folders before what is in them. Links are
/// listed but not followed.
pub async fn files_walk(place: Place, dir: FileEntry) -> Result<Vec<FileEntry>, ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    let dir: SftpEntryView = dir.into();
    let entries = run(async move { files::walk(&services, endpoint, &dir).await }).await.map_err(|err| refusal(err, false))?;
    Ok(entries.into_iter().map(Into::into).collect())
}

/// What is at `path`, or None when nothing is there.
pub async fn files_stat(place: Place, path: String) -> Result<Option<FileEntry>, ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    let entry = run(async move { endpoint.stat(&services, &path).await }).await.map_err(|err| refusal(err, false))?;
    Ok(entry.map(Into::into))
}

pub async fn files_mkdir(place: Place, path: String, as_root: Option<AsRoot>) -> Result<(), ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    let sudo = sudo_of(as_root);
    let root = sudo.is_some();
    run(async move { endpoint.mkdir(&services, &path, sudo.as_ref()).await }).await.map_err(|err| refused(err, endpoint, root))
}

/// Makes an empty file. Refuses a name that is taken.
pub async fn files_create(place: Place, path: String, as_root: Option<AsRoot>) -> Result<(), ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    let sudo = sudo_of(as_root);
    let root = sudo.is_some();
    run(async move { endpoint.create(&services, &path, sudo.as_ref()).await }).await.map_err(|err| refused(err, endpoint, root))
}

pub async fn files_rename(place: Place, from: String, to: String, as_root: Option<AsRoot>) -> Result<(), ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    let sudo = sudo_of(as_root);
    let root = sudo.is_some();
    run(async move { endpoint.rename(&services, &from, &to, sudo.as_ref()).await }).await.map_err(|err| refused(err, endpoint, root))
}

/// Copies a file, or a folder with everything in it, on a server. It stays
/// there: nothing goes through this device. Refuses a name that is taken.
pub async fn files_copy(place: Place, from: String, to: String, as_root: Option<AsRoot>) -> Result<(), ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    let sudo = sudo_of(as_root);
    let root = sudo.is_some();
    run(async move { endpoint.copy(&services, &from, &to, sudo.as_ref()).await }).await.map_err(|err| refused(err, endpoint, root))
}

/// Deletes a file, or a folder with everything in it. On this computer it
/// goes to the Trash.
pub async fn files_remove(place: Place, entry: FileEntry, as_root: Option<AsRoot>) -> Result<(), ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    let entry: SftpEntryView = entry.into();
    let sudo = sudo_of(as_root);
    let root = sudo.is_some();
    run(async move { endpoint.remove(&services, &entry, sudo.as_ref()).await }).await.map_err(|err| refused(err, endpoint, root))
}

/// Sets permissions, `mode` like `0o644`. With `recursive`, on everything
/// inside a folder too.
pub async fn files_chmod(place: Place, entry: FileEntry, mode: u32, recursive: bool, as_root: Option<AsRoot>) -> Result<(), ApiError> {
    let services = state::app()?.services.clone();
    let endpoint = place.endpoint()?;
    let entry: SftpEntryView = entry.into();
    let sudo = sudo_of(as_root);
    let root = sudo.is_some();
    run(async move { endpoint.chmod(&services, &entry, mode, recursive, sudo.as_ref()).await })
        .await
        .map_err(|err| refused(err, endpoint, root))
}

/// The copies running now, by the number the app gave each, with the flag
/// that stops it.
static SENDING: Mutex<Option<HashMap<u64, Arc<AtomicBool>>>> = Mutex::new(None);

/// How often a copy tells the app how far it got.
const TELL_EVERY: Duration = Duration::from_millis(100);

/// What a copy says while it runs. The last thing it says is `Done` or `Failed`.
pub enum SendEvent {
    /// How many bytes have moved so far.
    Moved { bytes: u64 },
    Done,
    /// `kind` as an [`ApiError`]'s: `denied` when sudo may still do it.
    Failed { kind: String, message: String },
}

/// One file to copy.
pub struct SendFile {
    pub from: Place,
    pub source: String,
    pub size: u64,
    pub to: Place,
    /// The whole path it goes to. What is there is replaced.
    pub target: String,
    /// Nothing was at `target`, so a stopped copy takes away what it wrote.
    pub fresh: bool,
    /// Written on the server as root.
    pub as_root: Option<AsRoot>,
}

/// Copies one file and tells how far it got. `job` is the app's own number
/// for it, for [`files_stop`].
pub async fn files_send(job: u64, file: SendFile, sink: StreamSink<SendEvent>) {
    let stop = Arc::new(AtomicBool::new(false));
    SENDING.lock().get_or_insert_with(HashMap::new).insert(job, stop.clone());
    let sink = Arc::new(sink);
    let result = send(file, stop, &sink).await;
    if let Some(sending) = SENDING.lock().as_mut() {
        sending.remove(&job);
    }
    let _ = sink.add(match result {
        Ok(()) => SendEvent::Done,
        Err(err) => SendEvent::Failed { kind: err.kind, message: err.message },
    });
}

/// Whether files may be copied to or from this device at all.
pub(crate) fn may_copy() -> Result<(), ApiError> {
    somme_core::phone::may_copy_files().map_err(|why| ApiError::new("phone", why))
}

async fn send(file: SendFile, stop: Arc<AtomicBool>, sink: &Arc<StreamSink<SendEvent>>) -> Result<(), ApiError> {
    may_copy()?;
    let services = state::app()?.services.clone();
    let from = file.from.endpoint()?;
    let to = file.to.endpoint()?;
    let sudo = sudo_of(file.as_root);
    let root = sudo.is_some();
    // Told at most every TELL_EVERY, so a fast copy does not flood the app.
    let last = Arc::new(Mutex::new(Instant::now()));
    let latest = Arc::new(AtomicU64::new(0));
    let tell = {
        let (sink, stop, last, latest) = (sink.clone(), stop.clone(), last.clone(), latest.clone());
        move |bytes: u64| {
            latest.store(bytes, Ordering::Relaxed);
            let mut at = last.lock();
            if at.elapsed() >= TELL_EVERY {
                *at = Instant::now();
                let _ = sink.add(SendEvent::Moved { bytes });
            }
            !stop.load(Ordering::Relaxed)
        }
    };
    let result = run(async move {
        let send = FileSend { from, source: &file.source, size: file.size, to, target: &file.target, fresh: file.fresh, sudo: sudo.as_ref() };
        files::send_file(&services, send, Arc::new(tell)).await
    })
    .await;
    let _ = sink.add(SendEvent::Moved { bytes: latest.load(Ordering::Relaxed) });
    result.map_err(|err| refused(err, to, root))
}

/// Stops a copy. It ends with `Failed` of kind `cancelled`.
#[frb(sync)]
pub fn files_stop(job: u64) {
    if let Some(stop) = SENDING.lock().as_ref().and_then(|sending| sending.get(&job)) {
        stop.store(true, Ordering::Relaxed);
    }
}
