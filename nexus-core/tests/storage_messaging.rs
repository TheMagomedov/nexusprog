use nexus_core::messaging::{draft::DraftContext, history::MessageScope};
use nexus_core::storage::messaging::{Error, MessagingRepository};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{
    fs,
    path::PathBuf,
    sync::atomic::{AtomicU64, Ordering},
};
static NEXT: AtomicU64 = AtomicU64::new(0);
const ID: &str = "11111111-1111-4111-8111-111111111111";
struct Sandbox(PathBuf);
impl Sandbox {
    fn new() -> Self {
        let root = std::env::temp_dir().join(format!(
            "nexus-history-{}-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&root).unwrap();
        Self(root)
    }
    fn path(&self) -> PathBuf {
        self.0.join("messages.sqlite")
    }
    fn open(&self) -> MessagingRepository {
        MessagingRepository::open(self.path(), context()).unwrap()
    }
}
impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}
fn context() -> DraftContext {
    DraftContext {
        account_id: "owner-account".into(),
        actor_id: "self".into(),
    }
}
fn scope(thread: Option<&str>) -> MessageScope {
    MessageScope {
        account_id: context().account_id,
        actor_id: context().actor_id,
        chat_id: "peer:90000001".into(),
        thread_id: thread.map(str::to_owned),
        lane: "regular".into(),
    }
}
fn draft() -> Value {
    json!({"id":ID,"text":"A😀B","composeInputState":{"content":{"blocks":[{"kind":"table","rows":[]}]}},"future":{"v":1}})
}
fn message(key: &str, thread: Option<&str>, id: i64) -> Value {
    json!({"accountID":context().account_id,"actorID":context().actor_id,"chatID":scope(None).chat_id,"threadID":thread,"lane":"regular","messageKey":key,"clientID":format!("client:{key}"),"order":{"timestamp":1000,"namespace":0,"id":id},"content":{"text":"A😀B","entities":[{"type":"bold","offset":1,"length":2}]},"attributes":[{"type":"future","opaqueEncoding":"AAEC"}],"source":{"flags":123,"unknown":"keep exact"}})
}
fn save(repo: &mut MessagingRepository, thread: Option<&str>) {
    repo.draft_execute(&scope(thread).draft_scope(),json!({"op":"save","operationID":"initial","expectedRevision":0,"atMilliseconds":1,"document":draft()})).unwrap();
}
fn enqueue(
    repo: &mut MessagingRepository,
    thread: Option<&str>,
    op: &str,
    key: &str,
    id: i64,
) -> Value {
    repo.enqueue_from_draft(
        &scope(thread),
        op,
        1,
        ID,
        10,
        vec![message(key, thread, id)],
    )
    .unwrap()
}

#[test]
fn draft_history_and_queue_commit_together_and_replay_after_restart() {
    let s = Sandbox::new();
    let mut repo = s.open();
    save(&mut repo, None);
    let result = enqueue(&mut repo, None, "send", "m1", 1);
    assert!(
        repo.draft_execute(&scope(None).draft_scope(), json!({"op":"read"}))
            .unwrap()["draft"]
            .is_null()
    );
    assert_eq!(
        repo.history(&scope(None), None, 20).unwrap()["messages"],
        json!([message("m1", None, 1)])
    );
    assert_eq!(
        repo.outbox_page(None, 200).unwrap()["records"][0]["state"],
        "queued"
    );
    drop(repo);
    let mut repo = s.open();
    assert_eq!(enqueue(&mut repo, None, "send", "m1", 1), result);
    assert_eq!(
        repo.outbox_page(None, 200).unwrap()["records"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    assert!(
        repo.enqueue_from_draft(
            &scope(None),
            "send",
            1,
            ID,
            10,
            vec![message("changed", None, 1)]
        )
        .is_err()
    );
}

#[test]
fn queue_failure_keeps_draft_and_rolls_back_all_message_rows() {
    let s = Sandbox::new();
    let mut repo = s.open();
    save(&mut repo, None);
    let external = rusqlite::Connection::open(s.path()).unwrap();
    external.execute_batch("CREATE TRIGGER reject_queue BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT,'injected'); END;").unwrap();
    assert!(
        repo.enqueue_from_draft(
            &scope(None),
            "send",
            1,
            ID,
            10,
            vec![message("m1", None, 1)]
        )
        .is_err()
    );
    assert!(repo.requires_reload());
    external
        .execute_batch("DROP TRIGGER reject_queue;")
        .unwrap();
    repo.reload().unwrap();
    assert_eq!(
        repo.history(&scope(None), None, 10).unwrap()["messages"],
        json!([])
    );
    assert!(
        repo.outbox_page(None, 200).unwrap()["records"]
            .as_array()
            .unwrap()
            .is_empty()
    );
    assert_eq!(
        repo.draft_execute(&scope(None).draft_scope(), json!({"op":"read"}))
            .unwrap()["draft"],
        draft()
    );
    enqueue(&mut repo, None, "send", "m1", 1);
}

#[test]
fn parent_timeline_includes_thread_messages_and_cursor_is_scoped() {
    let s = Sandbox::new();
    let mut repo = s.open();
    save(&mut repo, None);
    enqueue(&mut repo, None, "a", "a", 1);
    save(&mut repo, Some("topic"));
    enqueue(&mut repo, Some("topic"), "b", "b", 2);
    let first = repo.history(&scope(None), None, 1).unwrap();
    assert_eq!(first["messages"][0]["messageKey"], "a");
    let second = repo
        .history(&scope(None), Some(&first["nextCursor"]), 1)
        .unwrap();
    assert_eq!(second["messages"][0]["messageKey"], "b");
    assert_eq!(
        repo.history(&scope(Some("topic")), None, 10).unwrap()["messages"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    assert!(
        repo.history(&scope(Some("topic")), Some(&first["nextCursor"]), 1)
            .is_err()
    );
    let mut foreign = scope(None);
    foreign.actor_id = "other".into();
    assert!(repo.history(&foreign, None, 10).is_err());
}

#[test]
fn restart_fences_uncertain_send_and_old_receipt_is_not_send_authority() {
    let s = Sandbox::new();
    let mut repo = s.open();
    save(&mut repo, None);
    enqueue(&mut repo, None, "enqueue", "m1", 1);
    let claim =
        json!({"op":"begin_attempt","expectedRevision":0,"atMilliseconds":20,"token":"attempt-1"});
    let sent = repo
        .outbox_execute(&scope(None), "m1", "claim", claim.clone())
        .unwrap();
    assert_eq!(sent["outbox"]["state"], "in_flight");
    drop(repo);
    let mut repo = s.open();
    assert_eq!(
        repo.outbox_page(None, 200).unwrap()["records"][0]["state"],
        "awaiting_reconciliation"
    );
    let replay = repo
        .outbox_execute(&scope(None), "m1", "claim", claim)
        .unwrap();
    assert_eq!(replay["replayed"], true);
    assert_eq!(replay["networkAuthorized"], false);
    assert_eq!(replay["currentOutbox"]["state"], "awaiting_reconciliation");
    let accepted=repo.outbox_execute(&scope(None),"m1","ack",json!({"op":"accepted","expectedRevision":2,"atMilliseconds":30,"generation":1,"token":"attempt-1","serverID":"server:1","evidence":{"ack":"verified"}})).unwrap();
    assert_eq!(accepted["outbox"]["state"], "accepted");
    let history = repo.history(&scope(None), None, 1).unwrap();
    assert_eq!(history["messages"][0]["messageKey"], "m1");
    assert_eq!(history["messages"][0]["serverID"], "server:1");
    assert!(history["messages"][0].get("delivered").is_none());
}

fn hash(bytes: &[u8]) -> String {
    Sha256::digest(bytes)
        .iter()
        .map(|v| format!("{v:02x}"))
        .collect()
}
fn package(s: &Sandbox, bad: bool) -> PathBuf {
    let input = s.0.join("input");
    fs::create_dir(&input).unwrap();
    let docs = if bad {
        vec![message("m1", None, 1), message("m1", None, 1)]
    } else {
        vec![message("m1", None, 1), message("m2", Some("topic"), 2)]
    };
    let mut files = Vec::new();
    for (kind, records) in [
        ("messages", docs),
        (
            "drafts",
            vec![
                json!({"scope":scope(None).draft_scope(),"document":draft(),"source":{"raw":"AAEC"}}),
            ],
        ),
        (
            "pending",
            vec![json!({"messageKey":"m1","source":{"unsent":true,"bytes":"AQID"}})],
        ),
        (
            "rawTables",
            vec![json!({"table":7,"key":"AA==","value":"AQ==","future":{"v":1}})],
        ),
        (
            "resources",
            vec![json!({"resourceID":"media-1","status":"available","mediaPath":"media.bin"})],
        ),
    ] {
        let path = format!("{kind}.ndjson");
        let bytes = records
            .iter()
            .map(|v| format!("{v}\n"))
            .collect::<String>()
            .into_bytes();
        fs::write(input.join(&path), &bytes).unwrap();
        files.push(json!({"kind":kind,"path":path,"bytes":bytes.len(),"sha256":hash(&bytes),"records":records.len()}));
    }
    fs::write(input.join("media.bin"), b"original media bytes").unwrap();
    files.push(json!({"kind":"media","path":"media.bin","bytes":20,"sha256":hash(b"original media bytes")}));
    let manifest = json!({"format":"nexus.messaging.export","version":1,"context":context(),"exportID":"synthetic","capturedAtMilliseconds":100,"qualificationOnly":true,"files":files});
    fs::write(
        input.join("export.json"),
        serde_json::to_vec(&manifest).unwrap(),
    )
    .unwrap();
    input
}

#[test]
fn native_package_import_preserves_sources_media_drafts_history_and_pending() {
    let s = Sandbox::new();
    let input = package(&s, false);
    let manifest = fs::read(input.join("export.json")).unwrap();
    let raw = fs::read(input.join("rawTables.ndjson")).unwrap();
    let mut repo = s.open();
    let result = repo.import_package(&input).unwrap();
    assert_eq!(result["messages"], 2);
    assert_eq!(result["drafts"], 1);
    assert_eq!(result["pending"], 1);
    assert_eq!(result["activeWriterChanged"], false);
    assert_eq!(
        repo.outbox_page(None, 200).unwrap()["records"][0]["state"],
        "awaiting_reconciliation"
    );
    assert_eq!(
        repo.source_record(result["snapshotID"].as_str().unwrap(), "rawTables", 0)
            .unwrap()
            .unwrap(),
        raw
    );
    assert_eq!(
        repo.draft_execute(&scope(None).draft_scope(), json!({"op":"read"}))
            .unwrap()["draft"],
        draft()
    );
    let origin = s.0.join(format!("origin-{}", hash(&manifest)));
    assert_eq!(
        fs::read(origin.join("media.bin")).unwrap(),
        b"original media bytes"
    );
    assert_eq!(fs::read(input.join("export.json")).unwrap(), manifest);
    drop(repo);
    let mut repo = s.open();
    assert_eq!(repo.import_package(&input).unwrap(), result);
    assert_eq!(
        repo.history(&scope(None), None, 20).unwrap()["messages"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
}

#[test]
fn duplicate_import_rolls_back_and_tampering_does_not_overwrite_existing_data() {
    let s = Sandbox::new();
    let input = package(&s, true);
    let mut repo = s.open();
    assert!(repo.import_package(&input).is_err());
    repo.reload().unwrap();
    assert!(
        repo.history(&scope(None), None, 10).unwrap()["messages"]
            .as_array()
            .unwrap()
            .is_empty()
    );
    assert!(
        repo.outbox_page(None, 200).unwrap()["records"]
            .as_array()
            .unwrap()
            .is_empty()
    );
    assert!(
        repo.draft_execute(&scope(None).draft_scope(), json!({"op":"read"}))
            .unwrap()["draft"]
            .is_null()
    );
    let s2 = Sandbox::new();
    let input = package(&s2, false);
    let mut repo = s2.open();
    repo.import_package(&input).unwrap();
    fs::write(input.join("media.bin"), b"tampered media bytes").unwrap();
    assert!(matches!(
        repo.import_package(&input),
        Err(Error::SourceChanged)
    ));
    assert_eq!(
        repo.history(&scope(None), None, 10).unwrap()["messages"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
}

#[test]
fn foreign_databases_and_wrong_owner_stay_unchanged() {
    let s = Sandbox::new();
    let mut original = context();
    original.actor_id = "other".into();
    drop(MessagingRepository::open(s.path(), original).unwrap());
    let before = fs::read(s.path()).unwrap();
    assert!(matches!(
        MessagingRepository::open(s.path(), context()),
        Err(Error::WrongOwner)
    ));
    assert_eq!(fs::read(s.path()).unwrap(), before);
    let foreign = s.0.join("foreign.sqlite");
    let conn = rusqlite::Connection::open(&foreign).unwrap();
    conn.execute_batch("CREATE TABLE unrelated(data BLOB);")
        .unwrap();
    drop(conn);
    let before = fs::read(&foreign).unwrap();
    assert!(MessagingRepository::open(&foreign, context()).is_err());
    assert_eq!(fs::read(foreign).unwrap(), before);
}

#[test]
fn interrupted_partial_copy_resumes_but_completed_origin_is_never_repaired() {
    let s = Sandbox::new();
    let input = package(&s, false);
    let bytes = fs::read(input.join("export.json")).unwrap();
    let stem = s.0.join(format!("origin-{}", hash(&bytes)));
    let partial = stem.with_extension("partial");
    fs::create_dir(&partial).unwrap();
    fs::write(partial.join("media.bin"), b"incomplete").unwrap();
    fs::write(partial.join("export.json"), b"{incomplete").unwrap();
    let mut repo = s.open();
    repo.import_package(&input).unwrap();
    assert!(!partial.exists());
    assert_eq!(
        fs::read(stem.join("media.bin")).unwrap(),
        b"original media bytes"
    );
    fs::write(stem.join("media.bin"), b"do not overwrite evidence").unwrap();
    assert!(repo.import_package(&input).is_err());
    assert_eq!(
        fs::read(stem.join("media.bin")).unwrap(),
        b"do not overwrite evidence"
    );
}

#[test]
fn duplicate_in_message_batch_cannot_clear_draft_or_leave_first_message() {
    let s = Sandbox::new();
    let mut repo = s.open();
    save(&mut repo, None);
    let record = message("duplicate", None, 1);
    assert!(
        repo.enqueue_from_draft(
            &scope(None),
            "batch",
            1,
            ID,
            10,
            vec![record.clone(), record]
        )
        .is_err()
    );
    assert!(repo.requires_reload());
    repo.reload().unwrap();
    assert!(
        repo.history(&scope(None), None, 10).unwrap()["messages"]
            .as_array()
            .unwrap()
            .is_empty()
    );
    assert!(
        repo.outbox_page(None, 10).unwrap()["records"]
            .as_array()
            .unwrap()
            .is_empty()
    );
    assert_eq!(
        repo.draft_execute(&scope(None).draft_scope(), json!({"op":"read"}))
            .unwrap()["draft"],
        draft()
    );
}

#[test]
fn corrupt_history_index_and_stale_outbox_cursor_are_rejected() {
    let s = Sandbox::new();
    let mut repo = s.open();
    save(&mut repo, None);
    repo.enqueue_from_draft(
        &scope(None),
        "batch",
        1,
        ID,
        10,
        vec![message("a", None, 1), message("b", None, 2)],
    )
    .unwrap();
    let page = repo.outbox_page(None, 1).unwrap();
    assert_eq!(page["records"].as_array().unwrap().len(), 1);
    assert_eq!(
        repo.outbox_page(Some(&page["nextCursor"]), 1).unwrap()["records"][0]["messageKey"],
        "b"
    );
    repo.outbox_execute(
        &scope(None),
        "a",
        "cancel",
        json!({"op":"cancel","expectedRevision":0,"atMilliseconds":30}),
    )
    .unwrap();
    assert!(matches!(
        repo.outbox_page(Some(&page["nextCursor"]), 1),
        Err(Error::Conflict)
    ));
    let external = rusqlite::Connection::open(s.path()).unwrap();
    external
        .execute(
            "UPDATE messages SET timestamp=timestamp+1 WHERE message_key='a'",
            [],
        )
        .unwrap();
    assert!(matches!(
        repo.history(&scope(None), None, 10),
        Err(Error::InvalidDatabase)
    ));
}

#[test]
fn history_pages_stop_at_byte_budget_before_loading_an_entire_large_batch() {
    let s = Sandbox::new();
    let mut repo = s.open();
    save(&mut repo, None);
    let mut records = Vec::new();
    for id in 0..5 {
        let mut record = message(&format!("large-{id}"), None, id);
        record["futurePayload"] = json!("x".repeat(7 * 1024 * 1024));
        records.push(record);
    }
    repo.enqueue_from_draft(&scope(None), "large-batch", 1, ID, 10, records)
        .unwrap();
    let first = repo.history(&scope(None), None, 200).unwrap();
    assert_eq!(first["messages"].as_array().unwrap().len(), 4);
    let second = repo
        .history(&scope(None), Some(&first["nextCursor"]), 200)
        .unwrap();
    assert_eq!(second["messages"].as_array().unwrap().len(), 1);
    assert!(second["nextCursor"].is_null());
}

#[test]
fn reopen_uses_owned_origin_and_detects_missing_or_changed_recovery_media() {
    let s = Sandbox::new();
    let input = package(&s, false);
    let mut repo = s.open();
    let receipt = repo.import_package(&input).unwrap();
    drop(repo);
    fs::remove_dir_all(&input).unwrap();
    let repo = s.open();
    assert_eq!(
        repo.history(&scope(None), None, 10).unwrap()["messages"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
    drop(repo);
    let origin = s.0.join(format!(
        "origin-{}",
        receipt["snapshotID"].as_str().unwrap()
    ));
    fs::write(origin.join("media.bin"), b"broken original copy").unwrap();
    let before = fs::read(s.path()).unwrap();
    assert!(matches!(
        MessagingRepository::open(s.path(), context()),
        Err(Error::SourceChanged)
    ));
    assert_eq!(fs::read(s.path()).unwrap(), before);
}

#[test]
fn failed_origin_revalidation_fences_an_open_session_until_repaired() {
    let s = Sandbox::new();
    let input = package(&s, false);
    // Exercise durable publication with nested media directories as well.
    let mut manifest: Value =
        serde_json::from_slice(&fs::read(input.join("export.json")).unwrap()).unwrap();
    fs::create_dir_all(input.join("media/nested")).unwrap();
    fs::rename(
        input.join("media.bin"),
        input.join("media/nested/original.bin"),
    )
    .unwrap();
    for entry in manifest["files"].as_array_mut().unwrap() {
        if entry["path"] == "media.bin" {
            entry["path"] = json!("media/nested/original.bin");
        }
    }
    fs::write(
        input.join("export.json"),
        serde_json::to_vec(&manifest).unwrap(),
    )
    .unwrap();
    let mut repo = s.open();
    let receipt = repo.import_package(&input).unwrap();
    let media =
        s.0.join(format!(
            "origin-{}",
            receipt["snapshotID"].as_str().unwrap()
        ))
        .join("media/nested/original.bin");
    let original = fs::read(&media).unwrap();
    fs::write(&media, b"damaged recovery copy").unwrap();
    let before = fs::read(s.path()).unwrap();
    assert!(matches!(repo.reload(), Err(Error::SourceChanged)));
    assert!(repo.requires_reload());
    assert!(matches!(
        repo.draft_execute(&scope(None).draft_scope(), json!({"op":"read"})),
        Err(Error::ReloadRequired)
    ));
    assert!(matches!(
        repo.history(&scope(None), None, 10),
        Err(Error::ReloadRequired)
    ));
    assert_eq!(fs::read(s.path()).unwrap(), before);
    fs::write(&media, original).unwrap();
    repo.reload().unwrap();
    assert!(!repo.requires_reload());
    assert_eq!(
        repo.history(&scope(None), None, 10).unwrap()["messages"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
}
