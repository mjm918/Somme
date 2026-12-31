use serde::{Deserialize, Serialize};
use uuid::Uuid;

/// A Somme Cloud account. Each one is a GitHub user with their own Turso database.
#[derive(Debug, Clone)]
pub struct Account {
    pub id: Uuid,
    pub github_id: i64,
    pub login: String,
    pub name: Option<String>,
    pub avatar_url: Option<String>,
    pub database_name: String,
    pub database_host: Option<String>,
    pub created_at: i64,
}

impl Account {
    pub fn database_name_for(id: Uuid) -> String {
        format!("somme-{}", &id.simple().to_string()[..24])
    }
}

/// The GitHub user who just signed in.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct GitHubUser {
    pub id: i64,
    pub login: String,
    pub name: Option<String>,
    pub avatar_url: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionView {
    pub token: String,
    pub login: String,
    pub name: Option<String>,
    pub avatar_url: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SyncCredentials {
    pub url: String,
    pub token: String,
    pub expires_at: i64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GitHubConfig {
    pub client_id: String,
}

/// A GitHub token for the app to keep. The server does not store it, and
/// it has no `Debug`, so it cannot end up in a log.
#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GitHubToken {
    pub token: String,
    /// The scopes the user granted, comma separated.
    pub scope: String,
    /// Seconds until the token stops working. None when it never does.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub expires_in: Option<i64>,
    /// Trades for a new token, once.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub refresh_token: Option<String>,
}

/// What the app sends for a new GitHub token when its own gets old. No
/// `Debug`, like the token.
#[derive(Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GitHubRenewal {
    pub refresh_token: String,
}

/// What the app gets back from GitHub after the user signs in in the browser.
#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GitHubSignIn {
    pub code: String,
    pub redirect_uri: String,
    pub code_verifier: String,
}

/// What an alert is about.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum About {
    /// Something waits for the user's yes.
    Ask,
    /// A run of an automation failed.
    Failed,
    /// A long command is done.
    Ended,
}

/// What a computer says for its user's phones. It is passed on and not kept.
#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Alert {
    pub about: About,
    /// What the user calls the computer.
    pub name: String,
    /// What the user's devices know it by.
    pub on: String,
    /// How long a command ran.
    #[serde(default)]
    pub seconds: u32,
}

impl Alert {
    /// It ends up on a lock screen, so there is no room for tricks in it.
    pub fn check(mut self) -> Result<Self, CloudError> {
        self.name = self.name.chars().filter(|c| !c.is_control()).take(40).collect::<String>().trim().to_owned();
        let id = |c: char| c.is_ascii_alphanumeric() || c == '-' || c == '_';
        if self.name.is_empty() || self.on.is_empty() || self.on.len() > 128 || !self.on.chars().all(id) {
            return Err(CloudError::Invalid("That is not an alert.".into()));
        }
        Ok(self)
    }
}

/// A phone that wants alerts, and which ones.
#[derive(Clone, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Phone {
    /// Apple's name for Somme on that phone.
    pub token: String,
    /// From Xcode, and not from the store.
    #[serde(default)]
    pub trial: bool,
    pub asks: bool,
    pub fails: bool,
    /// Commands that ran at least this many seconds. None is no command.
    pub ends_after: Option<u32>,
}

impl Phone {
    pub fn check(&self) -> Result<(), CloudError> {
        check_phone_token(&self.token)
    }

    pub fn wants(&self, alert: &Alert) -> bool {
        match alert.about {
            About::Ask => self.asks,
            About::Failed => self.fails,
            About::Ended => self.ends_after.is_some_and(|least| alert.seconds >= least),
        }
    }
}

/// It becomes part of an address, so it is letters and digits only.
pub fn check_phone_token(token: &str) -> Result<(), CloudError> {
    if token.is_empty() || token.len() > 200 || !token.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(CloudError::Invalid("That is not a phone.".into()));
    }
    Ok(())
}

/// A phone that wants no more alerts.
#[derive(Clone, Deserialize)]
pub struct PhoneToken {
    pub token: String,
}

/// How many phones were told.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct Told {
    pub phones: usize,
}

#[derive(Debug, thiserror::Error)]
pub enum CloudError {
    #[error("{0}")]
    Invalid(String),
    #[error("GitHub sign-in failed, try again")]
    BadCredentials,
    #[error("session expired, sign in again")]
    Unauthorized,
    /// GitHub gives no new token for this one any more.
    #[error("GitHub wants you to connect again")]
    GitHubOver,
    #[error("storage error: {0}")]
    Storage(String),
    #[error("database provisioning failed: {0}")]
    Provisioning(String),
    #[error("GitHub error: {0}")]
    GitHub(String),
    #[error("alert error: {0}")]
    Push(String),
    #[error("Somme's server can't send alerts yet.")]
    NoAlerts,
    #[error("That is a lot of alerts. The next ones can go in a while.")]
    TooMany,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn database_names_are_valid_turso_names() {
        let name = Account::database_name_for(Uuid::now_v7());
        assert!(name.len() <= 32);
        assert!(name.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-'));
    }
}
