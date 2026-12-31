//! What two computers say to each other about one terminal. One terminal
//! travels on one two-way stream of frames: a kind byte, the length of what
//! follows as four bytes, then that many bytes.
//!
//! The computer asking sends [`Hello`] first, and the other one answers with
//! [`Answer`]. After a yes, keys and sizes go one way and the screen's bytes
//! come back the other, until either side ends it. Requests for the files
//! there come on streams of their own, on the same link: see `files`.
//!
//! Instead of [`Hello`], [`Tabs`] asks which terminals are open there, and
//! [`Join`] asks for one of those. After a yes to that, the screen's bytes
//! carry marks of their own: see `terminal::session::share`. Somme 0.7.9 and
//! older know neither, and hang up. [`Kind::News`] follows what goes on there,
//! for a phone: see `news`. Somme 0.9.0 and older hang up on that.

use anyhow::{Result, bail};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

/// The kind of link a computer takes for terminals.
pub const ALPN: &[u8] = b"somme/terminal/1";

/// The most bytes in one frame. Screen output comes in pieces far smaller.
pub const MOST: usize = 1024 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum Kind {
    Hello = 1,
    Answer = 2,
    /// Keys typed, to the shell.
    Input = 3,
    /// The shell's output, to the screen.
    Output = 4,
    /// The window's new size, as [`Size`].
    Resize = 5,
    /// The shell ended, with why as text (maybe empty).
    Exit = 6,
    /// A request for the files there, as `files::Ask`.
    Ask = 7,
    /// What came of it, as `files::Reply`.
    Reply = 8,
    /// Some of a file's bytes.
    Chunk = 9,
    /// Which terminals are open there? As [`Tabs`].
    Tabs = 10,
    /// The ones that are, as [`TabList`].
    TabList = 11,
    /// Let me into one of them, as [`Join`].
    Join = 12,
    /// What goes on there, now and after each change? See `news`.
    News = 13,
    /// All that goes on, as `news::News`.
    NewsList = 14,
    /// The user's word on some of it, as `news::Say`. Answered with an [`Answer`].
    Say = 15,
}

impl Kind {
    fn from_byte(byte: u8) -> Option<Self> {
        Some(match byte {
            1 => Self::Hello,
            2 => Self::Answer,
            3 => Self::Input,
            4 => Self::Output,
            5 => Self::Resize,
            6 => Self::Exit,
            7 => Self::Ask,
            8 => Self::Reply,
            9 => Self::Chunk,
            10 => Self::Tabs,
            11 => Self::TabList,
            12 => Self::Join,
            13 => Self::News,
            14 => Self::NewsList,
            15 => Self::Say,
            _ => return None,
        })
    }
}

/// What the computer asking says first.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Hello {
    pub cols: u16,
    pub rows: u16,
    /// The secret Somme's shell hooks put in each mark, so the screen that
    /// asked can tell real marks from program output.
    pub marks: Option<String>,
}

/// The other computer's answer.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(tag = "answer", rename_all = "camelCase")]
pub enum Answer {
    /// The shell runs. `hooks`: it loads Somme's hooks, so marks will come.
    /// `files`: the files there may be asked for on this link too. Older
    /// versions do not say, so it is false then.
    Yes {
        hooks: bool,
        #[serde(default)]
        files: bool,
    },
    /// Why not, in words for the person who asked. `asks`: the person there
    /// was not asked yet, and would have to say yes.
    No {
        why: String,
        #[serde(default)]
        asks: bool,
    },
}

impl Answer {
    pub fn no(why: impl Into<String>) -> Self {
        Self::No { why: why.into(), asks: false }
    }
}

/// Asks for the terminals open there.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
pub struct Tabs {
    /// Ask the person there, if they have not said yes to this computer yet.
    pub ask: bool,
}

/// A terminal open there.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Tab {
    pub id: u64,
    /// The name its user gave it.
    #[serde(default)]
    pub name: Option<String>,
    /// Its folder, or the server it is on.
    pub title: String,
    /// What runs in it now.
    #[serde(default)]
    pub doing: Option<String>,
    /// The server it is on, if it is on one.
    #[serde(default)]
    pub server: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct TabList {
    pub tabs: Vec<Tab>,
}

/// Asks to see one of them, and to type in it.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Join {
    pub tab: u64,
    pub cols: u16,
    pub rows: u16,
    /// The secret to put in each mark, so program output can't fake one.
    pub marks: String,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
pub struct Size {
    pub cols: u16,
    pub rows: u16,
}

pub async fn write<W: AsyncWrite + Unpin>(to: &mut W, kind: Kind, body: &[u8]) -> Result<()> {
    if body.len() > MOST {
        bail!("a frame of {} bytes is too big", body.len());
    }
    let mut head = [0u8; 5];
    head[0] = kind as u8;
    // At most MOST, so it fits.
    #[allow(clippy::cast_possible_truncation)]
    head[1..].copy_from_slice(&(body.len() as u32).to_be_bytes());
    to.write_all(&head).await?;
    to.write_all(body).await?;
    Ok(())
}

pub async fn write_json<W: AsyncWrite + Unpin, T: Serialize>(to: &mut W, kind: Kind, value: &T) -> Result<()> {
    write(to, kind, &serde_json::to_vec(value)?).await
}

/// The next frame. None when the stream ended cleanly between frames.
pub async fn read<R: AsyncRead + Unpin>(from: &mut R) -> Result<Option<(Kind, Vec<u8>)>> {
    let mut head = [0u8; 5];
    let mut got = 0;
    while got < head.len() {
        let n = from.read(&mut head[got..]).await?;
        if n == 0 {
            if got == 0 {
                return Ok(None);
            }
            bail!("the stream ended in the middle of a frame");
        }
        got += n;
    }
    let Some(kind) = Kind::from_byte(head[0]) else {
        bail!("an unknown kind of frame: {}", head[0]);
    };
    let len = u32::from_be_bytes([head[1], head[2], head[3], head[4]]) as usize;
    if len > MOST {
        bail!("a frame of {len} bytes is too big");
    }
    let mut body = vec![0u8; len];
    from.read_exact(&mut body).await?;
    Ok(Some((kind, body)))
}

pub fn json<T: DeserializeOwned>(body: &[u8]) -> Result<T> {
    Ok(serde_json::from_slice(body)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn frames_come_back_as_they_went() {
        let mut buf = Vec::new();
        write_json(&mut buf, Kind::Hello, &Hello { cols: 80, rows: 24, marks: Some("t".into()) }).await.unwrap();
        write(&mut buf, Kind::Input, b"ls\r").await.unwrap();
        write_json(&mut buf, Kind::Answer, &Answer::no("off")).await.unwrap();
        let mut from = buf.as_slice();
        let (kind, body) = read(&mut from).await.unwrap().unwrap();
        assert_eq!(kind, Kind::Hello);
        assert_eq!(json::<Hello>(&body).unwrap(), Hello { cols: 80, rows: 24, marks: Some("t".into()) });
        assert_eq!(read(&mut from).await.unwrap().unwrap(), (Kind::Input, b"ls\r".to_vec()));
        let (_, body) = read(&mut from).await.unwrap().unwrap();
        assert_eq!(json::<Answer>(&body).unwrap(), Answer::no("off"));
        assert!(read(&mut from).await.unwrap().is_none());
    }

    #[tokio::test]
    async fn bad_frames_are_refused() {
        let mut from: &[u8] = &[99, 0, 0, 0, 0];
        assert!(read(&mut from).await.is_err());
        let mut from: &[u8] = &[3, 0xff, 0xff, 0xff, 0xff];
        assert!(read(&mut from).await.is_err());
        let mut from: &[u8] = &[3, 0, 0];
        assert!(read(&mut from).await.is_err());
    }
}
