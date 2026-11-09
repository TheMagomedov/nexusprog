//! Lossless replay of a committed native draft journal into an independent file.
//!
//! The source journal is part of the native database transaction. Its rows may
//! be acknowledged only after `apply_json` returns a committed cursor. This
//! repository is a compatibility mirror, never a sender or the active editor's
//! authority. Opaque native bytes are retained without claiming to decode them.
use super::messaging_drafts::private_file;
use crate::messaging::draft::{DraftContext, parse_command_json};
use rusqlite::{Connection, OpenFlags, OptionalExtension, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::fs::File;
use std::path::{Path, PathBuf};
use std::time::Duration;

pub const APPLICATION_ID: i32 = 0x4e584a31; // NXJ1: separate from NXD1/NXM1/native.
pub const SCHEMA_VERSION: u32 = 1;
const MAX_BYTES: usize = 8 * 1024 * 1024;
const MAX_BASE64: usize = MAX_BYTES.div_ceil(3) * 4;
const MAX_BATCH: usize = 64 * 1024 * 1024;
const DDL: &[(&str, &str)] = &[
    (
        "owner",
        "CREATE TABLE owner (singleton INTEGER PRIMARY KEY CHECK(singleton=1), account TEXT NOT NULL, actor TEXT NOT NULL, source TEXT NOT NULL) STRICT",
    ),
    (
        "clock",
        "CREATE TABLE clock (singleton INTEGER PRIMARY KEY CHECK(singleton=1), sequence INTEGER NOT NULL CHECK(sequence>=0)) STRICT",
    ),
    (
        "receipts",
        "CREATE TABLE receipts (sequence INTEGER PRIMARY KEY CHECK(sequence>0), event_id TEXT UNIQUE NOT NULL, fingerprint TEXT NOT NULL, scope_key TEXT NOT NULL, before_hash TEXT NOT NULL, after_hash TEXT NOT NULL, checksum TEXT NOT NULL) STRICT",
    ),
    (
        "receipt_scope",
        "CREATE INDEX receipt_scope ON receipts(scope_key,sequence)",
    ),
    (
        "records",
        "CREATE TABLE records (scope_key TEXT PRIMARY KEY NOT NULL, scope BLOB NOT NULL, sequence INTEGER NOT NULL REFERENCES receipts(sequence), initial_sequence INTEGER NOT NULL REFERENCES receipts(sequence), initial_payload TEXT, payload TEXT, checksum TEXT NOT NULL) STRICT",
    ),
];

#[derive(Debug)]
pub enum Error {
    Storage(super::Error),
    Sqlite(rusqlite::Error),
    Io(std::io::Error),
    InvalidInput,
    InvalidDatabase,
    WrongOwner,
    WrongSource,
    SequenceGap,
    Conflict,
    ReloadRequired,
}
impl From<super::Error> for Error {
    fn from(e: super::Error) -> Self {
        Self::Storage(e)
    }
}
impl From<rusqlite::Error> for Error {
    fn from(e: rusqlite::Error) -> Self {
        Self::Sqlite(e)
    }
}
impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        Self::Io(e)
    }
}
pub type Result<T> = std::result::Result<T, Error>;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct RecordScope {
    pub kind: String,
    #[serde(rename = "chatID")]
    pub chat_id: String,
    #[serde(rename = "threadID")]
    pub thread_id: Option<String>,
}
impl RecordScope {
    fn validate(&self) -> Result<()> {
        identifier(&self.chat_id)?;
        match self.kind.as_str() {
            "chat" | "persistent" if self.thread_id.is_none() => Ok(()),
            "thread" if self.thread_id.is_some() => identifier(self.thread_id.as_ref().unwrap()),
            _ => Err(Error::InvalidInput),
        }
    }
    fn identity(&self) -> Result<(String, Vec<u8>)> {
        self.validate()?;
        let bytes = serde_json::to_vec(self).map_err(|_| Error::InvalidInput)?;
        Ok((hex_digest(&bytes), bytes))
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Batch {
    #[serde(rename = "sourceID")]
    source_id: String,
    events: Vec<Event>,
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Event {
    sequence: u64,
    #[serde(rename = "eventID")]
    event_id: String,
    kind: String,
    #[serde(rename = "chatID")]
    chat_id: String,
    #[serde(rename = "threadID")]
    thread_id: Option<String>,
    before_base64: Option<String>,
    after_base64: Option<String>,
}
impl Event {
    fn scope(&self) -> RecordScope {
        RecordScope {
            kind: self.kind.clone(),
            chat_id: self.chat_id.clone(),
            thread_id: self.thread_id.clone(),
        }
    }
    fn validate(&self, source: &str) -> Result<()> {
        if self.sequence == 0
            || self.sequence > i64::MAX as u64
            || self.event_id != format!("{source}:{}", self.sequence)
        {
            return Err(Error::InvalidInput);
        }
        self.scope().validate()?;
        validate_base64(self.before_base64.as_deref())?;
        validate_base64(self.after_base64.as_deref())
    }
    fn fingerprint(&self, source: &str) -> String {
        let sequence = self.sequence.to_string();
        framed_hash(&[
            Some(source),
            Some(&sequence),
            Some(&self.event_id),
            Some(&self.kind),
            Some(&self.chat_id),
            self.thread_id.as_deref(),
            self.before_base64.as_deref(),
            self.after_base64.as_deref(),
        ])
    }
}

struct Record {
    sequence: i64,
    initial_sequence: i64,
    initial: Option<String>,
    payload: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct SnapshotRecord {
    kind: String,
    #[serde(rename = "chatID")]
    chat_id: String,
    #[serde(rename = "threadID")]
    thread_id: Option<String>,
    sequence: i64,
    initial_sequence: i64,
    initial_base64: Option<String>,
    payload_base64: Option<String>,
}
pub struct NativeJournalRepository {
    connection: Connection,
    _database: File,
    _lock: super::OwnershipLock,
    path: PathBuf,
    lock_path: PathBuf,
    context: DraftContext,
    source: String,
    reload_required: bool,
}
impl NativeJournalRepository {
    pub fn open(path: impl AsRef<Path>, context: DraftContext, source: String) -> Result<Self> {
        context.validate().map_err(|_| Error::InvalidInput)?;
        validate_source(&source)?;
        let path = path.as_ref();
        if !path.is_absolute() {
            return Err(super::Error::InvalidPath.into());
        }
        reject_special(path)?;
        let file = private_file(path)?;
        super::verify_file_identity(path, &file)?;
        let canonical = std::fs::canonicalize(path)?;
        super::verify_file_identity(&canonical, &file)?;
        let lock_path = super::sibling(&canonical, ".nexus-owner.lock");
        reject_special(&lock_path)?;
        let lock = private_file(&lock_path)?;
        super::verify_file_identity(&lock_path, &lock)?;
        let lock = match super::OwnershipLock::acquire(lock) {
            Ok(lock) => lock,
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                return Err(super::Error::Busy.into());
            }
            Err(e) => return Err(e.into()),
        };
        super::verify_file_identity(&canonical, &file)?;
        super::verify_file_identity(&lock_path, lock.file())?;
        super::preflight_sidecars_for(&canonical, &file, APPLICATION_ID, SCHEMA_VERSION)?;
        let mut connection = Connection::open_with_flags(
            &canonical,
            OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )?;
        super::verify_file_identity(&canonical, &file)?;
        connection.busy_timeout(Duration::ZERO)?;
        connection.execute_batch("PRAGMA trusted_schema=OFF; PRAGMA foreign_keys=ON;")?;
        let app: i32 = connection.query_row("PRAGMA application_id", [], |r| r.get(0))?;
        let version: i64 = connection.query_row("PRAGMA user_version", [], |r| r.get(0))?;
        let objects: i64 = connection.query_row(
            "SELECT count(*) FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*'",
            [],
            |r| r.get(0),
        )?;
        let fresh = app == 0 && version == 0 && objects == 0;
        if !fresh {
            validate_schema(&connection, &context, &source)?;
        }
        let journal: String =
            connection.query_row("PRAGMA journal_mode=DELETE", [], |r| r.get(0))?;
        if !journal.eq_ignore_ascii_case("delete") {
            return Err(Error::InvalidDatabase);
        }
        connection.execute_batch(
            "PRAGMA synchronous=EXTRA; PRAGMA secure_delete=ON; PRAGMA temp_store=MEMORY;",
        )?;
        verify_durability(&connection)?;
        if fresh {
            let tx = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
            for (_, sql) in DDL {
                tx.execute_batch(sql)?;
            }
            tx.execute(
                "INSERT INTO owner VALUES (1,?1,?2,?3)",
                params![context.account_id, context.actor_id, source],
            )?;
            tx.execute("INSERT INTO clock VALUES (1,0)", [])?;
            tx.pragma_update(None, "application_id", APPLICATION_ID)?;
            tx.pragma_update(None, "user_version", SCHEMA_VERSION)?;
            tx.commit()?;
        }
        // SQLite EXTRA also synchronizes rollback-journal deletion on commit.
        // Synchronize the database's own directory entry on every open: a prior creation may have committed
        // its schema and then failed this sync, so the retry is no longer fresh.
        let parent = canonical.parent().ok_or(super::Error::InvalidPath)?;
        File::open(parent)?.sync_all()?;
        Ok(Self {
            connection,
            _database: file,
            _lock: lock,
            path: canonical,
            lock_path,
            context,
            source,
            reload_required: false,
        })
    }
    pub fn requires_reload(&self) -> bool {
        self.reload_required
    }
    pub fn reload(&mut self) -> Result<()> {
        self.reload_required = true;
        self.verify_identity()?;
        verify_durability(&self.connection)?;
        if !self.connection.is_autocommit() {
            return Err(Error::ReloadRequired);
        }
        validate_schema(&self.connection, &self.context, &self.source)?;
        self.reload_required = false;
        Ok(())
    }
    fn verify_identity(&self) -> Result<()> {
        super::verify_file_identity(&self.path, &self._database)?;
        super::verify_file_identity(&self.lock_path, self._lock.file())?;
        Ok(())
    }
    fn ready(&self) -> Result<()> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        self.verify_identity()?;
        verify_durability(&self.connection)
    }
    fn finish<T>(&mut self, result: Result<T>) -> Result<T> {
        if matches!(
            result,
            Err(Error::Sqlite(_) | Error::Io(_) | Error::Storage(_) | Error::InvalidDatabase)
        ) {
            self.reload_required = true;
        }
        result
    }
    pub fn status(&mut self) -> Result<Value> {
        let result = self.ready().and_then(|()| {
            validate_schema(&self.connection, &self.context, &self.source)?;
            cursor(&self.connection, &self.source)
        });
        self.finish(result)
    }
    pub fn read(&mut self, scope: &RecordScope) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            let record = read_record(&self.connection, scope)?;
            let mut result = json!({"sourceID":self.source,"kind":scope.kind,"chatID":scope.chat_id,"threadID":scope.thread_id,"observed":record.is_some(),"authority":"native","networkAuthorized":false});
            if let Some(record) = record {
                result["sequence"] = json!(record.sequence);
                result["initialBase64"] = json!(record.initial);
                result["afterBase64"] = json!(record.payload);
            }
            Ok(result)
        })();
        self.finish(result)
    }
    /// A complete, immutable read projection at an explicitly witnessed native
    /// cursor. The native transaction journal remains the write ingress; this
    /// operation does not grant sending authority or replace that coordinator.
    /// A bounded failure returns no partial snapshot and never changes data.
    pub fn snapshot(
        &mut self,
        expected_sequence: i64,
        expected_event_id: Option<&str>,
        expected_fingerprint: Option<&str>,
    ) -> Result<Value> {
        self.snapshot_bounded(
            expected_sequence,
            expected_event_id,
            expected_fingerprint,
            MAX_BATCH,
        )
    }

    fn snapshot_bounded(
        &mut self,
        expected_sequence: i64,
        expected_event_id: Option<&str>,
        expected_fingerprint: Option<&str>,
        maximum_bytes: usize,
    ) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            if expected_sequence < 0
                || (expected_sequence == 0
                    && (expected_event_id.is_some() || expected_fingerprint.is_some()))
                || (expected_sequence > 0
                    && (expected_event_id.is_none_or(|s| s.is_empty() || s.len() > 56)
                        || expected_fingerprint.is_none_or(|s| !is_hash(s))))
            {
                return Err(Error::InvalidInput);
            }
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Deferred)?;
            validate_schema(&tx, &self.context, &self.source)?;
            let current = cursor(&tx, &self.source)?;
            if current["lastSequence"].as_i64() != Some(expected_sequence)
                || current["lastEventID"].as_str() != expected_event_id
                || current["lastFingerprint"].as_str() != expected_fingerprint
            {
                return Err(Error::Conflict);
            }
            // Reserve conservative JSON overhead before collecting account-wide
            // values. A later exact-size check also protects future DTO changes.
            let lower_bound: i64 = tx.query_row(
                "SELECT coalesce(sum(length(scope)+coalesce(length(initial_payload),0)+coalesce(length(payload),0)+1024),0) FROM records",
                [], |r| r.get(0),
            )?;
            if lower_bound < 0 || lower_bound as u64 > maximum_bytes as u64 {
                return Err(Error::InvalidInput);
            }
            let mut records = Vec::new();
            {
                let mut query = tx.prepare("SELECT scope FROM records ORDER BY scope_key")?;
                let mut rows = query.query([])?;
                while let Some(row) = rows.next()? {
                    let scope_bytes: Vec<u8> = row.get(0)?;
                    let scope: RecordScope =
                        serde_json::from_slice(&scope_bytes).map_err(|_| Error::InvalidDatabase)?;
                    let record = read_record(&tx, &scope)?.ok_or(Error::InvalidDatabase)?;
                    records.push(SnapshotRecord {
                        kind: scope.kind,
                        chat_id: scope.chat_id,
                        thread_id: scope.thread_id,
                        sequence: record.sequence,
                        initial_sequence: record.initial_sequence,
                        initial_base64: record.initial,
                        payload_base64: record.payload,
                    });
                }
            }
            records.sort_by(|a, b| {
                (&a.kind, &a.chat_id, &a.thread_id).cmp(&(&b.kind, &b.chat_id, &b.thread_id))
            });
            let mut digest = Sha256::new();
            for value in [
                Some("NXJ1.snapshot.v1"),
                Some(self.source.as_str()),
                Some(&expected_sequence.to_string()),
                expected_event_id,
                expected_fingerprint,
                Some(&records.len().to_string()),
            ] {
                append_frame(&mut digest, value);
            }
            for record in &records {
                for value in [
                    Some(record.kind.as_str()),
                    Some(record.chat_id.as_str()),
                    record.thread_id.as_deref(),
                    Some(&record.sequence.to_string()),
                    Some(&record.initial_sequence.to_string()),
                    record.initial_base64.as_deref(),
                    record.payload_base64.as_deref(),
                ] {
                    append_frame(&mut digest, value);
                }
            }
            let fingerprint: String = digest
                .finalize()
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect();
            let result = json!({
                "cursor": current, "records": records, "snapshotFingerprint": fingerprint,
                "storage": "rust", "writeIngress": "native_commit_journal", "networkAuthorized": false
            });
            if serde_json::to_vec(&result)
                .map_err(|_| Error::InvalidDatabase)?
                .len()
                > maximum_bytes
            {
                return Err(Error::InvalidInput);
            }
            tx.commit()?;
            self.verify_identity()?;
            Ok(result)
        })();
        self.finish(result)
    }
    /// Strictly ordered committed events; a duplicate prefix is safe after a
    /// crash between the Rust commit and the source acknowledgement. No entry
    /// is acknowledged when any new entry in this batch fails.
    pub fn apply_json(&mut self, bytes: &[u8]) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            validate_schema(&self.connection, &self.context, &self.source)?;
            if bytes.len() > MAX_BATCH {
                return Err(Error::InvalidInput);
            }
            let value = parse_command_json(bytes).map_err(|_| Error::InvalidInput)?;
            let events = value
                .get("events")
                .and_then(Value::as_array)
                .ok_or(Error::InvalidInput)?;
            if events.iter().any(|e| {
                ["threadID", "beforeBase64", "afterBase64"]
                    .iter()
                    .any(|k| e.get(*k).is_none())
            }) {
                return Err(Error::InvalidInput);
            }
            let batch: Batch = serde_json::from_value(value).map_err(|_| Error::InvalidInput)?;
            if batch.source_id != self.source {
                return Err(Error::WrongSource);
            }
            if batch.events.is_empty() || batch.events.len() > 256 {
                return Err(Error::InvalidInput);
            }
            let mut previous = None;
            for event in &batch.events {
                event.validate(&self.source)?;
                if previous.is_some_and(|n: u64| n.checked_add(1) != Some(event.sequence)) {
                    return Err(Error::SequenceGap);
                }
                previous = Some(event.sequence);
            }
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            let mut sequence: i64 =
                tx.query_row("SELECT sequence FROM clock WHERE singleton=1", [], |r| {
                    r.get(0)
                })?;
            let mut applied = 0;
            let mut replayed = 0;
            let last = batch.events.last().ok_or(Error::InvalidInput)?;
            let ack_sequence = last.sequence;
            let ack_event_id = last.event_id.clone();
            let ack_fingerprint = last.fingerprint(&self.source);
            for event in batch.events {
                let event_sequence = event.sequence as i64;
                let fingerprint = event.fingerprint(&self.source);
                if event_sequence <= sequence {
                    let prior: Option<(String, String)> = tx
                        .query_row(
                            "SELECT event_id,fingerprint FROM receipts WHERE sequence=?1",
                            [event_sequence],
                            |r| Ok((r.get(0)?, r.get(1)?)),
                        )
                        .optional()?;
                    if prior != Some((event.event_id.clone(), fingerprint)) {
                        return Err(Error::Conflict);
                    }
                    replayed += 1;
                    continue;
                }
                if sequence.checked_add(1) != Some(event_sequence) {
                    return Err(Error::SequenceGap);
                }
                let scope = event.scope();
                let record = read_record(&tx, &scope)?;
                let current = record.as_ref().and_then(|r| r.payload.as_ref());
                if current != event.before_base64.as_ref() {
                    return Err(Error::Conflict);
                }
                // A row is retained even when after is null: cleared is not
                // absent, and a stale create cannot cross a new source epoch.
                let (initial_sequence, initial) = match record {
                    Some(r) => (r.initial_sequence, r.initial),
                    None => (event_sequence, event.after_base64.clone()),
                };
                let (key, scope_bytes) = scope.identity()?;
                let checksum = record_checksum(
                    &scope,
                    event_sequence,
                    initial_sequence,
                    initial.as_deref(),
                    event.after_base64.as_deref(),
                );
                let before_hash = framed_hash(&[event.before_base64.as_deref()]);
                let after_hash = framed_hash(&[event.after_base64.as_deref()]);
                let receipt_checksum = framed_hash(&[
                    Some(&self.source),
                    Some(&event.sequence.to_string()),
                    Some(&event.event_id),
                    Some(&fingerprint),
                    Some(&key),
                    Some(&before_hash),
                    Some(&after_hash),
                ]);
                tx.execute(
                    "INSERT INTO receipts VALUES (?1,?2,?3,?4,?5,?6,?7)",
                    params![
                        event_sequence,
                        event.event_id,
                        fingerprint,
                        key,
                        before_hash,
                        after_hash,
                        receipt_checksum
                    ],
                )?;
                tx.execute("INSERT INTO records VALUES (?1,?2,?3,?4,?5,?6,?7) ON CONFLICT(scope_key) DO UPDATE SET sequence=excluded.sequence,payload=excluded.payload,checksum=excluded.checksum", params![key,scope_bytes,event_sequence,initial_sequence,initial,event.after_base64,checksum])?;
                sequence = event_sequence;
                applied += 1;
            }
            tx.execute("UPDATE clock SET sequence=?1 WHERE singleton=1", [sequence])?;
            let mut result = cursor(&tx, &self.source)?;
            result["applied"] = json!(applied);
            result["replayed"] = json!(replayed);
            result["ackSequence"] = json!(ack_sequence);
            result["ackEventID"] = json!(ack_event_id);
            result["ackFingerprint"] = json!(ack_fingerprint);
            tx.commit()?;
            Ok(result)
        })();
        self.finish(result)
    }
}

// A source acknowledgement may prune its journal. DELETE+FULL alone does
// not synchronize the journal unlink after every transaction; EXTRA is required
// so a returned commit cannot later be undone by a resurrected rollback journal.
fn verify_durability(connection: &Connection) -> Result<()> {
    let mode: String = connection.query_row("PRAGMA journal_mode", [], |r| r.get(0))?;
    let synchronous: i64 = connection.query_row("PRAGMA synchronous", [], |r| r.get(0))?;
    if !mode.eq_ignore_ascii_case("delete") || synchronous != 3 {
        return Err(Error::InvalidDatabase);
    }
    Ok(())
}

fn cursor(connection: &Connection, source: &str) -> Result<Value> {
    let sequence: i64 =
        connection.query_row("SELECT sequence FROM clock WHERE singleton=1", [], |r| {
            r.get(0)
        })?;
    if sequence < 0 {
        return Err(Error::InvalidDatabase);
    }
    let mut result = json!({"sourceID":source,"lastSequence":sequence,"lastEventID":null,"lastFingerprint":null,"authority":"native","networkAuthorized":false});
    if sequence != 0 {
        let (event_id, fingerprint): (String, String) = connection.query_row(
            "SELECT event_id,fingerprint FROM receipts WHERE sequence=?1",
            [sequence],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        if event_id != format!("{source}:{sequence}") || !is_hash(&fingerprint) {
            return Err(Error::InvalidDatabase);
        }
        result["lastEventID"] = json!(event_id);
        result["lastFingerprint"] = json!(fingerprint);
    }
    Ok(result)
}
fn read_record(connection: &Connection, scope: &RecordScope) -> Result<Option<Record>> {
    let (key, scope_bytes) = scope.identity()?;
    type Row = (Vec<u8>, i64, i64, Option<String>, Option<String>, String);
    let row: Option<Option<Row>> = connection.query_row("SELECT length(scope),length(initial_payload),length(payload),scope,sequence,initial_sequence,initial_payload,payload,checksum FROM records WHERE scope_key=?1", [&key], |r| {
        let scope_length: i64 = r.get(0)?;
        let initial_length: Option<i64> = r.get(1)?;
        let length: Option<i64> = r.get(2)?;
        if scope_length != scope_bytes.len() as i64 || [initial_length,length].iter().flatten().any(|n| *n < 0 || *n > MAX_BASE64 as i64) { return Ok(None); }
        Ok(Some((r.get(3)?,r.get(4)?,r.get(5)?,r.get(6)?,r.get(7)?,r.get(8)?)))
    }).optional()?;
    let Some(row) = row else {
        return Ok(None);
    };
    let Some((stored_scope, sequence, initial_sequence, initial, payload, checksum)) = row else {
        return Err(Error::InvalidDatabase);
    };
    if stored_scope != scope_bytes
        || sequence <= 0
        || initial_sequence <= 0
        || initial_sequence > sequence
        || validate_base64(initial.as_deref()).is_err()
        || validate_base64(payload.as_deref()).is_err()
        || record_checksum(
            scope,
            sequence,
            initial_sequence,
            initial.as_deref(),
            payload.as_deref(),
        ) != checksum
    {
        return Err(Error::InvalidDatabase);
    }
    let (first, last): (Option<i64>, Option<i64>) = connection.query_row(
        "SELECT min(sequence),max(sequence) FROM receipts WHERE scope_key=?1",
        [&key],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    if first != Some(initial_sequence) || last != Some(sequence) {
        return Err(Error::InvalidDatabase);
    }
    for (revision, value) in [
        (initial_sequence, initial.as_deref()),
        (sequence, payload.as_deref()),
    ] {
        let receipt: Option<(String, String)> = connection
            .query_row(
                "SELECT scope_key,after_hash FROM receipts WHERE sequence=?1",
                [revision],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;
        if receipt != Some((key.clone(), framed_hash(&[value]))) {
            return Err(Error::InvalidDatabase);
        }
    }
    Ok(Some(Record {
        sequence,
        initial_sequence,
        initial,
        payload,
    }))
}
fn record_checksum(
    scope: &RecordScope,
    sequence: i64,
    initial_sequence: i64,
    initial: Option<&str>,
    payload: Option<&str>,
) -> String {
    let sequence = sequence.to_string();
    let initial_sequence = initial_sequence.to_string();
    framed_hash(&[
        Some(&scope.kind),
        Some(&scope.chat_id),
        scope.thread_id.as_deref(),
        Some(&sequence),
        Some(&initial_sequence),
        initial,
        payload,
    ])
}
fn validate_schema(connection: &Connection, context: &DraftContext, source: &str) -> Result<()> {
    let app: i32 = connection.query_row("PRAGMA application_id", [], |r| r.get(0))?;
    if app != APPLICATION_ID {
        return Err(super::Error::ForeignDatabase.into());
    }
    let version: u32 = connection.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    if version != SCHEMA_VERSION {
        return Err(super::Error::NewerSchema {
            found: version,
            supported: SCHEMA_VERSION,
        }
        .into());
    }
    let mut statement = connection.prepare(
        "SELECT name,sql FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*' ORDER BY name",
    )?;
    let rows = statement
        .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    let mut expected = DDL
        .iter()
        .map(|(n, s)| (n.to_string(), s.to_string()))
        .collect::<Vec<_>>();
    expected.sort();
    if rows != expected {
        return Err(Error::InvalidDatabase);
    }
    let (account, actor, stored_source): (String, String, String) = connection.query_row(
        "SELECT account,actor,source FROM owner WHERE singleton=1",
        [],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
    )?;
    if account != context.account_id || actor != context.actor_id {
        return Err(Error::WrongOwner);
    }
    if stored_source != source {
        return Err(Error::WrongSource);
    }
    let owners: i64 = connection.query_row("SELECT count(*) FROM owner", [], |r| r.get(0))?;
    let clocks: i64 = connection.query_row("SELECT count(*) FROM clock", [], |r| r.get(0))?;
    let sequence: i64 =
        connection.query_row("SELECT sequence FROM clock WHERE singleton=1", [], |r| {
            r.get(0)
        })?;
    let (count, min, max): (i64, Option<i64>, Option<i64>) = connection.query_row(
        "SELECT count(*),min(sequence),max(sequence) FROM receipts",
        [],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
    )?;
    if owners != 1
        || clocks != 1
        || sequence < 0
        || count != sequence
        || (sequence == 0 && (min.is_some() || max.is_some()))
        || (sequence > 0 && (min != Some(1) || max != Some(sequence)))
    {
        return Err(Error::InvalidDatabase);
    }
    cursor(connection, source)?;
    let invalid_receipt: bool = connection.query_row("SELECT EXISTS(SELECT 1 FROM receipts WHERE length(event_id)>56 OR length(fingerprint)!=64 OR length(scope_key)!=64 OR length(before_hash)!=64 OR length(after_hash)!=64 OR length(checksum)!=64)", [], |r| r.get(0))?;
    if invalid_receipt {
        return Err(Error::InvalidDatabase);
    }
    let invalid: bool = connection.query_row("SELECT EXISTS(SELECT 1 FROM records WHERE sequence<=0 OR sequence>?1 OR length(scope)>16384 OR length(initial_payload)>?2 OR length(payload)>?2 OR length(checksum)!=64 OR NOT EXISTS(SELECT 1 FROM receipts WHERE receipts.sequence=records.sequence))", params![sequence,MAX_BASE64 as i64], |r| r.get(0))?;
    if invalid {
        return Err(Error::InvalidDatabase);
    }
    let mut receipts = connection.prepare("SELECT sequence,event_id,fingerprint,scope_key,before_hash,after_hash,checksum FROM receipts ORDER BY scope_key,sequence")?;
    let mut rows = receipts.query([])?;
    let mut previous: Option<(String, String)> = None;
    while let Some(row) = rows.next()? {
        let n: i64 = row.get(0)?;
        let id: String = row.get(1)?;
        let fingerprint: String = row.get(2)?;
        let key: String = row.get(3)?;
        let before: String = row.get(4)?;
        let after: String = row.get(5)?;
        let checksum: String = row.get(6)?;
        let expected_checksum = framed_hash(&[
            Some(source),
            Some(&n.to_string()),
            Some(&id),
            Some(&fingerprint),
            Some(&key),
            Some(&before),
            Some(&after),
        ]);
        if checksum != expected_checksum
            || id != format!("{source}:{n}")
            || ![&fingerprint, &key, &before, &after]
                .iter()
                .all(|s| is_hash(s))
        {
            return Err(Error::InvalidDatabase);
        }
        let expected = previous
            .as_ref()
            .filter(|(k, _)| *k == key)
            .map(|(_, h)| h.clone())
            .unwrap_or_else(|| framed_hash(&[None]));
        if before != expected {
            return Err(Error::InvalidDatabase);
        }
        previous = Some((key, after));
    }
    let mut scopes = connection.prepare("SELECT length(scope),scope FROM records")?;
    let mut rows = scopes.query([])?;
    while let Some(row) = rows.next()? {
        let length: i64 = row.get(0)?;
        if !(1..=16384).contains(&length) {
            return Err(Error::InvalidDatabase);
        }
        let bytes: Vec<u8> = row.get(1)?;
        let scope: RecordScope =
            serde_json::from_slice(&bytes).map_err(|_| Error::InvalidDatabase)?;
        if read_record(connection, &scope)?.is_none() {
            return Err(Error::InvalidDatabase);
        }
    }
    let orphan: bool = connection.query_row("SELECT EXISTS(SELECT 1 FROM receipts WHERE NOT EXISTS(SELECT 1 FROM records WHERE records.scope_key=receipts.scope_key))", [], |r| r.get(0))?;
    if orphan {
        return Err(Error::InvalidDatabase);
    }
    Ok(())
}
fn reject_special(path: &Path) -> Result<()> {
    if let Ok(meta) = std::fs::symlink_metadata(path) {
        if !meta.is_file() || meta.file_type().is_symlink() {
            return Err(super::Error::InvalidPath.into());
        }
    }
    Ok(())
}
fn identifier(value: &str) -> Result<()> {
    if value.is_empty() || value.len() > 4096 || value.contains('\0') {
        Err(Error::InvalidInput)
    } else {
        Ok(())
    }
}
fn validate_source(value: &str) -> Result<()> {
    if value.len() != 36
        || !value.bytes().enumerate().all(|(i, b)| {
            if [8, 13, 18, 23].contains(&i) {
                b == b'-'
            } else {
                b.is_ascii_hexdigit()
            }
        })
    {
        return Err(Error::InvalidInput);
    }
    Ok(())
}
// Canonical RFC4648 spelling keeps opaque bytes exact across Foundation/JSON.
// No decoding or independent native-format interpretation is performed here.
fn validate_base64(value: Option<&str>) -> Result<()> {
    let Some(value) = value else {
        return Ok(());
    };
    let bytes = value.as_bytes();
    if bytes.len() > MAX_BASE64 || bytes.len() % 4 != 0 {
        return Err(Error::InvalidInput);
    }
    if bytes.is_empty() {
        return Ok(());
    }
    let padding = if bytes.ends_with(b"==") {
        2
    } else if bytes.ends_with(b"=") {
        1
    } else {
        0
    };
    if bytes.len() / 4 * 3 - padding > MAX_BYTES
        || bytes[..bytes.len() - padding]
            .iter()
            .any(|b| base64_digit(*b).is_none())
    {
        return Err(Error::InvalidInput);
    }
    if padding != 0 {
        let last = base64_digit(bytes[bytes.len() - padding - 1]).ok_or(Error::InvalidInput)?;
        if (padding == 2 && last & 15 != 0) || (padding == 1 && last & 3 != 0) {
            return Err(Error::InvalidInput);
        }
    }
    Ok(())
}
fn base64_digit(value: u8) -> Option<u8> {
    match value {
        b'A'..=b'Z' => Some(value - b'A'),
        b'a'..=b'z' => Some(value - b'a' + 26),
        b'0'..=b'9' => Some(value - b'0' + 52),
        b'+' => Some(62),
        b'/' => Some(63),
        _ => None,
    }
}
fn is_hash(value: &str) -> bool {
    value.len() == 64
        && value
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}
fn hex_digest(bytes: &[u8]) -> String {
    Sha256::digest(bytes)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}
fn framed_hash(values: &[Option<&str>]) -> String {
    let mut hash = Sha256::new();
    for value in values {
        append_frame(&mut hash, *value);
    }
    hash.finalize().iter().map(|b| format!("{b:02x}")).collect()
}

fn append_frame(hash: &mut Sha256, value: Option<&str>) {
    match value {
        Some(value) => {
            hash.update(value.len().to_string());
            hash.update(b":");
            hash.update(value.as_bytes());
        }
        None => hash.update(b"-1:"),
    }
}

#[cfg(test)]
mod durability_tests {
    use super::*;

    #[test]
    fn acknowledgement_requires_extra_on_the_actual_writer_connection() {
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let parent = PathBuf::from("target").join("nexus-journal-durability-tests");
        std::fs::create_dir_all(&parent).unwrap();
        let root = parent.join(stamp.to_string());
        std::fs::create_dir(&root).unwrap();
        let root = std::fs::canonicalize(root).unwrap();
        let path = root.join("journal.sqlite");
        let context = DraftContext {
            account_id: "synthetic".into(),
            actor_id: "self".into(),
        };
        let source = "BA6C3D22-569C-4CF4-A5A3-E4D36AC521DF";
        let command = json!({"sourceID":source,"events":[{"sequence":1,"eventID":format!("{source}:1"),"kind":"chat","chatID":"test","threadID":null,"beforeBase64":null,"afterBase64":"YQ=="}]}).to_string();
        let mut repository =
            NativeJournalRepository::open(&path, context.clone(), source.into()).unwrap();
        assert_eq!(
            repository
                .connection
                .query_row("PRAGMA synchronous", [], |r| r.get::<_, i64>(0))
                .unwrap(),
            3
        );
        // A future accidental downgrade must not return an acknowledgement
        // under the weaker mode. Reading a second SQLite connection's setting
        // would not test this: synchronous is connection-local.
        repository
            .connection
            .pragma_update(None, "synchronous", 2)
            .unwrap();
        assert!(matches!(
            repository.apply_json(command.as_bytes()),
            Err(Error::InvalidDatabase)
        ));
        assert!(repository.requires_reload());
        assert!(repository.reload().is_err());
        assert_eq!(
            repository
                .connection
                .query_row("SELECT count(*) FROM receipts", [], |r| r.get::<_, i64>(0))
                .unwrap(),
            0
        );
        drop(repository);
        let mut repository = NativeJournalRepository::open(&path, context, source.into()).unwrap();
        assert_eq!(
            repository.apply_json(command.as_bytes()).unwrap()["ackSequence"],
            1
        );
        assert_eq!(repository.status().unwrap()["lastSequence"], 1);
        let cursor = repository.status().unwrap();
        // Exercise the actual all-or-error byte gate with a small limit rather
        // than allocate a 64 MiB fixture merely to cross the production cap.
        assert!(matches!(
            repository.snapshot_bounded(
                1,
                cursor["lastEventID"].as_str(),
                cursor["lastFingerprint"].as_str(),
                64,
            ),
            Err(Error::InvalidInput)
        ));
        assert!(!repository.requires_reload());
        let complete = repository
            .snapshot_bounded(
                1,
                cursor["lastEventID"].as_str(),
                cursor["lastFingerprint"].as_str(),
                4096,
            )
            .unwrap();
        assert_eq!(complete["records"].as_array().unwrap().len(), 1);
        assert_eq!(complete["records"][0]["payloadBase64"], "YQ==");
        assert_eq!(repository.status().unwrap(), cursor);
        drop(repository);
        std::fs::remove_dir_all(root).unwrap();
    }
}
