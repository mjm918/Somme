//! Boards kept in Somme, on a real database and vault: sealed, one row for
//! each thing, and whole when two devices change one at once.

use std::path::Path;
use std::sync::{Arc, Mutex};

use somme_application::dto::BoardChange;
use somme_application::ports::{CryptoError, KeyStore, MasterKey};
use somme_application::services::{BoardService, VaultService};
use somme_domain::{Board, BoardPart, BoardPartRepository, Repository, new_id};
use somme_infrastructure::crypto::XChaChaVaultCrypto;
use somme_infrastructure::db::{Backend, SqlRepository, Store};

#[derive(Default)]
struct MemoryKeys(Mutex<Option<MasterKey>>);

impl KeyStore for MemoryKeys {
    fn load(&self) -> Option<MasterKey> {
        self.0.lock().unwrap().clone()
    }

    fn store(&self, key: &MasterKey) -> Result<(), CryptoError> {
        *self.0.lock().unwrap() = Some(key.clone());
        Ok(())
    }

    fn clear(&self) -> Result<(), CryptoError> {
        *self.0.lock().unwrap() = None;
        Ok(())
    }
}

async fn open(path: &Path) -> (Arc<SqlRepository>, Arc<VaultService>, BoardService) {
    let repo = Arc::new(SqlRepository::new(Arc::new(Store::new(Backend::open_local(path).await.unwrap()))));
    let vault = Arc::new(VaultService::new(repo.clone(), Arc::new(XChaChaVaultCrypto), Arc::new(MemoryKeys::default())));
    vault.setup("master password", false).await.unwrap();
    let boards = BoardService::new(repo.clone(), repo.clone(), vault.clone());
    (repo, vault, boards)
}

fn thing(id: &str, text: &str) -> (String, String) {
    (id.to_owned(), serde_json::json!({ "id": id, "kind": "sticky", "text": text }).to_string())
}

fn change(order: &[&str], put: Vec<(String, String)>, drop: &[&str]) -> BoardChange {
    let own = |ids: &[&str]| ids.iter().map(|id| (*id).to_owned()).collect();
    BoardChange { name: None, order: own(order), put, drop: own(drop) }
}

fn ids(items: &[String]) -> Vec<String> {
    items.iter().map(|text| serde_json::from_str::<serde_json::Value>(text).unwrap()["id"].as_str().unwrap().to_owned()).collect()
}

#[tokio::test]
async fn a_board_is_sealed_and_comes_back_in_order() {
    let dir = tempfile::tempdir().unwrap();
    let (repo, vault, boards) = open(&dir.path().join("b.db")).await;
    let id = new_id();
    let made = boards
        .change(id, BoardChange { name: Some("  Order   flow ".into()), ..change(&["b", "a"], vec![thing("a", "pay the bill"), thing("b", "cart")], &[]) })
        .await
        .unwrap();
    assert_eq!((made.name.as_str(), made.count), ("Order flow", 2));

    let seen = boards.open(id).await.unwrap().unwrap();
    assert_eq!(ids(&seen.items), ["b", "a"]);

    // Nothing in the database reads as what is on the board, or its name.
    for part in repo.of_board(id, false).await.unwrap() {
        assert!(!part.document.as_str().contains("bill") && !part.document.as_str().contains("cart"));
    }
    let row: Board = repo.get(id).await.unwrap().unwrap();
    assert!(!row.document.as_str().contains("flow"));

    // One thing changed is one row written; the other stays as it was.
    let before = repo.get(BoardPart::row(id, false, "b")).await.unwrap().map(|p: BoardPart| p.document);
    boards.change(id, change(&["b", "a"], vec![thing("a", "paid")], &[])).await.unwrap();
    let after = repo.get(BoardPart::row(id, false, "b")).await.unwrap().map(|p: BoardPart| p.document);
    assert_eq!(before, after);

    boards.change(id, change(&["a"], vec![], &["b"])).await.unwrap();
    assert_eq!(ids(&boards.open(id).await.unwrap().unwrap().items), ["a"]);
    assert_eq!(boards.list().await.unwrap()[0].name, "Order flow", "a change without a name keeps it");

    vault.lock().await.unwrap();
    assert!(boards.list().await.is_err() && boards.open(id).await.is_err());
}

#[tokio::test]
async fn things_two_devices_added_at_once_are_both_there() {
    let dir = tempfile::tempdir().unwrap();
    let (_repo, _vault, boards) = open(&dir.path().join("b.db")).await;
    let id = new_id();
    boards.change(id, change(&["a"], vec![thing("a", "one")], &[])).await.unwrap();
    // Each knew only of its own new thing when it wrote the order.
    boards.change(id, change(&["a", "mine"], vec![thing("mine", "from the computer")], &[])).await.unwrap();
    boards.change(id, change(&["a", "theirs"], vec![thing("theirs", "from the phone")], &[])).await.unwrap();
    let seen = boards.open(id).await.unwrap().unwrap();
    assert_eq!(ids(&seen.items), ["a", "theirs", "mine"], "what the order doesn't know goes on top");
    assert_eq!(seen.board.count, 3);
}

#[tokio::test]
async fn pictures_are_kept_once_and_read_only_when_asked_for() {
    let dir = tempfile::tempdir().unwrap();
    let (_repo, _vault, boards) = open(&dir.path().join("b.db")).await;
    let id = new_id();
    boards.change(id, change(&["a"], vec![thing("a", "x")], &[])).await.unwrap();
    let keys = || vec!["img-1".to_owned(), "img-2".to_owned()];
    assert_eq!(boards.missing_pictures(id, keys()).await.unwrap(), keys());
    boards.put_picture(id, "img-1".into(), "AAAA".into()).await.unwrap();
    assert_eq!(boards.missing_pictures(id, keys()).await.unwrap(), ["img-2"]);
    assert_eq!(boards.picture(id, "img-1").await.unwrap().as_deref(), Some("AAAA"));
    assert_eq!(boards.picture(id, "img-2").await.unwrap(), None);
    assert_eq!(boards.open(id).await.unwrap().unwrap().items.len(), 1, "a picture is not a thing");
    assert!(boards.put_picture(id, "big".into(), "A".repeat(9 * 1024 * 1024)).await.is_err());

    boards.delete(id).await.unwrap();
    assert!(boards.open(id).await.unwrap().is_none());
    assert_eq!(boards.picture(id, "img-1").await.unwrap(), None);
}

#[tokio::test]
async fn a_thing_that_is_not_what_it_says_is_left_out() {
    let dir = tempfile::tempdir().unwrap();
    let (_repo, _vault, boards) = open(&dir.path().join("b.db")).await;
    let id = new_id();
    boards
        .change(id, change(&["a"], vec![("a".into(), "not json".into()), ("b".into(), thing("c", "x").1)], &[]))
        .await
        .unwrap();
    assert!(boards.open(id).await.unwrap().unwrap().items.is_empty());
}
