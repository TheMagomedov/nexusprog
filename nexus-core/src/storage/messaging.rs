//! Independent chat storage. Draft consumption, local history and outbox creation
//! share one SQLite transaction. Import is isolated from the current app writer.
use super::messaging_drafts as drafts;
use crate::messaging::draft::{DraftContext, DraftError, DraftScope, DraftState};
use crate::messaging::history::{HistoryError, MessageRecord, MessageScope, OutboxRecord};
use rusqlite::{Connection, OpenFlags, OptionalExtension, TransactionBehavior, params};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::fs::File;
use std::path::{Path, PathBuf};
use std::time::Duration;

pub mod import;

pub const APPLICATION_ID: i32 = 0x4e584d31;
pub const SCHEMA_VERSION: u32 = 1;
const MAX_RECORD: usize = 8 * 1024 * 1024;
const DDL: &[(&str, &str)] = &[
    ("owner", drafts::OWNER_DDL),
    ("draft_slots", drafts::SLOTS_DDL),
    (
        "clock",
        "CREATE TABLE clock (singleton INTEGER PRIMARY KEY CHECK(singleton=1), revision INTEGER NOT NULL CHECK(revision>=0)) STRICT",
    ),
    (
        "messages",
        "CREATE TABLE messages (message_key TEXT PRIMARY KEY NOT NULL, scope BLOB NOT NULL, chat_id TEXT NOT NULL, thread_id TEXT, lane TEXT NOT NULL, timestamp INTEGER NOT NULL, namespace INTEGER NOT NULL, source_id INTEGER NOT NULL, payload BLOB NOT NULL) STRICT",
    ),
    (
        "message_order",
        "CREATE INDEX message_order ON messages(chat_id,lane,timestamp,namespace,source_id,message_key)",
    ),
    (
        "outbox",
        "CREATE TABLE outbox (message_key TEXT PRIMARY KEY NOT NULL REFERENCES messages(message_key), client_id TEXT UNIQUE, payload BLOB NOT NULL) STRICT",
    ),
    (
        "operations",
        "CREATE TABLE operations (operation_id TEXT PRIMARY KEY NOT NULL, fingerprint TEXT NOT NULL, result BLOB NOT NULL) STRICT",
    ),
    (
        "origins",
        "CREATE TABLE origins (snapshot_id TEXT PRIMARY KEY NOT NULL, manifest BLOB NOT NULL) STRICT",
    ),
    (
        "source_records",
        "CREATE TABLE source_records (snapshot_id TEXT NOT NULL REFERENCES origins(snapshot_id), kind TEXT NOT NULL, ordinal INTEGER NOT NULL CHECK(ordinal>=0), payload BLOB NOT NULL, PRIMARY KEY(snapshot_id,kind,ordinal)) STRICT",
    ),
];

#[derive(Debug)]
pub enum Error {
    Storage(super::Error),
    DraftStorage(drafts::Error),
    Draft(DraftError),
    Domain(HistoryError),
    Sqlite(rusqlite::Error),
    Io(std::io::Error),
    InvalidDatabase,
    InvalidInput(&'static str),
    WrongOwner,
    Conflict,
    ReloadRequired,
    SourceChanged,
    ImportConflict,
}
impl From<super::Error> for Error {
    fn from(e: super::Error) -> Self {
        Self::Storage(e)
    }
}
impl From<drafts::Error> for Error {
    fn from(e: drafts::Error) -> Self {
        Self::DraftStorage(e)
    }
}
impl From<DraftError> for Error {
    fn from(e: DraftError) -> Self {
        Self::Draft(e)
    }
}
impl From<HistoryError> for Error {
    fn from(e: HistoryError) -> Self {
        Self::Domain(e)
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
#[derive(serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub struct OperationWindowEvidence {
    pub operation_id: String,
    pub request_account_id: String,
    pub local_commit_id: String,
    pub at_milliseconds: i64,
    pub receipt: String,
    pub window: String,
}

pub type Result<T> = std::result::Result<T, Error>;

pub struct MessagingRepository {
    connection: Connection,
    _database: File,
    _lock: super::OwnershipLock,
    path: PathBuf,
    lock_path: PathBuf,
    context: DraftContext,
    reload_required: bool,
}

impl MessagingRepository {
    pub fn open(path: impl AsRef<Path>, context: DraftContext) -> Result<Self> {
        context.validate()?;
        let path = path.as_ref();
        if !path.is_absolute() {
            return Err(super::Error::InvalidPath.into());
        }
        reject_special(path)?;
        let file = drafts::private_file(path)?;
        super::verify_file_identity(path, &file)?;
        let canonical = std::fs::canonicalize(path)?;
        super::verify_file_identity(&canonical, &file)?;
        let lock_path = super::sibling(&canonical, ".nexus-owner.lock");
        reject_special(&lock_path)?;
        let lock = drafts::private_file(&lock_path)?;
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
            validate_schema(&connection, &context)?;
        }
        let journal: String =
            connection.query_row("PRAGMA journal_mode=DELETE", [], |r| r.get(0))?;
        if !journal.eq_ignore_ascii_case("delete") {
            return Err(Error::InvalidDatabase);
        }
        connection.execute_batch(
            "PRAGMA synchronous=FULL; PRAGMA secure_delete=ON; PRAGMA temp_store=MEMORY;",
        )?;
        if fresh {
            let tx = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
            for (_, ddl) in DDL {
                tx.execute_batch(ddl)?;
            }
            tx.execute(
                "INSERT INTO owner VALUES (1,?1,?2)",
                params![context.account_id, context.actor_id],
            )?;
            tx.execute("INSERT INTO clock VALUES (1,0)", [])?;
            tx.pragma_update(None, "application_id", APPLICATION_ID)?;
            tx.pragma_update(None, "user_version", SCHEMA_VERSION)?;
            tx.commit()?;
        }
        let mut repository = Self {
            connection,
            _database: file,
            _lock: lock,
            path: canonical,
            lock_path,
            context,
            reload_required: false,
        };
        repository.validate_origins()?;
        repository.recover_inflight()?;
        Ok(repository)
    }

    pub fn requires_reload(&self) -> bool {
        self.reload_required
    }
    pub fn reload(&mut self) -> Result<()> {
        // A failed recovery check must also fence a previously healthy session.
        self.reload_required = true;
        self.verify_identity()?;
        if !self.connection.is_autocommit() {
            return Err(Error::ReloadRequired);
        }
        validate_schema(&self.connection, &self.context)?;
        self.validate_origins()?;
        self.reload_required = false;
        Ok(())
    }
    fn ready(&self) -> Result<()> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        self.verify_identity()
    }
    fn verify_identity(&self) -> Result<()> {
        super::verify_file_identity(&self.path, &self._database)?;
        super::verify_file_identity(&self.lock_path, self._lock.file())?;
        Ok(())
    }
    fn finish<T>(&mut self, result: Result<T>) -> Result<T> {
        if matches!(
            &result,
            Err(Error::Sqlite(_)
                | Error::Io(_)
                | Error::Storage(_)
                | Error::DraftStorage(_)
                | Error::InvalidDatabase)
        ) {
            self.reload_required = true;
        }
        result
    }

    pub fn draft_execute(&mut self, scope: &DraftScope, command: Value) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            let (key, encoded) = drafts::scope_identity(&self.context, scope)?;
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            let mut state = drafts::read_state(&tx, &self.context, scope, &key, &encoded)?;
            let before = state.revision();
            let reply = state.execute(scope, command)?;
            if state.revision() != before {
                persist_draft(&tx, &key, &encoded, before, &state)?;
                advance(&tx)?;
            }
            validate_schema(&tx, &self.context)?;
            tx.commit()?;
            Ok(reply)
        })();
        self.finish(result)
    }

    /// No transport is called. This reserves the client's immutable identifiers
    /// and clears its exact draft only when every history/outbox row can commit.
    pub fn enqueue_from_draft(
        &mut self,
        scope: &MessageScope,
        operation_id: &str,
        expected_draft_revision: u64,
        draft_id: &str,
        at_milliseconds: i64,
        documents: Vec<Value>,
    ) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            scope.validate_owner(&self.context)?;
            valid_id(operation_id)?;
            if documents.is_empty() || documents.len() > 100 {
                return Err(Error::InvalidInput("invalid batch size"));
            }
            let request = json!({"scope":scope,"operationID":operation_id,"expectedDraftRevision":expected_draft_revision,"draftID":draft_id,"atMilliseconds":at_milliseconds,"messages":documents});
            let fingerprint = digest(&encode(&request, crate::limits::MAX_SNAPSHOT_BYTES)?);
            let mut records = Vec::new();
            for document in documents {
                records.push(MessageRecord::from_document(scope, document)?);
            }
            let draft_scope = scope.draft_scope();
            let (draft_key, draft_scope_bytes) =
                drafts::scope_identity(&self.context, &draft_scope)?;
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            if let Some(reply) = replay(&tx, operation_id, &fingerprint)? {
                validate_schema(&tx, &self.context)?;
                tx.commit()?;
                return Ok(reply);
            }
            let mut state = drafts::read_state(
                &tx,
                &self.context,
                &draft_scope,
                &draft_key,
                &draft_scope_bytes,
            )?;
            let prior = state.revision();
            let consumed = state.execute(&draft_scope, json!({"op":"consume","operationID":format!("enqueue:{}",digest(operation_id.as_bytes())),"expectedRevision":expected_draft_revision,"atMilliseconds":at_milliseconds,"draftID":draft_id}))?;
            let mut keys = Vec::new();
            for record in &records {
                let pending = OutboxRecord::queued(scope, record, at_milliseconds)?;
                insert_message(&tx, scope, record)?;
                insert_outbox(&tx, &pending)?;
                keys.push(record.message_key());
            }
            persist_draft(&tx, &draft_key, &draft_scope_bytes, prior, &state)?;
            let revision = advance(&tx)?;
            let response = json!({"revision":revision,"draftRevision":consumed["revision"],"messageKeys":keys});
            tx.execute(
                "INSERT INTO operations VALUES (?1,?2,?3)",
                params![operation_id, fingerprint, encode(&response, MAX_RECORD)?],
            )?;
            validate_schema(&tx, &self.context)?;
            tx.commit()?;
            Ok(response)
        })();
        self.finish(result)
    }

    /// A bounded, stable ascending page. Cursor includes the entire exact scope
    /// and database revision; writes invalidate it instead of skipping records.
    pub fn history(
        &self,
        scope: &MessageScope,
        after: Option<&Value>,
        limit: usize,
    ) -> Result<Value> {
        self.ready()?;
        scope.validate_owner(&self.context)?;
        if !(1..=200).contains(&limit) {
            return Err(Error::InvalidInput("invalid page limit"));
        }
        let tx = self.connection.unchecked_transaction()?;
        let revision = revision(&tx)?;

        let (timestamp, namespace, source_id, key) = if let Some(cursor) = after {
            if cursor["scope"]
                != serde_json::to_value(scope).map_err(|_| Error::InvalidInput("invalid scope"))?
                || cursor["revision"].as_u64() != Some(revision)
            {
                return Err(Error::Conflict);
            }
            (
                cursor["timestamp"]
                    .as_i64()
                    .ok_or(Error::InvalidInput("invalid cursor"))?,
                cursor["namespace"]
                    .as_i64()
                    .ok_or(Error::InvalidInput("invalid cursor"))?,
                cursor["id"]
                    .as_i64()
                    .ok_or(Error::InvalidInput("invalid cursor"))?,
                cursor["messageKey"]
                    .as_str()
                    .ok_or(Error::InvalidInput("invalid cursor"))?
                    .to_owned(),
            )
        } else {
            (i64::MIN, i64::MIN, i64::MIN, String::new())
        };
        let mut query = tx.prepare("SELECT message_key,scope,thread_id,timestamp,namespace,source_id,length(payload),payload,length(scope) FROM messages WHERE chat_id=?1 AND lane=?2 AND (?3 IS NULL OR thread_id=?3) AND (timestamp,namespace,source_id,message_key) > (?4,?5,?6,?7) ORDER BY timestamp,namespace,source_id,message_key LIMIT ?8")?;
        let mut rows = query.query(params![
            scope.chat_id,
            scope.lane,
            scope.thread_id,
            timestamp,
            namespace,
            source_id,
            key,
            limit as i64 + 1
        ])?;
        let mut documents = Vec::new();
        let mut total_bytes = 0usize;
        let mut has_more = false;
        while let Some(row) = rows.next()? {
            let len: i64 = row.get(6)?;
            if len < 0 || len as usize > MAX_RECORD {
                return Err(Error::InvalidDatabase);
            }
            if documents.len() == limit || total_bytes + len as usize > 32 * 1024 * 1024 {
                has_more = true;
                break;
            }
            total_bytes += len as usize;
            let bytes: Vec<u8> = row.get(7)?;
            let document = parse(&bytes)?;
            let mut actual_scope = scope.clone();
            actual_scope.thread_id = row.get(2)?;
            let record = MessageRecord::from_document(&actual_scope, document.clone())
                .map_err(|_| Error::InvalidDatabase)?;
            let scope_length: i64 = row.get(8)?;
            if !(0..=128 * 1024).contains(&scope_length) {
                return Err(Error::InvalidDatabase);
            }
            let encoded: Vec<u8> = row.get(1)?;
            if encoded
                != encode(
                    &serde_json::to_value(&actual_scope).map_err(|_| Error::InvalidDatabase)?,
                    MAX_RECORD,
                )?
                || record.message_key() != row.get::<_, String>(0)?
                || record.order().timestamp != row.get::<_, i64>(3)?
                || record.order().namespace != row.get::<_, i32>(4)?
                || record.order().id != row.get::<_, i64>(5)?
            {
                return Err(Error::InvalidDatabase);
            }
            documents.push(document);
        }

        let cursor = if has_more {
            let last = documents.last().ok_or(Error::InvalidDatabase)?;
            Some(
                json!({"scope":scope,"revision":revision,"timestamp":last["order"]["timestamp"],"namespace":last["order"]["namespace"],"id":last["order"]["id"],"messageKey":last["messageKey"]}),
            )
        } else {
            None
        };
        drop(rows);
        drop(query);
        tx.commit()?;
        Ok(json!({"revision":revision,"messages":documents,"nextCursor":cursor}))
    }

    pub fn outbox_page(&self, after: Option<&Value>, limit: usize) -> Result<Value> {
        self.ready()?;
        if !(1..=200).contains(&limit) {
            return Err(Error::InvalidInput("invalid page limit"));
        }
        let tx = self.connection.unchecked_transaction()?;
        let revision = revision(&tx)?;
        let context = serde_json::to_value(&self.context).map_err(|_| Error::InvalidDatabase)?;
        let after_key = if let Some(after) = after {
            if after["context"] != context || after["revision"].as_u64() != Some(revision) {
                return Err(Error::Conflict);
            }
            after["messageKey"]
                .as_str()
                .ok_or(Error::InvalidInput("invalid cursor"))?
        } else {
            ""
        };
        let mut query=tx.prepare("SELECT message_key,client_id,length(payload),payload FROM outbox WHERE message_key>?1 ORDER BY message_key LIMIT ?2")?;
        let mut rows = query.query(params![after_key, limit as i64 + 1])?;
        let mut result = Vec::new();
        let mut total_bytes = 0usize;
        let mut has_more = false;
        while let Some(row) = rows.next()? {
            let len: i64 = row.get(2)?;
            if len < 0 || len as usize > MAX_RECORD {
                return Err(Error::InvalidDatabase);
            }
            if result.len() == limit || total_bytes + len as usize > 32 * 1024 * 1024 {
                has_more = true;
                break;
            }
            total_bytes += len as usize;
            let document = parse(&row.get::<_, Vec<u8>>(3)?)?;
            let scope = record_scope(&document)?;
            scope.validate_owner(&self.context)?;
            let record = OutboxRecord::from_document(&scope, document)?;
            if record.message_key() != row.get::<_, String>(0)?
                || record.client_id() != row.get::<_, Option<String>>(1)?.as_deref()
            {
                return Err(Error::InvalidDatabase);
            }
            result.push(record.into_document());
        }

        let next = if has_more {
            Some(
                json!({"context":context,"revision":revision,"messageKey":result.last().ok_or(Error::InvalidDatabase)?["messageKey"]}),
            )
        } else {
            None
        };
        drop(rows);
        drop(query);
        tx.commit()?;
        Ok(json!({"revision":revision,"records":result,"nextCursor":next}))
    }

    /// Bounded queue discovery uses the stable message key, because confirming
    /// an item advances the ordinary outbox snapshot revision between pages.
    /// Rows inserted behind the cursor are picked up on the next pass.
    pub fn recovery_page(&self, after: Option<&str>, limit: usize) -> Result<Value> {
        self.ready()?;
        let cursor = match after {
            Some(key) => {
                valid_id(key)?;
                Some(
                    json!({"context":self.context,"revision":revision(&self.connection)?,"messageKey":key}),
                )
            }
            None => None,
        };
        let page = self.outbox_page(cursor.as_ref(), limit)?;
        let rows = page["records"].as_array().ok_or(Error::InvalidDatabase)?;
        let mut candidates = Vec::new();
        for row in rows {
            let scope = record_scope(row)?;
            let record = OutboxRecord::from_document(&scope, row.clone())?;
            if recovery_operation_id(&record).is_some() {
                candidates.push(json!({"scope":scope,"messageKey":record.message_key()}));
            }
        }
        self.verify_identity()?;
        Ok(
            json!({"candidates":candidates,"nextKey":page["nextCursor"]["messageKey"],"networkAuthorized":false}),
        )
    }

    fn scoped_outbox(&self, scope: &MessageScope, message_key: &str) -> Result<OutboxRecord> {
        self.ready()?;
        scope.validate_owner(&self.context)?;
        let bytes = read_payload(&self.connection, "outbox", message_key)?
            .ok_or(Error::InvalidInput("unknown outbox record"))?;
        let record = OutboxRecord::from_document(scope, parse(&bytes)?)?;
        if record.message_key() != message_key {
            return Err(Error::InvalidDatabase);
        }
        Ok(record)
    }

    /// Only ordinary unthreaded sends bearing an explicit WS ledger ID qualify.
    /// The caller obtains the ID from the current durable row, even after restart.
    pub fn recovery_operation(
        &mut self,
        scope: &MessageScope,
        message_key: &str,
    ) -> Result<Option<String>> {
        let result = (|| {
            let record = self.scoped_outbox(scope, message_key)?;
            self.verify_identity()?;
            Ok(recovery_operation_id(&record).map(str::to_owned))
        })();
        self.finish(result)
    }

    /// Re-check both server reads against the *current* owned row before using
    /// the normal atomic outbox/history transaction. Neither body is persisted.
    pub fn confirm_operation_window(
        &mut self,
        scope: &MessageScope,
        message_key: &str,
        evidence: &OperationWindowEvidence,
    ) -> Result<bool> {
        use crate::messaging::operation_receipt::{MessageLookup, classify, confirms_window};
        let result = (|| {
            if evidence.request_account_id != scope.account_id {
                return Err(Error::WrongOwner);
            }
            let record = self.scoped_outbox(scope, message_key)?;
            if recovery_operation_id(&record) != Some(evidence.operation_id.as_str()) {
                return Ok(false);
            }
            let MessageLookup::RefetchMessage {
                message_id,
                expected_chat_id,
            } = classify(
                200,
                evidence.receipt.as_bytes(),
                &evidence.operation_id,
                &scope.chat_id,
            )
            else {
                return Ok(false);
            };
            let Some(client_id) = record.client_id() else {
                return Ok(false);
            };
            if !confirms_window(
                evidence.window.as_bytes(),
                &message_id,
                &expected_chat_id,
                &scope.actor_id,
                client_id,
            ) {
                return Ok(false);
            }
            let attempt = record.attempt().ok_or(Error::InvalidDatabase)?;
            let command = json!({"op":"accepted","expectedRevision":record.revision(),
                "generation":attempt.generation,"token":attempt.token,"clientID":client_id,
                "atMilliseconds":evidence.at_milliseconds,"serverID":message_id,
                "evidence":{"kind":"authorized_message_window","operationID":evidence.operation_id}});
            self.outbox_execute(scope, message_key, &evidence.local_commit_id, command)?;
            Ok(true)
        })();
        self.finish(result)
    }

    /// Interpret a reply obtained using the specified authenticated account. Only
    /// the matching current attempt can consume it; this method never updates the row.
    pub fn read_operation_status(
        &mut self,
        scope: &MessageScope,
        message_key: &str,
        request_account_id: &str,
        operation_id: &str,
        http_status: u16,
        body: &[u8],
    ) -> Result<crate::messaging::operation_receipt::MessageLookup> {
        use crate::messaging::history::OutboxState;
        use crate::messaging::operation_receipt::{classify, valid_operation_id};
        let result = (|| {
            if request_account_id != scope.account_id {
                return Err(Error::WrongOwner);
            }
            if !valid_operation_id(operation_id) {
                return Err(Error::InvalidInput("invalid server operation ID"));
            }
            let record = self.scoped_outbox(scope, message_key)?;
            if !matches!(
                record.state(),
                OutboxState::InFlight | OutboxState::AwaitingReconciliation
            ) || record.document()["attempt"]["serverOperationID"].as_str() != Some(operation_id)
            {
                return Err(HistoryError::StaleAttempt.into());
            }
            self.verify_identity()?;
            Ok(classify(http_status, body, operation_id, &scope.chat_id))
        })();
        self.finish(result)
    }

    pub fn outbox_execute(
        &mut self,
        scope: &MessageScope,
        message_key: &str,
        operation_id: &str,
        command: Value,
    ) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            scope.validate_owner(&self.context)?;
            valid_id(operation_id)?;
            // The account-local operations primary key reserves this ID for the
            // exact begin request. The ordinary clientID is not a WS ledger ID.
            if let Some(server_id) = command.get("serverOperationID") {
                if command["op"] != "begin_attempt" || server_id.as_str() != Some(operation_id) {
                    return Err(Error::InvalidInput("unbound server operation ID"));
                }
            }
            let fingerprint = digest(&encode(
                &json!({"op":"outbox","scope":scope,"messageKey":message_key,"command":command}),
                MAX_RECORD,
            )?);
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            if let Some(mut value) = replay(&tx, operation_id, &fingerprint)? {
                let current =
                    read_payload(&tx, "outbox", message_key)?.ok_or(Error::InvalidDatabase)?;
                let current = OutboxRecord::from_document(scope, parse(&current)?)?;
                value["replayed"] = json!(true);
                value["currentOutbox"] = current.document().clone();
                value["networkAuthorized"] = json!(false);
                validate_schema(&tx, &self.context)?;
                tx.commit()?;
                return Ok(value);
            }
            let bytes = read_payload(&tx, "outbox", message_key)?
                .ok_or(Error::InvalidInput("unknown outbox record"))?;
            let record = OutboxRecord::from_document(scope, parse(&bytes)?)?;
            let next = record.transition(command)?;
            if let Some(acceptance) = next.document().get("acceptance") {
                let bytes =
                    read_payload(&tx, "messages", message_key)?.ok_or(Error::InvalidDatabase)?;
                let mut message = parse(&bytes)?;
                if message
                    .get("serverID")
                    .is_some_and(|id| !id.is_null() && id != &acceptance["serverID"])
                {
                    return Err(Error::Conflict);
                }
                message["serverID"] = acceptance["serverID"].clone();
                message["serverAcceptance"] = acceptance.clone();
                MessageRecord::from_document(scope, message.clone())?;
                tx.execute(
                    "UPDATE messages SET payload=?1 WHERE message_key=?2",
                    params![encode(&message, MAX_RECORD)?, message_key],
                )?;
            }
            tx.execute(
                "UPDATE outbox SET payload=?1 WHERE message_key=?2 AND payload=?3",
                params![encode(next.document(), MAX_RECORD)?, message_key, bytes],
            )?;
            let revision = advance(&tx)?;
            let result = json!({"revision":revision,"outbox":next.document(),"replayed":false,"networkAuthorized":false});
            tx.execute(
                "INSERT INTO operations VALUES (?1,?2,?3)",
                params![operation_id, fingerprint, encode(&result, MAX_RECORD)?],
            )?;
            validate_schema(&tx, &self.context)?;
            tx.commit()?;
            Ok(result)
        })();
        self.finish(result)
    }

    fn recover_inflight(&mut self) -> Result<()> {
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let mut after = String::new();
        let mut changed = false;
        loop {
            let keys = {
                let mut query=tx.prepare("SELECT message_key FROM outbox WHERE message_key>?1 ORDER BY message_key LIMIT 200")?;
                query
                    .query_map([&after], |row| row.get::<_, String>(0))?
                    .collect::<std::result::Result<Vec<_>, _>>()?
            };
            if keys.is_empty() {
                break;
            }
            for key in &keys {
                let bytes = read_payload(&tx, "outbox", key)?.ok_or(Error::InvalidDatabase)?;
                let document = parse(&bytes)?;
                let scope = record_scope(&document)?;
                scope.validate_owner(&self.context)?;
                let record = OutboxRecord::from_document(&scope, document)?;
                if record.message_key() != key {
                    return Err(Error::InvalidDatabase);
                }
                if record.state() != crate::messaging::history::OutboxState::InFlight {
                    continue;
                }
                let attempt = record.attempt().ok_or(Error::InvalidDatabase)?;
                let next=record.transition(json!({"op":"failure","expectedRevision":record.revision(),"atMilliseconds":record.document()["updatedAtMilliseconds"],"generation":attempt.generation,"token":attempt.token,"outcome":"unknown","reason":"process_restarted"}))?;
                let count = tx.execute(
                    "UPDATE outbox SET payload=?1 WHERE message_key=?2 AND payload=?3",
                    params![encode(next.document(), MAX_RECORD)?, key, bytes],
                )?;
                if count != 1 {
                    return Err(Error::InvalidDatabase);
                }
                changed = true;
            }
            after = keys.last().ok_or(Error::InvalidDatabase)?.clone();
        }
        if changed {
            advance(&tx)?;
        }
        validate_schema(&tx, &self.context)?;
        tx.commit()?;
        Ok(())
    }
}

fn reject_special(path: &Path) -> Result<()> {
    if let Ok(meta) = std::fs::symlink_metadata(path) {
        if !meta.is_file() || meta.file_type().is_symlink() {
            return Err(super::Error::InvalidPath.into());
        }
    }
    Ok(())
}
fn recovery_operation_id(record: &OutboxRecord) -> Option<&str> {
    use crate::messaging::history::OutboxState;
    use crate::messaging::operation_receipt::{canonical_uuid, valid_operation_id};
    let scope = record.scope();
    if record.state() != OutboxState::AwaitingReconciliation
        || scope.lane != "regular"
        || scope.thread_id.is_some()
        || !canonical_uuid(&scope.chat_id)
        || !canonical_uuid(&scope.actor_id)
        || scope.actor_id != scope.account_id
        || record.client_id().is_none()
    {
        return None;
    }
    record.document()["attempt"]["serverOperationID"]
        .as_str()
        .filter(|id| valid_operation_id(id))
}

fn valid_id(value: &str) -> Result<()> {
    if value.is_empty() || value.len() > 4096 || value.contains('\0') {
        return Err(Error::InvalidInput("invalid identity"));
    }
    Ok(())
}
fn digest(bytes: &[u8]) -> String {
    Sha256::digest(bytes)
        .iter()
        .map(|v| format!("{v:02x}"))
        .collect()
}
fn encode(value: &Value, limit: usize) -> Result<Vec<u8>> {
    let bytes = serde_json::to_vec(value).map_err(|_| Error::InvalidInput("invalid JSON"))?;
    if bytes.len() > limit {
        return Err(Error::InvalidInput("record too large"));
    }
    // Also reject parser marker objects before retaining them as source data.
    crate::messaging::draft::parse_command_json(&bytes)?;
    Ok(bytes)
}
fn parse(bytes: &[u8]) -> Result<Value> {
    Ok(crate::messaging::draft::parse_command_json(bytes)?)
}
fn revision(connection: &Connection) -> Result<u64> {
    let value: i64 =
        connection.query_row("SELECT revision FROM clock WHERE singleton=1", [], |r| {
            r.get(0)
        })?;
    u64::try_from(value).map_err(|_| Error::InvalidDatabase)
}
fn advance(connection: &Connection) -> Result<u64> {
    let old = revision(connection)?;
    let next = i64::try_from(old)
        .ok()
        .and_then(|v| v.checked_add(1))
        .ok_or(super::Error::CounterExhausted)?;
    let changed = connection.execute(
        "UPDATE clock SET revision=?1 WHERE singleton=1 AND revision=?2",
        params![next, old as i64],
    )?;
    if changed != 1 {
        return Err(Error::Conflict);
    }
    Ok(next as u64)
}
fn persist_draft(
    connection: &Connection,
    key: &str,
    scope: &[u8],
    before: u64,
    state: &DraftState,
) -> Result<()> {
    let bytes = state.snapshot_json()?;
    let after = i64::try_from(state.revision()).map_err(|_| super::Error::CounterExhausted)?;
    let changed = if before == 0 {
        connection.execute(
            "INSERT INTO draft_slots VALUES (?1,?2,?3,?4)",
            params![key, scope, after, bytes],
        )?
    } else {
        connection.execute("UPDATE draft_slots SET revision=?1,payload=?2 WHERE scope_key=?3 AND scope=?4 AND revision=?5",params![after,bytes,key,scope,before as i64])?
    };
    if changed != 1 {
        return Err(Error::Conflict);
    }
    Ok(())
}
fn insert_message(
    connection: &Connection,
    scope: &MessageScope,
    record: &MessageRecord,
) -> Result<()> {
    let order = record.order();
    connection.execute(
        "INSERT INTO messages VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9)",
        params![
            record.message_key(),
            encode(
                &serde_json::to_value(scope).map_err(|_| Error::InvalidInput("invalid scope"))?,
                MAX_RECORD
            )?,
            scope.chat_id,
            scope.thread_id,
            scope.lane,
            order.timestamp,
            order.namespace,
            order.id,
            encode(record.document(), MAX_RECORD)?
        ],
    )?;
    Ok(())
}
fn insert_outbox(connection: &Connection, record: &OutboxRecord) -> Result<()> {
    connection.execute(
        "INSERT INTO outbox(message_key,client_id,payload) VALUES (?1,?2,?3)",
        params![
            record.message_key(),
            record.client_id(),
            encode(record.document(), MAX_RECORD)?
        ],
    )?;
    Ok(())
}
fn record_scope(document: &Value) -> Result<MessageScope> {
    serde_json::from_value(json!({"accountID":document["accountID"],"actorID":document["actorID"],"chatID":document["chatID"],"threadID":document["threadID"],"lane":document["lane"]})).map_err(|_|Error::InvalidDatabase)
}
fn read_payload(connection: &Connection, table: &str, key: &str) -> Result<Option<Vec<u8>>> {
    let sql = match table {
        "messages" => "SELECT length(payload),payload FROM messages WHERE message_key=?1",
        "outbox" => "SELECT length(payload),payload FROM outbox WHERE message_key=?1",
        _ => return Err(Error::InvalidInput("invalid table")),
    };
    let mut query = connection.prepare(sql)?;
    let mut rows = query.query([key])?;
    let Some(row) = rows.next()? else {
        return Ok(None);
    };
    let length: i64 = row.get(0)?;
    if length < 0 || length as usize > MAX_RECORD {
        return Err(Error::InvalidDatabase);
    }
    Ok(Some(row.get(1)?))
}
fn replay(connection: &Connection, id: &str, fingerprint: &str) -> Result<Option<Value>> {
    let mut query = connection.prepare(
        "SELECT fingerprint,length(result),result FROM operations WHERE operation_id=?1",
    )?;
    let mut rows = query.query([id])?;
    let Some(row) = rows.next()? else {
        return Ok(None);
    };
    let previous: String = row.get(0)?;
    if previous != fingerprint {
        return Err(Error::Conflict);
    }
    let len: i64 = row.get(1)?;
    if len < 0 || len as usize > MAX_RECORD {
        return Err(Error::InvalidDatabase);
    }
    Ok(Some(parse(&row.get::<_, Vec<u8>>(2)?)?))
}
fn validate_schema(connection: &Connection, context: &DraftContext) -> Result<()> {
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
        .map(|(name, sql)| (name.to_string(), sql.to_string()))
        .collect::<Vec<_>>();
    expected.sort();
    if actual != expected {
        return Err(Error::InvalidDatabase);
    }
    let owner: (String, String) = connection.query_row(
        "SELECT account,actor FROM owner WHERE singleton=1",
        [],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    if owner != (context.account_id.clone(), context.actor_id.clone()) {
        return Err(Error::WrongOwner);
    }
    let owners: i64 = connection.query_row("SELECT count(*) FROM owner", [], |r| r.get(0))?;
    let clocks: i64 = connection.query_row("SELECT count(*) FROM clock", [], |r| r.get(0))?;
    if owners != 1 || clocks != 1 {
        return Err(Error::InvalidDatabase);
    }
    revision(connection)?;
    Ok(())
}
