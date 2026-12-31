//! File operations behind the file screen. The local disk and a remote host
//! look the same from here, so copies work in any direction.

use std::fs::Metadata;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::Arc;
use std::time::UNIX_EPOCH;

use somme_application::dto::SftpEntryView;
use somme_application::ports::{Progress, RemoteFs, RootChange};
use somme_domain::Id;
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};

use crate::services::Services;
use crate::terminal::disk::DiskError;

pub type FsResult<T> = Result<T, DiskError>;

/// Deeper folders are almost always a symlink loop.
const MAX_DEPTH: usize = 32;

/// How much is read or written at a time on this computer.
const CHUNK: usize = 256 * 1024;

/// Where a pane's files live.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Endpoint {
    Local,
    /// An open SFTP session.
    Remote(Id),
}

/// A change made as root with sudo on a server. `password` is for when sudo asks.
#[derive(Clone, Debug, Default)]
pub struct Sudo {
    pub password: Option<String>,
}

fn other(err: impl std::fmt::Display) -> DiskError {
    DiskError::Other(err.to_string())
}

fn no_sudo() -> DiskError {
    DiskError::Other("sudo only works on a server.".into())
}

impl Endpoint {
    pub fn join(self, dir: &str, name: &str) -> String {
        match self {
            Endpoint::Local => Path::new(dir).join(name).to_string_lossy().into_owned(),
            Endpoint::Remote(_) if dir.ends_with('/') => format!("{dir}{name}"),
            Endpoint::Remote(_) => format!("{dir}/{name}"),
        }
    }

    /// The folder above `path`, or `None` at the root.
    pub fn parent(self, path: &str) -> Option<String> {
        match self {
            Endpoint::Local => Path::new(path).parent().map(|p| p.to_string_lossy().into_owned()),
            Endpoint::Remote(_) => {
                let trimmed = path.trim_end_matches('/');
                match trimmed.rfind('/') {
                    _ if trimmed.is_empty() => None,
                    Some(0) => Some("/".to_owned()),
                    Some(ix) => Some(trimmed[..ix].to_owned()),
                    None => None,
                }
            }
        }
    }

    /// The server's files, or None for this computer.
    fn fs(self, services: &Services) -> FsResult<Option<Arc<dyn RemoteFs>>> {
        match self {
            Endpoint::Local => Ok(None),
            Endpoint::Remote(id) => services.sftp.fs(id).map(Some).map_err(|_| DiskError::Other("The server is not connected any more.".into())),
        }
    }

    /// The server's files, for a change that needs sudo.
    fn root(self, services: &Services) -> FsResult<Arc<dyn RemoteFs>> {
        self.fs(services)?.filter(|fs| fs.has_sudo()).ok_or_else(no_sudo)
    }

    /// Whether changes refused here can be tried again with sudo.
    pub fn has_sudo(self, services: &Services) -> bool {
        self.fs(services).ok().flatten().is_some_and(|fs| fs.has_sudo())
    }

    pub async fn list(self, services: &Services, path: &str) -> FsResult<Vec<SftpEntryView>> {
        match self.fs(services)? {
            None => Ok(local_list(path).await?),
            Some(fs) => {
                // A name with a slash or a lone ".." would point outside the
                // folder once joined to it, so a server that sends one is not
                // believed: the entry is left out.
                let mut entries: Vec<SftpEntryView> = fs.list(path).await?.into_iter().filter(|e| is_plain_name(&e.name)).map(Into::into).collect();
                entries.sort_by(|a, b| b.is_dir.cmp(&a.is_dir).then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase())));
                Ok(entries)
            }
        }
    }

    /// What is at `path`, following links, or None when nothing is there.
    pub async fn stat(self, services: &Services, path: &str) -> FsResult<Option<SftpEntryView>> {
        match self.fs(services)? {
            None => Ok(local_entry(Path::new(path))),
            Some(fs) => match fs.stat(path).await {
                Ok(entry) => Ok(Some(entry.into())),
                // A server says "no such file" in its own words, so a failed
                // look is read as nothing there; a real problem shows up on
                // the next step.
                Err(_) => Ok(None),
            },
        }
    }

    pub async fn mkdir(self, services: &Services, path: &str, sudo: Option<&Sudo>) -> FsResult<()> {
        if let Some(sudo) = sudo {
            return Ok(self.root(services)?.as_root(RootChange::Mkdir { path }, sudo.password.as_deref(), None).await?);
        }
        match self.fs(services)? {
            None => Ok(tokio::fs::create_dir(path).await?),
            Some(fs) => Ok(fs.mkdir(path).await?),
        }
    }

    /// Makes an empty file. Refuses a name that is taken.
    pub async fn create(self, services: &Services, path: &str, sudo: Option<&Sudo>) -> FsResult<()> {
        if let Some(sudo) = sudo {
            return Ok(self.root(services)?.as_root(RootChange::Create { path }, sudo.password.as_deref(), None).await?);
        }
        if self.stat(services, path).await?.is_some() {
            return Err(taken(path));
        }
        match self.fs(services)? {
            None => Ok(tokio::fs::OpenOptions::new().write(true).create_new(true).open(path).await.map(drop)?),
            Some(fs) => Ok(fs.write(path, &[]).await?),
        }
    }

    /// Renames or moves a file or folder. Refuses a `to` that is taken.
    pub async fn rename(self, services: &Services, from: &str, to: &str, sudo: Option<&Sudo>) -> FsResult<()> {
        if let Some(sudo) = sudo {
            return Ok(self.root(services)?.as_root(RootChange::Rename { from, to }, sudo.password.as_deref(), None).await?);
        }
        // Only a change of case may find the same file there.
        if !same_but_case(from, to) && self.stat(services, to).await?.is_some() {
            return Err(taken(to));
        }
        match self.fs(services)? {
            None => Ok(tokio::fs::rename(from, to).await?),
            Some(fs) => Ok(fs.rename(from, to).await?),
        }
    }

    /// Copies a file, or a folder with everything in it, within a server. The
    /// server does it by itself: nothing comes to this device. Refuses a
    /// `to` that is taken.
    pub async fn copy(self, services: &Services, from: &str, to: &str, sudo: Option<&Sudo>) -> FsResult<()> {
        if let Some(sudo) = sudo {
            return Ok(self.root(services)?.as_root(RootChange::Copy { from, to }, sudo.password.as_deref(), None).await?);
        }
        match self.fs(services)? {
            None => Err(DiskError::Other("Files are copied this way on a server only.".into())),
            Some(fs) => Ok(fs.copy(from, to).await?),
        }
    }

    /// Deletes a file or folder. On this computer it goes to the Trash, so it
    /// can be brought back. A server has no Trash.
    pub async fn remove(self, services: &Services, entry: &SftpEntryView, sudo: Option<&Sudo>) -> FsResult<()> {
        // A link to a folder is removed as a link, never by emptying the folder it points to.
        let is_dir = entry.is_dir && !entry.is_symlink;
        if let Some(sudo) = sudo {
            let change = RootChange::Remove { path: &entry.path, is_dir };
            return Ok(self.root(services)?.as_root(change, sudo.password.as_deref(), None).await?);
        }
        match self.fs(services)? {
            None => {
                let path = PathBuf::from(&entry.path);
                tokio::task::spawn_blocking(move || crate::bin::throw_away(&path))
                    .await
                    .map_err(other)?
                    .map_err(|err| DiskError::Other(format!("Could not move it to the Trash: {err}")))
            }
            Some(fs) => Ok(fs.remove(&entry.path, is_dir).await?),
        }
    }

    /// Sets permissions, `mode` like `0o644`. With `recursive`, on everything
    /// inside a folder too.
    pub async fn chmod(self, services: &Services, entry: &SftpEntryView, mode: u32, recursive: bool, sudo: Option<&Sudo>) -> FsResult<()> {
        let recursive = recursive && entry.is_dir && !entry.is_symlink;
        if let Some(sudo) = sudo {
            let change = RootChange::Chmod { path: &entry.path, mode, recursive };
            return Ok(self.root(services)?.as_root(change, sudo.password.as_deref(), None).await?);
        }
        let mut paths = vec![entry.path.clone()];
        if recursive {
            paths.extend(walk(services, self, entry).await?.into_iter().filter(|e| !e.is_symlink).map(|e| e.path));
        }
        let fs = self.fs(services)?;
        for path in paths {
            match &fs {
                None => local_chmod(&path, mode).await?,
                Some(fs) => fs.chmod(&path, mode).await?,
            }
        }
        Ok(())
    }
}

fn taken(path: &str) -> DiskError {
    let name = path.trim_end_matches(['/', '\\']).rsplit(['/', '\\']).next().unwrap_or(path);
    DiskError::Other(format!("{name} is there already."))
}

fn same_but_case(a: &str, b: &str) -> bool {
    a != b && a.to_lowercase() == b.to_lowercase()
}

#[cfg(unix)]
async fn local_chmod(path: &str, mode: u32) -> FsResult<()> {
    use std::os::unix::fs::PermissionsExt;
    Ok(tokio::fs::set_permissions(path, std::fs::Permissions::from_mode(mode & 0o7777)).await?)
}

#[cfg(not(unix))]
async fn local_chmod(_path: &str, _mode: u32) -> FsResult<()> {
    Err(DiskError::Other("Windows has no Unix permissions.".into()))
}

/// Everything inside the folder `dir`, folders before what is in them.
/// Links are listed but not followed.
pub async fn walk(services: &Services, at: Endpoint, dir: &SftpEntryView) -> FsResult<Vec<SftpEntryView>> {
    let mut found = Vec::new();
    walk_in(services, at, &dir.path, 0, &mut found).await?;
    Ok(found)
}

fn walk_in<'a>(
    services: &'a Services,
    at: Endpoint,
    dir: &'a str,
    depth: usize,
    found: &'a mut Vec<SftpEntryView>,
) -> Pin<Box<dyn Future<Output = FsResult<()>> + Send + 'a>> {
    Box::pin(async move {
        if depth >= MAX_DEPTH {
            return Err(DiskError::Other(format!("{dir} is nested too deep.")));
        }
        for entry in at.list(services, dir).await? {
            // The SFTP listing already drops these, but a name like "../x" must never reach a join.
            if !is_plain_name(&entry.name) {
                continue;
            }
            let inside = entry.is_dir && !entry.is_symlink;
            let path = entry.path.clone();
            found.push(entry);
            if inside {
                walk_in(services, at, &path, depth + 1, found).await?;
            }
        }
        Ok(())
    })
}

/// One file to copy, from one side to the other.
pub struct FileSend<'a> {
    pub from: Endpoint,
    pub source: &'a str,
    /// The file's size, to tell progress on a copy that passes through this computer.
    pub size: u64,
    pub to: Endpoint,
    /// The whole path it goes to. What is there is replaced.
    pub target: &'a str,
    /// Nothing was at `target`, so a stopped copy takes away what it wrote.
    pub fresh: bool,
    /// Written on the server as root.
    pub sudo: Option<&'a Sudo>,
}

/// Copies one file, telling `progress` how many bytes have moved. Returning
/// false from `progress` stops it with [`DiskError::Cancelled`].
pub async fn send_file(services: &Services, send: FileSend<'_>, progress: Progress) -> FsResult<()> {
    // The name comes from the other side, which may be a server that lies.
    // Only a plain name is written, so nothing lands outside the folder.
    if !plain_target(send.to, send.target) {
        return Err(DiskError::Other(format!("“{}” is not a name a file can have here.", send.target)));
    }
    let result = send_inner(services, &send, progress).await;
    if matches!(result, Err(DiskError::Cancelled)) && send.fresh && send.to != Endpoint::Local {
        // What a stopped upload left behind is not a file anyone wants.
        if let Ok(Some(fs)) = send.to.fs(services) {
            let _ = fs.remove(send.target, false).await;
        }
    }
    result
}

async fn send_inner(services: &Services, send: &FileSend<'_>, progress: Progress) -> FsResult<()> {
    let from = send.from.fs(services)?;
    let to = send.to.fs(services)?;
    let upload = |fs: Arc<dyn RemoteFs>, local: PathBuf, progress: Progress| async move {
        match send.sudo {
            Some(sudo) => {
                let change = RootChange::Upload { local: &local, remote: send.target };
                fs.as_root(change, sudo.password.as_deref(), Some(progress)).await
            }
            None => fs.upload_with(&local, send.target, progress).await,
        }
    };
    match (from, to) {
        (None, None) => into_local(send.target, |part| {
            let progress = progress.clone();
            async move { local_copy(Path::new(send.source), &part, &progress).await }
        })
        .await,
        (None, Some(fs)) => Ok(upload(fs, PathBuf::from(send.source), progress).await?),
        (Some(fs), None) => into_local(send.target, |part| {
            let (fs, progress) = (fs.clone(), progress.clone());
            async move { Ok(fs.download_with(send.source, &part, progress).await?) }
        })
        .await,
        (Some(source), Some(target)) => {
            // The two servers cannot reach each other, so the file passes through this computer.
            // The folder is private to this user and is deleted when `dir` drops, even on error.
            let dir = tempfile::Builder::new().prefix("somme-transfer-").tempdir().map_err(other)?;
            let name = send.target.rsplit('/').next().filter(|n| is_plain_name(n)).unwrap_or("file");
            let local = dir.path().join(name);
            let half = send.size;
            let tell = progress.clone();
            source.download_with(send.source, &local, Arc::new(move |done| tell(done / 2))).await?;
            let tell = progress.clone();
            Ok(upload(target, local, Arc::new(move |done| tell(half / 2 + done / 2))).await?)
        }
    }
}

/// Writes a file of this computer through a hidden file beside it, which
/// takes its place only once it is whole. A copy that stops leaves what
/// was there as it was.
async fn into_local<F, Fut>(target: &str, write: F) -> FsResult<()>
where
    F: FnOnce(PathBuf) -> Fut,
    Fut: Future<Output = FsResult<()>>,
{
    let target = Path::new(target);
    let name = target.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let part = target.with_file_name(format!(".{name}.somme-part"));
    match write(part.clone()).await {
        Ok(()) => tokio::fs::rename(&part, target).await.map_err(|err| {
            let _ = std::fs::remove_file(&part);
            err.into()
        }),
        Err(err) => {
            let _ = tokio::fs::remove_file(&part).await;
            Err(err)
        }
    }
}

/// Copies a file on this computer, with its permissions.
async fn local_copy(source: &Path, target: &Path, progress: &Progress) -> FsResult<()> {
    let mut from = tokio::fs::File::open(source).await?;
    let perms = from.metadata().await?.permissions();
    let mut to = tokio::fs::File::create(target).await?;
    let mut buf = vec![0u8; CHUNK];
    let mut done = 0u64;
    loop {
        let n = from.read(&mut buf).await?;
        if n == 0 {
            break;
        }
        to.write_all(&buf[..n]).await?;
        done += n as u64;
        if !progress(done) {
            return Err(DiskError::Cancelled);
        }
    }
    to.flush().await?;
    drop(to);
    let _ = tokio::fs::set_permissions(target, perms).await;
    Ok(())
}

/// Whether the last part of `target` is a plain name.
fn plain_target(at: Endpoint, target: &str) -> bool {
    match at {
        Endpoint::Local => Path::new(target).file_name().and_then(|n| n.to_str()).is_some_and(|name| {
            is_plain_name(name) && Path::new(target).components().next_back() == Some(std::path::Component::Normal(name.as_ref()))
        }),
        _ => target.rsplit('/').next().is_some_and(is_plain_name),
    }
}

fn is_plain_name(name: &str) -> bool {
    !name.is_empty() && name != "." && name != ".." && !name.contains(['/', '\\', '\0'])
}

pub fn local_home() -> String {
    dirs::home_dir()
        .map(|home| home.to_string_lossy().into_owned())
        .unwrap_or_else(|| "/".to_owned())
}

/// Describes a local file, for files dropped in from Finder.
pub fn local_entry(path: &Path) -> Option<SftpEntryView> {
    let link = std::fs::symlink_metadata(path).ok()?;
    let is_symlink = link.file_type().is_symlink();
    let meta = if is_symlink { std::fs::metadata(path).unwrap_or(link) } else { link };
    Some(entry_view(path, &meta, is_symlink))
}

async fn local_list(path: &str) -> std::io::Result<Vec<SftpEntryView>> {
    let mut reader = tokio::fs::read_dir(path).await?;
    let mut entries = Vec::new();
    while let Some(entry) = reader.next_entry().await? {
        let link = entry.metadata().await?;
        if crate::terminal::disk::windows_hides(&link) {
            continue;
        }
        let is_symlink = link.file_type().is_symlink();
        let meta = if is_symlink {
            tokio::fs::metadata(entry.path()).await.unwrap_or(link)
        } else {
            link
        };
        entries.push(entry_view(&entry.path(), &meta, is_symlink));
    }
    entries.sort_by(|a, b| {
        b.is_dir
            .cmp(&a.is_dir)
            .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
    });
    Ok(entries)
}

fn entry_view(path: &Path, meta: &Metadata, is_symlink: bool) -> SftpEntryView {
    SftpEntryView {
        name: path
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_else(|| path.to_string_lossy().into_owned()),
        path: path.to_string_lossy().into_owned(),
        is_dir: meta.is_dir(),
        is_symlink,
        size: meta.len(),
        modified_at: meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .and_then(|d| i64::try_from(d.as_millis()).ok()),
        permissions: permissions(meta, is_symlink),
        owner: None,
    }
}

#[cfg(unix)]
fn permissions(meta: &Metadata, is_symlink: bool) -> Option<String> {
    use std::os::unix::fs::PermissionsExt;

    let mode = meta.permissions().mode();
    let kind = if is_symlink {
        'l'
    } else if meta.is_dir() {
        'd'
    } else {
        '-'
    };
    let mut text = String::with_capacity(10);
    text.push(kind);
    for shift in [6, 3, 0] {
        let bits = (mode >> shift) & 0o7;
        text.push(if bits & 0o4 != 0 { 'r' } else { '-' });
        text.push(if bits & 0o2 != 0 { 'w' } else { '-' });
        text.push(if bits & 0o1 != 0 { 'x' } else { '-' });
    }
    Some(text)
}

#[cfg(not(unix))]
fn permissions(_meta: &Metadata, _is_symlink: bool) -> Option<String> {
    None
}

#[cfg(test)]
mod tests {
    use somme_domain::new_id;

    use super::*;

    #[test]
    fn remote_parent() {
        let remote = Endpoint::Remote(new_id());
        assert_eq!(remote.parent("/home/a/"), Some("/home".into()));
        assert_eq!(remote.parent("/home"), Some("/".into()));
        assert_eq!(remote.parent("/"), None);
        assert_eq!(remote.join("/", "x"), "/x");
        assert_eq!(remote.join("/home", "x"), "/home/x");
    }

    #[test]
    fn plain_names() {
        for name in ["notes.txt", ".bashrc", "..hidden"] {
            assert!(is_plain_name(name), "{name}");
        }
        for name in ["", ".", "..", "../x", "a/b", "/etc/passwd", "a\\b", "a\0b"] {
            assert!(!is_plain_name(name), "{name:?}");
        }
    }

    async fn services(dir: &Path) -> Services {
        let (events, _) = futures::channel::mpsc::unbounded();
        Services::build_at(dir.join("data"), true, events).await.unwrap()
    }

    fn text(path: &Path) -> String {
        std::fs::read_to_string(path).unwrap()
    }

    #[tokio::test]
    async fn local_copies_tell_progress_and_stop_without_harm() {
        let dir = tempfile::tempdir().unwrap();
        let services = services(dir.path()).await;
        let source = dir.path().join("big.bin");
        std::fs::write(&source, vec![1u8; CHUNK * 3 + 10]).unwrap();
        let target = dir.path().join("copy.bin");

        let told = Arc::new(std::sync::Mutex::new(Vec::new()));
        let seen = told.clone();
        let one = FileSend { from: Endpoint::Local, source: source.to_str().unwrap(), size: 0, to: Endpoint::Local, target: target.to_str().unwrap(), fresh: true, sudo: None };
        send_file(&services, one, Arc::new(move |done| {
            seen.lock().unwrap().push(done);
            true
        }))
        .await
        .unwrap();
        assert_eq!(std::fs::read(&target).unwrap(), std::fs::read(&source).unwrap());
        assert_eq!(told.lock().unwrap().last().copied(), Some((CHUNK * 3 + 10) as u64));

        // A copy over a file that stops part way leaves the old file whole,
        // and nothing half-written beside it.
        std::fs::write(&target, "old").unwrap();
        let again = FileSend { from: Endpoint::Local, source: source.to_str().unwrap(), size: 0, to: Endpoint::Local, target: target.to_str().unwrap(), fresh: false, sudo: None };
        let stopped = send_file(&services, again, Arc::new(|done| done < CHUNK as u64 * 2)).await;
        assert_eq!(stopped, Err(DiskError::Cancelled));
        assert_eq!(text(&target), "old");
        let names: Vec<String> = std::fs::read_dir(dir.path()).unwrap().map(|e| e.unwrap().file_name().to_string_lossy().into_owned()).collect();
        assert!(!names.iter().any(|n| n.contains("somme-part")), "{names:?}");
    }

    #[tokio::test]
    async fn copies_refuse_names_that_leave_the_folder() {
        let dir = tempfile::tempdir().unwrap();
        let services = services(dir.path()).await;
        let source = dir.path().join("a.txt");
        std::fs::write(&source, "a").unwrap();
        let inside = dir.path().join("inside");
        std::fs::create_dir(&inside).unwrap();
        for target in [format!("{}/..", inside.display()), format!("{}/.", inside.display()), format!("{}/", inside.display())] {
            let send = FileSend { from: Endpoint::Local, source: source.to_str().unwrap(), size: 1, to: Endpoint::Local, target: &target, fresh: true, sudo: None };
            assert!(matches!(send_file(&services, send, Arc::new(|_| true)).await, Err(DiskError::Other(_))), "{target}");
        }
        assert!(plain_target(Endpoint::Local, &format!("{}/b.txt", inside.display())));
        let server = Endpoint::Remote(somme_domain::new_id());
        assert!(!plain_target(server, "/var/www/.."));
        assert!(!plain_target(server, "/var/www/"));
        assert!(plain_target(server, "/var/www/index.html"));
    }

    #[tokio::test]
    async fn local_changes_refuse_taken_names() {
        let dir = tempfile::tempdir().unwrap();
        let services = services(dir.path()).await;
        let at = Endpoint::Local;
        let path = |name: &str| dir.path().join(name).to_string_lossy().into_owned();

        at.create(&services, &path("new.txt"), None).await.unwrap();
        assert_eq!(text(&dir.path().join("new.txt")), "");
        std::fs::write(dir.path().join("new.txt"), "kept").unwrap();
        let again = at.create(&services, &path("new.txt"), None).await;
        assert_eq!(again, Err(DiskError::Other("new.txt is there already.".into())));
        assert_eq!(text(&dir.path().join("new.txt")), "kept");

        std::fs::write(dir.path().join("other.txt"), "other").unwrap();
        let clash = at.rename(&services, &path("new.txt"), &path("other.txt"), None).await;
        assert_eq!(clash, Err(DiskError::Other("other.txt is there already.".into())));
        assert_eq!(text(&dir.path().join("other.txt")), "other");
        at.rename(&services, &path("new.txt"), &path("moved.txt"), None).await.unwrap();
        assert_eq!(text(&dir.path().join("moved.txt")), "kept");

        // sudo is for servers only.
        assert!(!at.has_sudo(&services));
        assert!(at.mkdir(&services, &path("x"), Some(&Sudo::default())).await.is_err());
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn walks_and_sets_permissions_inside_folders() {
        use std::os::unix::fs::PermissionsExt;

        let dir = tempfile::tempdir().unwrap();
        let services = services(dir.path()).await;
        let top = dir.path().join("site");
        std::fs::create_dir_all(top.join("a/b")).unwrap();
        std::fs::write(top.join("a/one.txt"), "1").unwrap();
        std::fs::write(top.join("a/b/two.txt"), "2").unwrap();
        let entry = local_entry(&top).unwrap();

        let found = walk(&services, Endpoint::Local, &entry).await.unwrap();
        let names: Vec<&str> = found.iter().map(|e| e.name.as_str()).collect();
        assert_eq!(names, ["a", "b", "two.txt", "one.txt"], "folders before what is in them");

        Endpoint::Local.chmod(&services, &entry, 0o750, true, None).await.unwrap();
        for path in [top.clone(), top.join("a/b"), top.join("a/b/two.txt")] {
            assert_eq!(std::fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o750, "{}", path.display());
        }
        let file = local_entry(&top.join("a/one.txt")).unwrap();
        Endpoint::Local.chmod(&services, &file, 0o600, true, None).await.unwrap();
        assert_eq!(std::fs::metadata(top.join("a/one.txt")).unwrap().permissions().mode() & 0o777, 0o600);
    }
}
