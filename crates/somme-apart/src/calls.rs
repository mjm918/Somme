//! The system calls. All of `unsafe` is here.

use std::fs::File;
use std::io;
use std::os::fd::AsRawFd as _;
use std::os::unix::net::UnixStream;
use std::path::Path;

/// The user this program runs as.
pub fn user() -> u32 {
    // SAFETY: always works, and touches nothing.
    unsafe { libc::geteuid() }
}

/// The user at the other end of a link.
#[cfg(any(target_os = "macos", target_os = "ios"))]
pub fn peer(link: &UnixStream) -> Option<u32> {
    let (mut user, mut group) = (0, 0);
    // SAFETY: both places live until the call is over.
    let done = unsafe { libc::getpeereid(link.as_raw_fd(), &mut user, &mut group) };
    (done == 0).then_some(user)
}

#[cfg(not(any(target_os = "macos", target_os = "ios")))]
pub fn peer(link: &UnixStream) -> Option<u32> {
    let mut who = libc::ucred { pid: 0, uid: 0, gid: 0 };
    let mut size = std::mem::size_of::<libc::ucred>() as libc::socklen_t;
    // SAFETY: the place is as big as it says, and lives until the call is over.
    let done = unsafe { libc::getsockopt(link.as_raw_fd(), libc::SOL_SOCKET, libc::SO_PEERCRED, (&raw mut who).cast(), &mut size) };
    (done == 0).then_some(who.uid)
}

/// What macOS calls the program that used the other end of a link last, as it
/// is now. A program that gives its end away and then turns into another one
/// can still pass for that: this tells honest programs apart, and stops one
/// that just asks.
#[cfg(target_os = "macos")]
pub(crate) fn peer_token(link: &UnixStream) -> Option<[u8; 32]> {
    let mut token = [0u8; 32];
    let mut size = token.len() as libc::socklen_t;
    // SAFETY: the place is as big as it says, and lives until the call is over.
    let done = unsafe { libc::getsockopt(link.as_raw_fd(), libc::SOL_LOCAL, libc::LOCAL_PEERTOKEN, token.as_mut_ptr().cast(), &mut size) };
    (done == 0 && size as usize == token.len()).then_some(token)
}

/// Whether the other end of a link is gone.
pub fn hung_up(link: &UnixStream) -> bool {
    // Linux tells of it unasked, macOS only when asked.
    let mut ask = libc::pollfd { fd: link.as_raw_fd(), events: libc::POLLHUP, revents: 0 };
    // SAFETY: one place, that lives until the call is over. It does not wait.
    let found = unsafe { libc::poll(&mut ask, 1, 0) };
    found > 0 && ask.revents & (libc::POLLHUP | libc::POLLERR | libc::POLLNVAL) != 0
}

/// Takes a lock that goes with this program. None when another has it.
pub fn hold(path: &Path) -> io::Result<Option<File>> {
    let file = File::options().create(true).truncate(false).write(true).open(path)?;
    // SAFETY: the file is open.
    if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } == 0 {
        return Ok(Some(file));
    }
    let err = io::Error::last_os_error();
    if err.kind() == io::ErrorKind::WouldBlock { Ok(None) } else { Err(err) }
}

/// The program in front in the terminal of the shell `pid`: an editor, a
/// shell in the shell, or the shell itself.
#[cfg(target_os = "macos")]
pub fn front(pid: u32) -> Option<u32> {
    // SAFETY: plain numbers, for which all zeros is a value.
    let mut info: libc::proc_bsdinfo = unsafe { std::mem::zeroed() };
    let size = std::mem::size_of::<libc::proc_bsdinfo>() as i32;
    // SAFETY: the place is as big as it says, and lives until the call is over.
    let read = unsafe { libc::proc_pidinfo(pid as i32, libc::PROC_PIDTBSDINFO, 0, (&raw mut info).cast(), size) };
    (read == size && info.e_tpgid > 0).then_some(info.e_tpgid)
}

#[cfg(not(target_os = "macos"))]
pub fn front(pid: u32) -> Option<u32> {
    // The fields after the name, which is in brackets and may hold spaces.
    let stat = std::fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
    let front: i64 = stat.rsplit_once(')')?.1.split_whitespace().nth(5)?.parse().ok()?;
    u32::try_from(front).ok().filter(|front| *front > 0)
}

/// Copies a folder and all in it on the Mac's disk, in a moment and with no
/// room taken until one of the two changes. `to` must not be there yet.
#[cfg(target_os = "macos")]
pub fn clone_folder(from: &Path, to: &Path) -> io::Result<()> {
    use std::os::unix::ffi::OsStrExt as _;
    let text = |path: &Path| std::ffi::CString::new(path.as_os_str().as_bytes()).map_err(io::Error::other);
    let (from, to) = (text(from)?, text(to)?);
    // SAFETY: both are strings that live until the call is over.
    if unsafe { libc::clonefile(from.as_ptr(), to.as_ptr(), 0) } == 0 { Ok(()) } else { Err(io::Error::last_os_error()) }
}

/// Starts a program in a session of its own, with nothing of Somme's open in
/// it. On the Mac it also answers for itself: else macOS asks Somme's rights
/// to files for the shells, and after a force quit there is no Somme to ask.
#[cfg(target_os = "macos")]
pub fn start(program: &Path, args: &[&str], vars: &[(std::ffi::OsString, std::ffi::OsString)]) -> io::Result<()> {
    use std::ffi::CString;
    use std::os::unix::ffi::OsStrExt as _;

    // From Apple's spawn.h; the libc crate has neither.
    const POSIX_SPAWN_SETSID: libc::c_short = 0x0400;
    const POSIX_SPAWN_CLOEXEC_DEFAULT: libc::c_short = 0x4000;
    type Disclaim = unsafe extern "C" fn(*mut libc::posix_spawnattr_t, libc::c_int) -> libc::c_int;

    let text = |bytes: &[u8]| CString::new(bytes).map_err(io::Error::other);
    let path = text(program.as_os_str().as_bytes())?;
    let mut argv = vec![path.clone()];
    for arg in args {
        argv.push(text(arg.as_bytes())?);
    }
    let mut envp = Vec::new();
    for (name, value) in vars {
        envp.push(text(&[name.as_bytes(), b"=", value.as_bytes()].concat())?);
    }
    let list = |all: &[CString]| all.iter().map(|one| one.as_ptr().cast_mut()).chain([std::ptr::null_mut()]).collect::<Vec<_>>();
    let (argv_list, envp_list) = (list(&argv), list(&envp));
    let checked = |code: libc::c_int| if code == 0 { Ok(()) } else { Err(io::Error::from_raw_os_error(code)) };

    let mut pid = 0;
    // SAFETY: every string and list lives past the spawn, and the two things
    // made here are made before use and let go of once.
    unsafe {
        let mut attr: libc::posix_spawnattr_t = std::mem::zeroed();
        let mut files: libc::posix_spawn_file_actions_t = std::mem::zeroed();
        checked(libc::posix_spawnattr_init(&mut attr))?;
        checked(libc::posix_spawn_file_actions_init(&mut files))?;
        let done = (|| {
            checked(libc::posix_spawnattr_setflags(&mut attr, POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))?;
            let disclaim = libc::dlsym(libc::RTLD_DEFAULT, c"responsibility_spawnattrs_setdisclaim".as_ptr());
            if !disclaim.is_null() {
                let disclaim: Disclaim = std::mem::transmute(disclaim);
                checked(disclaim(&mut attr, 1))?;
            }
            for (at, how) in [(0, libc::O_RDONLY), (1, libc::O_WRONLY), (2, libc::O_WRONLY)] {
                checked(libc::posix_spawn_file_actions_addopen(&mut files, at, c"/dev/null".as_ptr(), how, 0))?;
            }
            checked(libc::posix_spawn(&mut pid, path.as_ptr(), &files, &attr, argv_list.as_ptr(), envp_list.as_ptr()))
        })();
        libc::posix_spawn_file_actions_destroy(&mut files);
        libc::posix_spawnattr_destroy(&mut attr);
        done?;
    }
    // Should it end before Somme does, the system lets go of it.
    std::thread::spawn(move || {
        // SAFETY: waits for a child of this program.
        unsafe { libc::waitpid(pid, std::ptr::null_mut(), 0) }
    });
    Ok(())
}

#[cfg(not(target_os = "macos"))]
pub fn start(program: &Path, args: &[&str], vars: &[(std::ffi::OsString, std::ffi::OsString)]) -> io::Result<()> {
    use std::os::unix::process::CommandExt as _;
    use std::process::Stdio;
    let mut command = std::process::Command::new(program);
    command.args(args).env_clear().envs(vars.iter().map(|(name, value)| (name, value)));
    command.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
    // SAFETY: only a call that is allowed between fork and exec.
    unsafe {
        command.pre_exec(|| if libc::setsid() < 0 { Err(io::Error::last_os_error()) } else { Ok(()) });
    }
    let mut child = command.spawn()?;
    std::thread::spawn(move || child.wait());
    Ok(())
}
