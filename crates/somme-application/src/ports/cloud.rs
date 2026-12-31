use async_trait::async_trait;
use zeroize::Zeroizing;

use crate::ports::GatewayError;

/// The GitHub user behind a Somme Cloud account.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CloudProfile {
    pub login: String,
    pub name: Option<String>,
    pub avatar_url: Option<String>,
}

#[derive(Clone)]
pub struct CloudSession {
    pub token: Zeroizing<String>,
    pub profile: CloudProfile,
}

#[derive(Clone)]
pub struct SyncCredentials {
    pub url: String,
    pub token: Zeroizing<String>,
    pub expires_at: i64,
}

/// A GitHub token for the signed-in user's repositories, kept on this
/// computer only.
pub struct GitHubAccess {
    pub token: Zeroizing<String>,
    /// The scopes the user granted, comma separated.
    pub scope: String,
    /// Seconds until the token stops working. None when it never does.
    pub expires_in: Option<i64>,
    /// Trades for a new token, once.
    pub refresh: Option<Zeroizing<String>>,
}

/// What a phone is told about.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum About {
    /// Something waits for the user's yes.
    Ask,
    /// A run of an automation failed.
    Failed,
    /// A long command is done.
    Ended,
}

/// What this computer says for the user's phones. It goes through Somme's
/// server, so it holds nothing of what runs.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CloudAlert {
    pub about: About,
    /// This computer's name, and what the user's devices know it by.
    pub name: String,
    pub on: String,
    /// How long a command ran.
    pub seconds: u32,
}

/// Where this phone gets alerts, and which it wants.
#[derive(Clone, PartialEq, Eq)]
pub struct PhoneAlerts {
    /// The phone maker's name for Somme on this phone.
    pub token: String,
    /// Somme came from Xcode and not from the store.
    pub trial: bool,
    pub asks: bool,
    pub fails: bool,
    /// Commands that ran at least this many seconds. None is no command.
    pub ends_after: Option<u32>,
}

#[derive(Debug, thiserror::Error)]
pub enum CloudError {
    #[error("{0}")]
    Rejected(String),
    #[error("session expired, sign in again")]
    SessionExpired,
    /// GitHub gives no new token for the old one.
    #[error("GitHub no longer accepts Somme's access. Connect again.")]
    GitHubOver,
    #[error("cannot reach Somme Cloud: {0}")]
    Unreachable(String),
}

impl From<CloudError> for GatewayError {
    fn from(err: CloudError) -> Self {
        Self::Connection(err.to_string())
    }
}

#[async_trait]
pub trait CloudAccounts: Send + Sync {
    /// Opens GitHub in the browser and waits for the user to sign in there.
    async fn sign_in_with_github(&self) -> Result<CloudSession, CloudError>;
    async fn logout(&self, session: &CloudSession) -> Result<(), CloudError>;
    async fn credentials(&self, session: &CloudSession) -> Result<SyncCredentials, CloudError>;
    /// Downloads a profile picture.
    async fn avatar(&self, url: &str) -> Result<Vec<u8>, CloudError>;
    /// Opens GitHub in the browser to let Somme read and act on the user's
    /// repositories, and waits for the token.
    async fn github_access(&self, session: &CloudSession) -> Result<GitHubAccess, CloudError>;
    /// Trades `refresh` for a new token, once the old one is old.
    async fn renew_github_access(&self, session: &CloudSession, refresh: &str) -> Result<GitHubAccess, CloudError>;
    /// The github.com page where the user picks which organizations Somme
    /// may see, after the first grant.
    async fn github_access_page(&self) -> Result<String, CloudError>;
    /// Tells the account's phones. Gives how many were told.
    async fn alert(&self, session: &CloudSession, alert: &CloudAlert) -> Result<usize, CloudError>;
    /// Has this phone get alerts, or changes which.
    async fn keep_phone(&self, session: &CloudSession, phone: &PhoneAlerts) -> Result<(), CloudError>;
    async fn forget_phone(&self, session: &CloudSession, token: &str) -> Result<(), CloudError>;
}

/// Keeps one secret, like the GitHub token, in the system keychain.
pub trait SecretStore: Send + Sync {
    /// None when there is none. A keychain that is locked or says no is an
    /// error, which is not the same.
    fn load(&self) -> Result<Option<Zeroizing<String>>, GatewayError>;
    fn save(&self, secret: &str) -> Result<(), GatewayError>;
    fn clear(&self) -> Result<(), GatewayError>;
}

pub trait SessionStore: Send + Sync {
    fn load(&self) -> Option<CloudSession>;
    /// Who is signed in. Unlike `load`, this may answer without the secret store.
    fn profile(&self) -> Option<CloudProfile> {
        self.load().map(|session| session.profile)
    }
    fn save(&self, session: &CloudSession) -> Result<(), GatewayError>;
    fn clear(&self) -> Result<(), GatewayError>;
}
