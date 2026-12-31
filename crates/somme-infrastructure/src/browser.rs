//! Shows a web page, like GitHub's sign-in.

use std::sync::OnceLock;

type Show = Box<dyn Fn(Option<&str>) + Send + Sync>;

static SHOW: OnceLock<Show> = OnceLock::new();

/// Has the app show pages itself. A phone needs this: with another app in
/// front, Somme would be paused and miss the answer to a sign-in, so the
/// page opens inside Somme. `show` gets no page when the last one is done.
pub fn shown_by(show: impl Fn(Option<&str>) + Send + Sync + 'static) {
    let _ = SHOW.set(Box::new(show));
}

/// Opens a page in the user's browser, or hands it to the app.
pub fn open(page: &str) -> std::io::Result<()> {
    match SHOW.get() {
        Some(show) => {
            show(Some(page));
            Ok(())
        }
        None => open::that_detached(page),
    }
}

/// The page has nothing more to do. The app closes one it shows itself; a tab
/// in the user's browser stays.
pub fn done() {
    if let Some(show) = SHOW.get() {
        show(None);
    }
}
