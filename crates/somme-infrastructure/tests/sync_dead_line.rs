//! Sync when the connection it kept is gone, as after the computer slept or
//! moved to another network: the request fails in time, and the next one
//! goes over a new connection. See vendor/turso/SOMME.md.

use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};

use tokio::io::{AsyncReadExt as _, AsyncWriteExt as _};
use tokio::net::{TcpListener, TcpStream};

const LIMIT: Duration = Duration::from_secs(1);
/// Far over the limit: past this, sync hangs.
const HANGS: Duration = Duration::from_secs(8);

/// Reads one request, head and body. None once the other side hung up.
async fn request(line: &mut TcpStream) -> Option<()> {
    let mut got = Vec::new();
    let mut part = [0; 4096];
    loop {
        let read = line.read(&mut part).await.ok().filter(|read| *read > 0)?;
        got.extend_from_slice(&part[..read]);
        let Some(head) = got.windows(4).position(|w| w == b"\r\n\r\n") else { continue };
        let text = String::from_utf8_lossy(&got[..head]).to_lowercase();
        let body = text.lines().find_map(|l| l.strip_prefix("content-length:")?.trim().parse().ok()).unwrap_or(0);
        if got.len() >= head + 4 + body {
            return Some(());
        }
    }
}

/// A server that answers the first request on each line, keeps the line
/// open, and never says a word on it again. Counts the lines.
async fn silent_after_one_answer() -> (String, Arc<AtomicUsize>) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let lines = Arc::new(AtomicUsize::new(0));
    let count = Arc::clone(&lines);
    tokio::spawn(async move {
        while let Ok((mut line, _)) = listener.accept().await {
            count.fetch_add(1, Ordering::SeqCst);
            tokio::spawn(async move {
                if request(&mut line).await.is_some() {
                    let _ = line.write_all(b"HTTP/1.1 500 No\r\ncontent-length: 2\r\n\r\nno").await;
                }
                while request(&mut line).await.is_some() {}
            });
        }
    });
    (url, lines)
}

#[tokio::test]
async fn a_dead_line_fails_in_time_and_the_next_try_opens_a_new_one() {
    // As the app does when it starts. turso's worker needs one picked when
    // crates built together bring in more than one.
    let _ = rustls::crypto::aws_lc_rs::default_provider().install_default();
    let (url, lines) = silent_after_one_answer().await;
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("synced.db");
    let db = turso::sync::Builder::new_remote(path.to_str().unwrap())
        .with_remote_url(url)
        .bootstrap_if_empty(false)
        .with_answer_timeout(LIMIT)
        .build()
        .await
        .unwrap();

    // Answered, though with a refusal. The line stays open for the next one.
    let refused = tokio::time::timeout(HANGS, db.pull()).await.expect("sync never started").unwrap_err().to_string();
    assert!(!refused.contains("http request failed"), "{refused}");
    assert_eq!(lines.load(Ordering::SeqCst), 1);

    // The kept line is dead now.
    let started = Instant::now();
    let dead = tokio::time::timeout(HANGS, db.pull()).await.expect("sync hangs on a dead line").unwrap_err().to_string();
    assert!(dead.contains("http request failed"), "{dead}");
    assert!(started.elapsed() >= LIMIT);
    assert_eq!(lines.load(Ordering::SeqCst), 1, "it used the line it kept");

    // The next try gets through to the server again.
    let refused = tokio::time::timeout(HANGS, db.pull()).await.expect("sync still hangs").unwrap_err().to_string();
    assert!(!refused.contains("http request failed"), "{refused}");
    assert_eq!(lines.load(Ordering::SeqCst), 2, "a new line");
}

/// A server whose answers come in `parts` pieces, one every `gap`, of a body
/// that is said to be `parts + missing` long.
async fn in_pieces(parts: usize, gap: Duration, missing: usize) -> String {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    tokio::spawn(async move {
        while let Ok((mut line, _)) = listener.accept().await {
            tokio::spawn(async move {
                while request(&mut line).await.is_some() {
                    let head = format!("HTTP/1.1 200 OK\r\ncontent-length: {}\r\n\r\n", parts + missing);
                    let _ = line.write_all(head.as_bytes()).await;
                    for _ in 0..parts {
                        tokio::time::sleep(gap).await;
                        let _ = line.write_all(b"x").await;
                    }
                }
            });
        }
    });
    url
}

async fn pull_from(url: String) -> String {
    let _ = rustls::crypto::aws_lc_rs::default_provider().install_default();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("synced.db");
    let db = turso::sync::Builder::new_remote(path.to_str().unwrap())
        .with_remote_url(url)
        .bootstrap_if_empty(false)
        .with_answer_timeout(LIMIT)
        .build()
        .await
        .unwrap();
    // Not a real sync server's words, so it is an error either way: which one
    // tells whether all of the answer came through.
    tokio::time::timeout(HANGS, db.pull()).await.expect("sync hangs").unwrap_err().to_string()
}

#[tokio::test]
async fn a_slow_answer_that_keeps_coming_is_waited_for() {
    // Longer than the limit in all, never that long without a piece.
    let said = pull_from(in_pieces(5, LIMIT / 3, 0).await).await;
    assert!(!said.contains("http request failed") && !said.contains("error reading response body"), "{said}");
}

#[tokio::test]
async fn an_answer_that_stops_halfway_fails_in_time() {
    let said = pull_from(in_pieces(2, Duration::from_millis(50), 10).await).await;
    assert!(said.contains("error reading response body: it stopped coming"), "{said}");
}
