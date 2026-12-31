use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::Arc;
use std::time::Duration;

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
    /// The way to the shell is gone, and the shell itself goes on: see
    /// [`Keep`]. Nothing comes after this.
    fn lost(&self, reason: String) {
        self.closed(Some(reason));
    }
    /// What happened in a kept shell before Somme came back to it, in order.
    /// Only [`PtyGateway::resume`] sends it.
    fn replay(&self, _piece: Replay) {}
}

/// The past of a shell that went on without Somme.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Replay {
    /// Comes first. `marks` is the secret its hooks were started with, and
    /// `memo` what Somme last gave to [`Terminal::keep_memo`]. With `goes_on`,
    /// only what came after what Somme has already follows.
    Begin { marks: Option<String>, hooks: bool, memo: Option<String>, goes_on: bool },
    /// The screen Somme wrote down with [`Terminal::keep_screen`], this long ago.
    Screen { age: Duration, size: TermSize, bytes: Vec<u8> },
    /// Output printed this long ago.
    Output { age: Duration, bytes: Vec<u8> },
    /// From here on the shell had this size.
    Size(TermSize),
    /// That was all: `at` bytes in the shell's whole life. With a `gap`, there
    /// was too much output, and the oldest of it is not there.
    Live { gap: bool, at: u64 },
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

    /// The shell's process on this computer.
    fn shell_pid(&self) -> Option<u32> {
        None
    }

    /// The name of a shell that goes on when Somme ends, for
    /// [`PtyGateway::resume`]. None for one that ends with it.
    fn kept(&self) -> Option<&str> {
        None
    }

    /// Hands over a kept shell's screen, written down as output, as it was
    /// after `at` bytes. What was printed before need not be kept then.
    fn keep_screen(&self, _at: u64, _size: TermSize, _screen: &[u8]) {}

    /// Something of Somme's own to keep with the shell. It stays in memory.
    fn keep_memo(&self, _memo: &str) {}

    /// Finds out whether the way to the shell still works, as after the phone
    /// slept. One that doesn't ends, and the sink hears of it.
    async fn check(&self) {}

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

/// How to start a shell on a server.
#[derive(Clone, Copy)]
pub struct ServerShell<'a> {
    pub size: TermSize,
    /// The secret for Somme's shell hooks, loaded when the server's shell can
    /// take them.
    pub marks: Option<&'a str>,
    /// Root's shell: the server's `sudo` asks for the password in the terminal.
    pub root: bool,
    pub keep: Keep<'a>,
}

/// What becomes of a shell on a server when the connection ends.
#[derive(Clone, Copy)]
pub enum Keep<'a> {
    /// It ends too.
    No,
    /// The server holds on to it, if it can and the user said yes.
    Yes(&'a dyn KeepBook),
    /// Go on with one a server holds, by the name [`Terminal::kept`] gave.
    /// Somme has its screen as it was after `from` bytes, or none of it.
    Resume { kept: &'a str, from: Option<u64> },
}

/// Which servers may hold on to shells, as the user said. A server is asked
/// about once, by its address.
pub trait KeepBook: Send + Sync {
    /// None: the user was not asked yet.
    fn said(&self, server: &str) -> Option<bool>;
    fn say(&self, server: &str, keeps: bool);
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

    /// Shells that go on from an earlier run of Somme, with none showing them.
    fn waiting(&self) -> Vec<String> {
        Vec::new()
    }

    /// Goes on with one of them: `sink` gets its past first.
    fn resume(&self, _kept: &str, _sink: Arc<dyn OutputSink>) -> Result<Arc<dyn Terminal>, GatewayError> {
        Err(GatewayError::Session("Terminals are not kept on this system.".into()))
    }

    /// Ends every kept shell, shown or not.
    fn end_all(&self) {}
}
