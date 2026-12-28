use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::Arc;

use async_trait::async_trait;

use crate::ports::{GatewayError, RemoteFs};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TermSize {
    pub cols: u16,
    pub rows: u16,
}

pub trait OutputSink: Send + Sync {
    fn data(&self, bytes: &[u8]);
    fn closed(&self, reason: Option<String>);
}

#[async_trait]
pub trait Terminal: Send + Sync {
    async fn write(&self, data: &[u8]) -> Result<(), GatewayError>;
    async fn resize(&self, size: TermSize) -> Result<(), GatewayError>;
    async fn close(&self);

    /// The folder the shell is in now. Only local terminals know it.
    fn cwd(&self) -> Option<PathBuf> {
        None
    }

    /// Whether the shell loads Somme's hooks, so marks will come.
    fn has_hooks(&self) -> bool {
        false
    }

    /// Files on the server an SSH shell runs on, over the same connection.
    /// None for local shells, or when the server offers no file access.
    async fn files(&self) -> Option<Arc<dyn RemoteFs>> {
        None
    }
}

/// How to start a local shell.
#[derive(Debug, Clone, Copy, Default)]
pub struct ShellOptions<'a> {
    /// The folder to start in. Unset or gone means the home folder.
    pub dir: Option<&'a Path>,
    /// Load Somme's shell hooks, which mark where each prompt and command
    /// starts. Each mark carries this secret, so program output cannot fake one.
    pub marks: Option<&'a str>,
    /// Start the shell with administrator rights. The system asks for them
    /// itself: `sudo` for the password in the terminal, Windows with its own
    /// question. Somme never sees or keeps the password.
    pub admin: bool,
}

/// Shells on the user's other computers, signed in to the same account.
#[async_trait]
pub trait DeviceGateway: Send + Sync {
    /// Opens a shell on the computer with this id. `marks` is the secret for
    /// Somme's shell hooks there.
    async fn shell(
        &self,
        device: &str,
        size: TermSize,
        marks: Option<&str>,
        sink: Arc<dyn OutputSink>,
    ) -> Result<Arc<dyn Terminal>, GatewayError>;

    /// Joins a terminal already open on that computer, by its number there.
    /// `marks` is the secret in the marks that come with its screen.
    async fn join(
        &self,
        device: &str,
        tab: u64,
        size: TermSize,
        marks: &str,
        sink: Arc<dyn OutputSink>,
    ) -> Result<Arc<dyn Terminal>, GatewayError>;
}

/// A shell that is still being started.
pub type StartingShell<'a> = Pin<Box<dyn Future<Output = Result<Arc<dyn Terminal>, GatewayError>> + Send + 'a>>;

pub trait PtyGateway: Send + Sync {
    /// Starts the user's shell.
    fn spawn(
        &self,
        size: TermSize,
        options: ShellOptions<'_>,
        sink: Arc<dyn OutputSink>,
    ) -> Result<Arc<dyn Terminal>, GatewayError>;

    /// Starts the user's shell with administrator rights. Where the shell
    /// asks for them itself in the terminal, this is `spawn` with
    /// `options.admin`. Where the system asks first (Windows), it waits for
    /// the user's answer.
    fn spawn_admin<'a>(&'a self, size: TermSize, options: ShellOptions<'a>, sink: Arc<dyn OutputSink>) -> StartingShell<'a> {
        let options = ShellOptions { admin: true, ..options };
        Box::pin(std::future::ready(self.spawn(size, options, sink)))
    }
}
