use nexus_core::messaging::draft::DraftContext;
use nexus_core::storage::native_history::{
    Change, Chunk, CommittedCursor, DraftCursor, Error, MAX_CHUNK_BYTES, Manifest,
    NativeHistoryRepository, NativeMessageId, ReadBound, ReadDirection, ReadKeyPolicy, ReadQuery,
    ReadTable, RowKey,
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
    chunks_for_tables(tables(), previous, before, after, parts)
}

fn chunks_for_tables(
    tables: Vec<String>,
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
        tables,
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
    let id = begin_read(&mut repo, &one, draft(9), ReadKeyPolicy::Blob);
    let ordered_before = all_keys(&mut repo, id, scan_query());
    repo.read_end(id).unwrap();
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
    let id = begin_read(&mut repo, &one, draft(9), ReadKeyPolicy::Blob);
    assert_eq!(all_keys(&mut repo, id, scan_query()), ordered_before);
    assert_eq!(
        repo.read_get(id, "t2", "//////////8=").unwrap()["payloadBase64"],
        "AP+AAg=="
    );
    repo.read_end(id).unwrap();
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
    let id = begin_read(&mut repo, &head, draft(0), ReadKeyPolicy::Blob);
    let mut query = scan_query();
    let first = repo.read_query(id, "t2", &query).unwrap();
    assert_eq!(first["records"].as_array().unwrap().len(), 2);
    assert!(first.to_string().len() <= MAX_CHUNK_BYTES);
    query.after_base64 = first["nextBase64"].as_str().map(str::to_owned);
    let second = repo.read_query(id, "t2", &query).unwrap();
    assert_eq!(second["records"].as_array().unwrap().len(), 1);
    assert!(second["nextBase64"].is_null());
    query.include_values = false;
    query.after_base64 = None;
    let keys = repo.read_query(id, "t2", &query).unwrap();
    assert_eq!(keys["records"].as_array().unwrap().len(), 3);
    assert!(keys["records"][0]["payloadBase64"].is_null());
    repo.read_end(id).unwrap();
}

fn b64(bytes: &[u8]) -> String {
    const DIGITS: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut result = String::new();
    for part in bytes.chunks(3) {
        result.push(DIGITS[(part[0] >> 2) as usize] as char);
        result.push(
            DIGITS[(((part[0] & 3) << 4) | (part.get(1).copied().unwrap_or(0) >> 4)) as usize]
                as char,
        );
        result.push(if part.len() > 1 {
            DIGITS[(((part[1] & 15) << 2) | (part.get(2).copied().unwrap_or(0) >> 6)) as usize]
                as char
        } else {
            '='
        });
        result.push(if part.len() > 2 {
            DIGITS[(part[2] & 63) as usize] as char
        } else {
            '='
        });
    }
    result
}
fn read_tables(policy: ReadKeyPolicy) -> Vec<ReadTable> {
    vec![ReadTable {
        table: "t2".into(),
        key_policy: policy,
    }]
}
fn begin_read(
    repo: &mut NativeHistoryRepository,
    head: &CommittedCursor,
    draft: DraftCursor,
    policy: ReadKeyPolicy,
) -> u64 {
    let value = repo
        .read_begin(head, Some(&draft), &read_tables(policy))
        .unwrap();
    assert_eq!(value["cursor"], json!(head));
    assert_eq!(value["draftCursor"], json!(draft));
    assert_eq!(value["storage"], "rust");
    assert_eq!(value["networkAuthorized"], false);
    value["readID"].as_u64().unwrap()
}
fn scan_query() -> ReadQuery {
    ReadQuery {
        lower: None,
        upper: None,
        direction: ReadDirection::Ascending,
        after_base64: None,
        limit: 512,
        include_values: true,
    }
}
fn all_keys(repo: &mut NativeHistoryRepository, id: u64, mut query: ReadQuery) -> Vec<String> {
    let mut result = Vec::new();
    loop {
        let page = repo.read_query(id, "t2", &query).unwrap();
        assert_eq!(page["includesValues"], query.include_values);
        result.extend(
            page["records"]
                .as_array()
                .unwrap()
                .iter()
                .map(|r| r["keyBase64"].as_str().unwrap().to_owned()),
        );
        query.after_base64 = page["nextBase64"].as_str().map(str::to_owned);
        if query.after_base64.is_none() {
            return result;
        }
        assert!(result.len() < 10_000, "Pagination must make progress");
    }
}
fn seed_keys(repo: &mut NativeHistoryRepository, keys: &[Vec<u8>]) -> CommittedCursor {
    let values = keys
        .iter()
        .map(|key| change("t2", &b64(key), None, Some("AP+AAg==")))
        .collect();
    let chunks = chunks(None, draft(7), draft(7), vec![values]);
    cursor(&apply(repo, &chunks[0]).unwrap())
}

#[test]
fn pinned_blob_queries_preserve_decoded_order_bounds_empty_payload_and_exact_bytes() {
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    let mut keys = vec![
        vec![255],
        vec![0],
        vec![],
        vec![251],
        vec![128],
        vec![0, 255],
        vec![127],
        vec![0, 0],
    ];
    // Composite timestamp/namespace/signed-ID bytes remain opaque BLOBs.
    for id in [i64::MIN, -1, 0, i64::MAX] {
        let mut key = 1_000_000_i32.to_be_bytes().to_vec();
        key.extend_from_slice(&(-1_i32).to_be_bytes());
        key.extend_from_slice(&id.to_be_bytes());
        keys.push(key);
    }
    let head = seed_keys(&mut repo, &keys);
    keys.sort();
    let expected = keys.iter().map(|key| b64(key)).collect::<Vec<_>>();
    let encoded_order = repo.page(&head, None, 512).unwrap()["records"]
        .as_array()
        .unwrap()
        .iter()
        .map(|row| row["keyBase64"].as_str().unwrap().to_owned())
        .collect::<Vec<_>>();
    assert_ne!(
        encoded_order, expected,
        "Fixture must distinguish base64 and decoded order"
    );
    let id = begin_read(&mut repo, &head, draft(7), ReadKeyPolicy::Blob);
    let mut query = scan_query();
    query.limit = 2;
    assert_eq!(all_keys(&mut repo, id, query.clone()), expected);
    query.direction = ReadDirection::Descending;
    assert_eq!(
        all_keys(&mut repo, id, query.clone()),
        expected.iter().rev().cloned().collect::<Vec<_>>()
    );
    assert_eq!(
        repo.read_count(id, "t2", None, None).unwrap()["count"],
        keys.len()
    );
    assert_eq!(
        repo.read_get(id, "t2", "/w==").unwrap()["payloadBase64"],
        "AP+AAg=="
    );
    assert_eq!(repo.read_exists(id, "t2", "/w==").unwrap()["exists"], true);
    assert!(repo.read_get(id, "t2", "AQ==").unwrap()["payloadBase64"].is_null());
    assert_eq!(repo.read_exists(id, "t2", "AQ==").unwrap()["exists"], false);
    for low_inclusive in [false, true] {
        for high_inclusive in [false, true] {
            query.lower = Some(ReadBound {
                key_base64: "AA==".into(),
                inclusive: low_inclusive,
            });
            query.upper = Some(ReadBound {
                key_base64: "+w==".into(),
                inclusive: high_inclusive,
            });
            let expected = keys
                .iter()
                .filter(|key| {
                    (key.as_slice() > [0].as_slice() || (low_inclusive && key.as_slice() == [0]))
                        && (key.as_slice() < [251].as_slice()
                            || (high_inclusive && key.as_slice() == [251]))
                })
                .map(|key| b64(key))
                .rev()
                .collect::<Vec<_>>();
            assert_eq!(all_keys(&mut repo, id, query.clone()), expected);
            assert_eq!(
                repo.read_count(id, "t2", query.lower.as_ref(), query.upper.as_ref())
                    .unwrap()["count"],
                expected.len()
            );
        }
    }
    query.lower = Some(ReadBound {
        key_base64: "AA==".into(),
        inclusive: false,
    });
    query.upper = query.lower.clone();
    assert!(all_keys(&mut repo, id, query.clone()).is_empty());
    query.lower.as_mut().unwrap().key_base64 = "/w==".into();
    assert_eq!(
        repo.read_count(id, "t2", query.lower.as_ref(), query.upper.as_ref())
            .unwrap()["count"],
        0
    );
    assert!(all_keys(&mut repo, id, query).is_empty());
    repo.read_end(id).unwrap();
}

#[test]
fn signed_integer_reads_use_numeric_order_and_scope_policy_changes_are_explicit() {
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    let numbers = [
        i64::MIN,
        -256,
        -1,
        0,
        1,
        256,
        9_007_199_254_740_993,
        i64::MAX,
    ];
    let keys = numbers
        .iter()
        .map(|n| n.to_be_bytes().to_vec())
        .collect::<Vec<_>>();
    let head = seed_keys(&mut repo, &keys);
    let id = begin_read(&mut repo, &head, draft(7), ReadKeyPolicy::Int64);
    let expected = keys.iter().map(|k| b64(k)).collect::<Vec<_>>();
    let mut query = scan_query();
    query.limit = 1;
    assert_eq!(all_keys(&mut repo, id, query.clone()), expected);
    query.direction = ReadDirection::Descending;
    query.lower = Some(ReadBound {
        key_base64: b64(&(-256_i64).to_be_bytes()),
        inclusive: true,
    });
    query.upper = Some(ReadBound {
        key_base64: b64(&1_i64.to_be_bytes()),
        inclusive: false,
    });
    assert_eq!(
        all_keys(&mut repo, id, query.clone()),
        [-256_i64, -1, 0]
            .iter()
            .rev()
            .map(|n| b64(&n.to_be_bytes()))
            .collect::<Vec<_>>()
    );
    assert_eq!(
        repo.read_count(id, "t2", query.lower.as_ref(), query.upper.as_ref())
            .unwrap()["count"],
        3
    );
    assert!(matches!(
        repo.read_get(id, "t2", "AA=="),
        Err(Error::InvalidInput)
    ));
    assert_eq!(
        repo.read_exists(id, "t2", &b64(&i64::MIN.to_be_bytes()))
            .unwrap()["exists"],
        true
    );
    repo.read_end(id).unwrap();
    let id = begin_read(&mut repo, &head, draft(7), ReadKeyPolicy::Blob);
    let mut blobs = keys;
    blobs.sort();
    assert_eq!(
        all_keys(&mut repo, id, scan_query()),
        blobs.iter().map(|k| b64(k)).collect::<Vec<_>>()
    );
    repo.read_end(id).unwrap();
}

#[test]
fn pinned_read_tokens_fence_writes_stale_cursors_scopes_and_external_writers() {
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    let head = seed_keys(&mut repo, &[vec![0], vec![255]]);
    let scope = read_tables(ReadKeyPolicy::Blob);
    assert!(matches!(
        repo.read_begin(&head, None, &scope),
        Err(Error::Conflict)
    ));
    assert!(matches!(
        repo.read_begin(&head, Some(&draft(8)), &scope),
        Err(Error::Conflict)
    ));
    assert!(matches!(
        repo.read_begin(&head, Some(&draft(7)), &[]),
        Err(Error::InvalidInput)
    ));
    assert!(matches!(
        repo.read_begin(
            &head,
            Some(&draft(7)),
            &[scope[0].clone(), scope[0].clone()]
        ),
        Err(Error::InvalidInput)
    ));
    assert!(matches!(
        repo.read_begin(&head, Some(&draft(7)), &read_tables(ReadKeyPolicy::Int64)),
        Err(Error::InvalidInput)
    ));
    let id = begin_read(&mut repo, &head, draft(7), ReadKeyPolicy::Blob);
    assert!(matches!(
        repo.read_begin(&head, Some(&draft(7)), &scope),
        Err(Error::ReadBusy)
    ));
    assert!(matches!(repo.reload(), Err(Error::ReadBusy)));
    assert!(matches!(repo.page(&head, None, 1), Err(Error::ReadBusy)));
    assert!(matches!(repo.apply_chunk_json(b"{}"), Err(Error::ReadBusy)));
    assert!(matches!(
        repo.read_get(id + 1, "t2", "AA=="),
        Err(Error::ReadClosed)
    ));
    assert!(matches!(
        repo.read_get(id, "t9", "AA=="),
        Err(Error::InvalidInput)
    ));
    assert!(matches!(
        repo.read_get(id, "t2", "AB=="),
        Err(Error::InvalidInput)
    ));
    assert!(matches!(repo.read_end(id + 1), Err(Error::ReadClosed)));
    assert_eq!(repo.status().unwrap()["cursor"], json!(head));
    let external = rusqlite::Connection::open(s.path()).unwrap();
    external.busy_timeout(std::time::Duration::ZERO).unwrap();
    assert!(
        external
            .execute("UPDATE clock SET sequence=sequence", [])
            .is_err()
    );
    assert_eq!(repo.read_count(id, "t2", None, None).unwrap()["count"], 2);
    repo.read_end(id).unwrap();
    assert!(matches!(repo.read_end(id), Err(Error::ReadClosed)));
    assert!(matches!(
        repo.read_get(id, "t2", "AA=="),
        Err(Error::ReadClosed)
    ));
    // A real external write forces the full audit and derivable-index rebuild.
    external
        .execute("UPDATE clock SET sequence=sequence", [])
        .unwrap();
    let next = begin_read(&mut repo, &head, draft(7), ReadKeyPolicy::Blob);
    assert!(next > id);
    assert_eq!(repo.read_count(next, "t2", None, None).unwrap()["count"], 2);
    repo.read_end(next).unwrap();
    external
        .execute("UPDATE records SET payload='AQ==' WHERE key_b64='AA=='", [])
        .unwrap();
    assert!(matches!(
        repo.read_begin(&head, Some(&draft(7)), &scope),
        Err(Error::InvalidDatabase)
    ));
    assert!(repo.requires_reload());
}

#[test]
fn ordered_index_tracks_atomic_rekeys_tombstones_and_reopen_without_persistent_schema_changes() {
    let s = Sandbox::new();
    let mut repo = s.open(None).unwrap();
    let head = seed_keys(&mut repo, &[vec![0], vec![127], vec![255]]);
    let id = begin_read(&mut repo, &head, draft(7), ReadKeyPolicy::Blob);
    assert_eq!(
        all_keys(&mut repo, id, scan_query()),
        vec!["AA==", "fw==", "/w=="]
    );
    repo.read_end(id).unwrap();
    let changes = chunks(
        Some(&head),
        draft(7),
        draft(8),
        vec![
            vec![change("t2", "fw==", Some("AP+AAg=="), None)],
            vec![
                change("t2", "gA==", None, Some("")),
                change("t2", "AA==", Some("AP+AAg=="), Some("AQ==")),
            ],
        ],
    );
    apply(&mut repo, &changes[0]).unwrap();
    let id = begin_read(&mut repo, &head, draft(7), ReadKeyPolicy::Blob);
    assert_eq!(
        all_keys(&mut repo, id, scan_query()),
        vec!["AA==", "fw==", "/w=="]
    );
    repo.read_end(id).unwrap();
    let next = cursor(&apply(&mut repo, &changes[1]).unwrap());
    assert!(matches!(
        repo.read_begin(&head, Some(&draft(7)), &read_tables(ReadKeyPolicy::Blob)),
        Err(Error::Conflict)
    ));
    let id = begin_read(&mut repo, &next, draft(8), ReadKeyPolicy::Blob);
    assert_eq!(
        all_keys(&mut repo, id, scan_query()),
        vec!["AA==", "gA==", "/w=="]
    );
    assert!(repo.read_get(id, "t2", "fw==").unwrap()["payloadBase64"].is_null());
    assert_eq!(
        repo.read_get(id, "t2", "gA==").unwrap()["payloadBase64"],
        ""
    );
    assert_eq!(repo.read_exists(id, "t2", "gA==").unwrap()["exists"], true);
    repo.read_end(id).unwrap();
    drop(repo);
    let sql = rusqlite::Connection::open(s.path()).unwrap();
    assert_eq!(
        sql.query_row("PRAGMA user_version", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        1
    );
    assert_eq!(
        sql.query_row(
            "SELECT count(*) FROM sqlite_schema WHERE name LIKE 'nexus_read_%'",
            [],
            |r| r.get::<_, i64>(0)
        )
        .unwrap(),
        0
    );
    drop(sql);
    let mut repo = s.open(Some(next.clone())).unwrap();
    let id = begin_read(&mut repo, &next, draft(8), ReadKeyPolicy::Blob);
    assert_eq!(
        all_keys(&mut repo, id, scan_query()),
        vec!["AA==", "gA==", "/w=="]
    );
    // Dropping an owner with an active pinned read releases the SQLite lock.
    drop(repo);
    let mut repo = s.open(Some(next.clone())).unwrap();
    let id = begin_read(&mut repo, &next, draft(8), ReadKeyPolicy::Blob);
    repo.read_end(id).unwrap();
}

#[test]
fn pinned_reads_fail_on_replaced_storage_and_end_releases_the_original_lock() {
    for fail_via_read in [false, true] {
        let s = Sandbox::new();
        let mut repo = s.open(None).unwrap();
        let head = seed_keys(&mut repo, &[vec![0]]);
        let id = begin_read(&mut repo, &head, draft(7), ReadKeyPolicy::Blob);
        let saved = s.0.join("saved.sqlite");
        fs::rename(s.path(), &saved).unwrap();
        fs::write(s.path(), b"foreign replacement").unwrap();
        if fail_via_read {
            assert!(repo.read_get(id, "t2", "AA==").is_err());
            assert!(repo.requires_reload());
            assert_eq!(repo.read_end(id).unwrap()["ended"], true);
        } else {
            assert!(repo.read_end(id).is_err());
        }
        assert!(repo.requires_reload());
        assert_eq!(fs::read(s.path()).unwrap(), b"foreign replacement");
        let sql = rusqlite::Connection::open(&saved).unwrap();
        sql.busy_timeout(std::time::Duration::ZERO).unwrap();
        sql.execute("UPDATE clock SET sequence=sequence", [])
            .unwrap();
        drop(sql);
        fs::remove_file(s.path()).unwrap();
        fs::rename(saved, s.path()).unwrap();
        repo.reload().unwrap();
        let id = begin_read(&mut repo, &head, draft(7), ReadKeyPolicy::Blob);
        assert_eq!(repo.read_exists(id, "t2", "AA==").unwrap()["exists"], true);
        repo.read_end(id).unwrap();
    }
}

#[test]
fn paged_plain_messages_keep_raw_bytes_across_text_limits_and_edits() {
    let sandbox = Sandbox::new();
    let tables = vec!["t7".to_owned()];
    let mut repo = NativeHistoryRepository::open(
        sandbox.path(),
        context(),
        SOURCE.into(),
        EPOCH.into(),
        tables.clone(),
        None,
    )
    .unwrap();
    let read_tables = [ReadTable {
        table: "t7".into(),
        key_policy: ReadKeyPolicy::Blob,
    }];
    let first = b64(&[0; 20]);
    let second = b64(&[1; 20]);
    let frame = |size: usize| {
        let mut bytes = vec![0; 20];
        let text = size - 36;
        bytes.extend((text as i32).to_le_bytes());
        bytes.resize(24 + text, 0); // Every text byte would expand sixfold in JSON.
        bytes.extend([0; 12]);
        b64(&bytes)
    };
    let small = frame(65536);
    let large = frame(65537);
    let changes = vec![
        change("t7", &first, None, Some(&small)),
        change("t7", &second, None, Some(&large)),
    ];
    let begin = |repo: &mut NativeHistoryRepository, head: &CommittedCursor| {
        repo.read_begin(head, Some(&draft(9)), &read_tables)
            .unwrap()["readID"]
            .as_u64()
            .unwrap()
    };
    let chunk = chunks_for_tables(tables.clone(), None, draft(9), draft(9), vec![changes]);
    let head = cursor(&apply(&mut repo, &chunk[0]).unwrap());
    let read = begin(&mut repo, &head);
    let raw = repo.read_query(read, "t7", &scan_query()).unwrap();
    let decorated = repo
        .read_query_with_plain_messages(read, "t7", &scan_query(), true)
        .unwrap();
    let optional = &decorated["records"][0]["plainMessage"];
    assert_eq!(optional["textOffset"], 24);
    assert_eq!(optional["textLength"], 65500);
    assert!(optional.get("text").is_none());
    let rich = repo
        .read_query_projected(
            read,
            "t7",
            &scan_query(),
            nexus_core::storage::native_history::MessagePageProjection::Layout,
        )
        .unwrap();
    assert_eq!(rich["records"][0]["messageLayout"]["textLength"], 65500);
    assert!(rich.to_string().len() - raw.to_string().len() < 700);
    assert_eq!(rich["records"][1], raw["records"][1]);
    assert!(decorated.to_string().len() - raw.to_string().len() < 300);
    assert_eq!(decorated["records"][0]["payloadBase64"], small);
    assert_eq!(decorated["records"][1], raw["records"][1]);
    repo.read_end(read).unwrap();
    let chunk = chunks_for_tables(
        tables,
        Some(&head),
        draft(9),
        draft(9),
        vec![vec![change("t7", &first, Some(&small), Some("fw=="))]],
    );
    let head = cursor(&apply(&mut repo, &chunk[0]).unwrap());
    let read = begin(&mut repo, &head);
    let updated = repo
        .read_query_with_plain_messages(read, "t7", &scan_query(), true)
        .unwrap();
    assert_eq!(
        updated["records"][0],
        json!({"keyBase64":first,"payloadBase64":"fw=="})
    );
    repo.read_end(read).unwrap();
}

#[test]
fn typed_message_lookup_pins_both_tables_and_preserves_payloads() {
    const FIRST_INDEX: &str = "/////////53////9////7w==";
    const FIRST_ROW: &str = "/////////53////9////T////+8=";
    const OTHER_INDEX: &str = "f//////////////9////7w==";
    const OTHER_ROW: &str = "f//////////////9f////////+8=";
    let sandbox = Sandbox::new();
    let tables = vec!["t4".to_owned(), "t7".to_owned()];
    let mut repo = NativeHistoryRepository::open(
        sandbox.path(),
        context(),
        SOURCE.into(),
        EPOCH.into(),
        tables.clone(),
        None,
    )
    .unwrap();
    let read_tables = tables
        .iter()
        .map(|name| ReadTable {
            table: name.clone(),
            key_policy: ReadKeyPolicy::Blob,
        })
        .collect::<Vec<_>>();
    let apply_changes =
        |repo: &mut NativeHistoryRepository, prev: Option<&CommittedCursor>, changes| {
            let chunk = chunks_for_tables(tables.clone(), prev, draft(9), draft(9), vec![changes]);
            cursor(&apply(repo, &chunk[0]).unwrap())
        };
    let begin =
        |repo: &mut NativeHistoryRepository, head: &CommittedCursor, permitted: &[ReadTable]| {
            repo.read_begin(head, Some(&draft(9)), permitted).unwrap()["readID"]
                .as_u64()
                .unwrap()
        };
    // Independent bytes. IDs collide across peers, signed timestamps have
    // opposite signs, and both index values contain an unknown trailing byte.
    let head = apply_changes(
        &mut repo,
        None,
        vec![
            change("t4", FIRST_INDEX, None, Some("Ak/////6")),
            change("t7", FIRST_ROW, None, Some("AP8AZmlyc3QA")),
            change("t4", OTHER_INDEX, None, Some("AP///3/6")),
            change("t7", OTHER_ROW, None, Some("b3RoZXI=")),
        ],
    );
    let id = NativeMessageId {
        peer_id: -99,
        namespace: -3,
        id: -17,
    };
    let other = NativeMessageId {
        peer_id: i64::MAX,
        ..id
    };
    let read = begin(&mut repo, &head, &read_tables[..1]);
    assert!(matches!(
        repo.read_message(read, id),
        Err(Error::InvalidInput)
    ));
    repo.read_end(read).unwrap();
    let read = begin(&mut repo, &head, &read_tables);
    let row = repo.read_message(read, id).unwrap();
    assert_eq!(row["cursor"], json!(head));
    assert_eq!(
        row["message"],
        json!({"timestamp":-177,"incoming":true,"indexKeyBase64":FIRST_INDEX,"indexPayloadBase64":"Ak/////6","historyKeyBase64":FIRST_ROW,"historyPayloadBase64":"AP8AZmlyc3QA"})
    );
    let other_row = repo.read_message(read, other).unwrap();
    assert_eq!(other_row["message"]["incoming"], false);
    assert_eq!(other_row["message"]["timestamp"], i32::MAX);
    assert_eq!(other_row["message"]["historyPayloadBase64"], "b3RoZXI=");
    assert_eq!(
        repo.read_message(read, NativeMessageId { namespace: 0, ..id })
            .unwrap()["message"],
        Value::Null
    );
    repo.read_end(read).unwrap();
    assert!(matches!(
        repo.read_message(read, id),
        Err(Error::ReadClosed)
    ));

    let head = apply_changes(
        &mut repo,
        Some(&head),
        vec![
            change("t4", FIRST_INDEX, Some("Ak/////6"), None),
            change("t7", FIRST_ROW, Some("AP8AZmlyc3QA"), None),
            change("t7", OTHER_ROW, Some("b3RoZXI="), None),
        ],
    );
    drop(repo);
    let mut repo = NativeHistoryRepository::open(
        sandbox.path(),
        context(),
        SOURCE.into(),
        EPOCH.into(),
        tables.clone(),
        Some(head.clone()),
    )
    .unwrap();
    let read = begin(&mut repo, &head, &read_tables);
    assert_eq!(repo.read_message(read, id).unwrap()["message"], Value::Null);
    // Dangling index must not masquerade as a deleted message.
    assert!(matches!(
        repo.read_message(read, other),
        Err(Error::Conflict)
    ));
    repo.read_end(read).unwrap();

    // Historical non-message discriminators carry no message. A truncated
    // message header instead signals an inconsistent source.
    let head = apply_changes(
        &mut repo,
        Some(&head),
        vec![
            change("t4", FIRST_INDEX, None, Some("AQ==")),
            change("t4", OTHER_INDEX, Some("AP///3/6"), Some("AA==")),
        ],
    );
    let read = begin(&mut repo, &head, &read_tables);
    assert_eq!(repo.read_message(read, id).unwrap()["message"], Value::Null);
    assert!(matches!(
        repo.read_message(read, other),
        Err(Error::Conflict)
    ));
    repo.read_end(read).unwrap();
}
