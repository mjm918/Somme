//! Trades the one-time code GitHub gives the app for the GitHub user, or for
//! a token the app keeps to show the user's pull requests and issues. Only
//! the server holds the client secret, so the app cannot do this itself.

use async_trait::async_trait;
use serde::Deserialize;

use crate::domain::{CloudError, GitHubUser};

const TOKEN_URL: &str = "https://github.com/login/oauth/access_token";
const API_BASE: &str = "https://api.github.com";

#[async_trait]
pub trait GitHub: Send + Sync {
    fn client_id(&self) -> &str;
    /// Who signed in. The token is thrown away.
    async fn user(&self, code: &str, redirect_uri: &str, code_verifier: &str) -> Result<GitHubUser, CloudError>;
    /// Who signed in, and the token, which the server does not keep.
    async fn access(&self, code: &str, redirect_uri: &str, code_verifier: &str) -> Result<GitHubAccess, CloudError>;
    /// A new token for one that gets old, and whose it is. Works once for
    /// each `refresh_token`.
    async fn renew(&self, refresh_token: &str) -> Result<GitHubAccess, CloudError>;
    /// Ends a token GitHub gave out.
    async fn revoke(&self, token: &str);
}

/// A token for the app, with who it belongs to.
pub struct GitHubAccess {
    pub user: GitHubUser,
    pub token: String,
    /// The scopes the user granted, comma separated as GitHub sends them.
    pub scope: String,
    /// Seconds until the token stops working, and what trades for the next
    /// one: GitHub sends both when the app's tokens expire.
    pub expires_in: Option<i64>,
    pub refresh_token: Option<String>,
}

pub struct GitHubApp {
    http: reqwest::Client,
    client_id: String,
    client_secret: String,
}

#[derive(Deserialize)]
struct TokenReply {
    access_token: Option<String>,
    scope: Option<String>,
    expires_in: Option<i64>,
    refresh_token: Option<String>,
    error: Option<String>,
}

fn github(err: impl std::fmt::Display) -> CloudError {
    CloudError::GitHub(err.to_string())
}

impl GitHubApp {
    pub fn new(client_id: String, client_secret: String) -> Result<Self, CloudError> {
        Ok(Self {
            http: reqwest::Client::builder().user_agent("somme-cloud").build().map_err(github)?,
            client_id,
            client_secret,
        })
    }

    /// Asks GitHub for a token, with the app's own secret added.
    async fn ask(&self, what: &[(&str, &str)]) -> Result<TokenReply, CloudError> {
        let app = [("client_id", self.client_id.as_str()), ("client_secret", self.client_secret.as_str())];
        let form: Vec<(&str, &str)> = app.iter().chain(what).copied().collect();
        self.http
            .post(TOKEN_URL)
            .header("Accept", "application/json")
            .form(&form)
            .send()
            .await
            .map_err(github)?
            .error_for_status()
            .map_err(github)?
            .json()
            .await
            .map_err(github)
    }

    /// Trades the code for a token and asks GitHub whose it is.
    async fn exchange(&self, code: &str, redirect_uri: &str, code_verifier: &str) -> Result<GitHubAccess, CloudError> {
        let what = [("code", code), ("redirect_uri", redirect_uri), ("code_verifier", code_verifier)];
        let reply = self.ask(&what).await?;
        let Some(token) = reply.access_token else {
            tracing::info!(error = reply.error.as_deref().unwrap_or("none"), "GitHub refused the code");
            return Err(CloudError::BadCredentials);
        };
        match self.owner(&token).await {
            Ok(user) => Ok(GitHubAccess {
                user,
                token,
                scope: reply.scope.unwrap_or_default(),
                expires_in: reply.expires_in,
                refresh_token: reply.refresh_token,
            }),
            Err(err) => {
                GitHub::revoke(self, &token).await;
                Err(err)
            }
        }
    }

    /// Whose token it is.
    async fn owner(&self, token: &str) -> Result<GitHubUser, CloudError> {
        let user = self
            .http
            .get(format!("{API_BASE}/user"))
            .bearer_auth(token)
            .header("Accept", "application/vnd.github+json")
            .send()
            .await
            .and_then(reqwest::Response::error_for_status)
            .map_err(github);
        user?.json().await.map_err(github)
    }
}

#[async_trait]
impl GitHub for GitHubApp {
    fn client_id(&self) -> &str {
        &self.client_id
    }

    /// Somme Cloud only needs who the user is, so the token is thrown away.
    async fn user(&self, code: &str, redirect_uri: &str, code_verifier: &str) -> Result<GitHubUser, CloudError> {
        let access = self.exchange(code, redirect_uri, code_verifier).await?;
        GitHub::revoke(self, &access.token).await;
        Ok(access.user)
    }

    async fn access(&self, code: &str, redirect_uri: &str, code_verifier: &str) -> Result<GitHubAccess, CloudError> {
        self.exchange(code, redirect_uri, code_verifier).await
    }

    async fn renew(&self, refresh_token: &str) -> Result<GitHubAccess, CloudError> {
        let what = [("grant_type", "refresh_token"), ("refresh_token", refresh_token)];
        let reply = self.ask(&what).await?;
        let Some(token) = reply.access_token else {
            let error = reply.error.unwrap_or_default();
            tracing::info!(error, "GitHub refused a new token");
            // Any other answer is trouble of the server's own: the app must
            // not throw away what it has for that.
            return Err(if error == "bad_refresh_token" { CloudError::GitHubOver } else { CloudError::GitHub(error) });
        };
        // The old token went with that. So a hiccup here must not lose the
        // new one: GitHub is asked again before giving up.
        let mut owner = self.owner(&token).await;
        for wait in [300, 1000] {
            if owner.is_ok() {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(wait)).await;
            owner = self.owner(&token).await;
        }
        match owner {
            Ok(user) => Ok(GitHubAccess {
                user,
                token,
                scope: reply.scope.unwrap_or_default(),
                expires_in: reply.expires_in,
                refresh_token: reply.refresh_token,
            }),
            Err(err) => {
                GitHub::revoke(self, &token).await;
                Err(err)
            }
        }
    }

    async fn revoke(&self, token: &str) {
        let result = self
            .http
            .delete(format!("{API_BASE}/applications/{}/token", self.client_id))
            .basic_auth(&self.client_id, Some(&self.client_secret))
            .header("Accept", "application/vnd.github+json")
            .json(&serde_json::json!({ "access_token": token }))
            .send()
            .await;
        if let Err(err) = result.and_then(reqwest::Response::error_for_status) {
            tracing::warn!(%err, "could not revoke the GitHub token");
        }
    }
}
