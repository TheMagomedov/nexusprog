use nexus_core::messaging::draft::DraftContext;
use nexus_core::storage::native_journal::{Error, NativeJournalRepository, RecordScope};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};

const SOURCE: &str = "8BEF0C41-2863-44E6-9195-E7656E37D6B7";
struct Sandbox(PathBuf);
impl Sandbox {
    fn new() -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let id = NEXT.fetch_add(1, Ordering::Relaxed);
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let path =
            std::env::temp_dir().join(format!("nexus-journal-{}-{stamp}-{id}", std::process::id()));
        fs::create_dir(&path).unwrap();
        Self(path)
    }
    fn path(&self) -> PathBuf {
        self.0.join("journal.sqlite")
    }
    fn open(&self) -> NativeJournalRepository {
        NativeJournalRepository::open(self.path(), context(), SOURCE.into()).unwrap()
    }
    fn mutate(&self, sql: &str) {
        rusqlite::Connection::open(self.path())
            .unwrap()
            .execute_batch(&format!("PRAGMA foreign_keys=OFF; {sql}"))
            .unwrap();
    }
}
impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}
fn context() -> DraftContext {
    DraftContext {
        account_id: "local/90000001".into(),
        actor_id: "self".into(),
    }
}
fn scope(kind: &str, chat: &str, thread: Option<&str>) -> RecordScope {
    RecordScope {
        kind: kind.into(),
        chat_id: chat.into(),
        thread_id: thread.map(str::to_owned),
    }
}
fn chat() -> RecordScope {
    scope("chat", "9223372036854775807", None)
}
fn event(n: u64, key: &RecordScope, before: Option<&str>, after: Option<&str>) -> Value {
    json!({"sequence":n,"eventID":format!("{SOURCE}:{n}"),"kind":key.kind,"chatID":key.chat_id,"threadID":key.thread_id,"beforeBase64":before,"afterBase64":after})
}
fn apply(repo: &mut NativeJournalRepository, events: Vec<Value>) -> Result<Value, Error> {
    repo.apply_json(
        json!({"sourceID":SOURCE,"events":events})
            .to_string()
            .as_bytes(),
    )
}
fn seed(repo: &mut NativeJournalRepository) {
    apply(repo, vec![event(1, &chat(), None, Some("AAECA/8="))]).unwrap();
}

fn snapshot(repo: &mut NativeJournalRepository, cursor: &Value) -> Result<Value, Error> {
    repo.snapshot(
        cursor["lastSequence"].as_i64().unwrap(),
        cursor["lastEventID"].as_str(),
        cursor["lastFingerprint"].as_str(),
    )
}

#[test]
fn complete_snapshot_retains_scopes_initial_values_tombstones_and_reopen_identity() {
    let s = Sandbox::new();
    let mut repo = s.open();
    let empty = repo.snapshot(0, None, None).unwrap();
    assert_eq!(empty["records"], json!([]));
    assert_eq!(empty["storage"], "rust");
    assert_eq!(empty["writeIngress"], "native_commit_journal");
    assert_eq!(empty["cursor"]["authority"], "native");
    assert_eq!(empty["networkAuthorized"], false);
    let thread = scope("thread", "-9223372036854775808", Some("9007199254740993"));
    let pref = scope("persistent", "чат:e\u{301}🙂", None);
    let cleared = scope("chat", "0", None);
    apply(
        &mut repo,
        vec![
            event(1, &chat(), None, Some("AAECA/8=")),
            event(2, &thread, None, Some("8J+Zgg==")),
            event(3, &pref, None, Some("")),
            event(4, &cleared, None, None),
            event(5, &chat(), Some("AAECA/8="), None),
        ],
    )
    .unwrap();
    let cursor = repo.status().unwrap();
    let value = snapshot(&mut repo, &cursor).unwrap();
    assert_eq!(
        value["records"],
        json!([
            {"kind":"chat","chatID":"0","threadID":null,"sequence":4,"initialSequence":4,"initialBase64":null,"payloadBase64":null},
            {"kind":"chat","chatID":"9223372036854775807","threadID":null,"sequence":5,"initialSequence":1,"initialBase64":"AAECA/8=","payloadBase64":null},
            {"kind":"persistent","chatID":"чат:e\u{301}🙂","threadID":null,"sequence":3,"initialSequence":3,"initialBase64":"","payloadBase64":""},
            {"kind":"thread","chatID":"-9223372036854775808","threadID":"9007199254740993","sequence":2,"initialSequence":2,"initialBase64":"8J+Zgg==","payloadBase64":"8J+Zgg=="}
        ])
    );
    assert_eq!(value["cursor"], cursor);
    // Independent UTF-8 framing fixture, also used by the native snapshot
    // consumer: nil, empty data, combining marks and wide IDs stay distinct.
    assert_eq!(
        value["snapshotFingerprint"],
        "776eb8081ffd110bc5a38178c185df8ae48fd2e8fab9708d1957720083f64a8f"
    );
    drop(repo);
    let mut repo = s.open();
    assert_eq!(snapshot(&mut repo, &cursor).unwrap(), value);
    // Exact retry changes neither the snapshot nor its fingerprint.
    apply(&mut repo, vec![event(5, &chat(), Some("AAECA/8="), None)]).unwrap();
    assert_eq!(snapshot(&mut repo, &cursor).unwrap(), value);
}

#[test]
fn snapshot_requires_the_entire_exact_cursor_and_does_not_mutate_on_rejection() {
    let s = Sandbox::new();
    let mut repo = s.open();
    let zero = repo.status().unwrap();
    seed(&mut repo);
    let one = repo.status().unwrap();
    let before = snapshot(&mut repo, &one).unwrap();
    assert!(matches!(snapshot(&mut repo, &zero), Err(Error::Conflict)));
    assert!(matches!(
        repo.snapshot(-1, None, None),
        Err(Error::InvalidInput)
    ));
    assert!(matches!(
        repo.snapshot(0, Some("unexpected"), None),
        Err(Error::InvalidInput)
    ));
    assert!(matches!(
        repo.snapshot(1, None, one["lastFingerprint"].as_str()),
        Err(Error::InvalidInput)
    ));
    assert!(matches!(
        repo.snapshot(1, one["lastEventID"].as_str(), None),
        Err(Error::InvalidInput)
    ));
    let mut changed = one.clone();
    changed["lastFingerprint"] = json!("0".repeat(64));
    assert!(matches!(
        snapshot(&mut repo, &changed),
        Err(Error::Conflict)
    ));
    changed = one.clone();
    changed["lastEventID"] = json!("another-source:1");
    assert!(matches!(
        snapshot(&mut repo, &changed),
        Err(Error::Conflict)
    ));
    assert!(!repo.requires_reload());
    assert_eq!(snapshot(&mut repo, &one).unwrap(), before);
    apply(
        &mut repo,
        vec![event(2, &chat(), Some("AAECA/8="), Some("Yg=="))],
    )
    .unwrap();
    assert!(matches!(snapshot(&mut repo, &one), Err(Error::Conflict)));
    let two = repo.status().unwrap();
    let after = snapshot(&mut repo, &two).unwrap();
    assert_ne!(before["snapshotFingerprint"], after["snapshotFingerprint"]);
    assert_eq!(after["records"][0]["payloadBase64"], "Yg==");
    assert_eq!(after["records"][0]["initialBase64"], "AAECA/8=");
}

#[test]
fn snapshot_validates_every_record_and_fences_unrelated_corruption() {
    let s = Sandbox::new();
    let mut repo = s.open();
    seed(&mut repo);
    apply(
        &mut repo,
        vec![event(
            2,
            &scope("persistent", "other", None),
            None,
            Some("YQ=="),
        )],
    )
    .unwrap();
    let cursor = repo.status().unwrap();
    s.mutate("UPDATE records SET payload='Yg==' WHERE sequence=2");
    assert!(matches!(
        snapshot(&mut repo, &cursor),
        Err(Error::InvalidDatabase)
    ));
    assert!(repo.requires_reload());
    assert!(matches!(
        snapshot(&mut repo, &cursor),
        Err(Error::ReloadRequired)
    ));
    assert!(repo.reload().is_err());
}

#[test]
fn exact_opaque_bytes_initial_version_scopes_and_cursor_survive_reopen() {
    let s = Sandbox::new();
    let thread = scope("thread", &chat().chat_id, Some("9007199254740993"));
    let persistent = scope("persistent", "aabbcc/ru", None);
    let mut repo = s.open();
    assert_eq!(repo.status().unwrap()["lastSequence"], 0);
    assert_eq!(repo.read(&chat()).unwrap()["observed"], false);
    let first = event(1, &chat(), None, Some("AAECA/8="));
    let result = apply(
        &mut repo,
        vec![
            first.clone(),
            event(2, &thread, None, Some("8J+Zgg==")),
            event(3, &persistent, None, Some("")),
        ],
    )
    .unwrap();
    assert_eq!(result["applied"], 3);
    assert_eq!(result["ackSequence"], 3);
    assert_eq!(result["lastSequence"], 3);
    assert_eq!(result["authority"], "native");
    assert_eq!(result["networkAuthorized"], false);
    apply(
        &mut repo,
        vec![event(4, &chat(), Some("AAECA/8="), Some("eHl6"))],
    )
    .unwrap();
    drop(repo);
    let mut repo = s.open();
    let value = repo.read(&chat()).unwrap();
    assert_eq!(value["initialBase64"], "AAECA/8=");
    assert_eq!(value["afterBase64"], "eHl6");
    assert_eq!(value["sequence"], 4);
    assert_eq!(repo.read(&thread).unwrap()["afterBase64"], "8J+Zgg==");
    assert_eq!(repo.read(&persistent).unwrap()["afterBase64"], "");
    // Replaying a short old prefix returns its safe ack separately from the
    // higher global mirror cursor, so native pruning cannot skip unseen rows.
    let reply = apply(&mut repo, vec![first]).unwrap();
    assert_eq!(reply["replayed"], 1);
    assert_eq!(reply["applied"], 0);
    assert_eq!(reply["ackSequence"], 1);
    assert_eq!(reply["lastSequence"], 4);
    assert_eq!(reply["ackEventID"], format!("{SOURCE}:1"));
}

#[test]
fn nullable_and_utf8_framing_matches_platform_independent_hash_fixture() {
    let s = Sandbox::new();
    let mut repo = s.open();
    let key = scope("thread", "чат:é", Some("тема🙂"));
    let value = apply(&mut repo, vec![event(1, &key, None, Some("8J+Zgg=="))]).unwrap();
    // Framing is intentionally specified without JSON canonicalization. Byte
    // lengths differ from UTF16 lengths and the null marker differs from "".
    let fields = [
        Some(SOURCE),
        Some("1"),
        Some("8BEF0C41-2863-44E6-9195-E7656E37D6B7:1"),
        Some("thread"),
        Some("чат:é"),
        Some("тема🙂"),
        None,
        Some("8J+Zgg=="),
    ];
    let bytes = fields
        .into_iter()
        .map(|f| f.map_or_else(|| "-1:".into(), |s| format!("{}:{s}", s.len())))
        .collect::<String>();
    let expected = Sha256::digest(bytes.as_bytes())
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect::<String>();
    assert_eq!(value["lastFingerprint"], expected);
    assert_eq!(value["ackFingerprint"], expected);
}

#[test]
fn clear_is_a_durable_tombstone_and_replayed_old_save_cannot_resurrect_it() {
    let s = Sandbox::new();
    let mut repo = s.open();
    seed(&mut repo);
    let clear = event(2, &chat(), Some("AAECA/8="), None);
    apply(&mut repo, vec![clear.clone()]).unwrap();
    drop(repo);
    let mut repo = s.open();
    let saved = repo.read(&chat()).unwrap();
    assert_eq!(saved["observed"], true);
    assert!(saved["afterBase64"].is_null());
    assert_eq!(saved["initialBase64"], "AAECA/8=");
    apply(
        &mut repo,
        vec![event(1, &chat(), None, Some("AAECA/8=")), clear],
    )
    .unwrap();
    assert!(repo.read(&chat()).unwrap()["afterBase64"].is_null());
    assert!(matches!(
        apply(
            &mut repo,
            vec![event(3, &chat(), Some("AAECA/8="), Some("eHl6"))]
        ),
        Err(Error::Conflict)
    ));
    apply(&mut repo, vec![event(3, &chat(), None, Some("eHl6"))]).unwrap();
    assert_eq!(repo.read(&chat()).unwrap()["initialBase64"], "AAECA/8=");
}

#[test]
fn new_events_after_replayed_prefix_commit_atomically_and_conflict_rolls_every_row_back() {
    let s = Sandbox::new();
    let mut repo = s.open();
    seed(&mut repo);
    let first = event(1, &chat(), None, Some("AAECA/8="));
    let second = scope("thread", &chat().chat_id, Some("2"));
    let update = event(2, &chat(), Some("AAECA/8="), Some("eHl6"));
    let conflict = event(3, &second, Some("YQ=="), None);
    assert!(matches!(
        apply(&mut repo, vec![first.clone(), update.clone(), conflict]),
        Err(Error::Conflict)
    ));
    assert_eq!(repo.status().unwrap()["lastSequence"], 1);
    assert_eq!(repo.read(&chat()).unwrap()["afterBase64"], "AAECA/8=");
    assert_eq!(repo.read(&second).unwrap()["observed"], false);
    let result = apply(
        &mut repo,
        vec![first, update, event(3, &second, None, Some("YQ=="))],
    )
    .unwrap();
    assert_eq!(result["replayed"], 1);
    assert_eq!(result["applied"], 2);
}

#[test]
fn gap_reordering_and_reused_sequence_with_different_content_are_rejected() {
    let s = Sandbox::new();
    let mut repo = s.open();
    let initial = event(1, &chat(), None, Some("YQ=="));
    let second = event(2, &chat(), Some("YQ=="), Some("Yg=="));
    assert!(matches!(
        apply(&mut repo, vec![second.clone()]),
        Err(Error::SequenceGap)
    ));
    assert!(matches!(
        apply(&mut repo, vec![second.clone(), initial.clone()]),
        Err(Error::SequenceGap)
    ));
    apply(&mut repo, vec![initial.clone(), second.clone()]).unwrap();
    assert!(matches!(
        apply(&mut repo, vec![event(1, &chat(), None, Some("Yw=="))]),
        Err(Error::Conflict)
    ));
    assert!(matches!(
        apply(&mut repo, vec![initial.clone(), initial]),
        Err(Error::SequenceGap)
    ));
    assert!(matches!(
        apply(
            &mut repo,
            vec![second, event(4, &chat(), Some("Yg=="), None)]
        ),
        Err(Error::SequenceGap)
    ));
    assert_eq!(repo.status().unwrap()["lastSequence"], 2);
    assert!(!repo.requires_reload());
}

#[test]
fn truncated_or_ambiguous_event_never_silently_clears_a_record() {
    let s = Sandbox::new();
    let mut repo = s.open();
    seed(&mut repo);
    let valid = event(2, &chat(), Some("AAECA/8="), None);
    for field in [
        "threadID",
        "beforeBase64",
        "afterBase64",
        "eventID",
        "sequence",
        "kind",
        "chatID",
    ] {
        let mut incomplete = valid.clone();
        incomplete.as_object_mut().unwrap().remove(field);
        assert!(
            apply(&mut repo, vec![incomplete]).is_err(),
            "missing {field}"
        );
    }
    let duplicate = format!(
        r#"{{"sourceID":"{SOURCE}","events":[{{"sequence":2,"eventID":"{SOURCE}:2","kind":"chat","chatID":"9223372036854775807","threadID":null,"beforeBase64":"AAECA/8=","afterBase64":"Yg==","afterBase64":null}}]}}"#
    );
    assert!(repo.apply_json(duplicate.as_bytes()).is_err());
    let mut unknown = valid.clone();
    unknown["newMeaning"] = json!(true);
    assert!(apply(&mut repo, vec![unknown]).is_err());
    let mut bad_id = valid;
    bad_id["eventID"] = json!(format!("{SOURCE}:1"));
    assert!(apply(&mut repo, vec![bad_id]).is_err());
    assert_eq!(repo.read(&chat()).unwrap()["afterBase64"], "AAECA/8=");
}

#[test]
fn invalid_noncanonical_base64_and_invalid_scope_are_not_repaired() {
    let s = Sandbox::new();
    let mut repo = s.open();
    for value in [
        "YQ", "YQ=", "YR==", "YWJ=", "====", "AA-_", "YQ==\n", "Y Q=", "яAAA",
    ] {
        assert!(
            matches!(
                apply(&mut repo, vec![event(1, &chat(), None, Some(value))]),
                Err(Error::InvalidInput)
            ),
            "{value:?}"
        );
    }
    for key in [
        scope("thread", "chat", None),
        scope("chat", "chat", Some("thread")),
        scope("persistent", "chat", Some("thread")),
        scope("other", "chat", None),
        scope("chat", "", None),
    ] {
        assert!(apply(&mut repo, vec![event(1, &key, None, Some(""))]).is_err());
    }
    assert_eq!(repo.status().unwrap()["lastSequence"], 0);
    apply(&mut repo, vec![event(1, &chat(), None, Some(""))]).unwrap();
    assert_eq!(repo.read(&chat()).unwrap()["afterBase64"], "");
}

#[test]
fn owner_source_and_foreign_database_are_never_rebound() {
    let s = Sandbox::new();
    let mut repo = s.open();
    seed(&mut repo);
    let mut batch = json!({"sourceID":SOURCE,"events":[event(2,&chat(),Some("AAECA/8="),None)]});
    batch["sourceID"] = json!(SOURCE.to_lowercase());
    assert!(matches!(
        repo.apply_json(batch.to_string().as_bytes()),
        Err(Error::WrongSource)
    ));
    drop(repo);
    let before = fs::read(s.path()).unwrap();
    let mut owner = context();
    owner.actor_id = "other".into();
    assert!(matches!(
        NativeJournalRepository::open(s.path(), owner, SOURCE.into()),
        Err(Error::WrongOwner)
    ));
    assert!(matches!(
        NativeJournalRepository::open(s.path(), context(), SOURCE.to_lowercase()),
        Err(Error::WrongSource)
    ));
    assert_eq!(before, fs::read(s.path()).unwrap());
    let other = Sandbox::new();
    other.mutate("CREATE TABLE private_data(content TEXT); INSERT INTO private_data VALUES ('never replace');");
    let before = fs::read(other.path()).unwrap();
    assert!(NativeJournalRepository::open(other.path(), context(), SOURCE.into()).is_err());
    assert_eq!(before, fs::read(other.path()).unwrap());
}

#[test]
fn missing_mirror_cannot_ack_a_later_source_event_after_native_pruning() {
    let s = Sandbox::new();
    let mut repo = s.open();
    let value = apply(&mut repo, vec![event(7, &chat(), Some("YQ=="), None)]);
    assert!(matches!(value, Err(Error::SequenceGap)));
    assert_eq!(repo.status().unwrap()["lastSequence"], 0);
    assert_eq!(repo.read(&chat()).unwrap()["observed"], false);
}

#[test]
fn read_and_ack_fail_on_same_length_corruption_and_failed_reload_stays_fenced() {
    for column in ["payload", "initial_payload"] {
        let s = Sandbox::new();
        let mut repo = s.open();
        seed(&mut repo);
        s.mutate(&format!("UPDATE records SET {column}='AAAAAAA=';"));
        assert!(repo.status().is_err(), "{column}");
        assert!(repo.requires_reload());
        assert!(repo.reload().is_err());
        assert!(matches!(repo.read(&chat()), Err(Error::ReloadRequired)));
        drop(repo);
        assert!(NativeJournalRepository::open(s.path(), context(), SOURCE.into()).is_err());
    }
}

#[test]
fn schema_scope_receipt_and_origin_corruption_prevent_open_or_ack() {
    for sql in [
        "UPDATE records SET scope=CAST('{}' AS BLOB);",
        "UPDATE receipts SET event_id='other';",
        "UPDATE receipts SET fingerprint=replace(fingerprint,substr(fingerprint,1,1),'z');",
        "UPDATE receipts SET fingerprint=(CASE substr(fingerprint,1,1) WHEN 'a' THEN 'b' ELSE 'a' END)||substr(fingerprint,2);",
        "UPDATE receipts SET after_hash=printf('%064d',0);",
        "UPDATE receipts SET before_hash=printf('%064d',0);",
        "UPDATE records SET initial_sequence=2;",
        "DELETE FROM records;",
        "UPDATE clock SET sequence=0;",
        "ALTER TABLE records ADD COLUMN surprise TEXT;",
    ] {
        let s = Sandbox::new();
        let mut repo = s.open();
        seed(&mut repo);
        s.mutate(sql);
        assert!(repo.status().is_err(), "{sql}");
        assert!(repo.requires_reload());
        drop(repo);
        assert!(
            NativeJournalRepository::open(s.path(), context(), SOURCE.into()).is_err(),
            "{sql}"
        );
    }
}

#[test]
fn busy_write_requires_reload_and_retries_after_release_without_losing_data() {
    let s = Sandbox::new();
    let mut repo = s.open();
    seed(&mut repo);
    let external = rusqlite::Connection::open(s.path()).unwrap();
    external.execute_batch("BEGIN IMMEDIATE").unwrap();
    let next = event(2, &chat(), Some("AAECA/8="), Some("YQ=="));
    assert!(apply(&mut repo, vec![next.clone()]).is_err());
    assert!(repo.requires_reload());
    assert!(matches!(repo.status(), Err(Error::ReloadRequired)));
    external.execute_batch("ROLLBACK").unwrap();
    repo.reload().unwrap();
    assert_eq!(repo.status().unwrap()["lastSequence"], 1);
    apply(&mut repo, vec![next]).unwrap();
    assert_eq!(repo.read(&chat()).unwrap()["afterBase64"], "YQ==");
}

#[test]
fn exclusive_ownership_and_file_replacement_are_detected() {
    let s = Sandbox::new();
    let mut repo = s.open();
    seed(&mut repo);
    assert!(NativeJournalRepository::open(s.path(), context(), SOURCE.into()).is_err());
    let retained = s.0.join("retained.sqlite");
    fs::rename(s.path(), &retained).unwrap();
    fs::copy(&retained, s.path()).unwrap();
    assert!(repo.status().is_err());
    assert!(repo.requires_reload());
    assert!(repo.reload().is_err());
    assert_eq!(fs::read(retained).unwrap(), fs::read(s.path()).unwrap());
}

#[cfg(unix)]
#[test]
fn symlink_target_is_rejected_without_changing_original_bytes() {
    use std::os::unix::fs::symlink;
    let s = Sandbox::new();
    let target = s.0.join("private.bin");
    fs::write(&target, b"private material").unwrap();
    symlink(&target, s.path()).unwrap();
    assert!(NativeJournalRepository::open(s.path(), context(), SOURCE.into()).is_err());
    assert_eq!(fs::read(target).unwrap(), b"private material");
}

#[test]
fn unicode_scope_identity_is_byte_exact_and_sequences_do_not_wrap() {
    let s = Sandbox::new();
    let mut repo = s.open();
    let composed = scope("chat", "é", None);
    let decomposed = scope("chat", "e\u{301}", None);
    apply(
        &mut repo,
        vec![
            event(1, &composed, None, Some("YQ==")),
            event(2, &decomposed, None, Some("Yg==")),
        ],
    )
    .unwrap();
    assert_eq!(repo.read(&composed).unwrap()["afterBase64"], "YQ==");
    assert_eq!(repo.read(&decomposed).unwrap()["afterBase64"], "Yg==");
    for number in [0, i64::MAX as u64 + 1, u64::MAX] {
        assert!(matches!(
            apply(&mut repo, vec![event(number, &chat(), None, Some("YQ=="))]),
            Err(Error::InvalidInput)
        ));
    }
    assert_eq!(repo.status().unwrap()["lastSequence"], 2);
}
