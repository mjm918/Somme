//! Alerts on a user's phones, sent through Apple. A computer says only that
//! something happened and what it is called. No command, output or name of a
//! server comes here, so none can go on: the phone asks the computer itself.

use std::sync::Mutex;
use std::time::Duration;

use async_trait::async_trait;
use aws_lc_rs::rand::SystemRandom;
use aws_lc_rs::signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair};
use base64::Engine;
use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use reqwest::StatusCode;
use serde::Deserialize;
use serde_json::json;
use sha2::{Digest, Sha256};

use crate::domain::{About, Alert, CloudError, Phone};

const LIVE: &str = "https://api.push.apple.com";
/// Where apps from Xcode get theirs.
const TRIAL: &str = "https://api.sandbox.push.apple.com";
/// Apple takes a signature for an hour, and wants no new one before 20 minutes.
const SIGNED_FOR: i64 = 45 * 60;

/// How an alert went.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Sent {
    Yes,
    /// Somme is no longer on that phone, or may not alert there.
    Gone,
}

#[async_trait]
pub trait Pusher: Send + Sync {
    async fn push(&self, phone: &Phone, alert: &Alert, now: i64) -> Result<Sent, CloudError>;
}

/// What Apple needs to know that an alert is from Somme.
#[derive(Clone)]
pub struct AppleKey {
    /// The text of the .p8 file.
    pub pem: String,
    pub id: String,
    pub team: String,
    /// The app's id.
    pub app: String,
}

// The key itself never ends up in a log.
impl std::fmt::Debug for AppleKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("AppleKey").field("id", &self.id).field("app", &self.app).finish_non_exhaustive()
    }
}

pub struct Apple {
    http: reqwest::Client,
    key: AppleKey,
    pair: EcdsaKeyPair,
    signed: Mutex<Option<(i64, String)>>,
    live: String,
    trial: String,
}

#[derive(Deserialize)]
struct Refused {
    reason: String,
}

fn failed(err: impl std::fmt::Display) -> CloudError {
    CloudError::Push(err.to_string())
}

impl Apple {
    pub fn new(key: AppleKey) -> anyhow::Result<Self> {
        Self::at(key, LIVE, TRIAL)
    }

    fn at(key: AppleKey, live: &str, trial: &str) -> anyhow::Result<Self> {
        let body: String = key.pem.lines().filter(|line| !line.starts_with("-----")).flat_map(str::chars).filter(|c| !c.is_whitespace()).collect();
        let der = STANDARD.decode(body).map_err(|_| anyhow::anyhow!("the Apple key is not a .p8 file"))?;
        let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &der).map_err(|_| anyhow::anyhow!("the Apple key is not a .p8 file"))?;
        Ok(Self {
            http: reqwest::Client::builder().timeout(Duration::from_secs(15)).build()?,
            key,
            pair,
            signed: Mutex::new(None),
            live: live.to_owned(),
            trial: trial.to_owned(),
        })
    }

    /// Proof that it is Somme that sends. One serves many alerts.
    fn proof(&self, now: i64) -> Result<String, CloudError> {
        let mut signed = self.signed.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        if let Some((at, proof)) = signed.as_ref()
            && (0..SIGNED_FOR).contains(&(now - at))
        {
            return Ok(proof.clone());
        }
        let head = URL_SAFE_NO_PAD.encode(json!({ "alg": "ES256", "kid": self.key.id }).to_string());
        let claims = URL_SAFE_NO_PAD.encode(json!({ "iss": self.key.team, "iat": now }).to_string());
        let text = format!("{head}.{claims}");
        let signature = self.pair.sign(&SystemRandom::new(), text.as_bytes()).map_err(failed)?;
        let proof = format!("{text}.{}", URL_SAFE_NO_PAD.encode(signature.as_ref()));
        *signed = Some((now, proof.clone()));
        Ok(proof)
    }
}

/// The words on the lock screen. They tell nothing of what runs.
fn words(alert: &Alert) -> (String, String) {
    let name = &alert.name;
    match alert.about {
        About::Ask => (format!("{name} needs a yes"), "Open Somme to see what it asks.".into()),
        About::Failed => (format!("A run failed on {name}"), "Open Somme to see why.".into()),
        About::Ended => (format!("A command ended on {name}"), format!("It ran for {}.", spell(alert.seconds))),
    }
}

fn spell(seconds: u32) -> String {
    let some = |count: u32, one: &str| format!("{count} {one}{}", if count == 1 { "" } else { "s" });
    match seconds {
        0..60 => some(seconds, "second"),
        60..3600 => some(seconds / 60, "minute"),
        _ if seconds % 3600 < 60 => some(seconds / 3600, "hour"),
        _ => format!("{} and {}", some(seconds / 3600, "hour"), some(seconds % 3600 / 60, "minute")),
    }
}

#[async_trait]
impl Pusher for Apple {
    async fn push(&self, phone: &Phone, alert: &Alert, now: i64) -> Result<Sent, CloudError> {
        let (title, body) = words(alert);
        // A newer one of the same kind from the same computer takes the place
        // of the old one: a lock screen full of them says no more.
        let place = URL_SAFE_NO_PAD.encode(&Sha256::digest(format!("{:?} {}", alert.about, alert.on))[..12]);
        let keep = if alert.about == About::Ask { 3600 } else { 12 * 3600 };
        let base = if phone.trial { &self.trial } else { &self.live };
        let response = self
            .http
            .post(format!("{base}/3/device/{}", phone.token))
            .bearer_auth(self.proof(now)?)
            .header("apns-topic", &self.key.app)
            .header("apns-push-type", "alert")
            .header("apns-priority", "10")
            .header("apns-expiration", now + keep)
            .header("apns-collapse-id", place)
            .json(&json!({
                "aps": { "alert": { "title": title, "body": body }, "sound": "default", "thread-id": alert.on },
                "about": alert.about,
                "on": alert.on,
            }))
            .send()
            .await
            // Its address holds the phone's token.
            .map_err(|err| failed(err.without_url()))?;
        let status = response.status();
        if status.is_success() {
            return Ok(Sent::Yes);
        }
        let reason = response.json::<Refused>().await.map(|refused| refused.reason).unwrap_or_default();
        if status == StatusCode::GONE || matches!(reason.as_str(), "BadDeviceToken" | "DeviceTokenNotForTopic" | "Unregistered") {
            return Ok(Sent::Gone);
        }
        if reason == "ExpiredProviderToken" {
            *self.signed.lock().unwrap_or_else(std::sync::PoisonError::into_inner) = None;
        }
        Err(failed(format!("Apple answered {status} {reason}")))
    }
}

#[cfg(test)]
pub mod tests {
    use std::sync::Arc;

    use axum::extract::{Path, State};
    use axum::http::HeaderMap;
    use axum::response::IntoResponse;
    use axum::routing::post;
    use axum::{Json, Router};
    use aws_lc_rs::signature::{ECDSA_P256_SHA256_FIXED, KeyPair, UnparsedPublicKey};

    use super::*;

    pub fn key() -> AppleKey {
        let der = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &SystemRandom::new()).unwrap();
        AppleKey {
            pem: format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", STANDARD.encode(der.as_ref())),
            id: "KEY1234567".into(),
            team: "TEAM123456".into(),
            app: "com.example.phone".into(),
        }
    }

    type Got = Arc<Mutex<Vec<(String, HeaderMap, serde_json::Value)>>>;

    /// A stand-in for Apple: `gone…` has deleted the app, `odd…` is refused.
    async fn apple() -> (Apple, Got) {
        let got = Got::default();
        async fn take(State(got): State<Got>, Path(token): Path<String>, headers: HeaderMap, Json(body): Json<serde_json::Value>) -> axum::response::Response {
            got.lock().unwrap().push((token.clone(), headers, body));
            match token.as_str() {
                "aa00" => (StatusCode::GONE, Json(json!({ "reason": "Unregistered" }))).into_response(),
                "bb00" => (StatusCode::BAD_REQUEST, Json(json!({ "reason": "BadDeviceToken" }))).into_response(),
                "cc00" => (StatusCode::TOO_MANY_REQUESTS, Json(json!({ "reason": "TooManyRequests" }))).into_response(),
                _ => StatusCode::OK.into_response(),
            }
        }
        let app = Router::new().route("/3/device/{token}", post(take)).with_state(got.clone());
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
        (Apple::at(key(), &base, "http://127.0.0.1:1").unwrap(), got)
    }

    fn phone(token: &str) -> Phone {
        Phone { token: token.into(), trial: false, asks: true, fails: true, ends_after: Some(60) }
    }

    fn alert(about: About, seconds: u32) -> Alert {
        Alert { about, name: "MacBook Pro".into(), on: "device-1".into(), seconds }
    }

    #[tokio::test]
    async fn an_alert_is_signed_and_says_no_more_than_it_may() {
        let (apple, got) = apple().await;
        assert_eq!(apple.push(&phone("0a1b"), &alert(About::Ask, 0), 1_000_000).await.unwrap(), Sent::Yes);
        assert_eq!(apple.push(&phone("0a1b"), &alert(About::Ended, 252), 1_000_100).await.unwrap(), Sent::Yes);
        assert_eq!(apple.push(&phone("0a1b"), &alert(About::Failed, 0), 1_000_000 + SIGNED_FOR).await.unwrap(), Sent::Yes);
        let got = got.lock().unwrap();
        let (token, headers, body) = &got[0];
        assert_eq!(token, "0a1b");
        assert_eq!(headers["apns-topic"], "com.example.phone");
        assert_eq!(headers["apns-expiration"], "1003600");
        assert!(headers["apns-collapse-id"].len() <= 64);
        assert_eq!(body["aps"]["alert"], json!({ "title": "MacBook Pro needs a yes", "body": "Open Somme to see what it asks." }));
        assert_eq!((&body["about"], &body["on"]), (&json!("ask"), &json!("device-1")));
        assert_eq!(got[1].2["aps"]["alert"], json!({ "title": "A command ended on MacBook Pro", "body": "It ran for 4 minutes." }));
        assert_eq!(got[2].2["aps"]["alert"]["title"], "A run failed on MacBook Pro");
        assert_ne!(headers["apns-collapse-id"], got[1].1["apns-collapse-id"]);

        // Apple can check who sent it, and one proof serves for a while.
        let proof = headers["authorization"].to_str().unwrap().strip_prefix("Bearer ").unwrap();
        let (text, signature) = proof.rsplit_once('.').unwrap();
        let public = apple.pair.public_key().as_ref();
        UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, public).verify(text.as_bytes(), &URL_SAFE_NO_PAD.decode(signature).unwrap()).unwrap();
        let parts: Vec<serde_json::Value> = text.split('.').map(|part| serde_json::from_slice(&URL_SAFE_NO_PAD.decode(part).unwrap()).unwrap()).collect();
        assert_eq!(parts, [json!({ "alg": "ES256", "kid": "KEY1234567" }), json!({ "iss": "TEAM123456", "iat": 1_000_000 })]);
        assert_eq!(headers["authorization"], got[1].1["authorization"]);
        assert_ne!(headers["authorization"], got[2].1["authorization"]);
    }

    #[tokio::test]
    async fn a_phone_without_somme_is_told_from_trouble() {
        let (apple, _) = apple().await;
        assert_eq!(apple.push(&phone("aa00"), &alert(About::Ask, 0), 1).await.unwrap(), Sent::Gone);
        assert_eq!(apple.push(&phone("bb00"), &alert(About::Ask, 0), 1).await.unwrap(), Sent::Gone);
        let err = apple.push(&phone("cc00"), &alert(About::Ask, 0), 1).await.unwrap_err().to_string();
        assert!(err.contains("TooManyRequests"), "{err}");
        // Nobody listens there. Its token stays out of the words.
        let trial = Phone { trial: true, ..phone("5ec4e7") };
        let err = apple.push(&trial, &alert(About::Ask, 0), 1).await.unwrap_err().to_string();
        assert!(!err.contains("5ec4e7"), "{err}");
    }

    #[test]
    fn times_are_spelled() {
        let all = [(1, "1 second"), (59, "59 seconds"), (60, "1 minute"), (3599, "59 minutes"), (3600, "1 hour"), (7260, "2 hours and 1 minute")];
        for (seconds, words) in all {
            assert_eq!(spell(seconds), words);
        }
    }

    #[test]
    fn a_wrong_key_is_told_at_the_start() {
        assert!(Apple::new(AppleKey { pem: "nothing".into(), ..key() }).is_err());
    }

    /// Reaches Apple with a made-up key. It must be told apart from no answer.
    #[tokio::test]
    #[ignore = "needs the internet"]
    async fn apple_answers_over_its_own_protocol() {
        let apple = Apple::new(key()).unwrap();
        let now = i64::try_from(std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs()).unwrap();
        let err = apple.push(&phone(&"00".repeat(32)), &alert(About::Ask, 0), now).await.unwrap_err().to_string();
        assert!(err.contains("InvalidProviderToken"), "{err}");
    }
}
