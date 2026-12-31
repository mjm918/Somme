//! Two or three computers in one test: each its own key and folder, the
//! account's synced data shared, and links over this computer only.

use std::collections::VecDeque;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use async_trait::async_trait;
use futures::channel::mpsc;
use somme_application::ports::{DeviceGateway, GatewayError, PromptAnswer, PromptKind, TermSize};
use somme_infrastructure::pty::NativePtyGateway;

use super::*;
use crate::services::Services;

/// Answers the questions a computer asks its person, in order.
#[derive(Default)]
pub(crate) struct Person {
    answers: Mutex<VecDeque<PromptAnswer>>,
    asked: AtomicUsize,
}

impl Person {
    pub(crate) fn times_asked(&self) -> usize {
        self.asked.load(Ordering::SeqCst)
    }

    pub(crate) fn says(answers: &[PromptAnswer]) -> Arc<Self> {
        Arc::new(Self {
            answers: Mutex::new(answers.iter().cloned().collect()),
            asked: AtomicUsize::new(0),
        })
    }
}

#[async_trait]
impl Prompter for Person {
    async fn ask(&self, _title: &str, kind: PromptKind) -> PromptAnswer {
        assert!(matches!(kind, PromptKind::Device { .. }));
        self.asked.fetch_add(1, Ordering::SeqCst);
        self.answers.lock().pop_front().unwrap_or(PromptAnswer::Cancel)
    }
}

/// What a terminal here shows.
#[derive(Default)]
struct Screen {
    bytes: Mutex<Vec<u8>>,
    closed: Mutex<Option<Option<String>>>,
}

impl OutputSink for Screen {
    fn data(&self, bytes: &[u8]) {
        self.bytes.lock().extend_from_slice(bytes);
    }

    fn closed(&self, reason: Option<String>) {
        *self.closed.lock() = Some(reason);
    }
}

impl Screen {
    fn text(&self) -> String {
        String::from_utf8_lossy(&self.bytes.lock()).into_owned()
    }
}

async fn until(what: &str, mut done: impl FnMut() -> bool) {
    for _ in 0..200 {
        if done() {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("waited 10 s for {what}");
}

/// An account: its vault, opened with the master password, and its synced data.
struct Account {
    services: Services,
    _dir: tempfile::TempDir,
}

async fn open_account(password: &str) -> Account {
    let dir = tempfile::tempdir().unwrap();
    let (events, _) = mpsc::unbounded();
    let services = Services::build_at(dir.path().to_owned(), true, events).await.unwrap();
    services.vault.setup(password, false).await.unwrap();
    Account { services, _dir: dir }
}

/// A computer signed in to `account`, in a folder of its own.
fn computer(account: &Account, person: Arc<Person>) -> (Arc<Devices>, tempfile::TempDir) {
    computer_with(&account.services.vault, &account.services.preferences, person)
}

/// A computer with this vault, writing into this synced data.
pub(crate) fn computer_with(
    vault: &Arc<VaultService>,
    preferences: &Arc<PreferenceService>,
    person: Arc<Person>,
) -> (Arc<Devices>, tempfile::TempDir) {
    let dir = tempfile::tempdir().unwrap();
    let devices = Devices::new(
        dir.path(),
        Network::Loopback,
        vault.clone(),
        preferences.clone(),
        Arc::new(NativePtyGateway),
        person,
        || {},
    )
    .unwrap();
    (devices, dir)
}

const SIZE: TermSize = TermSize { cols: 80, rows: 24 };

fn why(err: GatewayError) -> String {
    err.to_string()
}

#[tokio::test(flavor = "multi_thread")]
async fn a_terminal_runs_on_the_other_computer_and_is_remembered() {
    let account = open_account("correct horse").await;
    let (here, _a) = computer(&account, Person::says(&[]));
    let person_there = Person::says(&[PromptAnswer::Accept, PromptAnswer::Answers(vec!["always".into()])]);
    let (there, _b) = computer(&account, person_there.clone());
    there.set_allowed(true).await.unwrap();
    there.refresh().await.unwrap();
    here.refresh().await.unwrap();
    assert_eq!(here.list().iter().map(|device| device.id.clone()).collect::<Vec<_>>(), [there.id()]);
    here.learn(there.address().await.unwrap());

    for (round, asks) in [(1, 1), (2, 2), (3, 2)] {
        let screen = Arc::new(Screen::default());
        let terminal = here.shell(&there.id(), SIZE, None, screen.clone()).await.unwrap();
        assert_eq!(person_there.asked.load(Ordering::SeqCst), asks, "round {round}");
        until("one terminal open there", || there.visits().len() == 1).await;
        assert_eq!(there.visits()[0].device, here.name());
        terminal.write(format!("echo round-$((40+{round}))\r").as_bytes()).await.unwrap();
        until("the shell there to answer", || screen.text().contains(&format!("round-{}", 40 + round))).await;
        terminal.close().await;
        until("the terminal there to end", || there.visits().is_empty()).await;
    }
    // Said "always" the second time.
    assert_eq!(there.approved().iter().map(|device| device.id.clone()).collect::<Vec<_>>(), [here.id()]);
    there.forget(&here.id()).unwrap();
    assert!(there.approved().is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn off_unless_turned_on_and_no_means_no() {
    let account = open_account("correct horse").await;
    let (here, _a) = computer(&account, Person::says(&[]));
    let (there, _b) = computer(&account, Person::says(&[PromptAnswer::Cancel]));
    there.refresh().await.unwrap();
    here.refresh().await.unwrap();
    here.learn(there.address().await.unwrap());

    let off = here.shell(&there.id(), SIZE, None, Arc::new(Screen::default())).await.err().map(why).unwrap();
    assert!(off.contains("are off on"), "{off}");

    there.set_allowed(true).await.unwrap();
    let no = here.shell(&there.id(), SIZE, None, Arc::new(Screen::default())).await.err().map(why).unwrap();
    assert!(no.contains("said no"), "{no}");
    assert!(there.visits().is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn ending_it_there_closes_it_here() {
    let account = open_account("correct horse").await;
    let (here, _a) = computer(&account, Person::says(&[]));
    let (there, _b) = computer(&account, Person::says(&[PromptAnswer::Accept]));
    there.set_allowed(true).await.unwrap();
    there.refresh().await.unwrap();
    here.refresh().await.unwrap();
    here.learn(there.address().await.unwrap());

    let screen = Arc::new(Screen::default());
    let _terminal = here.shell(&there.id(), SIZE, None, screen.clone()).await.unwrap();
    until("one terminal open there", || there.visits().len() == 1).await;
    there.end_visit(there.visits()[0].id);
    until("the screen here to close", || screen.closed.lock().is_some()).await;
    let reason = screen.closed.lock().clone().flatten().unwrap_or_default();
    assert!(reason.ends_with("ended it."), "{reason}");
    until("the visit to go", || there.visits().is_empty()).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_computer_without_the_master_password_is_not_let_in() {
    let account = open_account("correct horse").await;
    let (there, _b) = computer(&account, Person::says(&[PromptAnswer::Answers(vec!["always".into()])]));
    there.set_allowed(true).await.unwrap();
    there.refresh().await.unwrap();

    // Someone who can write the account's synced data, but has another
    // master password: their computer writes itself into the same list.
    let other = open_account("battery staple").await;
    let (stranger, _c) = computer_with(&other.services.vault, &account.services.preferences, Person::says(&[]));
    stranger.refresh().await.unwrap();
    there.refresh().await.unwrap();
    assert!(there.list().is_empty(), "the stranger's seal must not open");

    // It asks anyway, by hand.
    let endpoint = stranger.endpoint().await.unwrap();
    let link = endpoint.connect(there.address().await.unwrap(), wire::ALPN).await.unwrap();
    let (mut send, mut recv) = link.open_bi().await.unwrap();
    wire::write_json(&mut send, wire::Kind::Hello, &wire::Hello { cols: 80, rows: 24, marks: None })
        .await
        .unwrap();
    let (kind, body) = wire::read(&mut recv).await.unwrap().unwrap();
    assert_eq!(kind, wire::Kind::Answer);
    let wire::Answer::No { why, .. } = wire::json(&body).unwrap() else {
        panic!("a stranger was let in");
    };
    assert!(why.contains("doesn't know this computer"), "{why}");
    assert!(there.visits().is_empty());
}

#[tokio::test]
async fn a_seal_holds_for_its_own_computer_only() {
    let account = open_account("correct horse").await;
    let (here, _a) = computer(&account, Person::says(&[]));
    let me = here.id();
    let proof = account.services.vault.seal(&proof_text(&me, "Mac", "macos")).unwrap().into_inner();
    let entry = Entry {
        name: "Mac".into(),
        os: "macos".into(),
        seen: 0,
        proof,
    };
    assert!(here.opens(&me, &entry));
    assert!(!here.opens("someone-else", &entry));
    assert!(!here.opens(&me, &Entry { name: "Renamed".into(), ..entry.clone() }));
}

#[cfg(unix)]
#[test]
fn the_key_is_this_users_only() {
    use std::os::unix::fs::PermissionsExt;
    let dir = tempfile::tempdir().unwrap();
    let key = load_or_make_key(dir.path()).unwrap();
    let path = dir.path().join("device.key");
    assert_eq!(std::fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o600);
    // Loosened since: tightened again, and the same key.
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o644)).unwrap();
    assert_eq!(load_or_make_key(dir.path()).unwrap().public(), key.public());
    assert_eq!(std::fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o600);
    // Not a key: replaced by a new one.
    std::fs::write(&path, b"short").unwrap();
    assert_ne!(load_or_make_key(dir.path()).unwrap().public(), key.public());
    assert_eq!(std::fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o600);
}

#[tokio::test(flavor = "multi_thread")]
async fn the_files_there_come_over_the_terminals_link() {
    let account = open_account("correct horse").await;
    let (here, _a) = computer(&account, Person::says(&[]));
    let (there, _b) = computer(&account, Person::says(&[PromptAnswer::Accept]));
    there.set_allowed(true).await.unwrap();
    there.refresh().await.unwrap();
    here.refresh().await.unwrap();
    here.learn(there.address().await.unwrap());
    let terminal = here.shell(&there.id(), SIZE, None, Arc::new(Screen::default())).await.unwrap();
    let files = terminal.files().await.expect("the other computer shares its files");

    let place = tempfile::tempdir().unwrap();
    let dir = place.path().to_string_lossy().into_owned();
    assert!(!files.home().await.unwrap().is_empty());
    files.mkdir(&format!("{dir}/notes")).await.unwrap();
    files.write(&format!("{dir}/notes/a.txt"), b"hello there").await.unwrap();
    assert_eq!(files.read(&format!("{dir}/notes/a.txt"), 1024).await.unwrap(), b"hello there");
    assert!(files.read(&format!("{dir}/notes/a.txt"), 4).await.is_err(), "over the limit");

    // Bigger than one frame, both ways.
    let big: Vec<u8> = (0..3_000_000u32).map(|i| (i % 251) as u8).collect();
    let local = tempfile::tempdir().unwrap();
    std::fs::write(local.path().join("big"), &big).unwrap();
    files.upload(&local.path().join("big"), &format!("{dir}/big")).await.unwrap();
    files.download(&format!("{dir}/big"), &local.path().join("back")).await.unwrap();
    assert_eq!(std::fs::read(local.path().join("back")).unwrap(), big);

    files.rename(&format!("{dir}/notes/a.txt"), &format!("{dir}/notes/b.txt")).await.unwrap();
    let mut names: Vec<_> = files.list(&format!("{dir}/notes")).await.unwrap().into_iter().map(|e| e.name).collect();
    names.sort();
    assert_eq!(names, ["b.txt"]);
    let stat = files.stat(&format!("{dir}/notes")).await.unwrap();
    assert!(stat.is_dir);
    assert_eq!(stat.permissions.as_deref().map(str::len), Some(9));
    let hits = files.search(&dir, "b.tx", false, true, 10).await.unwrap();
    assert!(hits.iter().any(|hit| hit.path.ends_with("notes/b.txt")), "{hits:?}");
    // Without a leading slash, a path starts in the home folder, as over SFTP.
    let home = files.home().await.unwrap();
    let from_home = files.list(".").await.unwrap();
    assert!(from_home.iter().all(|entry| entry.path.starts_with(&home)), "{from_home:?}");
    let missing = files.read(&format!("{dir}/nothing"), 10).await.err().unwrap();
    assert!(missing.to_string().contains("No such file"), "{missing}");

    // A write leaves nothing beside the file, and keeps its permissions.
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        let script = place.path().join("notes/run.sh");
        std::fs::write(&script, b"old").unwrap();
        std::fs::set_permissions(&script, std::fs::Permissions::from_mode(0o750)).unwrap();
        files.write(&script.to_string_lossy(), b"new").await.unwrap();
        assert_eq!(std::fs::read(&script).unwrap(), b"new");
        assert_eq!(std::fs::metadata(&script).unwrap().permissions().mode() & 0o777, 0o750);
        let mut left: Vec<_> = std::fs::read_dir(place.path().join("notes")).unwrap().map(|e| e.unwrap().file_name()).collect();
        left.sort();
        assert_eq!(left, ["b.txt", "run.sh"]);
    }

    // A folder only the user may look into, as for a pasted picture.
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        files.chmod(&format!("{dir}/notes"), 0o700).await.unwrap();
        assert_eq!(std::fs::metadata(place.path().join("notes")).unwrap().permissions().mode() & 0o777, 0o700);
        assert!(files.chmod(&format!("{dir}/nothing"), 0o700).await.is_err());
    }

    files.remove(&format!("{dir}/notes"), true).await.unwrap();
    assert!(!place.path().join("notes").exists());

    // The files go with the terminal.
    terminal.close().await;
    until("the terminal there to end", || there.visits().is_empty()).await;
    assert!(files.list(&dir).await.is_err());
}

#[test]
fn an_older_somme_says_nothing_about_files() {
    let answer: wire::Answer = serde_json::from_str(r#"{"answer":"yes","hooks":true}"#).unwrap();
    assert_eq!(answer, wire::Answer::Yes { hooks: true, files: false });
}

/// A desk with one question on it.
struct OneQuestion {
    news: Mutex<news::News>,
    changes: tokio::sync::watch::Sender<u64>,
    heard: Mutex<Vec<(news::Say, String)>>,
}

impl OneQuestion {
    fn new() -> Arc<Self> {
        let ask = |id, letters| news::Question { id, who: "An agent".into(), script: "x".repeat(letters), ..Default::default() };
        Arc::new(Self {
            news: Mutex::new(news::News { asks: vec![ask(7, news::MOST_SCRIPT), ask(8, news::MOST_SCRIPT + 5)], runs: vec![serde_json::json!({"status": "running"})] }),
            changes: tokio::sync::watch::channel(0).0,
            heard: Mutex::default(),
        })
    }
}

#[async_trait]
impl Desk for OneQuestion {
    fn news(&self) -> news::News {
        self.news.lock().clone()
    }

    fn changes(&self) -> tokio::sync::watch::Receiver<u64> {
        self.changes.subscribe()
    }

    async fn say(&self, what: news::Say, from: &str) -> std::result::Result<(), String> {
        self.heard.lock().push((what.clone(), from.to_owned()));
        let news::Say::Answer { id, .. } = what else { return Err("There is no such run.".into()) };
        self.news.lock().asks.retain(|ask| ask.id != id);
        self.changes.send_modify(|count| *count += 1);
        Ok(())
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_phone_sees_what_waits_and_answers_it_after_an_always() {
    let account = open_account("correct horse").await;
    let (phone, _a) = computer(&account, Person::says(&[]));
    let person = Person::says(&[PromptAnswer::Accept, PromptAnswer::Answers(vec!["always".into()])]);
    let (there, _b) = computer(&account, person.clone());
    let desk = OneQuestion::new();
    there.set_desk(desk.clone());
    there.set_allowed(true).await.unwrap();
    there.refresh().await.unwrap();
    phone.refresh().await.unwrap();
    phone.learn(there.address().await.unwrap());
    let id = there.id();

    // Nobody there is asked, and a yes for one time is not enough.
    assert!(matches!(phone.watch(&id, |_| {}).await, Err(news::NoNews::Asks)));
    assert_eq!(person.times_asked(), 0);
    phone.open_there(&id, true).await.unwrap();
    assert!(matches!(phone.watch(&id, |_| {}).await, Err(news::NoNews::Asks)));
    there.once.lock().clear();
    phone.open_there(&id, true).await.unwrap();

    let told = Arc::new(Mutex::new(Vec::new()));
    let heard = told.clone();
    let watch = phone.watch(&id, move |one| heard.lock().push(one)).await.unwrap_or_else(|no| panic!("{no:?}"));
    let first = told.lock()[0].clone();
    let news::Told::News(first) = first else { panic!("{first:?}") };
    assert_eq!((first.asks[0].id, first.runs.len()), (7, 1));
    assert!(!first.asks[0].cut && first.asks[0].script.len() == news::MOST_SCRIPT);
    assert!(first.asks[1].cut);
    assert_eq!(first.asks[1].script.chars().count(), news::MOST_SCRIPT + 2);

    // A yes to what the phone could not show whole, or never heard of, does
    // not even reach the desk. A no does.
    for (id, why) in [(8, "too long"), (99, "answered already")] {
        watch.say(news::Say::Answer { id, allow: true }).unwrap();
        until("the refusal", || told.lock().len() == 2).await;
        assert!(matches!(told.lock().pop(), Some(news::Told::Done(Some(said))) if said.contains(why)));
    }
    assert!(desk.heard.lock().is_empty());
    watch.say(news::Say::Answer { id: 8, allow: false }).unwrap();
    until("the no, and one question left", || told.lock().len() == 3).await;
    assert!(matches!(&told.lock()[2], news::Told::News(news) if news.asks.len() == 1));
    told.lock().truncate(1);
    desk.heard.lock().clear();

    watch.say(news::Say::Answer { id: 7, allow: true }).unwrap();
    until("the answer, and the question gone", || told.lock().len() == 3).await;
    assert_eq!(told.lock()[1], news::Told::Done(None));
    assert!(matches!(&told.lock()[2], news::Told::News(news) if news.asks.is_empty()));
    assert_eq!(desk.heard.lock()[0], (news::Say::Answer { id: 7, allow: true }, phone.name().to_owned()));
    watch.say(news::Say::Stop { run: "x".into() }).unwrap();
    until("why not", || told.lock().len() == 4).await;
    assert_eq!(told.lock()[3], news::Told::Done(Some("There is no such run.".into())));

    // Told to ask again, the phone hears no more and is not obeyed.
    there.forget(&phone.id()).unwrap();
    let _ = watch.say(news::Say::Answer { id: 7, allow: true });
    until("the link to end", || told.lock().last() == Some(&news::Told::Gone)).await;
    assert_eq!(desk.heard.lock().len(), 2);
    assert!(matches!(phone.watch(&id, |_| {}).await, Err(news::NoNews::Asks)));
}
