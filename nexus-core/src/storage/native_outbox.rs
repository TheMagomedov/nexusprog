//! NXO1 is a durable queue candidate and control ledger linked to exact NXH1
//! commits. NXC1 owns promoted producer commands and durable media leases; this
//! ledger retains native queue provenance for those and unported producers.
//! Preparing NXO and committing the native acknowledgement are separate durable
//! steps, not a cross-database transaction. No API here authorizes networking.
use super::messaging_drafts::private_file;
use super::native_history::{CommittedCursor, DraftCursor, NativeHistoryRepository};
use crate::messaging::draft::{DraftContext, parse_command_json};
use rusqlite::{Connection, OpenFlags, OptionalExtension, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::fs::File;
use std::path::{Path, PathBuf};
use std::time::Duration;

pub const APPLICATION_ID: i32 = 0x4e584f31;
pub const SCHEMA_VERSION: u32 = 1;
pub const MAX_CANDIDATES: usize = 65_536;
pub const MAX_SNAPSHOT_BYTES: usize = 128 * 1024 * 1024;
const MAX_PAYLOAD_BYTES: usize = 24 * 1024 * 1024;
const DDL: &[(&str, &str)] = &[
    (
        "owner",
        "CREATE TABLE owner (singleton INTEGER PRIMARY KEY CHECK(singleton=1), account TEXT NOT NULL, actor TEXT NOT NULL, source TEXT NOT NULL, epoch TEXT NOT NULL) STRICT",
    ),
    (
        "clock",
        "CREATE TABLE clock (singleton INTEGER PRIMARY KEY CHECK(singleton=1), committed INTEGER NOT NULL CHECK(committed>=0), generation INTEGER NOT NULL CHECK(generation>0), revision INTEGER NOT NULL CHECK(revision>=0)) STRICT",
    ),
    (
        "snapshots",
        "CREATE TABLE snapshots (sequence INTEGER PRIMARY KEY CHECK(sequence>0), history_sequence INTEGER UNIQUE NOT NULL CHECK(history_sequence>=0), fingerprint TEXT NOT NULL, receipt BLOB NOT NULL, committed INTEGER NOT NULL CHECK(committed IN (0,1))) STRICT",
    ),
    (
        "members",
        "CREATE TABLE members (sequence INTEGER NOT NULL REFERENCES snapshots(sequence), queue_key TEXT NOT NULL, candidate_id TEXT NOT NULL REFERENCES candidates(candidate_id), PRIMARY KEY(sequence,queue_key)) STRICT",
    ),
    (
        "candidates",
        "CREATE TABLE candidates (candidate_id TEXT PRIMARY KEY, queue_key TEXT NOT NULL, payload BLOB NOT NULL, payload_hash TEXT NOT NULL, state BLOB NOT NULL, state_hash TEXT NOT NULL) STRICT",
    ),
    (
        "candidate_queue",
        "CREATE INDEX candidate_queue ON candidates(queue_key)",
    ),
    (
        "active",
        "CREATE TABLE active (queue_key TEXT PRIMARY KEY, candidate_id TEXT NOT NULL REFERENCES candidates(candidate_id)) STRICT",
    ),
    (
        "pending",
        "CREATE TABLE pending (singleton INTEGER PRIMARY KEY CHECK(singleton=1), sequence INTEGER UNIQUE NOT NULL REFERENCES snapshots(sequence)) STRICT",
    ),
    (
        "operations",
        "CREATE TABLE operations (operation_id TEXT PRIMARY KEY, fingerprint TEXT NOT NULL, request BLOB NOT NULL, result BLOB NOT NULL, result_hash TEXT NOT NULL) STRICT",
    ),
];

#[derive(Debug)]
pub enum Error {
    Storage(super::Error),
    Sqlite(rusqlite::Error),
    Io(std::io::Error),
    History(super::native_history::Error),
    InvalidInput,
    InvalidDatabase,
    WrongOwner,
    WrongSource,
    Conflict,
    ProjectionPending,
    NotFound,
    StaleAttempt,
    InvalidTransition,
    SnapshotTooLarge,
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
impl From<super::native_history::Error> for Error {
    fn from(e: super::native_history::Error) -> Self {
        Self::History(e)
    }
}
pub type Result<T> = std::result::Result<T, Error>;
fn nullable<'de, D: serde::Deserializer<'de>, T: Deserialize<'de>>(
    d: D,
) -> std::result::Result<Option<T>, D::Error> {
    Option::<T>::deserialize(d)
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Receipt {
    #[serde(rename = "sourceID")]
    pub source_id: String,
    pub source_epoch: String,
    pub sequence: i64,
    pub fingerprint: String,
    pub history_cursor: CommittedCursor,
    #[serde(deserialize_with = "nullable")]
    pub draft_cursor: Option<DraftCursor>,
    pub candidate_count: usize,
}
impl Receipt {
    fn validate(&self) -> Result<()> {
        self.history_cursor.validate()?;
        if let Some(draft) = &self.draft_cursor {
            draft.validate()?;
        }
        if self.sequence < 1
            || !is_hash(&self.fingerprint)
            || self.candidate_count > MAX_CANDIDATES
            || self.source_id != self.history_cursor.source_id
            || self.source_epoch != self.history_cursor.source_epoch
            || (self.history_cursor.last_sequence == 0) != self.draft_cursor.is_none()
        {
            return Err(Error::InvalidInput);
        }
        Ok(())
    }
    pub fn parse(bytes: &[u8]) -> Result<Self> {
        if bytes.len() > 16384 {
            return Err(Error::InvalidInput);
        }
        let r: Self =
            serde_json::from_value(parse_command_json(bytes).map_err(|_| Error::InvalidInput)?)
                .map_err(|_| Error::InvalidInput)?;
        r.validate()?;
        Ok(r)
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SourceCandidate {
    pub queue_key_base64: String,
    pub queue_payload_base64: String,
    pub index_key_base64: String,
    pub index_payload_base64: String,
    pub history_key_base64: String,
    pub history_payload_base64: String,
}

/// Evidence is constructed only by this repository after auditing its durable
/// history. The FFI never accepts a caller-authored instance as send authority.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ResendProvenance {
    pub(crate) context: DraftContext,
    #[serde(rename = "sourceID")]
    pub(crate) source_id: String,
    pub(crate) source_epoch: String,
    pub(crate) cursor: Receipt,
    pub(crate) owner_generation: i64,
    pub(crate) revision: i64,
    pub(crate) targets: Vec<ResendTargetProvenance>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ResendTargetProvenance {
    #[serde(rename = "nativeID")]
    pub(crate) native_id: String,
    pub(crate) queue_key_base64: String,
    #[serde(rename = "candidateIDs")]
    pub(crate) candidate_ids: Vec<String>,
    pub(crate) never_dispatched: bool,
    pub(crate) reason: String,
}
impl ResendProvenance {
    pub(crate) fn validate(&self) -> Result<()> {
        self.context.validate().map_err(|_| Error::InvalidInput)?;
        self.cursor.validate()?;
        if self.source_id != self.cursor.source_id
            || self.source_epoch != self.cursor.source_epoch
            || self.owner_generation < 1
            || self.revision < 0
            || self.targets.is_empty()
            || self.targets.len() > 200
        {
            return Err(Error::InvalidInput);
        }
        for t in &self.targets {
            if native_queue_key(&t.native_id)? != t.queue_key_base64
                || t.candidate_ids.iter().any(|id| !is_hash(id))
                || t.never_dispatched != (t.reason == "never_dispatched")
                || (t.never_dispatched && t.candidate_ids.is_empty())
                || !matches!(
                    t.reason.as_str(),
                    "never_dispatched" | "requires_reconciliation" | "history_unavailable"
                )
            {
                return Err(Error::InvalidInput);
            }
        }
        Ok(())
    }
}

fn native_queue_key(native_id: &str) -> Result<String> {
    let components = native_id.split(':').collect::<Vec<_>>();
    if components.len() != 3 {
        return Err(Error::InvalidInput);
    }
    let peer = components[0]
        .parse::<i64>()
        .map_err(|_| Error::InvalidInput)?;
    let namespace = components[1]
        .parse::<i32>()
        .map_err(|_| Error::InvalidInput)?;
    let id = components[2]
        .parse::<i32>()
        .map_err(|_| Error::InvalidInput)?;
    if format!("{peer}:{namespace}:{id}") != native_id {
        return Err(Error::InvalidInput);
    }
    let mut key = namespace.to_be_bytes().to_vec();
    key.extend_from_slice(&id.to_be_bytes());
    key.extend_from_slice(&peer.to_be_bytes());
    Ok(encode_base64(&key))
}
pub(crate) struct SourceSnapshot {
    pub context: DraftContext,
    pub cursor: CommittedCursor,
    pub draft_cursor: Option<DraftCursor>,
    pub candidates: Vec<SourceCandidate>,
}
#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Payload {
    intake_sequence: i64,
    context: DraftContext,
    source_cursor: CommittedCursor,
    #[serde(deserialize_with = "nullable")]
    draft_cursor: Option<DraftCursor>,
    native: SourceCandidate,
    // Opaque t7 retains attributes and resource references. This is provenance,
    // not a claim that external file bytes or all media codecs were migrated.
    media_provenance: MediaProvenance,
}
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct MediaProvenance {
    owner: String,
    cleanup_authorized: bool,
    reference_encoding: String,
}
fn media_provenance() -> MediaProvenance {
    MediaProvenance {
        owner: "native-account-media-box".into(),
        cleanup_authorized: false,
        reference_encoding: "opaque-retained-t7".into(),
    }
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Attempt {
    pub owner_generation: i64,
    pub generation: i64,
    pub token: String,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct CandidateState {
    state: String,
    revision: i64,
    source_present: bool,
    attempt_generation: i64,
    #[serde(deserialize_with = "nullable")]
    attempt: Option<Attempt>,
    #[serde(deserialize_with = "nullable")]
    reason: Option<String>,
    #[serde(deserialize_with = "nullable")]
    accepted_receipt: Option<Value>,
}
impl CandidateState {
    fn queued() -> Self {
        Self {
            state: "queued".into(),
            revision: 0,
            source_present: false,
            attempt_generation: 0,
            attempt: None,
            reason: None,
            accepted_receipt: None,
        }
    }
    fn advance(&mut self) -> Result<()> {
        self.revision = self.revision.checked_add(1).ok_or(Error::InvalidDatabase)?;
        Ok(())
    }
    fn validate(&self) -> Result<()> {
        if self.revision < 0
            || self.attempt_generation < 0
            || !matches!(
                self.state.as_str(),
                "queued"
                    | "inFlight"
                    | "failed"
                    | "awaitingReconciliation"
                    | "accepted"
                    | "cancelled"
                    | "sourceAbsent"
            )
            || (self.state == "accepted") != self.accepted_receipt.is_some()
            || (self.state == "inFlight" && self.attempt.is_none())
        {
            return Err(Error::InvalidDatabase);
        }
        if let Some(a) = &self.attempt {
            if a.generation != self.attempt_generation
                || a.generation <= 0
                || a.owner_generation <= 0
                || !is_hash(&a.token)
            {
                return Err(Error::InvalidDatabase);
            }
        }
        Ok(())
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "action", rename_all = "camelCase", deny_unknown_fields)]
pub enum Control {
    Claim,
    /// Only the dedicated dispatch admission method may execute this action.
    /// The receipt proves exact committed input, not remote acceptance.
    DispatchAdmit {
        expected_cursor: Box<Receipt>,
        native_fingerprint: String,
    },
    Unknown {
        attempt: Attempt,
    },
    Fail {
        attempt: Attempt,
        reason: String,
    },
    Retry,
    Cancel,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ControlRequest {
    #[serde(rename = "operationID")]
    pub operation_id: String,
    #[serde(rename = "candidateID")]
    pub candidate_id: String,
    pub owner_generation: i64,
    pub expected_revision: i64,
    pub control: Control,
}

/// The native adapter must capture these exact rows and decode its Message in
/// the same owning Postbox transaction. The bytes authorize only one initial
/// retained-executor handoff, never a later mutable reread or network delivery.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct DispatchAdmissionRequest {
    #[serde(rename = "operationID")]
    pub operation_id: String,
    #[serde(rename = "candidateID")]
    pub candidate_id: String,
    pub owner_generation: i64,
    pub expected_revision: i64,
    pub expected_cursor: Receipt,
    pub native: SourceCandidate,
}

pub struct NativeOutboxRepository {
    connection: Connection,
    database: File,
    lock: super::OwnershipLock,
    path: PathBuf,
    lock_path: PathBuf,
    context: DraftContext,
    source: String,
    epoch: String,
    reload_required: bool,
    data_version: i64,
}
impl NativeOutboxRepository {
    pub fn open(
        path: impl AsRef<Path>,
        context: DraftContext,
        source: String,
        epoch: String,
        acknowledged: Option<Receipt>,
    ) -> Result<Self> {
        context.validate().map_err(|_| Error::InvalidInput)?;
        let zero = CommittedCursor {
            source_id: source.clone(),
            source_epoch: epoch.clone(),
            last_sequence: 0,
            last_transaction_id: None,
            last_fingerprint: None,
        };
        zero.validate()?;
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
        reject_special(path)?;
        let database = if acknowledged.is_some() {
            std::fs::OpenOptions::new()
                .read(true)
                .write(true)
                .open(path)
                .map_err(|e| {
                    if e.kind() == std::io::ErrorKind::NotFound {
                        Error::Conflict
                    } else {
                        Error::Io(e)
                    }
                })?
        } else {
            private_file(path)?
        };
        super::verify_file_identity(path, &database)?;
        let canonical = std::fs::canonicalize(path)?;
        super::verify_file_identity(&canonical, &database)?;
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
        super::preflight_sidecars_for(&canonical, &database, APPLICATION_ID, SCHEMA_VERSION)?;
        let mut connection = Connection::open_with_flags(
            &canonical,
            OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )?;
        super::verify_file_identity(&canonical, &database)?;
        super::verify_file_identity(&lock_path, lock.file())?;
        connection.busy_timeout(Duration::ZERO)?;
        connection.execute_batch("PRAGMA trusted_schema=OFF; PRAGMA foreign_keys=ON;")?;
        let fresh:bool=connection.query_row("SELECT (SELECT application_id FROM pragma_application_id)=0 AND (SELECT user_version FROM pragma_user_version)=0 AND NOT EXISTS(SELECT 1 FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*')",[],|r|r.get(0))?;
        if fresh && acknowledged.is_some() {
            return Err(Error::Conflict);
        }
        if !fresh {
            let tx = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
            validate_database(&tx, &context, &source, &epoch)?;
            tx.commit()?;
        }
        let mode: String = connection.query_row("PRAGMA journal_mode=DELETE", [], |r| r.get(0))?;
        if mode != "delete" {
            return Err(Error::InvalidDatabase);
        }
        connection.execute_batch(
            "PRAGMA synchronous=EXTRA; PRAGMA secure_delete=ON; PRAGMA temp_store=FILE;",
        )?;
        if fresh {
            let tx = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
            for (_, sql) in DDL {
                tx.execute_batch(sql)?;
            }
            tx.execute(
                "INSERT INTO owner VALUES(1,?1,?2,?3,?4)",
                params![context.account_id, context.actor_id, source, epoch],
            )?;
            tx.execute("INSERT INTO clock VALUES(1,0,1,0)", [])?;
            tx.pragma_update(None, "application_id", APPLICATION_ID)?;
            tx.pragma_update(None, "user_version", SCHEMA_VERSION)?;
            tx.commit()?;
        }
        File::open(canonical.parent().ok_or(super::Error::InvalidPath)?)?.sync_all()?;
        let tx = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
        validate_database(&tx, &context, &source, &epoch)?;
        if let Some(ack) = &acknowledged {
            if receipt(&tx, ack.sequence)? != Some((ack.clone(), true)) {
                return Err(Error::Conflict);
            }
        }
        if !fresh {
            tx.execute("UPDATE clock SET generation=generation+1,revision=revision+1 WHERE singleton=1 AND generation<9223372036854775807 AND revision<9223372036854775807",[]).and_then(|n|if n==1 {Ok(())}else{Err(rusqlite::Error::InvalidQuery)})?;
            for id in candidate_ids(&tx)? {
                let mut s = state(&tx, &id)?;
                if s.state == "inFlight" {
                    s.state = "awaitingReconciliation".into();
                    s.reason = Some("process_restarted".into());
                    s.advance()?;
                    write_state(&tx, &id, &s)?;
                }
            }
        }
        let data_version = tx.query_row("PRAGMA data_version", [], |r| r.get(0))?;
        tx.commit()?;
        Ok(Self {
            connection,
            database,
            lock,
            path: canonical,
            lock_path,
            context,
            source,
            epoch,
            reload_required: false,
            data_version,
        })
    }
    pub fn requires_reload(&self) -> bool {
        self.reload_required
    }
    fn ready(&self) -> Result<()> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        super::verify_file_identity(&self.path, &self.database)?;
        super::verify_file_identity(&self.lock_path, self.lock.file())?;
        let mode: String = self
            .connection
            .query_row("PRAGMA journal_mode", [], |r| r.get(0))?;
        let sync: i64 = self
            .connection
            .query_row("PRAGMA synchronous", [], |r| r.get(0))?;
        if mode != "delete" || sync != 3 {
            return Err(Error::InvalidDatabase);
        }
        Ok(())
    }
    fn finish<T>(&mut self, result: Result<T>) -> Result<T> {
        let result = result.and_then(|value| {
            self.ready()?;
            Ok(value)
        });
        if matches!(
            result,
            Err(Error::Storage(_) | Error::Sqlite(_) | Error::Io(_) | Error::InvalidDatabase)
        ) {
            self.reload_required = true;
        }
        result
    }
    fn audit(&mut self) -> Result<()> {
        self.ready()?;
        let version: i64 = self
            .connection
            .query_row("PRAGMA data_version", [], |r| r.get(0))?;
        if version != self.data_version {
            validate_database(&self.connection, &self.context, &self.source, &self.epoch)?;
            self.data_version = version;
        }
        Ok(())
    }
    pub fn reload(&mut self) -> Result<Value> {
        self.reload_required = false;
        let r = (|| {
            self.ready()?;
            validate_database(&self.connection, &self.context, &self.source, &self.epoch)?;
            self.data_version = self
                .connection
                .query_row("PRAGMA data_version", [], |r| r.get(0))?;
            status(&self.connection)
        })();
        if r.is_err() {
            self.reload_required = true;
        }
        r
    }
    pub fn status(&mut self) -> Result<Value> {
        let r = (|| {
            self.audit()?;
            status(&self.connection)
        })();
        self.finish(r)
    }
    pub fn prepare(
        &mut self,
        history: &mut NativeHistoryRepository,
        expected: &CommittedCursor,
        draft: Option<&DraftCursor>,
    ) -> Result<Value> {
        let snapshot = history.outbox_snapshot(expected, draft)?;
        self.prepare_snapshot(snapshot)
    }
    fn prepare_snapshot(&mut self, snapshot: SourceSnapshot) -> Result<Value> {
        let r = (|| {
            self.audit()?;
            if snapshot.context != self.context {
                return Err(Error::WrongOwner);
            }
            if snapshot.cursor.source_id != self.source
                || snapshot.cursor.source_epoch != self.epoch
            {
                return Err(Error::WrongSource);
            }
            let hashes = snapshot
                .candidates
                .iter()
                .map(|c| encode(c).map(|v| hash(&v)))
                .collect::<Result<Vec<_>>>()?;
            let fingerprint = snapshot_fingerprint(
                &snapshot.cursor,
                snapshot.draft_cursor.as_ref(),
                &snapshot
                    .candidates
                    .iter()
                    .zip(&hashes)
                    .map(|(c, h)| (c.queue_key_base64.clone(), h.clone()))
                    .collect::<Vec<_>>(),
            )?;
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            let existing: Option<i64> = tx
                .query_row(
                    "SELECT sequence FROM snapshots WHERE history_sequence=?1",
                    [snapshot.cursor.last_sequence],
                    |r| r.get(0),
                )
                .optional()?;
            if let Some(seq) = existing {
                let (prior, committed) = receipt(&tx, seq)?.ok_or(Error::InvalidDatabase)?;
                if prior.fingerprint != fingerprint
                    || prior.history_cursor != snapshot.cursor
                    || prior.draft_cursor != snapshot.draft_cursor
                {
                    return Err(Error::Conflict);
                }
                tx.commit()?;
                return Ok(
                    json!({"receipt":prior,"committed":committed,"replayed":true,"networkAuthorized":false}),
                );
            }
            if pending(&tx)?.is_some() {
                return Err(Error::ProjectionPending);
            }
            let max: i64 =
                tx.query_row("SELECT coalesce(max(sequence),0) FROM snapshots", [], |r| {
                    r.get(0)
                })?;
            if let Some((last, _)) = receipt(&tx, max)? {
                if last.history_cursor.last_sequence >= snapshot.cursor.last_sequence {
                    return Err(Error::Conflict);
                }
            }
            let sequence = max.checked_add(1).ok_or(Error::InvalidDatabase)?;
            let ack = Receipt {
                source_id: self.source.clone(),
                source_epoch: self.epoch.clone(),
                sequence,
                fingerprint,
                history_cursor: snapshot.cursor.clone(),
                draft_cursor: snapshot.draft_cursor.clone(),
                candidate_count: snapshot.candidates.len(),
            };
            ack.validate()?;
            tx.execute(
                "INSERT INTO snapshots VALUES(?1,?2,?3,?4,0)",
                params![
                    sequence,
                    snapshot.cursor.last_sequence,
                    ack.fingerprint,
                    encode(&ack)?
                ],
            )?;
            for (candidate, payload_hash) in snapshot.candidates.into_iter().zip(hashes) {
                let old:Option<(String,String)>=tx.query_row("SELECT a.candidate_id,c.payload_hash FROM active a JOIN candidates c USING(candidate_id) WHERE a.queue_key=?1",[&candidate.queue_key_base64],|r|Ok((r.get(0)?,r.get(1)?))).optional()?;
                let id = if let Some((id, old_hash)) = old.filter(|(_, h)| h == &payload_hash) {
                    let _ = old_hash;
                    id
                } else {
                    let id = hash(&encode(&json!([
                        "NXO1.candidate.v1",
                        self.context,
                        self.source,
                        self.epoch,
                        sequence,
                        candidate.queue_key_base64,
                        payload_hash
                    ]))?);
                    let payload = Payload {
                        intake_sequence: sequence,
                        context: self.context.clone(),
                        source_cursor: snapshot.cursor.clone(),
                        draft_cursor: snapshot.draft_cursor.clone(),
                        native: candidate.clone(),
                        media_provenance: media_provenance(),
                    };
                    let payload_bytes = encode(&payload)?;
                    if payload_bytes.len() > MAX_PAYLOAD_BYTES {
                        return Err(Error::SnapshotTooLarge);
                    }
                    let s = CandidateState::queued();
                    let sb = encode(&s)?;
                    tx.execute(
                        "INSERT INTO candidates VALUES(?1,?2,?3,?4,?5,?6)",
                        params![
                            id,
                            candidate.queue_key_base64,
                            payload_bytes,
                            payload_hash,
                            sb,
                            hash(&sb)
                        ],
                    )?;
                    id
                };
                tx.execute(
                    "INSERT INTO members VALUES(?1,?2,?3)",
                    params![sequence, candidate.queue_key_base64, id],
                )?;
            }
            tx.execute("INSERT INTO pending VALUES(1,?1)", [sequence])?;
            tx.commit()?;
            Ok(json!({"receipt":ack,"committed":false,"replayed":false,"networkAuthorized":false}))
        })();
        self.finish(r)
    }
    pub fn commit(&mut self, ack: &Receipt) -> Result<Value> {
        let r = (|| {
            self.audit()?;
            ack.validate()?;
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            let stored = receipt(&tx, ack.sequence)?.ok_or(Error::Conflict)?;
            if stored.0 != *ack {
                return Err(Error::Conflict);
            }
            if stored.1 {
                let mut v = status(&tx)?;
                v["replayed"] = json!(true);
                tx.commit()?;
                return Ok(v);
            }
            if pending(&tx)?.as_ref() != Some(ack) {
                return Err(Error::Conflict);
            }
            let old = members(
                &tx,
                "SELECT queue_key,candidate_id FROM active ORDER BY queue_key",
                None,
            )?;
            let new = members(
                &tx,
                "SELECT queue_key,candidate_id FROM members WHERE sequence=?1 ORDER BY queue_key",
                Some(ack.sequence),
            )?;
            let old_map: BTreeMap<_, _> = old.iter().cloned().collect();
            let new_map: BTreeMap<_, _> = new.iter().cloned().collect();
            for (key, id) in &old {
                if new_map.get(key) == Some(id) {
                    continue;
                }
                let mut s = state(&tx, id)?;
                s.source_present = false;
                if s.state == "inFlight" {
                    s.state = "awaitingReconciliation".into();
                    s.reason = Some("source_changed_during_attempt".into());
                } else if s.state == "queued" || s.state == "failed" {
                    s.state = "sourceAbsent".into();
                    s.reason = Some("source_removed_or_replaced_not_acceptance".into());
                }
                s.advance()?;
                write_state(&tx, id, &s)?;
            }
            for (key, id) in &new {
                if old_map.get(key) == Some(id) {
                    continue;
                }
                let mut s = state(&tx, id)?;
                s.source_present = true;
                // Any unresolved attempt on this native identity fences a new
                // version, even after an intermediate source removal/restart.
                let unresolved:bool=tx.query_row("SELECT EXISTS(SELECT 1 FROM candidates WHERE queue_key=?1 AND candidate_id!=?2 AND json_extract(CAST(state AS TEXT),'$.state') IN ('inFlight','awaitingReconciliation'))",params![key,id],|r|r.get(0))?;
                if unresolved {
                    s.state = "awaitingReconciliation".into();
                    s.reason = Some("previous_version_unresolved".into());
                }
                s.advance()?;
                write_state(&tx, id, &s)?;
            }
            tx.execute("DELETE FROM active", [])?;
            tx.execute(
                "INSERT INTO active SELECT queue_key,candidate_id FROM members WHERE sequence=?1",
                [ack.sequence],
            )?;
            tx.execute(
                "UPDATE snapshots SET committed=1 WHERE sequence=?1",
                [ack.sequence],
            )?;
            tx.execute(
                "UPDATE clock SET committed=?1,revision=revision+1 WHERE singleton=1",
                [ack.sequence],
            )?;
            tx.execute("DELETE FROM pending", [])?;
            let mut v = status(&tx)?;
            v["replayed"] = json!(false);
            tx.commit()?;
            Ok(v)
        })();
        self.finish(r)
    }
    pub fn page(&mut self, ack: &Receipt, after: Option<&str>, limit: usize) -> Result<Value> {
        let r = (|| {
            self.audit()?;
            ack.validate()?;
            if !(1..=512).contains(&limit) || after.is_some_and(|s| s.len() > 64) {
                return Err(Error::InvalidInput);
            }
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            if current(&tx)?.as_ref() != Some(ack) || pending(&tx)?.is_some() {
                return Err(Error::Conflict);
            }
            let mut records = Vec::new();
            {
                let mut stmt=tx.prepare("SELECT queue_key,candidate_id FROM active WHERE (?1 IS NULL OR queue_key>?1) ORDER BY queue_key LIMIT ?2")?;
                let pairs = stmt
                    .query_map(params![after, limit as i64 + 1], |r| {
                        Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
                    })?
                    .collect::<std::result::Result<Vec<_>, _>>()?;
                for (key, id) in pairs {
                    let s = state(&tx, &id)?;
                    records.push(json!({"queueKeyBase64":key,"candidateID":id,"state":s.state,"revision":s.revision}));
                }
            }
            let more = records.len() > limit;
            records.truncate(limit);
            let next = if more {
                records
                    .last()
                    .and_then(|r| r["queueKeyBase64"].as_str())
                    .map(str::to_owned)
            } else {
                None
            };
            tx.commit()?;
            Ok(
                json!({"cursor":ack,"records":records,"nextQueueKey":next,"networkAuthorized":false}),
            )
        })();
        self.finish(r)
    }
    pub fn candidate(&mut self, id: &str) -> Result<Value> {
        let r = (|| {
            self.audit()?;
            if !is_hash(id) {
                return Err(Error::InvalidInput);
            }
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            let p = payload(&tx, id)?;
            let s = state(&tx, id)?;
            tx.commit()?;
            Ok(json!({"candidateID":id,"payload":p,"control":s,"networkAuthorized":false}))
        })();
        self.finish(r)
    }
    pub fn resend_provenance(&mut self, native_ids: &[String]) -> Result<ResendProvenance> {
        let result = (|| {
            self.audit()?;
            if native_ids.is_empty() || native_ids.len() > 200 {
                return Err(Error::InvalidInput);
            }
            if pending(&self.connection)?.is_some() {
                return Err(Error::ProjectionPending);
            }
            let cursor = current(&self.connection)?.ok_or(Error::Conflict)?;
            let (owner_generation, revision): (i64, i64) =
                self.connection
                    .query_row("SELECT generation,revision FROM clock", [], |r| {
                        Ok((r.get(0)?, r.get(1)?))
                    })?;
            let mut targets = Vec::new();
            for native_id in native_ids {
                let key = native_queue_key(native_id)?;
                let mut stmt = self.connection.prepare(
                    "SELECT candidate_id FROM candidates WHERE queue_key=?1 ORDER BY candidate_id",
                )?;
                let ids = stmt
                    .query_map([&key], |r| r.get::<_, String>(0))?
                    .collect::<std::result::Result<Vec<_>, _>>()?;
                let admitted:bool=self.connection.query_row("SELECT EXISTS(SELECT 1 FROM operations o JOIN candidates c ON c.candidate_id=json_extract(CAST(o.request AS TEXT),'$.candidateID') WHERE c.queue_key=?1 AND json_extract(CAST(o.request AS TEXT),'$.control.action')='dispatchAdmit')",[&key],|r|r.get(0))?;
                let mut attempted = admitted;
                for id in &ids {
                    let s = state(&self.connection, id)?;
                    attempted |= s.attempt_generation > 0
                        || s.attempt.is_some()
                        || s.accepted_receipt.is_some();
                }
                let never_dispatched = !ids.is_empty() && !attempted;
                let reason = if ids.is_empty() {
                    "history_unavailable"
                } else if never_dispatched {
                    "never_dispatched"
                } else {
                    "requires_reconciliation"
                };
                targets.push(ResendTargetProvenance {
                    native_id: native_id.clone(),
                    queue_key_base64: key,
                    candidate_ids: ids,
                    never_dispatched,
                    reason: reason.into(),
                });
            }
            let proof = ResendProvenance {
                context: self.context.clone(),
                source_id: self.source.clone(),
                source_epoch: self.epoch.clone(),
                cursor,
                owner_generation,
                revision,
                targets,
            };
            proof.validate()?;
            Ok(proof)
        })();
        self.finish(result)
    }
    /// A generic ledger claim is bookkeeping and cannot become an executor
    /// authorization. Dispatch has a distinct durable operation kind.
    pub fn control(&mut self, request: &ControlRequest) -> Result<Value> {
        if matches!(request.control, Control::DispatchAdmit { .. }) {
            return Err(Error::InvalidInput);
        }
        self.control_inner(request, None)
    }

    pub fn dispatch_admit(&mut self, request: &DispatchAdmissionRequest) -> Result<Value> {
        let native = encode(&request.native)?;
        if native.len() > MAX_PAYLOAD_BYTES {
            return Err(Error::SnapshotTooLarge);
        }
        request.expected_cursor.validate()?;
        let control = ControlRequest {
            operation_id: request.operation_id.clone(),
            candidate_id: request.candidate_id.clone(),
            owner_generation: request.owner_generation,
            expected_revision: request.expected_revision,
            control: Control::DispatchAdmit {
                expected_cursor: Box::new(request.expected_cursor.clone()),
                native_fingerprint: hash(&native),
            },
        };
        let result = self.control_inner(&control, Some(&request.native))?;
        let replayed = result["replayed"].as_bool().ok_or(Error::InvalidDatabase)?;
        let denied = result["dispatchDenied"].as_str();
        let admitted = !replayed && denied.is_none();
        let reason = if let Some(reason) = denied {
            reason
        } else if replayed {
            "already_admitted"
        } else {
            "admitted"
        };
        let attempt = if denied.is_none() {
            result["receipt"]["control"]["attempt"].clone()
        } else {
            Value::Null
        };
        Ok(json!({
            "authority":"rust-initial-dispatch", "executor":"retained-native-pending",
            "dispatchAuthorized":admitted, "networkAuthorized":false,
            "candidateID":request.candidate_id, "ownerGeneration":request.owner_generation,
            "attempt":attempt, "replayed":replayed, "reason":reason
        }))
    }

    fn control_inner(
        &mut self,
        request: &ControlRequest,
        native: Option<&SourceCandidate>,
    ) -> Result<Value> {
        let r = (|| {
            self.audit()?;
            if request.operation_id.is_empty()
                || request.operation_id.len() > 256
                || !is_hash(&request.candidate_id)
                || request.owner_generation < 1
                || request.expected_revision < 0
            {
                return Err(Error::InvalidInput);
            }
            if let Control::Fail { reason, .. } = &request.control {
                if reason.is_empty() || reason.len() > 4096 {
                    return Err(Error::InvalidInput);
                }
            }
            let fp = hash(&encode(request)?);
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            let generation: i64 = tx.query_row("SELECT generation FROM clock", [], |r| r.get(0))?;
            if generation != request.owner_generation {
                return Err(Error::StaleAttempt);
            }
            let previous: Option<(String, Vec<u8>)> = tx
                .query_row(
                    "SELECT fingerprint,result FROM operations WHERE operation_id=?1",
                    [&request.operation_id],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()?;
            if let Some((old, bytes)) = previous {
                if old != fp {
                    return Err(Error::Conflict);
                }
                let result: Value = decode(&bytes)?;
                let current = state(&tx, &request.candidate_id)?;
                tx.commit()?;
                return Ok(
                    json!({"receipt":result,"current":current,"replayed":true,"networkAuthorized":false}),
                );
            }
            if pending(&tx)?.is_some() {
                return Err(Error::ProjectionPending);
            }
            if let Control::DispatchAdmit {
                expected_cursor,
                native_fingerprint,
            } = &request.control
            {
                let expected_native = native.ok_or(Error::InvalidInput)?;
                if current(&tx)?.as_ref() != Some(expected_cursor.as_ref()) {
                    return Err(Error::Conflict);
                }
                let p = payload(&tx, &request.candidate_id)?;
                let active: bool = tx.query_row(
                    "SELECT EXISTS(SELECT 1 FROM active WHERE candidate_id=?1 AND queue_key=?2)",
                    params![request.candidate_id, expected_native.queue_key_base64],
                    |row| row.get(0),
                )?;
                if !active
                    || p.native != *expected_native
                    || hash(&encode(&p.native)?) != *native_fingerprint
                {
                    return Err(Error::Conflict);
                }
                // A generic fail/retry control is not verified transport proof.
                // Even if it rewrites state, it cannot authorize another initial
                // handoff of the same native queue identity or a later version.
                let previously_admitted: bool = tx.query_row(
                    "SELECT EXISTS(SELECT 1 FROM operations o JOIN candidates c ON c.candidate_id=json_extract(CAST(o.request AS TEXT),'$.candidateID') WHERE c.queue_key=?1 AND json_extract(CAST(o.request AS TEXT),'$.control.action')='dispatchAdmit')",
                    [&expected_native.queue_key_base64], |row| row.get(0)
                )?;
                if previously_admitted {
                    tx.commit()?;
                    return Ok(json!({"dispatchDenied":"previously_admitted","replayed":false}));
                }
            }
            let mut s = state(&tx, &request.candidate_id)?;
            if s.revision != request.expected_revision {
                return Err(Error::Conflict);
            }
            match &request.control {
                Control::Claim | Control::DispatchAdmit { .. } => {
                    if !s.source_present || s.state != "queued" {
                        if native.is_some() {
                            tx.commit()?;
                            return Ok(json!({"dispatchDenied":"not_queued","replayed":false}));
                        }
                        return Err(Error::InvalidTransition);
                    }
                    let g = s
                        .attempt_generation
                        .checked_add(1)
                        .ok_or(Error::InvalidDatabase)?;
                    let token = hash(&encode(&json!([
                        "NXO1.attempt.v1",
                        self.source,
                        self.epoch,
                        request.candidate_id,
                        generation,
                        g,
                        request.operation_id
                    ]))?);
                    s.attempt_generation = g;
                    s.attempt = Some(Attempt {
                        owner_generation: generation,
                        generation: g,
                        token,
                    });
                    s.state = "inFlight".into();
                    s.reason = None;
                }
                Control::Unknown { attempt } | Control::Fail { attempt, .. } => {
                    if s.state != "inFlight"
                        || s.attempt.as_ref() != Some(attempt)
                        || attempt.owner_generation != generation
                    {
                        return Err(Error::StaleAttempt);
                    }
                    if let Control::Fail { reason, .. } = &request.control {
                        s.state = "failed".into();
                        s.reason = Some(reason.clone());
                    } else {
                        s.state = "awaitingReconciliation".into();
                        s.reason = Some("transport_outcome_unknown".into());
                    }
                }
                Control::Retry => {
                    if !s.source_present || s.state != "failed" {
                        return Err(Error::InvalidTransition);
                    }
                    s.state = "queued".into();
                    s.reason = None;
                }
                Control::Cancel => {
                    if !matches!(s.state.as_str(), "queued" | "failed" | "inFlight") {
                        return Err(Error::InvalidTransition);
                    }
                    if s.state == "inFlight" {
                        s.state = "awaitingReconciliation".into();
                        s.reason = Some("cancel_requested_after_claim".into());
                    } else {
                        s.state = "cancelled".into();
                        s.reason = Some("local_cancel_requested_native_removal_required".into());
                    }
                }
            }
            s.advance()?;
            write_state(&tx, &request.candidate_id, &s)?;
            tx.execute("UPDATE clock SET revision=revision+1 WHERE singleton=1", [])?;
            let receipt = json!({"operationID":request.operation_id,"candidateID":request.candidate_id,"control":s,"ownerGeneration":generation});
            tx.execute(
                "INSERT INTO operations VALUES(?1,?2,?3,?4,?5)",
                params![
                    request.operation_id,
                    fp,
                    encode(request)?,
                    encode(&receipt)?,
                    hash(&encode(&receipt)?)
                ],
            )?;
            tx.commit()?;
            Ok(json!({"receipt":receipt,"current":s,"replayed":false,"networkAuthorized":false}))
        })();
        self.finish(r)
    }
}

fn encode<T: Serialize + ?Sized>(v: &T) -> Result<Vec<u8>> {
    serde_json::to_vec(v).map_err(|_| Error::InvalidInput)
}
fn decode<T: for<'de> Deserialize<'de>>(b: &[u8]) -> Result<T> {
    serde_json::from_slice(b).map_err(|_| Error::InvalidDatabase)
}
fn hash(v: &[u8]) -> String {
    Sha256::digest(v)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}
fn is_hash(s: &str) -> bool {
    s.len() == 64
        && s.bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}
fn snapshot_fingerprint(
    cursor: &CommittedCursor,
    draft: Option<&DraftCursor>,
    members: &[(String, String)],
) -> Result<String> {
    Ok(hash(&encode(&json!([
        "NXO1.snapshot.v1",
        cursor,
        draft,
        members
    ]))?))
}
fn receipt(c: &Connection, seq: i64) -> Result<Option<(Receipt, bool)>> {
    let row: Option<(Vec<u8>, bool)> = c
        .query_row(
            "SELECT receipt,committed FROM snapshots WHERE sequence=?1",
            [seq],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    row.map(|(b, committed)| {
        let r: Receipt = decode(&b)?;
        r.validate().map_err(|_| Error::InvalidDatabase)?;
        if r.sequence != seq {
            return Err(Error::InvalidDatabase);
        }
        Ok((r, committed))
    })
    .transpose()
}
fn current(c: &Connection) -> Result<Option<Receipt>> {
    let seq: i64 = c.query_row("SELECT committed FROM clock", [], |r| r.get(0))?;
    if seq == 0 {
        Ok(None)
    } else {
        let (r, ok) = receipt(c, seq)?.ok_or(Error::InvalidDatabase)?;
        if !ok {
            return Err(Error::InvalidDatabase);
        }
        Ok(Some(r))
    }
}
fn pending(c: &Connection) -> Result<Option<Receipt>> {
    let seq: Option<i64> = c
        .query_row("SELECT sequence FROM pending", [], |r| r.get(0))
        .optional()?;
    seq.map(|s| {
        receipt(c, s)?
            .filter(|(_, ok)| !*ok)
            .map(|r| r.0)
            .ok_or(Error::InvalidDatabase)
    })
    .transpose()
}
fn status(c: &Connection) -> Result<Value> {
    let (generation, revision): (i64, i64) =
        c.query_row("SELECT generation,revision FROM clock", [], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })?;
    let count: i64 = c.query_row("SELECT count(*) FROM active", [], |r| r.get(0))?;
    Ok(
        json!({"cursor":current(c)?,"pending":pending(c)?,"authority":"rust-candidate-ledger","networkAuthorized":false,"ownerGeneration":generation,"revision":revision,"queueCount":count}),
    )
}
fn state(c: &Connection, id: &str) -> Result<CandidateState> {
    let row: Option<(Vec<u8>, String)> = c
        .query_row(
            "SELECT state,state_hash FROM candidates WHERE candidate_id=?1",
            [id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    let (b, h) = row.ok_or(Error::NotFound)?;
    if b.len() > 32768 || hash(&b) != h {
        return Err(Error::InvalidDatabase);
    }
    let s: CandidateState = decode(&b)?;
    s.validate()?;
    Ok(s)
}
fn write_state(c: &Connection, id: &str, s: &CandidateState) -> Result<()> {
    s.validate()?;
    let b = encode(s)?;
    if c.execute(
        "UPDATE candidates SET state=?2,state_hash=?3 WHERE candidate_id=?1",
        params![id, b, hash(&b)],
    )? != 1
    {
        return Err(Error::NotFound);
    }
    Ok(())
}
fn payload(c: &Connection, id: &str) -> Result<Payload> {
    let row: Option<(Vec<u8>, String, String)> = c
        .query_row(
            "SELECT payload,payload_hash,queue_key FROM candidates WHERE candidate_id=?1",
            [id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .optional()?;
    let (b, h, k) = row.ok_or(Error::NotFound)?;
    if b.len() > MAX_PAYLOAD_BYTES {
        return Err(Error::InvalidDatabase);
    }
    let p: Payload = decode(&b)?;
    p.source_cursor
        .validate()
        .map_err(|_| Error::InvalidDatabase)?;
    let intake = receipt(c, p.intake_sequence)?
        .ok_or(Error::InvalidDatabase)?
        .0;
    let expected_id = hash(&encode(&json!([
        "NXO1.candidate.v1",
        p.context,
        p.source_cursor.source_id,
        p.source_cursor.source_epoch,
        p.intake_sequence,
        p.native.queue_key_base64,
        h
    ]))?);
    if expected_id != id
        || intake.history_cursor != p.source_cursor
        || intake.draft_cursor != p.draft_cursor
        || hash(&encode(&p.native)?) != h
        || p.native.queue_key_base64 != k
        || p.media_provenance != media_provenance()
    {
        return Err(Error::InvalidDatabase);
    }
    Ok(p)
}
fn candidate_ids(c: &Connection) -> Result<Vec<String>> {
    let mut s = c.prepare("SELECT candidate_id FROM candidates")?;
    Ok(s.query_map([], |r| r.get(0))?
        .collect::<std::result::Result<Vec<_>, _>>()?)
}
fn members(c: &Connection, sql: &str, seq: Option<i64>) -> Result<Vec<(String, String)>> {
    let mut s = c.prepare(sql)?;
    let mut rows = if let Some(seq) = seq {
        s.query([seq])?
    } else {
        s.query([])?
    };
    let mut v = Vec::new();
    while let Some(r) = rows.next()? {
        if v.len() >= MAX_CANDIDATES {
            return Err(Error::InvalidDatabase);
        }
        v.push((r.get(0)?, r.get(1)?));
    }
    Ok(v)
}
fn reject_special(p: &Path) -> Result<()> {
    if let Ok(m) = std::fs::symlink_metadata(p) {
        if !m.is_file() || m.file_type().is_symlink() {
            return Err(super::Error::InvalidPath.into());
        }
    }
    Ok(())
}
fn validate_database(
    c: &Connection,
    context: &DraftContext,
    source: &str,
    epoch: &str,
) -> Result<()> {
    let app: i32 = c.query_row("PRAGMA application_id", [], |r| r.get(0))?;
    if app != APPLICATION_ID {
        return Err(super::Error::ForeignDatabase.into());
    }
    let version: u32 = c.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    if version != SCHEMA_VERSION {
        return Err(super::Error::NewerSchema {
            found: version,
            supported: SCHEMA_VERSION,
        }
        .into());
    }
    let mut s = c.prepare(
        "SELECT name,sql FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*' ORDER BY name",
    )?;
    let actual = s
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
    for table in ["owner", "clock"] {
        let n: i64 = c.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0))?;
        if n != 1 {
            return Err(Error::InvalidDatabase);
        }
    }
    let oversized:bool=c.query_row("SELECT EXISTS(SELECT 1 FROM owner WHERE length(account)>16384 OR length(actor)>16384 OR length(source)!=36 OR length(epoch)!=36) OR EXISTS(SELECT 1 FROM candidates WHERE length(payload)>?1 OR length(state)>32768 OR length(candidate_id)!=64 OR length(queue_key)>64) OR EXISTS(SELECT 1 FROM snapshots WHERE length(receipt)>16384) OR EXISTS(SELECT 1 FROM operations WHERE length(result)>65536 OR length(request)>65536 OR length(fingerprint)!=64 OR length(result_hash)!=64 OR length(operation_id)>256)",[MAX_PAYLOAD_BYTES as i64],|r|r.get(0))?;
    if oversized {
        return Err(Error::InvalidDatabase);
    }
    let (a, u, so, ep): (String, String, String, String) =
        c.query_row("SELECT account,actor,source,epoch FROM owner", [], |r| {
            Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?))
        })?;
    if a != context.account_id || u != context.actor_id {
        return Err(Error::WrongOwner);
    }
    if so != source || ep != epoch {
        return Err(Error::WrongSource);
    }
    let integrity: String = c.query_row("PRAGMA quick_check", [], |r| r.get(0))?;
    if integrity != "ok" {
        return Err(Error::InvalidDatabase);
    }
    if c.prepare("PRAGMA foreign_key_check")?
        .query([])?
        .next()?
        .is_some()
    {
        return Err(Error::InvalidDatabase);
    }
    for id in candidate_ids(c)? {
        if !is_hash(&id) {
            return Err(Error::InvalidDatabase);
        }
        let p = payload(c, &id)?;
        let state = state(c, &id)?;
        let active: bool = c.query_row(
            "SELECT EXISTS(SELECT 1 FROM active WHERE candidate_id=?1)",
            [&id],
            |r| r.get(0),
        )?;
        if state.source_present != active {
            return Err(Error::InvalidDatabase);
        }
        if p.context != *context
            || p.source_cursor.source_id != source
            || p.source_cursor.source_epoch != epoch
        {
            return Err(Error::InvalidDatabase);
        }
    }
    {
        let mut statement = c.prepare(
            "SELECT operation_id,fingerprint,request,result,result_hash FROM operations",
        )?;
        let mut rows = statement.query([])?;
        while let Some(row) = rows.next()? {
            let id: String = row.get(0)?;
            let fp: String = row.get(1)?;
            let request: Vec<u8> = row.get(2)?;
            let result: Vec<u8> = row.get(3)?;
            let checksum: String = row.get(4)?;
            let command: ControlRequest = decode(&request)?;
            if command.operation_id != id || hash(&request) != fp || hash(&result) != checksum {
                return Err(Error::InvalidDatabase);
            }
            let result: Value = decode(&result)?;
            if result["operationID"] != id || result["candidateID"] != command.candidate_id {
                return Err(Error::InvalidDatabase);
            }
            if let Control::DispatchAdmit {
                expected_cursor,
                native_fingerprint,
            } = &command.control
            {
                let original = payload(c, &command.candidate_id)?;
                let admitted: CandidateState = serde_json::from_value(result["control"].clone())
                    .map_err(|_| Error::InvalidDatabase)?;
                admitted.validate()?;
                let member: bool = c.query_row(
                    "SELECT EXISTS(SELECT 1 FROM members WHERE sequence=?1 AND queue_key=?2 AND candidate_id=?3)",
                    params![expected_cursor.sequence, original.native.queue_key_base64, command.candidate_id],
                    |row| row.get(0)
                )?;
                let a = admitted.attempt.as_ref().ok_or(Error::InvalidDatabase)?;
                let token = hash(&encode(&json!([
                    "NXO1.attempt.v1",
                    source,
                    epoch,
                    command.candidate_id,
                    command.owner_generation,
                    a.generation,
                    command.operation_id
                ]))?);
                if !member
                    || receipt(c, expected_cursor.sequence)?
                        != Some((expected_cursor.as_ref().clone(), true))
                    || !is_hash(native_fingerprint)
                    || hash(&encode(&original.native)?) != *native_fingerprint
                    || admitted.state != "inFlight"
                    || !admitted.source_present
                    || admitted.revision
                        != command
                            .expected_revision
                            .checked_add(1)
                            .ok_or(Error::InvalidDatabase)?
                    || admitted.accepted_receipt.is_some()
                    || a.owner_generation != command.owner_generation
                    || a.token != token
                    || result["ownerGeneration"] != command.owner_generation
                {
                    return Err(Error::InvalidDatabase);
                }
            }
        }
    }
    let mismatched: bool = c.query_row("SELECT EXISTS(SELECT 1 FROM members m JOIN candidates c USING(candidate_id) WHERE m.queue_key!=c.queue_key) OR EXISTS(SELECT 1 FROM active a JOIN candidates c USING(candidate_id) WHERE a.queue_key!=c.queue_key)", [], |r| r.get(0))?;
    if mismatched {
        return Err(Error::InvalidDatabase);
    }
    let current = current(c)?;
    let pending = pending(c)?;
    let committed_sequence = current.as_ref().map_or(0, |r| r.sequence);
    if pending
        .as_ref()
        .is_some_and(|p| p.sequence != committed_sequence + 1)
    {
        return Err(Error::InvalidDatabase);
    }
    let mut stmt = c.prepare(
        "SELECT sequence,history_sequence,fingerprint,committed FROM snapshots ORDER BY sequence",
    )?;
    let mut rows = stmt.query([])?;
    let mut expected_seq = 1;
    let mut last_history = -1;
    while let Some(row) = rows.next()? {
        let seq: i64 = row.get(0)?;
        let hist: i64 = row.get(1)?;
        let fp: String = row.get(2)?;
        let committed: bool = row.get(3)?;
        let (r, _) = receipt(c, seq)?.ok_or(Error::InvalidDatabase)?;
        if seq != expected_seq
            || hist <= last_history
            || hist != r.history_cursor.last_sequence
            || fp != r.fingerprint
            || r.source_id != source
            || r.source_epoch != epoch
        {
            return Err(Error::InvalidDatabase);
        }
        expected_seq += 1;
        last_history = hist;
        let ms = members(
            c,
            "SELECT m.queue_key,c.payload_hash FROM members m JOIN candidates c USING(candidate_id) WHERE sequence=?1 ORDER BY m.queue_key",
            Some(seq),
        )?;
        if ms.len() != r.candidate_count
            || snapshot_fingerprint(&r.history_cursor, r.draft_cursor.as_ref(), &ms)? != fp
        {
            return Err(Error::InvalidDatabase);
        }
        if committed {
            if current.as_ref().is_none_or(|r| r.sequence < seq) {
                return Err(Error::InvalidDatabase);
            }
        } else if pending.as_ref() != Some(&r) {
            return Err(Error::InvalidDatabase);
        }
    }
    if expected_seq - 1 != committed_sequence + i64::from(pending.is_some()) {
        return Err(Error::InvalidDatabase);
    }
    let active = members(
        c,
        "SELECT queue_key,candidate_id FROM active ORDER BY queue_key",
        None,
    )?;
    let expected = if let Some(r) = &current {
        members(
            c,
            "SELECT queue_key,candidate_id FROM members WHERE sequence=?1 ORDER BY queue_key",
            Some(r.sequence),
        )?
    } else {
        Vec::new()
    };
    if active != expected {
        return Err(Error::InvalidDatabase);
    }
    for (_, id) in active {
        if !state(c, &id)?.source_present {
            return Err(Error::InvalidDatabase);
        }
    }
    Ok(())
}
pub(crate) fn encode_base64(bytes: &[u8]) -> String {
    const A: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut s = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for p in bytes.chunks(3) {
        let a = p[0];
        let b = p.get(1).copied().unwrap_or(0);
        let c = p.get(2).copied().unwrap_or(0);
        s.push(A[(a >> 2) as usize] as char);
        s.push(A[(((a & 3) << 4) | (b >> 4)) as usize] as char);
        s.push(if p.len() > 1 {
            A[(((b & 15) << 2) | (c >> 6)) as usize] as char
        } else {
            '='
        });
        s.push(if p.len() > 2 {
            A[(c & 63) as usize] as char
        } else {
            '='
        });
    }
    s
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::storage::native_history::{Change, Chunk, Manifest};
    use std::sync::atomic::{AtomicU64, Ordering};
    const SOURCE: &str = "D79E1805-F8D7-44CA-8643-444260A07D14";
    const EPOCH: &str = "212510E9-B9EA-49C7-B1DA-72DE2D3D9498";
    const DRAFT: &str = "AAEEBA80-8D66-407F-9B63-2A735AD71664";
    fn context() -> DraftContext {
        DraftContext {
            account_id: "local:99".into(),
            actor_id: "Nexus".into(),
        }
    }
    fn live_resend(operation: &str, native_id: &str) -> crate::storage::live_commands::Admit {
        crate::storage::live_commands::parse(&serde_json::to_vec(&json!({
            "operationID":operation,"kind":"resend","scope":{"peerID":"-99","threadID":null},"draft":null,"consumptionProjectionBase64":null,"preparationFingerprint":null,
            "payload":{"codec":"nexus.native.projection.v1","bytesBase64":encode_base64(b"full frozen original"),"messages":[{"kind":"message","destinationPeerID":"-99","destinationThreadID":null,"text":"retry","forwardSource":null,"groupKey":null,"entities":[],"reply":null,"storyReply":null,"options":{"silent":false,"scheduleTime":null,"sendAsPeerID":null,"effectID":null,"forwardHideNames":false,"forwardHideCaptions":false},"mediaReferences":[],"extensions":[]}]},
            "targets":[{"operationID":null,"clientID":null,"nativeID":native_id}],"media":[]
        })).unwrap()).unwrap()
    }
    #[test]
    fn live_resend_proof_allows_only_audited_never_dispatched_original() {
        use crate::storage::live_commands::{
            LiveCommandRepository, ProjectionDisposition, ProjectionReceipt,
        };
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let native = candidate(1, b"original");
        let cursor = apply(&mut h, additions(&native));
        let ack = prepare(&mut o, &mut h, &cursor);
        o.commit(&ack).unwrap();
        let mut commands = LiveCommandRepository::open(
            s.0.join("commands"),
            context(),
            SOURCE.into(),
            EPOCH.into(),
        )
        .unwrap();
        let request = live_resend("replace", "-99:-3:1");
        assert!(commands.admit(&request).is_err());
        let command = commands.admit_resend(&request, &mut o).unwrap();
        assert_eq!(
            command["resendProvenance"]["targets"][0]["neverDispatched"],
            true
        );
        commands
            .projected(&ProjectionReceipt {
                operation_id: "replace".into(),
                fingerprint: command["fingerprint"].as_str().unwrap().into(),
                native_ids: vec!["-99:-3:2".into()],
                disposition: ProjectionDisposition::Applied,
            })
            .unwrap();
        assert_eq!(
            commands.dispatch_check("-99:-3:2").unwrap()["eligible"],
            true
        );
        assert_eq!(
            commands.dispatch_check("-99:-3:1").unwrap()["reason"],
            "superseded"
        );
        drop(commands);
        let mut commands = LiveCommandRepository::open(
            s.0.join("commands"),
            context(),
            SOURCE.into(),
            EPOCH.into(),
        )
        .unwrap();
        assert_eq!(
            commands.admit_resend(&request, &mut o).unwrap()["replayed"],
            true
        );
        assert_eq!(
            commands.dispatch_check("-99:-3:2").unwrap()["eligible"],
            true
        );
    }
    #[test]
    fn live_resend_unknown_survives_fail_source_removal_and_reopen_without_permission() {
        use crate::storage::live_commands::{
            LiveCommandRepository, ProjectionDisposition, ProjectionReceipt,
        };
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let native = candidate(1, b"original");
        let cursor = apply(&mut h, additions(&native));
        let ack = prepare(&mut o, &mut h, &cursor);
        o.commit(&ack).unwrap();
        let candidate_id = id(&mut o, &ack);
        let start = admission(&mut o, &ack, &candidate_id, "initial", &native);
        o.dispatch_admit(&start).unwrap();
        let old_attempt = attempt(&mut o, &candidate_id);
        let failed = request(
            &mut o,
            &candidate_id,
            "failed",
            Control::Fail {
                attempt: old_attempt,
                reason: "native failed flag".into(),
            },
        );
        o.control(&failed).unwrap();
        let cursor = apply(
            &mut h,
            vec![change(
                "t11",
                native.queue_key_base64.clone(),
                Some(String::new()),
                None,
            )],
        );
        let ack = prepare(&mut o, &mut h, &cursor);
        o.commit(&ack).unwrap();
        let mut commands = LiveCommandRepository::open(
            s.0.join("commands"),
            context(),
            SOURCE.into(),
            EPOCH.into(),
        )
        .unwrap();
        let request = live_resend("replace", "-99:-3:1");
        let command = commands.admit_resend(&request, &mut o).unwrap();
        assert_eq!(
            command["resendProvenance"]["targets"][0]["neverDispatched"],
            false
        );
        commands
            .projected(&ProjectionReceipt {
                operation_id: "replace".into(),
                fingerprint: command["fingerprint"].as_str().unwrap().into(),
                native_ids: vec!["-99:-3:2".into()],
                disposition: ProjectionDisposition::Applied,
            })
            .unwrap();
        assert_eq!(
            commands.dispatch_check("-99:-3:2").unwrap()["reason"],
            "requires_reconciliation"
        );
        drop(commands);
        drop(o);
        let mut o = s.outbox(Some(ack)).unwrap();
        let mut commands = LiveCommandRepository::open(
            s.0.join("commands"),
            context(),
            SOURCE.into(),
            EPOCH.into(),
        )
        .unwrap();
        assert_eq!(
            commands.admit_resend(&request, &mut o).unwrap()["replayed"],
            true
        );
        assert_eq!(
            commands.dispatch_check("-99:-3:2").unwrap()["eligible"],
            false
        );
    }
    #[test]
    fn resend_missing_candidate_history_is_not_proof_of_no_dispatch() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let cursor = apply(&mut h, additions(&candidate(1, b"unrelated")));
        let ack = prepare(&mut o, &mut h, &cursor);
        o.commit(&ack).unwrap();
        let proof = o.resend_provenance(&["-99:-3:999".into()]).unwrap();
        assert!(!proof.targets[0].never_dispatched);
        assert_eq!(proof.targets[0].reason, "history_unavailable");
        assert!(o.resend_provenance(&["-99:-3:0999".into()]).is_err());
    }
    #[test]
    fn resending_an_unstarted_replacement_preserves_unknown_ancestor_fence() {
        use crate::storage::live_commands::{
            LiveCommandRepository, ProjectionDisposition, ProjectionReceipt,
        };
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let native = candidate(1, b"original");
        let cursor = apply(&mut h, additions(&native));
        let ack = prepare(&mut o, &mut h, &cursor);
        o.commit(&ack).unwrap();
        let cid = id(&mut o, &ack);
        let start = admission(&mut o, &ack, &cid, "initial", &native);
        o.dispatch_admit(&start).unwrap();
        let mut commands = LiveCommandRepository::open(
            s.0.join("commands"),
            context(),
            SOURCE.into(),
            EPOCH.into(),
        )
        .unwrap();
        let first = commands
            .admit_resend(&live_resend("replace", "-99:-3:1"), &mut o)
            .unwrap();
        commands
            .projected(&ProjectionReceipt {
                operation_id: "replace".into(),
                fingerprint: first["fingerprint"].as_str().unwrap().into(),
                native_ids: vec!["-99:-3:2".into()],
                disposition: ProjectionDisposition::Applied,
            })
            .unwrap();
        let cursor = apply(
            &mut h,
            additions(&candidate(2, b"never dispatched replacement")),
        );
        let ack = prepare(&mut o, &mut h, &cursor);
        o.commit(&ack).unwrap();
        let mut again = live_resend("replace-again", "-99:-3:2");
        again.targets[0].operation_id = Some("replace".into());
        again.targets[0].client_id = Some(first["clientIDs"][0].as_str().unwrap().into());
        let second = commands.admit_resend(&again, &mut o).unwrap();
        assert_eq!(
            second["resendProvenance"]["targets"][0]["neverDispatched"],
            true
        );
        commands
            .projected(&ProjectionReceipt {
                operation_id: "replace-again".into(),
                fingerprint: second["fingerprint"].as_str().unwrap().into(),
                native_ids: vec!["-99:-3:3".into()],
                disposition: ProjectionDisposition::Applied,
            })
            .unwrap();
        assert_eq!(
            commands.dispatch_check("-99:-3:3").unwrap()["reason"],
            "requires_reconciliation"
        );
        drop(commands);
        let mut commands = LiveCommandRepository::open(
            s.0.join("commands"),
            context(),
            SOURCE.into(),
            EPOCH.into(),
        )
        .unwrap();
        assert_eq!(
            commands.dispatch_check("-99:-3:3").unwrap()["eligible"],
            false
        );
    }
    fn draft() -> DraftCursor {
        DraftCursor {
            source_id: DRAFT.into(),
            last_sequence: 0,
            last_event_id: None,
            last_fingerprint: None,
        }
    }
    fn tables() -> Vec<String> {
        vec!["t11".into(), "t4".into(), "t7".into()]
    }
    struct Sandbox(PathBuf);
    impl Sandbox {
        fn new() -> Self {
            static N: AtomicU64 = AtomicU64::new(0);
            let stamp = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos();
            let p = PathBuf::from("/tmp").join(format!(
                "nxo-test-{stamp}-{}",
                N.fetch_add(1, Ordering::Relaxed)
            ));
            std::fs::create_dir(&p).unwrap();
            Self(p)
        }
        fn history(&self) -> NativeHistoryRepository {
            NativeHistoryRepository::open(
                self.0.join("history"),
                context(),
                SOURCE.into(),
                EPOCH.into(),
                tables(),
                None,
            )
            .unwrap()
        }
        fn outbox(&self, ack: Option<Receipt>) -> Result<NativeOutboxRepository> {
            NativeOutboxRepository::open(
                self.0.join("queue"),
                context(),
                SOURCE.into(),
                EPOCH.into(),
                ack,
            )
        }
    }
    impl Drop for Sandbox {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }
    fn change(table: &str, key: String, before: Option<String>, after: Option<String>) -> Change {
        Change {
            table: table.into(),
            key_base64: key,
            before_base64: before,
            after_base64: after,
        }
    }
    fn candidate(n: i32, text: &[u8]) -> SourceCandidate {
        let mut q = (-3i32).to_be_bytes().to_vec();
        q.extend_from_slice(&n.to_be_bytes());
        q.extend_from_slice(&(-99i64).to_be_bytes());
        let mut i = (-99i64).to_be_bytes().to_vec();
        i.extend_from_slice(&(-3i32).to_be_bytes());
        i.extend_from_slice(&n.to_be_bytes());
        let mut h = i[..12].to_vec();
        h.extend_from_slice(&(-177i32).to_be_bytes());
        h.extend_from_slice(&n.to_be_bytes());
        let mut value = vec![0u8];
        value.extend_from_slice(&(-177i32).to_le_bytes());
        SourceCandidate {
            queue_key_base64: encode_base64(&q),
            queue_payload_base64: String::new(),
            index_key_base64: encode_base64(&i),
            index_payload_base64: encode_base64(&value),
            history_key_base64: encode_base64(&h),
            history_payload_base64: encode_base64(text),
        }
    }
    fn additions(c: &SourceCandidate) -> Vec<Change> {
        vec![
            change(
                "t11",
                c.queue_key_base64.clone(),
                None,
                Some(c.queue_payload_base64.clone()),
            ),
            change(
                "t4",
                c.index_key_base64.clone(),
                None,
                Some(c.index_payload_base64.clone()),
            ),
            change(
                "t7",
                c.history_key_base64.clone(),
                None,
                Some(c.history_payload_base64.clone()),
            ),
        ]
    }
    fn apply(h: &mut NativeHistoryRepository, changes: Vec<Change>) -> CommittedCursor {
        let old: CommittedCursor =
            serde_json::from_value(h.status().unwrap()["cursor"].clone()).unwrap();
        let seq = old.last_sequence + 1;
        let mut chunk = Chunk {
            manifest: Manifest {
                source_id: SOURCE.into(),
                source_epoch: EPOCH.into(),
                sequence: seq,
                transaction_id: format!("{EPOCH}:{seq}"),
                kind: if seq == 1 { "baseline" } else { "delta" }.into(),
                previous_sequence: old.last_sequence,
                previous_transaction_id: old.last_transaction_id,
                previous_fingerprint: old.last_fingerprint,
                tables: tables(),
                draft_before: draft(),
                draft_after: draft(),
                chunk_count: 1,
                transaction_fingerprint: "0".repeat(64),
            },
            chunk_index: 0,
            chunk_fingerprint: String::new(),
            changes,
        };
        chunk.chunk_fingerprint = chunk.fingerprint();
        chunk.manifest.transaction_fingerprint = chunk
            .manifest
            .fingerprint(&[chunk.chunk_fingerprint.clone()]);
        serde_json::from_value(
            h.apply_chunk_json(&encode(&chunk.to_value()).unwrap())
                .unwrap()["cursor"]
                .clone(),
        )
        .unwrap()
    }
    fn prepare(
        o: &mut NativeOutboxRepository,
        h: &mut NativeHistoryRepository,
        c: &CommittedCursor,
    ) -> Receipt {
        let d = draft();
        serde_json::from_value(
            o.prepare(h, c, if c.last_sequence == 0 { None } else { Some(&d) })
                .unwrap()["receipt"]
                .clone(),
        )
        .unwrap()
    }
    fn id(o: &mut NativeOutboxRepository, r: &Receipt) -> String {
        o.page(r, None, 512).unwrap()["records"][0]["candidateID"]
            .as_str()
            .unwrap()
            .into()
    }
    fn request(
        o: &mut NativeOutboxRepository,
        id: &str,
        op: &str,
        control: Control,
    ) -> ControlRequest {
        let status = o.status().unwrap();
        let c = o.candidate(id).unwrap();
        ControlRequest {
            operation_id: op.into(),
            candidate_id: id.into(),
            owner_generation: status["ownerGeneration"].as_i64().unwrap(),
            expected_revision: c["control"]["revision"].as_i64().unwrap(),
            control,
        }
    }
    fn attempt(o: &mut NativeOutboxRepository, id: &str) -> Attempt {
        serde_json::from_value(o.candidate(id).unwrap()["control"]["attempt"].clone()).unwrap()
    }
    fn admission(
        o: &mut NativeOutboxRepository,
        ack: &Receipt,
        id: &str,
        op: &str,
        native: &SourceCandidate,
    ) -> DispatchAdmissionRequest {
        let r = request(o, id, op, Control::Claim);
        DispatchAdmissionRequest {
            operation_id: r.operation_id,
            candidate_id: r.candidate_id,
            owner_generation: r.owner_generation,
            expected_revision: r.expected_revision,
            expected_cursor: ack.clone(),
            native: native.clone(),
        }
    }
    #[test]
    fn dispatch_admission_is_durable_exact_and_never_replayed_as_authorization() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let native = candidate(1, b"rich message\0attributes\xffand media");
        let cursor = apply(&mut h, additions(&native));
        let ack = prepare(&mut o, &mut h, &cursor);
        o.commit(&ack).unwrap();
        let id = id(&mut o, &ack);
        let req = admission(&mut o, &ack, &id, "one-start", &native);
        let first = o.dispatch_admit(&req).unwrap();
        assert_eq!(first["dispatchAuthorized"], true);
        assert_eq!(first["networkAuthorized"], false);
        assert_eq!(first["authority"], "rust-initial-dispatch");
        assert_eq!(first["executor"], "retained-native-pending");
        assert_eq!(first["reason"], "admitted");
        assert_eq!(first["attempt"], json!(attempt(&mut o, &id)));
        let replay = o.dispatch_admit(&req).unwrap();
        assert_eq!(replay["dispatchAuthorized"], false);
        assert_eq!(replay["reason"], "already_admitted");
        assert_eq!(replay["replayed"], true);
        assert_eq!(replay["attempt"], first["attempt"]);
        // A separately named call is not a new user send or safe transport retry.
        let again = admission(&mut o, &ack, &id, "other-start", &native);
        assert_eq!(
            o.dispatch_admit(&again).unwrap()["reason"],
            "previously_admitted"
        );
        assert_eq!(
            o.candidate(&id).unwrap()["payload"]["native"],
            json!(native)
        );
        // Covers durable commit followed by crash before native handoff. There
        // is deliberately no auto-start based on absence of a native callback.
        drop(o);
        let mut o = s.outbox(Some(ack.clone())).unwrap();
        assert!(matches!(o.dispatch_admit(&req), Err(Error::StaleAttempt)));
        assert_eq!(
            o.candidate(&id).unwrap()["control"]["state"],
            "awaitingReconciliation"
        );
        let new = admission(&mut o, &ack, &id, "restart-start", &native);
        let denied = o.dispatch_admit(&new).unwrap();
        assert_eq!(denied["dispatchAuthorized"], false);
        assert_eq!(denied["reason"], "previously_admitted");
        assert_eq!(denied["attempt"], Value::Null);
        assert_eq!(
            o.candidate(&id).unwrap()["control"]["acceptedReceipt"],
            Value::Null
        );
    }
    #[test]
    fn dispatch_admission_checks_all_six_rows_cursor_owner_and_revision() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let native = candidate(1, b"original");
        let cursor = apply(&mut h, additions(&native));
        let ack = prepare(&mut o, &mut h, &cursor);
        o.commit(&ack).unwrap();
        let id = id(&mut o, &ack);
        let req = admission(&mut o, &ack, &id, "valid", &native);
        for field in [
            "queueKeyBase64",
            "queuePayloadBase64",
            "indexKeyBase64",
            "indexPayloadBase64",
            "historyKeyBase64",
            "historyPayloadBase64",
        ] {
            let mut invalid = json!(req);
            invalid["native"][field] = json!("Y2hhbmdlZA==");
            let invalid = serde_json::from_value(invalid).unwrap();
            assert!(
                matches!(o.dispatch_admit(&invalid), Err(Error::Conflict)),
                "{field}"
            );
        }
        let mut invalid = req.clone();
        invalid.expected_cursor.fingerprint = "e".repeat(64);
        assert!(matches!(o.dispatch_admit(&invalid), Err(Error::Conflict)));
        let mut invalid = req.clone();
        invalid.expected_revision += 1;
        assert!(matches!(o.dispatch_admit(&invalid), Err(Error::Conflict)));
        let mut invalid = req.clone();
        invalid.owner_generation += 1;
        assert!(matches!(
            o.dispatch_admit(&invalid),
            Err(Error::StaleAttempt)
        ));
        assert_eq!(o.candidate(&id).unwrap()["control"]["state"], "queued");
        assert_eq!(o.dispatch_admit(&req).unwrap()["dispatchAuthorized"], true);
    }
    #[test]
    fn dispatch_admission_modes_cannot_be_forged_or_rearmed_by_ledger_controls() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let native = candidate(1, b"same identity");
        let cursor = apply(&mut h, additions(&native));
        let ack = prepare(&mut o, &mut h, &cursor);
        o.commit(&ack).unwrap();
        let id = id(&mut o, &ack);
        let forged = request(
            &mut o,
            &id,
            "generic-dispatch",
            Control::DispatchAdmit {
                expected_cursor: Box::new(ack.clone()),
                native_fingerprint: hash(&encode(&native).unwrap()),
            },
        );
        assert!(matches!(o.control(&forged), Err(Error::InvalidInput)));
        let claim = request(&mut o, &id, "ledger-claim", Control::Claim);
        assert_eq!(o.control(&claim).unwrap()["networkAuthorized"], false);
        let denied = admission(&mut o, &ack, &id, "claim-is-not-dispatch", &native);
        assert_eq!(o.dispatch_admit(&denied).unwrap()["reason"], "not_queued");
        // Bookkeeping claim can be reconciled/retried before the *first* real
        // admission. A previously granted native identity cannot be rearmed.
        for round in 0..2 {
            let a = attempt(&mut o, &id);
            let fail = request(
                &mut o,
                &id,
                &format!("fail-{round}"),
                Control::Fail {
                    attempt: a,
                    reason: "local bookkeeping".into(),
                },
            );
            o.control(&fail).unwrap();
            let retry = request(&mut o, &id, &format!("retry-{round}"), Control::Retry);
            o.control(&retry).unwrap();
            let req = admission(&mut o, &ack, &id, &format!("dispatch-{round}"), &native);
            let result = o.dispatch_admit(&req).unwrap();
            assert_eq!(result["dispatchAuthorized"], round == 0);
            assert_eq!(
                result["reason"],
                if round == 0 {
                    "admitted"
                } else {
                    "previously_admitted"
                }
            );
        }
    }
    #[test]
    fn dispatch_cancel_change_and_removal_preserve_unknown_without_new_authorization() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let mut native = candidate(1, b"immutable first version");
        let cursor = apply(&mut h, additions(&native));
        let ack = prepare(&mut o, &mut h, &cursor);
        o.commit(&ack).unwrap();
        let first = id(&mut o, &ack);
        let start = admission(&mut o, &ack, &first, "start", &native);
        o.dispatch_admit(&start).unwrap();
        let original = o.candidate(&first).unwrap()["payload"].clone();
        let a = attempt(&mut o, &first);
        let cancel = request(&mut o, &first, "cancel", Control::Cancel);
        o.control(&cancel).unwrap();
        let retry = request(&mut o, &first, "retry", Control::Retry);
        assert!(matches!(o.control(&retry), Err(Error::InvalidTransition)));
        let old = native.history_payload_base64.clone();
        native.history_payload_base64 = encode_base64(b"native Sending flag projection");
        let cursor = apply(
            &mut h,
            vec![change(
                "t7",
                native.history_key_base64.clone(),
                Some(old),
                Some(native.history_payload_base64.clone()),
            )],
        );
        let changed = prepare(&mut o, &mut h, &cursor);
        o.commit(&changed).unwrap();
        let second = id(&mut o, &changed);
        assert_ne!(first, second);
        let start = admission(&mut o, &changed, &second, "mutated-projection", &native);
        let denied = o.dispatch_admit(&start).unwrap();
        assert_eq!(denied["reason"], "previously_admitted");
        assert_eq!(denied["dispatchAuthorized"], false);
        let late = request(
            &mut o,
            &first,
            "late",
            Control::Fail {
                attempt: a,
                reason: "late callback".into(),
            },
        );
        assert!(matches!(o.control(&late), Err(Error::StaleAttempt)));
        let cursor = apply(
            &mut h,
            vec![change(
                "t11",
                native.queue_key_base64.clone(),
                Some(String::new()),
                None,
            )],
        );
        let removed = prepare(&mut o, &mut h, &cursor);
        o.commit(&removed).unwrap();
        let mut stale = start;
        stale.expected_cursor = removed;
        assert!(matches!(o.dispatch_admit(&stale), Err(Error::Conflict)));
        assert_eq!(o.candidate(&first).unwrap()["payload"], original);
        assert_eq!(
            o.candidate(&first).unwrap()["control"]["acceptedReceipt"],
            Value::Null
        );
    }
    #[test]
    fn dispatch_cancel_before_admission_and_pending_projection_cannot_start() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let native = candidate(1, b"not started");
        let cursor = apply(&mut h, additions(&native));
        let ack = prepare(&mut o, &mut h, &cursor);
        o.commit(&ack).unwrap();
        let id = id(&mut o, &ack);
        let start = admission(&mut o, &ack, &id, "start", &native);
        let cursor = apply(&mut h, Vec::new());
        let next = prepare(&mut o, &mut h, &cursor);
        assert!(matches!(
            o.dispatch_admit(&start),
            Err(Error::ProjectionPending)
        ));
        o.commit(&next).unwrap();
        assert!(matches!(o.dispatch_admit(&start), Err(Error::Conflict)));
        let cancel = request(&mut o, &id, "cancel-before-send", Control::Cancel);
        o.control(&cancel).unwrap();
        let start = admission(&mut o, &next, &id, "cancelled", &native);
        let result = o.dispatch_admit(&start).unwrap();
        assert_eq!(result["reason"], "not_queued");
        assert_eq!(result["dispatchAuthorized"], false);
    }
    #[test]
    fn dispatch_receipt_provenance_is_validated_beyond_generic_checksums() {
        for field in ["cursor", "fingerprint", "attempt", "revision"] {
            let s = Sandbox::new();
            let mut h = s.history();
            let mut o = s.outbox(None).unwrap();
            let native = candidate(1, b"dispatch provenance");
            let cursor = apply(&mut h, additions(&native));
            let ack = prepare(&mut o, &mut h, &cursor);
            o.commit(&ack).unwrap();
            let id = id(&mut o, &ack);
            let req = admission(&mut o, &ack, &id, "grant", &native);
            o.dispatch_admit(&req).unwrap();
            drop(o);
            let db = Connection::open(s.0.join("queue")).unwrap();
            let (request, result): (Vec<u8>, Vec<u8>) = db
                .query_row(
                    "SELECT request,result FROM operations WHERE operation_id='grant'",
                    [],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .unwrap();
            let mut command: ControlRequest = decode(&request).unwrap();
            let mut result: Value = decode(&result).unwrap();
            match field {
                "cursor" => {
                    if let Control::DispatchAdmit {
                        expected_cursor, ..
                    } = &mut command.control
                    {
                        expected_cursor.fingerprint = "e".repeat(64);
                    }
                }
                "fingerprint" => {
                    if let Control::DispatchAdmit {
                        native_fingerprint, ..
                    } = &mut command.control
                    {
                        *native_fingerprint = "e".repeat(64);
                    }
                }
                "attempt" => result["control"]["attempt"]["token"] = json!("e".repeat(64)),
                "revision" => result["control"]["revision"] = json!(999),
                _ => unreachable!(),
            }
            let request = encode(&command).unwrap();
            let result = encode(&result).unwrap();
            db.execute("UPDATE operations SET request=?1,fingerprint=?2,result=?3,result_hash=?4 WHERE operation_id='grant'",
                params![request, hash(&request), result, hash(&result)]).unwrap();
            drop(db);
            let before = std::fs::read(s.0.join("queue")).unwrap();
            assert!(
                matches!(s.outbox(Some(ack)), Err(Error::InvalidDatabase)),
                "{field}"
            );
            assert_eq!(before, std::fs::read(s.0.join("queue")).unwrap(), "{field}");
        }
    }
    #[test]
    fn baseline_zero_prepare_commit_reopen_and_missing_acknowledged_store() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let c = serde_json::from_value(h.status().unwrap()["cursor"].clone()).unwrap();
        let r = prepare(&mut o, &mut h, &c);
        assert_eq!(r.candidate_count, 0);
        assert_eq!(r.sequence, 1);
        assert!(o.page(&r, None, 1).is_err());
        assert_eq!(o.commit(&r).unwrap()["queueCount"], 0);
        assert_eq!(o.commit(&r).unwrap()["replayed"], true);
        drop(o);
        let mut o = s.outbox(Some(r.clone())).unwrap();
        assert_eq!(o.status().unwrap()["ownerGeneration"], 2);
        drop(o);
        std::fs::remove_file(s.0.join("queue")).unwrap();
        assert!(matches!(s.outbox(Some(r)), Err(Error::Conflict)));
        assert!(!s.0.join("queue").exists());
    }
    #[test]
    fn exact_live_join_replay_payloads_media_and_cursor_fences() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let native = candidate(-17, b"attributes\0media-references\xff");
        let c = apply(&mut h, additions(&native));
        let r = prepare(&mut o, &mut h, &c);
        assert_eq!(
            o.prepare(&mut h, &c, Some(&draft())).unwrap()["replayed"],
            true
        );
        assert_eq!(o.commit(&r).unwrap()["networkAuthorized"], false);
        let id = id(&mut o, &r);
        let p = o.candidate(&id).unwrap();
        assert_eq!(p["payload"]["native"], json!(native));
        assert_eq!(p["payload"]["mediaProvenance"]["cleanupAuthorized"], false);
        let mut wrong = c.clone();
        wrong.last_fingerprint = Some("f".repeat(64));
        assert!(o.prepare(&mut h, &wrong, Some(&draft())).is_err());
        let mut wrongdraft = draft();
        wrongdraft.source_id = SOURCE.into();
        assert!(o.prepare(&mut h, &c, Some(&wrongdraft)).is_err());
        let mut changed = r.clone();
        changed.fingerprint = "e".repeat(64);
        assert!(matches!(o.commit(&changed), Err(Error::Conflict)));
        drop(o);
        let mut o = s.outbox(Some(r.clone())).unwrap();
        assert_eq!(
            o.candidate(&id).unwrap()["payload"]["native"],
            json!(native)
        );
        assert_eq!(
            o.page(&r, None, 1).unwrap()["records"]
                .as_array()
                .unwrap()
                .len(),
            1
        );
    }
    #[test]
    fn pending_survives_restart_and_receipt_prefix_allows_commit_marker_crash() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let a = candidate(1, b"one");
        let c = apply(&mut h, additions(&a));
        let r = prepare(&mut o, &mut h, &c);
        drop(o);
        let mut o = s.outbox(None).unwrap();
        assert_eq!(o.status().unwrap()["pending"], json!(r));
        o.commit(&r).unwrap();
        let b = candidate(2, b"two");
        let c = apply(&mut h, additions(&b));
        let next = prepare(&mut o, &mut h, &c);
        o.commit(&next).unwrap();
        drop(o);
        let mut o = s.outbox(Some(r)).unwrap();
        assert_eq!(o.status().unwrap()["cursor"], json!(next));
        assert_eq!(o.commit(&next).unwrap()["replayed"], true);
    }
    #[test]
    fn removal_retains_payload_and_never_synthesizes_acceptance() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let a = candidate(1, b"unsent media");
        let c = apply(&mut h, additions(&a));
        let r = prepare(&mut o, &mut h, &c);
        o.commit(&r).unwrap();
        let id = id(&mut o, &r);
        let c = apply(
            &mut h,
            vec![change(
                "t11",
                a.queue_key_base64.clone(),
                Some(String::new()),
                None,
            )],
        );
        let r = prepare(&mut o, &mut h, &c);
        o.commit(&r).unwrap();
        let p = o.candidate(&id).unwrap();
        assert_eq!(p["control"]["state"], "sourceAbsent");
        assert_eq!(p["control"]["acceptedReceipt"], Value::Null);
        assert_eq!(p["payload"]["native"], json!(a));
        assert_eq!(o.status().unwrap()["queueCount"], 0);
    }
    #[test]
    fn changed_candidate_during_claim_is_immutable_and_quarantines_new_version() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let a = candidate(1, b"old");
        let c = apply(&mut h, additions(&a));
        let r = prepare(&mut o, &mut h, &c);
        o.commit(&r).unwrap();
        let first = id(&mut o, &r);
        let req = request(&mut o, &first, "claim", Control::Claim);
        o.control(&req).unwrap();
        let c = apply(
            &mut h,
            vec![change(
                "t7",
                a.history_key_base64.clone(),
                Some(a.history_payload_base64.clone()),
                Some(encode_base64(b"edited")),
            )],
        );
        let r = prepare(&mut o, &mut h, &c);
        o.commit(&r).unwrap();
        let second = id(&mut o, &r);
        assert_ne!(first, second);
        assert_eq!(o.candidate(&first).unwrap()["payload"]["native"], json!(a));
        assert_eq!(
            o.candidate(&first).unwrap()["control"]["state"],
            "awaitingReconciliation"
        );
        assert_eq!(
            o.candidate(&second).unwrap()["control"]["state"],
            "awaitingReconciliation"
        );
        let retry = request(&mut o, &second, "retry", Control::Retry);
        assert!(matches!(o.control(&retry), Err(Error::InvalidTransition)));
    }
    #[test]
    fn single_owner_claim_replay_stale_callbacks_and_restart_unknown() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        assert!(matches!(
            s.outbox(None),
            Err(Error::Storage(super::super::Error::Busy))
        ));
        let a = candidate(1, b"one");
        let c = apply(&mut h, additions(&a));
        let r = prepare(&mut o, &mut h, &c);
        o.commit(&r).unwrap();
        let id = id(&mut o, &r);
        let req = request(&mut o, &id, "claim", Control::Claim);
        let first = o.control(&req).unwrap();
        let replay = o.control(&req).unwrap();
        assert_eq!(replay["replayed"], true);
        assert_eq!(first["receipt"], replay["receipt"]);
        assert_eq!(replay["networkAuthorized"], false);
        let attempt = attempt(&mut o, &id);
        drop(o);
        let mut o = s.outbox(Some(r)).unwrap();
        assert_eq!(
            o.candidate(&id).unwrap()["control"]["state"],
            "awaitingReconciliation"
        );
        assert!(matches!(o.control(&req), Err(Error::StaleAttempt)));
        let late = request(
            &mut o,
            &id,
            "late",
            Control::Fail {
                attempt,
                reason: "not accepted".into(),
            },
        );
        assert!(matches!(o.control(&late), Err(Error::StaleAttempt)));
    }
    #[test]
    fn cancellation_and_definitive_failure_do_not_authorize_second_dispatch() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let a = candidate(1, b"one");
        let c = apply(&mut h, additions(&a));
        let r = prepare(&mut o, &mut h, &c);
        o.commit(&r).unwrap();
        let id = id(&mut o, &r);
        let claim = request(&mut o, &id, "claim1", Control::Claim);
        o.control(&claim).unwrap();
        let att = attempt(&mut o, &id);
        let failed = request(
            &mut o,
            &id,
            "failed",
            Control::Fail {
                attempt: att.clone(),
                reason: "fake adapter definite rejection".into(),
            },
        );
        o.control(&failed).unwrap();
        let retry = request(&mut o, &id, "retry", Control::Retry);
        o.control(&retry).unwrap();
        let claim2 = request(&mut o, &id, "claim2", Control::Claim);
        o.control(&claim2).unwrap();
        assert_eq!(attempt(&mut o, &id).generation, 2);
        let stale = request(&mut o, &id, "stale", Control::Unknown { attempt: att });
        assert!(matches!(o.control(&stale), Err(Error::StaleAttempt)));
        let cancel = request(&mut o, &id, "cancel", Control::Cancel);
        o.control(&cancel).unwrap();
        assert_eq!(
            o.candidate(&id).unwrap()["control"]["state"],
            "awaitingReconciliation"
        );
        let retry = request(&mut o, &id, "retry-unknown", Control::Retry);
        assert!(o.control(&retry).is_err());
    }
    #[test]
    fn orphan_corrupt_index_and_unknown_queue_layout_fail_closed() {
        for mode in 0..3 {
            let s = Sandbox::new();
            let mut h = s.history();
            let mut o = s.outbox(None).unwrap();
            let mut a = candidate(1, b"one");
            if mode == 1 {
                a.index_payload_base64 = encode_base64(&[1, 0, 0, 0, 0]);
            }
            if mode == 2 {
                a.queue_key_base64 = encode_base64(b"unknown");
            }
            let mut changes = additions(&a);
            if mode == 0 {
                changes.pop();
            }
            let c = apply(&mut h, changes);
            assert!(o.prepare(&mut h, &c, Some(&draft())).is_err());
            assert_eq!(o.status().unwrap()["queueCount"], 0);
            assert_eq!(o.status().unwrap()["pending"], Value::Null);
        }
    }
    #[test]
    fn altered_external_store_is_fenced_and_wrong_owner_epoch_cannot_open() {
        let s = Sandbox::new();
        let mut o = s.outbox(None).unwrap();
        let c = Connection::open(s.0.join("queue")).unwrap();
        c.execute("UPDATE owner SET source=?1", [EPOCH]).unwrap();
        assert!(matches!(o.status(), Err(Error::WrongSource)));
        drop(o);
        assert!(matches!(s.outbox(None), Err(Error::WrongSource)));
    }
    #[test]
    fn queue_pagination_is_complete_canonical_base64_order() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let mut changes = Vec::new();
        let mut keys = Vec::new();
        for n in [-1, 1, 17, 999, i32::MIN, i32::MAX] {
            let a = candidate(n, b"one");
            keys.push(a.queue_key_base64.clone());
            changes.extend(additions(&a));
        }
        let c = apply(&mut h, changes);
        let r = prepare(&mut o, &mut h, &c);
        o.commit(&r).unwrap();
        let mut got = Vec::new();
        let mut after = None;
        loop {
            let page = o.page(&r, after.as_deref(), 2).unwrap();
            got.extend(
                page["records"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .map(|v| v["queueKeyBase64"].as_str().unwrap().to_string()),
            );
            after = page["nextQueueKey"].as_str().map(str::to_owned);
            if after.is_none() {
                break;
            }
        }
        keys.sort();
        assert_eq!(keys, got);
    }
    #[test]
    fn provenance_corruption_is_detected_without_changing_native_bytes() {
        for field in ["sourceCursor", "draftCursor", "intakeSequence"] {
            let sandbox = Sandbox::new();
            let mut history = sandbox.history();
            let mut outbox = sandbox.outbox(None).unwrap();
            let native = candidate(1, b"opaque media");
            let cursor = apply(&mut history, additions(&native));
            let receipt = prepare(&mut outbox, &mut history, &cursor);
            outbox.commit(&receipt).unwrap();
            let id = id(&mut outbox, &receipt);
            drop(outbox);
            let db = Connection::open(sandbox.0.join("queue")).unwrap();
            let bytes: Vec<u8> = db
                .query_row(
                    "SELECT payload FROM candidates WHERE candidate_id=?1",
                    [&id],
                    |r| r.get(0),
                )
                .unwrap();
            let mut p: Value = serde_json::from_slice(&bytes).unwrap();
            match field {
                "sourceCursor" => p[field]["lastFingerprint"] = json!("f".repeat(64)),
                "draftCursor" => p[field]["sourceID"] = json!(SOURCE),
                _ => p[field] = json!(99),
            }
            db.execute(
                "UPDATE candidates SET payload=?1 WHERE candidate_id=?2",
                params![encode(&p).unwrap(), id],
            )
            .unwrap();
            drop(db);
            assert!(matches!(
                sandbox.outbox(Some(receipt)),
                Err(Error::InvalidDatabase)
            ));
        }
    }
    #[test]
    fn removal_reinsert_after_unknown_keeps_old_payload_and_blocks_new_attempt() {
        let s = Sandbox::new();
        let mut h = s.history();
        let mut o = s.outbox(None).unwrap();
        let native = candidate(1, b"same bytes");
        let c = apply(&mut h, additions(&native));
        let r = prepare(&mut o, &mut h, &c);
        o.commit(&r).unwrap();
        let old = id(&mut o, &r);
        let claim = request(&mut o, &old, "claim", Control::Claim);
        o.control(&claim).unwrap();
        let c = apply(
            &mut h,
            vec![change(
                "t11",
                native.queue_key_base64.clone(),
                Some(String::new()),
                None,
            )],
        );
        let r = prepare(&mut o, &mut h, &c);
        o.commit(&r).unwrap();
        drop(o);
        let mut o = s.outbox(Some(r)).unwrap();
        let c = apply(
            &mut h,
            vec![change(
                "t11",
                native.queue_key_base64.clone(),
                None,
                Some(String::new()),
            )],
        );
        let r = prepare(&mut o, &mut h, &c);
        o.commit(&r).unwrap();
        let new = id(&mut o, &r);
        assert_ne!(old, new);
        assert_eq!(
            o.candidate(&old).unwrap()["control"]["state"],
            "awaitingReconciliation"
        );
        assert_eq!(
            o.candidate(&new).unwrap()["control"]["state"],
            "awaitingReconciliation"
        );
        assert_eq!(
            o.candidate(&old).unwrap()["payload"]["native"],
            json!(native)
        );
        let retry = request(&mut o, &new, "retry", Control::Retry);
        assert!(o.control(&retry).is_err());
    }
}
