use crate::engine::*;
use nexus_core::feed::{AccountId, ActorId, PostContent, PostDraft, PostId};
use nexus_core::feed_repository::FeedRepository;
use nexus_core::storage::SqliteStore;
use serde_json::{Value, json};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};

fn invoke_bytes(request: &[u8]) -> Value {
    let response = call(request);
    assert_ne!(response, 0);
    let mut bytes = Vec::new();
    assert_eq!(
        with_response(response, |value| {
            bytes.extend_from_slice(value);
            0
        }),
        0
    );
    assert_eq!(response_size(response), bytes.len());
    assert_eq!(release(response), 0);
    assert_eq!(release(response), 2);
    assert_eq!(response_size(response), 0);
    serde_json::from_slice(&bytes).unwrap()
}
fn invoke(command: Value) -> Value {
    invoke_bytes(&serde_json::to_vec(&json!({"version": 1, "command": command})).unwrap())
}
struct Fixture(PathBuf);
impl Fixture {
    fn new() -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(1);
        let path = std::env::temp_dir().join(format!(
            "nexus-ffi-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&path).unwrap();
        Self(path)
    }
    fn database(&self) -> PathBuf {
        self.0.join("synthetic.sqlite")
    }
    fn open(&self) -> u64 {
        let result = invoke(
            json!({"op":"open", "path":self.database(), "account":"synthetic", "actor":"self"}),
        );
        assert_eq!(result["ok"], true, "{result}");
        result["result"]["session"].as_u64().unwrap()
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn rejects_unknown_duplicate_and_future_commands() {
    for request in [
        r#"{"version":1,"version":1,"command":{"op":"read","session":1}}"#,
        r#"{"version":1,"command":{"op":"read","session":1,"session":2}}"#,
        r#"{"version":1,"command":{"op":"read","session":1,"unknown":true}}"#,
        r#"{"version":1,"command":{"op":"replace_everything"}}"#,
    ] {
        assert_eq!(
            invoke_bytes(request.as_bytes())["error"]["code"],
            "invalid_request"
        );
    }
    assert_eq!(
        invoke_bytes(br#"{"version":2,"command":{"op":"read","session":1}}"#)["error"]["code"],
        "unsupported_version"
    );
}

#[test]
fn invalid_handles_never_alias_pointers_or_open_an_account() {
    assert_eq!(
        invoke(json!({"op":"read","session":u64::MAX}))["error"]["code"],
        "session_closed"
    );
    assert_eq!(release(u64::MAX), 2);
    assert_eq!(
        invoke(json!({"op":"open","path":"relative.db","account":"test","actor":"self"}))["error"]
            ["code"],
        "invalid_path"
    );
}

#[test]
fn text_draft_bridge_preserves_opaque_metadata_and_large_numbers() {
    let fixture = Fixture::new();
    let account = AccountId::new("synthetic").unwrap();
    let actor = ActorId::new("self").unwrap();
    let mut repository = FeedRepository::open(
        SqliteStore::open(fixture.database()).unwrap(),
        account,
        actor,
    )
    .unwrap();
    let mut draft = PostDraft::new(
        PostId::new("draft-one").unwrap(),
        PostContent::text("before"),
    );
    let opaque: Value = serde_json::from_str(
        r#"{"timestamp":123456789012345678901234567890,"nested":["kept",42]}"#,
    )
    .unwrap();
    draft
        .extensions
        .insert("unknown_draft".into(), opaque.clone());
    draft
        .content
        .extensions
        .insert("unknown_content".into(), opaque.clone());
    repository
        .transaction(|state| state.save_post_draft(0, Some(draft)))
        .unwrap();
    drop(repository);
    let session = fixture.open();
    let result = invoke(
        json!({"op":"save_text_draft", "session":session, "expected_revision":1,
        "expected_draft_revision":1, "id":"draft-one", "text":"after"}),
    );
    assert_eq!(result["ok"], true, "{result}");
    assert_eq!(invoke(json!({"op":"close", "session":session}))["ok"], true);
    let reopened = fixture.open();
    let read = invoke(json!({"op":"read", "session":reopened}));
    let draft = &read["result"]["snapshot"]["post_draft"]["draft"];
    assert_eq!(draft["content"]["text"], "after");
    assert_eq!(draft["unknown_draft"], opaque);
    assert_eq!(draft["content"]["unknown_content"], opaque);
    assert_eq!(
        invoke(json!({"op":"close", "session":reopened}))["ok"],
        true
    );
}

#[test]
fn stale_cas_and_post_publish_autosave_are_rejected() {
    let fixture = Fixture::new();
    let session = fixture.open();
    let save = json!({"op":"save_text_draft", "session":session, "expected_revision":0,
        "expected_draft_revision":0, "id":"draft-one", "text":"one"});
    assert_eq!(invoke(save.clone())["ok"], true);
    assert_eq!(invoke(save)["error"]["code"], "conflict");
    assert_eq!(
        invoke(
            json!({"op":"publish_draft", "session":session, "expected_revision":1,
        "expected_draft_revision":1, "display_name":"Synthetic", "at_ms":1000})
        )["ok"],
        true
    );
    assert_eq!(
        invoke(
            json!({"op":"save_text_draft", "session":session, "expected_revision":2,
        "expected_draft_revision":1, "id":"draft-one", "text":"late"})
        )["error"]["code"],
        "stale_draft"
    );
    let read = invoke(json!({"op":"read", "session":session}));
    assert_eq!(
        read["result"]["snapshot"]["post_draft"]["draft"],
        Value::Null
    );
    assert_eq!(
        read["result"]["snapshot"]["posts"]["draft-one"]["content"]["text"],
        "one"
    );
    assert_eq!(invoke(json!({"op":"close", "session":session}))["ok"], true);
}

#[test]
fn single_owner_and_write_failure_fence_api_state() {
    let fixture = Fixture::new();
    let session = fixture.open();
    assert_eq!(
        invoke(json!({"op":"checkpoint", "session":session}))["ok"],
        true
    );
    let duplicate = invoke(
        json!({"op":"open", "path":fixture.database(), "account":"synthetic", "actor":"self"}),
    );
    assert_eq!(duplicate["error"]["code"], "storage_busy");
    let saved = fixture.0.join("moved.sqlite");
    fs::rename(fixture.database(), &saved).unwrap();
    fs::write(fixture.database(), b"foreign").unwrap();
    let failed = invoke(
        json!({"op":"publish_text", "session":session, "expected_revision":0,
        "id":"should-not-exist", "display_name":"Synthetic", "text":"test", "at_ms":1}),
    );
    assert_eq!(failed["ok"], false);
    assert_eq!(failed["error"]["reload_required"], true);
    assert_eq!(
        invoke(json!({"op":"read", "session":session}))["error"]["code"],
        "reload_required"
    );
    fs::remove_file(fixture.database()).unwrap();
    fs::rename(saved, fixture.database()).unwrap();
    assert_eq!(
        invoke(json!({"op":"reload", "session":session}))["ok"],
        true
    );
    assert!(
        invoke(json!({"op":"read", "session":session}))["result"]["snapshot"]["posts"]
            .as_object()
            .unwrap()
            .is_empty()
    );
    assert_eq!(invoke(json!({"op":"close", "session":session}))["ok"], true);
}
