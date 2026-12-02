//! Read-only interpretation of the account-scoped v2 WS operation ledger.
//! An accepted receipt can locate a message. Its contents must still be fetched
//! with current authorization and checked against the originating conversation.
use serde::{Deserialize, Serialize};

#[derive(Debug, PartialEq, Eq, Serialize)]
#[serde(tag = "action", rename_all = "snake_case")]
pub enum MessageLookup {
    AwaitReconciliation,
    RefetchMessage {
        message_id: String,
        expected_chat_id: String,
    },
    RejectedForOperation,
}

#[derive(Deserialize, Default)]
#[serde(deny_unknown_fields)]
struct References {
    chat_id: Option<String>,
    message_id: Option<String>,
    call_id: Option<String>,
    scheduled_message_id: Option<String>,
    story_id: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Receipt {
    #[serde(default = "v2")]
    schema_version: u32,
    operation_id: String,
    status: String,
    terminal_receipt_found: bool,
    refetch_required: bool,
    #[serde(default)]
    authoritative_nonacceptance: bool,
    reason: String,
    #[serde(default)]
    references: References,
}

fn v2() -> u32 {
    2
}

pub(crate) fn valid_operation_id(value: &str) -> bool {
    !value.is_empty() && !value.contains('\0') && value.chars().count() <= 128
}

pub(crate) fn canonical_uuid(value: &str) -> bool {
    value.len() == 36
        && value.bytes().enumerate().all(|(i, c)| match i {
            8 | 13 | 18 | 23 => c == b'-',
            _ => c.is_ascii_digit() || (b'a'..=b'f').contains(&c),
        })
}

/// A generic receipt contains no Feed target ID. It can only authorize a
/// canonical read for this operation. References to other domains are rejected.
pub(crate) fn retained_feed_outcome(status: u16, body: &[u8], operation_id: &str) -> Option<bool> {
    if status != 200 || body.len() > 16 * 1024 {
        return None;
    }
    let receipt: Receipt = serde_json::from_slice(body).ok()?;
    let refs = receipt.references;
    if receipt.schema_version != 2
        || receipt.operation_id != operation_id
        || !receipt.terminal_receipt_found
        || receipt.authoritative_nonacceptance
        || receipt.reason != "retained_receipt"
        || refs.chat_id.is_some()
        || refs.message_id.is_some()
        || refs.call_id.is_some()
        || refs.scheduled_message_id.is_some()
        || refs.story_id.is_some()
    {
        return None;
    }
    match (receipt.status.as_str(), receipt.refetch_required) {
        ("accepted", true) => Some(true),
        ("rejected", false) => Some(false),
        _ => None,
    }
}

pub(crate) fn classify(
    status_code: u16,
    body: &[u8],
    operation_id: &str,
    chat: &str,
) -> MessageLookup {
    use MessageLookup::*;
    if status_code != 200 || body.len() > 16 * 1024 {
        return AwaitReconciliation;
    }
    let Ok(receipt) = serde_json::from_slice::<Receipt>(body) else {
        return AwaitReconciliation;
    };
    if receipt.schema_version != 2
        || receipt.operation_id != operation_id
        || receipt.authoritative_nonacceptance
        || !receipt.terminal_receipt_found
        || receipt.reason != "retained_receipt"
    {
        return AwaitReconciliation;
    }
    let refs = receipt.references;
    if refs.call_id.is_some() || refs.story_id.is_some() || refs.scheduled_message_id.is_some() {
        return AwaitReconciliation;
    }
    match (receipt.status.as_str(), receipt.refetch_required) {
        ("accepted", true) if canonical_uuid(chat) => {
            if refs
                .chat_id
                .as_deref()
                .is_some_and(|id| !canonical_uuid(id) || id != chat)
            {
                return AwaitReconciliation;
            }
            match refs.message_id {
                Some(id) if canonical_uuid(&id) => RefetchMessage {
                    message_id: id,
                    expected_chat_id: chat.to_owned(),
                },
                _ => AwaitReconciliation,
            }
        }
        ("rejected", false) if refs.chat_id.is_none() && refs.message_id.is_none() => {
            RejectedForOperation
        }
        _ => AwaitReconciliation,
    }
}

/// The normal authorized zero-neighbour message window. Only identity and
/// visibility enter the outbox transaction; content is never retained as evidence.
#[derive(Deserialize)]
struct Window {
    chat_id: String,
    target_message_id: String,
    messages: [WindowMessage; 1],
    has_older: bool,
    has_newer: bool,
    older_cursor: Option<String>,
    newer_cursor: Option<String>,
}

#[derive(Deserialize)]
struct WindowMessage {
    id: String,
    chat_id: String,
    sender_id: String,
    client_temp_id: String,
    status: String,
    #[serde(default)]
    is_e2ee: bool,
    #[serde(default)]
    is_deleted: bool,
    deleted_at: Option<String>,
}

pub(crate) fn confirms_window(
    body: &[u8],
    message: &str,
    chat: &str,
    actor: &str,
    client: &str,
) -> bool {
    if body.len() > 2 * 1024 * 1024 {
        return false;
    }
    let Ok(window) = serde_json::from_slice::<Window>(body) else {
        return false;
    };
    let [row] = window.messages;
    window.chat_id == chat
        && window.target_message_id == message
        && window.older_cursor.as_deref() == window.has_older.then_some(message)
        && window.newer_cursor.as_deref() == window.has_newer.then_some(message)
        && row.id == message
        && row.chat_id == chat
        && row.sender_id == actor
        && row.client_temp_id == client
        && !row.is_e2ee
        && !row.is_deleted
        && row.deleted_at.is_none()
        && matches!(row.status.as_str(), "sent" | "delivered" | "read" | "seen")
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    const CHAT: &str = "00000000-0000-4000-8000-000000000001";
    const MESSAGE: &str = "00000000-0000-4000-8000-000000000002";
    const OP: &str = " WS/e\u{301} ";

    #[test]
    fn canonical_message_refetch_requires_a_bound_chat_and_consistent_receipt() {
        let receipt = json!({
            "operation_id":OP, "status":"accepted", "reason":"retained_receipt",
            "terminal_receipt_found":true, "refetch_required":true,
            "references":{"message_id":MESSAGE,"chat_id":CHAT,"call_id":null}
        });
        let evaluate = |v: &serde_json::Value| classify(200, v.to_string().as_bytes(), OP, CHAT);
        assert_eq!(
            evaluate(&receipt),
            MessageLookup::RefetchMessage {
                message_id: MESSAGE.into(),
                expected_chat_id: CHAT.into()
            }
        );
        for (key, value) in [
            ("schema_version", json!(3)),
            ("reason", json!("receipt_unavailable")),
            ("terminal_receipt_found", json!(0)),
            ("refetch_required", json!(false)),
            ("authoritative_nonacceptance", json!(true)),
            ("operation_id", json!(" WS/é ")),
            ("references", json!({})),
            ("references", json!({"message_id":"local/opaque"})),
            (
                "references",
                json!({"message_id":MESSAGE,"scheduled_message_id":CHAT}),
            ),
            ("references", json!({"message_id":MESSAGE,"future_id":null})),
        ] {
            let mut invalid = receipt.clone();
            invalid[key] = value;
            assert_eq!(evaluate(&invalid), MessageLookup::AwaitReconciliation);
        }
        let body = receipt.to_string();
        assert_eq!(
            classify(200, body.as_bytes(), OP, "local-peer"),
            MessageLookup::AwaitReconciliation
        );
        assert_eq!(
            classify(
                200,
                body.replace("\"accepted\"", "\"rejected\",\"status\":\"accepted\"")
                    .as_bytes(),
                OP,
                CHAT
            ),
            MessageLookup::AwaitReconciliation
        );
        assert!(valid_operation_id(&"я".repeat(128)));
        assert!(!valid_operation_id(&"я".repeat(129)));
    }
}
