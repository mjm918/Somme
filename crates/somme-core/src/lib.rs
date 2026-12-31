//! Somme's app logic with no UI toolkit in it. The Flutter app talks to this
//! crate through a thin bridge; nothing here knows how a screen is drawn.

pub mod ai;
pub mod automations;
pub mod bin;
pub mod board_format;
pub mod computer;
pub mod credits;
pub mod devices;
pub mod download;
pub mod editor;
pub mod files;
pub mod filter;
pub mod fonts;
pub mod git;
pub mod github;
pub mod host_os;
pub mod looks;
pub mod settings_sync;
pub mod mcp;
pub mod no_window;
pub mod open_with;
pub mod phone;
pub mod pinned;
pub mod runtime;
pub mod search;
pub mod services;
pub mod settings;
pub mod terminal;
pub mod update;
pub mod voice;
pub mod web_images;

/// Has the app show web pages itself: see `browser::shown_by`.
pub use somme_infrastructure::browser::shown_by as show_pages;

/// The name people see. Data folders and keychain entries keep their old names.
pub const APP_NAME: &str = "Somme";
