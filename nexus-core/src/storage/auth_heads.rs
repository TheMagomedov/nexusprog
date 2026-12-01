//! Actual private SQLite executor. SQLite stores only immutable-object refs,
//! hashes, revisions and guards, never credential/journal/profile payload bytes.
//! No Keychain API is called here. The future Swift adapter is add-only and must
//! return real readback from the exact object selector, including on duplicate.
use crate::server::adoption::lifecycle::{Scope, ScopedWrite};
use crate::server::adoption::{ActivationWitness, Observation, Store};
use crate::server::{CONTRACT_ID, REST_BASE_URL};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use sha2::{Digest, Sha256};
use std::{collections::BTreeSet, fmt};
const MAX_BYTES: usize = 512 * 1024;
const JOURNAL_NS: &str = "chat.nexus.auth-adoption.v1";
const CATALOG_NS: &str = "chat.nexus.auth-catalog.v1";
use rusqlite::{
    Connection, OpenFlags, OptionalExtension, Transaction, TransactionBehavior, params,
};
use std::collections::BTreeMap;
use std::fs;
use std::fs::OpenOptions;
#[cfg(unix)]
use std::os::unix::fs::MetadataExt;
#[cfg(unix)]
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;

pub const OBJECT_SERVICE: &str = "chat.nexus.auth-objects.v1";
const APPLICATION_ID: i64 = 0x4e584155;
const SCHEMA_VERSION: i64 = 2;
const SCHEMA_SQL: &str = "CREATE TABLE meta(singleton INTEGER PRIMARY KEY CHECK(singleton=1), schema_version INTEGER NOT NULL, instance BLOB NOT NULL CHECK(length(instance)=32), server TEXT NOT NULL, contract TEXT NOT NULL, commit_seq BLOB NOT NULL CHECK(length(commit_seq)=8));
CREATE TABLE heads(scope_key TEXT PRIMARY KEY, service TEXT NOT NULL, selector TEXT NOT NULL, revision BLOB NOT NULL CHECK(length(revision)=8), object_ref BLOB, identity TEXT NOT NULL UNIQUE);
CREATE TABLE operations(operation_id BLOB PRIMARY KEY CHECK(length(operation_id)=16), descriptor_id TEXT NOT NULL UNIQUE, target_key TEXT NOT NULL, expected_heads BLOB NOT NULL, desired_head BLOB NOT NULL, state INTEGER NOT NULL CHECK(state IN(0,1)), committed_seq BLOB, committed_heads BLOB, FOREIGN KEY(target_key) REFERENCES heads(scope_key));
CREATE TABLE preauth_operations(operation_id BLOB PRIMARY KEY CHECK(length(operation_id)=16), kind INTEGER NOT NULL CHECK(kind IN(0,1)), flow_id BLOB, descriptor_id TEXT NOT NULL UNIQUE, target_key TEXT NOT NULL, expected_heads BLOB NOT NULL, desired_head BLOB NOT NULL, state INTEGER NOT NULL CHECK(state IN(0,1)), committed_seq BLOB, committed_heads BLOB, FOREIGN KEY(target_key) REFERENCES heads(scope_key));";
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StoreError {
    InvalidInput,
    Corrupt,
    WrongStore,
    UnknownScope,
    Unavailable,
    MissingObject,
    Stale,
    Conflict,
    AlreadyExists,
    Exhausted,
    Busy,
    StorageFailure,
    CommitOutcomeUnknown,
    TerminalState,
}
impl From<rusqlite::Error> for StoreError {
    fn from(error: rusqlite::Error) -> Self {
        match error {
            rusqlite::Error::SqliteFailure(e, _)
                if matches!(
                    e.code,
                    rusqlite::ErrorCode::DatabaseBusy | rusqlite::ErrorCode::DatabaseLocked
                ) =>
            {
                Self::Busy
            }
            _ => Self::StorageFailure,
        }
    }
}
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct ObjectRef {
    selector: String,
    payload_hash: String,
    payload_length: u64,
}
impl ObjectRef {
    pub fn service(&self) -> &'static str {
        OBJECT_SERVICE
    }
    pub fn selector(&self) -> &str {
        &self.selector
    }
    pub fn payload_hash(&self) -> &str {
        &self.payload_hash
    }
    pub fn payload_length(&self) -> u64 {
        self.payload_length
    }
}
impl fmt::Debug for ObjectRef {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("ObjectRef([REDACTED])")
    }
}
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct Head {
    key: String,
    service: String,
    selector: String,
    revision: u64,
    object: Option<ObjectRef>,
    identity: String,
}
impl fmt::Debug for Head {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Head([REDACTED])")
    }
}
pub(super) struct SelectedCredential {
    catalog_head: String,
    account: crate::server::auth::AccountId,
    write_id: String,
    head: Head,
    reference: ObjectRef,
}
impl SelectedCredential {
    pub(super) fn reference(&self) -> &ObjectRef {
        &self.reference
    }
}

type Heads = [Head; 4];
type HeadRow = (String, String, Vec<u8>, Option<Vec<u8>>, String);
type OperationRow = (
    String,
    Vec<u8>,
    Vec<u8>,
    i64,
    Option<Vec<u8>>,
    Option<Vec<u8>>,
    String,
);

/// Opaque reference set from a consistent DB read; materialization below checks
/// real object bytes and rereads the same heads before minting SnapshotToken.
pub struct ObjectReads {
    instance: [u8; 32],
    scope: Scope,
    heads: Heads,
}
impl ObjectReads {
    pub fn objects(&self) -> Vec<ObjectRef> {
        self.heads.iter().filter_map(|h| h.object.clone()).collect()
    }
}
/// Only this executor can construct the capability. A public bool/JSON cannot.
pub struct SnapshotToken {
    instance: [u8; 32],
    scope: Scope,
    heads: Heads,
    observation: Observation,
}
impl fmt::Debug for SnapshotToken {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("SnapshotToken([REDACTED])")
    }
}
impl SnapshotToken {
    pub(crate) fn observation(&self) -> &Observation {
        &self.observation
    }
    pub(crate) fn scope(&self) -> &Scope {
        &self.scope
    }
}
#[derive(Clone)]
pub struct ObjectPut {
    instance: [u8; 32],
    operation: [u8; 16],
    descriptor_id: String,
    reference: ObjectRef,
    bytes: Vec<u8>,
}
impl ObjectPut {
    pub fn reference(&self) -> &ObjectRef {
        &self.reference
    }
    pub fn bytes_for_immutable_store(&self) -> &[u8] {
        &self.bytes
    }
    pub fn operation_id(&self) -> [u8; 16] {
        self.operation
    }
}
impl fmt::Debug for ObjectPut {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("ObjectPut([REDACTED])")
    }
}
/// Minted after COMMIT only. Never deserialize this type from Swift/UI JSON.
pub struct HeadCommitReceipt {
    instance: [u8; 32],
    operation: [u8; 16],
    descriptor_id: String,
    heads: Heads,
    sequence: u64,
}
impl fmt::Debug for HeadCommitReceipt {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("HeadCommitReceipt([REDACTED])")
    }
}
impl HeadCommitReceipt {
    pub fn operation_id(&self) -> [u8; 16] {
        self.operation
    }
    pub fn commit_sequence(&self) -> u64 {
        self.sequence
    }
    pub(crate) fn checked_observation<'a>(
        &self,
        snapshot: &'a SnapshotToken,
    ) -> Result<&'a Observation, StoreError> {
        if self.instance != snapshot.instance || self.heads != snapshot.heads {
            return Err(StoreError::Stale);
        }
        Ok(&snapshot.observation)
    }
    pub(crate) fn descriptor_id(&self) -> &str {
        &self.descriptor_id
    }
}
#[derive(Debug)]
pub enum Publication {
    Committed(Box<HeadCommitReceipt>),
    HistoricalCommit,
}

pub struct Executor {
    connection: Connection,
    instance: [u8; 32],
    #[cfg(test)]
    lose_next_commit_reply: bool,
    #[cfg(test)]
    test_probe: Option<fn(CommitCheckpoint)>,
}
impl Executor {
    fn take_commit_reply_fault(&mut self) -> bool {
        #[cfg(test)]
        {
            std::mem::take(&mut self.lose_next_commit_reply)
        }
        #[cfg(not(test))]
        {
            false
        }
    }
    pub fn create_new(path: &Path, instance: [u8; 32]) -> Result<Self, StoreError> {
        Self::create_internal(
            path,
            instance,
            executor_open_flags(),
            #[cfg(test)]
            None,
        )
    }
    #[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
    pub(super) fn create_guarded(path: &Path, instance: [u8; 32]) -> Result<Self, StoreError> {
        Self::create_internal(
            path,
            instance,
            super::auth_path::existing_sqlite_flags(),
            #[cfg(test)]
            None,
        )
    }
    #[cfg(test)]
    fn create_new_with_probe(
        path: &Path,
        instance: [u8; 32],
        probe: fn(CommitCheckpoint),
    ) -> Result<Self, StoreError> {
        Self::create_internal(path, instance, executor_open_flags(), Some(probe))
    }
    fn create_internal(
        path: &Path,
        instance: [u8; 32],
        flags: OpenFlags,
        #[cfg(test)] probe: Option<fn(CommitCheckpoint)>,
    ) -> Result<Self, StoreError> {
        if instance == [0; 32] {
            return Err(StoreError::InvalidInput);
        }
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        options.mode(0o600);
        options.open(path).map_err(|e| {
            if e.kind() == std::io::ErrorKind::AlreadyExists {
                StoreError::AlreadyExists
            } else {
                StoreError::StorageFailure
            }
        })?;
        let mut connection = open_connection(path, flags)?;
        configure_connection(&connection)?;
        let tx = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
        tx.execute_batch("PRAGMA application_id=1314406741; PRAGMA user_version=2;")?;
        tx.execute_batch(SCHEMA_SQL)?;
        tx.execute(
            "INSERT INTO meta VALUES(1,?1,?2,?3,?4,?5)",
            params![
                SCHEMA_VERSION,
                instance.as_slice(),
                REST_BASE_URL,
                CONTRACT_ID,
                0u64.to_be_bytes().as_slice()
            ],
        )?;
        #[cfg(test)]
        probe_checkpoint(probe, CheckpointKind::Initialize, CommitPhase::Before, None);
        commit_write(tx, false)?;
        #[cfg(test)]
        probe_checkpoint(probe, CheckpointKind::Initialize, CommitPhase::After, None);
        let this = Self {
            connection,
            instance,
            #[cfg(test)]
            lose_next_commit_reply: false,
            #[cfg(test)]
            test_probe: None,
        };
        this.validate_meta()?;
        Ok(this)
    }
    pub fn open_existing(path: &Path, instance: [u8; 32]) -> Result<Self, StoreError> {
        Self::open_internal(path, instance, executor_open_flags())
    }
    #[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
    pub(super) fn open_guarded(path: &Path, instance: [u8; 32]) -> Result<Self, StoreError> {
        Self::open_internal(path, instance, super::auth_path::existing_sqlite_flags())
    }
    fn open_internal(
        path: &Path,
        instance: [u8; 32],
        flags: OpenFlags,
    ) -> Result<Self, StoreError> {
        let connection = open_connection(path, flags)?;
        let this = Self {
            connection,
            instance,
            #[cfg(test)]
            lose_next_commit_reply: false,
            #[cfg(test)]
            test_probe: None,
        };
        this.validate_meta()?;
        configure_connection(&this.connection)?;
        Ok(this)
    }
    fn validate_meta(&self) -> Result<(), StoreError> {
        validate_database(&self.connection, self.instance)
    }
    /// Explicit registration never resets an existing head. It is not legacy
    /// inventory/migration proof; the future driver must gate new scopes there.
    pub fn register_scope(&mut self, scope: &Scope) -> Result<(), StoreError> {
        self.validate_meta()?;
        let lose_reply = self.take_commit_reply_fault();
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        validate_database(&tx, self.instance)?;
        for scoped in four_scopes(scope) {
            let head = make_head(self.instance, &scoped, 0, None)?;
            tx.execute("INSERT INTO heads(scope_key,service,selector,revision,object_ref,identity) VALUES(?1,?2,?3,?4,NULL,?5) ON CONFLICT(scope_key) DO NOTHING",params![head.key,head.service,head.selector,0u64.to_be_bytes().as_slice(),head.identity])?;
            // An already registered head is authoritative, including tombstones.
            read_head(&tx, self.instance, &scoped)?;
        }
        commit_write(tx, lose_reply)?;
        Ok(())
    }
    pub fn observe(&mut self, scope: &Scope) -> Result<ObjectReads, StoreError> {
        self.validate_meta()?;
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        let heads = read_heads(&tx, self.instance, scope)?;
        tx.commit()?;
        Ok(ObjectReads {
            instance: self.instance,
            scope: scope.clone(),
            heads,
        })
    }
    /// Caller supplies exact OS readbacks for requested refs, outside any SQL
    /// transaction. Missing/unavailable readbacks never become empty heads.
    pub fn materialize(
        &mut self,
        reads: ObjectReads,
        objects: &BTreeMap<String, Vec<u8>>,
    ) -> Result<SnapshotToken, StoreError> {
        if reads.instance != self.instance {
            return Err(StoreError::WrongStore);
        }
        if objects.len() != reads.heads.iter().filter(|h| h.object.is_some()).count() {
            return Err(StoreError::InvalidInput);
        }
        let mut bytes: Vec<Option<Vec<u8>>> = Vec::with_capacity(4);
        for head in &reads.heads {
            bytes.push(match &head.object {
                None => None,
                Some(reference) => {
                    let value = objects
                        .get(&reference.selector)
                        .ok_or(StoreError::MissingObject)?;
                    verify_object(reference, value)?;
                    Some(value.clone())
                }
            });
        }
        let observation = Observation {
            journal: bytes[0].take(),
            account: bytes[1].take(),
            pending: bytes[2].take(),
            catalog: bytes[3].take().ok_or(StoreError::Unavailable)?,
        };
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        if read_heads(&tx, self.instance, &reads.scope)? != reads.heads {
            return Err(StoreError::Stale);
        }
        tx.commit()?;
        Ok(SnapshotToken {
            instance: self.instance,
            scope: reads.scope,
            heads: reads.heads,
            observation,
        })
    }
    pub fn prepare(
        &mut self,
        write: &ScopedWrite,
        snapshot: &SnapshotToken,
        operation: [u8; 16],
    ) -> Result<ObjectPut, StoreError> {
        if operation == [0; 16] || snapshot.instance != self.instance {
            return Err(StoreError::WrongStore);
        }
        if four_keys(write.scope()) != four_keys(&snapshot.scope)
            || write.scope().flow_id() != snapshot.scope.flow_id()
            || write.scope().adoption_id() != snapshot.scope.adoption_id()
        {
            return Err(StoreError::WrongStore);
        }
        write
            .descriptor()
            .verify_before_store(&snapshot.observation)
            .map_err(|_| StoreError::Stale)?;
        let index = store_index(write.scope().store());
        let current = &snapshot.heads[index];
        if current.revision != write.descriptor().expected_revision() {
            return Err(StoreError::Conflict);
        }
        let payload = write.descriptor().bytes_for_secure_store();
        if payload.is_empty() || payload.len() > MAX_BYTES {
            return Err(StoreError::InvalidInput);
        }
        let reference = object_ref(
            self.instance,
            operation,
            write.scope(),
            write.descriptor().id(),
            payload,
        );
        let desired = make_head(
            self.instance,
            write.scope(),
            write.descriptor().revision(),
            Some(reference.clone()),
        )?;
        let expected_bytes = encode_refs(&snapshot.heads)?;
        let desired_bytes = encode_refs(&desired)?;
        #[cfg(test)]
        let probe = self.test_probe;
        let lose_reply = self.take_commit_reply_fault();
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        validate_database(&tx, self.instance)?;
        if read_heads(&tx, self.instance, &snapshot.scope)? != snapshot.heads {
            return Err(StoreError::Stale);
        }
        if preauth::operation_exists(&tx, operation)? {
            return Err(StoreError::Conflict);
        }
        if let Some(old) = load_operation(&tx, operation)? {
            validate_operation(self.instance, operation, &old)?;
            if old.descriptor_id != write.descriptor().id()
                || old.expected != snapshot.heads
                || old.desired != desired
                || old.state != 0
            {
                return Err(StoreError::Conflict);
            }
        } else {
            let other: Option<Vec<u8>> = tx
                .query_row(
                    "SELECT operation_id FROM operations WHERE descriptor_id=?1",
                    params![write.descriptor().id()],
                    |r| r.get(0),
                )
                .optional()?;
            if other.is_some() {
                return Err(StoreError::Conflict);
            }
            tx.execute(
                "INSERT INTO operations VALUES(?1,?2,?3,?4,?5,0,NULL,NULL)",
                params![
                    operation.as_slice(),
                    write.descriptor().id(),
                    desired.key,
                    expected_bytes,
                    desired_bytes
                ],
            )?;
        }
        #[cfg(test)]
        probe_checkpoint(
            probe,
            CheckpointKind::AdoptionPrepare,
            CommitPhase::Before,
            Some(operation),
        );
        commit_write(tx, lose_reply)?;
        #[cfg(test)]
        probe_checkpoint(
            probe,
            CheckpointKind::AdoptionPrepare,
            CommitPhase::After,
            Some(operation),
        );
        Ok(ObjectPut {
            instance: self.instance,
            operation,
            descriptor_id: write.descriptor().id().into(),
            reference,
            bytes: payload.to_vec(),
        })
    }
    /// Verifies immutable object bytes before acquiring SQLite writer lock.
    /// Prepared metadata is loaded again inside BEGIN IMMEDIATE; caller cannot
    /// replace guards or select another target. No external I/O occurs in tx.
    pub fn publish(
        &mut self,
        operation: [u8; 16],
        actual_selector: &str,
        actual_object_bytes: &[u8],
    ) -> Result<Publication, StoreError> {
        self.publish_checked(operation, actual_selector, actual_object_bytes, None)
    }

    fn publish_checked(
        &mut self,
        operation: [u8; 16],
        actual_selector: &str,
        actual_object_bytes: &[u8],
        prepared: Option<&ObjectPut>,
    ) -> Result<Publication, StoreError> {
        // With a rollback journal, even a reader can block promotion at COMMIT.
        // Take the final lock before observing any heads or changing the operation.
        #[cfg(test)]
        let probe = self.test_probe;
        let tx = publication_transaction(&mut self.connection)?;
        validate_database(&tx, self.instance)?;
        let op = load_operation(&tx, operation)?.ok_or(StoreError::Unavailable)?;
        validate_operation(self.instance, operation, &op)?;
        let reference = op.desired.object.as_ref().ok_or(StoreError::Corrupt)?;
        if reference.selector != actual_selector
            || prepared.is_some_and(|put| {
                put.descriptor_id != op.descriptor_id || &put.reference != reference
            })
        {
            return Err(StoreError::WrongStore);
        }
        verify_object(reference, actual_object_bytes)?;
        let heads = read_heads_from_stored(&tx, self.instance, &op.expected)?;
        if op.state == 1 {
            let committed = op.committed_heads.ok_or(StoreError::Corrupt)?;
            if heads != committed {
                return Ok(Publication::HistoricalCommit);
            }
            let receipt = HeadCommitReceipt {
                instance: self.instance,
                operation,
                descriptor_id: op.descriptor_id,
                heads: committed,
                sequence: op.committed_seq.ok_or(StoreError::Corrupt)?,
            };
            tx.commit()?;
            return Ok(Publication::Committed(Box::new(receipt)));
        }
        if heads != op.expected {
            return Err(StoreError::Stale);
        }
        let previous: Vec<u8> =
            tx.query_row("SELECT commit_seq FROM meta WHERE singleton=1", [], |r| {
                r.get(0)
            })?;
        let sequence = decode_u64(&previous)?
            .checked_add(1)
            .ok_or(StoreError::Exhausted)?;
        let index = op
            .expected
            .iter()
            .position(|h| h.key == op.desired.key)
            .ok_or(StoreError::Corrupt)?;
        let changed=tx.execute("UPDATE heads SET revision=?1, object_ref=?2, identity=?3 WHERE scope_key=?4 AND identity=?5",params![op.desired.revision.to_be_bytes().as_slice(),encode_refs(op.desired.object.as_ref().ok_or(StoreError::Corrupt)?)?,op.desired.identity,op.desired.key,op.expected[index].identity])?;
        if changed != 1 {
            return Err(StoreError::Stale);
        }
        let mut after = op.expected;
        after[index] = op.desired;
        tx.execute(
            "UPDATE meta SET commit_seq=?1 WHERE singleton=1 AND commit_seq=?2",
            params![sequence.to_be_bytes().as_slice(), previous],
        )?;
        let changed=tx.execute("UPDATE operations SET state=1, committed_seq=?1, committed_heads=?2 WHERE operation_id=?3 AND state=0",params![sequence.to_be_bytes().as_slice(),encode_refs(&after)?,operation.as_slice()])?;
        if changed != 1 {
            return Err(StoreError::Stale);
        }
        #[cfg(test)]
        probe_checkpoint(
            probe,
            CheckpointKind::AdoptionPublish,
            CommitPhase::Before,
            Some(operation),
        );
        #[cfg(test)]
        let lose_reply = std::mem::take(&mut self.lose_next_commit_reply);
        #[cfg(not(test))]
        let lose_reply = false;
        commit_write(tx, lose_reply)?;
        #[cfg(test)]
        probe_checkpoint(
            probe,
            CheckpointKind::AdoptionPublish,
            CommitPhase::After,
            Some(operation),
        );
        Ok(Publication::Committed(Box::new(HeadCommitReceipt {
            instance: self.instance,
            operation,
            descriptor_id: op.descriptor_id,
            heads: after,
            sequence,
        })))
    }
    pub fn publish_put(
        &mut self,
        put: &ObjectPut,
        actual_selector: &str,
        actual: &[u8],
    ) -> Result<Publication, StoreError> {
        if put.instance != self.instance {
            return Err(StoreError::WrongStore);
        }
        self.publish_checked(put.operation, actual_selector, actual, Some(put))
    }
    pub fn validate_snapshot(&mut self, snapshot: &SnapshotToken) -> Result<(), StoreError> {
        if snapshot.instance != self.instance {
            return Err(StoreError::WrongStore);
        }
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        if read_heads(&tx, self.instance, &snapshot.scope)? != snapshot.heads {
            return Err(StoreError::Stale);
        }
        tx.commit()?;
        Ok(())
    }
    /// Last Rust-side check; the platform still serializes presentation with
    /// account switching and must not replay an old witness unconditionally.
    pub fn activation_witness(
        &mut self,
        owner: &mut crate::server::adoption::lifecycle::Lifecycle,
        snapshot: &SnapshotToken,
    ) -> Result<ActivationWitness, StoreError> {
        self.validate_snapshot(snapshot)?;
        owner
            .activation_witness(&snapshot.observation)
            .map_err(|_| StoreError::Stale)
    }
    pub fn prepared_object(&self, operation: [u8; 16]) -> Result<ObjectRef, StoreError> {
        self.validate_meta()?;
        let op = load_operation(&self.connection, operation)?.ok_or(StoreError::Unavailable)?;
        validate_operation(self.instance, operation, &op)?;
        op.desired.object.ok_or(StoreError::Corrupt)
    }
}

#[derive(PartialEq, Eq)]
struct Operation {
    target_key: String,
    descriptor_id: String,
    expected: Heads,
    desired: Head,
    state: i64,
    committed_seq: Option<u64>,
    committed_heads: Option<Heads>,
}
fn load_operation(
    connection: &Connection,
    operation: [u8; 16],
) -> Result<Option<Operation>, StoreError> {
    let row:Option<OperationRow>=connection.query_row("SELECT descriptor_id,expected_heads,desired_head,state,committed_seq,committed_heads,target_key FROM operations WHERE operation_id=?1",params![operation.as_slice()],|r|Ok((r.get(0)?,r.get(1)?,r.get(2)?,r.get(3)?,r.get(4)?,r.get(5)?,r.get(6)?))).optional()?;
    row.map(|r| {
        Ok(Operation {
            target_key: r.6,
            descriptor_id: r.0,
            expected: decode_refs(&r.1)?,
            desired: decode_refs(&r.2)?,
            state: r.3,
            committed_seq: r.4.map(|v| decode_u64(&v)).transpose()?,
            committed_heads: r.5.map(|v| decode_refs(&v)).transpose()?,
        })
    })
    .transpose()
}
fn validate_operation(
    instance: [u8; 32],
    operation: [u8; 16],
    op: &Operation,
) -> Result<(), StoreError> {
    if !valid_id(&op.descriptor_id) || !matches!(op.state, 0 | 1) || op.target_key != op.desired.key
    {
        return Err(StoreError::Corrupt);
    }
    let mut keys = BTreeSet::new();
    for (index, head) in op.expected.iter().enumerate() {
        let service = [
            JOURNAL_NS,
            "chat.nexus.rust-auth.vault.v1",
            "chat.nexus.rust-pending-auth.v1",
            CATALOG_NS,
        ][index];
        if head.service != service {
            return Err(StoreError::Corrupt);
        }
        if !keys.insert(head.key.clone()) || !valid_id(&head.key) {
            return Err(StoreError::Corrupt);
        }
        validate_stored_head(instance, head)?;
    }
    validate_stored_head(instance, &op.desired)?;
    let old = op
        .expected
        .iter()
        .find(|h| h.key == op.desired.key)
        .ok_or(StoreError::Corrupt)?;
    if old.service != op.desired.service
        || old.selector != op.desired.selector
        || old.revision.checked_add(1) != Some(op.desired.revision)
    {
        return Err(StoreError::Corrupt);
    }
    let reference = op.desired.object.as_ref().ok_or(StoreError::Corrupt)?;
    let expected = format!(
        "authobj-v1:{}",
        digest(&tuple_bytes(&[
            b"nexus-auth-object-v1",
            &instance,
            REST_BASE_URL.as_bytes(),
            CONTRACT_ID.as_bytes(),
            op.desired.key.as_bytes(),
            &operation,
            op.descriptor_id.as_bytes(),
            reference.payload_hash.as_bytes()
        ]))
    );
    if reference.selector != expected {
        return Err(StoreError::Corrupt);
    }
    match (op.state, op.committed_seq, &op.committed_heads) {
        (0, None, None) => {}
        (1, Some(_), Some(heads)) => {
            let mut expected = op.expected.clone();
            let i = expected
                .iter()
                .position(|h| h.key == op.desired.key)
                .ok_or(StoreError::Corrupt)?;
            expected[i] = op.desired.clone();
            if &expected != heads {
                return Err(StoreError::Corrupt);
            }
        }
        _ => return Err(StoreError::Corrupt),
    }
    Ok(())
}
fn validate_stored_head(instance: [u8; 32], head: &Head) -> Result<(), StoreError> {
    if head.key
        != digest(&tuple_bytes(&[
            b"nexus-auth-head-key-v1",
            head.service.as_bytes(),
            head.selector.as_bytes(),
        ]))
    {
        return Err(StoreError::Corrupt);
    }
    if let Some(object) = &head.object {
        if !object.selector.starts_with("authobj-v1:")
            || !valid_id(&object.selector[11..])
            || !valid_id(&object.payload_hash)
            || object.payload_length == 0
            || object.payload_length > MAX_BYTES as u64
        {
            return Err(StoreError::Corrupt);
        }
    } else if head.revision != 0 {
        return Err(StoreError::Corrupt);
    }
    let mut unsigned = head.clone();
    unsigned.identity.clear();
    if head.identity
        != digest(&tuple_bytes(&[
            b"nexus-auth-head-v1",
            &instance,
            &encode_refs(&unsigned)?,
        ]))
    {
        return Err(StoreError::Corrupt);
    }
    Ok(())
}
// The existing executor accepts parent aliases supplied by the OS, including /var
// on Apple platforms. The session opens a canonical path under an exclusive lease.
fn executor_open_flags() -> OpenFlags {
    OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX
}
fn open_connection(path: &Path, flags: OpenFlags) -> Result<Connection, StoreError> {
    let metadata = fs::symlink_metadata(path).map_err(|_| StoreError::Unavailable)?;
    if !metadata.is_file() || metadata.file_type().is_symlink() {
        return Err(StoreError::InvalidInput);
    }
    #[cfg(unix)]
    if metadata.nlink() != 1 || metadata.mode() & 0o077 != 0 {
        return Err(StoreError::InvalidInput);
    }
    let connection = Connection::open_with_flags(path, flags)?;
    connection.busy_timeout(std::time::Duration::ZERO)?;
    Ok(connection)
}
fn configure_connection(connection: &Connection) -> Result<(), StoreError> {
    connection.execute_batch("PRAGMA journal_mode=DELETE; PRAGMA synchronous=EXTRA; PRAGMA foreign_keys=ON; PRAGMA trusted_schema=OFF; PRAGMA fullfsync=ON;")?;
    let journal: String = connection.pragma_query_value(None, "journal_mode", |r| r.get(0))?;
    let sync: i64 = connection.pragma_query_value(None, "synchronous", |r| r.get(0))?;
    let fk: i64 = connection.pragma_query_value(None, "foreign_keys", |r| r.get(0))?;
    let trusted: i64 = connection.pragma_query_value(None, "trusted_schema", |r| r.get(0))?;
    let full: i64 = connection.pragma_query_value(None, "fullfsync", |r| r.get(0))?;
    if journal != "delete" || sync != 3 || fk != 1 || trusted != 0 || full != 1 {
        return Err(StoreError::StorageFailure);
    }
    Ok(())
}
fn four_scopes(scope: &Scope) -> [Scope; 4] {
    std::array::from_fn(|index| {
        scope.with_store(match index {
            0 => Store::Journal,
            1 => Store::Account,
            2 => Store::Pending,
            _ => Store::Catalog,
        })
    })
}
fn four_keys(scope: &Scope) -> [String; 4] {
    four_scopes(scope).map(|s| head_key(&s))
}
fn head_key(scope: &Scope) -> String {
    digest(&tuple_bytes(&[
        b"nexus-auth-head-key-v1",
        scope.service().as_bytes(),
        scope.storage_key().as_bytes(),
    ]))
}
fn store_index(store: Store) -> usize {
    match store {
        Store::Journal => 0,
        Store::Account => 1,
        Store::Pending => 2,
        Store::Catalog => 3,
    }
}
fn make_head(
    instance: [u8; 32],
    scope: &Scope,
    revision: u64,
    object: Option<ObjectRef>,
) -> Result<Head, StoreError> {
    make_logical_head(
        instance,
        scope.service(),
        scope.storage_key(),
        revision,
        object,
    )
}
fn make_logical_head(
    instance: [u8; 32],
    service: &str,
    selector: String,
    revision: u64,
    object: Option<ObjectRef>,
) -> Result<Head, StoreError> {
    let mut head = Head {
        key: logical_head_key(service, &selector),
        service: service.into(),
        selector,
        revision,
        object,
        identity: String::new(),
    };
    head.identity = digest(&tuple_bytes(&[
        b"nexus-auth-head-v1",
        &instance,
        &encode_refs(&head)?,
    ]));
    Ok(head)
}
fn read_head(
    connection: &Connection,
    instance: [u8; 32],
    scope: &Scope,
) -> Result<Head, StoreError> {
    let row: Option<HeadRow> = connection
        .query_row(
            "SELECT service,selector,revision,object_ref,identity FROM heads WHERE scope_key=?1",
            params![head_key(scope)],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
        )
        .optional()?;
    let (service, selector, revision, object, identity) = row.ok_or(StoreError::UnknownScope)?;
    if service != scope.service() || selector != scope.storage_key() {
        return Err(StoreError::Corrupt);
    }
    let head = make_head(
        instance,
        scope,
        decode_u64(&revision)?,
        object.map(|v| decode_refs(&v)).transpose()?,
    )?;
    if head.identity != identity || (head.object.is_none() && head.revision != 0) {
        return Err(StoreError::Corrupt);
    }
    validate_stored_head(instance, &head)?;
    Ok(head)
}
fn read_heads(
    tx: &Transaction<'_>,
    instance: [u8; 32],
    scope: &Scope,
) -> Result<Heads, StoreError> {
    let scopes = four_scopes(scope);
    Ok([
        read_head(tx, instance, &scopes[0])?,
        read_head(tx, instance, &scopes[1])?,
        read_head(tx, instance, &scopes[2])?,
        read_head(tx, instance, &scopes[3])?,
    ])
}
fn read_heads_from_stored(
    connection: &Connection,
    instance: [u8; 32],
    expected: &Heads,
) -> Result<Heads, StoreError> {
    let mut result = Vec::new();
    for old in expected {
        let row: HeadRow = connection.query_row(
            "SELECT service,selector,revision,object_ref,identity FROM heads WHERE scope_key=?1",
            params![old.key],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
        )?;
        if row.0 != old.service || row.1 != old.selector {
            return Err(StoreError::Corrupt);
        }
        let mut h = Head {
            key: old.key.clone(),
            service: row.0,
            selector: row.1,
            revision: decode_u64(&row.2)?,
            object: row.3.map(|v| decode_refs(&v)).transpose()?,
            identity: String::new(),
        };
        h.identity = digest(&tuple_bytes(&[
            b"nexus-auth-head-v1",
            &instance,
            &encode_refs(&h)?,
        ]));
        if h.identity != row.4 {
            return Err(StoreError::Corrupt);
        }
        validate_stored_head(instance, &h)?;
        result.push(h);
    }
    result.try_into().map_err(|_| StoreError::Corrupt)
}
fn object_ref(
    instance: [u8; 32],
    operation: [u8; 16],
    scope: &Scope,
    descriptor: &str,
    payload: &[u8],
) -> ObjectRef {
    object_ref_for_head(instance, operation, &head_key(scope), descriptor, payload)
}
fn object_ref_for_head(
    instance: [u8; 32],
    operation: [u8; 16],
    head_key: &str,
    descriptor: &str,
    payload: &[u8],
) -> ObjectRef {
    let payload_hash = digest(payload);
    let selector = format!(
        "authobj-v1:{}",
        digest(&tuple_bytes(&[
            b"nexus-auth-object-v1",
            &instance,
            REST_BASE_URL.as_bytes(),
            CONTRACT_ID.as_bytes(),
            head_key.as_bytes(),
            &operation,
            descriptor.as_bytes(),
            payload_hash.as_bytes()
        ]))
    );
    ObjectRef {
        selector,
        payload_hash,
        payload_length: payload.len() as u64,
    }
}
fn verify_object(reference: &ObjectRef, bytes: &[u8]) -> Result<(), StoreError> {
    if bytes.is_empty()
        || bytes.len() > MAX_BYTES
        || bytes.len() as u64 != reference.payload_length
        || digest(bytes) != reference.payload_hash
    {
        return Err(StoreError::Corrupt);
    }
    Ok(())
}
fn tuple_bytes(values: &[&[u8]]) -> Vec<u8> {
    let mut bytes = Vec::new();
    for value in values {
        bytes.extend_from_slice(&(value.len() as u64).to_be_bytes());
        bytes.extend_from_slice(value);
    }
    bytes
}
fn decode_u64(bytes: &[u8]) -> Result<u64, StoreError> {
    Ok(u64::from_be_bytes(
        bytes.try_into().map_err(|_| StoreError::Corrupt)?,
    ))
}
fn encode_refs<T: Serialize>(value: &T) -> Result<Vec<u8>, StoreError> {
    serde_json::to_vec(value).map_err(|_| StoreError::Corrupt)
}
fn decode_refs<T: DeserializeOwned + Serialize>(bytes: &[u8]) -> Result<T, StoreError> {
    if bytes.len() > 64 * 1024 {
        return Err(StoreError::Corrupt);
    }
    let value: T = serde_json::from_slice(bytes).map_err(|_| StoreError::Corrupt)?;
    if encode_refs(&value)? != bytes {
        return Err(StoreError::Corrupt);
    }
    Ok(value)
}

#[cfg(test)]
mod tests;

fn digest(bytes: &[u8]) -> String {
    Sha256::digest(bytes)
        .iter()
        .map(|v| format!("{v:02x}"))
        .collect()
}
fn valid_id(value: &str) -> bool {
    value.len() == 64
        && value
            .bytes()
            .all(|v| v.is_ascii_digit() || (b'a'..=b'f').contains(&v))
}

fn validate_database(connection: &Connection, instance: [u8; 32]) -> Result<(), StoreError> {
    let mut statement =
        connection.prepare("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY name")?;
    let actual = statement
        .query_map([], |r| r.get::<_, String>(0))?
        .collect::<Result<Vec<_>, _>>()?;
    let mut expected = SCHEMA_SQL
        .split(';')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .collect::<Vec<_>>();
    expected.sort_by_key(|s| s.split_whitespace().nth(2).unwrap_or("").to_owned());
    if actual != expected {
        return Err(StoreError::Corrupt);
    }
    let application: i64 = connection.pragma_query_value(None, "application_id", |r| r.get(0))?;
    let version: i64 = connection.pragma_query_value(None, "user_version", |r| r.get(0))?;
    if application != APPLICATION_ID || version != SCHEMA_VERSION {
        return Err(StoreError::Corrupt);
    }
    let row: (i64, Vec<u8>, String, String, Vec<u8>) = connection.query_row(
        "SELECT schema_version,instance,server,contract,commit_seq FROM meta WHERE singleton=1",
        [],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
    )?;
    if row.0 != SCHEMA_VERSION
        || row.1 != instance
        || row.2 != REST_BASE_URL
        || row.3 != CONTRACT_ID
    {
        return Err(StoreError::WrongStore);
    }
    decode_u64(&row.4)?;
    Ok(())
}

fn logical_head_key(service: &str, selector: &str) -> String {
    digest(&tuple_bytes(&[
        b"nexus-auth-head-key-v1",
        service.as_bytes(),
        selector.as_bytes(),
    ]))
}
fn publication_transaction(connection: &mut Connection) -> Result<Transaction<'_>, StoreError> {
    // Two rollback-journal writers can both briefly hold a shared lock while
    // acquiring EXCLUSIVE. Allow SQLite to wait only at BEGIN, before any work.
    connection.busy_timeout(std::time::Duration::from_millis(100))?;
    let transaction = Transaction::new_unchecked(connection, TransactionBehavior::Exclusive);
    connection.busy_timeout(std::time::Duration::ZERO)?;
    Ok(transaction?)
}

fn commit_write(tx: Transaction<'_>, lose_reply: bool) -> Result<(), StoreError> {
    tx.commit().map_err(|_| StoreError::CommitOutcomeUnknown)?;
    if lose_reply {
        return Err(StoreError::CommitOutcomeUnknown);
    }
    Ok(())
}
mod preauth;
pub use preauth::{
    AdmissionPublication, AdmissionReceipt, OperationState, PendingReads, PendingSnapshot,
};

#[cfg(test)]
#[derive(Clone, Copy, PartialEq, Eq)]
enum CheckpointKind {
    Initialize,
    AdoptionPrepare,
    AdoptionPublish,
    CatalogPrepare,
    CatalogPublish,
    PendingPrepare,
    PendingPublish,
}
#[cfg(test)]
#[derive(Clone, Copy, PartialEq, Eq)]
enum CommitPhase {
    Before,
    After,
}
#[cfg(test)]
#[derive(Clone, Copy)]
struct CommitCheckpoint {
    kind: CheckpointKind,
    phase: CommitPhase,
    operation: Option<[u8; 16]>,
}
#[cfg(test)]
fn probe_checkpoint(
    probe: Option<fn(CommitCheckpoint)>,
    kind: CheckpointKind,
    phase: CommitPhase,
    operation: Option<[u8; 16]>,
) {
    if let Some(probe) = probe {
        probe(CommitCheckpoint {
            kind,
            phase,
            operation,
        });
    }
}
