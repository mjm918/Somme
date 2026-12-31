//! The editor's files: which disk each is on, its text, and saving it.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Arc;

use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use somme_core::editor::tools::Tool;
use somme_core::editor::{blame, change, jq, markdown, scratch, system_open, text};
use somme_application::ports::{Progress, RemoteFs};
use somme_core::terminal::disk::{Disk, DiskError};

use super::app::{run, ApiError};
use super::big::big_keep;
use super::terminal::term_disk;
use crate::state;

/// The servers whose files are open in an editor, by the number the app
/// knows each by. This computer is always 0, and is not in here.
static DISKS: Mutex<Option<HashMap<u64, Disk>>> = Mutex::new(None);
static NEXT_DISK: AtomicU64 = AtomicU64::new(1);

/// The disk a terminal's shell runs on, as a number to open its files with:
/// 0 for this computer. The number stays good after the terminal closes, so
/// a file from it can still be saved, until [`editor_disk_close`].
pub async fn editor_disk(term: u64) -> Result<u64, ApiError> {
    let disk = term_disk(term).await?;
    if disk.is_local() {
        return Ok(0);
    }
    let mut disks = DISKS.lock();
    let disks = disks.get_or_insert_with(HashMap::new);
    if let Some((id, _)) = disks.iter().find(|(_, known)| known.same(&disk)) {
        return Ok(*id);
    }
    let id = NEXT_DISK.fetch_add(1, Ordering::Relaxed);
    disks.insert(id, disk);
    Ok(id)
}

/// The files of a session opened on the file screen, as a number to open
/// them with in the editor.
pub async fn editor_files_disk(session: String) -> Result<u64, ApiError> {
    let id = super::app::parse_id(&session)?;
    let files = state::app()?.services.sftp.fs(id)?;
    let disk = Disk::Remote { files, home: None };
    let mut disks = DISKS.lock();
    let disks = disks.get_or_insert_with(HashMap::new);
    if let Some((id, _)) = disks.iter().find(|(_, known)| known.same(&disk)) {
        return Ok(*id);
    }
    let id = NEXT_DISK.fetch_add(1, Ordering::Relaxed);
    disks.insert(id, disk);
    Ok(id)
}

/// File sessions the file screen closed while an editor still showed a file
/// from them. Each closes when no editor uses it any more.
static LINGERING: Mutex<Vec<Arc<dyn RemoteFs>>> = Mutex::new(Vec::new());

fn in_use(files: &Arc<dyn RemoteFs>) -> bool {
    DISKS.lock().as_ref().is_some_and(|disks| {
        disks.values().any(|disk| matches!(disk, Disk::Remote { files: used, .. } if Arc::ptr_eq(used, files)))
    })
}

/// Closes a file session the file screen is done with, or keeps it open
/// while an editor shows a file from it.
#[frb(ignore)]
pub(crate) async fn linger_or_close(files: Arc<dyn RemoteFs>) {
    if in_use(&files) {
        LINGERING.lock().push(files);
    } else {
        files.close().await;
    }
}

/// Lets go of a server once no editor shows a file from it.
#[frb(sync)]
pub fn editor_disk_close(disk: u64) {
    if let Some(disks) = DISKS.lock().as_mut() {
        disks.remove(&disk);
    }
    // A file session the file screen closed goes once nothing uses it.
    let done: Vec<Arc<dyn RemoteFs>> = {
        let mut lingering = LINGERING.lock();
        let (done, keep) = lingering.drain(..).partition(|files| !in_use(files));
        *lingering = keep;
        done
    };
    for files in done {
        somme_core::runtime::handle().spawn(async move { files.close().await });
    }
}

#[frb(ignore)]
pub(crate) fn disk_of(disk: u64) -> Result<Disk, ApiError> {
    if disk == 0 {
        return Ok(Disk::Local);
    }
    DISKS.lock().as_ref().and_then(|disks| disks.get(&disk).cloned()).ok_or_else(|| ApiError::new("gone", "The server is not connected any more."))
}

/// How a disk's refusal is told to the app. `denied` means sudo may still
/// do it, `password` and `password-wrong` that sudo wants the password.
#[frb(ignore)]
pub(crate) fn refusal(err: DiskError, can_sudo: bool) -> ApiError {
    let kind = match &err {
        DiskError::Denied if can_sudo => "denied",
        DiskError::Password { wrong: false } => "password",
        DiskError::Password { wrong: true } => "password-wrong",
        DiskError::Cancelled => "cancelled",
        _ => "disk",
    };
    ApiError::new(kind, err.to_string())
}

/// What a text is, which says how much of it is too much for the code editor.
#[derive(Clone, Copy)]
pub enum TextKind {
    /// JSON, or text in no language the app colors. The big editor shows it
    /// as well, and takes it sooner.
    Plain,
    Code,
    Markdown,
    /// It is not for an editor: it always comes as text, however big.
    Whole,
}

impl From<TextKind> for text::Kind {
    fn from(kind: TextKind) -> Self {
        match kind {
            TextKind::Plain => Self::Plain,
            TextKind::Code => Self::Code,
            TextKind::Markdown => Self::Markdown,
            TextKind::Whole => Self::Whole,
        }
    }
}

/// A file's text, ready for the editor.
pub struct FileDoc {
    pub text: String,
    /// Set for a file too big or too long for the code editor. Its text
    /// stays in the core under this number, for the `big_*` functions, and
    /// `text` is empty.
    pub big: Option<u64>,
}

/// The files that are on their way from a server: how many bytes came, and
/// whether they are still wanted.
static READS: Mutex<Option<HashMap<u64, (u64, bool)>>> = Mutex::new(None);

/// How many bytes came so far of the file [`editor_read`] reads as `watch`.
#[frb(sync)]
pub fn editor_read_so_far(watch: u64) -> u64 {
    READS.lock().as_ref().and_then(|reads| reads.get(&watch)).map_or(0, |(came, _)| *came)
}

/// The file read as `watch` is not wanted any more.
#[frb(sync)]
pub fn editor_read_stop(watch: u64) {
    if let Some(read) = READS.lock().as_mut().and_then(|reads| reads.get_mut(&watch)) {
        read.1 = false;
    }
}

/// Reads a file as text. With `sudo` it is read as root on the server, with
/// the user's sudo `password` when sudo asked for one. `watch` is a number of
/// the caller's own, to ask how far it got and to stop it.
pub async fn editor_read(
    disk: u64,
    path: String,
    kind: TextKind,
    sudo: bool,
    password: Option<String>,
    watch: Option<u64>,
) -> Result<FileDoc, ApiError> {
    let disk = disk_of(disk)?;
    let can_sudo = disk.can_sudo() && !sudo;
    if let Some(watch) = watch {
        READS.lock().get_or_insert_with(HashMap::new).insert(watch, (0, true));
    }
    let progress: Progress = Arc::new(move |came| {
        let mut reads = READS.lock();
        let read = watch.and_then(|watch| reads.as_mut()?.get_mut(&watch));
        read.is_none_or(|read| {
            read.0 = came;
            read.1
        })
    });
    let done = disk
        .run(move |disk| {
            let path = Path::new(&path);
            if sudo { text::read_as_root(disk, path, kind.into(), password.as_deref()) } else { text::read_with(disk, path, kind.into(), progress) }
        })
        .await;
    if let (Some(watch), Some(reads)) = (watch, READS.lock().as_mut()) {
        reads.remove(&watch);
    }
    done
    .map(|read| match read {
        text::FileText::Small(text) => FileDoc { text, big: None },
        text::FileText::Big(text) => FileDoc {
            text: String::new(),
            big: Some(big_keep(text)),
        },
    })
    .map_err(|err| refusal(err, can_sudo))
}

/// Saves a file's text. With `sudo` it is written as root on the server.
pub async fn editor_write(disk: u64, path: String, text: String, sudo: bool, password: Option<String>) -> Result<(), ApiError> {
    let disk = disk_of(disk)?;
    let can_sudo = disk.can_sudo() && !sudo;
    disk.run(move |disk| {
        let path = Path::new(&path);
        if sudo { text::write_as_root(disk, path, &text, password.as_deref()) } else { text::write(disk, path, &text) }
    })
    .await
    .map_err(|err| refusal(err, can_sudo))
}

/// Whether a file opens in the system's app instead of the editor: images,
/// PDFs, archives and the like.
#[frb(sync)]
pub fn editor_opens_outside(path: String) -> bool {
    system_open::opens_outside(Path::new(&path))
}

/// A copy of a file on this computer, for the system's app to open. A file
/// on a server is downloaded first. Returns where the copy is.
pub async fn editor_local_copy(disk: u64, path: String) -> Result<String, ApiError> {
    super::files::may_copy()?;
    let disk = disk_of(disk)?;
    run(system_open::local_copy(disk, PathBuf::from(path)))
        .await
        .map(|local| local.to_string_lossy().into_owned())
        .map_err(|err| refusal(err, false))
}

/// Whether the lines of a file end in more than one way (`\r\n` and `\n`,
/// say). Such a file is saved through [`editor_keep_endings`].
#[frb(sync)]
pub fn editor_mixed_endings(text: String) -> bool {
    somme_core::editor::endings::mixed(&text)
}

/// The edited text with the line endings the file had when it was read:
/// lines nobody touched keep their own. `original` is the text as read.
pub async fn editor_keep_endings(original: String, edited: String) -> String {
    let fallback = edited.clone();
    run(async move { tokio::task::spawn_blocking(move || somme_core::editor::endings::keep(&original, &edited)).await.unwrap_or(fallback) }).await
}

/// Makes an empty board file called `name`, or close to it, that is not
/// saved anywhere yet.
pub async fn editor_scratch_board(name: String) -> Result<String, ApiError> {
    let dir = scratch::dir(&state::app()?.services.data_dir);
    run(async move { scratch::named(&dir, &name, "board") })
        .await
        .map(|path| path.to_string_lossy().into_owned())
        .map_err(|err| ApiError::new("io", format!("Could not make a new board: {err}")))
}

/// Makes a new empty file that is not saved anywhere yet. It is kept in the
/// app's own folder, so its text is still there after a restart.
pub async fn editor_scratch_new() -> Result<String, ApiError> {
    let dir = scratch::dir(&state::app()?.services.data_dir);
    run(async move { scratch::create(&dir) })
        .await
        .map(|path| path.to_string_lossy().into_owned())
        .map_err(|err| ApiError::new("io", format!("Could not make a new file: {err}")))
}

/// Whether a file is one of the app's own, not saved anywhere yet.
#[frb(sync)]
pub fn editor_is_scratch(path: String) -> bool {
    state::app().is_ok_and(|app| scratch::holds(&scratch::dir(&app.services.data_dir), Path::new(&path)))
}

/// Throws a not-saved-anywhere file away, when its tab is closed.
pub async fn editor_scratch_drop(path: String) {
    let Ok(app) = state::app() else { return };
    let dir = scratch::dir(&app.services.data_dir);
    let path = PathBuf::from(path);
    // Only the app's own files are ever removed here.
    if scratch::holds(&dir, &path) {
        let _ = run(async move { std::fs::remove_file(path) }).await;
    }
}

/// An editor file that was open when the app last ran.
pub struct OpenEntry {
    pub path: String,
    pub scratch: bool,
}

/// The files on this computer to open again in their own tabs.
pub async fn editor_open_list() -> Vec<OpenEntry> {
    let Ok(app) = state::app() else { return Vec::new() };
    let dir = app.services.data_dir.clone();
    run(async move { scratch::load_list(&dir) })
        .await
        .into_iter()
        .map(|entry| OpenEntry { path: entry.path.to_string_lossy().into_owned(), scratch: entry.scratch })
        .collect()
}

pub async fn editor_open_list_save(entries: Vec<OpenEntry>) {
    let Ok(app) = state::app() else { return };
    let dir = app.services.data_dir.clone();
    let entries: Vec<scratch::OpenEntry> =
        entries.into_iter().map(|entry| scratch::OpenEntry { path: PathBuf::from(entry.path), scratch: entry.scratch }).collect();
    run(async move { scratch::save_list(&dir, &entries) }).await;
}

// ---------------------------------------------------------------- text tools

/// A change the editor can make to the picked text, or to the whole file.
pub enum TextTool {
    FormatJson,
    MinifyJson,
    Base64Encode,
    Base64Decode,
    UrlEncode,
    UrlDecode,
}

impl From<TextTool> for Tool {
    fn from(tool: TextTool) -> Self {
        match tool {
            TextTool::FormatJson => Tool::FormatJson,
            TextTool::MinifyJson => Tool::MinifyJson,
            TextTool::Base64Encode => Tool::Base64Encode,
            TextTool::Base64Decode => Tool::Base64Decode,
            TextTool::UrlEncode => Tool::UrlEncode,
            TextTool::UrlDecode => Tool::UrlDecode,
        }
    }
}

/// A place in the code editor's text: a line, and UTF-16 units into it,
/// both counted from zero.
pub struct EditSpot {
    pub line: u32,
    pub at: u32,
}

/// A change the code editor is about to make to its text.
pub struct CodeChange {
    /// The text before it, with the line breaks it is saved with.
    pub text: String,
    /// What it changes. None for all of the text.
    pub from: Option<EditSpot>,
    pub to: Option<EditSpot>,
    /// The cursor's place, which it keeps when all of the text changes.
    pub cursor: EditSpot,
    /// Changes the text there.
    pub tool: Option<TextTool>,
    /// Takes the place of the text there. Used with no `tool`.
    pub paste: String,
    pub kind: TextKind,
    /// The text was changed before, and not saved.
    pub dirty: bool,
}

/// What came of a [`CodeChange`].
pub struct CodeChanged {
    /// What to put there. None when nothing changes.
    pub text: Option<String>,
    /// Set when it is too much for the code editor. The whole text, changed,
    /// is in the core under this number, for the big editor. One undo there
    /// takes the change back.
    pub big: Option<u64>,
}

/// Works out a change to the code editor's text, or why it can't be made.
/// Format JSON makes a small file a big one, and so may a paste. It does
/// not hold up the screen.
pub async fn editor_change(change: CodeChange) -> Result<CodeChanged, ApiError> {
    match tokio::task::spawn_blocking(move || work_out(change)).await {
        Ok(Ok(done)) => Ok(done),
        Ok(Err(why)) => Err(ApiError::new("tool", why)),
        Err(_) => Err(ApiError::new("tool", "The tool stopped.")),
    }
}

fn work_out(change: CodeChange) -> Result<CodeChanged, String> {
    let CodeChange { text, from, to, cursor, tool, paste, kind, dirty } = change;
    let spot = |spot: EditSpot| change::Spot { line: spot.line as usize, at: spot.at as usize };
    let done = change::make(change::Change {
        range: from.zip(to).map(|(from, to)| (spot(from), spot(to))),
        cursor: spot(cursor),
        how: tool.map_or(change::How::Paste(paste), |tool| change::How::Tool(tool.into())),
        text,
        kind: kind.into(),
        dirty,
    })?;
    Ok(match done {
        change::Changed::Same => CodeChanged { text: None, big: None },
        change::Changed::Text(text) => CodeChanged { text: Some(text), big: None },
        change::Changed::Big(text) => CodeChanged { text: None, big: Some(big_keep(text)) },
    })
}

// ---------------------------------------------------------------- blame

/// One commit that some lines of a file come from.
pub struct BlameChange {
    /// None for lines not committed yet.
    pub sha: Option<String>,
    pub author: String,
    /// Seconds since 1970.
    pub time: i64,
    pub summary: String,
}

/// Who last changed each line of a file, as git tells it.
pub struct Blame {
    pub changes: Vec<BlameChange>,
    /// For each line, from the first, which of `changes` it comes from, or
    /// -1 when git does not know.
    pub lines: Vec<i32>,
}

/// Blames the file at `path` on this computer as it reads now, saved or
/// not. None when the file is not in a repo, not committed, or too long.
pub async fn editor_blame(path: String, text: String) -> Option<Blame> {
    let found = tokio::task::spawn_blocking(move || blame::read(Path::new(&path), &text)).await.ok()??;
    let mut changes: Vec<BlameChange> = Vec::new();
    let mut seen: Vec<*const blame::Change> = Vec::new();
    let lines = found
        .lines()
        .iter()
        .map(|line| {
            let Some(change) = line else { return -1 };
            let at = Arc::as_ptr(change);
            let ix = seen.iter().position(|known| *known == at).unwrap_or_else(|| {
                seen.push(at);
                changes.push(BlameChange {
                    sha: change.sha.clone(),
                    author: change.author.clone(),
                    time: change.time,
                    summary: change.summary.clone(),
                });
                changes.len() - 1
            });
            i32::try_from(ix).unwrap_or(-1)
        })
        .collect();
    Some(Blame { changes, lines })
}

// ---------------------------------------------------------------- jq

/// What a jq filter gave.
pub struct JqOutcome {
    /// The results as pretty JSON, one after another.
    pub text: String,
    pub count: u32,
    /// More results were left out.
    pub cut: bool,
    /// The first input that failed, and how many did.
    pub error: Option<String>,
    pub errors: u32,
}

/// The filters still running, by the number the app gave each.
static JQ_RUNS: Mutex<Option<HashMap<u64, Arc<AtomicBool>>>> = Mutex::new(None);

/// Runs a jq filter over JSON or JSON Lines text. `run` names it for
/// [`editor_jq_stop`]. A filter that is not valid comes back as an error
/// of kind `jq`, and a stopped one as `stopped`.
pub async fn editor_jq(run: u64, filter: String, input: String, slurp: bool) -> Result<JqOutcome, ApiError> {
    run_jq(run, filter, slurp, move || input).await
}

/// `input` gives the text once the filter is off the screen's thread: a
/// big file's text takes a while to put together.
#[frb(ignore)]
pub(crate) async fn run_jq(run: u64, filter: String, slurp: bool, input: impl FnOnce() -> String + Send + 'static) -> Result<JqOutcome, ApiError> {
    let cancel = Arc::new(AtomicBool::new(false));
    JQ_RUNS.lock().get_or_insert_with(HashMap::new).insert(run, cancel.clone());
    let stop = cancel.clone();
    let done = tokio::task::spawn_blocking(move || jq::run(&filter, &input(), slurp, &stop)).await;
    if let Some(runs) = JQ_RUNS.lock().as_mut() {
        runs.remove(&run);
    }
    if cancel.load(Ordering::Relaxed) {
        return Err(ApiError::new("stopped", "The filter was stopped."));
    }
    match done {
        Ok(Ok(out)) => Ok(JqOutcome {
            text: out.text,
            count: u32::try_from(out.count).unwrap_or(u32::MAX),
            cut: out.cut,
            error: out.error,
            errors: u32::try_from(out.errors).unwrap_or(u32::MAX),
        }),
        Ok(Err(why)) => Err(ApiError::new("jq", why)),
        Err(_) => Err(ApiError::new("jq", "The filter stopped.")),
    }
}

/// Tells a running filter to stop.
#[frb(sync)]
pub fn editor_jq_stop(run: u64) {
    if let Some(cancel) = JQ_RUNS.lock().as_ref().and_then(|runs| runs.get(&run)) {
        cancel.store(true, Ordering::Relaxed);
    }
}

// ---------------------------------------------------------------- markdown

/// How one top-level piece of a Markdown file shows in the preview.
pub enum MdKind {
    /// As Markdown.
    Markdown,
    /// As a Mermaid diagram, drawn from `text`.
    Mermaid,
    /// As its source: it has no look of its own, like a link definition.
    Source,
}

/// One top-level piece of a Markdown file: a paragraph, a list, a table, a
/// code block, and so on.
pub struct MdBlock {
    /// Where it is in the text, counted the way Dart counts.
    pub start: u32,
    pub end: u32,
    pub kind: MdKind,
    /// What to show, which may differ from the source, as for front matter.
    pub text: String,
}

pub struct MdDoc {
    pub blocks: Vec<MdBlock>,
    /// The link definitions, which each block needs to show the links that
    /// use them.
    pub definitions: String,
}

/// Splits a Markdown file into the blocks its preview shows and edits.
pub async fn editor_md_parse(text: String) -> MdDoc {
    let split = move || {
        let (blocks, definitions, _) = markdown::parse(&text);
        let places: Vec<usize> = blocks.iter().flat_map(|block| [block.range.start, block.range.end]).collect();
        // Blocks come in order and do not overlap, so the places only go up.
        let places = markdown::utf16_offsets(&text, &places);
        let at = |ix: usize| u32::try_from(places.get(ix).copied().unwrap_or_default()).unwrap_or(u32::MAX);
        let blocks = blocks
            .into_iter()
            .enumerate()
            .map(|(ix, block)| {
                let (kind, text) = match block.kind {
                    markdown::Kind::Markdown(text) => (MdKind::Markdown, text),
                    markdown::Kind::Mermaid(code) => (MdKind::Mermaid, code),
                    markdown::Kind::Source(text) => (MdKind::Source, text),
                };
                MdBlock {
                    start: at(ix * 2),
                    end: at(ix * 2 + 1),
                    kind,
                    text,
                }
            })
            .collect();
        MdDoc { blocks, definitions }
    };
    tokio::task::spawn_blocking(split).await.unwrap_or(MdDoc {
        blocks: Vec::new(),
        definitions: String::new(),
    })
}

/// Where an image a Markdown file names is.
pub enum MdPlace {
    /// On the web, over a secure line.
    Web,
    /// In the link itself, a `data:` one.
    Inline,
    /// A file, on the disk the Markdown file is on.
    File { path: String },
    /// Never loaded: it would reach another computer, or is not secure.
    Blocked,
}

/// Says where the image at `url` is, for a Markdown file in `folder`.
#[frb(sync)]
pub fn editor_md_place(url: String, folder: Option<String>) -> MdPlace {
    match markdown::place(&url, folder.as_deref().map(Path::new)) {
        markdown::Place::Web => MdPlace::Web,
        markdown::Place::Inline => MdPlace::Inline,
        markdown::Place::File(path) => MdPlace::File {
            path: path.to_string_lossy().into_owned(),
        },
        markdown::Place::Blocked => MdPlace::Blocked,
    }
}

/// A picture from the web, for a Markdown file or a GitHub page. Only
/// secure addresses on the open internet are asked, and a redirect is
/// followed only to another such address. None when it can't be shown. A
/// test asks nothing.
pub async fn editor_web_picture(url: String) -> Option<Vec<u8>> {
    if state::test_mode() {
        return None;
    }
    run(async move { somme_core::web_images::fetch(&url).await.ok() }).await
}

/// An image's bytes, and whether it is drawn with lines (SVG) or with dots.
pub struct MdImage {
    pub bytes: Vec<u8>,
    pub drawn: bool,
}

fn md_image(bytes: Vec<u8>, kind: markdown::ImageKind) -> MdImage {
    MdImage {
        bytes,
        drawn: kind == markdown::ImageKind::Drawn,
    }
}

/// Reads an image file a Markdown file shows, from the disk that file is
/// on. None when it can't be read or is not an image.
pub async fn editor_md_image(disk: u64, path: String) -> Option<MdImage> {
    let disk = disk_of(disk).ok()?;
    let file = PathBuf::from(&path);
    let bytes = disk.run(move |disk| disk.read(&file, markdown::IMAGE_LIMIT)).await.ok()?;
    let kind = markdown::image_kind(&bytes, &path)?;
    Some(md_image(bytes, kind))
}

/// The image inside a `data:` link.
pub async fn editor_md_inline(url: String) -> Option<MdImage> {
    let (bytes, kind) = tokio::task::spawn_blocking(move || markdown::inline_image(&url)).await.ok()??;
    Some(md_image(bytes, kind))
}

/// A Mermaid diagram as a picture.
pub struct MdDiagram {
    pub png: Vec<u8>,
    /// How big it asks to be shown. The picture has more dots, to stay sharp.
    pub width: f32,
    pub height: f32,
}

/// Draws a Mermaid diagram. A diagram that can't be drawn says why.
pub async fn editor_mermaid(code: String, dark: bool) -> Result<MdDiagram, ApiError> {
    match tokio::task::spawn_blocking(move || markdown::draw(&code, dark)).await {
        Ok(Ok(diagram)) => Ok(MdDiagram {
            png: diagram.png,
            width: diagram.width,
            height: diagram.height,
        }),
        Ok(Err(why)) => Err(ApiError::new("mermaid", why)),
        Err(_) => Err(ApiError::new("mermaid", "The diagram could not be drawn.")),
    }
}
