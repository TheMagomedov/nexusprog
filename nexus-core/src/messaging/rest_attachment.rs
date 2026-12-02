//! Ownership of the two POSTs in an ordinary attachment send. The caller must
//! atomically commit the returned state against the supplied previous state
//! before performing an effect. Only the transaction that wins may perform it.
//! The URL represents a validated upload receipt; this module never opens it.
use core::net::Ipv6Addr;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Intent {
    account: String,
    chat: String,
    sender: String,
    client: String,
    resource_sha256: String,
    metadata_sha256: String,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Record {
    version: u8,
    fingerprint: String,
    token: String,
    attempt: u64,
    phase: Phase,
}

#[derive(Deserialize, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
enum Phase {
    UploadReady {},
    UploadUncertain {},
    MessageReady { url: String },
    MessageUncertain { url: String },
    LegacyUncertain {},
    Accepted { server: String, url: Option<String> },
}

impl Phase {
    fn name(&self) -> &'static str {
        match self {
            Self::UploadReady {} => "upload_ready",
            Self::UploadUncertain {} => "upload_uncertain",
            Self::MessageReady { .. } => "message_ready",
            Self::MessageUncertain { .. } => "message_uncertain",
            Self::LegacyUncertain {} => "legacy_uncertain",
            Self::Accepted { .. } => "accepted",
        }
    }

    fn url(&self) -> Option<&str> {
        match self {
            Self::MessageReady { url } | Self::MessageUncertain { url } => Some(url),
            Self::Accepted { url, .. } => url.as_deref(),
            _ => None,
        }
    }

    fn valid_attempt(&self, attempt: u64) -> bool {
        match self {
            Self::LegacyUncertain {} | Self::Accepted { url: None, .. } => attempt == 1,
            Self::MessageReady { .. }
            | Self::MessageUncertain { .. }
            | Self::Accepted { url: Some(_), .. } => attempt >= 2,
            Self::UploadReady {} | Self::UploadUncertain {} => attempt >= 1,
        }
    }

    fn server(&self) -> Option<&str> {
        match self {
            Self::Accepted { server, .. } => Some(server),
            _ => None,
        }
    }
}

#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum Action {
    Stage {},
    Inspect {},
    ClaimUpload { attempt: u64 },
    Uploaded { attempt: u64, url: String },
    ClaimMessage { attempt: u64 },
    UploadRefused { attempt: u64, status: u16 },
    MessageRefused { attempt: u64, status: u16 },
    Reconcile { attempt: u64 },
    Confirmed { attempt: u64, server: String },
}

impl Action {
    fn attempt(&self) -> Option<u64> {
        match self {
            Self::Stage {} | Self::Inspect {} => None,
            Self::ClaimUpload { attempt }
            | Self::Uploaded { attempt, .. }
            | Self::ClaimMessage { attempt }
            | Self::UploadRefused { attempt, .. }
            | Self::MessageRefused { attempt, .. }
            | Self::Reconcile { attempt }
            | Self::Confirmed { attempt, .. } => Some(*attempt),
        }
    }
}

#[derive(Serialize, PartialEq, Debug)]
#[serde(rename_all = "snake_case")]
enum Effect {
    None,
    Upload,
    PostMessage,
    LookupMessage,
}

#[derive(Serialize)]
pub struct Decision {
    state: String,
    token: String,
    attempt: u64,
    phase: &'static str,
    effect: Effect,
    url: Option<String>,
    server: Option<String>,
}

fn identifier(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= 512
        && value.trim() == value
        && !value.chars().any(char::is_control)
}

fn digest(value: &str) -> bool {
    value.len() == 64
        && value
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

// Foundation resolves a relative upload receipt against the configured media
// base before crossing the ABI. Preserve the exact escaped path and query.
fn https_reference(value: &str) -> bool {
    let Some((scheme, rest)) = value.split_once("://") else {
        return false;
    };
    if !scheme.eq_ignore_ascii_case("https")
        || value.len() > 4096
        || value
            .chars()
            .any(|c| c.is_control() || c.is_whitespace() || matches!(c, '\\' | '#' | '"'))
    {
        return false;
    }
    let authority = rest.split(['/', '?']).next().unwrap_or_default();
    let port = if let Some(ipv6) = authority.strip_prefix('[') {
        let Some((ip, suffix)) = ipv6.split_once(']') else {
            return false;
        };
        if ip.parse::<Ipv6Addr>().is_err() {
            return false;
        }
        suffix
    } else {
        let index = authority.find(':').unwrap_or(authority.len());
        let (host, suffix) = authority.split_at(index);
        if host.is_empty()
            || !host
                .bytes()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'.' | b'-'))
        {
            return false;
        }
        suffix
    };
    port.is_empty()
        || port.strip_prefix(':').is_some_and(|v| {
            !v.is_empty() && v.bytes().all(|c| c.is_ascii_digit()) && v.parse::<u16>().is_ok()
        })
}

pub fn apply(
    intent: &Intent,
    previous: Option<&str>,
    token: &str,
    action: Action,
) -> Option<Decision> {
    if ![
        &intent.account,
        &intent.chat,
        &intent.sender,
        &intent.client,
    ]
    .into_iter()
    .all(|s| identifier(s))
        || !digest(&intent.resource_sha256)
        || !digest(&intent.metadata_sha256)
        || !identifier(token)
    {
        return None;
    }
    let mut hash = Sha256::new();
    hash.update(b"nexus-rest-attachment-dispatch-v1\0");
    hash.update(serde_json::to_vec(intent).ok()?);
    let fingerprint = format!("{:x}", hash.finalize());
    let mut record = match previous {
        Some(text) if text.len() <= 16 * 1024 => serde_json::from_str::<Record>(text).ok()?,
        Some(_) => return None,
        None => {
            let phase = match &action {
                Action::Stage {} => Phase::UploadReady {},
                // A historical outbox row could have executed either POST.
                Action::Inspect {} => Phase::LegacyUncertain {},
                _ => return None,
            };
            Record {
                version: 1,
                fingerprint: fingerprint.clone(),
                token: token.to_owned(),
                attempt: 1,
                phase,
            }
        }
    };
    if record.version != 1
        || record.fingerprint != fingerprint
        || record.token != token
        || !record.phase.valid_attempt(record.attempt)
        || action.attempt().is_some_and(|n| n != record.attempt)
        || record.phase.url().is_some_and(|s| !https_reference(s))
        || record.phase.server().is_some_and(|s| !identifier(s))
    {
        return None;
    }
    let mut effect = Effect::None;
    match action {
        Action::Stage {} if previous.is_some() => return None,
        Action::Stage {} | Action::Inspect {} => {}
        Action::ClaimUpload { .. } => {
            if matches!(record.phase, Phase::UploadReady {}) {
                record.phase = Phase::UploadUncertain {};
                effect = Effect::Upload;
            }
        }
        Action::Uploaded { url, .. }
            if matches!(record.phase, Phase::UploadUncertain {}) && https_reference(&url) =>
        {
            record.attempt = record.attempt.checked_add(1)?;
            record.phase = Phase::MessageReady { url };
        }
        Action::ClaimMessage { .. } => {
            if let Phase::MessageReady { url } = &record.phase {
                record.phase = Phase::MessageUncertain { url: url.clone() };
                effect = Effect::PostMessage;
            }
        }
        Action::UploadRefused {
            status: 401 | 429, ..
        } if matches!(record.phase, Phase::UploadUncertain {}) => {
            record.attempt = record.attempt.checked_add(1)?;
            record.phase = Phase::UploadReady {};
        }
        Action::MessageRefused {
            status: 401 | 429, ..
        } => {
            let Phase::MessageUncertain { url } = &record.phase else {
                return None;
            };
            record.attempt = record.attempt.checked_add(1)?;
            record.phase = Phase::MessageReady { url: url.clone() };
        }
        Action::Reconcile { .. }
            if matches!(
                record.phase,
                Phase::MessageUncertain { .. } | Phase::LegacyUncertain {}
            ) =>
        {
            effect = Effect::LookupMessage;
        }
        Action::Confirmed { server, .. } if identifier(&server) => match &record.phase {
            Phase::MessageUncertain { .. } | Phase::LegacyUncertain {} => {
                let url = record.phase.url().map(str::to_owned);
                record.phase = Phase::Accepted { server, url };
            }
            Phase::Accepted { server: known, .. } if known == &server => {}
            _ => return None,
        },
        _ => return None,
    }
    Some(Decision {
        state: serde_json::to_string(&record).ok()?,
        token: record.token,
        attempt: record.attempt,
        phase: record.phase.name(),
        effect,
        url: record.phase.url().map(str::to_owned),
        server: record.phase.server().map(str::to_owned),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{Value, json};

    const TOKEN: &str = "row-generation";
    const URL: &str = "https://media.example:8443/media/123?signature=Ab%2Bd";

    fn intent() -> Intent {
        serde_json::from_value(
            json!({"account":"account","chat":"chat","sender":"sender","client":"client",
            "resource_sha256":"a".repeat(64),"metadata_sha256":"b".repeat(64)}),
        )
        .unwrap()
    }
    fn transition(d: &Decision, action: Value) -> Option<Decision> {
        apply(
            &intent(),
            Some(&d.state),
            TOKEN,
            serde_json::from_value(action).unwrap(),
        )
    }
    fn new() -> Decision {
        apply(&intent(), None, TOKEN, Action::Stage {}).unwrap()
    }

    #[test]
    fn upload_and_message_claims_are_independent_and_survive_reentry() {
        let start = new();
        let initial = transition(&start, json!({"kind":"claim_message","attempt":1})).unwrap();
        assert_eq!(initial.effect, Effect::None);
        let upload = transition(&start, json!({"kind":"claim_upload","attempt":1})).unwrap();
        assert_eq!(upload.effect, Effect::Upload);
        let lost = transition(&upload, json!({"kind":"inspect"})).unwrap();
        assert_eq!(lost.phase, "upload_uncertain");
        assert_eq!(
            transition(&lost, json!({"kind":"claim_upload","attempt":1}))
                .unwrap()
                .effect,
            Effect::None
        );
        assert!(transition(&lost, json!({"kind":"reconcile","attempt":1})).is_none());
        assert!(
            transition(
                &lost,
                json!({"kind":"confirmed","attempt":1,"server":"server-id"})
            )
            .is_none()
        );
        let known = transition(&lost, json!({"kind":"uploaded","attempt":1,"url":URL})).unwrap();
        assert_eq!(known.attempt, 2);
        let reopened = transition(&known, json!({"kind":"inspect"})).unwrap();
        assert_eq!(reopened.url.as_deref(), Some(URL));
        assert_eq!(
            transition(&reopened, json!({"kind":"claim_upload","attempt":2}))
                .unwrap()
                .effect,
            Effect::None
        );
        let sent = transition(&reopened, json!({"kind":"claim_message","attempt":2})).unwrap();
        assert_eq!(sent.effect, Effect::PostMessage);
        assert_eq!(sent.url.as_deref(), Some(URL));
        for kind in ["claim_upload", "claim_message"] {
            assert_eq!(
                transition(&sent, json!({"kind":kind,"attempt":2}))
                    .unwrap()
                    .effect,
                Effect::None
            );
        }
        let lookup = transition(&sent, json!({"kind":"reconcile","attempt":2})).unwrap();
        assert_eq!(lookup.effect, Effect::LookupMessage);
        assert_eq!(lookup.state, sent.state);
        let confirmation = json!({"kind":"confirmed","attempt":2,"server":"server-id"});
        let done = transition(&lookup, confirmation.clone()).unwrap();
        assert_eq!(done.server.as_deref(), Some("server-id"));
        assert_eq!(done.url.as_deref(), Some(URL));
        assert_eq!(transition(&done, confirmation).unwrap().state, done.state);
        assert!(
            transition(
                &done,
                json!({"kind":"confirmed","attempt":2,"server":"other"})
            )
            .is_none()
        );
        assert!(
            transition(
                &done,
                json!({"kind":"message_refused","attempt":2,"status":401})
            )
            .is_none()
        );
    }

    #[test]
    fn explicit_endpoint_refusal_advances_fence_and_preserves_known_upload() {
        let upload = transition(&new(), json!({"kind":"claim_upload","attempt":1})).unwrap();
        for kind in ["message_refused", "upload_refused"] {
            for status in [400, 403, 404, 408, 409, 500, 502, 504] {
                assert!(
                    transition(&upload, json!({"kind":kind,"attempt":1,"status":status})).is_none()
                );
            }
        }
        assert!(
            transition(
                &upload,
                json!({"kind":"message_refused","attempt":1,"status":401})
            )
            .is_none()
        );
        let retried = transition(
            &upload,
            json!({"kind":"upload_refused","attempt":1,"status":429}),
        )
        .unwrap();
        let second = transition(&retried, json!({"kind":"claim_upload","attempt":2})).unwrap();
        assert_eq!(second.effect, Effect::Upload);
        assert!(transition(&second, json!({"kind":"uploaded","attempt":1,"url":URL})).is_none());
        let known = transition(&second, json!({"kind":"uploaded","attempt":2,"url":URL})).unwrap();
        let first = transition(&known, json!({"kind":"claim_message","attempt":3})).unwrap();
        assert!(
            transition(
                &first,
                json!({"kind":"upload_refused","attempt":3,"status":429})
            )
            .is_none()
        );
        let permitted = transition(
            &first,
            json!({"kind":"message_refused","attempt":3,"status":401}),
        )
        .unwrap();
        assert_eq!(permitted.phase, "message_ready");
        assert_eq!(permitted.attempt, 4);
        assert!(
            transition(
                &permitted,
                json!({"kind":"confirmed","attempt":3,"server":"late"})
            )
            .is_none()
        );
        let final_post =
            transition(&permitted, json!({"kind":"claim_message","attempt":4})).unwrap();
        assert_eq!(final_post.effect, Effect::PostMessage);
        assert_eq!(final_post.url.as_deref(), Some(URL));
    }

    #[test]
    fn historical_rows_are_lookup_only_and_all_six_identity_fields_bind_receipts() {
        let legacy = apply(&intent(), None, TOKEN, Action::Inspect {}).unwrap();
        assert_eq!(legacy.phase, "legacy_uncertain");
        for kind in ["claim_upload", "claim_message"] {
            assert_eq!(
                transition(&legacy, json!({"kind":kind,"attempt":1}))
                    .unwrap()
                    .effect,
                Effect::None
            );
        }
        for kind in ["upload_refused", "message_refused"] {
            assert!(transition(&legacy, json!({"kind":kind,"attempt":1,"status":401})).is_none());
        }
        assert!(transition(&legacy, json!({"kind":"stage"})).is_none());
        assert!(transition(&legacy, json!({"kind":"uploaded","attempt":1,"url":URL})).is_none());
        assert_eq!(
            transition(&legacy, json!({"kind":"reconcile","attempt":1}))
                .unwrap()
                .effect,
            Effect::LookupMessage
        );
        assert_eq!(
            transition(
                &legacy,
                json!({"kind":"confirmed","attempt":1,"server":"matched"})
            )
            .unwrap()
            .phase,
            "accepted"
        );
        let start = new();
        assert!(
            apply(
                &intent(),
                Some(&start.state),
                "another",
                Action::ClaimUpload { attempt: 1 }
            )
            .is_none()
        );
        for key in [
            "account",
            "chat",
            "sender",
            "client",
            "resource_sha256",
            "metadata_sha256",
        ] {
            let mut other = serde_json::to_value(intent()).unwrap();
            other[key] = json!("c".repeat(64));
            let changed = serde_json::from_value(other).unwrap();
            assert!(
                apply(
                    &changed,
                    Some(&start.state),
                    TOKEN,
                    Action::ClaimUpload { attempt: 1 }
                )
                .is_none()
            );
        }
        for invalid in ["", "{}", &" ".repeat(17000)] {
            assert!(apply(&intent(), Some(invalid), TOKEN, Action::Inspect {}).is_none());
        }
    }

    #[test]
    fn rejects_inconsistent_versions_attempts_and_extra_saved_fields() {
        let start = new();
        let initial: Value = serde_json::from_str(&start.state).unwrap();
        let invalid = |field: &str, value: Value| {
            let mut record = initial.clone();
            record[field] = value;
            let stored = record.to_string();
            assert!(apply(&intent(), Some(&stored), TOKEN, Action::Inspect {}).is_none());
        };
        invalid("version", json!(2));
        invalid("attempt", json!(0));
        invalid("unexpected", json!(false));
        invalid("phase", json!({"kind":"message_ready","url":URL}));
        invalid("phase", json!({"kind":"upload_ready","url":URL}));
        invalid("phase", json!({"kind":"accepted","server":"x","url":URL}));
        let mut exhausted = initial;
        exhausted["phase"] = json!({"kind":"upload_uncertain"});
        exhausted["attempt"] = json!(u64::MAX);
        assert!(
            apply(
                &intent(),
                Some(&exhausted.to_string()),
                TOKEN,
                Action::Uploaded {
                    attempt: u64::MAX,
                    url: URL.into()
                }
            )
            .is_none()
        );
    }

    #[test]
    fn only_a_bounded_https_receipt_can_advance_upload() {
        let sent = transition(&new(), json!({"kind":"claim_upload","attempt":1})).unwrap();
        for url in [
            "",
            "/media/file",
            "file:///local",
            "http://host/file",
            "https://u@h/file",
            "https://host:99999/q",
            "https:///x",
            "https://h\\@foreign/x",
            "https://h/x#fragment",
            "https://h/x\nq",
            "https://[::1",
            &format!("https://h/{}", "a".repeat(4096)),
        ] {
            assert!(
                transition(&sent, json!({"kind":"uploaded","attempt":1,"url":url})).is_none(),
                "{url:?}"
            );
        }
        for url in [
            URL,
            "https://[::1]:443/a",
            "https://xn--e1afmkfd.xn--p1ai/a",
        ] {
            assert_eq!(
                transition(&sent, json!({"kind":"uploaded","attempt":1,"url":url}))
                    .unwrap()
                    .url
                    .as_deref(),
                Some(url)
            );
        }
    }
}
