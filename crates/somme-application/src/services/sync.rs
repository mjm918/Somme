use std::collections::HashSet;
use std::sync::{Arc, Mutex, PoisonError};

use somme_domain::{
    Automation, Board, BoardPart, Group, Host, Id, Identity, KnownHost, Note, PortForward, Repository, Sealed, Secret, Snippet,
    SshKey, VaultRepository,
};
use serde::{Deserialize, Serialize};
use tokio::sync::oneshot;
use zeroize::{Zeroize as _, Zeroizing};

use crate::dto::{AccountStatus, MergeReport, SyncStatusView};
use crate::error::{AppError, AppResult};
use crate::ports::{
    CloudAccounts, CloudAlert, CloudError, CloudSession, EventPublisher, GatewayError, GitHubAccess, MasterKey, PhoneAlerts, SecretStore,
    SessionStore, SyncGateway, SyncOutcome, VaultData,
};
use crate::services::VaultService;

/// A token is traded this long before it stops working, in ms.
const RENEW_BEFORE: i64 = 10 * 60 * 1000;

fn now() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |since| since.as_millis() as i64)
}

/// The GitHub token as the keychain has it.
#[derive(Serialize, Deserialize)]
struct KeptGitHub {
    token: String,
    refresh: Option<String>,
    /// In ms since 1970.
    expires_at: Option<i64>,
}

impl KeptGitHub {
    fn new(access: &GitHubAccess) -> Self {
        Self {
            token: access.token.to_string(),
            refresh: access.refresh.as_ref().map(|refresh| refresh.to_string()),
            expires_at: access.expires_in.map(|seconds| now() + seconds.saturating_mul(1000)),
        }
    }

    /// Somme before 0.9 kept the token alone.
    fn read(text: &str) -> Self {
        serde_json::from_str(text).unwrap_or_else(|_| Self { token: text.to_owned(), refresh: None, expires_at: None })
    }

    fn write(&self) -> Zeroizing<String> {
        Zeroizing::new(serde_json::to_string(self).unwrap_or_default())
    }

    fn token(&self) -> Zeroizing<String> {
        Zeroizing::new(self.token.clone())
    }
}

impl Drop for KeptGitHub {
    fn drop(&mut self) {
        self.token.zeroize();
        self.refresh.zeroize();
    }
}

pub struct SyncService {
    gateway: Arc<dyn SyncGateway>,
    cloud: Arc<dyn CloudAccounts>,
    sessions: Arc<dyn SessionStore>,
    /// The GitHub token for pull requests and issues.
    github: Arc<dyn SecretStore>,
    /// One at a time looks at that token or trades it: a trade works once.
    github_turn: tokio::sync::Mutex<()>,
    vault: Arc<VaultService>,
    events: Arc<dyn EventPublisher>,
    data: Arc<dyn VaultData>,
    previous_key: Mutex<Option<MasterKey>>,
    /// Stops the GitHub sign-in that is waiting on the browser.
    cancel_sign_in: Mutex<Option<oneshot::Sender<()>>>,
}

impl SyncService {
    pub fn new(
        gateway: Arc<dyn SyncGateway>,
        cloud: Arc<dyn CloudAccounts>,
        sessions: Arc<dyn SessionStore>,
        github: Arc<dyn SecretStore>,
        vault: Arc<VaultService>,
        events: Arc<dyn EventPublisher>,
        data: Arc<dyn VaultData>,
    ) -> Self {
        Self {
            gateway,
            cloud,
            sessions,
            github,
            github_turn: tokio::sync::Mutex::new(()),
            vault,
            events,
            data,
            previous_key: Mutex::new(None),
            cancel_sign_in: Mutex::new(None),
        }
    }

    /// Tells the user's phones that something happened here.
    pub async fn alert(&self, alert: &CloudAlert) -> AppResult<usize> {
        Ok(self.cloud.alert(&self.session()?, alert).await?)
    }

    /// Has this phone get alerts, or changes which.
    pub async fn keep_phone(&self, phone: &PhoneAlerts) -> AppResult<()> {
        Ok(self.cloud.keep_phone(&self.session()?, phone).await?)
    }

    pub async fn forget_phone(&self, token: &str) -> AppResult<()> {
        Ok(self.cloud.forget_phone(&self.session()?, token).await?)
    }

    fn session(&self) -> AppResult<CloudSession> {
        Ok(self.sessions.load().ok_or(CloudError::SessionExpired)?)
    }

    pub fn status(&self) -> SyncStatusView {
        self.gateway.state().into()
    }

    /// Who is signed in, without reading the sign-in itself when that can wait.
    pub fn account(&self) -> AccountStatus {
        let profile = self.sessions.profile();
        AccountStatus {
            signed_in: profile.is_some(),
            login: profile.as_ref().map(|p| p.login.clone()),
            name: profile.as_ref().and_then(|p| p.name.clone()),
            avatar_url: profile.and_then(|p| p.avatar_url),
        }
    }

    /// Reads the saved sign-in, which can ask the system keychain, and
    /// returns who it belongs to.
    pub fn load_session(&self) -> AccountStatus {
        let _ = self.sessions.load();
        self.account()
    }

    /// Signs in with GitHub in the browser. Starting another sign-in, or
    /// `cancel_sign_in`, stops this one.
    pub async fn sign_in_with_github(&self) -> AppResult<AccountStatus> {
        let (cancel, cancelled) = oneshot::channel();
        *self.cancel_sign_in.lock().unwrap_or_else(PoisonError::into_inner) = Some(cancel);
        let session = tokio::select! {
            session = self.cloud.sign_in_with_github() => session,
            _ = cancelled => return Err(GatewayError::Cancelled.into()),
        };
        self.cancel_sign_in.lock().unwrap_or_else(PoisonError::into_inner).take();
        self.start(session?).await
    }

    /// Whether the user gave a GitHub token for repositories. This can ask
    /// the system keychain.
    pub fn has_github(&self) -> AppResult<bool> {
        Ok(self.github.load()?.is_some())
    }

    /// The GitHub token for repositories, if the user gave one. One that is
    /// about to stop working is traded for a new one first.
    pub async fn github_token(&self) -> AppResult<Option<Zeroizing<String>>> {
        let _turn = self.github_turn.lock().await;
        let Some(kept) = self.kept_github()? else { return Ok(None) };
        let left = kept.expires_at.map_or(i64::MAX, |at| at - now());
        let Some(refresh) = kept.refresh.as_deref().filter(|_| left < RENEW_BEFORE) else { return Ok(Some(kept.token())) };
        match self.renew_github(refresh).await {
            // The old one still does for now.
            Err(err) if left > 0 => {
                tracing::warn!(%err, "no new GitHub token yet");
                Ok(Some(kept.token()))
            }
            renewed => renewed,
        }
    }

    /// GitHub refused `used`. Gives a token to try instead, or none when the
    /// user must connect again.
    pub async fn github_refused(&self, used: &str) -> AppResult<Option<Zeroizing<String>>> {
        let _turn = self.github_turn.lock().await;
        let Some(kept) = self.kept_github()? else { return Ok(None) };
        if kept.token != used {
            // It was traded while GitHub looked at the old one.
            return Ok(Some(kept.token()));
        }
        match &kept.refresh {
            Some(refresh) => self.renew_github(refresh).await,
            // It stays: if GitHub only had a bad day, it works again later.
            // Connecting anew takes its place.
            None => Ok(None),
        }
    }

    fn kept_github(&self) -> AppResult<Option<KeptGitHub>> {
        Ok(self.github.load()?.map(|text| KeptGitHub::read(&text)))
    }

    /// Trades `refresh` for a new token and saves that. Only when GitHub is
    /// done with it is the old one forgotten: with no network it stays.
    async fn renew_github(&self, refresh: &str) -> AppResult<Option<Zeroizing<String>>> {
        let session = self.sessions.load().ok_or(CloudError::SessionExpired)?;
        match self.cloud.renew_github_access(&session, refresh).await {
            Ok(access) => {
                // `logout` waits its turn, so what is saved here goes with it.
                if let Err(err) = self.github.save(&KeptGitHub::new(&access).write()) {
                    tracing::warn!(%err, "the new GitHub token lasts until Somme quits");
                }
                Ok(Some(access.token))
            }
            Err(CloudError::GitHubOver) => {
                self.github.clear()?;
                Ok(None)
            }
            Err(err) => Err(err.into()),
        }
    }

    /// Asks GitHub in the browser to let Somme use the user's repositories,
    /// and saves the token. Needs a Somme sign-in. `cancel_sign_in` stops it.
    pub async fn connect_github(&self) -> AppResult<()> {
        let session = self.sessions.load().ok_or(CloudError::SessionExpired)?;
        let (cancel, cancelled) = oneshot::channel();
        *self.cancel_sign_in.lock().unwrap_or_else(PoisonError::into_inner) = Some(cancel);
        let access = tokio::select! {
            access = self.cloud.github_access(&session) => access,
            _ = cancelled => return Err(GatewayError::Cancelled.into()),
        };
        self.cancel_sign_in.lock().unwrap_or_else(PoisonError::into_inner).take();
        let access = access?;
        if !access.scope.split(',').any(|scope| scope.trim() == "repo") {
            return Err(CloudError::Rejected("GitHub did not give access to your repositories".into()).into());
        }
        let _turn = self.github_turn.lock().await;
        // The user may have signed out, or in as someone else, while the
        // browser was open. The token is not for that account.
        if self.sessions.load().is_none_or(|now| *now.token != *session.token) {
            return Err(CloudError::SessionExpired.into());
        }
        Ok(self.github.save(&KeptGitHub::new(&access).write())?)
    }

    /// Where on github.com the user can let Somme see more organizations.
    pub async fn github_access_page(&self) -> AppResult<String> {
        Ok(self.cloud.github_access_page().await?)
    }

    pub fn cancel_sign_in(&self) {
        if let Some(cancel) = self.cancel_sign_in.lock().unwrap_or_else(PoisonError::into_inner).take() {
            let _ = cancel.send(());
        }
    }

    /// The signed-in user's GitHub picture.
    pub async fn avatar(&self) -> AppResult<Option<Vec<u8>>> {
        let Some(url) = self.sessions.profile().and_then(|p| p.avatar_url) else {
            return Ok(None);
        };
        Ok(Some(self.cloud.avatar(&url).await?))
    }

    pub async fn logout(&self) -> AppResult<AccountStatus> {
        self.gateway.disconnect().await?;
        if let Some(session) = self.sessions.load()
            && let Err(err) = self.cloud.logout(&session).await {
                tracing::warn!(%err, "remote sign out failed");
            }
        // A token being traded now would be saved after this and stay.
        let _turn = self.github_turn.lock().await;
        self.sessions.clear()?;
        self.github.clear()?;
        Ok(self.account())
    }

    pub async fn sync_now(&self) -> AppResult<SyncStatusView> {
        self.gateway.sync_now().await?;
        Ok(self.status())
    }

    async fn start(&self, session: CloudSession) -> AppResult<AccountStatus> {
        self.sessions.save(&session)?;
        let credentials = match self.cloud.credentials(&session).await {
            Ok(credentials) => credentials,
            Err(err) => {
                self.sessions.clear()?;
                return Err(err.into());
            }
        };
        let key = self.vault.key();
        let outcome = match self.gateway.connect(&credentials.url).await {
            Ok(outcome) => outcome,
            Err(err) => {
                // The account's data is not here: left signed in, it would
                // look as if it were.
                if !self.gateway.state().enabled {
                    self.sessions.clear()?;
                }
                return Err(err.into());
            }
        };
        if outcome == SyncOutcome::RemoteKept {
            *self.previous_key.lock().unwrap_or_else(PoisonError::into_inner) = key;
        }
        self.vault.revalidate().await?;
        self.events.data_changed();
        Ok(self.account())
    }

    pub async fn merge_previous(&self, password: &str) -> AppResult<MergeReport> {
        let Some(old) = self.gateway.previous_data().await? else {
            return Ok(MergeReport::default());
        };
        if !self.vault.is_unlocked() {
            return Err(AppError::VaultLocked);
        }
        let remembered = self.previous_key.lock().unwrap_or_else(PoisonError::into_inner).take();
        let key = VaultRepository::load(&*old).await?.and_then(|meta| {
            remembered
                .filter(|key| self.vault.opens(key, &meta))
                .or_else(|| self.vault.key_for(&meta, password))
        });
        let reseal = |sealed: &Sealed| key.as_ref().and_then(|key| self.vault.reseal(key, sealed).ok());
        let (old, new) = (&*old, &*self.data);
        let mut lost = 0;
        let mut added = copy_missing(old, new, |g: &Group| g.id, Some).await?;
        added += copy_missing(old, new, |k: &SshKey| k.id, |mut k: SshKey| match reseal(&k.private_key) {
            Some(private_key) => {
                k.private_key = private_key;
                k.passphrase = k.passphrase.as_ref().and_then(reseal);
                Some(k)
            }
            None => {
                lost += 1;
                None
            }
        })
        .await?;
        added += copy_missing(old, new, |i: &Identity| i.id, |mut i: Identity| {
            if let Some(password) = i.password.take() {
                i.password = reseal(&password);
                lost += usize::from(i.password.is_none());
            }
            Some(i)
        })
        .await?;
        added += copy_missing(old, new, |s: &Snippet| s.id, Some).await?;
        added += copy_missing(old, new, |a: &Automation| a.id, |mut a: Automation| match reseal(&a.document) {
            Some(document) => {
                a.document = document;
                Some(a)
            }
            None => {
                lost += 1;
                None
            }
        })
        .await?;
        added += copy_missing(old, new, |s: &Secret| s.id, |mut s: Secret| match reseal(&s.document) {
            Some(document) => {
                s.document = document;
                Some(s)
            }
            None => {
                lost += 1;
                None
            }
        })
        .await?;
        added += copy_missing(old, new, |b: &Board| b.id, |mut b: Board| match reseal(&b.document) {
            Some(document) => {
                b.document = document;
                Some(b)
            }
            None => {
                lost += 1;
                None
            }
        })
        .await?;
        // A thing whose board could not be opened again goes with it, and is
        // counted once, as that board.
        added += copy_missing(old, new, |p: &BoardPart| p.id, |mut p: BoardPart| {
            p.document = reseal(&p.document)?;
            Some(p)
        })
        .await?;
        added += copy_missing(old, new, |h: &Host| h.id, |mut h: Host| {
            if let Some(password) = h.password.take() {
                h.password = reseal(&password);
                lost += usize::from(h.password.is_none());
            }
            Some(h)
        })
        .await?;
        added += copy_missing(old, new, |f: &PortForward| f.id, Some).await?;
        // Notes are not sealed: they come over as they are.
        added += copy_missing(old, new, |n: &Note| n.id, Some).await?;
        for known in Repository::<KnownHost>::list(old).await? {
            if new.find(&known.host, known.port).await?.is_none() {
                Repository::<KnownHost>::save(new, &known).await?;
                added += 1;
            }
        }
        self.gateway.forget_previous_data().await?;
        self.events.data_changed();
        Ok(MergeReport {
            added,
            secrets_lost: lost,
        })
    }
}

async fn copy_missing<T, R>(
    from: &R,
    into: &R,
    id: impl Fn(&T) -> Id,
    mut adapt: impl FnMut(T) -> Option<T>,
) -> AppResult<usize>
where
    R: Repository<T> + ?Sized,
{
    let have: HashSet<Id> = Repository::<T>::list(into).await?.iter().map(&id).collect();
    let mut added = 0;
    for item in Repository::<T>::list(from).await? {
        if have.contains(&id(&item)) {
            continue;
        }
        if let Some(item) = adapt(item) {
            Repository::<T>::save(into, &item).await?;
            added += 1;
        }
    }
    Ok(added)
}

