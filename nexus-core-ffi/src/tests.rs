use crate::engine::*;
use nexus_core::feed::{AccountId, ActorId, PostContent, PostDraft, PostId};
use nexus_core::feed_repository::FeedRepository;
use nexus_core::storage::SqliteStore;
use serde_json::{Value, json};
use std::fs;
use std::path::PathBuf;
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};

// The ABI deliberately shares one bounded process-wide session registry. Keep
// independent fixtures from exhausting its production limit in parallel tests.
static TEST_REGISTRY: Mutex<()> = Mutex::new(());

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
fn invoke_draft(session: u64, scope: Value, command: Value) -> Value {
    invoke(
        json!({"op":"messaging_draft_execute","session":session,"scope":scope,"command_json":command.to_string()}),
    )
}
fn store_result(command: Value) -> Value {
    let response = invoke(command);
    assert_eq!(response["ok"], true, "{response}");
    serde_json::from_str(response["result"]["result_json"].as_str().unwrap()).unwrap()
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

#[test]
fn native_history_abi_stages_complete_transactions_and_fences_missing_acknowledged_files() {
    use nexus_core::storage::native_history::{Change, Chunk, DraftCursor, Manifest};
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let source = "4602B386-39E0-44A4-9B2C-FF22AEE8AF6D";
    let epoch = "AC6810CB-F8F5-49CD-9204-992C22A25278";
    let open = json!({"op":"messaging_native_history_open","path":fixture.database(),"context":{"accountID":"native-history","actorID":"self"},"source_id":source,"source_epoch":epoch,"tables":["t2","t9"],"acknowledged_cursor":null});
    let mut omitted = open.clone();
    omitted
        .as_object_mut()
        .unwrap()
        .remove("acknowledged_cursor");
    assert_eq!(invoke(omitted)["ok"], false);
    let opened = invoke(open.clone());
    assert_eq!(opened["ok"], true, "{opened}");
    let session = opened["result"]["session"].as_u64().unwrap();
    let draft = DraftCursor {
        source_id: source.into(),
        last_sequence: 0,
        last_event_id: None,
        last_fingerprint: None,
    };
    let manifest = Manifest {
        source_id: source.into(),
        source_epoch: epoch.into(),
        sequence: 1,
        transaction_id: format!("{epoch}:1"),
        kind: "baseline".into(),
        previous_sequence: 0,
        previous_transaction_id: None,
        previous_fingerprint: None,
        tables: vec!["t2".into(), "t9".into()],
        draft_before: draft.clone(),
        draft_after: draft,
        chunk_count: 2,
        transaction_fingerprint: "0".repeat(64),
    };
    let mut chunks = vec![
        Chunk {
            manifest: manifest.clone(),
            chunk_index: 0,
            chunk_fingerprint: String::new(),
            changes: vec![Change {
                table: "t2".into(),
                key_base64: "//////////8=".into(),
                before_base64: None,
                after_base64: Some("AP8=".into()),
            }],
        },
        Chunk {
            manifest: manifest.clone(),
            chunk_index: 1,
            chunk_fingerprint: String::new(),
            changes: vec![Change {
                table: "t9".into(),
                key_base64: "AA==".into(),
                before_base64: None,
                after_base64: Some("".into()),
            }],
        },
    ];
    for chunk in &mut chunks {
        chunk.chunk_fingerprint = chunk.fingerprint();
    }
    let fingerprint = manifest.fingerprint(
        &chunks
            .iter()
            .map(|c| c.chunk_fingerprint.clone())
            .collect::<Vec<_>>(),
    );
    for chunk in &mut chunks {
        chunk.manifest.transaction_fingerprint = fingerprint.clone();
    }
    let apply = |session, chunk: &Chunk| json!({"op":"messaging_native_history_apply_chunk","session":session,"chunk_json":chunk.to_value().to_string()});
    let staged = store_result(apply(session, &chunks[0]));
    assert_eq!(staged["cursor"]["lastSequence"], 0);
    assert_eq!(staged["ackCursor"], Value::Null);
    assert_eq!(staged["pending"]["receivedChunks"], 1);
    assert_eq!(staged["networkAuthorized"], false);
    assert_eq!(
        invoke(json!({"op":"messaging_native_history_close","session":session}))["ok"],
        true
    );
    let reopened = invoke(open.clone());
    assert_eq!(reopened["ok"], true, "{reopened}");
    let session = reopened["result"]["session"].as_u64().unwrap();
    let committed = store_result(apply(session, &chunks[1]));
    assert_eq!(committed["committed"], true);
    assert_eq!(committed["ackCursor"], committed["cursor"]);
    assert_eq!(committed["pending"], Value::Null);
    let page = json!({"op":"messaging_native_history_page","session":session,"expected_cursor":committed["cursor"],"after":null,"limit":1});
    let first = store_result(page.clone());
    assert_eq!(first["rowCount"], 2);
    assert_eq!(first["records"].as_array().unwrap().len(), 1);
    let mut second = page.clone();
    second["after"] = first["next"].clone();
    let second = store_result(second);
    assert_eq!(second["records"][0]["payloadBase64"], "");
    assert_eq!(second["snapshotFingerprint"], first["snapshotFingerprint"]);
    assert_eq!(second["next"], Value::Null);
    let begin = json!({"op":"messaging_native_history_read_begin","session":session,
        "expected_cursor":committed["cursor"],"expected_draft_cursor":committed["draftCursor"],
        "tables":[{"table":"t2","keyPolicy":"blob-v1"},{"table":"t9","keyPolicy":"blob-v1"}]});
    let mut incomplete = begin.clone();
    incomplete
        .as_object_mut()
        .unwrap()
        .remove("expected_draft_cursor");
    assert_eq!(invoke(incomplete)["ok"], false);
    let pinned = store_result(begin.clone());
    let read_id = pinned["readID"].as_u64().unwrap();
    assert_eq!(pinned["cursor"], committed["cursor"]);
    assert_eq!(pinned["storage"], "rust");
    assert_eq!(pinned["networkAuthorized"], false);
    assert_eq!(invoke(begin)["error"]["code"], "read_busy");
    assert_eq!(
        invoke(apply(session, &chunks[1]))["error"]["code"],
        "read_busy"
    );
    assert_eq!(
        store_result(json!({"op":"messaging_native_history_status","session":session}))["cursor"],
        committed["cursor"]
    );
    let get = json!({"op":"messaging_native_history_read_get","session":session,"read_id":read_id,"table":"t2","key_base64":"//////////8="});
    assert_eq!(store_result(get.clone())["payloadBase64"], "AP8=");
    assert_eq!(
        store_result(
            json!({"op":"messaging_native_history_read_exists","session":session,"read_id":read_id,"table":"t9","key_base64":"AA=="})
        )["exists"],
        true
    );
    let query = json!({"op":"messaging_native_history_read_query","session":session,"read_id":read_id,"table":"t2",
        "lower":null,"upper":null,"direction":"ascending","after_base64":null,"limit":512,"include_values":true});
    let read_page = store_result(query.clone());
    assert_eq!(
        read_page["records"],
        json!([{"keyBase64":"//////////8=","payloadBase64":"AP8="}])
    );
    assert!(read_page["nextBase64"].is_null());
    let mut missing = query.clone();
    missing.as_object_mut().unwrap().remove("after_base64");
    assert_eq!(invoke(missing)["ok"], false);
    let mut extra = query;
    extra["future"] = json!(true);
    assert_eq!(invoke(extra)["ok"], false);
    assert_eq!(
        store_result(
            json!({"op":"messaging_native_history_read_count","session":session,"read_id":read_id,"table":"t2","lower":null,"upper":null})
        )["count"],
        1
    );
    assert_eq!(
        invoke(
            json!({"op":"messaging_native_history_read_end","session":session,"read_id":read_id + 1})
        )["error"]["code"],
        "read_closed"
    );
    assert_eq!(
        store_result(
            json!({"op":"messaging_native_history_read_end","session":session,"read_id":read_id})
        )["ended"],
        true
    );
    assert_eq!(invoke(get)["error"]["code"], "read_closed");
    let mut bad = page;
    bad["expected_cursor"]
        .as_object_mut()
        .unwrap()
        .remove("lastFingerprint");
    assert_eq!(invoke(bad)["ok"], false);
    assert_eq!(
        invoke(json!({"op":"messaging_native_journal_status","session":session}))["error"]["code"],
        "session_closed"
    );
    assert_eq!(
        invoke(json!({"op":"messaging_native_history_close","session":session}))["ok"],
        true
    );
    let absent = Fixture::new();
    let mut blocked = open;
    blocked["path"] = json!(absent.database());
    blocked["acknowledged_cursor"] = committed["cursor"].clone();
    assert_eq!(invoke(blocked)["error"]["code"], "conflict");
    assert!(!absent.database().exists());
    assert_eq!(fs::read_dir(&absent.0).unwrap().count(), 0);
}

#[test]
fn native_journal_abi_retains_nulls_exact_ids_and_acknowledges_only_committed_batches() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let source = "C2CBBF23-CB51-4FCA-9D2B-57DE8BFBF21E";
    let open = json!({"op":"messaging_native_journal_open","path":fixture.database(),"context":{"accountID":"local-journal","actorID":"self"},"source_id":source});
    let response = invoke(open.clone());
    assert_eq!(response["ok"], true, "{response}");
    let session = response["result"]["session"].as_u64().unwrap();
    let first = json!({"sequence":1,"eventID":format!("{source}:1"),"kind":"thread","chatID":"9223372036854775807","threadID":"9007199254740993","beforeBase64":null,"afterBase64":"AAECA/8="});
    let batch = |events: Vec<Value>| json!({"sourceID":source,"events":events}).to_string();
    let apply = |session, raw: String| json!({"op":"messaging_native_journal_apply","session":session,"batch_json":raw});
    let result = store_result(apply(session, batch(vec![first.clone()])));
    assert_eq!(result["lastSequence"], 1);
    assert_eq!(result["ackSequence"], 1);
    assert_eq!(result["networkAuthorized"], false);
    assert_eq!(result["authority"], "native");
    let mut second = first.clone();
    second["sequence"] = json!(2);
    second["eventID"] = json!(format!("{source}:2"));
    second["beforeBase64"] = json!("AAECA/8=");
    second["afterBase64"] = Value::Null;
    let mut malformed = second.clone();
    malformed.as_object_mut().unwrap().remove("afterBase64");
    let rejected = invoke(apply(session, batch(vec![malformed])));
    assert_eq!(rejected["error"]["code"], "invalid_input");
    assert_eq!(rejected["error"]["reload_required"], false);
    let cleared = store_result(apply(session, batch(vec![second])));
    assert_eq!(cleared["lastSequence"], 2);
    assert_eq!(
        invoke(json!({"op":"messaging_native_journal_close","session":session}))["result"]["closed"],
        true
    );
    let reopened = invoke(open);
    assert_eq!(reopened["ok"], true, "{reopened}");
    let session = reopened["result"]["session"].as_u64().unwrap();
    let replay = store_result(apply(session, batch(vec![first])));
    assert_eq!(replay["ackSequence"], 1);
    assert_eq!(replay["lastSequence"], 2);
    assert_eq!(replay["replayed"], 1);
    let read = store_result(
        json!({"op":"messaging_native_journal_read","session":session,"kind":"thread","chat_id":"9223372036854775807","thread_id":"9007199254740993"}),
    );
    assert_eq!(read["observed"], true);
    assert_eq!(read["initialBase64"], "AAECA/8=");
    assert!(read["afterBase64"].is_null());
    let reloaded = store_result(json!({"op":"messaging_native_journal_reload","session":session}));
    assert_eq!(reloaded["lastSequence"], 2);
    assert_eq!(
        invoke(json!({"op":"messaging_native_journal_close","session":session}))["result"]["closed"],
        true
    );
    assert_eq!(
        invoke(json!({"op":"messaging_native_journal_status","session":session}))["error"]["code"],
        "session_closed"
    );
}

#[test]
fn native_journal_snapshot_abi_requires_explicit_cursor_and_retains_exact_values() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let source = "F4C236DF-BF5D-4DE5-86CB-A9714FB297A8";
    let opened = invoke(
        json!({"op":"messaging_native_journal_open","path":fixture.database(),"context":{"accountID":"snapshot-account","actorID":"self"},"source_id":source}),
    );
    assert_eq!(opened["ok"], true);
    let session = opened["result"]["session"].as_u64().unwrap();
    let request = json!({"op":"messaging_native_journal_snapshot","session":session,"expected_sequence":0,"expected_event_id":null,"expected_fingerprint":null});
    let empty = store_result(request.clone());
    assert_eq!(empty["records"], json!([]));
    for missing in [
        "expected_sequence",
        "expected_event_id",
        "expected_fingerprint",
    ] {
        let mut malformed = request.clone();
        malformed.as_object_mut().unwrap().remove(missing);
        assert_eq!(invoke(malformed)["error"]["code"], "invalid_request");
    }
    let duplicate = format!(
        "{{\"version\":1,\"command\":{{\"op\":\"messaging_native_journal_snapshot\",\"session\":{session},\"expected_sequence\":0,\"expected_sequence\":0,\"expected_event_id\":null,\"expected_fingerprint\":null}}}}"
    );
    assert_eq!(
        invoke_bytes(duplicate.as_bytes())["error"]["code"],
        "invalid_request"
    );
    let raw = json!({"sourceID":source,"events":[{"sequence":1,"eventID":format!("{source}:1"),"kind":"thread","chatID":"-9223372036854775808","threadID":"9007199254740993","beforeBase64":null,"afterBase64":"AAECA/8="}]}).to_string();
    let cursor = store_result(
        json!({"op":"messaging_native_journal_apply","session":session,"batch_json":raw}),
    );
    assert_eq!(invoke(request)["error"]["code"], "conflict");
    let valid = json!({"op":"messaging_native_journal_snapshot","session":session,"expected_sequence":cursor["lastSequence"],"expected_event_id":cursor["lastEventID"],"expected_fingerprint":cursor["lastFingerprint"]});
    let snapshot = store_result(valid);
    assert_eq!(
        snapshot["records"],
        json!([{"kind":"thread","chatID":"-9223372036854775808","threadID":"9007199254740993","sequence":1,"initialSequence":1,"initialBase64":"AAECA/8=","payloadBase64":"AAECA/8="}])
    );
    assert_eq!(snapshot["cursor"]["authority"], "native");
    assert_eq!(snapshot["writeIngress"], "native_commit_journal");
    assert_eq!(snapshot["storage"], "rust");
    assert_eq!(snapshot["networkAuthorized"], false);
    assert_eq!(snapshot["snapshotFingerprint"].as_str().unwrap().len(), 64);
    assert_eq!(
        invoke(json!({"op":"messaging_native_journal_close","session":session}))["ok"],
        true
    );
}

#[test]
fn messaging_store_bridge_atomically_enqueues_and_replays_without_network_authority() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let context = json!({"accountID":"store-qualified","actorID":"self"});
    let scope =
        json!({"accountID":"store-qualified","actorID":"self","chatID":"chat","lane":"regular"});
    let draft_scope = json!({"accountID":"store-qualified","actorID":"self","chatID":"chat"});
    let open = json!({"op":"messaging_open","path":fixture.database(),"context":context});
    let opened = invoke(open.clone());
    assert_eq!(opened["ok"], true, "{opened}");
    assert_eq!(opened["result"]["qualification_only"], true);
    assert_eq!(opened["result"]["network_authorized"], false);
    let session = opened["result"]["session"].as_u64().unwrap();
    let id = "71000000-0000-4000-8000-000000000001";
    let doc = format!(
        r#"{{"id":"{id}","text":"A😀B","unknown":{},"content":{{"blocks":[{{"kind":"table","rows":[]}}]}}}}"#,
        "9".repeat(400)
    );
    let save = format!(
        r#"{{"op":"save","operationID":"save/1","expectedRevision":0,"atMilliseconds":1,"document":{doc}}}"#
    );
    let saved = store_result(
        json!({"op":"messaging_draft_call","session":session,"scope":draft_scope,"command_json":save}),
    );
    assert!(saved.to_string().contains(&"9".repeat(400)));
    let duplicate = invoke(
        json!({"op":"messaging_draft_call","session":session,"scope":draft_scope,"command_json":"{\"op\":\"read\",\"op\":\"consume\"}"}),
    );
    assert_eq!(duplicate["error"]["code"], "invalid_document");
    let message = json!({"accountID":"store-qualified","actorID":"self","chatID":"chat","lane":"regular", "messageKey":"message/1","clientID":"client/1","order":{"timestamp":2,"namespace":-1,"id":1},"source":{"draft":serde_json::from_str::<Value>(&doc).unwrap()}});
    let enqueue = json!({"op":"messaging_enqueue_from_draft","session":session,"scope":scope,"operation_id":"enqueue/1","expected_draft_revision":1,"draft_id":id,"at_milliseconds":2,"documents_json":json!([message]).to_string()});
    let first = store_result(enqueue.clone());
    assert_eq!(first, store_result(enqueue));
    let empty = store_result(
        json!({"op":"messaging_draft_call","session":session,"scope":draft_scope,"command_json":"{\"op\":\"read\"}"}),
    );
    assert!(empty["draft"].is_null());
    let history =
        store_result(json!({"op":"messaging_history","session":session,"scope":scope,"limit":1}));
    assert_eq!(history["messages"], json!([message]));
    assert_eq!(
        invoke(json!({"op":"messaging_draft_snapshot","session":session,"scope":draft_scope}))["error"]
            ["code"],
        "session_closed"
    );
    let start =
        json!({"op":"begin_attempt","expectedRevision":0,"atMilliseconds":3,"token":"attempt/1"});
    let start_command = json!({"op":"messaging_outbox_execute","session":session,"scope":scope,"message_key":"message/1","operation_id":"start/1","command_json":start.to_string()});
    let first_claim = store_result(start_command.clone());
    assert_eq!(first_claim["networkAuthorized"], false);
    assert_eq!(
        invoke(json!({"op":"messaging_close","session":session}))["ok"],
        true
    );
    let reopened = invoke(open);
    assert_eq!(reopened["ok"], true, "{reopened}");
    let next = reopened["result"]["session"].as_u64().unwrap();
    let mut repeated = start_command;
    repeated["session"] = json!(next);
    let replay = store_result(repeated);
    assert_eq!(replay["replayed"], true);
    assert_eq!(replay["networkAuthorized"], false);
    assert_eq!(replay["currentOutbox"]["state"], "awaiting_reconciliation");
    let page = store_result(json!({"op":"messaging_outbox_page","session":next,"limit":1}));
    assert_eq!(page["records"][0]["state"], "awaiting_reconciliation");
    assert_eq!(
        invoke(json!({"op":"messaging_close","session":next}))["ok"],
        true
    );
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn rejects_unknown_duplicate_and_future_commands() {
    let _registry = TEST_REGISTRY.lock().unwrap();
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
fn rich_messaging_draft_bridge_roundtrips_and_fences_consumed_slots() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let context = json!({"accountID":"synthetic-rich", "actorID":"self"});
    let scope = json!({"accountID":"synthetic-rich", "actorID":"self", "chatID":"chat", "threadID":"topic"});
    let opened =
        invoke(json!({"op":"messaging_draft_open", "path":fixture.database(), "context":context}));
    assert_eq!(opened["ok"], true, "{opened}");
    let session = opened["result"]["session"].as_u64().unwrap();
    let id = "51000000-0000-4000-8000-000000000001";
    let document: Value = serde_json::from_str(&format!(r#"{{"id":"{id}","text":"A😀B","selection":{{"offset":1,"length":2}},"future":{},"composeInputState":{{"content":{{"blocks":[{{"kind":"table","rows":[]}}]}}}}}}"#, "9".repeat(400))).unwrap();
    let command = json!({"op":"save","operationID":"61000000-0000-4000-8000-000000000001","expectedRevision":0,"atMilliseconds":1,"document":document});
    let saved = invoke_draft(session, scope.clone(), command);
    assert_eq!(saved["ok"], true, "{saved}");
    let saved_json = saved["result"]["result_json"].as_str().unwrap();
    assert!(saved_json.contains(&"9".repeat(400)));
    assert!(saved_json.contains("composeInputState"));
    let consumed = invoke_draft(
        session,
        scope.clone(),
        json!({
            "op":"consume","operationID":"61000000-0000-4000-8000-000000000002","expectedRevision":1,"atMilliseconds":2,"draftID":id
        }),
    );
    assert_eq!(consumed["ok"], true, "{consumed}");
    let late = invoke_draft(
        session,
        scope.clone(),
        json!({
            "op":"save","operationID":"61000000-0000-4000-8000-000000000003","expectedRevision":1,"atMilliseconds":3,"document":document
        }),
    );
    assert!(
        matches!(
            late["error"]["code"].as_str(),
            Some("conflict" | "stale_draft")
        ),
        "{late}"
    );
    assert_eq!(
        invoke(json!({"op":"messaging_draft_close","session":session}))["ok"],
        true
    );
    let reopened =
        invoke(json!({"op":"messaging_draft_open","path":fixture.database(),"context":context}));
    let second = reopened["result"]["session"].as_u64().unwrap();
    let read = invoke_draft(second, scope, json!({"op":"read"}));
    let result: Value =
        serde_json::from_str(read["result"]["result_json"].as_str().unwrap()).unwrap();
    assert_eq!(result["revision"], 2);
    assert!(result["draft"].is_null());
    let denied = invoke_draft(
        second,
        json!({"accountID":"other","actorID":"self","chatID":"chat"}),
        json!({"op":"read"}),
    );
    assert_eq!(denied["error"]["code"], "permission_denied");
    assert_eq!(
        invoke(json!({"op":"messaging_draft_close","session":second}))["ok"],
        true
    );
}

#[test]
fn invalid_handles_never_alias_pointers_or_open_an_account() {
    let _registry = TEST_REGISTRY.lock().unwrap();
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
    let _registry = TEST_REGISTRY.lock().unwrap();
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
    let _registry = TEST_REGISTRY.lock().unwrap();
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
    let _registry = TEST_REGISTRY.lock().unwrap();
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

#[test]
fn full_document_api_preserves_identity_and_rejects_cross_protocol_handles() {
    let _registry = TEST_REGISTRY.lock().unwrap();
    use nexus_core::feed::document::{Context, DocumentState};
    let fixture = Fixture::new();
    let context = Context {
        account_id: "аккаунт / café".into(),
        user_id: "owner".into(),
        display_name: "Я".into(),
        roles: vec![],
    };
    let seed = DocumentState::empty(
        context.clone(),
        "7C8BCA93-B726-40B0-89BA-977545A14ADB",
        vec![],
    )
    .unwrap()
    .legacy_json()
    .unwrap();
    let open = json!({"op":"document_open","path":fixture.database(),"context":context,"seed":String::from_utf8(seed).unwrap()});
    let opened = invoke(open.clone());
    assert_eq!(opened["ok"], true, "{opened}");
    let session = opened["result"]["session"].as_u64().unwrap();
    assert_eq!(
        invoke(json!({"op":"read","session":session}))["error"]["code"],
        "session_closed"
    );
    let snapshot =
        invoke(json!({"op":"document_call","session":session,"command":{"op":"snapshot"}}));
    assert_eq!(
        snapshot["result"]["value"]["draft"]["id"],
        "7C8BCA93-B726-40B0-89BA-977545A14ADB"
    );
    let remembered = invoke(
        json!({"op":"document_call","session":session,"command":{"op":"perform","action":{"kind":"remember_search","text":"Rust"}}}),
    );
    assert_eq!(remembered["ok"], true, "{remembered}");
    assert_eq!(
        remembered["result"]["value"]["preferences"]["recentSearches"],
        json!(["Rust"])
    );
    let rejected = invoke(
        json!({"op":"document_call","session":session,"command":{"op":"perform","action":{"kind":"grant_role","userID":"other","role":"administrator"},"ids":{"id":"6EC41ECD-3E66-4A80-A131-F31E08532F9C","auditID":"7A1B9989-9EFD-4A2A-8121-94BD49EF8A61"},"now":1}}),
    );
    assert_eq!(rejected["error"]["code"], "permission_denied");
    assert_eq!(
        invoke(json!({"op":"document_close","session":session}))["ok"],
        true
    );
    assert_eq!(
        invoke(json!({"op":"document_call","session":session,"command":{"op":"snapshot"}}))["error"]
            ["code"],
        "session_closed"
    );
    let reopened = invoke(open);
    assert_eq!(reopened["ok"], true, "{reopened}");
    let session = reopened["result"]["session"].as_u64().unwrap();
    let restored =
        invoke(json!({"op":"document_call","session":session,"command":{"op":"snapshot"}}));
    assert_eq!(
        restored["result"]["value"]["preferences"]["recentSearches"],
        json!(["Rust"])
    );
    assert_eq!(
        invoke(json!({"op":"document_close","session":session}))["ok"],
        true
    );
}

#[test]
fn native_outbox_abi_links_real_history_and_rejects_unverified_delivery() {
    native_outbox_abi_fixture(false);
}

#[test]
fn native_outbox_dispatch_admission_abi_is_exact_strict_and_single_use() {
    native_outbox_abi_fixture(true);
}

fn native_outbox_abi_fixture(dispatch: bool) {
    use nexus_core::storage::native_history::{Change, Chunk, DraftCursor, Manifest};
    let _registry = TEST_REGISTRY.lock().unwrap();
    let fixture = Fixture::new();
    let source = "4602B386-39E0-44A4-9B2C-FF22AEE8AF6D";
    let epoch = "AC6810CB-F8F5-49CD-9204-992C22A25278";
    let context = json!({"accountID":"native-outbox","actorID":"self"});
    let h = invoke(
        json!({"op":"messaging_native_history_open","path":fixture.database(),"context":context,"source_id":source,"source_epoch":epoch,"tables":["t11","t4","t7"],"acknowledged_cursor":null}),
    );
    assert_eq!(h["ok"], true, "{h}");
    let history = h["result"]["session"].as_u64().unwrap();
    let open = json!({"op":"messaging_native_outbox_open","path":fixture.0.join("queue.sqlite"),"context":context,"source_id":source,"source_epoch":epoch,"acknowledged_cursor":null});
    let mut omitted = open.clone();
    omitted
        .as_object_mut()
        .unwrap()
        .remove("acknowledged_cursor");
    assert_eq!(invoke(omitted)["ok"], false);
    let o = invoke(open.clone());
    assert_eq!(o["ok"], true, "{o}");
    let outbox = o["result"]["session"].as_u64().unwrap();
    let status: Value = serde_json::from_str(o["result"]["result_json"].as_str().unwrap()).unwrap();
    assert_eq!(status["authority"], "rust-candidate-ledger");
    assert_eq!(status["networkAuthorized"], false);
    let cursor =
        store_result(json!({"op":"messaging_native_history_status","session":history}))["cursor"]
            .clone();
    let zero=store_result(json!({"op":"messaging_native_outbox_prepare","session":outbox,"history_session":history,"expected_cursor":cursor,"expected_draft_cursor":null}))["receipt"].clone();
    store_result(
        json!({"op":"messaging_native_outbox_commit","session":outbox,"receipt_json":zero.to_string()}),
    );
    let draft = DraftCursor {
        source_id: source.into(),
        last_sequence: 0,
        last_event_id: None,
        last_fingerprint: None,
    };
    // namespace=0, message=1, peer=2, timestamp=3. Values preserve native bytes.
    let mut chunk = Chunk {
        manifest: Manifest {
            source_id: source.into(),
            source_epoch: epoch.into(),
            sequence: 1,
            transaction_id: format!("{epoch}:1"),
            kind: "baseline".into(),
            previous_sequence: 0,
            previous_transaction_id: None,
            previous_fingerprint: None,
            tables: vec!["t11".into(), "t4".into(), "t7".into()],
            draft_before: draft.clone(),
            draft_after: draft.clone(),
            chunk_count: 1,
            transaction_fingerprint: "0".repeat(64),
        },
        chunk_index: 0,
        chunk_fingerprint: String::new(),
        changes: vec![
            Change {
                table: "t11".into(),
                key_base64: "AAAAAAAAAAEAAAAAAAAAAg==".into(),
                before_base64: None,
                after_base64: Some(String::new()),
            },
            Change {
                table: "t4".into(),
                key_base64: "AAAAAAAAAAIAAAAAAAAAAQ==".into(),
                before_base64: None,
                after_base64: Some("AAMAAAA=".into()),
            },
            Change {
                table: "t7".into(),
                key_base64: "AAAAAAAAAAIAAAAAAAAAAwAAAAE=".into(),
                before_base64: None,
                after_base64: Some("b3BhcXVlIG1lZGlh".into()),
            },
        ],
    };
    chunk.chunk_fingerprint = chunk.fingerprint();
    chunk.manifest.transaction_fingerprint = chunk
        .manifest
        .fingerprint(&[chunk.chunk_fingerprint.clone()]);
    let cursor=store_result(json!({"op":"messaging_native_history_apply_chunk","session":history,"chunk_json":chunk.to_value().to_string()}))["cursor"].clone();
    let prepare = json!({"op":"messaging_native_outbox_prepare","session":outbox,"history_session":history,"expected_cursor":cursor,"expected_draft_cursor":draft});
    let receipt = store_result(prepare.clone())["receipt"].clone();
    assert_eq!(receipt["candidateCount"], 1);
    let mut wrong = prepare.clone();
    wrong["history_session"] = json!(outbox);
    assert_eq!(invoke(wrong)["error"]["code"], "session_closed");
    let commit = store_result(
        json!({"op":"messaging_native_outbox_commit","session":outbox,"receipt_json":receipt.to_string()}),
    );
    assert_eq!(commit["queueCount"], 1);
    assert_eq!(commit["replayed"], false);
    let page = store_result(
        json!({"op":"messaging_native_outbox_page","session":outbox,"expected_cursor":receipt,"after_queue_key":null,"limit":1}),
    );
    let candidate = page["records"][0]["candidateID"].clone();
    assert_eq!(
        page["records"][0]["queueKeyBase64"],
        chunk.changes[0].key_base64
    );
    let payload = store_result(
        json!({"op":"messaging_native_outbox_candidate","session":outbox,"candidate_id":candidate}),
    );
    assert_eq!(
        payload["payload"]["native"]["historyPayloadBase64"],
        "b3BhcXVlIG1lZGlh"
    );
    let request = json!({"operationID":"claim","candidateID":candidate,"ownerGeneration":commit["ownerGeneration"],"expectedRevision":page["records"][0]["revision"],"control":{"action":"claim"}});
    let admission = json!({"operationID":"native-initial-start","candidateID":candidate,
        "ownerGeneration":commit["ownerGeneration"], "expectedRevision":page["records"][0]["revision"],
        "expectedCursor":receipt, "native":payload["payload"]["native"]});
    if dispatch {
        let dispatch_call = |command: &Value| json!({"op":"messaging_native_outbox_dispatch_admit","session":outbox,"command_json":command.to_string()});
        for missing in [
            "operationID",
            "candidateID",
            "ownerGeneration",
            "expectedRevision",
            "expectedCursor",
            "native",
        ] {
            let mut invalid = admission.clone();
            invalid.as_object_mut().unwrap().remove(missing);
            assert_eq!(invoke(dispatch_call(&invalid))["ok"], false, "{missing}");
        }
        for field in [
            "queueKeyBase64",
            "queuePayloadBase64",
            "indexKeyBase64",
            "indexPayloadBase64",
            "historyKeyBase64",
            "historyPayloadBase64",
        ] {
            let mut invalid = admission.clone();
            invalid["native"][field] = json!("Y2hhbmdlZA==");
            assert_eq!(
                invoke(dispatch_call(&invalid))["error"]["code"],
                "conflict",
                "{field}"
            );
        }
        for field in ["dispatchAuthorized", "networkAuthorized", "verified"] {
            let mut forged = admission.clone();
            forged[field] = json!(true);
            assert_eq!(
                invoke(dispatch_call(&forged))["error"]["code"],
                "invalid_input"
            );
        }
        let mut invalid = admission.clone();
        invalid["native"]["unverifiedExtra"] = json!(true);
        assert_eq!(
            invoke(dispatch_call(&invalid))["error"]["code"],
            "invalid_input"
        );
        let duplicate = admission.to_string().replacen(
            "\"native\":{",
            "\"native\":{\"queueKeyBase64\":\"duplicate\",",
            1,
        );
        assert_eq!(
            invoke(
                json!({"op":"messaging_native_outbox_dispatch_admit","session":outbox,"command_json":duplicate})
            )["error"]["code"],
            "invalid_input"
        );
        let first = store_result(dispatch_call(&admission));
        assert_eq!(first["dispatchAuthorized"], true);
        assert_eq!(first["networkAuthorized"], false);
        assert_eq!(first["reason"], "admitted");
        assert_eq!(
            first["attempt"]["ownerGeneration"],
            commit["ownerGeneration"]
        );
        let replay = store_result(dispatch_call(&admission));
        assert_eq!(replay["dispatchAuthorized"], false);
        assert_eq!(replay["reason"], "already_admitted");
        assert_eq!(replay["attempt"], first["attempt"]);
        // The generic bookkeeping endpoint must not mint dispatch grants.
        let mut forged = request.clone();
        forged["control"] = json!({"action":"dispatchAdmit", "expected_cursor":receipt, "native_fingerprint":"f".repeat(64)});
        assert_eq!(
            invoke(
                json!({"op":"messaging_native_outbox_control","session":outbox,"command_json":forged.to_string()})
            )["error"]["code"],
            "invalid_input"
        );
    } else {
        let claim = store_result(
            json!({"op":"messaging_native_outbox_control","session":outbox,"command_json":request.to_string()}),
        );
        assert_eq!(claim["current"]["state"], "inFlight");
        assert_eq!(claim["networkAuthorized"], false);
    }
    let mut fake = request.clone();
    fake["control"] = json!({"action":"accepted","verified":true,"serverID":"invented"});
    assert_eq!(
        invoke(
            json!({"op":"messaging_native_outbox_control","session":outbox,"command_json":fake.to_string()})
        )["ok"],
        false
    );
    let duplicate = "{\"operationID\":\"a\",\"operationID\":\"b\"}";
    assert_eq!(
        invoke(
            json!({"op":"messaging_native_outbox_control","session":outbox,"command_json":duplicate})
        )["ok"],
        false
    );
    assert_eq!(
        invoke(json!({"op":"messaging_native_outbox_close","session":outbox}))["ok"],
        true
    );
    let mut reopen = open;
    reopen["acknowledged_cursor"] = receipt;
    let o = invoke(reopen.clone());
    assert_eq!(o["ok"], true, "{o}");
    let outbox = o["result"]["session"].as_u64().unwrap();
    let recovered = store_result(
        json!({"op":"messaging_native_outbox_candidate","session":outbox,"candidate_id":candidate}),
    );
    assert_eq!(recovered["control"]["state"], "awaitingReconciliation");
    if dispatch {
        assert_eq!(
            invoke(
                json!({"op":"messaging_native_outbox_dispatch_admit","session":outbox,"command_json":admission.to_string()})
            )["error"]["code"],
            "stale_attempt"
        );
        let mut after_restart = admission;
        after_restart["operationID"] = json!("restart-must-not-replay");
        after_restart["ownerGeneration"] = recovered["control"]["attempt"]["ownerGeneration"]
            .as_i64()
            .map(|n| json!(n + 1))
            .unwrap();
        after_restart["expectedRevision"] = recovered["control"]["revision"].clone();
        let denied = store_result(
            json!({"op":"messaging_native_outbox_dispatch_admit","session":outbox,"command_json":after_restart.to_string()}),
        );
        assert_eq!(denied["dispatchAuthorized"], false);
        assert_eq!(denied["reason"], "previously_admitted");
        assert_eq!(denied["attempt"], Value::Null);
    }
    invoke(json!({"op":"messaging_native_outbox_close","session":outbox}));
    fs::remove_file(fixture.0.join("queue.sqlite")).unwrap();
    assert_eq!(invoke(reopen)["error"]["code"], "conflict");
    assert!(!fixture.0.join("queue.sqlite").exists());
    invoke(json!({"op":"messaging_native_history_close","session":history}));
}
