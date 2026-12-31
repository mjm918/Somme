//! What goes between Somme and the keeper, over a Unix socket, and to a
//! server over SSH: frames of a kind, a length and a body.
//!
//! A keeper outlives the Somme that started it, so after an update an older
//! one talks to a newer Somme. Kinds and fields are only ever added, never
//! changed, and both sides pass over a kind they don't know.

use std::io::{self, Read, Write};

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use somme_application::ports::TermSize;

/// No frame is longer: a screen written down is at most a few megabytes.
const MOST: usize = 64 * 1024 * 1024;

/// Why a shell can't be gone on with, in a `No`: it is not there any more.
pub const ENDED: &str = "That terminal has ended.";

macro_rules! kinds {
    ($($(#[$doc:meta])* $name:ident = $code:literal,)*) => {
        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        pub enum Kind { $($(#[$doc])* $name = $code,)* }

        impl Kind {
            fn of(code: u8) -> Option<Self> {
                match code { $($code => Some(Self::$name),)* _ => None }
            }
        }
    };
}

kinds! {
    // To the keeper. The first frame says what the connection is for.
    /// Start a shell, and stay with it.
    Spawn = 1,
    /// Stay with a shell that runs already.
    Attach = 2,
    /// Say which shells are here.
    List = 3,
    /// End one shell. Also sent about the shell of a connection, on it.
    End = 4,
    /// End all that no Somme shows.
    EndAll = 5,
    // To the keeper, about the shell of this connection.
    Input = 10,
    Resize = 11,
    /// The screen written down, so the output before it can go.
    Screen = 12,
    /// Something of Somme's own, given back with the shell.
    Memo = 13,
    // From the keeper.
    Started = 20,
    No = 21,
    Shells = 22,
    Output = 30,
    /// The shell ended, and why.
    Closed = 31,
    // From the keeper, when Somme comes back: what happened so far.
    /// How long ago what follows was printed.
    Age = 40,
    /// The screen written down last, before the rest.
    Before = 41,
    Printed = 42,
    Sized = 43,
    /// All of it was sent. From here on it is as it happens.
    Live = 44,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Size {
    pub cols: u16,
    pub rows: u16,
}

impl From<TermSize> for Size {
    fn from(size: TermSize) -> Self {
        Self { cols: size.cols, rows: size.rows }
    }
}

impl From<Size> for TermSize {
    fn from(size: Size) -> Self {
        Self { cols: size.cols, rows: size.rows }
    }
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Spawn {
    pub size: Size,
    #[serde(default)]
    pub dir: Option<String>,
    #[serde(default)]
    pub marks: Option<String>,
    /// The settings the shell starts with, in place of the keeper's own. On a
    /// server these are of the login that asks, not of the first one ever.
    #[serde(default)]
    pub vars: Option<Vec<(String, String)>>,
}

#[derive(Debug, Default, Serialize, Deserialize)]
pub struct Which {
    pub id: String,
    /// This Somme has the shell's screen as it was after so many bytes. When
    /// the rest is still there, only that is sent.
    #[serde(default)]
    pub from: Option<u64>,
    /// Take it from the Somme that shows it now: that one's link is dead, and
    /// a server may not know for a long time.
    #[serde(default)]
    pub take: bool,
}

/// A shell is there, and this connection is its own now.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Started {
    pub id: String,
    pub hooks: bool,
    #[serde(default)]
    pub marks: Option<String>,
    #[serde(default)]
    pub pid: Option<u32>,
    #[serde(default)]
    pub memo: Option<String>,
    /// What follows goes on from [`Which::from`].
    #[serde(default)]
    pub goes_on: bool,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Here {
    pub id: String,
    /// A Somme shows it now.
    pub taken: bool,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Live {
    /// Output was left out: there was too much of it.
    pub gap: bool,
    /// How many bytes the shell has printed so far.
    pub at: u64,
}

pub fn write(out: &mut impl Write, kind: Kind, body: &[u8]) -> io::Result<()> {
    let mut head = [0; 5];
    head[0] = kind as u8;
    head[1..].copy_from_slice(&(body.len() as u32).to_be_bytes());
    // One write for the usual small frame, so it goes at once.
    if body.len() <= 64 * 1024 {
        let mut all = Vec::with_capacity(head.len() + body.len());
        all.extend_from_slice(&head);
        all.extend_from_slice(body);
        return out.write_all(&all);
    }
    out.write_all(&head)?;
    out.write_all(body)
}

pub fn write_json(out: &mut impl Write, kind: Kind, body: &impl Serialize) -> io::Result<()> {
    write(out, kind, &serde_json::to_vec(body)?)
}

/// The next frame of a kind that is known. None at the end.
pub fn read(from: &mut impl Read) -> io::Result<Option<(Kind, Vec<u8>)>> {
    loop {
        let mut head = [0; 5];
        match from.read_exact(&mut head) {
            Ok(()) => {}
            Err(err) if err.kind() == io::ErrorKind::UnexpectedEof => return Ok(None),
            Err(err) => return Err(err),
        }
        let len = u32::from_be_bytes([head[1], head[2], head[3], head[4]]) as usize;
        if len > MOST {
            return Err(io::Error::other("a frame is too long"));
        }
        let mut body = vec![0; len];
        from.read_exact(&mut body)?;
        if let Some(kind) = Kind::of(head[0]) {
            return Ok(Some((kind, body)));
        }
    }
}

/// Frames that come in pieces of any length.
#[derive(Default)]
pub struct Frames(Vec<u8>);

impl Frames {
    pub fn push(&mut self, bytes: &[u8]) {
        self.0.extend_from_slice(bytes);
    }

    /// The next whole frame of a kind that is known, once all of it is here.
    pub fn next(&mut self) -> io::Result<Option<(Kind, Vec<u8>)>> {
        while let Some(head) = self.0.first_chunk::<5>() {
            let len = u32::from_be_bytes([head[1], head[2], head[3], head[4]]) as usize;
            if len > MOST {
                return Err(io::Error::other("a frame is too long"));
            }
            if self.0.len() < 5 + len {
                return Ok(None);
            }
            let kind = Kind::of(head[0]);
            let rest = self.0.split_off(5 + len);
            let mut body = std::mem::replace(&mut self.0, rest);
            body.drain(..5);
            if let Some(kind) = kind {
                return Ok(Some((kind, body)));
            }
        }
        Ok(None)
    }
}

pub fn json<T: DeserializeOwned>(body: &[u8]) -> io::Result<T> {
    serde_json::from_slice(body).map_err(io::Error::other)
}

/// A number, then the rest: a place in the output, or a size, before bytes.
pub fn numbered(number: u64, rest: &[u8]) -> Vec<u8> {
    let mut all = number.to_be_bytes().to_vec();
    all.extend_from_slice(rest);
    all
}

pub fn split_number(body: &[u8]) -> Option<(u64, &[u8])> {
    let (number, rest) = body.split_first_chunk::<8>()?;
    Some((u64::from_be_bytes(*number), rest))
}

/// A size as a number, for [`numbered`].
pub fn pack(size: TermSize) -> u64 {
    u64::from(size.cols) << 16 | u64::from(size.rows)
}

pub fn unpack(number: u64) -> TermSize {
    TermSize { cols: (number >> 16) as u16, rows: number as u16 }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frames_come_whole_from_pieces_of_any_length() {
        let mut all = Vec::new();
        write(&mut all, Kind::Input, b"ls").unwrap();
        // A kind of a later version is passed over.
        all.extend_from_slice(&[250, 0, 0, 0, 3, 1, 2, 3]);
        write(&mut all, Kind::Output, &[7; 300]).unwrap();
        write(&mut all, Kind::Live, b"").unwrap();
        for size in [1, 4, 7, all.len()] {
            let mut frames = Frames::default();
            let mut got = Vec::new();
            for piece in all.chunks(size) {
                frames.push(piece);
                while let Some(frame) = frames.next().unwrap() {
                    got.push(frame);
                }
            }
            assert_eq!(got, [(Kind::Input, b"ls".to_vec()), (Kind::Output, vec![7; 300]), (Kind::Live, Vec::new())], "{size}");
        }
        let mut frames = Frames::default();
        frames.push(&[10, 255, 255, 255, 255]);
        assert!(frames.next().is_err());
    }
}
