//! What the code editor needs that is not drawing: reading and saving a
//! file's text, files not saved anywhere yet, files that open in another
//! app instead, and help from language servers.

pub mod big;
pub mod blame;
pub mod change;
pub mod complete;
pub mod endings;
pub mod jq;
pub mod language;
pub mod lsp;
pub mod markdown;
pub mod scratch;
pub mod servers;
pub mod system_open;
pub mod text;
pub mod tools;
