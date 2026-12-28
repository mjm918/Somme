//! Two screens of one terminal must show the same, whenever the second one
//! joins, at any size. Most of this runs without a shell or a link: bytes go
//! into one session, and what it passes on goes into the other.

use std::sync::Arc;
use std::time::{Duration, Instant};

use alacritty_terminal::grid::Dimensions as _;
use alacritty_terminal::term::TermMode;
use futures::channel::mpsc;
use somme_application::ports::TermSize;
use somme_domain::Id;

use super::*;
use crate::runtime;
use crate::services::Services;
use crate::settings::{CursorShapeSetting, SettingsStore};
use crate::terminal::frame::{self, BlockPhase};
use crate::terminal::marks::MarkScanner;
use crate::terminal::session::{ScreenRef, SessionWatcher};

struct Quiet;

impl SessionWatcher for Quiet {
    fn changed(&self) {}
    fn event(&self, _event: SessionEvent) {}
    fn clipboard(&self, _text: String) {}
}

pub(in crate::terminal::session) struct Place {
    services: Arc<Services>,
    settings: Arc<SettingsStore>,
    _dir: tempfile::TempDir,
}

pub(in crate::terminal::session) fn place() -> Place {
    runtime::init().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let (events, _) = mpsc::unbounded();
    let services = Arc::new(runtime::block_on(Services::build_at(dir.path().to_owned(), true, events)).unwrap());
    let settings = Arc::new(SettingsStore::load(dir.path()));
    Place { services, settings, _dir: dir }
}

fn wait_for(what: &str, mut ready: impl FnMut() -> bool) {
    let start = Instant::now();
    while !ready() {
        assert!(start.elapsed() < Duration::from_secs(20), "timed out waiting for {what}");
        std::thread::sleep(Duration::from_millis(2));
    }
}

impl Place {
    /// A session that goes nowhere, so a test can play the shell. Its marks
    /// carry `token`.
    fn session(&self, target: SessionTarget, token: &str, blocks: bool, size: GridSize) -> Session {
        let session = Session::open(target, None, self.services.clone(), self.settings.clone(), Arc::new(Quiet));
        wait_for("it to fail", || session.look(|state| matches!(state.status, Status::Failed(_))));
        session.with(|state| {
            state.status = Status::Connected;
            state.blocks = blocks.then(Blocks::default);
            state.scanner = MarkScanner::new(token);
            state.resize(size);
        });
        session
    }

    pub(in crate::terminal::session) fn host(&self, blocks: bool, size: GridSize) -> Session {
        self.session(SessionTarget::Ssh { host_id: Id::nil(), label: "box".into() }, "host", blocks, size)
    }

    /// The other computer's side of a tab it joined.
    fn copy(&self, size: GridSize) -> Session {
        self.session(SessionTarget::Device { id: "there".into(), label: "There".into(), tab: Some(1) }, "copy", true, size)
    }
}

pub(in crate::terminal::session) fn size(columns: usize, lines: usize) -> GridSize {
    GridSize { columns, lines, ..GridSize::default() }
}

fn view(cols: u16, rows: u16) -> TermSize {
    TermSize { cols, rows }
}

fn join(host: &Session, name: &str, view: TermSize) -> (Joined, Feed) {
    let join = Join { name: name.into(), here: "Host".into(), token: "copy".into(), view };
    host.join(join).unwrap_or_else(|why| panic!("{why}"))
}

pub(in crate::terminal::session) fn print(session: &Session, bytes: &[u8]) {
    session.with(|state| state.take_output(bytes.to_vec()));
}

/// What waits, without waiting for more. None at the end.
fn next(feed: &mut Feed) -> Result<Option<ToGuest>, ()> {
    use futures::FutureExt as _;
    feed.next().now_or_never().ok_or(())
}

/// Hands on all that waits, and says how many bytes that was.
fn deliver(feed: &mut Feed, copy: &Session) -> usize {
    let mut all = 0;
    while let Ok(Some(ToGuest::Data(bytes))) = next(feed) {
        print(copy, &bytes);
        feed.sent(bytes.len());
        all += bytes.len();
    }
    all
}

/// All a session shows, in words.
pub(in crate::terminal::session) fn shown(session: &Session) -> String {
    use std::fmt::Write as _;
    session.look(|state| {
        let now = frame::frame(state, 0, CursorShapeSetting::Block, false);
        let mut out = format!(
            "{}x{} blocks={} prompt={} alt={} clicks={} motion={} home={:?} cwd={:?} mode={:?} main={:?}\n",
            now.columns,
            now.lines,
            now.shows_blocks,
            now.at_prompt,
            now.alt_screen,
            now.mouse_clicks,
            now.mouse_motion,
            now.home,
            now.cwd,
            state.mode(),
            state.term.mode(),
        );
        let rows = |out: &mut String, screen: ScreenRef, count: u32| {
            for row in frame::rows(state, screen, 0, count as usize) {
                let _ = writeln!(out, "  {:?}", row.runs);
            }
        };
        if now.shows_blocks {
            for block in &now.blocks {
                let _ = writeln!(
                    out,
                    "{:?} {:?} {:?} exit={} startup={} rows={}",
                    block.command, block.cwd, block.phase, block.exit, block.startup, block.rows
                );
                rows(&mut out, ScreenRef::Block(block.id), block.rows);
            }
        } else {
            rows(&mut out, ScreenRef::Main, now.main_rows);
        }
        if let Some(cursor) = now.cursor {
            let _ = writeln!(out, "cursor {},{} {:?} in a block: {}", cursor.row, cursor.col, cursor.kind, cursor.block.is_some());
        }
        out
    })
}

fn mark(mark: &Mark) -> String {
    String::from_utf8(mark.encode("host")).unwrap()
}

/// A shell's first minutes: a welcome, a few commands, one that fills the
/// screen, a line that was wrong, and one still running.
pub(in crate::terminal::session) fn a_session() -> Vec<u8> {
    let prompt = |exit: i32, cwd: &str| mark(&Mark::Prompt { exit, cwd: Some(cwd.into()) });
    let ran = |command: &str| format!("\x1b[?2004l{}{}", mark(&Mark::Accepted), mark(&Mark::Command(command.into())));
    [
        mark(&Mark::Home("/home/ann".into())),
        mark(&Mark::Path("/bin:/usr/bin".into())),
        "Welcome to box é\r\n\r\n".into(),
        prompt(0, "/home/ann"),
        "$ \x1b[?2004h".into(),
        ran("ls; echo 'a;b' 50%"),
        "one\r\n\x1b[1;34mtwo 日本\x1b[0m\r\nthree and a line much longer than the window is wide, so it runs on\r\n".into(),
        prompt(0, "/home/ann/code"),
        "$ \x1b[?2004h".into(),
        mark(&Mark::Accepted),
        "\r\nsyntax error\r\n".into(),
        prompt(2, "/home/ann/code"),
        "$ \x1b[?2004h".into(),
        ran("top"),
        "starting\r\n\x1b[?1049h\x1b[?25l\x1b[?1002h\x1b[?1006h\x1b[2J\x1b[H\x1b[7mload\x1b[0m\x1b[5;1Hrow \x1b]2;top é\x07".into(),
        "\x1b[2;6r\x1b[6;1H\n\nscrolled\x1b[r\x1b[?1002l\x1b[?1006l\x1b[?25h\x1b[?1049lbye\r\n".into(),
        prompt(1, "/home/ann/code"),
        "$ \x1b[?2004h".into(),
        ran("make"),
        "\x1b[32mok\x1b[0m\r\n\x1b[?2026hhalf \x1b[31mdone\x1b[0m\x1b[?2026l\r[##   ]\r[###  ] 60%".into(),
    ]
    .concat()
    .into_bytes()
}

#[test]
fn whenever_a_computer_joins_it_sees_the_same_from_then_on() {
    let place = place();
    let all = a_session();
    let at = size(50, 12);
    let check = &|blocks: bool, first: usize| {
        for cut in (first..=all.len()).step_by(4) {
            let host = place.host(blocks, at);
            print(&host, &all[..cut]);
            let copy = place.copy(at);
            let (joined, mut feed) = join(&host, "Laptop", view(50, 12));
            deliver(&mut feed, &copy);
            let (there, here) = (shown(&host), shown(&copy));
            assert_eq!(here, there, "just joined, blocks={blocks}, after {cut} bytes: {:?}", String::from_utf8_lossy(&all[..cut]));
            print(&host, &all[cut..]);
            deliver(&mut feed, &copy);
            assert_eq!(shown(&copy), shown(&host), "later, blocks={blocks}, joined after {cut} bytes");
            drop(joined);
        }
    };
    std::thread::scope(|scope| {
        for first in 0..4 {
            scope.spawn(move || check(true, first));
        }
        // One screen for all has less that can go wrong.
        scope.spawn(move || check(false, 1));
    });
}

#[test]
fn both_follow_the_window_in_use() {
    let place = place();
    let all = a_session();
    for cut in (0..=all.len()).step_by(17) {
        let host = place.host(true, size(100, 30));
        let copy = place.copy(size(60, 20));
        print(&host, &all[..cut]);
        let (joined, mut feed) = join(&host, "Laptop", view(60, 20));
        let both = |feed: &mut Feed, columns: usize, lines: usize, here: Option<&str>, there: Option<&str>| {
            deliver(feed, &copy);
            let grid = host.look(|state| (state.size.columns, state.size.lines, state.term().columns(), state.term().screen_lines()));
            assert_eq!(grid, (columns, lines, columns, lines), "cut {cut}");
            assert_eq!(shown(&copy), shown(&host), "cut {cut}, at {columns}x{lines}");
            assert_eq!(host.look(|state| state.sized_for.clone()).as_deref(), there, "cut {cut}");
            assert_eq!(copy.look(|state| state.sized_for.clone()).as_deref(), here, "cut {cut}");
        };
        // Whoever joins is at that window.
        both(&mut feed, 60, 20, None, Some("Laptop"));
        // Typing here takes the size of the window here.
        host.with(|state| state.input(b"x".to_vec()));
        both(&mut feed, 100, 30, Some("Host"), None);
        joined.input(b"y".to_vec());
        both(&mut feed, 60, 20, None, Some("Laptop"));
        // The rest is printed at a size neither had at first.
        joined.resize(view(47, 11));
        print(&host, &all[cut..]);
        both(&mut feed, 47, 11, None, Some("Laptop"));
        // A window too small for anything shows it drawn smaller instead.
        joined.resize(view(7, 2));
        both(&mut feed, 40, 10, None, Some("Laptop"));
        joined.resize(view(60_000, 60_000));
        both(&mut feed, 600, 300, None, Some("Laptop"));
        // The window here changes too.
        host.with(|state| state.resize(size(90, 25)));
        both(&mut feed, 90, 25, Some("Host"), None);
        joined.input(b"z".to_vec());
        both(&mut feed, 600, 300, None, Some("Laptop"));
        drop(joined);
        assert_eq!(host.look(|state| (state.size.columns, state.size.lines, state.is_shared())), (90, 25, false));
        assert_eq!(host.look(|state| state.sized_for.clone()), None);
    }
}

#[test]
fn a_window_here_with_a_new_font_alone_takes_no_lead() {
    let place = place();
    let host = place.host(true, size(100, 30));
    let (joined, _feed) = join(&host, "Laptop", view(60, 20));
    host.with(|state| state.resize(GridSize { cell_width: 9.5, ..size(100, 30) }));
    assert_eq!(host.look(|state| state.size.columns), 60);
    drop(joined);
}

#[test]
fn three_computers_hear_whose_window_it_fits() {
    let place = place();
    let host = place.host(true, size(100, 30));
    let (one, two) = (place.copy(size(60, 20)), place.copy(size(80, 24)));
    let (first, mut to_one) = join(&host, "One", view(60, 20));
    let (second, mut to_two) = join(&host, "Two", view(80, 24));
    let whose = |to_one: &mut Feed, to_two: &mut Feed| {
        deliver(to_one, &one);
        deliver(to_two, &two);
        assert_eq!(shown(&one), shown(&host));
        assert_eq!(shown(&two), shown(&host));
        [&host, &one, &two].map(|session| session.look(|state| state.sized_for.clone()).unwrap_or_else(|| "mine".into()))
    };
    print(&host, &a_session());
    assert_eq!(whose(&mut to_one, &mut to_two), ["Two", "Two", "mine"]);
    first.input(b"a".to_vec());
    assert_eq!(whose(&mut to_one, &mut to_two), ["One", "mine", "One"]);
    // The same size as before, yet another window.
    second.resize(view(60, 20));
    assert_eq!(whose(&mut to_one, &mut to_two), ["Two", "Two", "mine"]);
    assert_eq!(host.look(State::guest_names), ["One", "Two"]);
    drop(second);
    deliver(&mut to_one, &one);
    assert_eq!(shown(&one), shown(&host));
    assert_eq!(one.look(|state| state.sized_for.clone()).as_deref(), Some("Host"));
}

#[test]
fn one_that_reads_too_slowly_gets_the_screen_anew() {
    let place = place();
    let host = place.host(true, size(80, 24));
    let copy = place.copy(size(80, 24));
    print(&host, &a_session());
    let (_joined, mut feed) = join(&host, "Laptop", view(80, 24));
    deliver(&mut feed, &copy);
    // It reads nothing while far more comes than may wait for it.
    let line = [b"0123456789".repeat(7), b"\r\n".to_vec()].concat().repeat(1_000);
    for _ in 0..200 {
        print(&host, &line);
    }
    let waits = feed.line.waiting.load(Ordering::SeqCst);
    assert!(waits < MOST_WAITING + 2 * line.len(), "{waits} bytes wait");
    assert!(feed.line.behind.load(Ordering::SeqCst));
    print(&host, b"the last line");
    let read = deliver(&mut feed, &copy);
    assert!(read > waits, "the screen came after what waited");
    assert!(!feed.line.behind.load(Ordering::SeqCst));
    // As much of the history as is sent, and the end as it is.
    let text = |session: &Session| session.look(State::visible_text);
    assert_eq!(text(&copy), text(&host));
    assert!(text(&copy).contains("the last line"));
    print(&host, b"\r\nand on");
    deliver(&mut feed, &copy);
    assert!(text(&copy).contains("and on"));
    assert_eq!(text(&copy), text(&host));
}

#[test]
fn cleared_there_is_cleared_here() {
    let place = place();
    let host = place.host(true, size(80, 24));
    let copy = place.copy(size(80, 24));
    let (_joined, mut feed) = join(&host, "Laptop", view(80, 24));
    print(&host, &a_session());
    host.with(State::clear_blocks);
    deliver(&mut feed, &copy);
    assert_eq!(shown(&copy), shown(&host));
    assert_eq!(copy.look(|state| state.blocks.as_ref().map(|blocks| blocks.list.len())), Some(1));
    let done = mark(&Mark::Prompt { exit: 0, cwd: None });
    print(&host, format!("{done}{}{}{done}", mark(&Mark::Accepted), mark(&Mark::Command("clear".into()))).as_bytes());
    deliver(&mut feed, &copy);
    assert_eq!(shown(&copy), shown(&host));
}

#[test]
fn a_program_there_can_not_pass_for_the_somme_there() {
    let place = place();
    let host = place.host(true, size(80, 24));
    let copy = place.copy(size(80, 24));
    let (_joined, mut feed) = join(&host, "Laptop", view(80, 24));
    print(&host, &a_session());
    // Without the secret, and with that of the shell's own marks.
    print(&host, &Mark::Fresh.encode("guess"));
    print(&host, &Mark::Fresh.encode("host"));
    print(&host, &Mark::Size { columns: 5, lines: 5, sized_for: None }.encode("host"));
    deliver(&mut feed, &copy);
    assert_eq!(shown(&copy), shown(&host));
    assert_eq!(host.look(|state| state.size.columns), 80);
    assert!(shown(&copy).contains("Welcome"));
}

#[test]
fn what_can_be_joined_and_what_it_says() {
    let place = place();
    let host = place.host(true, size(80, 24));
    print(&host, &a_session());
    let tab = host.look(State::open_tab).unwrap();
    // "make" runs, under the title "top" left behind.
    assert_eq!((tab.title.as_str(), tab.doing.as_deref(), tab.server.as_deref()), ("~/code", Some("make"), Some("box")));
    print(&host, b"\x1b]2;building it\x07");
    assert_eq!(host.look(State::open_tab).unwrap().doing.as_deref(), Some("building it"));
    host.with(|state| state.name = Some("build".into()));
    print(&host, mark(&Mark::Prompt { exit: 0, cwd: None }).as_bytes());
    let tab = host.look(State::open_tab).unwrap();
    assert_eq!((tab.name.as_deref(), tab.doing), (Some("build"), None), "nothing runs at the prompt");

    // Not a tab that is itself joined, and not one that ended.
    let copy = place.copy(size(80, 24));
    assert_eq!(copy.look(State::open_tab), None);
    let (joined, mut feed) = join(&host, "Laptop", view(80, 24));
    host.with(|state| state.closed(Some("bye".into())));
    let mut last = None;
    while let Ok(Some(piece)) = next(&mut feed) {
        last = Some(piece);
    }
    assert_eq!(last, Some(ToGuest::Closed(Some("bye".into()))));
    assert!(host.join(Join { name: "x".into(), here: "y".into(), token: "t".into(), view: view(80, 24) }).is_err());
    drop(joined);

    // Closed here, it is gone there.
    let host = place.host(true, size(80, 24));
    let (_joined, mut feed) = join(&host, "Laptop", view(80, 24));
    drop(host);
    while let Ok(Some(ToGuest::Data(_))) = next(&mut feed) {}
    assert!(matches!(next(&mut feed), Ok(None)));
}

#[test]
fn a_joined_tab_answers_no_questions_and_takes_no_secrets() {
    let place = place();
    let copy = place.copy(size(80, 24));
    let (io, mut asked) = tokio::sync::mpsc::unbounded_channel();
    copy.with(|state| state.io = Some(io));
    print(&copy, &Mark::Ready { cwd: None }.encode("copy"));
    // Where is the cursor, what are you, which color, how big?
    print(&copy, b"\x1b[6n\x1b[c\x1b]11;?\x07\x1b[18t\x1b[14t");
    assert!(asked.try_recv().is_err());
    assert_eq!(copy.with(|state| state.load_secrets("x", &[])), Err(super::super::LoadError::Elsewhere));
    // It says when its window changes, and waits for the size to come back.
    print(&copy, &Mark::Size { columns: 80, lines: 24, sized_for: None }.encode("copy"));
    copy.with(|state| state.resize(size(50, 10)));
    assert!(matches!(asked.try_recv(), Ok(Io::Resize(TermSize { cols: 50, rows: 10 }))));
    assert_eq!(copy.look(|state| state.size.columns), 80);
}

/// A real shell, joined over a real link between two computers of one account.
#[test]
fn a_real_shell_is_shared_over_a_real_link() {
    use crate::devices::tests::{Person, computer_with};
    use somme_application::ports::PromptAnswer;

    let place = place();
    let services = &place.services;
    runtime::block_on(services.vault.setup("correct horse", false)).unwrap();
    let person = Person::says(&[PromptAnswer::Accept, PromptAnswer::Accept, PromptAnswer::Cancel]);
    let (there, _dir) = {
        let _in = runtime::handle().enter();
        computer_with(&services.vault, &services.preferences, person.clone())
    };
    let here = services.devices.clone();
    runtime::block_on(async {
        there.set_allowed(true).await.unwrap();
        there.refresh().await.unwrap();
        here.refresh().await.unwrap();
        here.learn(there.address().await.unwrap());
    });

    let open = |target: SessionTarget, at: GridSize| {
        let session = Session::open(target, None, services.clone(), place.settings.clone(), Arc::new(Quiet));
        session.with(|state| state.resize(at));
        session
    };
    let host = open(SessionTarget::Local, size(100, 30));
    let at_prompt = |session: &Session| session.look(State::at_prompt);
    wait_for("the shell's first prompt", || at_prompt(&host));
    host.with(|state| state.run("echo before; tput cols"));
    let done = |session: &Session, command: &str| {
        session.look(|state| {
            let now = frame::frame(state, 0, CursorShapeSetting::Block, false);
            let block = now.blocks.iter().find(|block| block.command == command && block.phase == BlockPhase::Done)?;
            now.at_prompt.then(|| frame::block_text(state, block.id).unwrap_or_default())
        })
    };
    wait_for("the first command", || done(&host, "echo before; tput cols").is_some());
    let open_tabs = Arc::new(parking_lot::Mutex::new(vec![(7u64, host.clone())]));
    let tabs = open_tabs.clone();
    there.set_tabs(Box::new(move || tabs.lock().clone()));

    // Nobody there is asked behind their back.
    let there_id = there.id();
    let list = |ask: bool| runtime::block_on(here.open_there(&there_id, ask));
    assert_eq!(list(false).unwrap(), crate::devices::OpenThere::Asks);
    assert_eq!(person.times_asked(), 0);
    let crate::devices::OpenThere::Tabs(tabs) = list(true).unwrap() else { panic!("not let in") };
    assert_eq!(person.times_asked(), 1);
    assert_eq!(tabs.iter().map(|tab| tab.id).collect::<Vec<_>>(), [7]);

    // The yes to the list is good for one of its tabs.
    let target = || SessionTarget::Device { id: there_id.clone(), label: "There".into(), tab: Some(7) };
    let copy = open(target(), size(70, 20));
    wait_for("the same screen here", || at_prompt(&copy) && done(&copy, "echo before; tput cols").as_deref() == Some("before\n100"));
    assert_eq!(person.times_asked(), 1);
    wait_for("the size of the window here", || shown(&copy) == shown(&host) && copy.look(|state| state.size.columns) == 70);
    assert_eq!(there.visits().iter().map(|visit| visit.tab).collect::<Vec<_>>(), [Some(7)]);

    // Typed here, it runs there, at the size of the window here.
    copy.with(|state| state.run("echo from the copy; tput cols"));
    wait_for("a command from here", || done(&host, "echo from the copy; tput cols").as_deref() == Some("from the copy\n70"));
    wait_for("its output here", || shown(&copy) == shown(&host));
    // And the other way.
    host.with(|state| state.run("echo from the host; tput cols"));
    wait_for("a command from there", || done(&copy, "echo from the host; tput cols").as_deref() == Some("from the host\n100"));
    wait_for("both the same", || shown(&copy) == shown(&host));
    // A program that fills the screen.
    host.with(|state| state.run("printf '\\033[?1049h\\033[2J\\033[3;5Hfull'; read x; printf '\\033[?1049l'; echo got $x"));
    let fills = |session: &Session| session.look(|state| state.mode().contains(TermMode::ALT_SCREEN) && state.visible_text().contains("full"));
    wait_for("the program's screen", || fills(&copy) && fills(&host));
    assert_eq!(shown(&copy), shown(&host));
    copy.with(|state| state.input(b"abc\r".to_vec()));
    wait_for("the program to end", || at_prompt(&host) && at_prompt(&copy));
    wait_for("both the same after it", || shown(&copy) == shown(&host));
    assert!(shown(&host).contains("got abc"), "{}", shown(&host));

    // Files come over the same link, since the shell runs there.
    let files = runtime::block_on(copy.disk());
    assert!(files.is_some());

    // Left here, it goes on there.
    drop(copy);
    wait_for("the visit to end", || there.visits().is_empty());
    wait_for("the size of the window there", || !host.look(State::is_shared));
    host.with(|state| state.run("echo still; tput cols"));
    wait_for("a command after that", || done(&host, "echo still; tput cols").as_deref() == Some("still\n100"));

    // The yes was for one time, so the person is asked again; then said no.
    let copy = open(target(), size(70, 20));
    wait_for("a second visit", || at_prompt(&copy));
    assert_eq!(person.times_asked(), 2);
    // Ended there, it says so here, and the shell goes on.
    there.end_visit(there.visits()[0].id);
    wait_for("the end", || copy.look(|state| matches!(&state.status, Status::Closed(Some(why)) if why.ends_with("ended it."))));
    assert!(host.look(State::is_running));
    copy.with(State::connect);
    wait_for("a no", || copy.look(|state| matches!(&state.status, Status::Failed(why) if why.contains("said no"))));

    // From now on without asking. A tab that isn't open is no way in.
    there.approve_for_test(&here.id());
    assert!(matches!(list(false).unwrap(), crate::devices::OpenThere::Tabs(tabs) if tabs.len() == 1));
    let gone = open(SessionTarget::Device { id: there_id.clone(), label: "There".into(), tab: Some(99) }, size(70, 20));
    wait_for("no such tab", || gone.look(|state| matches!(&state.status, Status::Failed(why) if why.contains("closed"))));
    // The tab is closed there.
    copy.with(State::connect);
    wait_for("a third visit", || at_prompt(&copy));
    open_tabs.lock().clear();
    drop(host);
    wait_for("the tab to go", || copy.look(|state| matches!(&state.status, Status::Closed(Some(why)) if why.contains("was closed on"))));
}
