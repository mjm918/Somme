//! The files a shell on a server starts from, so that it tells where each
//! prompt and command begins.

const ZSHENV: &str = include_str!("../../somme-infrastructure/shell/zsh/zshenv");
const ZSH_HOOKS: &str = include_str!("../../somme-infrastructure/shell/zsh/somme.zsh");
const BASH_HOOKS: &str = include_str!("../../somme-infrastructure/shell/bash/somme.bash");
const START: &str = include_str!("../../somme-infrastructure/shell/remote.sh");

/// A file as it is written: Unix line ends, even built on Windows where
/// `sh` would read `in\r` for `in`, and one line end at the end.
fn text(raw: &str) -> String {
    format!("{}\n", raw.replace("\r\n", "\n").trim_end())
}

/// The files by name, `start` being the one `sh` runs. The marks' secret goes
/// beside them, in `token`.
pub fn files() -> [(&'static str, String); 4] {
    [(".zshenv", text(ZSHENV)), ("somme.zsh", text(ZSH_HOOKS)), ("somme.bash", text(BASH_HOOKS)), ("start", text(START))]
}

/// Whether this shell can take them, by its path or name.
pub fn fits(shell: &str) -> bool {
    matches!(shell.rsplit('/').next(), Some("zsh" | "bash"))
}
