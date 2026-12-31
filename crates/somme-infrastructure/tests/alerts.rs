//! What the app says to Somme Cloud about alerts, to a stand-in that keeps
//! what it was asked.

use std::sync::{Arc, Mutex};

use serde_json::{Value, json};
use somme_application::ports::{About, CloudAccounts, CloudAlert, CloudError, CloudProfile, CloudSession, PhoneAlerts};
use somme_infrastructure::cloud::HttpCloudClient;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use zeroize::Zeroizing;

type Asked = Arc<Mutex<Vec<(String, Value)>>>;

/// Answers each request with the next of `answers`.
async fn cloud(answers: Vec<(u16, &'static str)>) -> (HttpCloudClient, Asked) {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let client = HttpCloudClient::new(&format!("http://{}", listener.local_addr().unwrap())).unwrap();
    let asked = Asked::default();
    let kept = asked.clone();
    tokio::spawn(async move {
        for (status, body) in answers {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut got = Vec::new();
            let (head, said) = loop {
                let mut some = [0; 4096];
                let read = socket.read(&mut some).await.unwrap();
                got.extend_from_slice(&some[..read]);
                let text = String::from_utf8_lossy(&got).into_owned();
                if let Some((head, rest)) = text.split_once("\r\n\r\n") {
                    let long = head.lines().find_map(|line| line.to_lowercase().strip_prefix("content-length: ").map(|n| n.trim().parse::<usize>().unwrap())).unwrap_or(0);
                    if rest.len() >= long {
                        break (head.to_owned(), rest.to_owned());
                    }
                }
            };
            assert!(head.to_lowercase().contains("authorization: bearer session-1"), "{head}");
            let first = head.lines().next().unwrap().trim_end_matches(" HTTP/1.1").to_owned();
            kept.lock().unwrap().push((first, serde_json::from_str(&said).unwrap()));
            let answer = format!("HTTP/1.1 {status} X\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}", body.len());
            socket.write_all(answer.as_bytes()).await.unwrap();
        }
    });
    (client, asked)
}

fn session() -> CloudSession {
    CloudSession { token: Zeroizing::new("session-1".into()), profile: CloudProfile::default() }
}

fn alert(about: About, seconds: u32) -> CloudAlert {
    CloudAlert { about, name: "MacBook Pro".into(), on: "device-1".into(), seconds }
}

#[tokio::test]
async fn the_cloud_hears_that_something_happened_and_no_more() {
    let (cloud, asked) = cloud(vec![(200, r#"{"phones":2}"#), (204, ""), (204, "")]).await;
    assert_eq!(cloud.alert(&session(), &alert(About::Ended, 75)).await.unwrap(), 2);
    let phone = PhoneAlerts { token: "0a1b".into(), trial: true, asks: true, fails: false, ends_after: Some(60) };
    cloud.keep_phone(&session(), &phone).await.unwrap();
    cloud.forget_phone(&session(), "0a1b").await.unwrap();
    assert_eq!(
        *asked.lock().unwrap(),
        [
            ("POST /v1/alerts".to_owned(), json!({ "about": "ended", "name": "MacBook Pro", "on": "device-1", "seconds": 75 })),
            ("PUT /v1/phones".to_owned(), json!({ "token": "0a1b", "trial": true, "asks": true, "fails": false, "endsAfter": 60 })),
            ("DELETE /v1/phones".to_owned(), json!({ "token": "0a1b" })),
        ]
    );
}

#[tokio::test]
async fn a_cloud_that_knows_no_alerts_is_told_apart() {
    let (cloud, _) = cloud(vec![(404, ""), (401, r#"{"error":"session expired, sign in again"}"#), (429, r#"{"error":"That is a lot of alerts."}"#)]).await;
    let said = async || cloud.alert(&session(), &alert(About::Ask, 0)).await.unwrap_err();
    assert!(matches!(said().await, CloudError::Rejected(why) if why.contains("can't send alerts yet")));
    assert!(matches!(said().await, CloudError::SessionExpired));
    assert!(matches!(said().await, CloudError::Rejected(why) if why.contains("a lot of alerts")));
}
