//! Boards kept in Somme, so they are on every device of the account. They
//! are sealed with the vault: the server that syncs them can't read them.

use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use serde::{Deserialize, Serialize};
use somme_domain::{Board, BoardPart, BoardPartRepository, DomainError, Id, Repository, now};
use zeroize::Zeroizing;

use crate::dto::{BoardChange, BoardContent, BoardView};
use crate::error::{AppError, AppResult};
use crate::services::VaultService;

/// The most a picture may be, as it is written: about 6 MB of bytes. Bigger
/// ones would hold up everything else that syncs.
const MOST_PICTURE: usize = 8 * 1024 * 1024;
const LONGEST_NAME: usize = 120;

/// What a board's own row holds.
#[derive(Clone, Default, Serialize, Deserialize)]
struct Head {
    name: String,
    #[serde(default)]
    order: Vec<String>,
}

/// What a picture's row holds.
#[derive(Serialize, Deserialize)]
struct Picture {
    id: String,
    data: String,
}

/// The one field of a thing that is read here.
#[derive(Deserialize)]
struct Named {
    id: String,
}

pub struct BoardService {
    boards: Arc<dyn Repository<Board>>,
    parts: Arc<dyn BoardPartRepository>,
    vault: Arc<VaultService>,
    /// One change at a time: each reads the board's row before it writes it.
    turn: tokio::sync::Mutex<()>,
}

fn invalid(text: impl Into<String>) -> AppError {
    AppError::Domain(DomainError::Invalid(text.into()))
}

fn view(board: &Board, head: &Head) -> BoardView {
    BoardView { id: board.id, name: head.name.clone(), count: head.order.len(), created_at: board.created_at, updated_at: board.updated_at }
}

impl BoardService {
    pub fn new(boards: Arc<dyn Repository<Board>>, parts: Arc<dyn BoardPartRepository>, vault: Arc<VaultService>) -> Self {
        Self { boards, parts, vault, turn: tokio::sync::Mutex::new(()) }
    }

    fn unlocked(&self) -> AppResult<()> {
        if self.vault.is_unlocked() { Ok(()) } else { Err(AppError::VaultLocked) }
    }

    fn head(&self, board: &Board) -> Option<Head> {
        serde_json::from_str(&self.vault.open(&board.document).ok()?).ok()
    }

    /// Every board, the last changed first.
    pub async fn list(&self) -> AppResult<Vec<BoardView>> {
        self.unlocked()?;
        let mut all: Vec<_> = self.boards.list().await?.iter().filter_map(|b| Some(view(b, &self.head(b)?))).collect();
        all.sort_by_key(|b| std::cmp::Reverse(b.updated_at));
        Ok(all)
    }

    /// What is on a board. None when it is gone.
    pub async fn open(&self, id: Id) -> AppResult<Option<BoardContent>> {
        self.unlocked()?;
        let Some(board) = self.boards.get(id).await? else { return Ok(None) };
        let head = self.head(&board).ok_or_else(|| invalid("This board can't be read."))?;
        let mut items: Vec<(String, String)> = Vec::new();
        for part in self.parts.of_board(id, false).await? {
            let Ok(text) = self.vault.open(&part.document) else { continue };
            let Ok(Named { id }) = serde_json::from_str(&text) else { continue };
            items.push((id, text.to_string()));
        }
        // Two devices that each added a thing at once keep both things but
        // only one of the two orders: what it doesn't know goes on top.
        let place: HashMap<&str, usize> = head.order.iter().enumerate().map(|(i, id)| (id.as_str(), i)).collect();
        items.sort_by(|a, b| {
            let at = |id: &str| place.get(id).copied().unwrap_or(usize::MAX);
            at(&a.0).cmp(&at(&b.0)).then_with(|| a.0.cmp(&b.0))
        });
        let mut seen = view(&board, &head);
        seen.count = items.len();
        Ok(Some(BoardContent { board: seen, items: items.into_iter().map(|(_, text)| text).collect() }))
    }

    /// Puts a change on a board, or makes the board when there is none with
    /// this id.
    pub async fn change(&self, id: Id, change: BoardChange) -> AppResult<BoardView> {
        self.unlocked()?;
        let _turn = self.turn.lock().await;
        let stamp = now();
        let was = self.boards.get(id).await?;
        let mut head = match &was {
            Some(board) => self.head(board).ok_or_else(|| invalid("This board can't be read."))?,
            None => Head { name: "Untitled board".into(), order: vec![] },
        };
        if let Some(name) = change.name {
            let name: String = name.split_whitespace().collect::<Vec<_>>().join(" ").chars().take(LONGEST_NAME).collect();
            if !name.is_empty() {
                head.name = name;
            }
        }
        for (key, text) in &change.put {
            if serde_json::from_str::<Named>(text).is_ok_and(|thing| thing.id == *key) {
                self.put(id, false, key, text, stamp).await?;
            }
        }
        for key in &change.drop {
            self.parts.delete(BoardPart::row(id, false, key)).await?;
        }
        head.order = change.order;
        // The board's own row goes last: a device that sees it changed finds
        // its things there.
        let board = Board {
            id,
            document: self.vault.seal(&Zeroizing::new(serde_json::to_string(&head).map_err(|e| invalid(e.to_string()))?))?,
            created_at: was.map_or(stamp, |b| b.created_at),
            updated_at: stamp,
        };
        self.boards.save(&board).await?;
        Ok(view(&board, &head))
    }

    async fn put(&self, board: Id, picture: bool, key: &str, text: &str, stamp: i64) -> AppResult<()> {
        let part = BoardPart { id: BoardPart::row(board, picture, key), board_id: board, picture, document: self.vault.seal(text)?, updated_at: stamp };
        Ok(self.parts.save(&part).await?)
    }

    /// Which of these pictures the board doesn't have yet.
    pub async fn missing_pictures(&self, board: Id, keys: Vec<String>) -> AppResult<Vec<String>> {
        let have: HashSet<Id> = self.parts.picture_rows(board).await?.into_iter().collect();
        Ok(keys.into_iter().filter(|key| !have.contains(&BoardPart::row(board, true, key))).collect())
    }

    /// Keeps a picture a board shows. `data` is its bytes in base64.
    pub async fn put_picture(&self, board: Id, key: String, data: String) -> AppResult<()> {
        self.unlocked()?;
        if data.len() > MOST_PICTURE {
            return Err(invalid("That picture is too big to be on your other devices. 6 MB is the most."));
        }
        let text = serde_json::to_string(&Picture { id: key.clone(), data }).map_err(|e| invalid(e.to_string()))?;
        self.put(board, true, &key, &text, now()).await
    }

    /// A picture's bytes in base64. None when it is not here, or not yet.
    pub async fn picture(&self, board: Id, key: &str) -> AppResult<Option<String>> {
        self.unlocked()?;
        let Some(part) = self.parts.get(BoardPart::row(board, true, key)).await? else { return Ok(None) };
        let text = self.vault.open(&part.document)?;
        Ok(serde_json::from_str::<Picture>(&text).ok().map(|picture| picture.data))
    }

    /// Deletes a board and all that is on it.
    pub async fn delete(&self, id: Id) -> AppResult<()> {
        let _turn = self.turn.lock().await;
        self.boards.delete(id).await?;
        Ok(self.parts.delete_of(id).await?)
    }
}
