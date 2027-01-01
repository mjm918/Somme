//! Tells the user's phones when something on this computer needs them and
//! nobody sits here. The phone may be put away, so it goes through Somme's
//! server, which hears no more than that something happened.

use std::time::{Duration, Instant};

use somme_application::ports::{About, CloudAlert};

use crate::state;

/// Apple's push is not set up yet, so phones get no alerts. Until it is, the
/// server is told nothing. The phone app has the same switch: `_ready` in
/// `app/lib/phone/alerts.dart`.
const READY: bool = false;
/// Nobody touched this computer for this long: its user is elsewhere.
const AWAY: Duration = Duration::from_secs(60);
/// A question is left to whoever sits here for this long.
const PATIENCE: Duration = Duration::from_secs(30);
/// A shorter command is no news.
const LONG: Duration = Duration::from_secs(60);

/// Something waits for the user's yes, as long as `waits` says so.
pub fn asked(waits: impl Fn() -> bool + Send + 'static) {
    if !tells() {
        return;
    }
    somme_core::runtime::handle().spawn(async move {
        let since = Instant::now();
        while waits() {
            if wants_phone(untouched(), since.elapsed()) {
                return tell(About::Ask, Duration::ZERO).await;
            }
            tokio::time::sleep(Duration::from_secs(2)).await;
        }
    });
}

fn wants_phone(untouched: Duration, waited: Duration) -> bool {
    untouched >= AWAY || waited >= PATIENCE
}

pub fn run_failed() {
    if tells() && untouched() >= AWAY {
        somme_core::runtime::handle().spawn(tell(About::Failed, Duration::ZERO));
    }
}

pub fn command_ended(took: Duration) {
    if took >= LONG && tells() && untouched() >= AWAY {
        somme_core::runtime::handle().spawn(tell(About::Ended, took));
    }
}

/// Not while alerts are off. A phone has nobody to tell, a test tells nobody,
/// and before Somme has started there is no account to tell of.
fn tells() -> bool {
    READY && !somme_core::phone::PHONE && !state::test_mode() && state::app().is_ok()
}

async fn tell(about: About, took: Duration) {
    let Ok(app) = state::app() else { return };
    let sync = app.services.sync.clone();
    if !sync.account().signed_in {
        return;
    }
    let devices = &app.services.devices;
    let alert = CloudAlert { about, name: devices.name().to_owned(), on: devices.id(), seconds: u32::try_from(took.as_secs()).unwrap_or(u32::MAX) };
    match somme_core::runtime::io(async move { sync.alert(&alert).await }).await {
        Ok(phones) => tracing::debug!(phones, "phones were told"),
        // It is a courtesy: the question and the run show here all the same.
        Err(err) => tracing::warn!(%err, "no phone was told"),
    }
}

/// How long ago someone last touched this computer's keys or mouse.
#[cfg(target_os = "macos")]
fn untouched() -> Duration {
    #[link(name = "CoreGraphics", kind = "framework")]
    unsafe extern "C" {
        fn CGEventSourceSecondsSinceLastEventType(state: i32, event: u32) -> f64;
    }
    // Any kind of event, from any source in the user's session.
    // SAFETY: it takes two numbers and gives one.
    let seconds = unsafe { CGEventSourceSecondsSinceLastEventType(0, u32::MAX) };
    Duration::try_from_secs_f64(seconds).unwrap_or_default()
}

#[cfg(windows)]
fn untouched() -> Duration {
    #[repr(C)]
    struct LastInput {
        size: u32,
        tick: u32,
    }
    #[link(name = "user32")]
    unsafe extern "system" {
        fn GetLastInputInfo(last: *mut LastInput) -> i32;
    }
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetTickCount() -> u32;
    }
    let mut last = LastInput { size: 8, tick: 0 };
    // SAFETY: `last` is laid out as Windows wants it and lives through the call.
    if unsafe { GetLastInputInfo(&raw mut last) } == 0 {
        return Duration::ZERO;
    }
    // SAFETY: it takes nothing and gives a number, which starts again at 0
    // every 49 days, as the tick above does.
    Duration::from_millis(unsafe { GetTickCount() }.wrapping_sub(last.tick).into())
}

/// Linux has no one way to tell. Only a question that waits long goes out.
#[cfg(not(any(target_os = "macos", windows)))]
fn untouched() -> Duration {
    Duration::ZERO
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_question_goes_to_the_phone_when_nobody_is_here_or_answers() {
        let secs = Duration::from_secs;
        assert!(!wants_phone(secs(5), secs(0)));
        assert!(!wants_phone(secs(59), secs(29)));
        assert!(wants_phone(secs(60), secs(0)));
        assert!(wants_phone(secs(5), secs(30)));
    }

    #[test]
    fn this_computer_knows_when_it_was_touched() {
        // A machine that builds may not have been touched for days.
        assert!(untouched() < secs_of_a_year());
    }

    fn secs_of_a_year() -> Duration {
        Duration::from_secs(366 * 24 * 3600)
    }
}
