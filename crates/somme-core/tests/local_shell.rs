//! A real shell on this computer, driven the way the app drives it.

use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};

use futures::channel::mpsc;
use somme_application::ports::TermSize;
use somme_core::runtime;
use somme_core::services::Services;
use somme_core::settings::{CursorShapeSetting, SettingsStore};
use somme_core::terminal::frame::{self, BlockPhase};
use somme_core::terminal::session::share;
use somme_core::terminal::session::{GridSize, ScreenRef, Session, SessionEvent, SessionTarget, SessionWatcher};

#[derive(Default)]
struct Counter {
    changes: AtomicUsize,
    /// How long commands ran, in seconds, as they ended.
    ended: std::sync::Mutex<Vec<u32>>,
}

impl SessionWatcher for Counter {
    fn changed(&self) {
        self.changes.fetch_add(1, Ordering::Relaxed);
    }

    fn event(&self, event: SessionEvent) {
        if let SessionEvent::CommandEnded { seconds } = event {
            self.ended.lock().unwrap().push(seconds);
        }
    }

    fn clipboard(&self, _text: String) {}
}

fn wait_for(what: &str, limit: Duration, mut ready: impl FnMut() -> bool) {
    let start = Instant::now();
    while !ready() {
        assert!(start.elapsed() < limit, "timed out waiting for {what}");
        std::thread::sleep(Duration::from_millis(40));
    }
}

#[test]
fn a_local_shell_runs_a_command_in_a_block() {
    runtime::init().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let (events, _keep) = mpsc::unbounded();
    let services = Arc::new(runtime::block_on(Services::build_at(dir.path().to_owned(), true, events)).unwrap());
    let settings = Arc::new(SettingsStore::load(dir.path()));
    let watcher = Arc::new(Counter::default());
    let session = Session::open(SessionTarget::Local, Some(dir.path().to_owned()), services, settings, watcher.clone());
    session.with(|state| state.resize(GridSize { columns: 80, lines: 24, ..GridSize::default() }));

    let look = |session: &Session| session.look(|state| frame::frame(state, 0, CursorShapeSetting::Block, true));
    wait_for("the shell's first prompt", Duration::from_secs(20), || look(&session).at_prompt);
    assert!(look(&session).shows_blocks);

    session.with(|state| state.run("echo hello-somme"));
    wait_for("the command to finish", Duration::from_secs(20), || {
        let frame = look(&session);
        frame.at_prompt && frame.blocks.iter().any(|block| block.command == "echo hello-somme" && block.phase == BlockPhase::Done)
    });

    let frame = look(&session);
    let block = frame.blocks.iter().find(|block| block.command == "echo hello-somme").unwrap();
    assert_eq!(block.exit, 0);
    assert!(block.rows >= 1, "{block:?}");
    let rows = session.look(|state| frame::rows(state, ScreenRef::Block(block.id), 0, block.rows as usize));
    let text: String = rows.iter().flat_map(|row| row.runs.iter().map(|run| run.text.as_str())).collect();
    assert_eq!(text.trim(), "hello-somme");
    assert_eq!(session.look(|state| frame::block_text(state, block.id)).as_deref(), Some("hello-somme"));
    assert!(watcher.changes.load(Ordering::Relaxed) > 0);
    assert!(frame.cwd.is_some());

    // Each command says once how long it ran.
    session.with(|state| state.run("sleep 1.2"));
    wait_for("the end of both", Duration::from_secs(20), || watcher.ended.lock().unwrap().len() >= 2);
    assert_eq!(*watcher.ended.lock().unwrap(), [0, 1]);
}

#[test]
fn secrets_load_unseen_and_print_as_their_names() {
    runtime::init().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let (events, _keep) = mpsc::unbounded();
    let services = Arc::new(runtime::block_on(Services::build_at(dir.path().to_owned(), true, events)).unwrap());
    let settings = Arc::new(SettingsStore::load(dir.path()));
    let watcher = Arc::new(Counter::default());
    let session = Session::open(SessionTarget::Local, Some(dir.path().to_owned()), services, settings, watcher);
    session.with(|state| state.resize(GridSize { columns: 100, lines: 24, ..GridSize::default() }));
    let look = |session: &Session| session.look(|state| frame::frame(state, 0, CursorShapeSetting::Block, true));
    wait_for("the shell's first prompt", Duration::from_secs(20), || look(&session).at_prompt);
    let blocks_before = look(&session).blocks.len();

    let value = "p@ss w'rd\"$x`\\ end-42";
    let pairs = vec![("SOMME_TEST_KEY".to_owned(), zeroize::Zeroizing::new(value.to_owned()))];
    session.with(|state| state.load_secrets("test · Production", &pairs)).unwrap();
    std::thread::sleep(Duration::from_millis(500));
    assert_eq!(look(&session).blocks.len(), blocks_before, "loading makes no block");

    let text_of = |session: &Session, command: &str| {
        let frame = look(session);
        let block = frame.blocks.iter().rev().find(|b| b.command == command).unwrap().clone();
        session.look(|state| frame::block_text(state, block.id)).unwrap_or_default()
    };
    let run = |session: &Session, command: &'static str| {
        session.with(|state| state.run(command));
        wait_for(command, Duration::from_secs(20), || {
            let frame = look(session);
            frame.at_prompt && frame.blocks.iter().any(|b| b.command == command && b.phase == BlockPhase::Done)
        });
    };

    // Set, exactly: its length and a byte compare, without printing it.
    run(&session, "printf %s \"$SOMME_TEST_KEY\" | wc -c | tr -d ' '");
    assert_eq!(text_of(&session, "printf %s \"$SOMME_TEST_KEY\" | wc -c | tr -d ' '").trim(), value.len().to_string());
    // Printed, it shows as its name.
    run(&session, "echo \"key=$SOMME_TEST_KEY.\"");
    assert_eq!(text_of(&session, "echo \"key=$SOMME_TEST_KEY.\"").trim(), "key=‹SOMME_TEST_KEY›.");
    // Not in the shell's history.
    run(&session, "fc -ln -5 2>/dev/null | grep -c 6973 || true");
    assert_eq!(text_of(&session, "fc -ln -5 2>/dev/null | grep -c 6973 || true").trim(), "0");

    session.with(|state| state.unload_secrets()).unwrap();
    std::thread::sleep(Duration::from_millis(300));
    run(&session, "echo \"[${SOMME_TEST_KEY-gone}]\"");
    assert_eq!(text_of(&session, "echo \"[${SOMME_TEST_KEY-gone}]\"").trim(), "[gone]");
}

/// Asks for a password like sudo, then runs the command as the same user.
#[cfg(unix)]
const FAKE_SUDO: &str = "#!/bin/sh\nprintf 'Password:'\nstty -echo\nIFS= read -r pass\nstty echo\nprintf '\\n'\nif [ \"$pass\" != \"open sesame\" ]; then\n  echo 'Sorry, try again.'\n  exit 1\nfi\nwhile [ \"${1#-}\" != \"$1\" ]; do shift; done\nexec \"$@\"\n";

#[cfg(unix)]
#[test]
fn an_admin_shell_asks_for_the_password_first_and_keeps_nothing_typed() {
    use std::os::unix::fs::PermissionsExt as _;

    runtime::init().unwrap();
    let dir = tempfile::tempdir().unwrap();
    // A test has no real password to give: a stand-in asks in sudo's place.
    let sudo = dir.path().join("fake-sudo");
    std::fs::write(&sudo, FAKE_SUDO).unwrap();
    std::fs::set_permissions(&sudo, std::fs::Permissions::from_mode(0o755)).unwrap();
    somme_core::terminal::admin::use_test_sudo(Some(sudo));

    let (events, _keep) = mpsc::unbounded();
    let services = Arc::new(runtime::block_on(Services::build_at(dir.path().to_owned(), true, events)).unwrap());
    let settings = Arc::new(SettingsStore::load(dir.path()));
    let session = Session::open_admin(SessionTarget::Local, Some(dir.path().to_owned()), services, settings, Arc::new(Counter::default()));
    session.with(|state| state.resize(GridSize { columns: 80, lines: 24, ..GridSize::default() }));
    let look = |session: &Session| session.look(|state| frame::frame(state, 0, CursorShapeSetting::Block, true));
    let screen = |session: &Session| -> String {
        let rows = session.look(|state| frame::rows(state, ScreenRef::Main, 0, 24));
        rows.iter().map(|row| row.runs.iter().map(|run| run.text.as_str()).collect::<String>()).collect::<Vec<_>>().join("\n")
    };

    // The question shows at once on the plain screen: the view does not wait
    // for the hooks, which load only after the password.
    wait_for("the password question", Duration::from_secs(20), || !look(&session).shows_blocks && screen(&session).contains("Password:"));
    let frame = look(&session);
    assert!(frame.admin);
    assert!(!frame.at_prompt);
    assert_eq!(frame.host_label, "Administrator");
    // No other computer sees it or joins it, not while it asks either.
    assert!(session.look(|state| state.open_tab().is_none()));

    session.with(|state| state.input(b"open sesame\r".to_vec()));
    wait_for("the administrator's first prompt", Duration::from_secs(30), || look(&session).at_prompt);
    assert!(look(&session).shows_blocks);
    assert!(session.look(|state| state.open_tab().is_none()));
    let ask = share::Join { name: "Other Mac".into(), here: "This Mac".into(), token: "t".into(), view: TermSize { cols: 80, rows: 24 } };
    assert!(session.join(ask).is_err(), "an administrator's terminal was joined");
    // Nothing typed was kept, so the password is in no history.
    assert!(session.look(|state| state.history.is_empty()), "typed text was kept");

    // Commands run in blocks as in any terminal, and are remembered by the hooks.
    session.with(|state| state.run("echo as-admin"));
    wait_for("the command to finish", Duration::from_secs(20), || {
        let frame = look(&session);
        frame.at_prompt && frame.blocks.iter().any(|block| block.command == "echo as-admin" && block.phase == BlockPhase::Done)
    });
    let history = session.look(|state| state.history.clone());
    assert!(!history.iter().any(|line| line.contains("open sesame")), "{history:?}");
    somme_core::terminal::admin::use_test_sudo(None);
}
