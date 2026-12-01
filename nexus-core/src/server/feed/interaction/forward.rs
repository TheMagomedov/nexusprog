//! One explicitly selected chat receives one independently identifiable ordinary message.
use super::{Effect, MutationResult, Phase, canonical_uuid};
use crate::messaging::operation_receipt::{self, MessageLookup};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Forward {
    pub(super) chat: String,
    client: String,
    source: Source,
    commentary: Option<String>,
}

#[derive(Deserialize, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
enum Source {
    FeedPost {
        expected_revision: String,
    },
    FeedComment {
        comment_id: String,
        expected_revision: String,
    },
}

#[derive(Deserialize)]
struct MessageFlags {
    is_forwarded: bool,
}
#[derive(Deserialize)]
struct ForwardWindow {
    messages: [MessageFlags; 1],
}

impl Forward {
    pub(super) fn valid(&self) -> bool {
        let version = match &self.source {
            Source::FeedPost { expected_revision } => expected_revision,
            Source::FeedComment {
                comment_id,
                expected_revision,
            } if canonical_uuid(comment_id) => expected_revision,
            Source::FeedComment { .. } => return false,
        };
        canonical_uuid(&self.chat)
            && canonical_uuid(&self.client)
            && super::super::decimal(&json!(version), false).is_ok()
            && self
                .commentary
                .as_ref()
                .is_none_or(|value| value.len() <= 16_000 && value.chars().count() <= 4000)
    }

    pub(super) fn body(&self, post: &str, operation: &str) -> Value {
        let mut source = json!(self.source);
        source["post_id"] = json!(post);
        json!({"operation_id":operation,"target_chat_id":self.chat,"client_message_id":self.client,
            "source":source,"include_author":true,"commentary":self.commentary})
    }

    pub(super) fn accepted(&self, post: &str, result: &MutationResult) -> Option<Phase> {
        (result.refetch_required
            && result.record_type == "message"
            && result.revision == "1"
            && super::super::uuid(&result.id)
            && result
                .chat_id
                .as_ref()
                .is_none_or(|id| id.eq_ignore_ascii_case(&self.chat))
            && result
                .post_id
                .as_ref()
                .is_none_or(|id| id.eq_ignore_ascii_case(post)))
        .then(|| Phase::RefetchForward {
            message: result.id.to_ascii_lowercase(),
        })
    }

    pub(super) fn lookup(
        &self,
        operation: &str,
        attempt: &str,
        was_accepted: bool,
        status: u16,
        body: &str,
    ) -> Option<Phase> {
        match operation_receipt::classify(status, body.as_bytes(), operation, &self.chat) {
            MessageLookup::RefetchMessage { message_id, .. } => Some(Phase::RefetchForward {
                message: message_id,
            }),
            MessageLookup::RejectedForOperation if !was_accepted => Some(Phase::Rejected),
            _ if !was_accepted
                && operation_receipt::retained_feed_outcome(status, body.as_bytes(), operation)
                    == Some(true) =>
            {
                Some(Phase::AcceptedUnlocated {
                    attempt: attempt.into(),
                })
            }
            _ => None,
        }
    }

    pub(super) fn confirm(
        &self,
        account: &str,
        expected_message: &str,
        read: MessageRead,
    ) -> Option<(Option<Phase>, Option<Effect>)> {
        if read.chat != self.chat || read.message != expected_message {
            return None;
        }
        let effect = match read.status {
            403 => Some(Effect::ForwardAccessDenied {
                chat: read.chat,
                message: read.message,
            }),
            404 | 410 => Some(Effect::ForwardNotFound {
                chat: read.chat,
                message: read.message,
            }),
            200 if operation_receipt::confirms_window(
                read.body.as_bytes(),
                &read.message,
                &self.chat,
                account,
                &self.client,
            ) =>
            {
                let flags = serde_json::from_str::<ForwardWindow>(&read.body);
                if flags.is_ok_and(|window| window.messages[0].is_forwarded) {
                    return Some((
                        Some(Phase::SettledForward {
                            message: read.message,
                        }),
                        None,
                    ));
                }
                None
            }
            _ => None,
        };
        Some((None, effect))
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MessageRead {
    pub(crate) chat: String,
    pub(crate) message: String,
    pub(crate) status: u16,
    pub(crate) body: String,
}
