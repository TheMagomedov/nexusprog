//! Durable rich composer slots, separate from both legacy databases and Feed.
//!
//! One indexed row owns one account/actor/chat/thread scope. Loading a draft
//! never loads message history or all of an account's drafts. This additive
//! foundation does not open, migrate, or take ownership of the current app's
//! draft files, and consuming a draft does not send or acknowledge a message.

use crate::messaging::draft::{DraftContext, DraftError, DraftScope, DraftState};
use rusqlite::{Connection, OpenFlags, OptionalExtension, TransactionBehavior, params};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::fs::{File, OpenOptions};
use std::path::{Path, PathBuf};
use std::time::Duration;

pub const APPLICATION_ID: i32 = 0x4e584431; // NXD1; never a legacy/Feed database.
pub const SCHEMA_VERSION: u32 = 1;
const MAX_SLOT_BYTES: usize = crate::limits::MAX_SNAPSHOT_BYTES;
pub(super) const OWNER_DDL: &str = "CREATE TABLE owner (
    singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
    account TEXT NOT NULL,
    actor TEXT NOT NULL
) STRICT";
pub(super) const SLOTS_DDL: &str = "CREATE TABLE draft_slots (
    scope_key TEXT PRIMARY KEY NOT NULL,
    scope BLOB NOT NULL,
    revision INTEGER NOT NULL CHECK (revision > 0),
    payload BLOB NOT NULL
) STRICT";

#[derive(Debug)]
pub enum Error {
    Domain(DraftError),
    Storage(super::Error),
    Sqlite(rusqlite::Error),
    Io(std::io::Error),
    WrongOwner,
    InvalidDatabase,
    UnsupportedVersion(u32),
    ReloadRequired,
}

impl From<DraftError> for Error {
    fn from(value: DraftError) -> Self {
        Self::Domain(value)
    }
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

pub struct DraftRepository {
    connection: Connection,
    // Drop the connection before releasing the canonical file/owner lock.
    _database: File,
    _lock: super::OwnershipLock,
    path: PathBuf,
    lock_path: PathBuf,
    context: DraftContext,
    reload_required: bool,
}

impl DraftRepository {
    /// Caller supplies a separate private file with an existing parent. Files
    /// belonging to Feed, prototype messaging or any legacy schema are rejected.
    pub fn open(path: impl AsRef<Path>, context: DraftContext) -> Result<Self> {
        DraftState::new(context.clone())?;
        let path = path.as_ref();
        if !path.is_absolute() || path.as_os_str().is_empty() {
            return Err(super::Error::InvalidPath.into());
        }
        if let Ok(meta) = std::fs::symlink_metadata(path) {
            if !meta.is_file() || meta.file_type().is_symlink() {
                return Err(super::Error::InvalidPath.into());
            }
        }
        let file = private_file(path)?;
        super::verify_file_identity(path, &file)?;
        let canonical = std::fs::canonicalize(path)?;
        super::verify_file_identity(&canonical, &file)?;
        let lock_path = super::sibling(&canonical, ".nexus-owner.lock");
        if let Ok(meta) = std::fs::symlink_metadata(&lock_path) {
            if !meta.is_file() || meta.file_type().is_symlink() {
                return Err(super::Error::InvalidPath.into());
            }
        }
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
        connection.execute_batch("PRAGMA trusted_schema = OFF; PRAGMA foreign_keys = ON;")?;
        let app: i32 = connection.query_row("PRAGMA application_id", [], |r| r.get(0))?;
        let version: i64 = connection.query_row("PRAGMA user_version", [], |r| r.get(0))?;
        let objects: i64 = connection.query_row(
            "SELECT count(*) FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*'",
            [],
            |r| r.get(0),
        )?;
        let fresh = app == 0 && version == 0 && objects == 0;
        if !fresh {
            if app != APPLICATION_ID {
                return Err(super::Error::ForeignDatabase.into());
            }
            if version > i64::from(SCHEMA_VERSION) {
                return Err(Error::UnsupportedVersion(version as u32));
            }
            if version != i64::from(SCHEMA_VERSION) {
                return Err(Error::InvalidDatabase);
            }
            validate(&connection, &context)?;
        }
        let journal: String =
            connection.query_row("PRAGMA journal_mode = DELETE", [], |r| r.get(0))?;
        if !journal.eq_ignore_ascii_case("delete") {
            return Err(Error::InvalidDatabase);
        }
        connection.execute_batch(
            "PRAGMA synchronous = FULL; PRAGMA secure_delete = ON; PRAGMA temp_store = MEMORY;",
        )?;
        if fresh {
            let tx = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
            tx.execute_batch(OWNER_DDL)?;
            tx.execute_batch(SLOTS_DDL)?;
            tx.execute(
                "INSERT INTO owner(singleton, account, actor) VALUES (1, ?1, ?2)",
                params![context.account_id, context.actor_id],
            )?;
            tx.pragma_update(None, "application_id", APPLICATION_ID)?;
            tx.pragma_update(None, "user_version", SCHEMA_VERSION)?;
            tx.commit()?;
        }
        Ok(Self {
            connection,
            _database: file,
            _lock: lock,
            path: canonical,
            lock_path,
            context,
            reload_required: false,
        })
    }

    pub fn requires_reload(&self) -> bool {
        self.reload_required
    }

    /// Reload resolves an uncertain write by rereading committed rows on the
    /// next command. It never retries the mutation or sends anything.
    pub fn reload(&mut self) -> Result<()> {
        self.verify_identity()?;
        if !self.connection.is_autocommit() {
            return Err(Error::ReloadRequired);
        }
        validate(&self.connection, &self.context)?;
        self.reload_required = false;
        Ok(())
    }

    pub fn snapshot(&self, scope: &DraftScope) -> Result<Vec<u8>> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        self.verify_identity()?;
        let (key, scope_bytes) = scope_identity(&self.context, scope)?;
        let state = read_state(&self.connection, &self.context, scope, &key, &scope_bytes)?;
        Ok(state.snapshot_json()?)
    }

    /// The domain result becomes visible only after the complete row commits.
    /// A rejected command cannot partially change a draft or its replay fence.
    pub fn execute(&mut self, scope: &DraftScope, command: Value) -> Result<Value> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        let (key, scope_bytes) = scope_identity(&self.context, scope)?;
        let result = self.execute_transaction(scope, command, &key, &scope_bytes);
        // Domain rejections occur before a write. All storage failures fence
        // subsequent operations until an explicit recovery acknowledgement.
        if matches!(
            &result,
            Err(Error::Sqlite(_) | Error::Storage(_) | Error::Io(_) | Error::InvalidDatabase)
        ) {
            self.reload_required = true;
        }
        result
    }

    fn execute_transaction(
        &mut self,
        scope: &DraftScope,
        command: Value,
        key: &str,
        scope_bytes: &[u8],
    ) -> Result<Value> {
        self.verify_identity()?;
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let mut state = read_state(&tx, &self.context, scope, key, scope_bytes)?;
        let before = state.revision();
        let output = state.execute(scope, command)?;
        if state.revision() != before {
            let bytes = state.snapshot_json()?;
            if bytes.len() > MAX_SLOT_BYTES {
                return Err(super::Error::SnapshotTooLarge.into());
            }
            let revision =
                i64::try_from(state.revision()).map_err(|_| super::Error::CounterExhausted)?;
            if revision <= 0 {
                return Err(Error::InvalidDatabase);
            }
            let expected = i64::try_from(before).map_err(|_| super::Error::CounterExhausted)?;
            let changed = if before == 0 {
                tx.execute("INSERT INTO draft_slots(scope_key, scope, revision, payload) VALUES (?1, ?2, ?3, ?4)", params![key, scope_bytes, revision, bytes])?
            } else {
                tx.execute("UPDATE draft_slots SET revision = ?1, payload = ?2 WHERE scope_key = ?3 AND revision = ?4 AND scope = ?5", params![revision, bytes, key, expected, scope_bytes])?
            };
            if changed != 1 {
                return Err(super::Error::SnapshotConflict.into());
            }
        }
        tx.commit()?;
        Ok(output)
    }

    fn verify_identity(&self) -> Result<()> {
        super::verify_file_identity(&self.path, &self._database)?;
        super::verify_file_identity(&self.lock_path, self._lock.file())?;
        Ok(())
    }
}

pub(super) fn scope_identity(
    context: &DraftContext,
    scope: &DraftScope,
) -> Result<(String, Vec<u8>)> {
    // Use the same domain guard for reads as mutations. A mismatched caller
    // must not probe the existence of another account or actor's draft.
    DraftState::new(context.clone())?.execute(scope, serde_json::json!({"op":"read"}))?;
    let bytes = serde_json::to_vec(scope).map_err(|_| Error::InvalidDatabase)?;
    let digest = Sha256::digest(&bytes);
    let key = digest.iter().map(|byte| format!("{byte:02x}")).collect();
    Ok((key, bytes))
}

pub(super) fn read_state(
    connection: &Connection,
    context: &DraftContext,
    scope: &DraftScope,
    key: &str,
    scope_bytes: &[u8],
) -> Result<DraftState> {
    // Keep the size preflight and payload read in one SQLite statement, including
    // snapshot() calls outside a write transaction. An external writer cannot
    // swap a larger payload between the bound check and the blob allocation.
    type EncodedSlot = (Vec<u8>, i64, Vec<u8>);
    let row: Option<Option<EncodedSlot>> = connection
        .query_row(
            "SELECT length(scope), length(payload), scope, revision, payload FROM draft_slots WHERE scope_key = ?1",
            [key],
            |r| {
                let scope_length: i64 = r.get(0)?;
                let payload_length: i64 = r.get(1)?;
                if scope_length < 0
                    || scope_length as usize != scope_bytes.len()
                    || payload_length < 0
                    || payload_length as usize > MAX_SLOT_BYTES
                {
                    return Ok(None);
                }
                Ok(Some((r.get(2)?, r.get(3)?, r.get(4)?)))
            },
        )
        .optional()?;
    let Some(row) = row else {
        return Ok(DraftState::new(context.clone())?);
    };
    let Some((stored_scope, revision, bytes)) = row else {
        return Err(Error::InvalidDatabase);
    };
    if stored_scope != scope_bytes || revision <= 0 {
        return Err(Error::InvalidDatabase);
    }
    let mut state =
        DraftState::from_json(context.clone(), &bytes).map_err(|_| Error::InvalidDatabase)?;
    if state.revision() != revision as u64 || state.scopes() != vec![scope.clone()] {
        return Err(Error::InvalidDatabase);
    }
    // Validate the scope through the domain even when only exporting bytes.
    state.execute(scope, serde_json::json!({"op":"read"}))?;
    Ok(state)
}

fn validate(connection: &Connection, context: &DraftContext) -> Result<()> {
    let app: i32 = connection.query_row("PRAGMA application_id", [], |r| r.get(0))?;
    let version: u32 = connection.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    if app != APPLICATION_ID || version != SCHEMA_VERSION {
        return Err(Error::InvalidDatabase);
    }
    let mut statement = connection.prepare(
        "SELECT type, name, sql FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*' ORDER BY name",
    )?;
    let rows = statement
        .query_map([], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
            ))
        })?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    if rows
        != vec![
            ("table".into(), "draft_slots".into(), SLOTS_DDL.into()),
            ("table".into(), "owner".into(), OWNER_DDL.into()),
        ]
    {
        return Err(Error::InvalidDatabase);
    }
    let owner: (String, String) = connection.query_row(
        "SELECT account, actor FROM owner WHERE singleton = 1",
        [],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    let count: i64 = connection.query_row("SELECT count(*) FROM owner", [], |r| r.get(0))?;
    if count != 1 {
        return Err(Error::InvalidDatabase);
    }
    if owner.0 != context.account_id || owner.1 != context.actor_id {
        return Err(Error::WrongOwner);
    }
    let invalid: bool = connection.query_row("SELECT EXISTS(SELECT 1 FROM draft_slots WHERE revision <= 0 OR length(payload) > ?1 OR typeof(payload) != 'blob' OR typeof(scope) != 'blob')", [MAX_SLOT_BYTES as i64], |r| r.get(0))?;
    if invalid {
        return Err(Error::InvalidDatabase);
    }
    Ok(())
}

pub(super) fn private_file(path: &Path) -> std::io::Result<File> {
    let mut options = OpenOptions::new();
    options.read(true).write(true).create(true).truncate(false);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    options.open(path)
}
