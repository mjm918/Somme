//! Shells a Linux server holds, against a real sshd: `scripts/keep-test.sh`
//! starts one in Docker and runs these. Between Somme and the server stands a
//! small go-between, which can cut the connection, or let nothing through any
//! more without a word, as a phone does that was put away.

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use async_trait::async_trait;
use somme_application::ports::*;
use somme_infrastructure::ssh::RusshGateway;
use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::Notify;
use zeroize::Zeroizing;

const SIZE: TermSize = TermSize { cols: 80, rows: 24 };
const TOKEN: &str = "t0k3n";

struct Way {
    port: u16,
    frozen: Arc<AtomicBool>,
    cut: Arc<Notify>,
    /// Bytes that went through, both ways together, and how many may in a
    /// second. 0: as many as can.
    went: Arc<AtomicU64>,
    speed: Arc<AtomicU64>,
}

/// The server in Docker, as `127.0.0.1:<port>`.
fn server() -> String {
    std::env::var("SOMME_KEEP_TEST_SERVER").expect("scripts/keep-test.sh gives it")
}

impl Way {
    async fn new() -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        // As a phone has it.
        somme_infrastructure::ssh::squeeze(true);
        let way =
            Self { port: listener.local_addr().unwrap().port(), frozen: Arc::default(), cut: Arc::default(), went: Arc::default(), speed: Arc::default() };
        let (frozen, cut, went, speed) = (way.frozen.clone(), way.cut.clone(), way.went.clone(), way.speed.clone());
        tokio::spawn(async move {
            while let Ok((here, _)) = listener.accept().await {
                let there = TcpStream::connect(server()).await.unwrap();
                let (from_here, to_here) = here.into_split();
                let (from_there, to_there) = there.into_split();
                for (mut from, mut to) in [(from_here, to_there), (from_there, to_here)] {
                    // Frozen for good: only this connection, not the next one.
                    let (frozen, cut, went, speed) = (frozen.clone(), cut.clone(), went.clone(), speed.clone());
                    tokio::spawn(async move {
                        let mut piece = vec![0; 16 * 1024];
                        loop {
                            let read = tokio::select! {
                                read = from.read(&mut piece) => read.unwrap_or(0),
                                () = cut.notified() => 0,
                            };
                            if frozen.load(Ordering::SeqCst) {
                                std::future::pending::<()>().await;
                            }
                            went.fetch_add(read as u64, Ordering::Relaxed);
                            let most = speed.load(Ordering::Relaxed);
                            if most > 0 {
                                tokio::time::sleep(Duration::from_secs_f64(read as f64 / most as f64)).await;
                            }
                            if read == 0 || to.write_all(&piece[..read]).await.is_err() {
                                return;
                            }
                        }
                    });
                }
            }
        });
        way
    }

    /// Both sides see the connection end.
    fn cut(&self) {
        self.cut.notify_waiters();
    }

    /// Nothing gets through any more, and neither side is told.
    async fn freeze(&self) {
        self.frozen.store(true, Ordering::SeqCst);
    }

    fn plan(&self) -> ConnectPlan {
        let key = std::fs::read_to_string(std::env::var("SOMME_KEEP_TEST_KEY").unwrap()).unwrap();
        ConnectPlan {
            hops: vec![Endpoint {
                title: "keep".into(),
                host: "127.0.0.1".into(),
                port: self.port,
                username: std::env::var("SOMME_KEEP_TEST_USER").unwrap_or_else(|_| "ada".into()),
                password: None,
                keys: vec![KeyCredential { label: "test".into(), private_key: Zeroizing::new(key), passphrase: None }],
            }],
        }
    }

    async fn open(&self, person: &Arc<Person>, keep: Keep<'_>, screen: &Arc<Screen>) -> Result<Arc<dyn Terminal>, GatewayError> {
        let ctx = ConnectContext { prompter: person.clone(), verifier: person.clone() };
        RusshGateway.shell(self.plan(), ctx, ServerShell { size: SIZE, marks: Some(TOKEN), root: false, keep }, screen.clone()).await
    }

    async fn run(&self, script: &str) -> String {
        let person = Arc::new(Person::default());
        let ctx = ConnectContext { prompter: person.clone(), verifier: person };
        let out = RusshGateway.run_script(self.plan(), ctx, script, Duration::from_secs(10), 1 << 20).await.unwrap();
        String::from_utf8_lossy(&out.stdout).trim().to_owned()
    }
}

/// Answers every question with `answer`, and remembers it.
struct Person {
    answer: PromptAnswer,
    asked: Mutex<usize>,
    said: Mutex<Option<bool>>,
}

impl Default for Person {
    fn default() -> Self {
        Self { answer: PromptAnswer::Accept, asked: Mutex::default(), said: Mutex::default() }
    }
}

#[async_trait]
impl Prompter for Person {
    async fn ask(&self, _: &str, kind: PromptKind) -> PromptAnswer {
        assert!(matches!(kind, PromptKind::Keep { .. }), "{kind:?}");
        *self.asked.lock().unwrap() += 1;
        self.answer.clone()
    }
}

#[async_trait]
impl HostKeyVerifier for Person {
    async fn verify(&self, _: &str, _: &str, _: u16, _: &ServerKey) -> bool {
        true
    }
}

impl KeepBook for Person {
    fn said(&self, server: &str) -> Option<bool> {
        assert!(server.contains("@127.0.0.1:"), "{server}");
        *self.said.lock().unwrap()
    }

    fn say(&self, _: &str, keeps: bool) {
        *self.said.lock().unwrap() = Some(keeps);
    }
}

#[derive(Default)]
struct Shown {
    /// Everything printed, in order, new or played back.
    all: Vec<u8>,
    goes_on: Option<bool>,
    ages: Vec<Duration>,
    live: Option<(bool, u64)>,
    lost: bool,
    closed: Option<Option<String>>,
}

#[derive(Default)]
struct Screen(Mutex<Shown>);

impl Screen {
    fn text(&self) -> String {
        String::from_utf8_lossy(&self.0.lock().unwrap().all).into_owned()
    }

    async fn until(&self, what: &str, is: impl Fn(&Shown) -> bool) {
        let began = Instant::now();
        while !is(&self.0.lock().unwrap()) {
            assert!(began.elapsed() < Duration::from_secs(20), "no {what}: {:?}", self.text().chars().rev().take(600).collect::<String>().chars().rev().collect::<String>());
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    async fn prints(&self, text: &str) {
        self.until(text, |shown| shown.all.windows(text.len()).any(|piece| piece == text.as_bytes())).await;
    }
}

impl OutputSink for Screen {
    fn data(&self, bytes: &[u8]) {
        self.0.lock().unwrap().all.extend_from_slice(bytes);
    }

    fn closed(&self, reason: Option<String>) {
        self.0.lock().unwrap().closed = Some(reason);
    }

    fn lost(&self, _: String) {
        self.0.lock().unwrap().lost = true;
    }

    fn replay(&self, piece: Replay) {
        let mut shown = self.0.lock().unwrap();
        match piece {
            Replay::Begin { goes_on, marks, .. } => {
                assert_eq!(marks.as_deref(), Some(TOKEN));
                shown.goes_on = Some(goes_on);
                if !goes_on {
                    shown.all.clear();
                }
            }
            Replay::Output { age, bytes } => {
                shown.ages.push(age);
                shown.all.extend(bytes);
            }
            Replay::Live { gap, at } => shown.live = Some((gap, at)),
            Replay::Screen { .. } | Replay::Size(_) => {}
        }
    }
}

/// The server's shell takes the hooks. Plain `sh` does not.
fn hooks() -> bool {
    std::env::var("SOMME_KEEP_TEST_SHELL").is_ok_and(|shell| shell != "sh")
}

/// How a line that says a prompt is there begins.
fn prompt() -> String {
    if hooks() { format!("\x1b]6973;{TOKEN};A;") } else { "$ ".into() }
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs a server: scripts/keep-test.sh"]
async fn asks_once_and_goes_on_after_the_connection_ends() {
    let way = Way::new().await;
    way.run("rm -rf ~/.local/share/somme ~/beat; pkill somme-keep; true").await;
    let (person, screen) = (Arc::new(Person::default()), Arc::new(Screen::default()));
    let terminal = way.open(&person, Keep::Yes(&*person), &screen).await.unwrap();
    assert_eq!((*person.asked.lock().unwrap(), *person.said.lock().unwrap()), (1, Some(true)));
    let kept = terminal.kept().expect("the server holds it").to_owned();
    assert_eq!(terminal.has_hooks(), hooks());
    screen.prints(&prompt()).await;
    assert_eq!(way.run("stat -c %a ~/.local/share/somme/keep ~/.local/share/somme/keep/* ~/.local/share/somme/shells | sort -u").await, "700");

    // A program that takes a while, and the connection is cut in the middle.
    terminal.write(b"for i in $(seq 1 60); do echo line-$i; sleep 0.05; done; echo all-$((40+2))\n").await.unwrap();
    screen.prints("line-5\r\n").await;
    way.cut();
    screen.until("lost connection", |shown| shown.lost).await;
    let seen = screen.0.lock().unwrap().all.len() as u64;
    tokio::time::sleep(Duration::from_secs(2)).await;
    let terminal = way.open(&person, Keep::Resume { kept: &kept, from: Some(seen) }, &screen).await.unwrap();
    screen.prints("all-42").await;
    let text = screen.text();
    {
        let shown = screen.0.lock().unwrap();
        assert_eq!(shown.goes_on, Some(true));
        let (gap, at) = shown.live.unwrap();
        assert!(!gap && at > seen);
        assert!(shown.ages[0] > Duration::from_secs(1), "it knows how long ago: {:?}", shown.ages);
    }
    // Every line once, and in order.
    let lines: Vec<&str> = text.split("line-").skip(1).filter_map(|rest| rest.split_once("\r\n").map(|(n, _)| n)).filter(|n| n.parse::<u8>().is_ok()).collect();
    assert_eq!(lines, (1..=60).map(|n| n.to_string()).collect::<Vec<_>>());

    // An app that was closed knows nothing any more: it gets all of it.
    let whole = Arc::new(Screen::default());
    let again = way.open(&person, Keep::Resume { kept: &kept, from: None }, &whole).await.unwrap();
    whole.until("the end of the replay", |shown| shown.live.is_some()).await;
    assert_eq!(whole.0.lock().unwrap().goes_on, Some(false));
    assert!(whole.text().contains(&prompt()) && whole.text().contains("line-1\r\n") && whole.text().contains("all-42"));
    // It took the shell from the connection before, though that one still lived.
    screen.until("lost connection", |shown| shown.lost).await;
    drop(terminal);
    again.resize(TermSize { cols: 100, rows: 30 }).await.unwrap();
    again.write(b"stty size; pwd\n").await.unwrap();
    whole.prints("30 100\r\n").await;

    // Closing it ends the shell there, and nothing is left to go on with.
    again.close().await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    let gone = way.open(&person, Keep::Resume { kept: &kept, from: None }, &whole).await.err();
    assert!(matches!(gone, Some(GatewayError::Ended)), "{gone:?}");
    assert_eq!(*person.asked.lock().unwrap(), 1, "it asked once");
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs a server: scripts/keep-test.sh"]
async fn a_phone_that_sleeps_stops_nothing() {
    let (asleep, way) = (Way::new().await, Way::new().await);
    let (person, screen) = (Arc::new(Person::default()), Arc::new(Screen::default()));
    let terminal = asleep.open(&person, Keep::Yes(&*person), &screen).await.unwrap();
    let kept = terminal.kept().unwrap().to_owned();
    screen.prints(&prompt()).await;
    // More output than any buffer on the way holds: it fills up, and what
    // prints it has to wait, until the server lets go of the sleeper.
    terminal.write(b"seq 1 900000; echo done > ~/flood; echo flood-$((40+2))\n").await.unwrap();
    screen.prints("\r\n2000\r\n").await;
    asleep.freeze().await;
    let began = Instant::now();
    while way.run("cat ~/flood 2>/dev/null").await != "done" {
        assert!(began.elapsed() < Duration::from_secs(25), "the program waits for a phone that sleeps");
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
    println!("the flood went on after {:?}", began.elapsed());
    let seen = screen.0.lock().unwrap().all.len() as u64;
    // Woken up, it finds out that the connection is dead.
    let woke = Instant::now();
    terminal.check().await;
    screen.until("lost connection", |shown| shown.lost).await;
    println!("found dead after {:?}", woke.elapsed());
    let terminal = way.open(&person, Keep::Resume { kept: &kept, from: Some(seen) }, &screen).await.unwrap();
    screen.prints("flood-42").await;
    let shown = screen.0.lock().unwrap().live;
    // It is too much for the server to keep all: the end of it is there.
    assert!(shown.unwrap().0, "it says that some is missing");
    assert!(screen.text().contains("\r\n900000\r\n"));
    terminal.check().await;
    terminal.write(b"echo alive-$((40+2))\n").await.unwrap();
    screen.prints("alive-42").await;

    // One that no terminal shows any more can be ended.
    drop(terminal);
    let ctx = ConnectContext { prompter: person.clone(), verifier: person.clone() };
    RusshGateway.end_kept(way.plan(), ctx, &kept).await.unwrap();
    let gone = way.open(&person, Keep::Resume { kept: &kept, from: None }, &screen).await.err();
    assert!(matches!(gone, Some(GatewayError::Ended)), "{gone:?}");
    way.run("rm -f ~/flood").await;
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs a server: scripts/keep-test.sh"]
async fn a_shell_that_ended_says_so_and_no_means_no() {
    let way = Way::new().await;
    let (person, screen) = (Arc::new(Person::default()), Arc::new(Screen::default()));
    let terminal = way.open(&person, Keep::Yes(&*person), &screen).await.unwrap();
    let kept = terminal.kept().unwrap().to_owned();
    screen.prints(&prompt()).await;
    // Files work over the same connection.
    let files = terminal.files().await.expect("files beside the shell");
    assert!(files.list(&files.home().await.unwrap()).await.is_ok());
    // It ends while no one looks. The next one is told why.
    terminal.write(b"sleep 1; exit 3\n").await.unwrap();
    tokio::time::sleep(Duration::from_millis(200)).await;
    way.cut();
    tokio::time::sleep(Duration::from_secs(2)).await;
    let late = Arc::new(Screen::default());
    way.open(&person, Keep::Resume { kept: &kept, from: None }, &late).await.unwrap();
    late.until("end", |shown| shown.closed.is_some()).await;
    assert_eq!(late.0.lock().unwrap().closed, Some(Some("exited with code 3".into())));

    // The user says no for this server: a plain shell, and no question again.
    let no = Arc::new(Person { said: Mutex::new(Some(false)), ..Person::default() });
    let plain = Arc::new(Screen::default());
    let terminal = way.open(&no, Keep::Yes(&*no), &plain).await.unwrap();
    assert!(terminal.kept().is_none());
    assert_eq!(terminal.has_hooks(), hooks());
    plain.prints(&prompt()).await;
    assert_eq!(*no.asked.lock().unwrap(), 0);
    terminal.close().await;
}

/// Bytes nothing can pack smaller.
fn noise(len: usize) -> Vec<u8> {
    let mut seed = 0x9e37_79b9_7f4a_7c15_u64;
    let mut out = Vec::with_capacity(len + 8);
    while out.len() < len {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        out.extend_from_slice(&seed.to_le_bytes());
    }
    out.truncate(len);
    out
}

fn digest(bytes: &[u8]) -> String {
    use sha2::Digest as _;
    sha2::Sha256::digest(bytes).iter().map(|byte| format!("{byte:02x}")).collect()
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs a server: scripts/keep-test.sh"]
async fn big_files_come_and_go_whole() {
    let way = Way::new().await;
    way.run(r#"mkdir -p ~/big && cd ~/big && awk 'BEGIN { for (i = 0; i < 400000; i++) printf "2026-12-31 10:%02d:%02d INFO request %d served from cache\n", i / 60 % 60, i % 60, i }' > a.log && chmod 640 a.log && ln -sf a.log link"#).await;
    let person = Arc::new(Person::default());
    let ctx = ConnectContext { prompter: person.clone(), verifier: person };
    let files = RusshGateway.sftp(way.plan(), ctx).await.unwrap();
    let path = format!("{}/big/a.log", files.home().await.unwrap());

    let (before, began) = (way.went.load(Ordering::Relaxed), Instant::now());
    let last = Arc::new(AtomicU64::new(0));
    let told = last.clone();
    let log = files.read_with(&path, u64::MAX / 2, Arc::new(move |came| told.fetch_max(came, Ordering::Relaxed) < came)).await.unwrap();
    let went = way.went.load(Ordering::Relaxed) - before;
    println!("read {} MB in {:?}, {} MB on the way", log.len() / 1_000_000, began.elapsed(), went / 1_000_000);
    assert_eq!(last.load(Ordering::Relaxed), log.len() as u64);
    assert!(went * 3 < log.len() as u64, "it was packed: {went}");
    assert!(way.run("sha256sum ~/big/a.log").await.starts_with(&digest(&log)));

    // One that is stopped, and the connection is still good.
    let stopped = files.read_with(&path, u64::MAX / 2, Arc::new(|came| came < 3_000_000)).await;
    assert!(matches!(stopped, Err(GatewayError::Cancelled)), "{:?}", stopped.map(|bytes| bytes.len()));

    // Saved through a link: the file itself changes, and stays the same one.
    let was = way.run("stat -c '%i %a %U' ~/big/a.log").await;
    let mut new = noise(9_000_000);
    new.extend_from_slice(&log);
    let began = Instant::now();
    files.write(&format!("{}/big/link", files.home().await.unwrap()), &new).await.unwrap();
    println!("wrote {} MB in {:?}", new.len() / 1_000_000, began.elapsed());
    assert!(way.run("sha256sum ~/big/a.log").await.starts_with(&digest(&new)));
    assert_eq!(way.run("stat -c '%i %a %U' ~/big/a.log").await, was);
    assert_eq!(files.read(&path, u64::MAX / 2).await.unwrap(), new);

    // Not allowed: it says so, and sudo may be asked for.
    way.run("chmod 440 ~/big/a.log").await;
    assert!(matches!(files.write(&path, &new).await, Err(GatewayError::PermissionDenied)));
    way.run("chmod 640 ~/big/a.log").await;

    // The connection ends half way. What was there is still there, whole.
    way.speed.store(4_000_000, Ordering::Relaxed);
    let (slow, small) = (files.clone(), noise(12_000_000));
    let place = path.clone();
    let saving = tokio::spawn(async move { slow.write(&place, &small).await });
    tokio::time::sleep(Duration::from_millis(1200)).await;
    way.cut();
    assert!(saving.await.unwrap().is_err());
    way.speed.store(0, Ordering::Relaxed);
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert!(way.run("sha256sum ~/big/a.log").await.starts_with(&digest(&new)));
    assert_eq!(way.run("ls /tmp | grep -c somme").await, "0", "nothing is left over");
    way.run("rm -r ~/big").await;
}
