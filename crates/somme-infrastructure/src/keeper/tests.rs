//! Real shells, a real keeper on a thread, and a Somme that goes away
//! without a word, as one that is force quit.

use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use somme_application::ports::{OutputSink, PtyGateway, Replay, ShellOptions, TermSize, Terminal};

use super::{How, KeptPtyGateway, Place};

const SIZE: TermSize = TermSize { cols: 80, rows: 24 };

#[derive(Default)]
struct Seen {
    live: Mutex<Vec<u8>>,
    past: Mutex<Vec<Replay>>,
    closed: Mutex<Option<Option<String>>>,
}

impl OutputSink for Seen {
    fn data(&self, bytes: &[u8]) {
        self.live.lock().unwrap().extend_from_slice(bytes);
    }

    fn closed(&self, reason: Option<String>) {
        *self.closed.lock().unwrap() = Some(reason);
    }

    fn replay(&self, piece: Replay) {
        self.past.lock().unwrap().push(piece);
    }
}

impl Seen {
    fn live(&self) -> String {
        String::from_utf8_lossy(&self.live.lock().unwrap()).into_owned()
    }

    /// What was printed before, as one text.
    fn past(&self) -> String {
        let past = self.past.lock().unwrap();
        let bytes: Vec<u8> = past.iter().flat_map(|piece| if let Replay::Output { bytes, .. } = piece { bytes.clone() } else { Vec::new() }).collect();
        String::from_utf8_lossy(&bytes).into_owned()
    }

    fn is_live(&self) -> bool {
        matches!(self.past.lock().unwrap().last(), Some(Replay::Live { .. }))
    }
}

fn until(what: &str, done: impl Fn() -> bool) {
    let began = Instant::now();
    while !done() {
        assert!(began.elapsed() < Duration::from_secs(20), "waited too long for {what}");
        std::thread::sleep(Duration::from_millis(10));
    }
}

/// Somme, with a keeper on a thread of this test.
fn somme(dir: &Path) -> KeptPtyGateway {
    KeptPtyGateway::new(Place::new(dir, "1.0.0"), How::Thread, || true)
}

fn run<T>(work: impl Future<Output = T>) -> T {
    tokio::runtime::Builder::new_current_thread().build().unwrap().block_on(work)
}

fn open(somme: &KeptPtyGateway, dir: &Path) -> (Arc<dyn Terminal>, Arc<Seen>) {
    let seen = Arc::new(Seen::default());
    let options = ShellOptions { dir: Some(dir), marks: Some("tok"), ..ShellOptions::default() };
    (somme.spawn(SIZE, options, seen.clone()).unwrap(), seen)
}

/// As a force quit does: the link ends, and nothing is said.
fn vanish(terminal: &Arc<dyn Terminal>) -> String {
    let id = terminal.kept().expect("the shell is kept").to_owned();
    super::client::cut(&id);
    id
}

#[test]
fn a_shell_goes_on_after_somme_is_gone() {
    let dir = tempfile::tempdir_in("/tmp").unwrap();
    let first = somme(dir.path());
    let (terminal, seen) = open(&first, dir.path());
    // Longer than Somme stays: it must end while no one is there.
    run(terminal.write(b"echo be''fore; sleep 2; echo af''ter\r")).unwrap();
    until("the first line", || seen.live().contains("before"));
    assert!(first.waiting().is_empty(), "one that shows is not waiting");
    let id = vanish(&terminal);

    let second = somme(dir.path());
    until("the shell to wait", || second.waiting() == [id.clone()]);
    std::thread::sleep(Duration::from_secs(3));
    let back = Arc::new(Seen::default());
    let again = second.resume(&id, back.clone()).unwrap();
    until("its past", || back.is_live());
    let past = back.past();
    assert!(past.contains("before") && past.contains("after"), "{past:?}");
    let pieces = back.past.lock().unwrap().clone();
    let Replay::Begin { marks, .. } = &pieces[0] else { panic!("no beginning") };
    assert_eq!(marks.as_deref(), Some("tok"));
    assert_eq!(pieces[1], Replay::Size(SIZE));

    // It takes keys, and knows its folder.
    run(again.write(b"cd / && echo st''ill\r")).unwrap();
    until("the shell to answer", || back.live().contains("still"));
    until("the new folder", || again.cwd().as_deref() == Some(Path::new("/")));
    // Only one Somme at a time.
    assert!(second.resume(&id, Arc::new(Seen::default())).is_err());

    run(again.close());
    until("the end", || back.closed.lock().unwrap().is_some());
    assert!(second.waiting().is_empty());
}

#[test]
fn a_screen_written_down_and_a_memo_come_back() {
    let dir = tempfile::tempdir_in("/tmp").unwrap();
    let first = somme(dir.path());
    let (terminal, seen) = open(&first, dir.path());
    run(terminal.write(b"echo o''ld\r")).unwrap();
    until("the first line", || seen.live().contains("old"));
    std::thread::sleep(Duration::from_millis(500));
    let at = seen.live.lock().unwrap().len() as u64;
    terminal.keep_screen(at, SIZE, b"SCREEN");
    terminal.keep_memo("a memo");
    run(terminal.write(b"echo n''ew\r")).unwrap();
    until("the next line", || seen.live().contains("new"));
    let id = vanish(&terminal);

    let second = somme(dir.path());
    until("the shell to wait", || !second.waiting().is_empty());
    let back = Arc::new(Seen::default());
    second.resume(&id, back.clone()).unwrap();
    until("its past", || back.is_live());
    let past = back.past.lock().unwrap();
    assert!(matches!(&past[0], Replay::Begin { memo: Some(memo), .. } if memo == "a memo"));
    assert!(past.iter().any(|piece| matches!(piece, Replay::Screen { bytes, .. } if bytes == b"SCREEN")));
    drop(past);
    assert!(back.past().contains("new") && !back.past().contains("old"), "{:?}", back.past());
    super::client::cut(&id);
    second.end_all();
    assert!(second.waiting().is_empty());
}

#[test]
fn how_a_shell_ended_waits_for_the_next_somme() {
    let dir = tempfile::tempdir_in("/tmp").unwrap();
    let first = somme(dir.path());
    let (terminal, seen) = open(&first, dir.path());
    run(terminal.write(b"echo re''ady; sleep 1; echo do''ne; exit 3\r")).unwrap();
    until("the first line", || seen.live().contains("ready"));
    let id = vanish(&terminal);
    std::thread::sleep(Duration::from_secs(2));

    let second = somme(dir.path());
    let back = Arc::new(Seen::default());
    second.resume(&id, back.clone()).unwrap();
    until("the end", || back.closed.lock().unwrap().is_some());
    assert!(back.past().contains("done"));
    assert_eq!(*back.closed.lock().unwrap(), Some(Some("shell exited with code 3".to_owned())));
    assert!(second.waiting().is_empty());
}

#[test]
fn an_older_keeper_still_gives_its_shells_back() {
    let dir = tempfile::tempdir_in("/tmp").unwrap();
    let old = KeptPtyGateway::new(Place::new(dir.path(), "0.9.0"), How::Thread, || true);
    let (terminal, seen) = open(&old, dir.path());
    run(terminal.write(b"echo o''ld\r")).unwrap();
    until("the first line", || seen.live().contains("old"));
    let id = vanish(&terminal);

    let new = somme(dir.path());
    until("the shell to wait", || new.waiting() == [id.clone()]);
    let back = Arc::new(Seen::default());
    new.resume(&id, back.clone()).unwrap();
    until("its past", || back.is_live());
    assert!(back.past().contains("old"));
    super::client::cut(&id);
    new.end_all();
    assert!(new.waiting().is_empty());
}

#[test]
fn a_shell_that_takes_no_input_comes_back_too() {
    let dir = tempfile::tempdir_in("/tmp").unwrap();
    let first = somme(dir.path());
    let (terminal, seen) = open(&first, dir.path());
    // Raw, so the system keeps what is typed until it is read. No one does.
    run(terminal.write(b"stty raw -echo; echo re''ady; sleep 600\r")).unwrap();
    until("the first line", || seen.live().contains("ready"));
    run(terminal.write(&vec![b'x'; 200_000])).unwrap();
    std::thread::sleep(Duration::from_millis(500));
    let id = vanish(&terminal);

    let second = somme(dir.path());
    until("the shell to wait", || second.waiting() == [id.clone()]);
    let back = Arc::new(Seen::default());
    let again = second.resume(&id, back.clone()).unwrap();
    until("its past", || back.is_live());
    // Another Somme that quits leaves it alone, and closing it works.
    somme(dir.path()).end_all();
    std::thread::sleep(Duration::from_millis(300));
    assert!(back.closed.lock().unwrap().is_none());
    run(again.close());
    until("the end", || back.closed.lock().unwrap().is_some());
}

#[test]
fn copies_of_older_versions_go_when_nothing_runs_from_them() {
    let dir = tempfile::tempdir_in("/tmp").unwrap();
    let shells = dir.path().join("shells");
    for name in ["0.8.0.copy", "0.9.0.copy", "1.0.0.copy"] {
        std::fs::create_dir_all(shells.join(name).join("Contents")).unwrap();
    }
    let runs = somme_apart::hold(&shells.join("0.9.0.lock")).unwrap();
    assert!(runs.is_some());
    somme(dir.path()).waiting();
    assert!(!shells.join("0.8.0.copy").exists(), "nothing runs from it");
    assert!(shells.join("0.9.0.copy").exists(), "a keeper runs from it");
    assert!(shells.join("1.0.0.copy").exists(), "this version's own");
}

#[test]
fn turned_off_a_shell_is_not_kept() {
    let dir = tempfile::tempdir_in("/tmp").unwrap();
    let somme = KeptPtyGateway::new(Place::new(dir.path(), "1.0.0"), How::Thread, || false);
    let (terminal, _seen) = open(&somme, dir.path());
    assert!(terminal.kept().is_none());
    assert!(!dir.path().join("shells").exists());
    run(terminal.close());
}
