//! The Windows parts: asking Windows for the rights, and the pipe between
//! the app and the helper it started.

use std::ffi::OsStr;
use std::io;
use std::os::windows::ffi::{OsStrExt as _, OsStringExt as _};
use std::os::windows::io::AsRawHandle as _;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use somme_application::ports::{GatewayError, OutputSink, Terminal};
use tokio::net::windows::named_pipe::{ClientOptions, NamedPipeServer, ServerOptions};
use windows_sys::Win32::Foundation::{CloseHandle, GetLastError, ERROR_CANCELLED, HANDLE};
use windows_sys::Win32::Security::{GetTokenInformation, TokenElevation, TOKEN_ELEVATION, TOKEN_QUERY};
use windows_sys::Win32::System::Pipes::{GetNamedPipeClientProcessId, GetNamedPipeServerProcessId};
use windows_sys::Win32::System::SystemInformation::GetSystemDirectoryW;
use windows_sys::Win32::System::Threading::{
    GetCurrentProcess, GetProcessId, OpenProcess, OpenProcessToken, QueryFullProcessImageNameW, PROCESS_QUERY_LIMITED_INFORMATION,
};
use windows_sys::Win32::UI::Shell::{ShellExecuteExW, SEE_MASK_NOCLOSEPROCESS, SHELLEXECUTEINFOW};
use windows_sys::Win32::UI::WindowsAndMessaging::SW_HIDE;

use crate::{attach, serve, Hello, HELPER_ARG};

/// Every pipe of ours starts like this. The rest is a new random name.
const PIPE_PREFIX: &str = r"\\.\pipe\somme-admin-";

/// The helper gets this long to connect, once the user said yes.
const CONNECT_WAIT: Duration = Duration::from_secs(30);

fn failed(why: impl Into<String>) -> GatewayError {
    GatewayError::Session(why.into())
}

fn wide(text: &OsStr) -> Vec<u16> {
    text.encode_wide().chain(std::iter::once(0)).collect()
}

/// Windows' own folder of programs, `C:\Windows\System32`, as Windows says
/// it. Not as a setting names it: a user's own settings can point
/// `SystemRoot` and `PATH` anywhere.
pub fn system_dir() -> Option<PathBuf> {
    let mut buffer = [0u16; 260];
    // SAFETY: the buffer is ours, and as long as the length passed with it.
    let length = unsafe { GetSystemDirectoryW(buffer.as_mut_ptr(), buffer.len() as u32) } as usize;
    (length > 0 && length < buffer.len()).then(|| PathBuf::from(std::ffi::OsString::from_wide(&buffer[..length])))
}

/// The PowerShell a shell with administrator rights runs: only one from a
/// folder that takes those rights to change. PowerShell 7 where it is
/// installed for the whole computer, else the Windows PowerShell every
/// Windows has. Never one found through `PATH`, which lists folders any
/// program of the user's can put a `pwsh.exe` into.
pub fn admin_powershell() -> Option<PathBuf> {
    let system = system_dir()?;
    // Program Files is on the drive Windows is on.
    let drive = system.ancestors().last()?;
    let seven = drive.join(r"Program Files\PowerShell\7\pwsh.exe");
    if seven.is_file() {
        return Some(seven);
    }
    let old = system.join(r"WindowsPowerShell\v1.0\powershell.exe");
    old.is_file().then_some(old)
}

/// Whether this program runs with administrator rights.
pub fn is_elevated() -> bool {
    // SAFETY: the token handle is ours, checked, and closed before returning.
    // `elevation` is as large as the size passed with it.
    unsafe {
        let mut token: HANDLE = std::ptr::null_mut();
        if OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) == 0 {
            return false;
        }
        let mut elevation = TOKEN_ELEVATION { TokenIsElevated: 0 };
        let mut length = 0u32;
        let ok = GetTokenInformation(
            token,
            TokenElevation,
            std::ptr::from_mut(&mut elevation).cast(),
            size_of::<TOKEN_ELEVATION>() as u32,
            &mut length,
        );
        CloseHandle(token);
        ok != 0 && elevation.TokenIsElevated != 0
    }
}

/// The program file a running program was started from.
fn program_of(pid: u32) -> Option<PathBuf> {
    use std::os::windows::ffi::OsStringExt as _;
    // SAFETY: the handle is checked and closed; the buffer is as long as
    // the length passed with it, and Windows writes how much it filled.
    unsafe {
        let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
        if process.is_null() {
            return None;
        }
        let mut buffer = vec![0u16; 32 * 1024];
        let mut length = buffer.len() as u32;
        let ok = QueryFullProcessImageNameW(process, 0, buffer.as_mut_ptr(), &mut length);
        CloseHandle(process);
        (ok != 0).then(|| PathBuf::from(std::ffi::OsString::from_wide(&buffer[..length as usize])))
    }
}

/// Two paths to the same program file, however each is written.
fn same_program(a: &Path, b: &Path) -> bool {
    match (a.canonicalize(), b.canonicalize()) {
        (Ok(a), Ok(b)) => a == b,
        _ => false,
    }
}

/// Starts `program` with administrator rights and no window. Windows asks
/// the user first, and this waits for the answer. Gives the new program's
/// id.
fn start_elevated(program: &Path, options: &str) -> Result<u32, GatewayError> {
    let verb = wide(OsStr::new("runas"));
    let file = wide(program.as_os_str());
    let options = wide(OsStr::new(options));
    // SAFETY: every pointer in `info` points at a buffer that lives until
    // the call returns, each ending in a zero. The process handle it gives
    // back is checked and closed here.
    unsafe {
        let mut info: SHELLEXECUTEINFOW = std::mem::zeroed();
        info.cbSize = size_of::<SHELLEXECUTEINFOW>() as u32;
        info.fMask = SEE_MASK_NOCLOSEPROCESS;
        info.lpVerb = verb.as_ptr();
        info.lpFile = file.as_ptr();
        info.lpParameters = options.as_ptr();
        info.nShow = SW_HIDE;
        if ShellExecuteExW(&mut info) == 0 {
            return Err(if GetLastError() == ERROR_CANCELLED {
                failed("Administrator rights were not given.")
            } else {
                failed(format!("Windows could not start the administrator helper: {}", io::Error::last_os_error()))
            });
        }
        if info.hProcess.is_null() {
            return Err(failed("Windows did not start the administrator helper."));
        }
        let pid = GetProcessId(info.hProcess);
        CloseHandle(info.hProcess);
        Ok(pid)
    }
}

/// The app's side. Starts the helper with administrator rights, which
/// makes Windows ask the user, and gives back the shell the helper runs.
/// `program` is Somme's own program file.
pub async fn open(program: PathBuf, hello: Hello, sink: Arc<dyn OutputSink>) -> Result<Arc<dyn Terminal>, GatewayError> {
    let name = format!("{PIPE_PREFIX}{}", uuid::Uuid::new_v4().simple());
    // One helper only, from this computer only. The pipe is made before the
    // helper starts, so no other program can take the name first.
    let server: NamedPipeServer = ServerOptions::new()
        .first_pipe_instance(true)
        .reject_remote_clients(true)
        .max_instances(1)
        .create(&name)
        .map_err(|err| failed(format!("could not make the pipe to the administrator helper: {err}")))?;
    let options = format!("{HELPER_ARG} {name}");
    let helper = tokio::task::spawn_blocking(move || start_elevated(&program, &options))
        .await
        .map_err(|err| failed(err.to_string()))??;
    match tokio::time::timeout(CONNECT_WAIT, server.connect()).await {
        Ok(Ok(())) => {}
        Ok(Err(err)) => return Err(failed(format!("the administrator helper did not connect: {err}"))),
        Err(_) => return Err(failed("The administrator helper did not start in time.")),
    }
    // Pipe names can be listed, so another program could have connected
    // first and played the shell. Only the helper started here may answer.
    let mut client = 0u32;
    // SAFETY: the pipe's handle is open for as long as `server` lives.
    let known = unsafe { GetNamedPipeClientProcessId(server.as_raw_handle().cast(), &mut client) } != 0;
    if !known || client != helper {
        return Err(failed("Another program answered in place of Somme's helper, so the shell was not opened."));
    }
    attach(server, hello, sink).await
}

/// The helper's side: `Somme --admin-shell <pipe>`, started with
/// administrator rights by [`open`]. Runs the shell `spawn` starts until it
/// ends or the app goes away. Gives the exit code.
pub fn run_helper<F>(pipe: &str, spawn: F) -> i32
where
    F: FnOnce(&Hello, Arc<dyn OutputSink>) -> Result<Arc<dyn Terminal>, GatewayError>,
{
    // Only a pipe of ours, and only with the rights this is for.
    if !pipe.starts_with(PIPE_PREFIX) || !is_elevated() {
        return 2;
    }
    let Ok(runtime) = tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build() else {
        return 1;
    };
    let done = runtime.block_on(async {
        let client = ClientOptions::new().open(pipe)?;
        // The shell is handed only to the Somme this helper is part of: a
        // program that started the helper itself gets nothing.
        let mut app = 0u32;
        // SAFETY: the pipe's handle is open for as long as `client` lives.
        let known = unsafe { GetNamedPipeServerProcessId(client.as_raw_handle().cast(), &mut app) } != 0;
        let ours = known
            && match (program_of(app), std::env::current_exe()) {
                (Some(theirs), Ok(mine)) => same_program(&theirs, &mine),
                _ => false,
            };
        if !ours {
            return Err(io::Error::new(io::ErrorKind::PermissionDenied, "the pipe is not Somme's"));
        }
        serve(client, spawn).await
    });
    i32::from(done.is_err())
}
