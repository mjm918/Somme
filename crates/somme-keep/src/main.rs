//! The program Somme puts on a server, once the user said yes, so that
//! terminals there go on while Somme is away: a phone sleeps, a train goes
//! into a tunnel, an app is closed.
//!
//! Somme runs `somme-keep link` over SSH and talks to it as to the keeper on
//! its own computer (`wire`). That passes everything on to `somme-keep keep`,
//! which goes on without any link. Nothing listens on the network, and it is
//! only ever the user's own: no rights beyond theirs, nothing on disk but
//! this program and a socket, both in the user's own folder.

#[cfg(unix)]
mod shell;

#[cfg(unix)]
fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let done = match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["link"] => unix::link(),
        ["keep"] => unix::keep(),
        ["end", id] => unix::end(id),
        _ => {
            eprintln!("This program is Somme's. It keeps your terminals going while Somme is away.");
            std::process::exit(2);
        }
    };
    if let Err(err) = done {
        eprintln!("somme-keep: {err}");
        std::process::exit(1);
    }
}

#[cfg(not(unix))]
fn main() {}

#[cfg(unix)]
mod unix {
    use std::io::{self, Read, Write};
    use std::os::unix::net::UnixStream;
    use std::path::{Path, PathBuf};
    use std::time::{Duration, Instant};

    use somme_keep::server::{self, Rules};
    use somme_keep::wire::{self, Here, Kind, Spawn, Which};
    use somme_keep::{HELLO, Place};

    use crate::shell;

    /// How long the keeper may take to start.
    const START: Duration = Duration::from_secs(5);

    const RULES: Rules = Rules {
        most: 4 * 1024 * 1024,
        // A phone that was put away reads nothing. What runs waits for it
        // this long once, and then goes on alone.
        stuck: Duration::from_secs(8),
        alone: Some(Duration::from_secs(3 * 24 * 60 * 60)),
        is_idle: shell::is_idle,
    };

    /// This program is `<folder>/keep/<name>`, and its keeper is found in
    /// `<folder>/shells` under that name and this machine's: a home folder may
    /// be shared by several.
    fn place() -> io::Result<(PathBuf, Place)> {
        let program = std::env::current_exe()?;
        let none = || io::Error::other("this program is not where Somme put it");
        let name = program.file_name().and_then(|name| name.to_str()).ok_or_else(none)?;
        let dir = program.parent().and_then(Path::parent).ok_or_else(none)?;
        let machine: String = machine().chars().filter(char::is_ascii_alphanumeric).take(24).collect();
        let place = Place::new(dir, &format!("{name}-{machine}"));
        Ok((program, place))
    }

    fn machine() -> String {
        std::fs::read_to_string("/proc/sys/kernel/hostname").or_else(|_| std::fs::read_to_string("/etc/hostname")).unwrap_or_default()
    }

    pub fn keep() -> io::Result<()> {
        server::run(&place()?.1, Box::new(shell::start), RULES)
    }

    fn connect(place: &Place) -> io::Result<UnixStream> {
        let link = UnixStream::connect(place.socket())?;
        if !somme_apart::is_ours(&link) {
            return Err(io::Error::new(io::ErrorKind::PermissionDenied, "another user poses as the keeper"));
        }
        Ok(link)
    }

    fn connect_or_start(program: &Path, place: &Place) -> io::Result<UnixStream> {
        if let Ok(link) = connect(place) {
            return Ok(link);
        }
        std::fs::create_dir_all(place.dir())?;
        server::private(place.dir())?;
        let vars: Vec<_> = std::env::vars_os().collect();
        somme_apart::start(program, &["keep"], &vars)?;
        let began = Instant::now();
        loop {
            match connect(place) {
                Ok(link) => return Ok(link),
                Err(err) if began.elapsed() > START => return Err(err),
                Err(_) => std::thread::sleep(Duration::from_millis(5)),
            }
        }
    }

    /// What a keeper answers to one question.
    fn ask(place: &Place, kind: Kind, what: &impl serde::Serialize) -> io::Result<Vec<Here>> {
        let mut link = connect(place)?;
        link.set_read_timeout(Some(START))?;
        wire::write_json(&mut link, kind, what)?;
        match wire::read(&mut link)? {
            Some((Kind::Shells, body)) => wire::json(&body),
            _ => Err(io::Error::other("the keeper gave no answer")),
        }
    }

    /// The keeper that has this shell. After an update an older one may.
    fn holder(place: &Place, id: &str) -> Option<Place> {
        let has = |place: &Place| ask(place, Kind::List, &()).is_ok_and(|here| here.iter().any(|shell| shell.id == id));
        std::iter::once(place.clone()).chain(place.all()).find(has)
    }

    pub fn end(id: &str) -> io::Result<()> {
        if let Some(place) = holder(&place()?.1, id) {
            ask(&place, Kind::End, &Which { id: id.to_owned(), ..Which::default() })?;
        }
        Ok(())
    }

    /// Passes on what Somme says over SSH, and what the keeper answers.
    pub fn link() -> io::Result<()> {
        let (program, place) = place()?;
        let mut out = io::stdout();
        // A login script may have printed something first. Somme looks for this.
        out.write_all(HELLO)?;
        out.flush()?;
        let Some((kind, body)) = wire::read(&mut io::stdin().lock())? else { return Ok(()) };
        let (keeper, body) = match kind {
            Kind::Attach => {
                let which: Which = wire::json(&body)?;
                let Some(place) = holder(&place, &which.id) else {
                    wire::write(&mut out, Kind::No, wire::ENDED.as_bytes())?;
                    return out.flush();
                };
                (connect(&place)?, body)
            }
            Kind::Spawn => {
                let mut ask: Spawn = wire::json(&body)?;
                ask.vars = Some(std::env::vars_os().filter_map(|(name, value)| Some((name.into_string().ok()?, value.into_string().ok()?))).collect());
                clean(&program, &place);
                (connect_or_start(&program, &place)?, serde_json::to_vec(&ask)?)
            }
            _ => return Ok(()),
        };
        let mut to = keeper.try_clone()?;
        wire::write(&mut to, kind, &body)?;
        std::thread::spawn(move || {
            // Until Somme is gone.
            let _ = pass(io::stdin().lock(), &mut to);
            let _ = to.shutdown(std::net::Shutdown::Write);
        });
        pass(keeper, &mut out)
    }

    fn pass(mut from: impl Read, to: &mut impl Write) -> io::Result<()> {
        let mut piece = vec![0; 32 * 1024];
        loop {
            let read = match from.read(&mut piece) {
                Ok(0) => return Ok(()),
                Ok(read) => read,
                Err(err) if err.kind() == io::ErrorKind::Interrupted => continue,
                Err(err) => return Err(err),
            };
            to.write_all(&piece[..read])?;
            to.flush()?;
        }
    }

    /// Takes away what older versions left, once their last shell is gone.
    fn clean(program: &Path, place: &Place) {
        for old in place.all() {
            if old == *place {
                continue;
            }
            // Held while it goes, so that none starts under that name. One
            // that still runs holds it.
            if let Ok(Some(_held)) = somme_apart::hold(&old.lock()) {
                let _ = std::fs::remove_file(old.socket());
                let _ = std::fs::remove_file(old.lock());
            }
        }
        let Some(folder) = program.parent() else { return };
        let used: Vec<String> = place.all().into_iter().map(|place| place.name).collect();
        for entry in std::fs::read_dir(folder).into_iter().flatten().flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            // One that is just being put here has a name with a dot in front.
            let old = entry.path() != program && Place::is_name(&name) && !used.iter().any(|used| used.starts_with(&format!("{name}-")));
            if old {
                let _ = std::fs::remove_file(entry.path());
            }
        }
    }
}
