use std::collections::HashMap;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{SystemTime, UNIX_EPOCH};

use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use rand::Rng;
use sha2::{Digest, Sha256};
use uuid::Uuid;

use crate::domain::{Account, Alert, CloudError, GitHubConfig, GitHubRenewal, GitHubSignIn, GitHubToken, Phone, SessionView, SyncCredentials, Told, check_phone_token};
use crate::github::{GitHub, GitHubAccess};
use crate::platform::Provisioner;
use crate::push::{Pusher, Sent};
use crate::store::AccountStore;

const SESSION_TTL_MS: i64 = 90 * 24 * 60 * 60 * 1000;
const DAY_MS: i64 = 24 * 60 * 60 * 1000;
const TOKEN_SAFETY_MS: i64 = 60 * 60 * 1000;
/// A computer gone wild must not make a phone ring all day.
const MOST_ALERTS: u32 = 60;
const HOUR_MS: i64 = 60 * 60 * 1000;

fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| i64::try_from(d.as_millis()).unwrap_or(i64::MAX))
        .unwrap_or_default()
}

fn hash_token(token: &str) -> String {
    URL_SAFE_NO_PAD.encode(Sha256::digest(token.as_bytes()))
}

fn new_token() -> String {
    let mut bytes = [0u8; 32];
    rand::rng().fill_bytes(&mut bytes);
    URL_SAFE_NO_PAD.encode(bytes)
}

pub struct AccountService {
    store: AccountStore,
    provisioner: Arc<dyn Provisioner>,
    github: Arc<dyn GitHub>,
    token_ttl_days: u32,
    /// None when this server has no key for alerts.
    pusher: Option<Arc<dyn Pusher>>,
    /// When each account's hour of alerts began, and how many went in it.
    alerts: Mutex<HashMap<Uuid, (i64, u32)>>,
}

fn check(request: &GitHubSignIn) -> Result<(), CloudError> {
    if request.code.is_empty() || request.code_verifier.is_empty() || !is_loopback_callback(&request.redirect_uri) {
        return Err(CloudError::Invalid("bad sign-in request".into()));
    }
    Ok(())
}

/// The app listens on the loopback address, at a port of its choosing.
fn is_loopback_callback(uri: &str) -> bool {
    uri.strip_prefix("http://127.0.0.1:")
        .and_then(|rest| rest.strip_suffix("/callback"))
        .is_some_and(|port| port.parse::<u16>().is_ok_and(|port| port != 0))
}

impl AccountService {
    pub fn new(
        store: AccountStore,
        provisioner: Arc<dyn Provisioner>,
        github: Arc<dyn GitHub>,
        token_ttl_days: u32,
        pusher: Option<Arc<dyn Pusher>>,
    ) -> Self {
        Self {
            store,
            provisioner,
            github,
            token_ttl_days,
            pusher,
            alerts: Mutex::default(),
        }
    }

    pub fn github_config(&self) -> GitHubConfig {
        GitHubConfig {
            client_id: self.github.client_id().to_owned(),
        }
    }

    pub async fn sign_in_with_github(&self, request: &GitHubSignIn) -> Result<SessionView, CloudError> {
        check(request)?;
        let user = self
            .github
            .user(&request.code, &request.redirect_uri, &request.code_verifier)
            .await?;
        let account = self.store.sign_in(&user, now()).await?;
        self.open_session(&account).await
    }

    /// Trades a code the signed-in user approved in the browser for a GitHub
    /// token the app keeps, to show their pull requests and issues. It must
    /// be the same GitHub user, so a code from someone else is refused.
    pub async fn github_token(&self, session: &str, request: &GitHubSignIn) -> Result<GitHubToken, CloudError> {
        let account = self.authenticate(session).await?;
        check(request)?;
        let access = self
            .github
            .access(&request.code, &request.redirect_uri, &request.code_verifier)
            .await?;
        self.hand_out(&account, access).await
    }

    /// A new GitHub token for the app's old one, which works for some hours
    /// only. It too must be the signed-in user's: someone else's can't be
    /// made to live longer here.
    pub async fn renew_github_token(&self, session: &str, request: &GitHubRenewal) -> Result<GitHubToken, CloudError> {
        let account = self.authenticate(session).await?;
        if request.refresh_token.is_empty() || request.refresh_token.len() > 512 {
            return Err(CloudError::Invalid("That is not a GitHub token.".into()));
        }
        let access = self.github.renew(&request.refresh_token).await?;
        self.hand_out(&account, access).await
    }

    async fn hand_out(&self, account: &Account, access: GitHubAccess) -> Result<GitHubToken, CloudError> {
        if access.user.id != account.github_id {
            self.github.revoke(&access.token).await;
            return Err(CloudError::Invalid(format!(
                "That is GitHub user {}, but Somme is signed in as {}.",
                access.user.login, account.login
            )));
        }
        Ok(GitHubToken {
            token: access.token,
            scope: access.scope,
            expires_in: access.expires_in,
            refresh_token: access.refresh_token,
        })
    }

    pub async fn logout(&self, token: &str) -> Result<(), CloudError> {
        self.store.delete_session(&hash_token(token)).await
    }

    pub async fn credentials(&self, token: &str) -> Result<SyncCredentials, CloudError> {
        let account = self.authenticate(token).await?;
        let host = match account.database_host {
            Some(host) => host,
            None => {
                let host = self.provisioner.ensure_database(&account.database_name).await?;
                self.store.set_database_host(account.id, &host).await?;
                host
            }
        };
        let token = self
            .provisioner
            .mint_token(&account.database_name, self.token_ttl_days)
            .await?;
        Ok(SyncCredentials {
            url: format!("libsql://{host}"),
            token,
            expires_at: now() + i64::from(self.token_ttl_days) * DAY_MS - TOKEN_SAFETY_MS,
        })
    }

    /// Keeps where the phone that is signed in with `session` gets alerts,
    /// and which it wants.
    pub async fn keep_phone(&self, session: &str, phone: &Phone) -> Result<(), CloudError> {
        self.authenticate(session).await?;
        phone.check()?;
        if self.pusher.is_none() {
            return Err(CloudError::NoAlerts);
        }
        self.store.keep_phone(&hash_token(session), phone, now()).await
    }

    pub async fn forget_phone(&self, session: &str, token: &str) -> Result<(), CloudError> {
        self.authenticate(session).await?;
        check_phone_token(token)?;
        self.store.forget_phone(token).await
    }

    /// Tells the account's phones that something happened on a computer.
    pub async fn alert(&self, session: &str, alert: Alert) -> Result<Told, CloudError> {
        let account = self.authenticate(session).await?;
        let alert = alert.check()?;
        let pusher = self.pusher.as_ref().ok_or(CloudError::NoAlerts)?;
        let now = now();
        let mut phones = self.store.phones(account.id, now).await?;
        phones.retain(|phone| phone.wants(&alert));
        if phones.is_empty() {
            return Ok(Told { phones: 0 });
        }
        self.count(account.id, now)?;
        let mut told = Told { phones: 0 };
        for phone in &phones {
            match pusher.push(phone, &alert, now / 1000).await {
                Ok(Sent::Yes) => told.phones += 1,
                Ok(Sent::Gone) => self.store.forget_phone(&phone.token).await?,
                // The other phones are still told.
                Err(err) => tracing::error!(error = %err, "alert failed"),
            }
        }
        Ok(told)
    }

    fn count(&self, account: Uuid, now: i64) -> Result<(), CloudError> {
        let mut alerts = self.alerts.lock().unwrap_or_else(PoisonError::into_inner);
        alerts.retain(|_, (since, _)| now - *since < HOUR_MS);
        let (_, sent) = alerts.entry(account).or_insert((now, 0));
        if *sent >= MOST_ALERTS {
            return Err(CloudError::TooMany);
        }
        *sent += 1;
        Ok(())
    }

    async fn authenticate(&self, token: &str) -> Result<Account, CloudError> {
        let hashed = hash_token(token);
        let (account_id, expires_at) = self
            .store
            .find_session(&hashed)
            .await?
            .ok_or(CloudError::Unauthorized)?;
        if expires_at <= now() {
            self.store.delete_session(&hashed).await?;
            return Err(CloudError::Unauthorized);
        }
        self.store
            .find_by_id(account_id)
            .await?
            .ok_or(CloudError::Unauthorized)
    }

    async fn open_session(&self, account: &Account) -> Result<SessionView, CloudError> {
        let token = new_token();
        let stamp = now();
        self.store
            .insert_session(&hash_token(&token), account.id, stamp + SESSION_TTL_MS, stamp)
            .await?;
        Ok(SessionView {
            token,
            login: account.login.clone(),
            name: account.name.clone(),
            avatar_url: account.avatar_url.clone(),
        })
    }
}

#[cfg(test)]
pub mod tests {
    use std::sync::Mutex;

    use async_trait::async_trait;

    use super::*;
    use crate::domain::{About, GitHubUser};

    #[derive(Default)]
    pub struct FakeProvisioner {
        pub created: Mutex<Vec<String>>,
    }

    #[async_trait]
    impl Provisioner for FakeProvisioner {
        async fn ensure_database(&self, name: &str) -> Result<String, CloudError> {
            self.created.lock().unwrap().push(name.to_owned());
            Ok(format!("{name}-org.turso.io"))
        }

        async fn mint_token(&self, name: &str, _ttl_days: u32) -> Result<String, CloudError> {
            Ok(format!("jwt-for-{name}"))
        }
    }

    #[derive(Default)]
    pub struct FakeGitHub {
        pub revoked: Mutex<Vec<String>>,
    }

    #[async_trait]
    impl GitHub for FakeGitHub {
        fn client_id(&self) -> &str {
            "fake-client"
        }

        /// Code `user-N` signs in GitHub user N. Any other code is refused.
        async fn user(&self, code: &str, _: &str, _: &str) -> Result<GitHubUser, CloudError> {
            let id = code.strip_prefix("user-").and_then(|id| id.parse().ok()).ok_or(CloudError::BadCredentials)?;
            Ok(GitHubUser {
                id,
                login: format!("user{id}"),
                name: None,
                avatar_url: Some(format!("https://avatars.githubusercontent.com/u/{id}")),
            })
        }

        async fn access(&self, code: &str, redirect_uri: &str, verifier: &str) -> Result<GitHubAccess, CloudError> {
            let user = self.user(code, redirect_uri, verifier).await?;
            Ok(GitHubAccess {
                token: format!("gho_for_{}", user.login),
                refresh_token: Some(format!("ghr_for_{}", user.id)),
                expires_in: Some(28_800),
                user,
                scope: "repo".into(),
            })
        }

        /// `ghr_for_N` is GitHub user N's. Any other is over.
        async fn renew(&self, refresh_token: &str) -> Result<GitHubAccess, CloudError> {
            let id = refresh_token.strip_prefix("ghr_for_").ok_or(CloudError::GitHubOver)?;
            let mut access = self.access(&format!("user-{id}"), "", "").await?;
            access.token = format!("gho_again_for_{}", access.user.login);
            Ok(access)
        }

        async fn revoke(&self, token: &str) {
            self.revoked.lock().unwrap().push(token.to_owned());
        }
    }

    /// Keeps what it is to push. `aa…` has deleted the app.
    #[derive(Default)]
    pub struct FakePusher {
        pub sent: Mutex<Vec<(String, Alert)>>,
    }

    #[async_trait]
    impl Pusher for FakePusher {
        async fn push(&self, phone: &Phone, alert: &Alert, _: i64) -> Result<Sent, CloudError> {
            if phone.token.starts_with("aa") {
                return Ok(Sent::Gone);
            }
            if phone.token.starts_with("bb") {
                return Err(CloudError::Push("out of order".into()));
            }
            self.sent.lock().unwrap().push((phone.token.clone(), alert.clone()));
            Ok(Sent::Yes)
        }
    }

    pub fn sign_in(code: &str) -> GitHubSignIn {
        GitHubSignIn {
            code: code.into(),
            redirect_uri: "http://127.0.0.1:50123/callback".into(),
            code_verifier: "verifier".into(),
        }
    }

    pub async fn service() -> (tempfile::TempDir, AccountService, Arc<FakeProvisioner>) {
        let (dir, svc, fake, _) = service_with_github().await;
        (dir, svc, fake)
    }

    pub async fn service_with_github() -> (tempfile::TempDir, AccountService, Arc<FakeProvisioner>, Arc<FakeGitHub>) {
        let dir = tempfile::tempdir().unwrap();
        let store = AccountStore::open(dir.path()).await.unwrap();
        let fake = Arc::new(FakeProvisioner::default());
        let github = Arc::new(FakeGitHub::default());
        (dir, AccountService::new(store, fake.clone(), github.clone(), 7, None), fake, github)
    }

    pub async fn service_with_alerts() -> (tempfile::TempDir, AccountService, Arc<FakePusher>) {
        let (dir, mut svc, _) = service().await;
        let pusher = Arc::new(FakePusher::default());
        svc.pusher = Some(pusher.clone());
        (dir, svc, pusher)
    }

    fn phone(token: &str) -> Phone {
        Phone { token: token.into(), trial: false, asks: true, fails: true, ends_after: Some(60) }
    }

    fn happened(about: About, seconds: u32) -> Alert {
        Alert { about, name: "MacBook Pro".into(), on: "device-1".into(), seconds }
    }

    #[tokio::test]
    async fn alerts_reach_the_phones_of_the_same_account_that_want_them() {
        let (_dir, svc, pusher) = service_with_alerts().await;
        let session = async |user: &str| svc.sign_in_with_github(&sign_in(user)).await.unwrap().token;
        let (mac, mine, second, other) = (session("user-1").await, session("user-1").await, session("user-1").await, session("user-2").await);
        assert_eq!(svc.alert(&mac, happened(About::Ask, 0)).await.unwrap().phones, 0);
        svc.keep_phone(&mine, &phone("01")).await.unwrap();
        svc.keep_phone(&second, &Phone { asks: false, ends_after: Some(300), ..phone("02") }).await.unwrap();
        svc.keep_phone(&other, &phone("03")).await.unwrap();
        let to = |about, seconds| {
            let (svc, mac, pusher) = (&svc, &mac, &pusher);
            async move {
                pusher.sent.lock().unwrap().clear();
                let told = svc.alert(mac, happened(about, seconds)).await.unwrap().phones;
                let mut sent: Vec<String> = pusher.sent.lock().unwrap().iter().map(|(token, _)| token.clone()).collect();
                assert_eq!(told, sent.len());
                sent.sort();
                sent
            }
        };
        assert_eq!(to(About::Ask, 0).await, ["01"]);
        assert_eq!(to(About::Failed, 0).await, ["01", "02"]);
        assert_eq!(to(About::Ended, 90).await, ["01"]);
        assert_eq!(to(About::Ended, 300).await, ["01", "02"]);
        assert!(to(About::Ended, 59).await.is_empty());

        // Another choice on the same phone takes the place of the first, and
        // so does another name for it from Apple.
        svc.keep_phone(&mine, &Phone { fails: false, ..phone("04") }).await.unwrap();
        assert_eq!(to(About::Failed, 0).await, ["02"]);
        assert_eq!(to(About::Ask, 0).await, ["04"]);
        // The phone signs in to another account: the first one lets it go.
        svc.keep_phone(&other, &phone("04")).await.unwrap();
        assert!(to(About::Ask, 0).await.is_empty());
        // Signed out, or told not to.
        svc.logout(&second).await.unwrap();
        assert!(to(About::Failed, 0).await.is_empty());
        svc.keep_phone(&mine, &phone("05")).await.unwrap();
        assert_eq!(to(About::Ask, 0).await, ["05"]);
        svc.forget_phone(&mine, "05").await.unwrap();
        assert!(to(About::Ask, 0).await.is_empty());
        assert!(matches!(svc.alert("bogus", happened(About::Ask, 0)).await, Err(CloudError::Unauthorized)));
        assert!(matches!(svc.keep_phone("bogus", &phone("06")).await, Err(CloudError::Unauthorized)));
    }

    #[tokio::test]
    async fn a_phone_that_is_gone_is_forgotten_and_trouble_is_not_the_end() {
        let (_dir, svc, pusher) = service_with_alerts().await;
        let session = async || svc.sign_in_with_github(&sign_in("user-1")).await.unwrap().token;
        let mac = session().await;
        for token in ["aa01", "bb01", "01"] {
            svc.keep_phone(&session().await, &phone(token)).await.unwrap();
        }
        assert_eq!(svc.alert(&mac, happened(About::Ask, 0)).await.unwrap().phones, 1);
        let left = svc.store.phones(svc.authenticate(&mac).await.unwrap().id, now()).await.unwrap();
        let mut left: Vec<_> = left.into_iter().map(|phone| phone.token).collect();
        left.sort();
        assert_eq!(left, ["01", "bb01"]);
        // A phone does not ring all day.
        for _ in 1..MOST_ALERTS {
            svc.alert(&mac, happened(About::Ask, 0)).await.unwrap();
        }
        assert!(matches!(svc.alert(&mac, happened(About::Ask, 0)).await, Err(CloudError::TooMany)));
        assert_eq!(pusher.sent.lock().unwrap().len(), MOST_ALERTS as usize);
    }

    #[tokio::test]
    async fn odd_phones_and_alerts_are_refused() {
        let (_dir, svc, pusher) = service_with_alerts().await;
        let session = svc.sign_in_with_github(&sign_in("user-1")).await.unwrap().token;
        for token in ["", "../../v1", "01?x", &"0".repeat(201)] {
            assert!(matches!(svc.keep_phone(&session, &phone(token)).await, Err(CloudError::Invalid(_))), "{token}");
        }
        svc.keep_phone(&session, &phone("01")).await.unwrap();
        for (name, on) in [("", "device"), ("\n", "device"), ("Mac", ""), ("Mac", "a b")] {
            let odd = Alert { name: name.into(), on: on.into(), ..happened(About::Ask, 0) };
            assert!(matches!(svc.alert(&session, odd).await, Err(CloudError::Invalid(_))));
        }
        let long = Alert { name: format!("Mac\n{}", "x".repeat(100)), ..happened(About::Ask, 0) };
        svc.alert(&session, long).await.unwrap();
        assert_eq!(pusher.sent.lock().unwrap()[0].1.name, format!("Mac{}", "x".repeat(37)));

        let (_dir, without, _) = service().await;
        let session = without.sign_in_with_github(&sign_in("user-1")).await.unwrap().token;
        assert!(matches!(without.keep_phone(&session, &phone("01")).await, Err(CloudError::NoAlerts)));
        assert!(matches!(without.alert(&session, happened(About::Ask, 0)).await, Err(CloudError::NoAlerts)));
    }

    #[tokio::test]
    async fn hands_out_a_github_token_only_for_the_signed_in_user() {
        let (_dir, svc, _, github) = service_with_github().await;
        let session = svc.sign_in_with_github(&sign_in("user-4")).await.unwrap();
        let token = svc.github_token(&session.token, &sign_in("user-4")).await.unwrap();
        assert_eq!(token.token, "gho_for_user4");
        assert_eq!(token.scope, "repo");
        assert!(github.revoked.lock().unwrap().is_empty());

        // The token type can't be printed, so no unwrap_err.
        let err = svc.github_token(&session.token, &sign_in("user-5")).await.err();
        assert!(matches!(err, Some(CloudError::Invalid(_))), "another GitHub user");
        assert_eq!(*github.revoked.lock().unwrap(), ["gho_for_user5"]);
        assert!(matches!(svc.github_token("bogus", &sign_in("user-4")).await, Err(CloudError::Unauthorized)));
    }

    #[tokio::test]
    async fn gives_a_new_github_token_only_to_the_same_user() {
        let (_dir, svc, _, github) = service_with_github().await;
        let session = svc.sign_in_with_github(&sign_in("user-4")).await.unwrap();
        let first = svc.github_token(&session.token, &sign_in("user-4")).await.unwrap();
        assert_eq!(first.expires_in, Some(28_800));
        let renewal = |refresh: &str| GitHubRenewal { refresh_token: refresh.into() };
        let next = svc.renew_github_token(&session.token, &renewal(&first.refresh_token.unwrap())).await.unwrap();
        assert_eq!(next.token, "gho_again_for_user4");
        assert!(next.refresh_token.is_some());

        let err = svc.renew_github_token(&session.token, &renewal("ghr_for_5")).await.err();
        assert!(matches!(err, Some(CloudError::Invalid(_))), "another GitHub user's");
        assert_eq!(*github.revoked.lock().unwrap(), ["gho_again_for_user5"]);
        let err = svc.renew_github_token(&session.token, &renewal("used")).await.err();
        assert!(matches!(err, Some(CloudError::GitHubOver)));
        let err = svc.renew_github_token(&session.token, &renewal("")).await.err();
        assert!(matches!(err, Some(CloudError::Invalid(_))));
        assert!(matches!(svc.renew_github_token("bogus", &renewal("ghr_for_4")).await, Err(CloudError::Unauthorized)));
    }

    #[tokio::test]
    async fn sign_in_credentials_logout() {
        let (_dir, svc, fake) = service().await;
        let session = svc.sign_in_with_github(&sign_in("user-7")).await.unwrap();
        assert_eq!(session.login, "user7");
        let again = svc.sign_in_with_github(&sign_in("user-7")).await.unwrap();
        let first = svc.credentials(&session.token).await.unwrap();
        let second = svc.credentials(&again.token).await.unwrap();
        assert_eq!(first.url, second.url);
        assert!(first.url.starts_with("libsql://somme-"));
        assert_eq!(fake.created.lock().unwrap().len(), 1);
        let other = svc.sign_in_with_github(&sign_in("user-8")).await.unwrap();
        assert_ne!(svc.credentials(&other.token).await.unwrap().url, first.url);
        svc.logout(&session.token).await.unwrap();
        assert!(matches!(svc.credentials(&session.token).await, Err(CloudError::Unauthorized)));
        assert!(svc.credentials(&again.token).await.is_ok());
    }

    #[tokio::test]
    async fn rejects_bad_sign_ins() {
        let (_dir, svc, _) = service().await;
        assert!(matches!(svc.sign_in_with_github(&sign_in("stolen")).await, Err(CloudError::BadCredentials)));
        let mut elsewhere = sign_in("user-1");
        elsewhere.redirect_uri = "https://evil.example/callback".into();
        assert!(matches!(svc.sign_in_with_github(&elsewhere).await, Err(CloudError::Invalid(_))));
        assert!(matches!(svc.credentials("bogus").await, Err(CloudError::Unauthorized)));
    }

    #[test]
    fn only_loopback_callbacks_are_allowed() {
        assert!(is_loopback_callback("http://127.0.0.1:8123/callback"));
        assert!(!is_loopback_callback("http://127.0.0.1:0/callback"));
        assert!(!is_loopback_callback("http://127.0.0.1.evil.example:80/callback"));
        assert!(!is_loopback_callback("http://localhost:8123/callback"));
        assert!(!is_loopback_callback("http://127.0.0.1:8123/callback/x"));
    }
}
