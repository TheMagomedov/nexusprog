use nexus_core::messaging::draft::DraftContext;
use nexus_core::storage::native_history::{
    Change, Chunk, CommittedCursor, DraftCursor, Error, MAX_CHUNK_BYTES, Manifest,
    NativeHistoryRepository, RowKey,
};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};

const SOURCE: &str = "D79E1805-F8D7-44CA-8643-444260A07D14";
const EPOCH: &str = "212510E9-B9EA-49C7-B1DA-72DE2D3D9498";
const DRAFT: &str = "AAEEBA80-8D66-407F-9B63-2A735AD71664";
struct Sandbox(PathBuf);
impl Sandbox {
    fn new() -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let n = NEXT.fetch_add(1, Ordering::Relaxed);
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let path =
            std::env::temp_dir().join(format!("nexus-history-{}-{stamp}-{n}", std::process::id()));
        fs::create_dir(&path).unwrap();
        Self(path)
    }
    fn path(&self) -> PathBuf {
        self.0.join("history.sqlite")
    }
    fn open(&self, ack: Option<CommittedCursor>) -> Result<NativeHistoryRepository, Error> {
        NativeHistoryRepository::open(
            self.path(),
            context(),
            SOURCE.into(),
            EPOCH.into(),
            tables(),
            ack,
        )
    }
    fn mutate(&self, sql: &str) {
        rusqlite::Connection::open(self.path())
            .unwrap()
            .execute_batch(sql)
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
        account_id: "local:9223372036854775807".into(),
        actor_id: "я🙂".into(),
    }
}
fn tables() -> Vec<String> {
    vec!["ft41".into(), "t2".into(), "t9".into()]
}
fn draft(n: i64) -> DraftCursor {
    DraftCursor {
        source_id: DRAFT.into(),
        last_sequence: n,
        last_event_id: if n == 0 {
            None
        } else {
            Some(format!("{DRAFT}:{n}"))
        },
        last_fingerprint: if n == 0 {
            None
        } else {
            Some(format!("{n:064x}"))
        },
    }
}
fn cursor(value: &Value) -> CommittedCursor {
    serde_json::from_value(value["cursor"].clone()).unwrap()
}
fn change(table: &str, key: &str, before: Option<&str>, after: Option<&str>) -> Change {
    Change {
        table: table.into(),
        key_base64: key.into(),
        before_base64: before.map(str::to_owned),
        after_base64: after.map(str::to_owned),
    }
}
fn chunks(
    previous: Option<&CommittedCursor>,
    before: DraftCursor,
    after: DraftCursor,
    parts: Vec<Vec<Change>>,
) -> Vec<Chunk> {
    let sequence = previous.map_or(1, |p| p.last_sequence + 1);
    let manifest = Manifest {
        source_id: SOURCE.into(),
        source_epoch: EPOCH.into(),
        sequence,
        transaction_id: format!("{EPOCH}:{sequence}"),
        kind: if sequence == 1 { "baseline" } else { "delta" }.into(),
        previous_sequence: sequence - 1,
        previous_transaction_id: previous.and_then(|p| p.last_transaction_id.clone()),
        previous_fingerprint: previous.and_then(|p| p.last_fingerprint.clone()),
        tables: tables(),
        draft_before: before,
        draft_after: after,
        chunk_count: parts.len() as i64,
        transaction_fingerprint: "0".repeat(64),
    };
    let mut result = parts
        .into_iter()
        .enumerate()
        .map(|(index, changes)| Chunk {
            manifest: manifest.clone(),
            chunk_index: index as i64,
            chunk_fingerprint: String::new(),
            changes,
        })
        .collect::<Vec<_>>();
    for chunk in &mut result {
        chunk.chunk_fingerprint = chunk.fingerprint();
    }
    let fingerprint = manifest.fingerprint(
        &result
            .iter()
            .map(|c| c.chunk_fingerprint.clone())
            .collect::<Vec<_>>(),
    );
    for chunk in &mut result {
        chunk.manifest.transaction_fingerprint = fingerprint.clone();
    }
    result
}
fn apply(repo: &mut NativeHistoryRepository, chunk: &Chunk) -> Result<Value, Error> {
    repo.apply_chunk_json(chunk.to_value().to_string().as_bytes())
}
fn baseline(repo: &mut NativeHistoryRepository) -> (CommittedCursor, Vec<Chunk>) {
    let chunks = chunks(
        None,
        draft(9),
        draft(9),
        vec![vec![
            change("t2", "//////////8=", None, Some("AP+AAg==")),
            change("t9", "AA==", None, Some("")),
        ]],
    );
    let result = apply(repo, &chunks[0]).unwrap();
    (cursor(&result), chunks)
}

#[test]
fn chunked_baseline_is_invisible_until_complete_and_resumes_after_restart() {
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    let empty = cursor(&repo.status().unwrap());
    let chunks = chunks(
        None,
        draft(9),
        draft(9),
        vec![
            vec![change("t9", "/w==", None, Some("AAECA/8="))],
            vec![
                change("ft41", "gAAAAAAAAAA=", None, Some("8J+Zgg==")),
                change("t2", "AA==", None, Some("")),
            ],
        ],
    );
    assert!(matches!(
        apply(&mut repo, &chunks[1]),
        Err(Error::SequenceGap)
    ));
    assert_eq!(repo.status().unwrap()["pending"], Value::Null);
    let staged = apply(&mut repo, &chunks[0]).unwrap();
    assert_eq!(staged["committed"], false);
    assert_eq!(staged["ackCursor"], Value::Null);
    assert_eq!(staged["pending"]["receivedChunks"], 1);
    assert_eq!(repo.page(&empty, None, 512).unwrap()["records"], json!([]));
    drop(repo);
    let mut repo = s.open(None).unwrap();
    assert_eq!(repo.status().unwrap()["pending"]["receivedChunks"], 1);
    assert_eq!(apply(&mut repo, &chunks[0]).unwrap()["replayed"], true);
    let committed = apply(&mut repo, &chunks[1]).unwrap();
    assert_eq!(committed["committed"], true);
    assert_eq!(committed["pending"], Value::Null);
    let head = cursor(&committed);
    assert_eq!(committed["ackCursor"], json!(head));
    let first = repo.page(&head, None, 1).unwrap();
    assert_eq!(first["rowCount"], 3);
    assert_eq!(first["records"][0]["table"], "ft41");
    let next: RowKey = serde_json::from_value(first["next"].clone()).unwrap();
    let second = repo.page(&head, Some(&next), 512).unwrap();
    assert_eq!(second["records"].as_array().unwrap().len(), 2);
    assert_eq!(second["next"], Value::Null);
    assert_eq!(first["snapshotFingerprint"], second["snapshotFingerprint"]);
    assert_eq!(
        first["snapshotFingerprint"],
        independent_snapshot(
            &head,
            &[
                ("ft41", "gAAAAAAAAAA=", "8J+Zgg=="),
                ("t2", "AA==", ""),
                ("t9", "/w==", "AAECA/8=")
            ]
        )
    );
    assert!(matches!(repo.page(&empty, None, 1), Err(Error::Conflict)));
    drop(repo);
    let mut repo = s.open(Some(head.clone())).unwrap();
    assert_eq!(repo.page(&head, None, 512).unwrap()["rowCount"], 3);
    assert_eq!(
        apply(&mut repo, &chunks[0]).unwrap()["ackCursor"],
        json!(head)
    );
}

fn independent_snapshot(cursor: &CommittedCursor, rows: &[(&str, &str, &str)]) -> String {
    let mut fields = vec![
        Some("NXH1.snapshot.v1".to_string()),
        Some(SOURCE.into()),
        Some(EPOCH.into()),
        Some(cursor.last_sequence.to_string()),
        cursor.last_transaction_id.clone(),
        cursor.last_fingerprint.clone(),
        Some("3".into()),
        Some("ft41".into()),
        Some("t2".into()),
        Some("t9".into()),
        Some(rows.len().to_string()),
    ];
    for (table, key, value) in rows {
        fields.extend([
            Some((*table).into()),
            Some((*key).into()),
            Some((*value).into()),
        ]);
    }
    let mut bytes = Vec::new();
    for field in fields {
        match field {
            Some(value) => bytes.extend_from_slice(format!("{}:{value}", value.len()).as_bytes()),
            None => bytes.extend_from_slice(b"-1:"),
        }
    }
    format!("{:x}", Sha256::digest(bytes))
}

#[test]
fn delta_history_rekey_and_unsent_clear_commit_together_and_replay_old_receipts() {
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    let (one, seed) = baseline(&mut repo);
    let two = chunks(
        Some(&one),
        draft(11),
        draft(12),
        vec![
            vec![change("t2", "//////////8=", Some("AP+AAg=="), None)],
            vec![
                change("t2", "AAAAAAAAAAE=", None, Some("AP+AAgM=")),
                change("t9", "AA==", Some(""), None),
            ],
        ],
    );
    apply(&mut repo, &two[0]).unwrap();
    assert_eq!(repo.page(&one, None, 512).unwrap()["rowCount"], 2);
    let committed = apply(&mut repo, &two[1]).unwrap();
    let head = cursor(&committed);
    assert_eq!(
        repo.page(&head, None, 512).unwrap()["records"],
        json!([{"table":"t2","keyBase64":"AAAAAAAAAAE=","payloadBase64":"AP+AAgM="}])
    );
    drop(repo);
    let mut repo = s.open(Some(one.clone())).unwrap();
    assert_eq!(repo.status().unwrap()["cursor"], json!(head));
    let old = apply(&mut repo, &seed[0]).unwrap();
    assert_eq!(old["cursor"], json!(head));
    assert_eq!(old["ackCursor"], json!(one));
    assert_eq!(old["replayed"], true);
    let recreate = chunks(
        Some(&head),
        draft(12),
        draft(12),
        vec![vec![change("t2", "//////////8=", None, Some("/w=="))]],
    );
    let three = cursor(&apply(&mut repo, &recreate[0]).unwrap());
    assert_eq!(repo.page(&three, None, 512).unwrap()["rowCount"], 2);
    let sql = rusqlite::Connection::open(s.path()).unwrap();
    let original: Option<String> = sql
        .query_row(
            "SELECT initial_payload FROM records WHERE table_name='t2' AND key_b64='//////////8='",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(original.as_deref(), Some("AP+AAg=="));
}

#[test]
fn wrong_before_bytes_never_publish_a_partial_transaction() {
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    let (one, _) = baseline(&mut repo);
    let snapshot = repo.page(&one, None, 512).unwrap();
    let bad = chunks(
        Some(&one),
        draft(9),
        draft(10),
        vec![
            vec![change("t2", "//////////8=", Some("AP+AAg=="), Some("AQ=="))],
            vec![change("t9", "AA==", Some("wrong"), None)],
        ],
    );
    // Invalid base64 is rejected before staging; use a canonical but stale value.
    let mut parts = bad.iter().map(|c| c.changes.clone()).collect::<Vec<_>>();
    parts[1][0].before_base64 = Some("AA==".into());
    let bad = chunks(Some(&one), draft(9), draft(10), parts);
    apply(&mut repo, &bad[0]).unwrap();
    assert!(matches!(apply(&mut repo, &bad[1]), Err(Error::Conflict)));
    assert_eq!(repo.page(&one, None, 512).unwrap(), snapshot);
    assert_eq!(repo.status().unwrap()["pending"]["receivedChunks"], 1);
    drop(repo);
    let mut repo = s.open(Some(one.clone())).unwrap();
    assert_eq!(repo.page(&one, None, 512).unwrap(), snapshot);
}

#[test]
fn duplicates_unknown_fields_missing_nulls_and_changed_witnesses_are_rejected() {
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    let (head, seed) = baseline(&mut repo);
    for field in [
        "previousTransactionID",
        "previousFingerprint",
        "draftBefore",
    ] {
        let mut value = seed[0].to_value();
        value.as_object_mut().unwrap().remove(field);
        assert!(matches!(
            repo.apply_chunk_json(value.to_string().as_bytes()),
            Err(Error::InvalidInput)
        ));
    }
    let mut extra = seed[0].to_value();
    extra["nativeAuthority"] = json!(true);
    assert!(matches!(
        repo.apply_chunk_json(extra.to_string().as_bytes()),
        Err(Error::InvalidInput)
    ));
    let raw = seed[0].to_value().to_string().replacen(
        "\"sequence\":1",
        "\"sequence\":1,\"sequ\\u0065nce\":1",
        1,
    );
    assert!(matches!(
        repo.apply_chunk_json(raw.as_bytes()),
        Err(Error::InvalidInput)
    ));
    let mut wrong = head.clone();
    wrong.last_fingerprint = Some("0".repeat(64));
    assert!(matches!(repo.page(&wrong, None, 1), Err(Error::Conflict)));
    let changed = chunks(Some(&head), draft(8), draft(10), vec![vec![]]);
    assert!(matches!(
        apply(&mut repo, &changed[0]),
        Err(Error::Conflict)
    ));
    let repeated = chunks(
        Some(&head),
        draft(9),
        draft(9),
        vec![
            vec![change("t2", "AA==", None, Some("AQ=="))],
            vec![change("t2", "AA==", Some("AQ=="), Some("Ag=="))],
        ],
    );
    apply(&mut repo, &repeated[0]).unwrap();
    assert!(matches!(
        apply(&mut repo, &repeated[1]),
        Err(Error::Conflict)
    ));
    assert_eq!(repo.status().unwrap()["cursor"], json!(head));
}

#[test]
fn missing_behind_foreign_and_damaged_stores_cannot_acknowledge_or_bootstrap() {
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    let (head, _) = baseline(&mut repo);
    drop(repo);
    let absent = Sandbox::new();
    assert!(matches!(
        absent.open(Some(head.clone())),
        Err(Error::Conflict)
    ));
    let zero = Sandbox::new();
    drop(zero.open(None).unwrap());
    assert!(matches!(
        zero.open(Some(head.clone())),
        Err(Error::Conflict)
    ));
    let mut wrong = head.clone();
    wrong.last_fingerprint = Some("0".repeat(64));
    assert!(matches!(s.open(Some(wrong)), Err(Error::Conflict)));
    let mut owner = context();
    owner.actor_id = "other".into();
    assert!(matches!(
        NativeHistoryRepository::open(s.path(), owner, SOURCE.into(), EPOCH.into(), tables(), None),
        Err(Error::WrongOwner)
    ));
    s.mutate("UPDATE records SET payload='AQ==' WHERE table_name='t2'");
    assert!(matches!(s.open(Some(head)), Err(Error::InvalidDatabase)));
}

#[test]
fn acknowledged_open_never_creates_missing_or_truncates_existing_files() {
    let source = Sandbox::new();
    let mut repo = source.open(None).unwrap();
    let (head, _) = baseline(&mut repo);
    drop(repo);

    let absent = Sandbox::new();
    for _ in 0..2 {
        assert!(matches!(
            absent.open(Some(head.clone())),
            Err(Error::Conflict)
        ));
        assert!(!absent.path().exists());
        assert_eq!(fs::read_dir(&absent.0).unwrap().count(), 0);
    }
    for contents in [b"".as_slice(), b"foreign non-SQLite data\0\xff"] {
        let existing = Sandbox::new();
        fs::write(existing.path(), contents).unwrap();
        assert!(existing.open(Some(head.clone())).is_err());
        assert_eq!(fs::read(existing.path()).unwrap(), contents);
    }
    let behind = Sandbox::new();
    drop(behind.open(None).unwrap());
    let original = fs::read(behind.path()).unwrap();
    assert!(matches!(
        behind.open(Some(head.clone())),
        Err(Error::Conflict)
    ));
    assert_eq!(fs::read(behind.path()).unwrap(), original);
    let original = fs::read(source.path()).unwrap();
    drop(source.open(Some(head)).unwrap());
    assert_eq!(fs::read(source.path()).unwrap(), original);
}

#[test]
fn corruption_in_staged_and_retained_chunks_and_missing_tombstones_fails_closed() {
    for sql in [
        "UPDATE chunks SET fingerprint=printf('%064d',0)",
        "DELETE FROM events",
        "DELETE FROM records",
        "UPDATE transactions SET fingerprint=printf('%064d',0)",
        "UPDATE transactions SET manifest=zeroblob(65537)",
    ] {
        let s = Sandbox::new();
        let mut repo = s.open(None).unwrap();
        baseline(&mut repo);
        s.mutate(sql);
        assert!(repo.status().is_err(), "{sql}");
        assert!(repo.requires_reload());
        assert!(matches!(repo.status(), Err(Error::ReloadRequired)));
    }
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    let parts = chunks(
        None,
        draft(0),
        draft(0),
        vec![vec![change("t2", "AA==", None, Some("AQ=="))], vec![]],
    );
    apply(&mut repo, &parts[0]).unwrap();
    s.mutate("DELETE FROM pending_keys");
    assert!(repo.status().is_err());
    drop(repo);
    assert!(s.open(None).is_err());
}

#[test]
fn bounds_and_noncanonical_bytes_fail_without_partial_state() {
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    for value in ["AB==", "A===", "A", "_w=="] {
        let bad = chunks(
            None,
            draft(0),
            draft(0),
            vec![vec![change("t2", "AA==", None, Some(value))]],
        );
        assert!(matches!(
            apply(&mut repo, &bad[0]),
            Err(Error::InvalidInput)
        ));
    }
    let mut too_big = vec![b' '; MAX_CHUNK_BYTES + 1];
    too_big[0] = b'{';
    assert!(matches!(
        repo.apply_chunk_json(&too_big),
        Err(Error::SnapshotTooLarge)
    ));
    drop(too_big);
    let key = "AAAA".repeat((1024 * 1024) / 3 + 1);
    let bad = chunks(
        None,
        draft(0),
        draft(0),
        vec![vec![change("t2", &key, None, Some(""))]],
    );
    assert!(matches!(
        apply(&mut repo, &bad[0]),
        Err(Error::InvalidInput)
    ));
    let state = repo.status().unwrap();
    assert_eq!(state["cursor"]["lastSequence"], 0);
    assert_eq!(state["pending"], Value::Null);
    let empty = cursor(&state);
    assert!(matches!(
        repo.page(&empty, None, 0),
        Err(Error::InvalidInput)
    ));
    assert!(matches!(
        repo.page(&empty, None, 513),
        Err(Error::InvalidInput)
    ));
}

#[test]
fn nxm1_nxj1_and_replaced_live_files_are_never_rebound_or_rewritten() {
    use nexus_core::storage::messaging::MessagingRepository;
    use nexus_core::storage::native_journal::NativeJournalRepository;
    for old in [0, 1] {
        let s = Sandbox::new();
        if old == 0 {
            drop(MessagingRepository::open(s.path(), context()).unwrap());
        } else {
            drop(NativeJournalRepository::open(s.path(), context(), SOURCE.into()).unwrap());
        }
        let before = fs::read(s.path()).unwrap();
        assert!(s.open(None).is_err());
        assert_eq!(fs::read(s.path()).unwrap(), before);
    }
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    baseline(&mut repo);
    assert!(s.open(None).is_err());
    let saved = s.0.join("saved.sqlite");
    fs::rename(s.path(), &saved).unwrap();
    fs::write(s.path(), b"replacement").unwrap();
    assert!(repo.status().is_err());
    assert!(repo.requires_reload());
    assert_eq!(fs::read(s.path()).unwrap(), b"replacement");
    fs::remove_file(s.path()).unwrap();
    fs::rename(saved, s.path()).unwrap();
    repo.reload().unwrap();
    assert_eq!(repo.status().unwrap()["cursor"]["lastSequence"], 1);
}

#[test]
fn byte_bounded_pages_use_explicit_continuation_and_keep_every_large_row() {
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    let payload = "AAAA".repeat((8 * 1024 * 1024) / 3);
    let chunks = chunks(
        None,
        draft(0),
        draft(0),
        ["AA==", "AQ==", "Ag=="]
            .into_iter()
            .map(|key| vec![change("t2", key, None, Some(&payload))])
            .collect(),
    );
    for chunk in &chunks {
        apply(&mut repo, chunk).unwrap();
    }
    let head = cursor(&repo.status().unwrap());
    let first = repo.page(&head, None, 512).unwrap();
    assert!(first.to_string().len() <= MAX_CHUNK_BYTES);
    assert_eq!(first["rowCount"], 3);
    assert_eq!(first["records"].as_array().unwrap().len(), 2);
    let after: RowKey = serde_json::from_value(first["next"].clone()).unwrap();
    let second = repo.page(&head, Some(&after), 512).unwrap();
    assert_eq!(second["records"].as_array().unwrap().len(), 1);
    assert_eq!(second["next"], Value::Null);
    assert_eq!(first["snapshotFingerprint"], second["snapshotFingerprint"]);
    for page in [&first, &second] {
        for row in page["records"].as_array().unwrap() {
            assert_eq!(row["payloadBase64"].as_str(), Some(payload.as_str()));
        }
    }
}
