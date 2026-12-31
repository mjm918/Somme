//! Voice typing: talk, and the words go into the command box. Whisper turns
//! the speech into text on this computer; nothing is sent anywhere. The model
//! is downloaded once, when the user asks, and checked against its known hash.

#[cfg_attr(any(target_os = "ios", target_os = "android"), path = "no_listen.rs")]
mod listen;
#[cfg_attr(any(target_os = "ios", target_os = "android"), path = "no_whisper.rs")]
mod whisper;

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Weak};
use std::time::{Duration, Instant};

use parking_lot::Mutex;
use serde::{Deserialize, Serialize};

use crate::download::{self, Pinned};
use crate::runtime;

pub use crate::download::megabytes;

/// A loaded model is let go after this long unused, to free its memory.
const KEEP_LOADED: Duration = Duration::from_secs(10 * 60);
const DOWNLOAD_REFRESH: Duration = Duration::from_millis(250);

/// Which Whisper model to use.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum VoiceModel {
    /// large-v3-turbo, stored at 5 bits: the most accurate, quick on a GPU.
    #[default]
    Best,
    /// small, for older computers.
    Small,
}

/// A file to download, pinned to one version so its hash never changes.
struct ModelFile {
    name: &'static str,
    pinned: Pinned,
}

const BEST: ModelFile = ModelFile {
    name: "ggml-large-v3-turbo-q5_0.bin",
    pinned: Pinned {
        url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo-q5_0.bin",
        size: 574_041_195,
        sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2",
    },
};

const SMALL: ModelFile = ModelFile {
    name: "ggml-small-q5_1.bin",
    pinned: Pinned {
        url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small-q5_1.bin",
        size: 190_085_487,
        sha256: "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb",
    },
};

/// Silero, which finds where in a recording someone speaks.
const VAD: ModelFile = ModelFile {
    name: "ggml-silero-v5.1.2.bin",
    pinned: Pinned {
        url: "https://huggingface.co/ggml-org/whisper-vad/resolve/9ffd54a1e1ee413ddf265af9913beaf518d1639b/ggml-silero-v5.1.2.bin",
        size: 885_098,
        sha256: "29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf",
    },
};

impl VoiceModel {
    fn file(self) -> &'static ModelFile {
        match self {
            Self::Best => &BEST,
            Self::Small => &SMALL,
        }
    }

    /// The download size, like "574 MB".
    pub fn size(self) -> String {
        megabytes(self.file().pinned.size + VAD.pinned.size)
    }
}

/// The languages offered, by Whisper's code. Whisper knows about 100; these
/// are the common ones. "auto" lets it guess from the speech.
pub const LANGUAGES: &[(&str, &str)] = &[
    ("auto", "Detect from speech"),
    ("en", "English"),
    ("ms", "Malay"),
    ("zh", "Chinese"),
    ("ta", "Tamil"),
    ("id", "Indonesian"),
    ("hi", "Hindi"),
    ("bn", "Bengali"),
    ("ar", "Arabic"),
    ("ja", "Japanese"),
    ("ko", "Korean"),
    ("es", "Spanish"),
    ("fr", "French"),
    ("de", "German"),
    ("pt", "Portuguese"),
    ("ru", "Russian"),
];

/// What voice typing is doing. `owner` is the terminal it works for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    Idle,
    /// Recording.
    Listening { owner: u64 },
    /// Turning the recording into text.
    Writing { owner: u64 },
}

struct Download {
    total: u64,
    progress: Arc<AtomicU64>,
    cancel: Arc<AtomicBool>,
}

struct Inner {
    phase: Phase,
    recording: Option<listen::Recording>,
    download: Option<Download>,
    /// What went wrong with the last download.
    download_error: Option<String>,
    used: Instant,
    /// For tests: no microphone and no model, and these are the words
    /// every recording turns into.
    pretend: Option<String>,
}

type Engine = Arc<Mutex<Option<(VoiceModel, whisper::Engine)>>>;

/// Voice typing for the whole app: one microphone, one loaded model.
pub struct Voice {
    /// Models are kept here: `voice` under the app's data folder.
    dir: PathBuf,
    inner: Mutex<Inner>,
    engine: Engine,
    /// Called after something the app shows changed.
    changed: Box<dyn Fn() + Send + Sync>,
}

impl Voice {
    /// Needs the core's runtime to be up: it lets an unused model go now and then.
    pub fn new(data_dir: &Path, changed: impl Fn() + Send + Sync + 'static) -> Arc<Self> {
        let voice = Arc::new(Self {
            dir: data_dir.join("voice"),
            inner: Mutex::new(Inner {
                phase: Phase::Idle,
                recording: None,
                download: None,
                download_error: None,
                used: Instant::now(),
                pretend: None,
            }),
            engine: Arc::default(),
            changed: Box::new(changed),
        });
        let weak: Weak<Self> = Arc::downgrade(&voice);
        runtime::handle().spawn(async move {
            loop {
                tokio::time::sleep(Duration::from_secs(60)).await;
                let Some(voice) = weak.upgrade() else { return };
                let idle = {
                    let inner = voice.inner.lock();
                    inner.phase == Phase::Idle && inner.used.elapsed() > KEEP_LOADED
                };
                if idle {
                    let engine = voice.engine.clone();
                    let _ = tokio::task::spawn_blocking(move || drop(engine.lock().take())).await;
                }
            }
        });
        voice
    }

    /// For tests: with words given, nothing real is used. The model counts
    /// as downloaded, no microphone opens, and every recording turns into
    /// these words.
    pub fn pretend(&self, words: Option<String>) {
        self.inner.lock().pretend = words;
        (self.changed)();
    }

    pub fn phase(&self) -> Phase {
        self.inner.lock().phase
    }

    /// How loud the microphone is right now while listening, from 0 to 1.
    pub fn level(&self) -> f32 {
        self.inner.lock().recording.as_ref().map_or(0., listen::Recording::level)
    }

    /// How far the download is: bytes here, and bytes in all.
    pub fn download(&self) -> Option<(u64, u64)> {
        self.inner.lock().download.as_ref().map(|download| (download.progress.load(Ordering::Relaxed).min(download.total), download.total))
    }

    pub fn download_error(&self) -> Option<String> {
        self.inner.lock().download_error.clone()
    }

    fn path(&self, file: &ModelFile) -> PathBuf {
        self.dir.join(file.name)
    }

    fn here(&self, file: &ModelFile) -> bool {
        std::fs::metadata(self.path(file)).is_ok_and(|meta| meta.len() == file.pinned.size)
    }

    /// The model and the speech finder are downloaded whole.
    pub fn ready(&self, model: VoiceModel) -> bool {
        self.inner.lock().pretend.is_some() || [model.file(), &VAD].iter().all(|file| self.here(file))
    }

    /// Downloads `model` and the speech finder, checking each against its hash.
    pub fn start_download(self: &Arc<Self>, model: VoiceModel) {
        let files: Vec<(&'static ModelFile, PathBuf)> =
            [&VAD, model.file()].into_iter().filter(|file| !self.here(file)).map(|file| (file, self.path(file))).collect();
        let total = files.iter().map(|(file, _)| file.pinned.size).sum();
        let progress = Arc::new(AtomicU64::new(0));
        let cancel = Arc::new(AtomicBool::new(false));
        {
            let mut inner = self.inner.lock();
            if inner.download.is_some() {
                return;
            }
            inner.download_error = None;
            inner.download = Some(Download {
                total,
                progress: progress.clone(),
                cancel: cancel.clone(),
            });
        }
        (self.changed)();
        let voice = self.clone();
        runtime::handle().spawn(async move {
            let fetch = fetch_all(&voice.dir, files, &progress, &cancel);
            tokio::pin!(fetch);
            let result = loop {
                tokio::select! {
                    result = &mut fetch => break result,
                    () = tokio::time::sleep(DOWNLOAD_REFRESH) => (voice.changed)(),
                }
            };
            {
                let mut inner = voice.inner.lock();
                inner.download = None;
                inner.download_error = result.err();
            }
            (voice.changed)();
        });
    }

    pub fn cancel_download(&self) {
        if let Some(download) = &self.inner.lock().download {
            download.cancel.store(true, Ordering::Relaxed);
        }
        (self.changed)();
    }

    /// Deletes `model` from disk. The speech finder stays: it is tiny.
    pub fn delete(&self, model: VoiceModel) {
        if let Some(mut engine) = self.engine.try_lock() {
            if engine.as_ref().is_some_and(|(loaded, _)| *loaded == model) {
                *engine = None;
            }
        }
        let _ = std::fs::remove_file(self.path(model.file()));
        (self.changed)();
    }

    /// Starts recording for the terminal `owner`, and loads `model`
    /// meanwhile. Opening the microphone can take a moment, so call it off
    /// the UI thread.
    pub fn listen(&self, owner: u64, model: VoiceModel) -> Result<(), String> {
        let pretend = {
            let inner = self.inner.lock();
            if inner.phase != Phase::Idle {
                return Err("Voice typing is busy in another tab.".to_owned());
            }
            inner.pretend.is_some()
        };
        if !self.ready(model) {
            return Err("The voice model isn't downloaded yet.".to_owned());
        }
        let recording = if pretend { listen::pretend()? } else { listen::start()? };
        {
            let mut inner = self.inner.lock();
            // Another tab got in while the microphone opened.
            if inner.phase != Phase::Idle {
                return Err("Voice typing is busy in another tab.".to_owned());
            }
            inner.recording = Some(recording);
            inner.phase = Phase::Listening { owner };
            inner.used = Instant::now();
        }
        if !pretend {
            let (engine, path) = (self.engine.clone(), self.path(model.file()));
            runtime::handle().spawn_blocking(move || {
                if let Err(err) = load(&engine, model, &path) {
                    tracing::warn!("{err}");
                }
            });
        }
        (self.changed)();
        Ok(())
    }

    /// Stops recording and gives the words spoken. Slow: call it off the UI
    /// thread. `language` is a code like "en", or "auto".
    pub fn finish(&self, model: VoiceModel, language: &str) -> Result<String, String> {
        let (recording, pretend) = {
            let mut inner = self.inner.lock();
            let (Some(recording), Phase::Listening { owner }) = (inner.recording.take(), inner.phase) else {
                return Err("Voice typing wasn't listening.".to_owned());
            };
            inner.phase = Phase::Writing { owner };
            (recording, inner.pretend.clone())
        };
        (self.changed)();
        let result = recording.finish().and_then(|samples| match pretend {
            Some(words) => Ok(words),
            None => {
                load(&self.engine, model, &self.path(model.file()))?;
                let engine = self.engine.lock();
                let (_, loaded) = engine.as_ref().ok_or("The voice model isn't loaded.")?;
                loaded.transcribe(&samples, language, &self.path(&VAD))
            }
        });
        {
            let mut inner = self.inner.lock();
            inner.phase = Phase::Idle;
            inner.used = Instant::now();
        }
        (self.changed)();
        result
    }

    /// Stops recording for `owner`, a terminal that has closed.
    pub fn release(&self, owner: u64) {
        if self.phase() == (Phase::Listening { owner }) {
            self.cancel();
        }
    }

    /// Stops recording without writing anything.
    pub fn cancel(&self) {
        let recording = {
            let mut inner = self.inner.lock();
            if matches!(inner.phase, Phase::Listening { .. }) {
                inner.phase = Phase::Idle;
            }
            inner.recording.take()
        };
        if let Some(recording) = recording {
            // Closing the microphone waits for it.
            std::thread::spawn(move || drop(recording.finish()));
        }
        (self.changed)();
    }

    /// Lets go of the microphone and the model, before the app ends:
    /// whisper.cpp stops the app with an error if the model is still on the
    /// graphics card then.
    pub fn shutdown(&self) {
        self.inner.lock().recording = None;
        if let Some(mut engine) = self.engine.try_lock() {
            *engine = None;
        }
    }
}

/// Loads `model` unless it is loaded already. Slow the first time.
fn load(engine: &Mutex<Option<(VoiceModel, whisper::Engine)>>, model: VoiceModel, path: &Path) -> Result<(), String> {
    let mut engine = engine.lock();
    if engine.as_ref().is_some_and(|(loaded, _)| *loaded == model) {
        return Ok(());
    }
    *engine = None;
    *engine = Some((model, whisper::Engine::load(path)?));
    Ok(())
}

async fn fetch_all(dir: &Path, files: Vec<(&'static ModelFile, PathBuf)>, progress: &AtomicU64, cancel: &AtomicBool) -> Result<(), String> {
    tokio::fs::create_dir_all(dir).await.map_err(|err| format!("Could not make the voice folder: {err}"))?;
    let client = download::client()?;
    for (file, path) in files {
        download::fetch(&client, &file.pinned, &path, "the voice model", progress, cancel).await?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::AtomicUsize;

    use super::*;

    #[test]
    fn a_pretend_voice_goes_through_every_phase() {
        runtime::init().unwrap();
        let dir = tempfile::tempdir().unwrap();
        let told = Arc::new(AtomicUsize::new(0));
        let count = told.clone();
        let voice = Voice::new(dir.path(), move || {
            count.fetch_add(1, Ordering::Relaxed);
        });
        // Nothing is downloaded, so there is nothing to listen with.
        assert!(!voice.ready(VoiceModel::Best));
        assert_eq!(voice.listen(1, VoiceModel::Best).unwrap_err(), "The voice model isn't downloaded yet.");
        assert_eq!(voice.finish(VoiceModel::Best, "auto").unwrap_err(), "Voice typing wasn't listening.");

        voice.pretend(Some("list the files".to_owned()));
        assert!(voice.ready(VoiceModel::Best) && voice.ready(VoiceModel::Small));
        voice.listen(7, VoiceModel::Best).unwrap();
        assert_eq!(voice.phase(), Phase::Listening { owner: 7 });
        assert!(voice.level() > 0.);
        // One microphone: another terminal waits.
        assert_eq!(voice.listen(8, VoiceModel::Best).unwrap_err(), "Voice typing is busy in another tab.");
        assert_eq!(voice.finish(VoiceModel::Best, "en").unwrap(), "list the files");
        assert_eq!(voice.phase(), Phase::Idle);
        assert_eq!(voice.level(), 0.);

        // Stopping without writing, and a terminal that closes while it listens.
        voice.listen(7, VoiceModel::Small).unwrap();
        voice.cancel();
        assert_eq!(voice.phase(), Phase::Idle);
        voice.listen(7, VoiceModel::Small).unwrap();
        voice.release(8);
        assert_eq!(voice.phase(), Phase::Listening { owner: 7 });
        voice.release(7);
        assert_eq!(voice.phase(), Phase::Idle);
        assert!(told.load(Ordering::Relaxed) >= 6);
        voice.shutdown();
    }

    #[test]
    fn sizes_count_the_speech_finder_too() {
        assert_eq!(VoiceModel::Best.size(), "575 MB");
        assert_eq!(VoiceModel::Small.size(), "191 MB");
        assert!(LANGUAGES.iter().any(|(code, _)| *code == "auto"));
    }
}
