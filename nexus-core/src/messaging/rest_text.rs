//! Durable dispatch ownership for ordinary REST text sends. The application
//! commits the returned opaque state with the matching local message row.
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Intent {
    account: String,
    chat: String,
    sender: String,
    client: String,
    text: String,
    reply: Option<String>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Record {
    version: u8,
    fingerprint: String,
    token: String,
    phase: Phase,
}

#[derive(Deserialize, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
enum Phase {
    Ready,
    Uncertain,
    Accepted { server: String },
}

#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum Action {
    Stage {
        token: String,
    },
    Inspect {
        token: String,
    },
    Check {
        token: String,
    },
    HttpRefused {
        token: String,
        status: String,
        next_token: String,
    },
    Claim {
        token: String,
    },
    Confirm {
        token: String,
        server: String,
    },
}

#[derive(Serialize)]
pub struct Decision {
    state: String,
    token: String,
    post: bool,
    server: Option<String>,
}

pub fn apply(intent: &Intent, previous: Option<&str>, action: Action) -> Option<Decision> {
    fn id(s: &str) -> bool {
        !s.is_empty() && s.len() <= 512 && !s.chars().any(char::is_control)
    }
    if ![
        &intent.account,
        &intent.chat,
        &intent.sender,
        &intent.client,
    ]
    .into_iter()
    .all(|s| id(s))
        || intent.text.is_empty()
        || intent.text.len() > 128 * 1024
        || intent.reply.as_deref().is_some_and(|s| !id(s))
    {
        return None;
    }
    let fingerprint = format!("{:x}", Sha256::digest(serde_json::to_vec(intent).ok()?));
    let mut record = match previous {
        None => {
            let (token, phase) = match &action {
                Action::Stage { token } => (token, Phase::Ready),
                // A pending row from an earlier version may already have left
                // the device. An absent receipt cannot grant its first POST.
                Action::Inspect { token } => (token, Phase::Uncertain),
                _ => return None,
            };
            Record {
                version: 1,
                fingerprint: fingerprint.clone(),
                token: token.clone(),
                phase,
            }
        }
        Some(s) if s.len() <= 2048 => serde_json::from_str(s).ok()?,
        Some(_) => return None,
    };
    if record.version != 1
        || record.fingerprint != fingerprint
        || !id(&record.token)
        || matches!(&record.phase, Phase::Accepted{server} if !id(server))
    {
        return None;
    }
    let mut post = false;
    match action {
        Action::Stage { .. } if previous.is_some() => return None,
        Action::Stage { .. } | Action::Inspect { .. } => {}
        Action::Check { token } if token == record.token => {}
        Action::Claim { token } if token == record.token => {
            if matches!(record.phase, Phase::Ready) {
                record.phase = Phase::Uncertain;
                post = true;
            }
        }
        Action::HttpRefused {
            token,
            status,
            next_token,
        } if matches!(status.as_str(), "401" | "429")
            && token == record.token
            && matches!(record.phase, Phase::Uncertain)
            && id(&next_token)
            && next_token != token =>
        {
            record.phase = Phase::Ready;
            record.token = next_token;
        }
        Action::Confirm { token, server } if token == record.token && id(&server) => {
            if matches!(&record.phase, Phase::Accepted{server: old} if old != &server) {
                return None;
            }
            record.phase = Phase::Accepted { server };
        }
        _ => return None,
    }
    Some(Decision {
        state: serde_json::to_string(&record).ok()?,
        token: record.token,
        post,
        server: match record.phase {
            Phase::Accepted { server } => Some(server),
            _ => None,
        },
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn restart_reserves_only_one_post_and_fences_legacy_and_stale_receipts() {
        let mut intent = Intent {
            account: "account".into(),
            chat: "chat".into(),
            sender: "actor".into(),
            client: "client".into(),
            text: "message".into(),
            reply: Some("parent".into()),
        };
        let token = "ticket".to_string();
        let legacy = apply(
            &intent,
            None,
            Action::Inspect {
                token: token.clone(),
            },
        )
        .unwrap();
        let claim = || Action::Claim {
            token: token.clone(),
        };
        assert!(!apply(&intent, Some(&legacy.state), claim()).unwrap().post);
        assert!(
            apply(
                &intent,
                None,
                Action::Check {
                    token: token.clone()
                }
            )
            .is_none()
        );
        let new = apply(
            &intent,
            None,
            Action::Stage {
                token: token.clone(),
            },
        )
        .unwrap();
        assert!(
            apply(
                &intent,
                Some(&new.state),
                Action::Stage {
                    token: token.clone()
                }
            )
            .is_none()
        );
        let attempt = apply(&intent, Some(&new.state), claim()).unwrap();
        assert!(attempt.post);
        assert!(!apply(&intent, Some(&attempt.state), claim()).unwrap().post);
        let confirm = |owner: &str, id: &str| Action::Confirm {
            token: owner.into(),
            server: id.into(),
        };
        assert!(apply(&intent, Some(&attempt.state), confirm("foreign", "one")).is_none());
        let accepted = apply(&intent, Some(&attempt.state), confirm(&token, "one")).unwrap();
        assert!(!apply(&intent, Some(&accepted.state), claim()).unwrap().post);
        assert!(apply(&intent, Some(&accepted.state), confirm(&token, "two")).is_none());
        assert_eq!(
            apply(&intent, Some(&accepted.state), confirm(&token, "one"))
                .unwrap()
                .state,
            accepted.state
        );
        intent.reply = None;
        assert!(apply(&intent, Some(&attempt.state), confirm(&token, "one")).is_none());
    }
}
