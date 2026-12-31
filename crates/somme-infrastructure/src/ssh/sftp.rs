use std::future::Future;
use std::path::Path;
use std::pin::Pin;
use std::sync::Arc;

use async_trait::async_trait;
use russh_sftp::client::SftpSession;
use russh_sftp::client::error::Error as SftpError;
use russh_sftp::client::fs::Metadata;
use russh_sftp::protocol::StatusCode;
use somme_application::ports::{GatewayError, Progress, RemoteEntry, RemoteFs, RemoteHit, RootChange};
use tokio::io::{AsyncRead, AsyncReadExt as _, AsyncWrite, AsyncWriteExt};

use crate::ssh::connect::Connection;
use crate::ssh::{connection_error, search, sudo};

fn transfer(err: impl std::fmt::Display) -> GatewayError {
    GatewayError::Transfer(err.to_string())
}

/// Like [`transfer`], but tells a refused file apart, so the user can be
/// offered sudo.
fn file_error(err: SftpError) -> GatewayError {
    match &err {
        SftpError::Status(status) if status.status_code == StatusCode::PermissionDenied => GatewayError::PermissionDenied,
        _ => transfer(err),
    }
}

// Entry names come from the server. A hostile server could send "../x" or a
// whole path, which would escape the folder once joined, so such names are dropped.
fn is_plain_name(name: &str) -> bool {
    !name.is_empty() && name != "." && name != ".." && !name.contains(['/', '\\', '\0'])
}

fn join(dir: &str, name: &str) -> String {
    if dir.ends_with('/') {
        format!("{dir}{name}")
    } else {
        format!("{dir}/{name}")
    }
}

fn entry(path: &str, meta: &Metadata) -> RemoteEntry {
    let name = path.trim_end_matches('/').rsplit('/').next().unwrap_or_default();
    RemoteEntry {
        name: name.to_owned(),
        path: path.to_owned(),
        is_dir: meta.is_dir(),
        is_symlink: meta.is_symlink(),
        size: meta.size.unwrap_or(0),
        modified_at: meta.mtime.map(|t| i64::from(t) * 1000),
        permissions: meta.permissions.map(|_| meta.permissions().to_string()),
        owner: owner(meta),
    }
}

/// Who owns a file. SFTP gives names only in newer versions of the
/// protocol, so it is mostly the numbers, as `1000 1000`.
fn owner(meta: &Metadata) -> Option<String> {
    let user = meta.user.clone().or_else(|| meta.uid.map(|uid| uid.to_string()));
    let group = meta.group.clone().or_else(|| meta.gid.map(|gid| gid.to_string()));
    match (user, group) {
        (Some(user), Some(group)) => Some(format!("{user} {group}")),
        (one, other) => one.or(other),
    }
}

/// How much is read or written at a time while a file is copied. The SFTP
/// file asks for several pieces at once, whatever this is.
const CHUNK: usize = 256 * 1024;

/// The most room made for a file before any of it came.
const MOST_AHEAD: usize = 512 * 1024 * 1024;

/// Saving more than this takes long enough for the connection to end on the
/// way, as on a phone.
const LONG_WRITE: usize = 256 * 1024;

/// Copies all of `from` into `to`, telling `progress` how far it got.
pub(crate) async fn copy_with<R, W>(from: &mut R, to: &mut W, progress: &Progress) -> Result<u64, GatewayError>
where
    R: AsyncRead + Unpin + ?Sized,
    W: AsyncWrite + Unpin + ?Sized,
{
    let mut buf = vec![0u8; CHUNK];
    let mut done = 0u64;
    loop {
        let n = from.read(&mut buf).await.map_err(transfer)?;
        if n == 0 {
            return Ok(done);
        }
        to.write_all(&buf[..n]).await.map_err(transfer)?;
        done += n as u64;
        if !progress(done) {
            return Err(GatewayError::Cancelled);
        }
    }
}

pub struct SftpFs {
    conn: Arc<Connection>,
    sftp: SftpSession,
    /// Closing ends the connection too, unless a terminal shares it.
    owns_connection: bool,
}

impl SftpFs {
    pub async fn start(conn: Connection) -> Result<Self, GatewayError> {
        Self::open(Arc::new(conn), true).await
    }

    /// File access beside a terminal, on its connection.
    pub async fn beside(conn: Arc<Connection>) -> Result<Self, GatewayError> {
        Self::open(conn, false).await
    }

    async fn open(conn: Arc<Connection>, owns_connection: bool) -> Result<Self, GatewayError> {
        let channel = conn
            .target()
            .channel_open_session()
            .await
            .map_err(connection_error)?;
        channel
            .request_subsystem(true, "sftp")
            .await
            .map_err(connection_error)?;
        let sftp = SftpSession::new(channel.into_stream()).await.map_err(transfer)?;
        Ok(Self {
            conn,
            sftp,
            owns_connection,
        })
    }

    fn remove_tree<'a>(&'a self, path: &'a str) -> Pin<Box<dyn Future<Output = Result<(), GatewayError>> + Send + 'a>> {
        Box::pin(async move {
            for entry in self.list(path).await? {
                if entry.is_dir && !entry.is_symlink {
                    self.remove_tree(&entry.path).await?;
                } else {
                    self.sftp.remove_file(entry.path).await.map_err(file_error)?;
                }
            }
            self.sftp.remove_dir(path).await.map_err(file_error)
        })
    }
}

#[async_trait]
impl RemoteFs for SftpFs {
    async fn home(&self) -> Result<String, GatewayError> {
        self.sftp.canonicalize(".").await.map_err(transfer)
    }

    async fn list(&self, path: &str) -> Result<Vec<RemoteEntry>, GatewayError> {
        let entries = self.sftp.read_dir(path).await.map_err(transfer)?;
        Ok(entries
            .filter(|e| is_plain_name(&e.file_name()))
            .map(|e| {
                let meta = e.metadata();
                let file_type = e.file_type();
                let name = e.file_name();
                RemoteEntry {
                    path: join(path, &name),
                    name,
                    is_dir: file_type.is_dir(),
                    is_symlink: file_type.is_symlink(),
                    size: meta.size.unwrap_or(0),
                    modified_at: meta.mtime.map(|t| i64::from(t) * 1000),
                    permissions: meta.permissions.map(|_| meta.permissions().to_string()),
                    owner: owner(&meta),
                }
            })
            .collect())
    }

    async fn mkdir(&self, path: &str) -> Result<(), GatewayError> {
        self.sftp.create_dir(path).await.map_err(file_error)
    }

    async fn rename(&self, from: &str, to: &str) -> Result<(), GatewayError> {
        self.sftp.rename(from, to).await.map_err(file_error)
    }

    async fn remove(&self, path: &str, is_dir: bool) -> Result<(), GatewayError> {
        if is_dir {
            self.remove_tree(path).await
        } else {
            self.sftp.remove_file(path).await.map_err(file_error)
        }
    }

    async fn download(&self, remote: &str, local: &Path) -> Result<(), GatewayError> {
        self.download_with(remote, local, Arc::new(|_| true)).await
    }

    async fn upload(&self, local: &Path, remote: &str) -> Result<(), GatewayError> {
        self.upload_with(local, remote, Arc::new(|_| true)).await
    }

    async fn download_with(&self, remote: &str, local: &Path, progress: Progress) -> Result<(), GatewayError> {
        let mut source = self.sftp.open(remote).await.map_err(file_error)?;
        let mut target = tokio::fs::File::create(local).await.map_err(transfer)?;
        copy_with(&mut source, &mut target, &progress).await?;
        let _ = source.shutdown().await;
        target.flush().await.map_err(transfer)
    }

    async fn upload_with(&self, local: &Path, remote: &str, progress: Progress) -> Result<(), GatewayError> {
        let mut source = tokio::fs::File::open(local).await.map_err(transfer)?;
        let mut target = self.sftp.create(remote).await.map_err(file_error)?;
        copy_with(&mut source, &mut target, &progress).await?;
        target.shutdown().await.map_err(transfer)
    }

    async fn chmod(&self, path: &str, mode: u32) -> Result<(), GatewayError> {
        // Only the permission bits are sent, so the server leaves the rest.
        let meta = Metadata { permissions: Some(mode & 0o7777), ..Metadata::default() };
        self.sftp.set_metadata(path, meta).await.map_err(file_error)
    }

    async fn copy(&self, from: &str, to: &str) -> Result<(), GatewayError> {
        sudo::copy(&self.conn, from, to).await
    }

    fn has_sudo(&self) -> bool {
        true
    }

    async fn as_root(&self, change: RootChange<'_>, password: Option<&str>, progress: Option<Progress>) -> Result<(), GatewayError> {
        sudo::change(&self.conn, change, password, progress).await
    }

    async fn stat(&self, path: &str) -> Result<RemoteEntry, GatewayError> {
        let meta = self.sftp.metadata(path).await.map_err(file_error)?;
        Ok(entry(path, &meta))
    }

    async fn read(&self, path: &str, limit: u64) -> Result<Vec<u8>, GatewayError> {
        self.read_with(path, limit, Arc::new(|_| true)).await
    }

    async fn read_with(&self, path: &str, limit: u64, progress: Progress) -> Result<Vec<u8>, GatewayError> {
        let too_big = || GatewayError::Transfer(format!("the file is over {} MB", limit / (1024 * 1024)));
        let size = self.sftp.metadata(path).await.map_err(file_error)?.size.unwrap_or(0);
        if size > limit {
            return Err(too_big());
        }
        let mut file = self.sftp.open(path).await.map_err(file_error)?;
        // Room for all of it at once: growing would need twice as much for a
        // moment. The size is only what the server says, so not without end.
        let mut bytes = Vec::with_capacity(usize::try_from(size + 1).unwrap_or(0).min(MOST_AHEAD));
        // The file may grow while it is read.
        let mut left = (&mut file).take(limit + 1);
        loop {
            let n = left.read_buf(&mut bytes).await.map_err(transfer)?;
            if n == 0 {
                break;
            }
            if !progress(bytes.len() as u64) {
                let _ = file.shutdown().await;
                return Err(GatewayError::Cancelled);
            }
        }
        let _ = file.shutdown().await;
        if bytes.len() as u64 > limit {
            return Err(too_big());
        }
        Ok(bytes)
    }

    async fn write(&self, path: &str, data: &[u8]) -> Result<(), GatewayError> {
        // A connection that ends half way would leave half a file. So a big
        // one goes beside it first, where the server runs commands.
        if data.len() > LONG_WRITE && sudo::write_whole(&self.conn, path, data).await? {
            return Ok(());
        }
        let mut file = self.sftp.create(path).await.map_err(file_error)?;
        file.write_all(data).await.map_err(transfer)?;
        file.shutdown().await.map_err(transfer)
    }

    async fn read_as_root(&self, path: &str, limit: u64, password: Option<&str>) -> Result<Vec<u8>, GatewayError> {
        sudo::read(&self.conn, path, limit, password).await
    }

    async fn write_as_root(&self, path: &str, data: &[u8], password: Option<&str>) -> Result<(), GatewayError> {
        sudo::write(&self.conn, path, data, password).await
    }

    async fn search(
        &self,
        dir: &str,
        query: &str,
        text: bool,
        ignore_case: bool,
        limit: usize,
    ) -> Result<Vec<RemoteHit>, GatewayError> {
        search::search(&self.conn, dir, query, text, ignore_case, limit).await
    }

    async fn close(&self) {
        let _ = self.sftp.close().await;
        if self.owns_connection {
            self.conn.disconnect().await;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::is_plain_name;

    #[test]
    fn accepts_normal_names() {
        for name in ["notes.txt", ".bashrc", "backup 12:00.tar", "..hidden"] {
            assert!(is_plain_name(name), "{name}");
        }
    }

    #[test]
    fn rejects_names_that_escape_the_folder() {
        for name in ["", ".", "..", "../x", "a/b", "/etc/passwd", "..\\x", "a\\b", "a\0b"] {
            assert!(!is_plain_name(name), "{name:?}");
        }
    }
}
