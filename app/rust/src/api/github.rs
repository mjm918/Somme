//! GitHub: the pull requests and issues of the repository a terminal is in.

use std::future::Future;
use std::path::Path;
use std::sync::Arc;

use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use somme_application::error::AppResult;
use somme_application::services::SyncService;
use somme_core::git::diff;
use somme_core::github::api::{self, GitHub};
use somme_core::github::repo::{self, Repo};
use zeroize::Zeroizing;

use super::app::{run, ApiError};
use super::git::{file_diff, FileDiff};
use super::terminal::term_disk;
use crate::state;

/// The user's GitHub token, as the core keeps it and trades it for new ones.
struct Kept(Arc<SyncService>);

fn given(token: AppResult<Option<Zeroizing<String>>>) -> Result<Zeroizing<String>, api::ApiError> {
    match token {
        Ok(Some(token)) => Ok(token),
        Ok(None) => Err(api::ApiError::Unauthorized),
        Err(err) => Err(api::ApiError::Failed(err.to_string())),
    }
}

#[async_trait::async_trait]
impl api::Tokens for Kept {
    async fn token(&self) -> Result<Zeroizing<String>, api::ApiError> {
        given(self.0.github_token().await)
    }

    async fn refused(&self, used: &str) -> Result<Zeroizing<String>, api::ApiError> {
        given(self.0.github_refused(used).await)
    }
}

/// The client, made once. A test puts its own here.
static CLIENT: Mutex<Option<GitHub>> = Mutex::new(None);

fn client() -> Result<GitHub, ApiError> {
    let mut client = CLIENT.lock();
    if let Some(client) = &*client {
        return Ok(client.clone());
    }
    let made = GitHub::new(Arc::new(Kept(state::app()?.services.sync.clone()))).map_err(told)?;
    Ok(client.insert(made).clone())
}

/// Turns GitHub's errors into the app's. With no token it takes any more, the
/// user is asked to connect again.
fn told(err: api::ApiError) -> ApiError {
    match err {
        api::ApiError::Unauthorized => ApiError::new("github_off", err.to_string()),
        api::ApiError::Failed(why) => ApiError::new("github", why),
    }
}

/// Runs a call to GitHub on the core's threads.
async fn ask<T, F, Fut>(call: F) -> Result<T, ApiError>
where
    T: Send + 'static,
    F: FnOnce(GitHub) -> Fut + Send + 'static,
    Fut: Future<Output = Result<T, api::ApiError>> + Send + 'static,
{
    let client = client()?;
    run(async move { call(client).await }).await.map_err(told)
}

// ---------------------------------------------------------------- access

/// Points the app at a stand-in for GitHub on this computer. Tests only.
pub fn github_use_fake(base: String) -> Result<(), ApiError> {
    if !state::test_mode() {
        return Err(ApiError::new("github", "Only a test can do this."));
    }
    let client = GitHub::fake(&base).map_err(told)?;
    *CLIENT.lock() = Some(client);
    Ok(())
}

/// Whether GitHub gave Somme access to the user's repositories. The first
/// ask reads the keychain. A keychain that won't answer is an error.
pub async fn github_ready() -> Result<bool, ApiError> {
    let sync = state::app()?.services.sync.clone();
    Ok(run(async move { sync.has_github() }).await?)
}

/// Asks GitHub, in the browser, to let Somme see the user's repositories.
/// `cancel_sign_in` stops the wait.
pub async fn github_connect() -> Result<(), ApiError> {
    let sync = state::app()?.services.sync.clone();
    Ok(run(async move { sync.connect_github().await }).await?)
}

/// Somme's page on github.com, where the user can let it see more
/// organizations.
pub async fn github_access_page() -> Result<String, ApiError> {
    let sync = state::app()?.services.sync.clone();
    Ok(run(async move { sync.github_access_page().await }).await?)
}

// ---------------------------------------------------------------- types

pub struct GhRepo {
    pub owner: String,
    pub name: String,
}

impl From<Repo> for GhRepo {
    fn from(repo: Repo) -> Self {
        Self { owner: repo.owner, name: repo.name }
    }
}

impl From<GhRepo> for Repo {
    fn from(repo: GhRepo) -> Self {
        Self { owner: repo.owner, name: repo.name }
    }
}

pub enum GhKind {
    Pulls,
    Issues,
}

impl From<GhKind> for api::Kind {
    fn from(kind: GhKind) -> Self {
        match kind {
            GhKind::Pulls => api::Kind::Pulls,
            GhKind::Issues => api::Kind::Issues,
        }
    }
}

pub struct GhUser {
    pub login: String,
    pub avatar_url: Option<String>,
}

impl From<api::User> for GhUser {
    fn from(user: api::User) -> Self {
        Self { login: user.login, avatar_url: user.avatar_url }
    }
}

pub struct GhLabel {
    pub name: String,
    /// Hex without `#`.
    pub color: String,
}

impl From<api::Label> for GhLabel {
    fn from(label: api::Label) -> Self {
        Self { name: label.name, color: label.color }
    }
}

fn users(list: Vec<api::User>) -> Vec<GhUser> {
    list.into_iter().map(Into::into).collect()
}

fn labels(list: Vec<api::Label>) -> Vec<GhLabel> {
    list.into_iter().map(Into::into).collect()
}

/// A row of the pull request or issue list.
pub struct GhItem {
    pub number: u64,
    pub title: String,
    /// `OPEN`, `CLOSED` or `MERGED`.
    pub state: String,
    /// For a closed issue: `COMPLETED` or `NOT_PLANNED`.
    pub state_reason: Option<String>,
    pub draft: bool,
    pub author: GhUser,
    pub created_at: String,
    /// When it was closed, or merged for a merged pull request.
    pub closed_at: Option<String>,
    pub labels: Vec<GhLabel>,
    pub comments: u64,
    /// `APPROVED`, `CHANGES_REQUESTED` or `REVIEW_REQUIRED`.
    pub review: Option<String>,
    /// `SUCCESS`, `FAILURE`, `ERROR`, `PENDING` or `EXPECTED`.
    pub checks: Option<String>,
}

pub struct GhPage {
    pub items: Vec<GhItem>,
    pub open: u64,
    pub closed: u64,
    /// Where the next page starts, when there is one.
    pub next: Option<String>,
}

/// How many pull requests and issues of a repository are open.
pub struct GhSummary {
    /// Where the repository is now. GitHub sends a moved or renamed one on,
    /// but its search finds nothing under the old name.
    pub repo: GhRepo,
    pub pulls: u64,
    pub issues: u64,
}

pub struct GhBranch {
    pub name: String,
    /// `owner:branch`.
    pub label: String,
    pub sha: String,
    /// The repository it is in, as `owner/name`. None when that is gone.
    pub repo: Option<String>,
}

impl From<api::Branch> for GhBranch {
    fn from(branch: api::Branch) -> Self {
        Self { name: branch.name, label: branch.label, sha: branch.sha, repo: branch.repo.map(|repo| repo.full_name) }
    }
}

/// A pull request or an issue, as its page shows it.
pub struct GhDetail {
    pub node_id: String,
    pub number: u64,
    pub title: String,
    pub body: Option<String>,
    /// `open` or `closed`.
    pub state: String,
    pub state_reason: Option<String>,
    pub user: GhUser,
    pub labels: Vec<GhLabel>,
    pub assignees: Vec<GhUser>,
    pub milestone: Option<String>,
    pub comments: u64,
    pub created_at: String,
    pub locked: bool,
    // Pull requests only.
    pub draft: bool,
    pub merged: bool,
    pub merged_at: Option<String>,
    pub merged_by: Option<GhUser>,
    pub mergeable: Option<bool>,
    /// `clean`, `blocked`, `behind`, `dirty`, `unstable`, `draft` or `unknown`.
    pub mergeable_state: Option<String>,
    pub requested_reviewers: Vec<GhUser>,
    /// The branch it comes from. None for an issue.
    pub head: Option<GhBranch>,
    pub base: Option<GhBranch>,
    pub commits: u64,
    pub additions: u64,
    pub deletions: u64,
    pub changed_files: u64,
}

/// What the signed-in user may do in the repository, and how it merges.
pub struct GhRepoInfo {
    pub can_push: bool,
    pub merge_commit: bool,
    pub squash: bool,
    pub rebase: bool,
    pub delete_branch_on_merge: bool,
}

pub struct GhLineComment {
    pub path: String,
    pub line: Option<u64>,
    pub body: String,
    pub user: GhUser,
}

/// One entry of a conversation.
pub enum GhEvent {
    Comment {
        id: u64,
        author: GhUser,
        body: String,
        at: String,
    },
    Review {
        id: u64,
        author: GhUser,
        /// `APPROVED`, `CHANGES_REQUESTED`, `COMMENTED` or `DISMISSED`.
        state: String,
        body: String,
        at: String,
        /// Comments on lines of the diff, with their file.
        comments: Vec<GhLineComment>,
    },
    Commit {
        sha: String,
        message: String,
        author: String,
        at: String,
    },
    /// Anything else, told in a line like "added the bug label".
    Note {
        /// GitHub's name for what happened, like `labeled`.
        kind: String,
        actor: GhUser,
        text: String,
        at: String,
        /// For labels: the label, drawn after the text.
        label: Option<GhLabel>,
    },
}

pub struct GhCommit {
    pub sha: String,
    pub message: String,
    pub author: String,
    pub avatar: Option<String>,
    pub at: String,
}

pub struct GhCheck {
    pub name: String,
    /// `success`, `failure`, `pending`, `skipped`, `neutral` or `cancelled`.
    pub result: String,
    pub detail: Option<String>,
    pub url: Option<String>,
}

/// Everything the page of a pull request or issue shows at first.
pub struct GhOpened {
    pub detail: GhDetail,
    pub info: GhRepoInfo,
    pub events: Vec<GhEvent>,
    pub checks: Vec<GhCheck>,
    /// The repository's labels, when asked for and the user may set them.
    pub repo_labels: Vec<GhLabel>,
}

pub enum GhMerge {
    Merge,
    Squash,
    Rebase,
}

pub enum GhReview {
    Comment,
    Approve,
    RequestChanges,
}

/// Someone who can be @mentioned.
pub struct GhPerson {
    pub login: String,
    pub name: Option<String>,
    pub avatar_url: Option<String>,
}

/// What a GitHub profile page shows.
pub struct GhProfile {
    pub login: String,
    pub name: Option<String>,
    pub avatar_url: Option<String>,
    pub bio: Option<String>,
    pub company: Option<String>,
    pub location: Option<String>,
    pub blog: Option<String>,
    pub twitter: Option<String>,
    pub followers: u64,
    pub following: u64,
    /// The README the user shows on their profile, as Markdown.
    pub readme: Option<String>,
    /// Why the README could not be read. The rest of the profile still shows.
    pub readme_error: Option<String>,
}

fn item(item: api::Item) -> GhItem {
    GhItem {
        number: item.number,
        title: item.title,
        state: item.state,
        state_reason: item.state_reason,
        draft: item.draft,
        author: item.author.into(),
        created_at: item.created_at,
        closed_at: item.closed_at,
        labels: labels(item.labels),
        comments: item.comments,
        review: item.review,
        checks: item.checks,
    }
}

fn detail(detail: api::Detail) -> GhDetail {
    GhDetail {
        node_id: detail.node_id,
        number: detail.number,
        title: detail.title,
        body: detail.body,
        state: detail.state,
        state_reason: detail.state_reason,
        user: detail.user.into(),
        labels: labels(detail.labels),
        assignees: users(detail.assignees),
        milestone: detail.milestone.map(|milestone| milestone.title),
        comments: detail.comments,
        created_at: detail.created_at,
        locked: detail.locked,
        draft: detail.draft,
        merged: detail.merged,
        merged_at: detail.merged_at,
        merged_by: detail.merged_by.map(Into::into),
        mergeable: detail.mergeable,
        mergeable_state: detail.mergeable_state,
        requested_reviewers: users(detail.requested_reviewers),
        head: detail.head.map(Into::into),
        base: detail.base.map(Into::into),
        commits: detail.commits,
        additions: detail.additions,
        deletions: detail.deletions,
        changed_files: detail.changed_files,
    }
}

fn event(event: api::Event) -> GhEvent {
    match event {
        api::Event::Comment { id, author, body, at } => GhEvent::Comment { id, author: author.into(), body, at },
        api::Event::Review { id, author, state, body, at, comments } => GhEvent::Review {
            id,
            author: author.into(),
            state,
            body,
            at,
            comments: comments
                .into_iter()
                .map(|comment| GhLineComment { path: comment.path, line: comment.line, body: comment.body, user: comment.user.into() })
                .collect(),
        },
        api::Event::Commit { sha, message, author, at } => GhEvent::Commit { sha, message, author, at },
        api::Event::Note { kind, actor, text, at, label } => {
            GhEvent::Note { kind, actor: actor.into(), text, at, label: label.map(Into::into) }
        }
    }
}

fn check(check: api::Check) -> GhCheck {
    GhCheck { name: check.name, result: check.result, detail: check.detail, url: check.url }
}

// ---------------------------------------------------------------- reading

/// The GitHub repository the folder `dir` is in, where terminal `term` runs:
/// the one its git remote `origin` points at.
pub async fn github_repo(term: u64, dir: String) -> Option<GhRepo> {
    let disk = term_disk(term).await.ok()?;
    disk.run(move |disk| repo::find(disk, Path::new(&dir))).await.map(Into::into)
}

/// `https://github.com/owner/name`.
#[frb(sync)]
pub fn github_repo_url(repo: GhRepo) -> String {
    Repo::from(repo).url()
}

pub async fn github_summary(repo: GhRepo) -> Result<GhSummary, ApiError> {
    let repo = Repo::from(repo);
    let summary = ask(move |client| async move { client.summary(&repo).await }).await?;
    Ok(GhSummary { repo: summary.repo.into(), pulls: summary.pulls, issues: summary.issues })
}

/// A page of pull requests or issues, newest first. `query` is GitHub
/// search text, like `label:bug`. `after` is the last page's `next`.
pub async fn github_list(repo: GhRepo, kind: GhKind, open: bool, query: String, after: Option<String>) -> Result<GhPage, ApiError> {
    let repo = Repo::from(repo);
    let kind = api::Kind::from(kind);
    let state = if open { api::State::Open } else { api::State::Closed };
    let page = ask(move |client| async move { client.list(&repo, kind, state, &query, after).await }).await?;
    Ok(GhPage { items: page.items.into_iter().map(item).collect(), open: page.open, closed: page.closed, next: page.next })
}

/// The page of one pull request or issue. `with_labels` also reads the
/// repository's labels, for the label picker.
pub async fn github_open(repo: GhRepo, kind: GhKind, number: u64, with_labels: bool) -> Result<GhOpened, ApiError> {
    let repo = Repo::from(repo);
    let kind = api::Kind::from(kind);
    let pull = kind == api::Kind::Pulls;
    let (found, info, events, checks, repo_labels) = ask(move |client| async move {
        let (found, info, events) =
            futures::join!(client.detail(&repo, kind, number), client.repo_info(&repo), client.timeline(&repo, number, pull));
        let found = found?;
        let info = info?;
        let checks = match found.head.as_ref() {
            Some(head) => client.checks(&repo, &head.sha).await.unwrap_or_default(),
            None => Vec::new(),
        };
        let repo_labels = if with_labels && info.can_push { client.labels(&repo).await.unwrap_or_default() } else { Vec::new() };
        Ok((found, info, events?, checks, repo_labels))
    })
    .await?;
    Ok(GhOpened {
        detail: detail(found),
        info: GhRepoInfo {
            can_push: info.can_push,
            merge_commit: info.merge_commit,
            squash: info.squash,
            rebase: info.rebase,
            delete_branch_on_merge: info.delete_branch_on_merge,
        },
        events: events.into_iter().map(event).collect(),
        checks: checks.into_iter().map(check).collect(),
        repo_labels: labels(repo_labels),
    })
}

pub async fn github_commits(repo: GhRepo, number: u64) -> Result<Vec<GhCommit>, ApiError> {
    let repo = Repo::from(repo);
    let commits = ask(move |client| async move { client.commits(&repo, number).await }).await?;
    Ok(commits
        .into_iter()
        .map(|commit| GhCommit { sha: commit.sha, message: commit.message, author: commit.author, avatar: commit.avatar, at: commit.at })
        .collect())
}

/// What a pull request changes, file by file.
pub async fn github_diff(repo: GhRepo, number: u64) -> Result<Vec<FileDiff>, ApiError> {
    let repo = Repo::from(repo);
    let patch = ask(move |client| async move { client.diff(&repo, number).await }).await?;
    Ok(run(async move { diff::parse(&patch).into_iter().map(file_diff).collect() }).await)
}

/// People to offer after an `@`, by what was typed so far.
pub async fn github_mentionable(repo: GhRepo, query: String) -> Result<Vec<GhPerson>, ApiError> {
    let repo = Repo::from(repo);
    let people = ask(move |client| async move { client.mentionable(&repo, &query).await }).await?;
    Ok(people.into_iter().map(|person| GhPerson { login: person.login, name: person.name, avatar_url: person.avatar_url }).collect())
}

/// Someone's GitHub profile. It is public, so it shows without GitHub's
/// access too.
pub async fn github_profile(login: String) -> Result<GhProfile, ApiError> {
    let own = client().ok();
    // A test never asks the real GitHub.
    let anonymous = || match state::test_mode() {
        true => Err(api::ApiError::Failed("Connect GitHub first.".to_owned())),
        false => GitHub::anonymous(),
    };
    let (profile, readme) = run(async move {
        let read = |client: GitHub| {
            let login = login.clone();
            async move {
                let (profile, readme) = futures::join!(client.profile(&login), client.profile_readme(&login));
                // A profile without a README is still a profile.
                Ok::<_, api::ApiError>((profile?, readme.map_err(|err| err.to_string())))
            }
        };
        match own {
            // An old token is refused even for what is public.
            Some(client) => match read(client).await {
                Err(api::ApiError::Unauthorized) => read(anonymous()?).await,
                other => other,
            },
            None => read(anonymous()?).await,
        }
    })
    .await
    .map_err(|err| ApiError::new("github", err.to_string()))?;
    Ok(GhProfile {
        login: profile.login,
        name: profile.name,
        avatar_url: profile.avatar_url,
        bio: profile.bio,
        company: profile.company,
        location: profile.location,
        blog: profile.blog,
        twitter: profile.twitter_username,
        followers: profile.followers,
        following: profile.following,
        readme_error: readme.as_ref().err().cloned(),
        readme: readme.ok().flatten(),
    })
}

/// A profile picture, small. Only GitHub's picture host is asked, and
/// without the token.
pub async fn github_avatar(url: String) -> Option<Vec<u8>> {
    run(async move { api::avatar(&url).await.ok() }).await
}

// ---------------------------------------------------------------- changing

pub async fn github_comment(repo: GhRepo, number: u64, body: String) -> Result<(), ApiError> {
    let repo = Repo::from(repo);
    ask(move |client| async move { client.comment(&repo, number, &body).await }).await
}

/// Closes or reopens, after sending `comment` when there is one.
pub async fn github_set_open(repo: GhRepo, number: u64, open: bool, not_planned: bool, comment: String) -> Result<(), ApiError> {
    let repo = Repo::from(repo);
    ask(move |client| async move {
        if !comment.trim().is_empty() {
            client.comment(&repo, number, comment.trim()).await?;
        }
        client.set_open(&repo, number, open, not_planned).await
    })
    .await
}

pub async fn github_rename(repo: GhRepo, number: u64, title: String) -> Result<(), ApiError> {
    let repo = Repo::from(repo);
    ask(move |client| async move { client.rename(&repo, number, &title).await }).await
}

/// Merges a pull request whose newest commit is still `sha`.
pub async fn github_merge(repo: GhRepo, number: u64, method: GhMerge, sha: String) -> Result<(), ApiError> {
    let repo = Repo::from(repo);
    let method = match method {
        GhMerge::Merge => api::MergeMethod::Merge,
        GhMerge::Squash => api::MergeMethod::Squash,
        GhMerge::Rebase => api::MergeMethod::Rebase,
    };
    ask(move |client| async move { client.merge(&repo, number, method, &sha).await }).await
}

/// Takes a pull request out of draft.
pub async fn github_ready_for_review(node_id: String) -> Result<(), ApiError> {
    ask(move |client| async move { client.ready_for_review(&node_id).await }).await
}

pub async fn github_delete_branch(repo: GhRepo, branch: String) -> Result<(), ApiError> {
    let repo = Repo::from(repo);
    ask(move |client| async move { client.delete_branch(&repo, &branch).await }).await
}

pub async fn github_review(repo: GhRepo, number: u64, event: GhReview, body: String) -> Result<(), ApiError> {
    let repo = Repo::from(repo);
    let event = match event {
        GhReview::Comment => api::ReviewEvent::Comment,
        GhReview::Approve => api::ReviewEvent::Approve,
        GhReview::RequestChanges => api::ReviewEvent::RequestChanges,
    };
    ask(move |client| async move { client.review(&repo, number, event, &body).await }).await
}

pub async fn github_set_labels(repo: GhRepo, number: u64, names: Vec<String>) -> Result<(), ApiError> {
    let repo = Repo::from(repo);
    ask(move |client| async move { client.set_labels(&repo, number, &names).await }).await
}

/// Opens a new issue and gives its number.
pub async fn github_create_issue(repo: GhRepo, title: String, body: String) -> Result<u64, ApiError> {
    let repo = Repo::from(repo);
    ask(move |client| async move { client.create_issue(&repo, &title, &body).await }).await
}
