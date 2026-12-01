//! Durable, account-scoped storage for the independent text-message slice.
//!
//! Opening requires exclusive ownership of the database file for the lifetime
//! of this handle. Recovery never takes ownership away from a live handle.
//! An acknowledgement means server acceptance, not recipient delivery/read.
//! See `nexus-migration/STORAGE_CONTRACT.md` for the adapter and filesystem contract.

use crate::outbox::{
    AccountId, ClientMessageId, ConversationId, EnqueueResult, Failure, ServerMessageId, State,
    TextContent,
};
use fs2::FileExt;
use rusqlite::{
    Connection, OpenFlags, OptionalExtension, Transaction, TransactionBehavior, params,
};
use std::fmt;
use std::fs::{File, OpenOptions};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

pub const SCHEMA_VERSION: u32 = 1;
pub const APPLICATION_ID: i32 = 0x4e585332; // NXS2, not an upstream database.
pub use crate::limits::MAX_SNAPSHOT_BYTES;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
pub mod auth_custody;
pub mod auth_heads;
pub mod auth_path;
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
pub mod auth_session;
pub mod document;
pub mod feed_forward_journal;
pub mod feed_post_journal;
pub mod live_commands;
pub mod messaging;
pub mod messaging_drafts;
pub mod native_history;
pub mod native_journal;
pub mod native_outbox;

fn snapshot_limit(namespace: &str) -> usize {
    // The document itself remains bounded to 64 MiB. Its versioned envelope
    // also carries import receipts and per-draft revision metadata.
    if namespace == "nexus.feed.document" {
        MAX_SNAPSHOT_BYTES * 2
    } else {
        MAX_SNAPSHOT_BYTES
    }
}

#[derive(Debug)]
pub enum Error {
    Io(std::io::Error),
    Sqlite(rusqlite::Error),
    Busy,
    InvalidPath,
    ForeignDatabase,
    InvalidDatabase,
    UnverifiedJournalIdentity,
    UnsupportedJournalMode,
    NewerSchema { found: u32, supported: u32 },
    InvalidIdentifier,
    InvalidSnapshotVersion,
    NewerSnapshotSchema { found: u32, supported: u32 },
    SnapshotConflict,
    SnapshotSchemaDowngrade,
    SnapshotTooLarge,
    IdempotencyConflict,
    NotFound,
    WrongInstance,
    StaleToken,
    InvalidTransition,
    ConflictingAcknowledgement,
    CounterExhausted,
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Io(error) => write!(f, "storage I/O error: {error}"),
            Self::Sqlite(error) => write!(f, "SQLite error: {error}"),
            other => write!(f, "storage error: {other:?}"),
        }
    }
}

impl std::error::Error for Error {}

impl From<std::io::Error> for Error {
    fn from(value: std::io::Error) -> Self {
        Self::Io(value)
    }
}

impl From<rusqlite::Error> for Error {
    fn from(value: rusqlite::Error) -> Self {
        Self::Sqlite(value)
    }
}

pub type Result<T> = std::result::Result<T, Error>;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StoredMessage {
    pub account: AccountId,
    pub conversation: ConversationId,
    pub client_id: ClientMessageId,
    pub content: TextContent,
    pub state: State,
    pub attempt_count: u64,
}

/// Private fields fence callbacks to one handle and one durable send attempt.
/// Cloning a token permits repeated acknowledgement, not another send.
#[derive(Clone, Debug)]
pub struct Claim {
    instance: Arc<()>,
    account: AccountId,
    id: ClientMessageId,
    attempt: i64,
}

impl Claim {
    pub fn account(&self) -> &AccountId {
        &self.account
    }

    pub fn client_id(&self) -> &ClientMessageId {
        &self.id
    }
}

/// A fresh query token is required after recovery. An old send callback cannot
/// be used as an authoritative resolution in the new process/handle.
#[derive(Clone, Debug)]
pub struct Reconciliation {
    instance: Arc<()>,
    account: AccountId,
    id: ClientMessageId,
    revision: i64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Resolution {
    Accepted(ServerMessageId),
    /// Requires an authoritative answer for the stable account/client ID,
    /// not an eventually consistent "not found" or a timeout.
    DefinitelyNotAccepted,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SnapshotVersion {
    pub schema: u32,
    pub revision: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Snapshot {
    pub version: SnapshotVersion,
    pub bytes: Vec<u8>,
}

// Keep each DDL statement separate: validation refuses altered schemas,
// unexpected triggers/views, and foreign tables before any recovery write.
const MESSAGES: &str = "CREATE TABLE messages (
    account TEXT NOT NULL,
    client_id TEXT NOT NULL,
    conversation TEXT NOT NULL,
    content TEXT NOT NULL,
    PRIMARY KEY (account, client_id)
) STRICT";
const OUTBOX: &str = "CREATE TABLE outbox (
    account TEXT NOT NULL,
    client_id TEXT NOT NULL,
    state INTEGER NOT NULL CHECK (state BETWEEN 0 AND 5),
    attempt INTEGER NOT NULL CHECK (attempt >= 0),
    revision INTEGER NOT NULL CHECK (revision > 0),
    server_id TEXT,
    PRIMARY KEY (account, client_id),
    FOREIGN KEY (account, client_id) REFERENCES messages(account, client_id),
    CHECK ((state = 4 AND server_id IS NOT NULL) OR (state != 4 AND server_id IS NULL)),
    CHECK (state IN (0, 5) OR attempt > 0)
) STRICT";
const SNAPSHOTS: &str = "CREATE TABLE snapshots (
    account TEXT NOT NULL,
    namespace TEXT NOT NULL,
    schema_version INTEGER NOT NULL CHECK (schema_version BETWEEN 1 AND 4294967295),
    revision INTEGER NOT NULL CHECK (revision > 0),
    payload BLOB NOT NULL,
    PRIMARY KEY (account, namespace)
) STRICT";
const TABLES: [(&str, &str); 3] = [
    ("messages", MESSAGES),
    ("outbox", OUTBOX),
    ("snapshots", SNAPSHOTS),
];
const SELECT_MESSAGE: &str = "SELECT m.account, m.conversation, m.client_id, m.content,
    o.state, o.attempt, o.revision, o.server_id
    FROM messages m JOIN outbox o USING (account, client_id)";

/// Owns a cooperative lock, rather than merely one descriptor referring to it.
/// Close alone can leave flock alive in an unrelated fork/exec child. Explicit
/// unlock ends the origin process's ownership even while such an FD survives.
/// An inherited Rust repository is not a supported child-process handle: a child
/// must exec or reopen independently. Its destructor must not unlock the parent.
struct OwnershipLock {
    file: File,
    origin_process: u32,
}
impl OwnershipLock {
    #[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
    fn acquire_shared(file: File) -> std::io::Result<Self> {
        FileExt::try_lock_shared(&file)?;
        Ok(Self {
            file,
            origin_process: std::process::id(),
        })
    }
    fn acquire(file: File) -> std::io::Result<Self> {
        file.try_lock_exclusive()?;
        Ok(Self {
            file,
            origin_process: std::process::id(),
        })
    }
    fn file(&self) -> &File {
        &self.file
    }
}
impl Drop for OwnershipLock {
    fn drop(&mut self) {
        if self.origin_process == std::process::id() {
            // A failed unlock remains conservative: File still closes, and a
            // surviving duplicate may keep the lock busy until it closes too.
            let _ = FileExt::unlock(&self.file);
        }
    }
}

pub struct SqliteStore {
    // Drop SQLite and its pinned DB descriptor before releasing ownership.
    connection: Connection,
    _database: File,
    _lock: OwnershipLock,
    instance: Arc<()>,
}

impl SqliteStore {
    /// Opens an explicitly supplied regular file, or initializes an empty file.
    /// Does not create parents, follow a final symlink, reset a foreign database,
    /// downgrade schemas, or open any application database implicitly.
    pub fn open(path: impl AsRef<Path>) -> Result<Self> {
        let path = path.as_ref();
        if path.as_os_str().is_empty() || path == Path::new(":memory:") {
            return Err(Error::InvalidPath);
        }
        if let Ok(metadata) = std::fs::symlink_metadata(path) {
            if metadata.file_type().is_symlink() || !metadata.is_file() {
                return Err(Error::InvalidPath);
            }
        }
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(path)?;
        let metadata = file.metadata()?;
        if !metadata.is_file() {
            return Err(Error::InvalidPath);
        }
        #[cfg(unix)]
        {
            use std::os::unix::fs::MetadataExt;
            // A second hard-link name could point SQLite at different journals.
            if metadata.nlink() != 1 {
                return Err(Error::InvalidPath);
            }
        }
        // flock on the database itself conflicts with SQLite's fcntl locks on
        // macOS. A permanent canonical sibling owns the handle; SQLite keeps
        // its normal locking/journaling implementation on the actual DB.
        let canonical = std::fs::canonicalize(path)?;
        let mut lock_name = canonical
            .file_name()
            .ok_or(Error::InvalidPath)?
            .to_os_string();
        lock_name.push(".nexus-owner.lock");
        let lock_path = canonical.with_file_name(lock_name);
        if let Ok(metadata) = std::fs::symlink_metadata(&lock_path) {
            if metadata.file_type().is_symlink() || !metadata.is_file() {
                return Err(Error::InvalidPath);
            }
        }
        let lock = OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(&lock_path)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::MetadataExt;
            if lock.metadata()?.nlink() != 1 {
                return Err(Error::InvalidPath);
            }
        }
        let lock = match OwnershipLock::acquire(lock) {
            Ok(lock) => lock,
            Err(error) if error.kind() == std::io::ErrorKind::WouldBlock => {
                return Err(Error::Busy);
            }
            Err(error) => return Err(Error::Io(error)),
        };
        verify_file_identity(&canonical, &file)?;
        verify_file_identity(&lock_path, lock.file())?;
        preflight_sidecars(&canonical, &file)?;
        // Ancestor aliases share both the ownership file and SQLite journals.
        let mut connection = Connection::open_with_flags(
            &canonical,
            OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )?;
        verify_file_identity(&canonical, &file)?;
        connection.busy_timeout(Duration::ZERO)?;
        connection.execute_batch("PRAGMA foreign_keys = ON; PRAGMA trusted_schema = OFF;")?;

        // Check identity/version before DDL, journal changes, or recovery.
        let app_id: i32 = connection.query_row("PRAGMA application_id", [], |r| r.get(0))?;
        let version: i64 = connection.query_row("PRAGMA user_version", [], |r| r.get(0))?;
        if version < 0 || version > i64::from(u32::MAX) {
            return Err(Error::InvalidDatabase);
        }
        if app_id != 0 && app_id != APPLICATION_ID {
            return Err(Error::ForeignDatabase);
        }
        if version > i64::from(SCHEMA_VERSION) {
            return Err(Error::NewerSchema {
                found: version as u32,
                supported: SCHEMA_VERSION,
            });
        }
        let objects: i64 = connection.query_row(
            "SELECT count(*) FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*'",
            [],
            |r| r.get(0),
        )?;
        let fresh = app_id == 0 && version == 0 && objects == 0;
        if !fresh && (app_id != APPLICATION_ID || version != i64::from(SCHEMA_VERSION)) {
            return Err(Error::ForeignDatabase);
        }
        if !fresh {
            validate(&connection)?;
        }
        // DELETE journal + FULL is intentional: one writer, no sidecar WAL
        // checkpoint/replacement contract. Journal mode changes only a validated
        // own database or an empty file.
        let journal: String =
            connection.query_row("PRAGMA journal_mode = DELETE", [], |r| r.get(0))?;
        if !journal.eq_ignore_ascii_case("delete") {
            return Err(Error::InvalidDatabase);
        }
        connection.execute_batch("PRAGMA synchronous = FULL;")?;
        let transaction = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
        if fresh {
            for (_, ddl) in TABLES {
                transaction.execute_batch(ddl)?;
            }
            transaction.pragma_update(None, "application_id", APPLICATION_ID)?;
            transaction.pragma_update(None, "user_version", SCHEMA_VERSION)?;
        } else {
            let exhausted: bool = transaction.query_row(
                "SELECT EXISTS(SELECT 1 FROM outbox WHERE state = 1 AND revision = ?1)",
                [i64::MAX],
                |r| r.get(0),
            )?;
            if exhausted {
                return Err(Error::CounterExhausted);
            }
            transaction.execute(
                "UPDATE outbox SET state = 3, revision = revision + 1 WHERE state = 1",
                [],
            )?;
        }
        transaction.commit()?;
        Ok(Self {
            connection,
            _database: file,
            _lock: lock,
            instance: Arc::new(()),
        })
    }

    /// Message body and outbox reservation are committed in the same transaction.
    /// Terminal IDs remain reserved and are never silently recycled.
    pub fn enqueue(
        &mut self,
        account: AccountId,
        conversation: ConversationId,
        id: ClientMessageId,
        content: TextContent,
    ) -> Result<EnqueueResult> {
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        if let Some(existing) = read_message(&tx, &account, &id)? {
            return if existing.message.conversation == conversation
                && existing.message.content == content
            {
                Ok(EnqueueResult::AlreadyPresent)
            } else {
                Err(Error::IdempotencyConflict)
            };
        }
        tx.execute(
            "INSERT INTO messages(account, client_id, conversation, content) VALUES (?1, ?2, ?3, ?4)",
            params![account.as_str(), id.as_str(), conversation.as_str(), content.as_str()],
        )?;
        tx.execute(
            "INSERT INTO outbox(account, client_id, state, attempt, revision)
             VALUES (?1, ?2, 0, 0, 1)",
            params![account.as_str(), id.as_str()],
        )?;
        tx.commit()?;
        Ok(EnqueueResult::Added)
    }

    pub fn get(&self, account: &AccountId, id: &ClientMessageId) -> Result<Option<StoredMessage>> {
        Ok(read_message(&self.connection, account, id)?.map(|record| record.message))
    }

    /// Bounded local queue inspection, ordered by initial message insertion.
    /// Accepted/cancelled reservations are retained but excluded.
    pub fn pending(&self, account: &AccountId, limit: u32) -> Result<Vec<StoredMessage>> {
        let sql = format!(
            "{SELECT_MESSAGE} WHERE m.account = ?1 AND o.state IN (0,1,2,3)
             ORDER BY m.rowid LIMIT ?2"
        );
        let mut statement = self.connection.prepare(&sql)?;
        let records = statement.query_map(params![account.as_str(), limit], Raw::read)?;
        records
            .map(|r| convert(r?).map(|record| record.message))
            .collect()
    }

    pub fn claim(&mut self, account: &AccountId, id: &ClientMessageId) -> Result<Claim> {
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let claim = claim_record(&tx, &self.instance, account, id)?;
        tx.commit()?;
        Ok(claim)
    }

    pub fn claim_next(&mut self, account: &AccountId) -> Result<Option<Claim>> {
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let id: Option<String> = tx
            .query_row(
                "SELECT m.client_id FROM messages m JOIN outbox o USING (account, client_id)
                 WHERE m.account = ?1 AND o.state = 0 ORDER BY m.rowid LIMIT 1",
                [account.as_str()],
                |r| r.get(0),
            )
            .optional()?;
        let Some(id) = id else {
            return Ok(None);
        };
        let id = ClientMessageId::new(id).map_err(|_| Error::InvalidDatabase)?;
        let claim = claim_record(&tx, &self.instance, account, &id)?;
        tx.commit()?;
        Ok(Some(claim))
    }

    pub fn acknowledge(&mut self, claim: &Claim, server_id: ServerMessageId) -> Result<()> {
        check_instance(&self.instance, &claim.instance)?;
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let record = checked_claim(&tx, claim)?;
        match record.message.state {
            State::Sending | State::AwaitingReconciliation => {
                update_state(&tx, &record, 4, Some(server_id.as_str()))?;
            }
            State::Accepted {
                server_id: previous,
            } if previous == server_id => return Ok(()),
            State::Accepted { .. } => return Err(Error::ConflictingAcknowledgement),
            _ => return Err(Error::InvalidTransition),
        }
        tx.commit()?;
        Ok(())
    }

    pub fn fail(&mut self, claim: &Claim, failure: Failure) -> Result<()> {
        check_instance(&self.instance, &claim.instance)?;
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let record = checked_claim(&tx, claim)?;
        if record.message.state != State::Sending {
            return Err(Error::InvalidTransition);
        }
        let state = match failure {
            Failure::DefinitelyNotAccepted => 2,
            Failure::OutcomeUnknown => 3,
        };
        update_state(&tx, &record, state, None)?;
        tx.commit()?;
        Ok(())
    }

    pub fn retry(&mut self, account: &AccountId, id: &ClientMessageId) -> Result<()> {
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let record = read_message(&tx, account, id)?.ok_or(Error::NotFound)?;
        if record.message.state != State::Retryable {
            return Err(Error::InvalidTransition);
        }
        update_state(&tx, &record, 0, None)?;
        tx.commit()?;
        Ok(())
    }

    pub fn cancel(&mut self, account: &AccountId, id: &ClientMessageId) -> Result<()> {
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let record = read_message(&tx, account, id)?.ok_or(Error::NotFound)?;
        match record.message.state {
            State::Queued | State::Retryable => update_state(&tx, &record, 5, None)?,
            State::Cancelled => return Ok(()),
            _ => return Err(Error::InvalidTransition),
        }
        tx.commit()?;
        Ok(())
    }

    pub fn reconciliation(
        &self,
        account: &AccountId,
        id: &ClientMessageId,
    ) -> Result<Reconciliation> {
        let record = read_message(&self.connection, account, id)?.ok_or(Error::NotFound)?;
        if record.message.state != State::AwaitingReconciliation {
            return Err(Error::InvalidTransition);
        }
        Ok(Reconciliation {
            instance: self.instance.clone(),
            account: account.clone(),
            id: id.clone(),
            revision: record.revision,
        })
    }

    pub fn resolve(&mut self, token: &Reconciliation, resolution: Resolution) -> Result<()> {
        check_instance(&self.instance, &token.instance)?;
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let record = read_message(&tx, &token.account, &token.id)?.ok_or(Error::NotFound)?;
        if record.revision != token.revision {
            return Err(Error::StaleToken);
        }
        if record.message.state != State::AwaitingReconciliation {
            return Err(Error::InvalidTransition);
        }
        match resolution {
            Resolution::Accepted(server_id) => {
                update_state(&tx, &record, 4, Some(server_id.as_str()))?;
            }
            Resolution::DefinitelyNotAccepted => update_state(&tx, &record, 2, None)?,
        }
        tx.commit()?;
        Ok(())
    }

    /// Returns opaque bytes only when the caller supports their stored schema.
    /// No automatic decode, schema downgrade, migration, or rewriting occurs.
    pub fn snapshot(
        &self,
        account: &AccountId,
        namespace: &str,
        max_schema: u32,
    ) -> Result<Option<Snapshot>> {
        valid_namespace(namespace)?;
        if max_schema == 0 {
            return Err(Error::InvalidSnapshotVersion);
        }
        let snapshot = read_snapshot(&self.connection, account, namespace)?;
        if let Some(snapshot) = &snapshot {
            if snapshot.version.schema > max_schema {
                return Err(Error::NewerSnapshotSchema {
                    found: snapshot.version.schema,
                    supported: max_schema,
                });
            }
        }
        Ok(snapshot)
    }

    /// `None` means insert-if-absent, never unconditional overwrite.
    /// The expected schema AND revision must match. Revisions never reset, even
    /// across a schema upgrade. No deletion API permits ABA by recreating a key.
    pub fn compare_and_swap_snapshot(
        &mut self,
        account: &AccountId,
        namespace: &str,
        expected: Option<SnapshotVersion>,
        schema: u32,
        bytes: &[u8],
    ) -> Result<SnapshotVersion> {
        valid_namespace(namespace)?;
        if bytes.len() > snapshot_limit(namespace) {
            return Err(Error::SnapshotTooLarge);
        }
        if schema == 0
            || expected
                .is_some_and(|v| v.schema == 0 || v.revision == 0 || v.revision > i64::MAX as u64)
        {
            return Err(Error::InvalidSnapshotVersion);
        }
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let current = read_snapshot(&tx, account, namespace)?;
        if current.as_ref().map(|s| s.version) != expected {
            return Err(Error::SnapshotConflict);
        }
        if current.as_ref().is_some_and(|s| schema < s.version.schema) {
            return Err(Error::SnapshotSchemaDowngrade);
        }
        let revision = match current {
            Some(snapshot) => increment(snapshot.version.revision as i64)?,
            None => 1,
        };
        tx.execute(
            "INSERT INTO snapshots(account, namespace, schema_version, revision, payload)
             VALUES (?1, ?2, ?3, ?4, ?5)
             ON CONFLICT(account, namespace) DO UPDATE SET
               schema_version = excluded.schema_version, revision = excluded.revision,
               payload = excluded.payload",
            params![account.as_str(), namespace, schema, revision, bytes],
        )?;
        tx.commit()?;
        Ok(SnapshotVersion {
            schema,
            revision: revision as u64,
        })
    }
}

struct Raw {
    account: String,
    conversation: String,
    id: String,
    content: String,
    state: i64,
    attempt: i64,
    revision: i64,
    server_id: Option<String>,
}

impl Raw {
    fn read(row: &rusqlite::Row<'_>) -> rusqlite::Result<Self> {
        Ok(Self {
            account: row.get(0)?,
            conversation: row.get(1)?,
            id: row.get(2)?,
            content: row.get(3)?,
            state: row.get(4)?,
            attempt: row.get(5)?,
            revision: row.get(6)?,
            server_id: row.get(7)?,
        })
    }
}

struct Record {
    message: StoredMessage,
    revision: i64,
}

fn convert(raw: Raw) -> Result<Record> {
    if raw.attempt < 0 || raw.revision < 1 {
        return Err(Error::InvalidDatabase);
    }
    if !matches!(raw.state, 0 | 5) && raw.attempt == 0 {
        return Err(Error::InvalidDatabase);
    }
    let state = match (raw.state, raw.server_id) {
        (0, None) => State::Queued,
        (1, None) => State::Sending,
        (2, None) => State::Retryable,
        (3, None) => State::AwaitingReconciliation,
        (4, Some(id)) => State::Accepted {
            server_id: ServerMessageId::new(id).map_err(|_| Error::InvalidDatabase)?,
        },
        (5, None) => State::Cancelled,
        _ => return Err(Error::InvalidDatabase),
    };
    Ok(Record {
        message: StoredMessage {
            account: AccountId::new(raw.account).map_err(|_| Error::InvalidDatabase)?,
            conversation: ConversationId::new(raw.conversation)
                .map_err(|_| Error::InvalidDatabase)?,
            client_id: ClientMessageId::new(raw.id).map_err(|_| Error::InvalidDatabase)?,
            content: TextContent::new(raw.content).map_err(|_| Error::InvalidDatabase)?,
            state,
            attempt_count: raw.attempt as u64,
        },
        revision: raw.revision,
    })
}

fn read_message(
    connection: &Connection,
    account: &AccountId,
    id: &ClientMessageId,
) -> Result<Option<Record>> {
    let sql = format!("{SELECT_MESSAGE} WHERE m.account = ?1 AND m.client_id = ?2");
    connection
        .query_row(&sql, params![account.as_str(), id.as_str()], Raw::read)
        .optional()?
        .map(convert)
        .transpose()
}

fn increment(value: i64) -> Result<i64> {
    value.checked_add(1).ok_or(Error::CounterExhausted)
}

fn check_instance(current: &Arc<()>, supplied: &Arc<()>) -> Result<()> {
    if !Arc::ptr_eq(current, supplied) {
        return Err(Error::WrongInstance);
    }
    Ok(())
}

fn checked_claim(connection: &Connection, claim: &Claim) -> Result<Record> {
    let record = read_message(connection, &claim.account, &claim.id)?.ok_or(Error::NotFound)?;
    if record.message.attempt_count != claim.attempt as u64 {
        return Err(Error::StaleToken);
    }
    Ok(record)
}

fn update_state(
    tx: &Transaction<'_>,
    record: &Record,
    state: i32,
    server_id: Option<&str>,
) -> Result<()> {
    let revision = increment(record.revision)?;
    let changed = tx.execute(
        "UPDATE outbox SET state = ?1, revision = ?2, server_id = ?3
         WHERE account = ?4 AND client_id = ?5 AND revision = ?6",
        params![
            state,
            revision,
            server_id,
            record.message.account.as_str(),
            record.message.client_id.as_str(),
            record.revision
        ],
    )?;
    if changed != 1 {
        return Err(Error::StaleToken);
    }
    Ok(())
}

fn claim_record(
    tx: &Transaction<'_>,
    instance: &Arc<()>,
    account: &AccountId,
    id: &ClientMessageId,
) -> Result<Claim> {
    let record = read_message(tx, account, id)?.ok_or(Error::NotFound)?;
    if record.message.state != State::Queued {
        return Err(Error::InvalidTransition);
    }
    let attempt = increment(record.message.attempt_count as i64)?;
    let revision = increment(record.revision)?;
    let changed = tx.execute(
        "UPDATE outbox SET state = 1, attempt = ?1, revision = ?2
         WHERE account = ?3 AND client_id = ?4 AND state = 0 AND revision = ?5",
        params![
            attempt,
            revision,
            account.as_str(),
            id.as_str(),
            record.revision
        ],
    )?;
    if changed != 1 {
        return Err(Error::StaleToken);
    }
    Ok(Claim {
        instance: instance.clone(),
        account: account.clone(),
        id: id.clone(),
        attempt,
    })
}

fn valid_namespace(namespace: &str) -> Result<()> {
    AccountId::new(namespace).map_err(|_| Error::InvalidIdentifier)?;
    Ok(())
}

fn sibling(path: &Path, suffix: &str) -> PathBuf {
    let mut value = path.as_os_str().to_os_string();
    value.push(suffix);
    PathBuf::from(value)
}

fn verify_file_identity(path: &Path, file: &File) -> Result<()> {
    let current = std::fs::symlink_metadata(path)?;
    if !current.is_file() || current.file_type().is_symlink() {
        return Err(Error::InvalidPath);
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        let held = file.metadata()?;
        if current.dev() != held.dev() || current.ino() != held.ino() || current.nlink() != 1 {
            return Err(Error::InvalidPath);
        }
    }
    #[cfg(not(unix))]
    let _ = file;
    Ok(())
}

fn sidecar_present(path: &Path) -> Result<bool> {
    match std::fs::symlink_metadata(path) {
        Ok(metadata) => {
            if !metadata.is_file() || metadata.file_type().is_symlink() {
                return Err(Error::InvalidPath);
            }
            #[cfg(unix)]
            {
                use std::os::unix::fs::MetadataExt;
                if metadata.nlink() != 1 {
                    return Err(Error::InvalidPath);
                }
            }
            Ok(true)
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(false),
        Err(error) => Err(Error::Io(error)),
    }
}

fn preflight_sidecars(path: &Path, file: &File) -> Result<()> {
    preflight_sidecars_for(path, file, APPLICATION_ID, SCHEMA_VERSION)
}

fn preflight_sidecars_for(
    path: &Path,
    file: &File,
    application_id: i32,
    schema_version: u32,
) -> Result<()> {
    // This schema never uses WAL. Do not let SQLite attach/checkpoint an
    // unexpected WAL before we have established database identity.
    if sidecar_present(&sibling(path, "-wal"))? || sidecar_present(&sibling(path, "-shm"))? {
        return Err(Error::UnsupportedJournalMode);
    }
    if !sidecar_present(&sibling(path, "-journal"))? {
        return Ok(());
    }
    // SQLite may recover a hot rollback journal during its first read, before
    // SQL PRAGMA checks. Establish supported identity using the pinned fd first.
    // Public file format: https://www.sqlite.org/fileformat.html#the_database_header
    let mut header = [0_u8; 100];
    let mut reader = file;
    reader.read_exact(&mut header).map_err(|error| {
        if error.kind() == std::io::ErrorKind::UnexpectedEof {
            Error::UnverifiedJournalIdentity
        } else {
            Error::Io(error)
        }
    })?;
    if &header[..16] != b"SQLite format 3\0" {
        return Err(Error::InvalidDatabase);
    }
    let page_size = u16::from_be_bytes([header[16], header[17]]);
    if (page_size != 1 && (page_size < 512 || !page_size.is_power_of_two()))
        || header[21..24] != [64, 32, 32]
    {
        return Err(Error::InvalidDatabase);
    }
    if header[18] != 1 || header[19] != 1 {
        return Err(Error::UnsupportedJournalMode);
    }
    let version = u32::from_be_bytes([header[60], header[61], header[62], header[63]]);
    let identity = u32::from_be_bytes([header[68], header[69], header[70], header[71]]);
    if identity == 0 {
        return Err(Error::UnverifiedJournalIdentity);
    }
    if identity != application_id as u32 {
        return Err(Error::ForeignDatabase);
    }
    if version > schema_version {
        return Err(Error::NewerSchema {
            found: version,
            supported: schema_version,
        });
    }
    if version != schema_version {
        return Err(Error::UnverifiedJournalIdentity);
    }
    Ok(())
}

fn read_snapshot(
    connection: &Connection,
    account: &AccountId,
    namespace: &str,
) -> Result<Option<Snapshot>> {
    let size: Option<i64> = connection
        .query_row(
            "SELECT length(payload) FROM snapshots WHERE account = ?1 AND namespace = ?2",
            params![account.as_str(), namespace],
            |row| row.get(0),
        )
        .optional()?;
    if size.is_some_and(|size| size < 0 || size > snapshot_limit(namespace) as i64) {
        return Err(Error::SnapshotTooLarge);
    }
    let raw: Option<(i64, i64, Vec<u8>)> = connection.query_row(
        "SELECT schema_version, revision, payload FROM snapshots WHERE account = ?1 AND namespace = ?2",
        params![account.as_str(), namespace],
        |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
    ).optional()?;
    raw.map(|(schema, revision, bytes)| {
        if !(1..=i64::from(u32::MAX)).contains(&schema) || revision < 1 {
            return Err(Error::InvalidDatabase);
        }
        Ok(Snapshot {
            version: SnapshotVersion {
                schema: schema as u32,
                revision: revision as u64,
            },
            bytes,
        })
    })
    .transpose()
}

fn validate(connection: &Connection) -> Result<()> {
    let mut check = connection.prepare("PRAGMA integrity_check")?;
    let results = check.query_map([], |row| row.get::<_, String>(0))?;
    for result in results {
        if result? != "ok" {
            return Err(Error::InvalidDatabase);
        }
    }
    let mut schema = connection.prepare(
        "SELECT name, type, sql FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*' ORDER BY name",
    )?;
    let objects = schema.query_map([], |row| {
        Ok((
            row.get::<_, String>(0)?,
            row.get::<_, String>(1)?,
            row.get::<_, Option<String>>(2)?,
        ))
    })?;
    let mut count = 0;
    for object in objects {
        let (name, kind, sql) = object?;
        let expected = TABLES.iter().find(|(table, _)| *table == name);
        if kind != "table" || expected.map(|(_, ddl)| *ddl) != sql.as_deref() {
            return Err(Error::InvalidDatabase);
        }
        count += 1;
    }
    if count != TABLES.len() {
        return Err(Error::InvalidDatabase);
    }
    let mut foreign_keys = connection.prepare("PRAGMA foreign_key_check")?;
    if foreign_keys.query([])?.next()?.is_some() {
        return Err(Error::InvalidDatabase);
    }
    let unpaired: bool = connection.query_row(
        "SELECT EXISTS(SELECT 1 FROM messages m LEFT JOIN outbox o USING (account, client_id) WHERE o.client_id IS NULL)",
        [], |row| row.get(0),
    )?;
    if unpaired {
        return Err(Error::InvalidDatabase);
    }
    let mut messages = connection.prepare(SELECT_MESSAGE)?;
    for row in messages.query_map([], Raw::read)? {
        convert(row?)?;
    }
    let mut snapshots = connection.prepare(
        "SELECT account, namespace, schema_version, revision, typeof(payload) FROM snapshots",
    )?;
    for row in snapshots.query_map([], |r| {
        Ok((
            r.get::<_, String>(0)?,
            r.get::<_, String>(1)?,
            r.get::<_, i64>(2)?,
            r.get::<_, i64>(3)?,
            r.get::<_, String>(4)?,
        ))
    })? {
        let (account, namespace, schema, revision, kind) = row?;
        AccountId::new(account).map_err(|_| Error::InvalidDatabase)?;
        valid_namespace(&namespace).map_err(|_| Error::InvalidDatabase)?;
        if !(1..=i64::from(u32::MAX)).contains(&schema) || revision < 1 || kind != "blob" {
            return Err(Error::InvalidDatabase);
        }
    }
    Ok(())
}

#[cfg(test)]
mod ownership_tests {
    use super::*;
    use std::sync::atomic::{AtomicU64, Ordering};

    static NEXT: AtomicU64 = AtomicU64::new(0);
    struct Fixture(PathBuf);
    impl Fixture {
        fn new() -> Self {
            let path = PathBuf::from("/tmp").join(format!(
                "nexus-owner-lifetime-{}-{}",
                std::process::id(),
                NEXT.fetch_add(1, Ordering::Relaxed)
            ));
            std::fs::create_dir(&path).unwrap();
            Self(path)
        }
        fn database(&self) -> PathBuf {
            self.0.join("synthetic.sqlite")
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn dropped_store_unlocks_while_duplicate_descriptor_survives() {
        let fixture = Fixture::new();
        let path = fixture.database();
        let mut store = SqliteStore::open(&path).unwrap();
        let account = AccountId::new("synthetic").unwrap();
        let id = ClientMessageId::new("cancelled").unwrap();
        store
            .enqueue(
                account.clone(),
                ConversationId::new("chat").unwrap(),
                id.clone(),
                TextContent::new("retained payload").unwrap(),
            )
            .unwrap();
        store.cancel(&account, &id).unwrap();
        // dup and fork inherit the same underlying open-file description.
        // Keeping this descriptor alive reproduces the close-only failure
        // deterministically without unsafe code or subprocess timing.
        let retained = store._lock.file().try_clone().unwrap();
        for _ in 0..2 {
            // A rejected acquisition must not run an unlock destructor and
            // release the still-live owner.
            assert!(matches!(SqliteStore::open(&path), Err(Error::Busy)));
        }
        drop(store);
        let reopened = SqliteStore::open(&path).unwrap();
        assert!(retained.metadata().unwrap().is_file());
        assert_eq!(
            reopened.get(&account, &id).unwrap().unwrap().state,
            State::Cancelled
        );
        assert_eq!(
            reopened
                .get(&account, &id)
                .unwrap()
                .unwrap()
                .content
                .as_str(),
            "retained payload"
        );
        drop(retained);
        // Closing the old duplicate cannot unlock the new independent owner.
        assert!(matches!(SqliteStore::open(&path), Err(Error::Busy)));
    }

    #[test]
    fn constructor_error_unlocks_while_duplicate_descriptor_survives() {
        fn fail_after_sqlite_open(path: &Path, retained: &mut Option<File>) -> Result<()> {
            let file = OpenOptions::new()
                .read(true)
                .write(true)
                .create_new(true)
                .open(sibling(path, ".nexus-owner.lock"))?;
            let owner = OwnershipLock::acquire(file)?;
            *retained = Some(owner.file().try_clone()?);
            // Same lifetime order as repository constructors: SQLite is opened
            // after the guard, then a fallible validation step unwinds both.
            let connection = Connection::open(path)?;
            connection.execute_batch("SELECT * FROM synthetic_missing_table")?;
            Ok(())
        }
        let fixture = Fixture::new();
        let path = fixture.database();
        let mut retained = None;
        assert!(matches!(
            fail_after_sqlite_open(&path, &mut retained),
            Err(Error::Sqlite(_))
        ));
        assert!(retained.as_ref().unwrap().metadata().unwrap().is_file());
        let reopened = SqliteStore::open(&path).unwrap();
        assert!(matches!(SqliteStore::open(&path), Err(Error::Busy)));
        drop(reopened);
        drop(SqliteStore::open(&path).unwrap());
    }
}
