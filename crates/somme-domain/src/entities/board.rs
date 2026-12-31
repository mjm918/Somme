use crate::values::{Id, Sealed, Timestamp};

/// A board kept in Somme: its name, and the order its things are drawn in,
/// sealed with the vault. The things themselves are [`BoardPart`]s.
#[derive(Debug, Clone, PartialEq)]
pub struct Board {
    pub id: Id,
    pub document: Sealed,
    pub created_at: Timestamp,
    pub updated_at: Timestamp,
}

/// One thing on a board, or a picture one shows, sealed with the vault.
/// Each has a row of its own, so two devices that change different things
/// on a board at once both keep what they did.
#[derive(Debug, Clone, PartialEq)]
pub struct BoardPart {
    pub id: Id,
    pub board_id: Id,
    /// A picture's bytes. They are big and never change, so they are read
    /// only when asked for.
    pub picture: bool,
    pub document: Sealed,
    pub updated_at: Timestamp,
}

impl BoardPart {
    /// The row a thing has. Every device comes to the same one from the
    /// thing's own id, so a change on two of them meets in one row.
    pub fn row(board: Id, picture: bool, key: &str) -> Id {
        // FNV-1a, 128 bits. It tells rows apart; it hides nothing.
        let mut hash: u128 = 0x6c62_272e_07bb_0142_62b8_2175_6295_c58d;
        for byte in board.as_bytes().iter().chain(&[u8::from(picture)]).chain(key.as_bytes()) {
            hash ^= u128::from(*byte);
            hash = hash.wrapping_mul(0x0000_0000_0100_0000_0000_0000_0000_013b);
        }
        Id::from_u128(hash)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::values::new_id;

    #[test]
    fn a_thing_has_the_same_row_on_every_device_and_no_other_thing_has_it() {
        let (one, two) = (new_id(), new_id());
        assert_eq!(BoardPart::row(one, false, "a1"), BoardPart::row(one, false, "a1"));
        let rows = [
            BoardPart::row(one, false, "a1"),
            BoardPart::row(one, true, "a1"),
            BoardPart::row(one, false, "a2"),
            BoardPart::row(two, false, "a1"),
        ];
        for (i, row) in rows.iter().enumerate() {
            assert!(rows.iter().skip(i + 1).all(|other| other != row));
        }
    }
}
