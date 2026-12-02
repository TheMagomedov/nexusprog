//! Lossless, transaction-bounded intake of the live native history and unsent journal.
//! NXH1 is a separate compatibility store: it neither rewrites NXM1/NXJ1 nor sends.
//! Chunk persistence is not an acknowledgement. Only a complete, verified native
//! transaction advances the committed cursor and permits source-journal pruning.
mod envelope;

use super::messaging_drafts::private_file;
use super::native_outbox::encode_base64;
use crate::messaging::draft::{DraftContext, parse_command_json};
use rusqlite::{Connection, OpenFlags, OptionalExtension, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::fs::File;
use std::path::{Path, PathBuf};
use std::time::Duration;

pub const APPLICATION_ID: i32 = 0x4e584831;
pub const SCHEMA_VERSION: u32 = 1;
pub const MAX_CHUNK_BYTES: usize = 32 * 1024 * 1024;
pub const MAX_TRANSACTION_BYTES: u64 = 4 * 1024 * 1024 * 1024;
pub const MAX_CHUNKS: i64 = 65_536;
const MAX_KEY: usize = 1024 * 1024;
const MAX_VALUE: usize = 8 * 1024 * 1024;
const DDL: &[(&str, &str)] = &[
    (
        "owner",
        "CREATE TABLE owner (singleton INTEGER PRIMARY KEY CHECK(singleton=1), account TEXT NOT NULL, actor TEXT NOT NULL, source TEXT NOT NULL, epoch TEXT NOT NULL, tables_json BLOB NOT NULL) STRICT",
    ),
    (
        "clock",
        "CREATE TABLE clock (singleton INTEGER PRIMARY KEY CHECK(singleton=1), sequence INTEGER NOT NULL CHECK(sequence>=0)) STRICT",
    ),
    (
        "transactions",
        "CREATE TABLE transactions (sequence INTEGER PRIMARY KEY CHECK(sequence>0), transaction_id TEXT UNIQUE NOT NULL, fingerprint TEXT NOT NULL, manifest BLOB NOT NULL) STRICT",
    ),
    (
        "chunks",
        "CREATE TABLE chunks (sequence INTEGER NOT NULL REFERENCES transactions(sequence), chunk_index INTEGER NOT NULL CHECK(chunk_index>=0), fingerprint TEXT NOT NULL, changes BLOB NOT NULL, wire_bytes INTEGER NOT NULL CHECK(wire_bytes>=0), PRIMARY KEY(sequence,chunk_index)) STRICT",
    ),
    (
        "events",
        "CREATE TABLE events (sequence INTEGER NOT NULL REFERENCES transactions(sequence), table_name TEXT NOT NULL, key_b64 TEXT NOT NULL, before_hash TEXT NOT NULL, after_hash TEXT NOT NULL, PRIMARY KEY(sequence,table_name,key_b64)) STRICT",
    ),
    (
        "event_scope",
        "CREATE INDEX event_scope ON events(table_name,key_b64,sequence)",
    ),
    (
        "records",
        "CREATE TABLE records (table_name TEXT NOT NULL, key_b64 TEXT NOT NULL, sequence INTEGER NOT NULL REFERENCES transactions(sequence), initial_sequence INTEGER NOT NULL REFERENCES transactions(sequence), initial_payload TEXT, payload TEXT, checksum TEXT NOT NULL, PRIMARY KEY(table_name,key_b64)) STRICT",
    ),
    (
        "pending",
        "CREATE TABLE pending (singleton INTEGER PRIMARY KEY CHECK(singleton=1), manifest BLOB NOT NULL) STRICT",
    ),
    (
        "pending_chunks",
        "CREATE TABLE pending_chunks (chunk_index INTEGER PRIMARY KEY CHECK(chunk_index>=0), fingerprint TEXT NOT NULL, changes BLOB NOT NULL, wire_bytes INTEGER NOT NULL CHECK(wire_bytes>=0)) STRICT",
    ),
    (
        "pending_keys",
        "CREATE TABLE pending_keys (table_name TEXT NOT NULL, key_b64 TEXT NOT NULL, PRIMARY KEY(table_name,key_b64)) STRICT",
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
    SnapshotTooLarge,
    ReloadRequired,
    ReadBusy,
    ReadClosed,
}
impl From<super::Error> for Error {
    fn from(value: super::Error) -> Self {
        Self::Storage(value)
    }
}
impl From<rusqlite::Error> for Error {
    fn from(value: rusqlite::Error) -> Self {
        Self::Sqlite(value)
    }
}
impl From<std::io::Error> for Error {
    fn from(value: std::io::Error) -> Self {
        Self::Io(value)
    }
}
pub type Result<T> = std::result::Result<T, Error>;

fn present_nullable<'de, D: serde::Deserializer<'de>>(
    d: D,
) -> std::result::Result<Option<String>, D::Error> {
    Option::<String>::deserialize(d)
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct CommittedCursor {
    #[serde(rename = "sourceID")]
    pub source_id: String,
    pub source_epoch: String,
    pub last_sequence: i64,
    #[serde(rename = "lastTransactionID", deserialize_with = "present_nullable")]
    pub last_transaction_id: Option<String>,
    #[serde(deserialize_with = "present_nullable")]
    pub last_fingerprint: Option<String>,
}
impl CommittedCursor {
    pub(super) fn validate(&self) -> Result<()> {
        uuid(&self.source_id)?;
        uuid(&self.source_epoch)?;
        if self.last_sequence < 0 {
            return Err(Error::InvalidInput);
        }
        if self.last_sequence == 0 {
            if self.last_transaction_id.is_some() || self.last_fingerprint.is_some() {
                return Err(Error::InvalidInput);
            }
        } else if self.last_transaction_id.as_deref()
            != Some(&format!("{}:{}", self.source_epoch, self.last_sequence))
            || !self.last_fingerprint.as_deref().is_some_and(is_hash)
        {
            return Err(Error::InvalidInput);
        }
        Ok(())
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct DraftCursor {
    #[serde(rename = "sourceID")]
    pub source_id: String,
    pub last_sequence: i64,
    #[serde(rename = "lastEventID", deserialize_with = "present_nullable")]
    pub last_event_id: Option<String>,
    #[serde(deserialize_with = "present_nullable")]
    pub last_fingerprint: Option<String>,
}
impl DraftCursor {
    pub(super) fn validate(&self) -> Result<()> {
        uuid(&self.source_id)?;
        if self.last_sequence < 0 {
            return Err(Error::InvalidInput);
        }
        if self.last_sequence == 0 {
            if self.last_event_id.is_some() || self.last_fingerprint.is_some() {
                return Err(Error::InvalidInput);
            }
        } else if self.last_event_id.as_deref()
            != Some(&format!("{}:{}", self.source_id, self.last_sequence))
            || !self.last_fingerprint.as_deref().is_some_and(is_hash)
        {
            return Err(Error::InvalidInput);
        }
        Ok(())
    }
    fn succeeds(&self, previous: &Self) -> bool {
        self.source_id == previous.source_id
            && self.last_sequence >= previous.last_sequence
            && (self.last_sequence != previous.last_sequence || self == previous)
    }
    fn frame(&self, hash: &mut Sha256) {
        frames(
            hash,
            &[
                Some(&self.source_id),
                Some(&self.last_sequence.to_string()),
                self.last_event_id.as_deref(),
                self.last_fingerprint.as_deref(),
            ],
        );
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct RowKey {
    pub table: String,
    pub key_base64: String,
}

/// The native composite BLOB layout is opaque. Only whole integer keys use
/// signed numeric ordering; signed fields inside a BLOB are never reinterpreted.
#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub enum ReadKeyPolicy {
    #[serde(rename = "blob-v1")]
    Blob,
    #[serde(rename = "int64-be-v1")]
    Int64,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ReadTable {
    pub table: String,
    pub key_policy: ReadKeyPolicy,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ReadBound {
    pub key_base64: String,
    pub inclusive: bool,
}
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum ReadDirection {
    Ascending,
    Descending,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MessagePageProjection {
    Raw,
    Plain,
    Layout,
}

#[derive(Clone, Debug)]
pub struct ReadQuery {
    pub lower: Option<ReadBound>,
    pub upper: Option<ReadBound>,
    pub direction: ReadDirection,
    pub after_base64: Option<String>,
    pub limit: usize,
    pub include_values: bool,
}

#[derive(Clone)]
struct ReadIndex {
    tables: Vec<ReadTable>,
    cursor: CommittedCursor,
    data_version: i64,
}
struct ReadSnapshot {
    id: u64,
    cursor: CommittedCursor,
    tables: Vec<ReadTable>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Change {
    pub table: String,
    pub key_base64: String,
    #[serde(deserialize_with = "present_nullable")]
    pub before_base64: Option<String>,
    #[serde(deserialize_with = "present_nullable")]
    pub after_base64: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Manifest {
    #[serde(rename = "sourceID")]
    pub source_id: String,
    pub source_epoch: String,
    pub sequence: i64,
    #[serde(rename = "transactionID")]
    pub transaction_id: String,
    pub kind: String,
    pub previous_sequence: i64,
    #[serde(
        rename = "previousTransactionID",
        deserialize_with = "present_nullable"
    )]
    pub previous_transaction_id: Option<String>,
    #[serde(deserialize_with = "present_nullable")]
    pub previous_fingerprint: Option<String>,
    pub tables: Vec<String>,
    pub draft_before: DraftCursor,
    pub draft_after: DraftCursor,
    pub chunk_count: i64,
    pub transaction_fingerprint: String,
}
impl Manifest {
    fn cursor(&self) -> CommittedCursor {
        CommittedCursor {
            source_id: self.source_id.clone(),
            source_epoch: self.source_epoch.clone(),
            last_sequence: self.sequence,
            last_transaction_id: Some(self.transaction_id.clone()),
            last_fingerprint: Some(self.transaction_fingerprint.clone()),
        }
    }
    fn previous(&self) -> CommittedCursor {
        CommittedCursor {
            source_id: self.source_id.clone(),
            source_epoch: self.source_epoch.clone(),
            last_sequence: self.previous_sequence,
            last_transaction_id: self.previous_transaction_id.clone(),
            last_fingerprint: self.previous_fingerprint.clone(),
        }
    }
    fn validate(&self) -> Result<()> {
        self.cursor().validate()?;
        self.previous().validate()?;
        validate_tables(&self.tables)?;
        self.draft_before.validate()?;
        self.draft_after.validate()?;
        if self.sequence <= 0
            || self.previous_sequence.checked_add(1) != Some(self.sequence)
            || !(1..=MAX_CHUNKS).contains(&self.chunk_count)
            || !self.draft_after.succeeds(&self.draft_before)
            || !matches!(self.kind.as_str(), "baseline" | "delta")
            || (self.sequence == 1) != (self.kind == "baseline")
            || (self.kind == "baseline" && self.draft_before != self.draft_after)
        {
            return Err(Error::InvalidInput);
        }
        Ok(())
    }
    pub fn fingerprint(&self, chunk_fingerprints: &[String]) -> String {
        let mut hash = Sha256::new();
        frames(
            &mut hash,
            &[
                Some("NXH1.transaction.v1"),
                Some(&self.source_id),
                Some(&self.source_epoch),
                Some(&self.sequence.to_string()),
                Some(&self.transaction_id),
                Some(&self.kind),
                Some(&self.previous_sequence.to_string()),
                self.previous_transaction_id.as_deref(),
                self.previous_fingerprint.as_deref(),
                Some(&self.tables.len().to_string()),
            ],
        );
        for table in &self.tables {
            frame(&mut hash, Some(table));
        }
        self.draft_before.frame(&mut hash);
        self.draft_after.frame(&mut hash);
        frame(&mut hash, Some(&self.chunk_count.to_string()));
        for fingerprint in chunk_fingerprints {
            frame(&mut hash, Some(fingerprint));
        }
        finish_hash(hash)
    }
}

#[derive(Clone, Debug)]
pub struct Chunk {
    pub manifest: Manifest,
    pub chunk_index: i64,
    pub chunk_fingerprint: String,
    pub changes: Vec<Change>,
}
impl Chunk {
    pub fn fingerprint(&self) -> String {
        let mut hash = Sha256::new();
        frames(
            &mut hash,
            &[
                Some("NXH1.chunk.v1"),
                Some(&self.manifest.source_id),
                Some(&self.manifest.source_epoch),
                Some(&self.manifest.sequence.to_string()),
                Some(&self.manifest.transaction_id),
                Some(&self.chunk_index.to_string()),
                Some(&self.changes.len().to_string()),
            ],
        );
        for change in &self.changes {
            frames(
                &mut hash,
                &[
                    Some(&change.table),
                    Some(&change.key_base64),
                    change.before_base64.as_deref(),
                    change.after_base64.as_deref(),
                ],
            );
        }
        finish_hash(hash)
    }
    pub fn to_value(&self) -> Value {
        let mut value = serde_json::to_value(&self.manifest).expect("manifest serialization");
        value["chunkIndex"] = json!(self.chunk_index);
        value["chunkFingerprint"] = json!(self.chunk_fingerprint);
        value["changes"] = json!(self.changes);
        value
    }
    fn parse(bytes: &[u8]) -> Result<Self> {
        if bytes.len() > MAX_CHUNK_BYTES {
            return Err(Error::SnapshotTooLarge);
        }
        let mut value = parse_command_json(bytes).map_err(|_| Error::InvalidInput)?;
        let object = value.as_object_mut().ok_or(Error::InvalidInput)?;
        let chunk_index = object
            .remove("chunkIndex")
            .and_then(|v| v.as_i64())
            .ok_or(Error::InvalidInput)?;
        let chunk_fingerprint = object
            .remove("chunkFingerprint")
            .and_then(|v| v.as_str().map(str::to_owned))
            .ok_or(Error::InvalidInput)?;
        let changes: Vec<Change> =
            serde_json::from_value(object.remove("changes").ok_or(Error::InvalidInput)?)
                .map_err(|_| Error::InvalidInput)?;
        let manifest: Manifest = serde_json::from_value(value).map_err(|_| Error::InvalidInput)?;
        let chunk = Self {
            manifest,
            chunk_index,
            chunk_fingerprint,
            changes,
        };
        chunk.validate()?;
        Ok(chunk)
    }
    fn validate(&self) -> Result<()> {
        self.manifest.validate()?;
        if !(0..self.manifest.chunk_count).contains(&self.chunk_index)
            || self.chunk_fingerprint != self.fingerprint()
        {
            return Err(Error::InvalidInput);
        }
        for change in &self.changes {
            if self.manifest.tables.binary_search(&change.table).is_err() {
                return Err(Error::InvalidInput);
            }
            base64(&change.key_base64, MAX_KEY)?;
            for payload in [&change.before_base64, &change.after_base64]
                .into_iter()
                .flatten()
            {
                base64(payload, MAX_VALUE)?;
            }
            if self.manifest.kind == "baseline"
                && (change.before_base64.is_some() || change.after_base64.is_none())
            {
                return Err(Error::InvalidInput);
            }
        }
        Ok(())
    }
}

pub struct NativeHistoryRepository {
    connection: Connection,
    _database: File,
    _lock: super::OwnershipLock,
    path: PathBuf,
    lock_path: PathBuf,
    context: DraftContext,
    source: String,
    epoch: String,
    tables: Vec<String>,
    reload_required: bool,
    data_version: i64,
    snapshot_cache: Option<(i64, CommittedCursor, i64, String)>,
    read_index: Option<ReadIndex>,
    read_snapshot: Option<ReadSnapshot>,
    next_read_id: u64,
}

impl NativeHistoryRepository {
    pub fn open(
        path: impl AsRef<Path>,
        context: DraftContext,
        source: String,
        epoch: String,
        tables: Vec<String>,
        acknowledged: Option<CommittedCursor>,
    ) -> Result<Self> {
        context.validate().map_err(|_| Error::InvalidInput)?;
        uuid(&source)?;
        uuid(&epoch)?;
        validate_tables(&tables)?;
        if let Some(ack) = &acknowledged {
            ack.validate()?;
            if ack.source_id != source || ack.source_epoch != epoch {
                return Err(Error::WrongSource);
            }
        }
        let path = path.as_ref();
        if !path.is_absolute() {
            return Err(super::Error::InvalidPath.into());
        }
        let requires_existing = acknowledged.as_ref().is_some_and(|a| a.last_sequence > 0);
        reject_special(path)?;
        let file = if requires_existing {
            // A pruned source journal cannot bootstrap another store. Do not
            // create even an empty file if the acknowledged path disappears.
            std::fs::OpenOptions::new()
                .read(true)
                .write(true)
                .open(path)
                .map_err(|error| match error.kind() {
                    std::io::ErrorKind::NotFound => Error::Conflict,
                    _ => Error::Io(error),
                })?
        } else {
            private_file(path)?
        };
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
        if fresh && requires_existing {
            return Err(Error::Conflict);
        }
        if !fresh {
            // Validate before changing pragmas on any foreign or damaged file.
            let tx = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
            validate_database(&tx, &context, &source, &epoch, &tables)?;
            tx.commit()?;
        }
        let journal: String =
            connection.query_row("PRAGMA journal_mode=DELETE", [], |r| r.get(0))?;
        if !journal.eq_ignore_ascii_case("delete") {
            return Err(Error::InvalidDatabase);
        }
        connection.execute_batch(
            "PRAGMA synchronous=EXTRA; PRAGMA secure_delete=ON; PRAGMA temp_store=FILE; PRAGMA temp.cache_size=-2048;",
        )?;
        verify_durability(&connection)?;
        if fresh {
            let tx = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
            for (_, ddl) in DDL {
                tx.execute_batch(ddl)?;
            }
            tx.execute(
                "INSERT INTO owner VALUES(1,?1,?2,?3,?4,?5)",
                params![
                    context.account_id,
                    context.actor_id,
                    source,
                    epoch,
                    encode(&tables)?
                ],
            )?;
            tx.execute("INSERT INTO clock VALUES(1,0)", [])?;
            tx.pragma_update(None, "application_id", APPLICATION_ID)?;
            tx.pragma_update(None, "user_version", SCHEMA_VERSION)?;
            tx.commit()?;
        }
        File::open(canonical.parent().ok_or(super::Error::InvalidPath)?)?.sync_all()?;
        let tx = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
        validate_database(&tx, &context, &source, &epoch, &tables)?;
        if let Some(ack) = &acknowledged {
            verify_ack(&tx, &source, &epoch, ack)?;
        }
        let data_version = read_data_version(&tx)?;
        tx.commit()?;
        Ok(Self {
            connection,
            _database: file,
            _lock: lock,
            path: canonical,
            lock_path,
            context,
            source,
            epoch,
            tables,
            reload_required: false,
            data_version,
            snapshot_cache: None,
            read_index: None,
            read_snapshot: None,
            next_read_id: 1,
        })
    }
    pub fn requires_reload(&self) -> bool {
        self.reload_required
    }
    pub fn reload(&mut self) -> Result<()> {
        if self.read_snapshot.is_some() {
            return Err(Error::ReadBusy);
        }
        self.reload_required = true;
        self.snapshot_cache = None;
        self.read_index = None;
        self.verify_identity()?;
        verify_durability(&self.connection)?;
        if !self.connection.is_autocommit() {
            return Err(Error::ReloadRequired);
        }
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        validate_database(&tx, &self.context, &self.source, &self.epoch, &self.tables)?;
        self.data_version = read_data_version(&tx)?;
        tx.commit()?;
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
        let result = (|| {
            self.ready()?;
            if self.read_snapshot.is_some() {
                return status(&self.connection, &self.source, &self.epoch, &self.tables);
            }
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            audit_if_changed(
                &tx,
                &self.context,
                &self.source,
                &self.epoch,
                &self.tables,
                &mut self.data_version,
            )?;
            let result = status(&tx, &self.source, &self.epoch, &self.tables)?;
            tx.commit()?;
            self.verify_identity()?;
            Ok(result)
        })();
        self.finish(result)
    }
    pub fn apply_chunk_json(&mut self, bytes: &[u8]) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            if self.read_snapshot.is_some() {
                return Err(Error::ReadBusy);
            }
            let chunk = Chunk::parse(bytes)?;
            let manifest = &chunk.manifest;
            if manifest.source_id != self.source || manifest.source_epoch != self.epoch {
                return Err(Error::WrongSource);
            }
            if manifest.tables != self.tables {
                return Err(Error::Conflict);
            }
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            audit_if_changed(
                &tx,
                &self.context,
                &self.source,
                &self.epoch,
                &self.tables,
                &mut self.data_version,
            )?;
            let current = cursor(&tx, &self.source, &self.epoch)?;
            let changes = encode(&chunk.changes)?;
            if manifest.sequence <= current.last_sequence {
                let stored =
                    read_manifest(&tx, manifest.sequence)?.ok_or(Error::InvalidDatabase)?;
                let receipt:Option<(String,Vec<u8>)>=tx.query_row("SELECT fingerprint,changes FROM chunks WHERE sequence=?1 AND chunk_index=?2",params![manifest.sequence,chunk.chunk_index],|r|Ok((r.get(0)?,r.get(1)?))).optional()?;
                if stored != *manifest
                    || receipt != Some((chunk.chunk_fingerprint.clone(), changes))
                {
                    return Err(Error::Conflict);
                }
                let mut result = status(&tx, &self.source, &self.epoch, &self.tables)?;
                result["committed"] = json!(true);
                result["replayed"] = json!(true);
                result["ackCursor"] = json!(manifest.cursor());
                tx.commit()?;
                return Ok(result);
            }
            if current.last_sequence.checked_add(1) != Some(manifest.sequence) {
                return Err(Error::SequenceGap);
            }
            if manifest.previous() != current {
                return Err(Error::Conflict);
            }
            if let Some(previous) = read_manifest(&tx, current.last_sequence)? {
                if !manifest.draft_before.succeeds(&previous.draft_after) {
                    return Err(Error::Conflict);
                }
            }
            if let Some(staged) = pending_manifest(&tx)? {
                if staged != *manifest {
                    return Err(Error::Conflict);
                }
            } else {
                tx.execute("INSERT INTO pending VALUES(1,?1)", [encode(manifest)?])?;
            }
            let prior: Option<(String, Vec<u8>)> = tx
                .query_row(
                    "SELECT fingerprint,changes FROM pending_chunks WHERE chunk_index=?1",
                    [chunk.chunk_index],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()?;
            let replayed = prior.is_some();
            if let Some(prior) = prior {
                if prior != (chunk.chunk_fingerprint.clone(), changes) {
                    return Err(Error::Conflict);
                }
            } else {
                let received: i64 =
                    tx.query_row("SELECT count(*) FROM pending_chunks", [], |r| r.get(0))?;
                if chunk.chunk_index != received {
                    return Err(Error::SequenceGap);
                }
                let size: i64 = tx.query_row(
                    "SELECT COALESCE(sum(wire_bytes),0) FROM pending_chunks",
                    [],
                    |r| r.get(0),
                )?;
                if size < 0
                    || (size as u64)
                        .checked_add(encode(&chunk.to_value())?.len() as u64)
                        .is_none_or(|n| n > MAX_TRANSACTION_BYTES)
                {
                    return Err(Error::SnapshotTooLarge);
                }
                for change in &chunk.changes {
                    let inserted = tx.execute(
                        "INSERT OR IGNORE INTO pending_keys VALUES(?1,?2)",
                        params![change.table, change.key_base64],
                    )?;
                    if inserted != 1 {
                        return Err(Error::Conflict);
                    }
                }
                tx.execute(
                    "INSERT INTO pending_chunks VALUES(?1,?2,?3,?4)",
                    params![
                        chunk.chunk_index,
                        chunk.chunk_fingerprint,
                        changes,
                        encode(&chunk.to_value())?.len() as i64
                    ],
                )?;
            }
            let count: i64 =
                tx.query_row("SELECT count(*) FROM pending_chunks", [], |r| r.get(0))?;
            let committed = count == manifest.chunk_count;
            let index_tables = self.read_index.as_ref().and_then(|index| {
                (index.data_version == self.data_version && index.cursor == current)
                    .then_some(index.tables.as_slice())
            });
            if committed {
                commit_pending(&tx, manifest, index_tables)?;
            }
            let mut result = status(&tx, &self.source, &self.epoch, &self.tables)?;
            result["committed"] = json!(committed);
            result["replayed"] = json!(replayed);
            result["ackCursor"] = if committed {
                json!(manifest.cursor())
            } else {
                Value::Null
            };
            tx.commit()?;
            if committed {
                if let Some(index) = self.read_index.as_mut() {
                    if index.data_version == self.data_version && index.cursor == current {
                        index.cursor = manifest.cursor();
                    } else {
                        self.read_index = None;
                    }
                }
            }
            self.verify_identity()?;
            Ok(result)
        })();
        self.finish(result)
    }
    pub fn page(
        &mut self,
        expected: &CommittedCursor,
        after: Option<&RowKey>,
        limit: usize,
    ) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            if self.read_snapshot.is_some() {
                return Err(Error::ReadBusy);
            }
            expected.validate()?;
            if !(1..=512).contains(&limit) {
                return Err(Error::InvalidInput);
            }
            if let Some(key) = after {
                if self.tables.binary_search(&key.table).is_err() {
                    return Err(Error::InvalidInput);
                }
                base64(&key.key_base64, MAX_KEY)?;
            }
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            audit_if_changed(
                &tx,
                &self.context,
                &self.source,
                &self.epoch,
                &self.tables,
                &mut self.data_version,
            )?;
            let actual = cursor(&tx, &self.source, &self.epoch)?;
            if actual != *expected {
                return Err(Error::Conflict);
            }
            // A page cursor pins one immutable committed state. Hash that state
            // once, rather than rescanning the whole account for every page.
            // External commits invalidate it through the audited data_version.
            let (row_count, snapshot_fingerprint) = match &self.snapshot_cache {
                Some((version, cursor, count, fingerprint))
                    if *version == self.data_version && cursor == &actual =>
                {
                    (*count, fingerprint.clone())
                }
                _ => {
                    let (count, fingerprint) = snapshot_fingerprint(&tx, &actual, &self.tables)?;
                    self.snapshot_cache = Some((
                        self.data_version,
                        actual.clone(),
                        count,
                        fingerprint.clone(),
                    ));
                    (count, fingerprint)
                }
            };
            let mut query=tx.prepare("SELECT table_name,key_b64,sequence,initial_sequence,initial_payload,payload,checksum FROM records WHERE payload IS NOT NULL AND (?1 IS NULL OR (table_name,key_b64)>(?1,?2)) ORDER BY table_name,key_b64 LIMIT ?3")?;
            let mut rows = query.query(params![
                after.map(|a| a.table.as_str()),
                after.map(|a| a.key_base64.as_str()),
                (limit + 1) as i64
            ])?;
            let mut records = Vec::new();
            let mut next = None;
            let mut size = 0usize;
            while let Some(row) = rows.next()? {
                if records.len() == limit {
                    next = records
                        .last()
                        .map(|v: &Value| json!({"table":v["table"],"keyBase64":v["keyBase64"]}));
                    break;
                }
                let record = StoredRecord::from_row(row)?;
                record.validate()?;
                let value = json!({"table":record.table,"keyBase64":record.key,"payloadBase64":record.payload});
                let next_size = size
                    .checked_add(encode(&value)?.len())
                    .ok_or(Error::SnapshotTooLarge)?;
                if next_size > MAX_CHUNK_BYTES - 16384 {
                    if records.is_empty() {
                        return Err(Error::SnapshotTooLarge);
                    }
                    next = records
                        .last()
                        .map(|v: &Value| json!({"table":v["table"],"keyBase64":v["keyBase64"]}));
                    break;
                }
                size = next_size;
                records.push(value);
            }
            drop(rows);
            drop(query);
            let result = json!({"cursor":actual,"records":records,"next":next,"rowCount":row_count,"snapshotFingerprint":snapshot_fingerprint,"authority":"native","networkAuthorized":false});
            if encode(&result)?.len() > MAX_CHUNK_BYTES {
                return Err(Error::SnapshotTooLarge);
            }
            tx.commit()?;
            self.verify_identity()?;
            Ok(result)
        })();
        self.finish(result)
    }
}

impl NativeHistoryRepository {
    /// Pins one verified committed state until read_end. The caller owns the
    /// serial session and must not attempt to drain writes while this is held.
    pub fn read_begin(
        &mut self,
        expected: &CommittedCursor,
        expected_draft: Option<&DraftCursor>,
        tables: &[ReadTable],
    ) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            if self.read_snapshot.is_some() {
                return Err(Error::ReadBusy);
            }
            expected.validate()?;
            if let Some(draft) = expected_draft {
                draft.validate()?;
            }
            validate_read_tables(tables, &self.tables)?;
            let id = self.next_read_id;
            let next_id = id.checked_add(1).ok_or(Error::ReadBusy)?;
            let mut tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            audit_if_changed(
                &tx,
                &self.context,
                &self.source,
                &self.epoch,
                &self.tables,
                &mut self.data_version,
            )?;
            let actual = cursor(&tx, &self.source, &self.epoch)?;
            let draft = read_manifest(&tx, actual.last_sequence)?.map(|m| m.draft_after);
            if actual != *expected || draft.as_ref() != expected_draft {
                return Err(Error::Conflict);
            }
            if self.read_index.as_ref().is_none_or(|index| {
                index.cursor != actual
                    || index.data_version != self.data_version
                    || index.tables != tables
            }) {
                rebuild_read_index(&tx, tables)?;
            }
            super::verify_file_identity(&self.path, &self._database)?;
            super::verify_file_identity(&self.lock_path, self._lock.file())?;
            let reply = json!({"readID":id,"cursor":actual,"draftCursor":draft,
                "tables":tables,"storage":"rust","networkAuthorized":false});
            // Successful ownership transfers to read_snapshot. On every earlier
            // error the ordinary Transaction drop rolls back the temporary index.
            tx.set_drop_behavior(rusqlite::DropBehavior::Ignore);
            drop(tx);
            self.read_index = Some(ReadIndex {
                tables: tables.to_vec(),
                cursor: actual.clone(),
                data_version: self.data_version,
            });
            self.read_snapshot = Some(ReadSnapshot {
                id,
                cursor: actual,
                tables: tables.to_vec(),
            });
            self.next_read_id = next_id;
            Ok(reply)
        })();
        self.finish(result)
    }

    /// Extract only pending queue candidates, at the exact committed source witness.
    /// t4/t7 remain opaque native payloads; media bytes remain owned by MediaBox.
    pub(crate) fn outbox_snapshot(
        &mut self,
        expected: &CommittedCursor,
        expected_draft: Option<&DraftCursor>,
    ) -> Result<super::native_outbox::SourceSnapshot> {
        let result = (|| {
            self.ready()?;
            expected.validate()?;
            if let Some(draft) = expected_draft {
                draft.validate()?;
            }
            if self.read_snapshot.is_some() {
                return Err(Error::ReadBusy);
            }
            for table in ["t11", "t4", "t7"] {
                if !self.tables.iter().any(|t| t == table) {
                    return Err(Error::Conflict);
                }
            }
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            audit_if_changed(
                &tx,
                &self.context,
                &self.source,
                &self.epoch,
                &self.tables,
                &mut self.data_version,
            )?;
            let actual = cursor(&tx, &self.source, &self.epoch)?;
            let draft = read_manifest(&tx, actual.last_sequence)?.map(|m| m.draft_after);
            if actual != *expected
                || draft.as_ref() != expected_draft
                || pending_manifest(&tx)?.is_some()
            {
                return Err(Error::Conflict);
            }
            let mut candidates = Vec::new();
            let mut bytes = 0usize;
            {
                let mut stmt = tx.prepare("SELECT table_name,key_b64,sequence,initial_sequence,initial_payload,payload,checksum FROM records WHERE table_name='t11' AND payload IS NOT NULL ORDER BY key_b64")?;
                let mut rows = stmt.query([])?;
                while let Some(row) = rows.next()? {
                    if candidates.len() >= super::native_outbox::MAX_CANDIDATES {
                        return Err(Error::SnapshotTooLarge);
                    }
                    let queue = StoredRecord::from_row(row)?;
                    queue.validate()?;
                    if queue.payload.as_deref() != Some("") {
                        return Err(Error::Conflict);
                    }
                    let id = NativeMessageId::from_queue_key(&decoded_key(&queue.key)?)?;
                    let message = resolve_message(&tx, id)?.ok_or(Error::Conflict)?;
                    let candidate = super::native_outbox::SourceCandidate {
                        queue_key_base64: queue.key,
                        queue_payload_base64: queue.payload.ok_or(Error::Conflict)?,
                        index_key_base64: message.index_key_base64,
                        index_payload_base64: message.index_payload_base64,
                        history_key_base64: message.history_key_base64,
                        history_payload_base64: message.history_payload_base64,
                    };
                    bytes = bytes
                        .checked_add(encode(&candidate)?.len())
                        .ok_or(Error::SnapshotTooLarge)?;
                    if bytes > super::native_outbox::MAX_SNAPSHOT_BYTES {
                        return Err(Error::SnapshotTooLarge);
                    }
                    candidates.push(candidate);
                }
            }
            tx.commit()?;
            self.verify_identity()?;
            Ok(super::native_outbox::SourceSnapshot {
                context: self.context.clone(),
                cursor: actual,
                draft_cursor: draft,
                candidates,
            })
        })();
        self.finish(result)
    }

    /// Resolve a message by its stable scoped identity within an open read.
    /// Both the index and message bytes belong to the same committed transaction.
    pub fn read_message(&mut self, read_id: u64, id: NativeMessageId) -> Result<Value> {
        self.read_message_view(read_id, id, NativeMessageView::Raw)
    }

    pub fn read_message_view(
        &mut self,
        read_id: u64,
        id: NativeMessageId,
        view: NativeMessageView,
    ) -> Result<Value> {
        let result = (|| {
            let (snapshot, index_policy) = self.pinned(read_id, "t4")?;
            let history_policy = snapshot
                .tables
                .iter()
                .find(|table| table.table == "t7")
                .ok_or(Error::InvalidInput)?
                .key_policy;
            if (index_policy, history_policy) != (ReadKeyPolicy::Blob, ReadKeyPolicy::Blob) {
                return Err(Error::InvalidInput);
            }
            let message = match resolve_message(&self.connection, id)? {
                None => Value::Null,
                Some(row) => match view {
                    NativeMessageView::Raw => json!(row),
                    NativeMessageView::Preview => {
                        let bytes = decode_base64_bytes(&row.history_payload_base64, MAX_VALUE)?;
                        let body = envelope::decode(&bytes)?;
                        json!({"timestamp": row.timestamp, "incoming": row.incoming, "body": body})
                    }
                    NativeMessageView::Object { section, index } => {
                        let bytes = decode_base64_bytes(&row.history_payload_base64, MAX_VALUE)?;
                        let object = envelope::read_object(&bytes, section, index)?;
                        json!({"timestamp": row.timestamp, "incoming": row.incoming, "object": object})
                    }
                },
            };
            self.verify_identity()?;
            Ok(json!({"readID":read_id, "cursor":snapshot.cursor, "id":id, "message":message}))
        })();
        self.finish(result)
    }

    /// Read the stored media descriptor within the same account and pinned cursor
    /// as its referencing message. Referenced messages and file data are separate reads.
    pub fn read_media(&mut self, read_id: u64, id: NativeMediaId) -> Result<Value> {
        let result = (|| {
            let (snapshot, policy) = self.pinned(read_id, "t6")?;
            if policy != ReadKeyPolicy::Blob {
                return Err(Error::InvalidInput);
            }
            let media = read_record(&self.connection, "t6", &id.key())?
                .and_then(|record| record.payload)
                .map(|payload| envelope::decode_media(&decode_base64_bytes(&payload, MAX_VALUE)?))
                .transpose()?;
            self.verify_identity()?;
            Ok(json!({"readID":read_id, "cursor":snapshot.cursor, "id":id, "media":media}))
        })();
        self.finish(result)
    }

    pub fn read_end(&mut self, read_id: u64) -> Result<Value> {
        let result = (|| {
            if self
                .read_snapshot
                .as_ref()
                .is_none_or(|read| read.id != read_id)
            {
                return Err(Error::ReadClosed);
            }
            // A failed read must still release its lock. It never makes a bad
            // snapshot usable again; reload remains required after the cleanup.
            if self.reload_required {
                self.connection.execute_batch("ROLLBACK")?;
                self.read_snapshot = None;
                self.read_index = None;
                return Ok(json!({"readID":read_id,"ended":true}));
            }
            if let Err(error) = self.verify_identity() {
                self.connection.execute_batch("ROLLBACK")?;
                self.read_snapshot = None;
                self.read_index = None;
                return Err(error);
            }
            if let Err(error) = self.connection.execute_batch("COMMIT") {
                let _ = self.connection.execute_batch("ROLLBACK");
                self.read_snapshot = None;
                self.read_index = None;
                return Err(error.into());
            }
            self.read_snapshot = None;
            Ok(json!({"readID":read_id,"ended":true}))
        })();
        self.finish(result)
    }

    fn pinned(&self, read_id: u64, table: &str) -> Result<(&ReadSnapshot, ReadKeyPolicy)> {
        self.ready()?;
        let read = self.read_snapshot.as_ref().ok_or(Error::ReadClosed)?;
        if read.id != read_id {
            return Err(Error::ReadClosed);
        }
        if self.connection.is_autocommit() {
            return Err(Error::InvalidDatabase);
        }
        let policy = read
            .tables
            .iter()
            .find(|entry| entry.table == table)
            .ok_or(Error::InvalidInput)?
            .key_policy;
        Ok((read, policy))
    }

    pub fn read_get(&mut self, read_id: u64, table: &str, key_base64: &str) -> Result<Value> {
        self.read_point(read_id, table, key_base64, false)
    }
    pub fn read_exists(&mut self, read_id: u64, table: &str, key_base64: &str) -> Result<Value> {
        self.read_point(read_id, table, key_base64, true)
    }
    fn read_point(
        &mut self,
        read_id: u64,
        table: &str,
        key_base64: &str,
        existence: bool,
    ) -> Result<Value> {
        let result = (|| {
            let (read, policy) = self.pinned(read_id, table)?;
            ordered_key(key_base64, policy)?;
            let payload = read_record(&self.connection, table, key_base64)?.and_then(|r| r.payload);
            let mut result =
                json!({"readID":read_id,"cursor":read.cursor,"table":table,"keyBase64":key_base64});
            if existence {
                result["exists"] = json!(payload.is_some());
            } else {
                result["payloadBase64"] = json!(payload);
            }
            self.verify_identity()?;
            Ok(result)
        })();
        self.finish(result)
    }

    pub fn read_count(
        &mut self,
        read_id: u64,
        table: &str,
        lower: Option<&ReadBound>,
        upper: Option<&ReadBound>,
    ) -> Result<Value> {
        let result = (|| {
            let (read, policy) = self.pinned(read_id, table)?;
            let (filter, parameters) =
                ordered_filter(table, policy, lower, upper, None, ReadDirection::Ascending)?;
            let count: i64 = self.connection.query_row(
                &format!("SELECT count(*) FROM temp.nexus_read_index i WHERE {filter}"),
                rusqlite::params_from_iter(parameters),
                |row| row.get(0),
            )?;
            self.verify_identity()?;
            Ok(json!({"readID":read_id,"cursor":read.cursor,"table":table,"count":count}))
        })();
        self.finish(result)
    }

    pub fn read_query(&mut self, read_id: u64, table: &str, query: &ReadQuery) -> Result<Value> {
        self.read_query_with_plain_messages(read_id, table, query, false)
    }

    pub fn read_query_with_plain_messages(
        &mut self,
        read_id: u64,
        table: &str,
        query: &ReadQuery,
        include_plain_messages: bool,
    ) -> Result<Value> {
        self.read_query_projected(
            read_id,
            table,
            query,
            if include_plain_messages {
                MessagePageProjection::Plain
            } else {
                MessagePageProjection::Raw
            },
        )
    }

    pub fn read_query_projected(
        &mut self,
        read_id: u64,
        table: &str,
        query: &ReadQuery,
        projection: MessagePageProjection,
    ) -> Result<Value> {
        let result = (|| {
            let (read, policy) = self.pinned(read_id, table)?;
            if !(1..=512).contains(&query.limit)
                || (projection != MessagePageProjection::Raw
                    && (table != "t7" || !query.include_values || policy != ReadKeyPolicy::Blob))
            {
                return Err(Error::InvalidInput);
            }
            let (filter, mut parameters) = ordered_filter(
                table,
                policy,
                query.lower.as_ref(),
                query.upper.as_ref(),
                query.after_base64.as_deref(),
                query.direction,
            )?;
            let column = order_column(policy);
            let order = if query.direction == ReadDirection::Ascending {
                "ASC"
            } else {
                "DESC"
            };
            let selection = if query.include_values {
                "r.table_name,r.key_b64,r.sequence,r.initial_sequence,r.initial_payload,r.payload,r.checksum"
            } else {
                "i.key_b64"
            };
            let join = if query.include_values {
                " JOIN main.records r ON r.table_name=i.table_name AND r.key_b64=i.key_b64"
            } else {
                ""
            };
            parameters.push(rusqlite::types::Value::Integer((query.limit + 1) as i64));
            let sql = format!(
                "SELECT {selection} FROM temp.nexus_read_index i{join} WHERE {filter} ORDER BY i.{column} {order} LIMIT ?{}",
                parameters.len()
            );
            let mut statement = self.connection.prepare(&sql)?;
            let mut rows = statement.query(rusqlite::params_from_iter(parameters))?;
            let mut records: Vec<Value> = Vec::new();
            let mut size = 0usize;
            let mut next: Option<String> = None;
            while let Some(row) = rows.next()? {
                if records.len() == query.limit {
                    next = records
                        .last()
                        .and_then(|v| v["keyBase64"].as_str())
                        .map(str::to_owned);
                    break;
                }
                let value = if query.include_values {
                    let record = StoredRecord::from_row(row)?;
                    record.validate()?;
                    let payload = record.payload.as_deref().ok_or(Error::InvalidDatabase)?;
                    let mut result = json!({"keyBase64":record.key,"payloadBase64":payload});
                    if let Some((key, metadata)) = record.message_projection(payload, projection) {
                        result[key] = metadata;
                    }
                    result
                } else {
                    json!({"keyBase64":row.get::<_, String>(0)?,"payloadBase64":null})
                };
                let new_size = size
                    .checked_add(encode(&value)?.len())
                    .ok_or(Error::SnapshotTooLarge)?;
                // The continuation repeats the last raw key, which can itself
                // occupy over a MiB. Reserve it while choosing the page, rather
                // than failing an otherwise pageable range after construction.
                let with_continuation = new_size
                    .checked_add(encode(&value["keyBase64"])?.len())
                    .ok_or(Error::SnapshotTooLarge)?;
                if with_continuation > MAX_CHUNK_BYTES - 16384 {
                    if records.is_empty() {
                        return Err(Error::SnapshotTooLarge);
                    }
                    next = records
                        .last()
                        .and_then(|v| v["keyBase64"].as_str())
                        .map(str::to_owned);
                    break;
                }
                size = new_size;
                records.push(value);
            }
            let result = json!({"readID":read_id,"cursor":read.cursor,"table":table,
                "records":records,"nextBase64":next,"includesValues":query.include_values});
            if encode(&result)?.len() > MAX_CHUNK_BYTES {
                return Err(Error::SnapshotTooLarge);
            }
            self.verify_identity()?;
            Ok(result)
        })();
        self.finish(result)
    }
}

/// The default preserves source bytes. The preview decodes the historical message
/// envelope without hydrating attached objects from other tables.
#[derive(Clone, Copy, Default, Deserialize)]
#[serde(rename_all = "snake_case", deny_unknown_fields)]
pub enum NativeMessageView {
    #[default]
    Raw,
    Preview,
    Object {
        section: NativeMessageObjectSection,
        index: usize,
    },
}

#[derive(Clone, Copy, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NativeMessageObjectSection {
    Attribute,
    EmbeddedMedia,
    ReferencedMedia,
    CustomTag,
}

/// Media identities share their signed integer representation with references
/// embedded in message envelopes. Table keys sort those fields in big-endian order.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct NativeMediaId {
    pub namespace: i32,
    pub id: i64,
}

impl NativeMediaId {
    fn key(self) -> String {
        let mut key = [0; 12];
        key[..4].copy_from_slice(&self.namespace.to_be_bytes());
        key[4..].copy_from_slice(&self.id.to_be_bytes());
        encode_base64(&key)
    }
}

/// Composite identity stored in the native history index. The owning account
/// is already bound to the repository and its read handle.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct NativeMessageId {
    #[serde(rename = "peerID")]
    pub peer_id: i64,
    pub namespace: i32,
    pub id: i32,
}

impl NativeMessageId {
    fn from_queue_key(bytes: &[u8]) -> Result<Self> {
        let (namespace, rest) = bytes.split_first_chunk::<4>().ok_or(Error::Conflict)?;
        let (id, peer) = rest.split_first_chunk::<4>().ok_or(Error::Conflict)?;
        Ok(Self {
            namespace: i32::from_be_bytes(*namespace),
            id: i32::from_be_bytes(*id),
            peer_id: i64::from_be_bytes(peer.try_into().map_err(|_| Error::Conflict)?),
        })
    }

    fn index_key(self) -> String {
        let mut key = [0; 16];
        key[..8].copy_from_slice(&self.peer_id.to_be_bytes());
        key[8..12].copy_from_slice(&self.namespace.to_be_bytes());
        key[12..].copy_from_slice(&self.id.to_be_bytes());
        encode_base64(&key)
    }

    fn history_key(self, timestamp: i32) -> String {
        let mut key = [0; 20];
        key[..8].copy_from_slice(&self.peer_id.to_be_bytes());
        key[8..12].copy_from_slice(&self.namespace.to_be_bytes());
        key[12..16].copy_from_slice(&timestamp.to_be_bytes());
        key[16..].copy_from_slice(&self.id.to_be_bytes());
        encode_base64(&key)
    }
}

/// Exact committed t7 bytes presented to the initial dispatch coordinator.
#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct DispatchHistoryRecord {
    pub key_base64: String,
    pub payload_base64: String,
}

pub(super) struct TextDeliveryIdentity {
    global: Option<i64>,
    attribute: Option<i64>,
}
impl TextDeliveryIdentity {
    pub(super) fn matches(&self, nonce: i64) -> bool {
        self.global == Some(nonce) && self.attribute == Some(nonce)
    }
}

impl DispatchHistoryRecord {
    pub(super) fn pending_text_nonces(
        &self,
        native_id: &str,
    ) -> Result<Option<TextDeliveryIdentity>> {
        let bytes = decode_base64_bytes(&self.key_base64, 20)?;
        let key: &[u8; 20] = bytes
            .as_slice()
            .try_into()
            .map_err(|_| Error::InvalidInput)?;
        let (peer, tail) = key.split_first_chunk::<8>().ok_or(Error::InvalidInput)?;
        let (namespace, tail) = tail.split_first_chunk::<4>().ok_or(Error::InvalidInput)?;
        let (_, id) = tail.split_first_chunk::<4>().ok_or(Error::InvalidInput)?;
        let peer = i64::from_be_bytes(*peer);
        let namespace = i32::from_be_bytes(*namespace);
        let id = i32::from_be_bytes(id.try_into().map_err(|_| Error::InvalidInput)?);
        if native_id != format!("{peer}:{namespace}:{id}") {
            return Err(Error::InvalidInput);
        }
        let payload = decode_base64_bytes(&self.payload_base64, 64 * 1024)?;
        Ok(envelope::pending_text_nonces(&payload))
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ResolvedMessage {
    timestamp: i32,
    incoming: bool,
    index_key_base64: String,
    index_payload_base64: String,
    history_key_base64: String,
    history_payload_base64: String,
}

fn resolve_message(
    connection: &Connection,
    id: NativeMessageId,
) -> Result<Option<ResolvedMessage>> {
    let index_key_base64 = id.index_key();
    let Some(index_payload_base64) =
        read_record(connection, "t4", &index_key_base64)?.and_then(|r| r.payload)
    else {
        return Ok(None);
    };
    // read_record validated the entire base64 string. Decode just the header,
    // retaining any extension bytes verbatim in the result and outbox receipt.
    let header = decoded_key(&index_payload_base64[..index_payload_base64.len().min(8)])?;
    let (&flags, tail) = header.split_first().ok_or(Error::Conflict)?;
    if flags & 1 != 0 {
        // Historical non-message index entries have no message to return.
        // A queue reference to one is rejected by outbox_snapshot.
        return Ok(None);
    }
    let timestamp = i32::from_le_bytes(*tail.first_chunk::<4>().ok_or(Error::Conflict)?);
    let history_key_base64 = id.history_key(timestamp);
    let history_payload_base64 = read_record(connection, "t7", &history_key_base64)?
        .and_then(|r| r.payload)
        .filter(|v| !v.is_empty())
        .ok_or(Error::Conflict)?;
    Ok(Some(ResolvedMessage {
        timestamp,
        incoming: flags & 2 != 0,
        index_key_base64,
        index_payload_base64,
        history_key_base64,
        history_payload_base64,
    }))
}

fn validate_read_tables(tables: &[ReadTable], manifest: &[String]) -> Result<()> {
    if tables.is_empty() || tables.len() > manifest.len() {
        return Err(Error::InvalidInput);
    }
    let mut previous: Option<&str> = None;
    for table in tables {
        if manifest.binary_search(&table.table).is_err()
            || previous.is_some_and(|p| p >= table.table.as_str())
        {
            return Err(Error::InvalidInput);
        }
        previous = Some(&table.table);
    }
    Ok(())
}
fn order_column(policy: ReadKeyPolicy) -> &'static str {
    match policy {
        ReadKeyPolicy::Blob => "key_blob",
        ReadKeyPolicy::Int64 => "key_int",
    }
}
fn decoded_key(value: &str) -> Result<Vec<u8>> {
    decode_base64_bytes(value, MAX_KEY)
}
fn decode_base64_bytes(value: &str, maximum: usize) -> Result<Vec<u8>> {
    base64(value, maximum)?;
    let mut result = Vec::with_capacity(value.len() / 4 * 3);
    for part in value.as_bytes().chunks_exact(4) {
        let a = base64_digit(part[0]).ok_or(Error::InvalidInput)?;
        let b = base64_digit(part[1]).ok_or(Error::InvalidInput)?;
        result.push((a << 2) | (b >> 4));
        if part[2] != b'=' {
            let c = base64_digit(part[2]).ok_or(Error::InvalidInput)?;
            result.push((b << 4) | (c >> 2));
            if part[3] != b'=' {
                let d = base64_digit(part[3]).ok_or(Error::InvalidInput)?;
                result.push((c << 6) | d);
            }
        }
    }
    Ok(result)
}
fn ordered_key(value: &str, policy: ReadKeyPolicy) -> Result<rusqlite::types::Value> {
    let key = decoded_key(value)?;
    Ok(match policy {
        ReadKeyPolicy::Blob => rusqlite::types::Value::Blob(key),
        ReadKeyPolicy::Int64 => rusqlite::types::Value::Integer(i64::from_be_bytes(
            key.try_into().map_err(|_| Error::InvalidInput)?,
        )),
    })
}
fn ordered_filter(
    table: &str,
    policy: ReadKeyPolicy,
    lower: Option<&ReadBound>,
    upper: Option<&ReadBound>,
    after: Option<&str>,
    direction: ReadDirection,
) -> Result<(String, Vec<rusqlite::types::Value>)> {
    let mut sql = "i.table_name=?1".to_owned();
    let mut parameters = vec![rusqlite::types::Value::Text(table.to_owned())];
    let column = order_column(policy);
    for (bound, lower) in [(lower, true), (upper, false)] {
        if let Some(bound) = bound {
            let comparison = match (lower, bound.inclusive) {
                (true, true) => ">=",
                (true, false) => ">",
                (false, true) => "<=",
                (false, false) => "<",
            };
            parameters.push(ordered_key(&bound.key_base64, policy)?);
            sql.push_str(&format!(" AND i.{column}{comparison}?{}", parameters.len()));
        }
    }
    if let Some(after) = after {
        parameters.push(ordered_key(after, policy)?);
        let comparison = if direction == ReadDirection::Ascending {
            ">"
        } else {
            "<"
        };
        sql.push_str(&format!(" AND i.{column}{comparison}?{}", parameters.len()));
    }
    Ok((sql, parameters))
}
fn rebuild_read_index(connection: &Connection, tables: &[ReadTable]) -> Result<()> {
    connection.execute_batch(
        "CREATE TEMP TABLE IF NOT EXISTS nexus_read_index (
        table_name TEXT NOT NULL,key_b64 TEXT NOT NULL,key_blob BLOB,key_int INTEGER,
        PRIMARY KEY(table_name,key_b64)) STRICT, WITHOUT ROWID;
        CREATE INDEX IF NOT EXISTS temp.nexus_read_blob ON nexus_read_index(table_name,key_blob);
        CREATE INDEX IF NOT EXISTS temp.nexus_read_int ON nexus_read_index(table_name,key_int);
        DELETE FROM temp.nexus_read_index;",
    )?;
    let mut statement = connection.prepare("SELECT table_name,key_b64,sequence,initial_sequence,initial_payload,payload,checksum FROM records WHERE table_name=?1 AND payload IS NOT NULL")?;
    for table in tables {
        let mut rows = statement.query([&table.table])?;
        while let Some(row) = rows.next()? {
            let record = StoredRecord::from_row(row)?;
            record.validate()?;
            update_read_index(connection, &record, table.key_policy)?;
        }
    }
    Ok(())
}
fn update_read_index(
    connection: &Connection,
    record: &StoredRecord,
    policy: ReadKeyPolicy,
) -> Result<()> {
    if record.payload.is_none() {
        connection.execute(
            "DELETE FROM temp.nexus_read_index WHERE table_name=?1 AND key_b64=?2",
            params![record.table, record.key],
        )?;
    } else {
        let key = ordered_key(&record.key, policy)?;
        let (blob, integer) = match policy {
            ReadKeyPolicy::Blob => (key, rusqlite::types::Value::Null),
            ReadKeyPolicy::Int64 => (rusqlite::types::Value::Null, key),
        };
        connection.execute("INSERT INTO temp.nexus_read_index VALUES(?1,?2,?3,?4)
            ON CONFLICT(table_name,key_b64) DO UPDATE SET key_blob=excluded.key_blob,key_int=excluded.key_int",
            params![record.table,record.key,blob,integer])?;
    }
    Ok(())
}

fn commit_pending(
    connection: &Connection,
    manifest: &Manifest,
    read_tables: Option<&[ReadTable]>,
) -> Result<()> {
    let mut statement = connection.prepare(
        "SELECT chunk_index,fingerprint,changes,wire_bytes FROM pending_chunks ORDER BY chunk_index",
    )?;
    let mut rows = statement.query([])?;
    let mut fingerprints = Vec::new();
    while let Some(row) = rows.next()? {
        let index: i64 = row.get(0)?;
        if index != fingerprints.len() as i64 {
            return Err(Error::SequenceGap);
        }
        let chunk = stored_chunk(row, manifest)?;
        fingerprints.push(chunk.chunk_fingerprint);
    }
    if fingerprints.len() as i64 != manifest.chunk_count
        || manifest.fingerprint(&fingerprints) != manifest.transaction_fingerprint
    {
        return Err(Error::Conflict);
    }
    drop(rows);
    drop(statement);
    connection.execute(
        "INSERT INTO transactions VALUES(?1,?2,?3,?4)",
        params![
            manifest.sequence,
            manifest.transaction_id,
            manifest.transaction_fingerprint,
            encode(manifest)?
        ],
    )?;
    let mut statement = connection.prepare(
        "SELECT chunk_index,fingerprint,changes,wire_bytes FROM pending_chunks ORDER BY chunk_index",
    )?;
    let mut rows = statement.query([])?;
    while let Some(row) = rows.next()? {
        let chunk = stored_chunk(row, manifest)?;
        for change in &chunk.changes {
            let prior = read_record(connection, &change.table, &change.key_base64)?;
            if prior.as_ref().and_then(|r| r.payload.as_ref()) != change.before_base64.as_ref() {
                return Err(Error::Conflict);
            }
            let (initial_sequence, initial) = match prior {
                Some(r) => (r.initial_sequence, r.initial),
                None => (manifest.sequence, change.after_base64.clone()),
            };
            let record = StoredRecord {
                table: change.table.clone(),
                key: change.key_base64.clone(),
                sequence: manifest.sequence,
                initial_sequence,
                initial,
                payload: change.after_base64.clone(),
                checksum: String::new(),
            };
            connection.execute(
                "INSERT INTO events VALUES(?1,?2,?3,?4,?5)",
                params![
                    manifest.sequence,
                    change.table,
                    change.key_base64,
                    payload_hash(change.before_base64.as_deref()),
                    payload_hash(change.after_base64.as_deref())
                ],
            )?;
            connection.execute("INSERT INTO records VALUES(?1,?2,?3,?4,?5,?6,?7) ON CONFLICT(table_name,key_b64) DO UPDATE SET sequence=excluded.sequence,payload=excluded.payload,checksum=excluded.checksum",params![record.table,record.key,record.sequence,record.initial_sequence,record.initial,record.payload,record.checksum()])?;
            if let Some(table) =
                read_tables.and_then(|tables| tables.iter().find(|t| t.table == record.table))
            {
                update_read_index(connection, &record, table.key_policy)?;
            }
        }
    }
    drop(rows);
    drop(statement);
    connection.execute(
        "INSERT INTO chunks SELECT ?1,chunk_index,fingerprint,changes,wire_bytes FROM pending_chunks",
        [manifest.sequence],
    )?;
    connection.execute(
        "UPDATE clock SET sequence=?1 WHERE singleton=1",
        [manifest.sequence],
    )?;
    connection.execute("DELETE FROM pending_keys", [])?;
    connection.execute("DELETE FROM pending_chunks", [])?;
    connection.execute("DELETE FROM pending", [])?;
    Ok(())
}

struct StoredRecord {
    table: String,
    key: String,
    sequence: i64,
    initial_sequence: i64,
    initial: Option<String>,
    payload: Option<String>,
    checksum: String,
}
impl StoredRecord {
    fn message_projection(
        &self,
        payload: &str,
        projection: MessagePageProjection,
    ) -> Option<(&'static str, Value)> {
        const MAX_PROJECTED_RECORD_BYTES: usize = 64 * 1024;
        if projection == MessagePageProjection::Raw {
            return None;
        }
        // A canonical 20-byte t7 composite key has 27 base64 digits and one padding byte.
        if self.key.len() != 28
            || !self.key.ends_with('=')
            || self.key.ends_with("==")
            || payload.len() > MAX_PROJECTED_RECORD_BYTES.div_ceil(3) * 4
        {
            return None;
        }
        let bytes = decode_base64_bytes(payload, MAX_PROJECTED_RECORD_BYTES).ok()?;
        match projection {
            MessagePageProjection::Raw => None,
            MessagePageProjection::Plain => {
                Some(("plainMessage", json!(envelope::plain_message(&bytes)?)))
            }
            MessagePageProjection::Layout => {
                Some(("messageLayout", json!(envelope::message_layout(&bytes)?)))
            }
        }
    }

    fn from_row(row: &rusqlite::Row<'_>) -> Result<Self> {
        Ok(Self {
            table: row.get(0)?,
            key: row.get(1)?,
            sequence: row.get(2)?,
            initial_sequence: row.get(3)?,
            initial: row.get(4)?,
            payload: row.get(5)?,
            checksum: row.get(6)?,
        })
    }
    fn checksum(&self) -> String {
        let mut hash = Sha256::new();
        frames(
            &mut hash,
            &[
                Some("NXH1.record.v1"),
                Some(&self.table),
                Some(&self.key),
                Some(&self.sequence.to_string()),
                Some(&self.initial_sequence.to_string()),
                self.initial.as_deref(),
                self.payload.as_deref(),
            ],
        );
        finish_hash(hash)
    }
    fn validate(&self) -> Result<()> {
        if self.sequence < 1
            || !(1..=self.sequence).contains(&self.initial_sequence)
            || self.checksum != self.checksum()
        {
            return Err(Error::InvalidDatabase);
        }
        base64(&self.key, MAX_KEY).map_err(|_| Error::InvalidDatabase)?;
        for payload in [&self.initial, &self.payload].into_iter().flatten() {
            base64(payload, MAX_VALUE).map_err(|_| Error::InvalidDatabase)?;
        }
        Ok(())
    }
}
fn read_record(connection: &Connection, table: &str, key: &str) -> Result<Option<StoredRecord>> {
    let mut statement=connection.prepare("SELECT table_name,key_b64,sequence,initial_sequence,initial_payload,payload,checksum FROM records WHERE table_name=?1 AND key_b64=?2")?;
    let mut rows = statement.query(params![table, key])?;
    match rows.next()? {
        Some(row) => {
            let record = StoredRecord::from_row(row)?;
            record.validate()?;
            Ok(Some(record))
        }
        None => Ok(None),
    }
}
fn read_manifest(connection: &Connection, sequence: i64) -> Result<Option<Manifest>> {
    let bytes: Option<Vec<u8>> = connection
        .query_row(
            "SELECT manifest FROM transactions WHERE sequence=?1",
            [sequence],
            |r| r.get(0),
        )
        .optional()?;
    bytes.map(|b| decode_manifest(&b)).transpose()
}
fn pending_manifest(connection: &Connection) -> Result<Option<Manifest>> {
    let bytes: Option<Vec<u8>> = connection
        .query_row("SELECT manifest FROM pending WHERE singleton=1", [], |r| {
            r.get(0)
        })
        .optional()?;
    bytes.map(|b| decode_manifest(&b)).transpose()
}
fn decode_manifest(bytes: &[u8]) -> Result<Manifest> {
    if bytes.len() > 65536 {
        return Err(Error::InvalidDatabase);
    }
    let value = parse_command_json(bytes).map_err(|_| Error::InvalidDatabase)?;
    let manifest: Manifest = serde_json::from_value(value).map_err(|_| Error::InvalidDatabase)?;
    manifest.validate().map_err(|_| Error::InvalidDatabase)?;
    Ok(manifest)
}
fn stored_chunk(row: &rusqlite::Row<'_>, manifest: &Manifest) -> Result<Chunk> {
    let index: i64 = row.get(0)?;
    let fingerprint: String = row.get(1)?;
    let bytes: Vec<u8> = row.get(2)?;
    if bytes.len() > MAX_CHUNK_BYTES {
        return Err(Error::InvalidDatabase);
    }
    let value = parse_command_json(&bytes).map_err(|_| Error::InvalidDatabase)?;
    let changes: Vec<Change> = serde_json::from_value(value).map_err(|_| Error::InvalidDatabase)?;
    let chunk = Chunk {
        manifest: manifest.clone(),
        chunk_index: index,
        chunk_fingerprint: fingerprint,
        changes,
    };
    chunk.validate().map_err(|_| Error::InvalidDatabase)?;
    let wire_bytes: i64 = row.get(3)?;
    if wire_bytes != encode(&chunk.to_value())?.len() as i64 || wire_bytes > MAX_CHUNK_BYTES as i64
    {
        return Err(Error::InvalidDatabase);
    }
    Ok(chunk)
}
fn cursor(connection: &Connection, source: &str, epoch: &str) -> Result<CommittedCursor> {
    let sequence: i64 =
        connection.query_row("SELECT sequence FROM clock WHERE singleton=1", [], |r| {
            r.get(0)
        })?;
    if sequence < 0 {
        return Err(Error::InvalidDatabase);
    }
    if sequence == 0 {
        return Ok(CommittedCursor {
            source_id: source.into(),
            source_epoch: epoch.into(),
            last_sequence: 0,
            last_transaction_id: None,
            last_fingerprint: None,
        });
    }
    let manifest = read_manifest(connection, sequence)?.ok_or(Error::InvalidDatabase)?;
    if manifest.source_id != source || manifest.source_epoch != epoch {
        return Err(Error::InvalidDatabase);
    }
    Ok(manifest.cursor())
}
fn verify_ack(
    connection: &Connection,
    source: &str,
    epoch: &str,
    ack: &CommittedCursor,
) -> Result<()> {
    if ack.source_id != source || ack.source_epoch != epoch {
        return Err(Error::WrongSource);
    }
    let current = cursor(connection, source, epoch)?;
    if ack.last_sequence > current.last_sequence {
        return Err(Error::Conflict);
    }
    if ack.last_sequence > 0
        && read_manifest(connection, ack.last_sequence)?
            .map(|m| m.cursor())
            .as_ref()
            != Some(ack)
    {
        return Err(Error::Conflict);
    }
    Ok(())
}
fn status(connection: &Connection, source: &str, epoch: &str, tables: &[String]) -> Result<Value> {
    let current = cursor(connection, source, epoch)?;
    let draft = read_manifest(connection, current.last_sequence)?.map(|m| m.draft_after);
    let pending = if let Some(m) = pending_manifest(connection)? {
        let count: i64 =
            connection.query_row("SELECT count(*) FROM pending_chunks", [], |r| r.get(0))?;
        Some(
            json!({"sequence":m.sequence,"transactionID":m.transaction_id,"transactionFingerprint":m.transaction_fingerprint,"chunkCount":m.chunk_count,"receivedChunks":count}),
        )
    } else {
        None
    };
    Ok(
        json!({"cursor":current,"tables":tables,"draftCursor":draft,"pending":pending,"authority":"native","networkAuthorized":false}),
    )
}
fn snapshot_fingerprint(
    connection: &Connection,
    cursor: &CommittedCursor,
    tables: &[String],
) -> Result<(i64, String)> {
    let count: i64 = connection.query_row(
        "SELECT count(*) FROM records WHERE payload IS NOT NULL",
        [],
        |r| r.get(0),
    )?;
    let mut hash = Sha256::new();
    frames(
        &mut hash,
        &[
            Some("NXH1.snapshot.v1"),
            Some(&cursor.source_id),
            Some(&cursor.source_epoch),
            Some(&cursor.last_sequence.to_string()),
            cursor.last_transaction_id.as_deref(),
            cursor.last_fingerprint.as_deref(),
            Some(&tables.len().to_string()),
        ],
    );
    for table in tables {
        frame(&mut hash, Some(table));
    }
    frame(&mut hash, Some(&count.to_string()));
    let mut statement=connection.prepare("SELECT table_name,key_b64,sequence,initial_sequence,initial_payload,payload,checksum FROM records WHERE payload IS NOT NULL ORDER BY table_name,key_b64")?;
    let mut rows = statement.query([])?;
    while let Some(row) = rows.next()? {
        let record = StoredRecord::from_row(row)?;
        record.validate()?;
        frames(
            &mut hash,
            &[
                Some(&record.table),
                Some(&record.key),
                record.payload.as_deref(),
            ],
        );
    }
    Ok((count, finish_hash(hash)))
}

fn validate_metadata(
    connection: &Connection,
    context: &DraftContext,
    source: &str,
    epoch: &str,
    tables: &[String],
) -> Result<()> {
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
    let actual = statement
        .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    let mut expected = DDL
        .iter()
        .map(|(n, s)| (n.to_string(), s.to_string()))
        .collect::<Vec<_>>();
    expected.sort();
    if actual != expected {
        return Err(Error::InvalidDatabase);
    }
    // Check SQLite lengths before allocating metadata from a corrupted file.
    let oversized:bool=connection.query_row("SELECT EXISTS(SELECT 1 FROM owner WHERE length(CAST(account AS BLOB))>16384 OR length(CAST(actor AS BLOB))>16384 OR length(CAST(source AS BLOB))!=36 OR length(CAST(epoch AS BLOB))!=36 OR length(tables_json)>65536)",[],|r|r.get(0))?;
    if oversized {
        return Err(Error::InvalidDatabase);
    }
    let (account, actor, stored_source, stored_epoch, stored_tables): (
        String,
        String,
        String,
        String,
        Vec<u8>,
    ) = connection.query_row(
        "SELECT account,actor,source,epoch,tables_json FROM owner WHERE singleton=1",
        [],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
    )?;
    if account != context.account_id || actor != context.actor_id {
        return Err(Error::WrongOwner);
    }
    if stored_source != source || stored_epoch != epoch {
        return Err(Error::WrongSource);
    }
    if stored_tables != encode(&tables)? {
        return Err(Error::Conflict);
    }
    for (table, expected) in [("owner", 1), ("clock", 1)] {
        let count: i64 =
            connection.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0))?;
        if count != expected {
            return Err(Error::InvalidDatabase);
        }
    }
    Ok(())
}

fn read_data_version(connection: &Connection) -> Result<i64> {
    Ok(connection.query_row("PRAGMA data_version", [], |r| r.get(0))?)
}
fn audit_if_changed(
    connection: &Connection,
    context: &DraftContext,
    source: &str,
    epoch: &str,
    tables: &[String],
    observed: &mut i64,
) -> Result<()> {
    let version = read_data_version(connection)?;
    if version != *observed {
        validate_database(connection, context, source, epoch, tables)?;
        *observed = version;
    } else {
        validate_metadata(connection, context, source, epoch, tables)?;
    }
    Ok(())
}
fn validate_database(
    connection: &Connection,
    context: &DraftContext,
    source: &str,
    epoch: &str,
    tables: &[String],
) -> Result<()> {
    validate_metadata(connection, context, source, epoch, tables)?;
    // This scan runs only on open/reload or a changed SQLite data_version.
    // Payload limits precede every full-audit allocation; normal polls remain
    // independent of retained history and chunk payload size.
    for table in ["transactions", "pending"] {
        let oversized: bool = connection.query_row(
            &format!("SELECT EXISTS(SELECT 1 FROM {table} WHERE length(manifest)>65536)"),
            [],
            |r| r.get(0),
        )?;
        if oversized {
            return Err(Error::InvalidDatabase);
        }
    }
    for table in ["chunks", "pending_chunks"] {
        let oversized:bool=connection.query_row(&format!("SELECT EXISTS(SELECT 1 FROM {table} WHERE length(changes)>?1 OR wire_bytes>?1 OR length(fingerprint)!=64)"),[MAX_CHUNK_BYTES as i64],|r|r.get(0))?;
        if oversized {
            return Err(Error::InvalidDatabase);
        }
    }
    let oversized:bool=connection.query_row("SELECT EXISTS(SELECT 1 FROM transactions WHERE length(transaction_id)>56 OR length(fingerprint)!=64)",[],|r|r.get(0))?;
    if oversized {
        return Err(Error::InvalidDatabase);
    }
    for table in ["events", "pending_keys"] {
        let oversized:bool=connection.query_row(&format!("SELECT EXISTS(SELECT 1 FROM {table} WHERE length(table_name)>64 OR length(key_b64)>?1)"),[(MAX_KEY.div_ceil(3)*4) as i64],|r|r.get(0))?;
        if oversized {
            return Err(Error::InvalidDatabase);
        }
    }
    let oversized:bool=connection.query_row("SELECT EXISTS(SELECT 1 FROM events WHERE length(before_hash)!=64 OR length(after_hash)!=64)",[],|r|r.get(0))?;
    if oversized {
        return Err(Error::InvalidDatabase);
    }
    let oversized:bool=connection.query_row("SELECT EXISTS(SELECT 1 FROM records WHERE length(table_name)>64 OR length(key_b64)>?1 OR length(initial_payload)>?2 OR length(payload)>?2 OR length(checksum)!=64)",params![(MAX_KEY.div_ceil(3)*4) as i64,(MAX_VALUE.div_ceil(3)*4) as i64],|r|r.get(0))?;
    if oversized {
        return Err(Error::InvalidDatabase);
    }
    let current = cursor(connection, source, epoch)?;
    let count: i64 = connection.query_row("SELECT count(*) FROM transactions", [], |r| r.get(0))?;
    if count != current.last_sequence {
        return Err(Error::InvalidDatabase);
    }
    let mut previous = CommittedCursor {
        source_id: source.into(),
        source_epoch: epoch.into(),
        last_sequence: 0,
        last_transaction_id: None,
        last_fingerprint: None,
    };
    let mut previous_draft: Option<DraftCursor> = None;
    let mut event_count = 0i64;
    let mut chunk_count = 0i64;
    for sequence in 1..=count {
        let manifest = read_manifest(connection, sequence)?.ok_or(Error::InvalidDatabase)?;
        if manifest.previous() != previous
            || manifest.tables != tables
            || previous_draft
                .as_ref()
                .is_some_and(|d| !manifest.draft_before.succeeds(d))
        {
            return Err(Error::InvalidDatabase);
        }
        let (id, fp): (String, String) = connection.query_row(
            "SELECT transaction_id,fingerprint FROM transactions WHERE sequence=?1",
            [sequence],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        if id != manifest.transaction_id || fp != manifest.transaction_fingerprint {
            return Err(Error::InvalidDatabase);
        }
        let mut statement=connection.prepare("SELECT chunk_index,fingerprint,changes,wire_bytes FROM chunks WHERE sequence=?1 ORDER BY chunk_index")?;
        let mut rows = statement.query([sequence])?;
        let mut fingerprints = Vec::new();
        let mut bytes = 0u64;
        while let Some(row) = rows.next()? {
            let chunk = stored_chunk(row, &manifest)?;
            if chunk.chunk_index != fingerprints.len() as i64 {
                return Err(Error::InvalidDatabase);
            }
            bytes = bytes
                .checked_add(encode(&chunk.to_value())?.len() as u64)
                .ok_or(Error::InvalidDatabase)?;
            if bytes > MAX_TRANSACTION_BYTES {
                return Err(Error::InvalidDatabase);
            }
            fingerprints.push(chunk.chunk_fingerprint);
            chunk_count += 1;
            for change in chunk.changes {
                let event:Option<(String,String)>=connection.query_row("SELECT before_hash,after_hash FROM events WHERE sequence=?1 AND table_name=?2 AND key_b64=?3",params![sequence,change.table,change.key_base64],|r|Ok((r.get(0)?,r.get(1)?))).optional()?;
                if event
                    != Some((
                        payload_hash(change.before_base64.as_deref()),
                        payload_hash(change.after_base64.as_deref()),
                    ))
                {
                    return Err(Error::InvalidDatabase);
                }
                event_count += 1;
            }
        }
        if fingerprints.len() as i64 != manifest.chunk_count
            || manifest.fingerprint(&fingerprints) != manifest.transaction_fingerprint
        {
            return Err(Error::InvalidDatabase);
        }
        previous = manifest.cursor();
        previous_draft = Some(manifest.draft_after);
    }
    for (table, expected) in [("events", event_count), ("chunks", chunk_count)] {
        let count: i64 =
            connection.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0))?;
        if count != expected {
            return Err(Error::InvalidDatabase);
        }
    }
    validate_record_chains(connection, tables)?;
    validate_pending(connection, &current, tables, previous_draft.as_ref())?;
    Ok(())
}

fn validate_record_chains(connection: &Connection, tables: &[String]) -> Result<()> {
    let mut statement=connection.prepare("SELECT table_name,key_b64,sequence,initial_sequence,initial_payload,payload,checksum FROM records ORDER BY table_name,key_b64")?;
    let mut rows = statement.query([])?;
    let mut record_count = 0i64;
    while let Some(row) = rows.next()? {
        let record = StoredRecord::from_row(row)?;
        record.validate()?;
        if tables.binary_search(&record.table).is_err() {
            return Err(Error::InvalidDatabase);
        }
        let mut events=connection.prepare("SELECT sequence,before_hash,after_hash FROM events WHERE table_name=?1 AND key_b64=?2 ORDER BY sequence")?;
        let mut items = events.query(params![record.table, record.key])?;
        let mut previous = payload_hash(None);
        let mut initial = None;
        let mut last_sequence = 0;
        while let Some(item) = items.next()? {
            let sequence: i64 = item.get(0)?;
            let before: String = item.get(1)?;
            let after: String = item.get(2)?;
            if before != previous || !is_hash(&after) {
                return Err(Error::InvalidDatabase);
            }
            if initial.is_none() {
                initial = Some((sequence, after.clone()));
            }
            previous = after;
            last_sequence = sequence;
        }
        if last_sequence != record.sequence
            || previous != payload_hash(record.payload.as_deref())
            || initial
                != Some((
                    record.initial_sequence,
                    payload_hash(record.initial.as_deref()),
                ))
        {
            return Err(Error::InvalidDatabase);
        }
        record_count += 1;
    }
    let scopes: i64 = connection.query_row(
        "SELECT count(*) FROM (SELECT table_name,key_b64 FROM events GROUP BY table_name,key_b64)",
        [],
        |r| r.get(0),
    )?;
    if scopes != record_count {
        return Err(Error::InvalidDatabase);
    }
    Ok(())
}
fn validate_pending(
    connection: &Connection,
    current: &CommittedCursor,
    tables: &[String],
    previous_draft: Option<&DraftCursor>,
) -> Result<()> {
    let count: i64 = connection.query_row("SELECT count(*) FROM pending", [], |r| r.get(0))?;
    let chunks: i64 =
        connection.query_row("SELECT count(*) FROM pending_chunks", [], |r| r.get(0))?;
    let keys: i64 = connection.query_row("SELECT count(*) FROM pending_keys", [], |r| r.get(0))?;
    let Some(manifest) = pending_manifest(connection)? else {
        if count != 0 || chunks != 0 || keys != 0 {
            return Err(Error::InvalidDatabase);
        }
        return Ok(());
    };
    if count != 1
        || manifest.previous() != *current
        || manifest.tables != tables
        || chunks < 1
        || chunks >= manifest.chunk_count
        || previous_draft.is_some_and(|d| !manifest.draft_before.succeeds(d))
    {
        return Err(Error::InvalidDatabase);
    }
    let mut statement = connection.prepare(
        "SELECT chunk_index,fingerprint,changes,wire_bytes FROM pending_chunks ORDER BY chunk_index",
    )?;
    let mut rows = statement.query([])?;
    let mut expected_index = 0;
    let mut expected_keys = 0;
    let mut bytes = 0u64;
    while let Some(row) = rows.next()? {
        let chunk = stored_chunk(row, &manifest)?;
        if chunk.chunk_index != expected_index {
            return Err(Error::InvalidDatabase);
        }
        expected_index += 1;
        bytes = bytes
            .checked_add(encode(&chunk.to_value())?.len() as u64)
            .ok_or(Error::InvalidDatabase)?;
        if bytes > MAX_TRANSACTION_BYTES {
            return Err(Error::InvalidDatabase);
        }
        for change in chunk.changes {
            let exists: bool = connection.query_row(
                "SELECT EXISTS(SELECT 1 FROM pending_keys WHERE table_name=?1 AND key_b64=?2)",
                params![change.table, change.key_base64],
                |r| r.get(0),
            )?;
            if !exists {
                return Err(Error::InvalidDatabase);
            }
            expected_keys += 1;
        }
    }
    if expected_index != chunks || expected_keys != keys {
        return Err(Error::InvalidDatabase);
    }
    Ok(())
}

fn verify_durability(connection: &Connection) -> Result<()> {
    let mode: String = connection.query_row("PRAGMA journal_mode", [], |r| r.get(0))?;
    let sync: i64 = connection.query_row("PRAGMA synchronous", [], |r| r.get(0))?;
    if !mode.eq_ignore_ascii_case("delete") || sync != 3 {
        return Err(Error::InvalidDatabase);
    }
    Ok(())
}
fn reject_special(path: &Path) -> Result<()> {
    if let Ok(metadata) = std::fs::symlink_metadata(path) {
        if !metadata.is_file() || metadata.file_type().is_symlink() {
            return Err(super::Error::InvalidPath.into());
        }
    }
    Ok(())
}
fn uuid(value: &str) -> Result<()> {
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
fn validate_tables(tables: &[String]) -> Result<()> {
    if tables.is_empty() || tables.len() > 128 {
        return Err(Error::InvalidInput);
    }
    let mut previous: Option<&str> = None;
    for table in tables {
        if table.is_empty()
            || table.len() > 64
            || !table
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'_')
            || previous.is_some_and(|p| p >= table.as_str())
        {
            return Err(Error::InvalidInput);
        }
        previous = Some(table);
    }
    Ok(())
}
fn encode<T: Serialize + ?Sized>(value: &T) -> Result<Vec<u8>> {
    serde_json::to_vec(value).map_err(|_| Error::InvalidInput)
}
fn is_hash(value: &str) -> bool {
    value.len() == 64
        && value
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}
fn base64(value: &str, limit: usize) -> Result<()> {
    let bytes = value.as_bytes();
    if bytes.len() > limit.div_ceil(3) * 4 || bytes.len() % 4 != 0 {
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
    if bytes.len() / 4 * 3 - padding > limit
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
fn payload_hash(value: Option<&str>) -> String {
    let mut hash = Sha256::new();
    frame(&mut hash, value);
    finish_hash(hash)
}
fn frames(hash: &mut Sha256, values: &[Option<&str>]) {
    for value in values {
        frame(hash, *value);
    }
}
fn frame(hash: &mut Sha256, value: Option<&str>) {
    match value {
        Some(value) => {
            hash.update(value.len().to_string());
            hash.update(b":");
            hash.update(value.as_bytes());
        }
        None => hash.update(b"-1:"),
    }
}
fn finish_hash(hash: Sha256) -> String {
    hash.finalize().iter().map(|b| format!("{b:02x}")).collect()
}

#[cfg(test)]
mod audit_tests {
    use super::*;
    #[test]
    fn unchanged_status_skips_receipt_payload_but_external_writer_forces_audit() {
        let uri = "file:nxh1-audit-regression?mode=memory&cache=shared";
        let flags = OpenFlags::SQLITE_OPEN_READ_WRITE
            | OpenFlags::SQLITE_OPEN_CREATE
            | OpenFlags::SQLITE_OPEN_URI;
        let mut connection = Connection::open_with_flags(uri, flags).unwrap();
        let source = "8F5C1F34-60E1-4333-9632-4DD6301D99F3";
        let epoch = "E4E18CEE-5C53-4889-BFD2-1118DC23B4A2";
        let context = DraftContext {
            account_id: "audit".into(),
            actor_id: "self".into(),
        };
        let tables = vec!["t2".into()];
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
            tables: tables.clone(),
            draft_before: draft.clone(),
            draft_after: draft,
            chunk_count: 1,
            transaction_fingerprint: "0".repeat(64),
        };
        let mut chunk = Chunk {
            manifest,
            chunk_index: 0,
            chunk_fingerprint: String::new(),
            changes: vec![],
        };
        chunk.chunk_fingerprint = chunk.fingerprint();
        chunk.manifest.transaction_fingerprint = chunk
            .manifest
            .fingerprint(&[chunk.chunk_fingerprint.clone()]);
        let tx = connection.transaction().unwrap();
        for (_, sql) in DDL {
            tx.execute_batch(sql).unwrap();
        }
        tx.execute(
            "INSERT INTO owner VALUES(1,?1,?2,?3,?4,?5)",
            params![
                context.account_id,
                context.actor_id,
                source,
                epoch,
                encode(&tables).unwrap()
            ],
        )
        .unwrap();
        tx.execute("INSERT INTO clock VALUES(1,0)", []).unwrap();
        tx.pragma_update(None, "application_id", APPLICATION_ID)
            .unwrap();
        tx.pragma_update(None, "user_version", SCHEMA_VERSION)
            .unwrap();
        tx.execute(
            "INSERT INTO pending VALUES(1,?1)",
            [encode(&chunk.manifest).unwrap()],
        )
        .unwrap();
        tx.execute(
            "INSERT INTO pending_chunks VALUES(0,?1,?2,?3)",
            params![
                chunk.chunk_fingerprint,
                encode(&chunk.changes).unwrap(),
                encode(&chunk.to_value()).unwrap().len() as i64
            ],
        )
        .unwrap();
        commit_pending(&tx, &chunk.manifest, None).unwrap();
        tx.commit().unwrap();
        validate_database(&connection, &context, source, epoch, &tables).unwrap();
        let mut version = read_data_version(&connection).unwrap();
        // Only this private test may bypass repository writes. This deliberate
        // unchanged-version corruption establishes that status does not scan
        // historical payloads; normal own writes preserve every invariant.
        connection
            .execute("UPDATE chunks SET changes=x'7b'", [])
            .unwrap();
        for _ in 0..3 {
            audit_if_changed(&connection, &context, source, epoch, &tables, &mut version).unwrap();
            assert_eq!(
                status(&connection, source, epoch, &tables).unwrap()["cursor"]["lastSequence"],
                1
            );
        }
        assert!(validate_database(&connection, &context, source, epoch, &tables).is_err());
        let external = Connection::open_with_flags(uri, flags).unwrap();
        external
            .execute("UPDATE chunks SET changes=x'6e756c6c'", [])
            .unwrap();
        assert_ne!(read_data_version(&connection).unwrap(), version);
        assert!(
            audit_if_changed(&connection, &context, source, epoch, &tables, &mut version).is_err()
        );
    }
}
