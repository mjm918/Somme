use std::path::Path;
use std::sync::Arc;
use std::time::Duration;

use async_trait::async_trait;
use somme_domain::ForwardKind;
use zeroize::Zeroizing;

use crate::ports::{HostKeyVerifier, OutputSink, Prompter, ServerShell, Terminal};

#[derive(Debug, thiserror::Error)]
pub enum GatewayError {
    #[error("cancelled")]
    Cancelled,
    #[error("authentication failed for {0}")]
    AuthFailed(String),
    #[error("host key was rejected")]
    HostKeyRejected,
    /// A TLS server's certificate this computer does not trust, by its
    /// SHA-256 as hex, so the user can be asked to trust it.
    #[error("the server's certificate is not trusted (SHA-256 {0})")]
    CertificateUntrusted(String),
    #[error("connection failed: {0}")]
    Connection(String),
    #[error("session error: {0}")]
    Session(String),
    /// A shell to go on with is not there any more.
    #[error("That terminal has ended.")]
    Ended,
    #[error("file transfer error: {0}")]
    Transfer(String),
    #[error("invalid key: {0}")]
    InvalidKey(String),
    #[error("{0}")]
    Io(String),
    #[error("permission denied")]
    PermissionDenied,
    #[error("sudo needs your password")]
    SudoNeedsPassword,
    #[error("sudo did not accept the password")]
    SudoWrongPassword,
}

pub struct KeyCredential {
    pub label: String,
    pub private_key: Zeroizing<String>,
    pub passphrase: Option<Zeroizing<String>>,
}

pub struct Endpoint {
    pub title: String,
    pub host: String,
    pub port: u16,
    pub username: String,
    pub password: Option<Zeroizing<String>>,
    pub keys: Vec<KeyCredential>,
}

impl Endpoint {
    /// Names this account on this server, as `user@host:port`.
    pub fn address(&self) -> String {
        format!("{}@{}:{}", self.username, self.host, self.port)
    }
}

/// How FTP is kept private, if it is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FtpSecurity {
    None,
    /// AUTH TLS on a plain connection.
    Explicit,
    /// TLS from the first byte.
    Implicit,
}

/// Where and how to log in to an FTP server.
pub struct FtpTarget {
    pub host: String,
    pub port: u16,
    pub username: String,
    pub password: Zeroizing<String>,
    pub security: FtpSecurity,
    /// The SHA-256 of a certificate the user said to trust, as hex.
    pub pinned: Option<String>,
}

/// Opens FTP servers' files.
#[async_trait]
pub trait FtpGateway: Send + Sync {
    async fn open(&self, target: FtpTarget) -> Result<Arc<dyn RemoteFs>, GatewayError>;
}

pub struct ConnectPlan {
    pub hops: Vec<Endpoint>,
}

impl ConnectPlan {
    pub fn target(&self) -> Option<&Endpoint> {
        self.hops.last()
    }
}

#[derive(Clone)]
pub struct ConnectContext {
    pub prompter: Arc<dyn Prompter>,
    pub verifier: Arc<dyn HostKeyVerifier>,
}

#[derive(Debug, Clone)]
pub struct ForwardSpec {
    pub kind: ForwardKind,
    pub bind_address: String,
    pub bind_port: u16,
    pub target_host: Option<String>,
    pub target_port: Option<u16>,
}

#[derive(Debug, Clone)]
pub struct RemoteEntry {
    pub name: String,
    pub path: String,
    pub is_dir: bool,
    pub is_symlink: bool,
    pub size: u64,
    pub modified_at: Option<i64>,
    pub permissions: Option<String>,
    /// Who owns it, like `www-data www-data`, or the numbers when the
    /// server gives no names.
    pub owner: Option<String>,
}

/// Told how many bytes of a file have moved so far, now and then while it is
/// copied. Returning false stops the copy, which then fails with
/// [`GatewayError::Cancelled`].
pub type Progress = Arc<dyn Fn(u64) -> bool + Send + Sync>;

/// A change made as root with sudo, for files the login user may not touch.
#[derive(Debug, Clone, Copy)]
pub enum RootChange<'a> {
    /// Refuses a `to` that is there already.
    Rename { from: &'a str, to: &'a str },
    /// A folder goes with everything in it.
    Remove { path: &'a str, is_dir: bool },
    /// A new folder, owned like the folder it is in.
    Mkdir { path: &'a str },
    /// A new empty file, owned like the folder it is in. Refuses a name that is taken.
    Create { path: &'a str },
    /// A folder goes with everything in it. Refuses a `to` that is there already.
    Copy { from: &'a str, to: &'a str },
    /// `mode` like `0o755`. With `recursive`, everything inside a folder too.
    Chmod { path: &'a str, mode: u32, recursive: bool },
    /// Copies a file of this computer to `remote`. A file already there keeps
    /// its owner and mode; a new one is owned like the folder it is in.
    Upload { local: &'a Path, remote: &'a str },
}

/// How a script run with [`SshGateway::run_script`] went.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ScriptOutput {
    /// What it printed. Past the limit, the middle is cut out.
    pub stdout: Vec<u8>,
    pub stderr: Vec<u8>,
    pub exit_status: Option<u32>,
    /// The signal that stopped it, like `KILL`.
    pub exit_signal: Option<String>,
    /// It ran past its time and was stopped.
    pub timed_out: bool,
}

/// A file or folder [`RemoteFs::search`] found.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RemoteHit {
    pub path: String,
    pub is_dir: bool,
    /// For a text search: the line's number, from 1, and the line.
    pub line: Option<(u32, String)>,
}

pub type StopNotifier = Box<dyn FnOnce(Option<String>) + Send>;

#[async_trait]
pub trait RemoteFs: Send + Sync {
    async fn home(&self) -> Result<String, GatewayError>;
    async fn list(&self, path: &str) -> Result<Vec<RemoteEntry>, GatewayError>;
    async fn mkdir(&self, path: &str) -> Result<(), GatewayError>;
    async fn rename(&self, from: &str, to: &str) -> Result<(), GatewayError>;
    async fn remove(&self, path: &str, is_dir: bool) -> Result<(), GatewayError>;
    async fn download(&self, remote: &str, local: &Path) -> Result<(), GatewayError>;
    async fn upload(&self, local: &Path, remote: &str) -> Result<(), GatewayError>;
    /// [`RemoteFs::download`], telling `progress` how far it got.
    async fn download_with(&self, remote: &str, local: &Path, progress: Progress) -> Result<(), GatewayError> {
        let _ = progress;
        self.download(remote, local).await
    }
    /// [`RemoteFs::upload`], telling `progress` how far it got.
    async fn upload_with(&self, local: &Path, remote: &str, progress: Progress) -> Result<(), GatewayError> {
        let _ = progress;
        self.upload(local, remote).await
    }
    /// Sets a file's or folder's permissions, `mode` like `0o644`.
    async fn chmod(&self, path: &str, mode: u32) -> Result<(), GatewayError> {
        let _ = (path, mode);
        Err(GatewayError::Session("permissions can't be changed here".into()))
    }
    /// Whether [`RemoteFs::as_root`] can work here.
    fn has_sudo(&self) -> bool {
        false
    }
    /// Copies a file, or a folder with everything in it, on the server
    /// itself. Refuses a `to` that is there already.
    async fn copy(&self, from: &str, to: &str) -> Result<(), GatewayError> {
        let _ = (from, to);
        Err(GatewayError::Session("this server can't copy files by itself".into()))
    }
    /// Makes a change as root, with sudo. `password` is the user's sudo
    /// password, for when sudo asks for one. `progress` hears about an upload.
    async fn as_root(&self, change: RootChange<'_>, password: Option<&str>, progress: Option<Progress>) -> Result<(), GatewayError> {
        let _ = (change, password, progress);
        Err(GatewayError::Session("sudo is not available here".into()))
    }
    /// What is at `path`, following links.
    async fn stat(&self, path: &str) -> Result<RemoteEntry, GatewayError>;
    /// A file's bytes. Files over `limit` bytes are refused.
    async fn read(&self, path: &str, limit: u64) -> Result<Vec<u8>, GatewayError>;
    /// [`RemoteFs::read`], telling `progress` how far it got where that is
    /// known. It stops when `progress` says false.
    async fn read_with(&self, path: &str, limit: u64, progress: Progress) -> Result<Vec<u8>, GatewayError> {
        let _ = progress;
        self.read(path, limit).await
    }
    /// Replaces a file's contents, making the file when it is missing.
    async fn write(&self, path: &str, data: &[u8]) -> Result<(), GatewayError>;
    /// [`RemoteFs::read`] as root, with sudo. `password` is the user's sudo
    /// password, for when sudo asks for one.
    async fn read_as_root(&self, path: &str, limit: u64, password: Option<&str>) -> Result<Vec<u8>, GatewayError> {
        let _ = (path, limit, password);
        Err(GatewayError::Session("sudo is not available here".into()))
    }
    /// [`RemoteFs::write`] as root, with sudo. The file keeps its owner and mode.
    async fn write_as_root(&self, path: &str, data: &[u8], password: Option<&str>) -> Result<(), GatewayError> {
        let _ = (path, data, password);
        Err(GatewayError::Session("sudo is not available here".into()))
    }
    /// Looks under `dir` for files and folders whose names hold `query`, or
    /// with `text`, for lines in files that hold it. Hidden files and folders
    /// are skipped. Gives at most `limit` hits.
    async fn search(
        &self,
        dir: &str,
        query: &str,
        text: bool,
        ignore_case: bool,
        limit: usize,
    ) -> Result<Vec<RemoteHit>, GatewayError> {
        let _ = (dir, query, text, ignore_case, limit);
        Err(GatewayError::Session("search is not available here".into()))
    }
    async fn close(&self);
}

#[async_trait]
pub trait Tunnel: Send + Sync {
    async fn stop(&self);
}

#[async_trait]
pub trait SshGateway: Send + Sync {
    /// Starts the login shell, or goes on with one the server holds.
    async fn shell(
        &self,
        plan: ConnectPlan,
        ctx: ConnectContext,
        shell: ServerShell<'_>,
        sink: Arc<dyn OutputSink>,
    ) -> Result<Arc<dyn Terminal>, GatewayError>;

    /// Ends a shell the server holds, by the name [`Terminal::kept`] gave.
    async fn end_kept(&self, plan: ConnectPlan, ctx: ConnectContext, kept: &str) -> Result<(), GatewayError>;

    async fn sftp(
        &self,
        plan: ConnectPlan,
        ctx: ConnectContext,
    ) -> Result<Arc<dyn RemoteFs>, GatewayError>;

    async fn forward(
        &self,
        plan: ConnectPlan,
        ctx: ConnectContext,
        spec: ForwardSpec,
        on_stop: StopNotifier,
    ) -> Result<Arc<dyn Tunnel>, GatewayError>;

    /// Runs `script` with the login shell on its own connection, with no
    /// terminal and no input. It is stopped after `timeout`. Each output
    /// keeps at most `limit` bytes.
    async fn run_script(
        &self,
        plan: ConnectPlan,
        ctx: ConnectContext,
        script: &str,
        timeout: Duration,
        limit: usize,
    ) -> Result<ScriptOutput, GatewayError>;
}
