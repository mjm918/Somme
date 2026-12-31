//! Boards kept in Somme, on every device of the account. They are sealed
//! with the vault, so all of this needs it open.

use somme_application::dto::{BoardChange, BoardView};

use super::app::{parse_id, run, ApiError};
use super::data::changed;
use crate::state;

/// A board kept in Somme, without what is on it.
pub struct KeptBoardDto {
    pub id: String,
    pub name: String,
    /// How many things are on it.
    pub count: u32,
    pub created_at: i64,
    pub updated_at: i64,
}

pub struct BoardContentDto {
    pub board: KeptBoardDto,
    /// Each thing as JSON, in the order they are drawn.
    pub items: Vec<String>,
}

/// A new or changed thing: its id, and the thing as JSON.
pub struct BoardThingDto {
    pub id: String,
    pub json: String,
}

impl From<BoardView> for KeptBoardDto {
    fn from(b: BoardView) -> Self {
        Self {
            id: b.id.to_string(),
            name: b.name,
            count: u32::try_from(b.count).unwrap_or(u32::MAX),
            created_at: b.created_at,
            updated_at: b.updated_at,
        }
    }
}

/// An id for a new board.
#[flutter_rust_bridge::frb(sync)]
pub fn board_new_id() -> String {
    somme_domain::new_id().to_string()
}

/// Every board, the last changed first.
pub async fn boards_list() -> Result<Vec<KeptBoardDto>, ApiError> {
    let boards = state::app()?.services.boards.clone();
    Ok(run(async move { boards.list().await }).await?.into_iter().map(Into::into).collect())
}

/// What is on a board. None when it was deleted.
pub async fn board_open(id: String) -> Result<Option<BoardContentDto>, ApiError> {
    let boards = state::app()?.services.boards.clone();
    let id = parse_id(&id)?;
    let seen = run(async move { boards.open(id).await }).await?;
    Ok(seen.map(|seen| BoardContentDto { board: seen.board.into(), items: seen.items }))
}

/// Puts a change on a board, or makes the board when there is none with
/// this id. `order` is the ids of all its things as they are drawn.
pub async fn board_change(
    id: String,
    name: Option<String>,
    order: Vec<String>,
    put: Vec<BoardThingDto>,
    drop: Vec<String>,
) -> Result<KeptBoardDto, ApiError> {
    let boards = state::app()?.services.boards.clone();
    let id = parse_id(&id)?;
    let change = BoardChange { name, order, put: put.into_iter().map(|thing| (thing.id, thing.json)).collect(), drop };
    Ok(changed(run(async move { boards.change(id, change).await }).await?.into()))
}

pub async fn board_delete(id: String) -> Result<(), ApiError> {
    let boards = state::app()?.services.boards.clone();
    let id = parse_id(&id)?;
    Ok(changed(run(async move { boards.delete(id).await }).await?))
}

/// Which of these pictures the board doesn't have yet.
pub async fn board_missing_pictures(id: String, pictures: Vec<String>) -> Result<Vec<String>, ApiError> {
    let boards = state::app()?.services.boards.clone();
    let id = parse_id(&id)?;
    Ok(run(async move { boards.missing_pictures(id, pictures).await }).await?)
}

/// Keeps a picture the board shows. `data` is its bytes in base64.
pub async fn board_put_picture(id: String, picture: String, data: String) -> Result<(), ApiError> {
    let boards = state::app()?.services.boards.clone();
    let id = parse_id(&id)?;
    Ok(run(async move { boards.put_picture(id, picture, data).await }).await?)
}

/// A picture's bytes in base64. None when it is not here yet.
pub async fn board_picture(id: String, picture: String) -> Result<Option<String>, ApiError> {
    let boards = state::app()?.services.boards.clone();
    let id = parse_id(&id)?;
    Ok(run(async move { boards.picture(id, &picture).await }).await?)
}
