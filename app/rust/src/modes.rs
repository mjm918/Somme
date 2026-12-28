//! What the Somme program does when it is started without a window: `--mcp`
//! for an agent, `--keep-shells` to hold the terminals' shells while the
//! app is away, `--service` and `--service-worker` to keep agents and
//! schedules going while the app is closed, `--admin-shell` to run a shell
//! with administrator rights on Windows, `--uninstall`, `--eval` to test
//! the assistant, and the release tools `--update-keygen` and `--update-sign`. Each system's runner asks
//! here first, before it starts Flutter.

use std::ffi::{c_char, CStr};

use somme_core::mcp;
use somme_core::settings::Settings;
use somme_core::update::verify;

/// Takes out what Somme added to the system, before its files are deleted.
const UNINSTALL_ARG: &str = "--uninstall";

/// Takes Somme out of "Open With" and login. The user's data stays where it
/// is, and this says where. Gives the exit code.
fn uninstall() -> i32 {
    let data_dir = match somme_core::services::data_dir() {
        Ok(dir) => dir,
        Err(err) => {
            eprintln!("{err:#}");
            return 1;
        }
    };
    let mut code = 0;
    if let Err(err) = somme_core::open_with::apply(&data_dir, false) {
        eprintln!("Could not take Somme out of Open With: {err:#}");
        code = 1;
    }
    if let Err(err) = mcp::remove_service(&data_dir) {
        eprintln!("Could not stop Somme from starting at login: {err:#}");
        code = 1;
    }
    somme_core::services::end_kept_shells(&data_dir);
    if data_dir.exists() {
        // A Somme started again asks again, and the service sees it is off and stops.
        let mut settings = Settings::load(&data_dir);
        settings.open_with = None;
        settings.agent_service = false;
        settings.automation_service = false;
        settings.save(&data_dir);
    }
    if code == 0 {
        println!("Somme is out of Open With and no longer starts at login.");
        println!("Now delete the Somme app itself.");
    }
    println!(
        "Your hosts, keys and settings are still in {}. Delete that folder to remove them too.",
        data_dir.display()
    );
    code
}

/// Does the job `arg` names and gives its exit code. None when `arg` names
/// no job, so the app opens its window.
fn run(arg: &str) -> Option<i32> {
    match arg {
        // Agents start the app this way. It only passes messages to the
        // running app, so it must print nothing else.
        "--mcp" => Some(mcp::run_bridge()),
        // Keeps agents working while the app is closed.
        mcp::SERVICE_ARG => Some(mcp::run_service()),
        mcp::WORKER_ARG => Some(mcp::run_worker()),
        // Holds the terminals' shells, so they go on when the app is updated
        // or force quit.
        somme_core::services::KEEP_ARG => {
            let args: Vec<String> = std::env::args().skip(2).collect();
            Some(somme_core::services::run_keeper(&args))
        }
        // Windows started this one with administrator rights, to run a
        // shell for the app.
        somme_core::terminal::admin::HELPER_ARG => {
            let args: Vec<String> = std::env::args().skip(2).collect();
            Some(somme_core::terminal::admin::run_helper(&args))
        }
        UNINSTALL_ARG => Some(uninstall()),
        // The builder's test suite, with the user's own LLM.
        "--eval" => {
            let args: Vec<String> = std::env::args().skip(2).collect();
            Some(somme_core::automations::eval::run_cli(&args))
        }
        // The release tools: make the update key, sign a release's checksums.
        verify::KEYGEN_ARG | verify::SIGN_ARG => {
            let args: Vec<String> = std::env::args().skip(1).collect();
            Some(verify::run_tool(&args))
        }
        _ => None,
    }
}

/// For the runner: `arg` is the first argument the program was started with.
/// Gives -1 when the app should open as usual, else the code to exit with.
#[no_mangle]
pub extern "C" fn somme_run_mode(arg: *const c_char) -> i32 {
    if arg.is_null() {
        return -1;
    }
    // SAFETY: the runner passes a C string that lives until this returns.
    let arg = unsafe { CStr::from_ptr(arg) }.to_string_lossy().into_owned();
    // Before any job opens a secure link.
    somme_core::runtime::tls();
    match std::panic::catch_unwind(|| run(&arg)) {
        Ok(code) => code.unwrap_or(-1),
        Err(_) => 1,
    }
}
