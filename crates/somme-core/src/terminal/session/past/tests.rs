//! A Somme that comes back must show what the one before it did, and go on
//! from there. No shell runs here: bytes go into one session, and what it
//! hands over is played back into another.

use somme_application::ports::TermSize;
use tokio::sync::mpsc as io_mpsc;

use super::*;
use crate::terminal::blocks::BlockState;
use crate::terminal::session::{Output, Session};
use crate::terminal::session::share::tests::{Place, a_session, place, print, shown, size};

const AT: TermSize = TermSize { cols: 50, rows: 12 };

/// A session with a kept shell, and what it sends that shell.
fn kept(place: &Place) -> (Session, io_mpsc::UnboundedReceiver<Io>) {
    let session = place.host(true, size(50, 12));
    let (io, sent) = io_mpsc::unbounded_channel();
    session.with(|state| {
        state.io = Some(io);
        state.past.kept = true;
        state.past.writes = true;
    });
    (session, sent)
}

/// The Somme that comes back, before it knows anything.
fn back(place: &Place) -> (Session, io_mpsc::UnboundedReceiver<Io>) {
    let (session, sent) = kept(place);
    session.with(|state| state.past.replaying = true);
    (session, sent)
}

fn replay(session: &Session, piece: Replay) {
    session.with(|state| state.on_replay(piece));
}

fn begin(memo: Option<String>) -> Replay {
    Replay::Begin { marks: Some("host".into()), hooks: true, memo, goes_on: false }
}

fn output(bytes: &[u8]) -> Replay {
    Replay::Output { age: Duration::from_secs(60), bytes: bytes.to_vec() }
}

const LIVE: Replay = Replay::Live { gap: false, at: 0 };

fn written_down(sent: &mut io_mpsc::UnboundedReceiver<Io>) -> Vec<u8> {
    std::iter::from_fn(|| sent.try_recv().ok())
        .filter_map(|io| if let Io::Screen { bytes, .. } = io { Some(bytes) } else { None })
        .last()
        .expect("a screen was handed over")
}

#[test]
fn it_shows_the_same_wherever_the_screen_was_written_down() {
    let place = place();
    let all = a_session();
    for cut in (0..=all.len()).step_by(3) {
        let (before, mut sent) = kept(&place);
        // Half of a drawing or a mark waits, as in a real session.
        print(&before, &all[..cut]);
        before.with(State::keep_screen);
        let Ok(screen) = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| written_down(&mut sent))) else {
            // In the middle of a drawing that is held back: a moment later.
            assert!(before.look(|state| state.past.soon), "cut {cut}");
            continue;
        };
        print(&before, &all[cut..]);

        let (after, _sent) = back(&place);
        replay(&after, begin(None));
        replay(&after, Replay::Screen { age: Duration::from_secs(90), size: AT, bytes: screen });
        replay(&after, output(&all[cut..]));
        replay(&after, LIVE);
        assert_eq!(shown(&after), shown(&before), "written down after {cut} bytes");
    }
}

#[test]
fn with_no_screen_the_output_alone_does() {
    let place = place();
    let all = a_session();
    let (before, _sent) = kept(&place);
    print(&before, &all);
    let (after, _sent) = back(&place);
    replay(&after, begin(None));
    replay(&after, Replay::Size(AT));
    replay(&after, output(&all));
    replay(&after, LIVE);
    assert_eq!(shown(&after), shown(&before));
}

#[test]
fn a_question_from_before_is_not_answered_again() {
    let place = place();
    let (after, mut sent) = back(&place);
    replay(&after, begin(None));
    // Where is the cursor, what are you, and which color is this?
    replay(&after, output(b"\x1b[6n\x1b[c\x1b]11;?\x07"));
    replay(&after, LIVE);
    while let Ok(io) = sent.try_recv() {
        assert!(!matches!(io, Io::Write(_)), "typed into the shell");
    }
    print(&after, b"\x1b[6n");
    assert!(matches!(sent.try_recv(), Ok(Io::Write(_))), "one from now is answered");
}

#[test]
fn a_command_ran_when_it_ran() {
    let place = place();
    let (after, _sent) = back(&place);
    replay(&after, begin(None));
    let at = |seconds, mark: Mark| Replay::Output { age: Duration::from_secs(seconds), bytes: mark.encode("host") };
    replay(&after, at(100, Mark::Prompt { exit: 0, cwd: None }));
    replay(&after, at(90, Mark::Accepted));
    replay(&after, at(90, Mark::Command("make".into())));
    replay(&after, at(30, Mark::Prompt { exit: 0, cwd: None }));
    replay(&after, LIVE);
    after.look(|state| {
        let blocks = &state.blocks.as_ref().unwrap().list;
        let make = blocks.iter().find(|block| block.command == "make").unwrap();
        let BlockState::Done { took, .. } = make.state else { panic!("not done") };
        assert!((59..=61).contains(&took.as_secs()), "{took:?}");
    });
}

#[test]
fn loaded_secrets_stay_hidden() {
    let place = place();
    let (before, mut sent) = kept(&place);
    before.with(|state| {
        state.masker.add([("API_KEY", "s3cr3t-value")]);
        state.secrets = Some(LoadedSecrets { label: "Shop".into(), names: vec!["API_KEY".into()] });
        state.keep_memo();
    });
    let Ok(Io::Memo(memo)) = sent.try_recv() else { panic!("no memo") };

    let (after, _sent) = back(&place);
    replay(&after, begin(Some(memo.to_string())));
    replay(&after, output(b"key: s3cr3t-value\r\n"));
    replay(&after, LIVE);
    let shown = shown(&after);
    assert!(!shown.contains("s3cr3t-value") && shown.contains("API_KEY"), "{shown}");
    after.look(|state| assert_eq!(state.secrets.as_ref().unwrap().label, "Shop"));
}

#[test]
fn what_was_cleared_does_not_come_back() {
    let place = place();
    let (before, mut sent) = kept(&place);
    print(&before, &a_session());
    before.with(State::clear_blocks);
    let (after, _sent) = back(&place);
    replay(&after, begin(None));
    replay(&after, Replay::Screen { age: Duration::ZERO, size: AT, bytes: written_down(&mut sent) });
    replay(&after, LIVE);
    assert_eq!(shown(&after), shown(&before));
    assert!(!shown(&after).contains("syntax error"));
}

#[test]
fn a_shell_can_not_draw_for_somme() {
    let place = place();
    let (session, _sent) = kept(&place);
    print(&session, &a_session());
    let was = shown(&session);
    // The shell knows its own secret. A mark that starts the screen anew is
    // still only for what Somme wrote down.
    print(&session, &Mark::Fresh.encode("host"));
    assert_eq!(shown(&session), was);
}

#[test]
fn with_output_missing_a_program_is_made_to_draw_anew() {
    let place = place();
    let sizes = |sent: &mut io_mpsc::UnboundedReceiver<Io>| {
        let mut all: Vec<_> = std::iter::from_fn(|| sent.try_recv().ok())
            .filter_map(|io| if let Io::Resize(size) = io { Some((size.cols, size.rows)) } else { None })
            .collect();
        all.dedup();
        all
    };
    for (gap, expected) in [(true, vec![(60, 14), (60, 15)]), (false, vec![(60, 15)])] {
        let (after, mut sent) = back(&place);
        replay(&after, begin(None));
        replay(&after, Replay::Size(TermSize { cols: 70, rows: 20 }));
        // The window says its size while the past is still played back.
        after.with(|state| state.resize(size(60, 15)));
        assert_eq!(sizes(&mut sent), [], "nothing before it is up to date");
        replay(&after, Replay::Live { gap, at: 9 });
        assert_eq!(sizes(&mut sent), expected);
    }
}

#[test]
fn a_tab_no_one_looked_at_keeps_its_size() {
    let place = place();
    let (after, mut sent) = back(&place);
    replay(&after, begin(None));
    replay(&after, Replay::Size(TermSize { cols: 70, rows: 20 }));
    replay(&after, LIVE);
    let sizes: Vec<_> = std::iter::from_fn(|| sent.try_recv().ok()).filter_map(|io| if let Io::Resize(size) = io { Some(size) } else { None }).collect();
    assert!(sizes.iter().all(|size| *size == TermSize { cols: 70, rows: 20 }), "{sizes:?}");
}

/// The server holds the shell of `session`, and the connection to it ends.
fn lose(session: &Session) {
    session.with(|state| {
        state.past.name = Some("v:id".into());
        state.handle_output(Output::Lost("The connection was lost.".into()));
    });
}

/// It comes back, up to where the server begins to tell.
fn find(session: &Session) -> Option<Resume> {
    session.with(|state| {
        state.status = Status::Connecting;
        let resume = state.past.start();
        state.past.name = Some("v:id".into());
        resume
    })
}

const GOES_ON: Replay = Replay::Begin { marks: None, hooks: true, memo: None, goes_on: true };

#[test]
fn a_connection_that_ends_anywhere_changes_nothing_of_the_screen() {
    let place = place();
    let all = a_session();
    let whole = place.host(true, size(50, 12));
    print(&whole, &all);
    for cut in (0..=all.len()).step_by(7) {
        let session = place.host(true, size(50, 12));
        session.with(|state| state.handle_output(Output::Data(all[..cut].to_vec())));
        let before = shown(&session);
        lose(&session);
        session.look(|state| {
            assert!(state.is_finding() && state.is_held() && !state.is_running(), "cut {cut}");
            assert_eq!(state.kept().as_deref(), Some("v:id"));
        });
        // Only the cursor and the prompt go, as nothing can be typed.
        let text = |shown: String| shown.split("cursor ").next().unwrap_or_default().replace("prompt=true", "prompt=false");
        assert_eq!(text(shown(&session)), text(before), "it stays as it was, cut {cut}");
        assert_eq!(find(&session), Some(Resume { kept: "v:id".into(), from: Some(cut as u64) }));
        replay(&session, GOES_ON);
        // It ends once more, in the middle of telling: what came counts.
        let half = cut + (all.len() - cut) / 2;
        replay(&session, output(&all[cut..half]));
        lose(&session);
        assert_eq!(find(&session).unwrap().from, Some(half as u64));
        replay(&session, GOES_ON);
        replay(&session, output(&all[half..]));
        replay(&session, Replay::Live { gap: false, at: all.len() as u64 });
        assert_eq!(shown(&session), shown(&whole), "cut {cut}");
        session.look(|state| assert!(!state.is_finding() && state.is_held() && state.is_running()));
    }
}

#[test]
fn what_the_server_no_longer_has_comes_again_from_the_start() {
    let place = place();
    let all = a_session();
    let whole = place.host(true, size(50, 12));
    print(&whole, &all);
    let session = place.host(true, size(50, 12));
    print(&session, &all[..all.len() / 2]);
    lose(&session);
    find(&session);
    replay(&session, begin(None));
    replay(&session, output(&all));
    replay(&session, LIVE);
    assert_eq!(shown(&session), shown(&whole), "nothing shows twice");
    // A replay from the start that is cut has no place to go on from.
    lose(&session);
    find(&session);
    replay(&session, begin(None));
    replay(&session, output(&all[..10]));
    lose(&session);
    assert_eq!(find(&session).unwrap().from, None);
}

#[test]
fn trying_again_keeps_what_it_goes_on_with() {
    let place = place();
    let session = place.host(true, size(50, 12));
    session.with(|state| state.handle_output(Output::Data(b"hello".to_vec())));
    lose(&session);
    // Reconnecting fails: this place has no such host.
    session.connect();
    let began = Instant::now();
    while !session.look(|state| matches!(state.status, Status::Failed(_))) {
        assert!(began.elapsed() < Duration::from_secs(5));
        std::thread::sleep(Duration::from_millis(2));
    }
    session.with(|state| {
        assert!(!state.is_finding(), "that is no matter of the connection");
        assert_eq!(state.past.resume, Some(Resume { kept: "v:id".into(), from: Some(5) }));
        // Without a connection it goes on trying.
        state.past.start();
        state.past.failed(true);
        assert!(state.is_finding() && state.past.will_go_on());
    });
}

#[test]
fn a_new_try_before_the_last_one_ended_loses_nothing() {
    let place = place();
    let session = place.host(true, size(50, 12));
    session.with(|state| state.handle_output(Output::Data(b"hello".to_vec())));
    lose(&session);
    let find = || find(&session).map(|resume| resume.from);
    assert_eq!(find(), Some(Some(5)));
    assert_eq!(find(), Some(Some(5)), "no answer came");
    replay(&session, GOES_ON);
    replay(&session, output(b" you"));
    assert_eq!(find(), Some(Some(9)), "a part came");
    // The server had to begin from the start, and was not done.
    replay(&session, begin(None));
    replay(&session, output(b"hel"));
    assert_eq!(find(), Some(None));
}
