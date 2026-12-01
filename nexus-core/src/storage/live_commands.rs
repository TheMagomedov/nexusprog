//! NXC1 owns logical composer generations and live producer commands. Consuming
//! one saved generation and creating its command/projection intent is one Rust
//! transaction. Postbox/NXJ1/NXH1/NXO1 remain separate recovery participants.
//! Native compatibility bytes retain unknown attributes verbatim; this module
//! does not claim independent codecs for those attributes or network delivery.
use super::messaging_drafts::private_file;
use crate::messaging::draft::{DraftContext, parse_command_json};
use rusqlite::{Connection, OpenFlags, OptionalExtension, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet};
use std::fs::{File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::time::Duration;

pub const APPLICATION_ID: i32 = 0x4e584331;
pub const SCHEMA_VERSION: u32 = 1;
pub const MAX_RECORD_BYTES: usize = 32 * 1024 * 1024;
const MAX_MEMBERS: usize = 200;
const MAX_MEDIA: usize = 4096;
const DDL: &[(&str, &str)] = &[
    (
        "owner",
        "CREATE TABLE owner (singleton INTEGER PRIMARY KEY CHECK(singleton=1), account TEXT NOT NULL, actor TEXT NOT NULL, source TEXT NOT NULL, epoch TEXT NOT NULL) STRICT",
    ),
    (
        "clock",
        "CREATE TABLE clock (singleton INTEGER PRIMARY KEY CHECK(singleton=1), revision INTEGER NOT NULL CHECK(revision>=0), sequence INTEGER NOT NULL CHECK(sequence>=0)) STRICT",
    ),
    (
        "drafts",
        "CREATE TABLE drafts (scope TEXT NOT NULL, editor TEXT NOT NULL, generation INTEGER NOT NULL CHECK(generation>=0), revision INTEGER UNIQUE NOT NULL CHECK(revision>0), payload BLOB NOT NULL, payload_hash TEXT NOT NULL, consumed_by TEXT UNIQUE, PRIMARY KEY(scope,editor,generation)) STRICT",
    ),
    (
        "heads",
        "CREATE TABLE heads (scope TEXT PRIMARY KEY NOT NULL, revision INTEGER UNIQUE NOT NULL REFERENCES drafts(revision)) STRICT",
    ),
    (
        "commands",
        "CREATE TABLE commands (operation_id TEXT PRIMARY KEY NOT NULL, sequence INTEGER UNIQUE NOT NULL CHECK(sequence>0), fingerprint TEXT NOT NULL, payload BLOB NOT NULL, payload_hash TEXT NOT NULL, receipt BLOB, receipt_hash TEXT) STRICT",
    ),
    (
        "members",
        "CREATE TABLE members (client_id TEXT PRIMARY KEY NOT NULL, operation_id TEXT NOT NULL REFERENCES commands(operation_id), ordinal INTEGER NOT NULL CHECK(ordinal>=0), random_id TEXT UNIQUE NOT NULL, native_id TEXT UNIQUE, cancelled_by TEXT REFERENCES commands(operation_id), UNIQUE(operation_id,ordinal)) STRICT",
    ),
    (
        "resources",
        "CREATE TABLE resources (resource_id TEXT PRIMARY KEY NOT NULL, digest TEXT NOT NULL, size INTEGER NOT NULL CHECK(size>=0), owned_path TEXT NOT NULL) STRICT",
    ),
    (
        "preparations",
        "CREATE TABLE preparations (operation_id TEXT PRIMARY KEY NOT NULL, fingerprint TEXT NOT NULL, payload BLOB NOT NULL, payload_hash TEXT NOT NULL) STRICT",
    ),
];
mod preparation;
pub use preparation::Prepare;

#[derive(Debug)]
pub enum Error {
    Storage(super::Error),
    Sqlite(rusqlite::Error),
    Io(std::io::Error),
    InvalidInput,
    InvalidDatabase,
    WrongOwner,
    WrongSource,
    Conflict,
    StaleDraft,
    AlreadyConsumed,
    NotFound,
    InvalidTransition,
    MissingMedia,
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
fn nullable<'de, D: serde::Deserializer<'de>, T: Deserialize<'de>>(
    d: D,
) -> std::result::Result<Option<T>, D::Error> {
    Option::<T>::deserialize(d)
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct Scope {
    #[serde(rename = "peerID")]
    pub peer_id: String,
    #[serde(rename = "threadID", deserialize_with = "nullable")]
    pub thread_id: Option<String>,
}
impl Scope {
    fn validate(&self) -> Result<()> {
        identifier(&self.peer_id)?;
        if let Some(t) = &self.thread_id {
            identifier(t)?;
        }
        Ok(())
    }
    fn key(&self) -> Result<String> {
        self.validate()?;
        Ok(hash(&encode(self)?))
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct DraftSave {
    pub scope: Scope,
    #[serde(rename = "editorID")]
    pub editor_id: String,
    pub generation: i64,
    #[serde(rename = "draftID")]
    pub draft_id: String,
    pub expected_revision: i64,
    pub snapshot_base64: String,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct DraftWitness {
    pub scope: Scope,
    #[serde(rename = "editorID")]
    pub editor_id: String,
    pub generation: i64,
    #[serde(rename = "draftID")]
    pub draft_id: String,
    pub revision: i64,
    pub snapshot_hash: String,
}
#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct SavedDraft {
    witness: DraftWitness,
    snapshot_base64: String,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub enum Kind {
    Send,
    Resend,
    Cancel,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub enum MemberKind {
    Message,
    Forward,
}
/// These fields govern ordered membership, stable identities and grouping.
/// Complete rich attributes/media/forward material stay in the versioned codec.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Member {
    pub kind: MemberKind,
    #[serde(rename = "destinationPeerID")]
    pub destination_peer_id: String,
    #[serde(rename = "destinationThreadID", deserialize_with = "nullable")]
    pub destination_thread_id: Option<String>,
    pub text: String,
    #[serde(deserialize_with = "nullable")]
    pub forward_source: Option<String>,
    #[serde(deserialize_with = "nullable")]
    pub group_key: Option<String>,
    pub entities: Vec<Entity>,
    #[serde(deserialize_with = "nullable")]
    pub reply: Option<Reply>,
    #[serde(deserialize_with = "nullable")]
    pub story_reply: Option<StoryReply>,
    pub options: SendOptions,
    pub media_references: Vec<MediaReference>,
    pub extensions: Vec<NativeExtension>,
}
impl Member {
    fn is_plain_text(&self) -> bool {
        self.kind == MemberKind::Message
            && !self.text.is_empty()
            && self.destination_thread_id.is_none()
            && self.forward_source.is_none()
            && self.group_key.is_none()
            && self.reply.is_none()
            && self.story_reply.is_none()
            && self.entities.is_empty()
            && self.media_references.is_empty()
            && !self.options.silent
            && self.options.schedule_time.is_none()
            && self.options.send_as_peer_id.is_none()
            && self.options.effect_id.is_none()
            && !self.options.forward_hide_names
            && !self.options.forward_hide_captions
            && self.extensions.len() <= 1
            && self.extensions.iter().all(|ext| {
                ext.codec == "postbox.attribute.v1"
                    && ext.type_name.rsplit('.').next() == Some("OutgoingMessageInfoAttribute")
            })
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Entity {
    pub offset: i32,
    pub length: i32,
    pub kind: String,
    #[serde(deserialize_with = "nullable")]
    pub data: Option<String>,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Quote {
    pub text: String,
    #[serde(deserialize_with = "nullable")]
    pub offset: Option<i32>,
    pub entities: Vec<Entity>,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Reply {
    #[serde(rename = "messageID")]
    pub message_id: String,
    #[serde(deserialize_with = "nullable")]
    pub quote: Option<Quote>,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct StoryReply {
    #[serde(rename = "peerID")]
    pub peer_id: String,
    pub id: i32,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SendOptions {
    pub silent: bool,
    #[serde(deserialize_with = "nullable")]
    pub schedule_time: Option<i32>,
    #[serde(rename = "sendAsPeerID", deserialize_with = "nullable")]
    pub send_as_peer_id: Option<String>,
    #[serde(rename = "effectID", deserialize_with = "nullable")]
    pub effect_id: Option<String>,
    pub forward_hide_names: bool,
    pub forward_hide_captions: bool,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct MediaReference {
    pub id: String,
    pub kind: String,
    #[serde(rename = "resourceIDs")]
    pub resource_ids: Vec<String>,
    #[serde(rename = "remoteResourceIDs")]
    pub remote_resource_ids: Vec<String>,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct NativeExtension {
    pub type_name: String,
    pub codec: String,
    pub bytes_base64: String,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Payload {
    pub codec: String,
    pub bytes_base64: String,
    pub messages: Vec<Member>,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Target {
    #[serde(rename = "operationID", deserialize_with = "nullable")]
    pub operation_id: Option<String>,
    #[serde(rename = "clientID", deserialize_with = "nullable")]
    pub client_id: Option<String>,
    #[serde(rename = "nativeID")]
    pub native_id: String,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct MediaSource {
    #[serde(rename = "resourceID")]
    pub resource_id: String,
    pub source_path: String,
    pub size: i64,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct MediaLease {
    #[serde(rename = "resourceID")]
    pub resource_id: String,
    pub owned_path: String,
    pub size: i64,
    pub sha256: String,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Admit {
    #[serde(rename = "operationID")]
    pub operation_id: String,
    pub kind: Kind,
    pub scope: Scope,
    #[serde(deserialize_with = "nullable")]
    pub draft: Option<DraftWitness>,
    #[serde(deserialize_with = "nullable")]
    pub consumption_projection_base64: Option<String>,
    #[serde(deserialize_with = "nullable")]
    pub preparation_fingerprint: Option<String>,
    pub payload: Payload,
    pub targets: Vec<Target>,
    pub media: Vec<MediaSource>,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ProjectionReceipt {
    #[serde(rename = "operationID")]
    pub operation_id: String,
    pub fingerprint: String,
    #[serde(rename = "nativeIDs")]
    pub native_ids: Vec<String>,
    pub disposition: ProjectionDisposition,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub enum ProjectionDisposition {
    Applied,
    Cancelled,
}
#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct StoredCommand {
    context: DraftContext,
    #[serde(rename = "sourceID")]
    source_id: String,
    source_epoch: String,
    sequence: i64,
    request: Admit,
    fingerprint: String,
    #[serde(rename = "clientIDs")]
    client_ids: Vec<String>,
    #[serde(rename = "randomIDs")]
    random_ids: Vec<String>,
    #[serde(rename = "groupIDs")]
    group_ids: BTreeMap<String, String>,
    leases: Vec<MediaLease>,
    #[serde(deserialize_with = "nullable")]
    resend_provenance: Option<super::native_outbox::ResendProvenance>,
}

pub struct LiveCommandRepository {
    connection: Connection,
    file: File,
    lock: super::OwnershipLock,
    path: PathBuf,
    lock_path: PathBuf,
    media_path: PathBuf,
    context: DraftContext,
    source: String,
    epoch: String,
    reload_required: bool,
    data_version: i64,
}
impl LiveCommandRepository {
    pub fn open(
        path: impl AsRef<Path>,
        context: DraftContext,
        source: String,
        epoch: String,
    ) -> Result<Self> {
        Self::open_checked(path, context, source, epoch, false)
    }
    pub fn open_checked(
        path: impl AsRef<Path>,
        context: DraftContext,
        source: String,
        epoch: String,
        require_existing: bool,
    ) -> Result<Self> {
        context.validate().map_err(|_| Error::InvalidInput)?;
        identifier(&source)?;
        identifier(&epoch)?;
        let path = path.as_ref();
        if !path.is_absolute() {
            return Err(super::Error::InvalidPath.into());
        }
        if require_existing && !path.try_exists()? {
            return Err(Error::Conflict);
        }
        reject_special(path)?;
        let file = private_file(path)?;
        super::verify_file_identity(path, &file)?;
        let path = std::fs::canonicalize(path)?;
        let lock_path = super::sibling(&path, ".nexus-owner.lock");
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
        super::verify_file_identity(&path, &file)?;
        super::preflight_sidecars_for(&path, &file, APPLICATION_ID, SCHEMA_VERSION)?;
        let mut connection = Connection::open_with_flags(
            &path,
            OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )?;
        super::verify_file_identity(&path, &file)?;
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
        if fresh && require_existing {
            return Err(Error::Conflict);
        }
        if !fresh {
            validate_schema(&connection, &context, &source, &epoch)?;
        }
        let journal: String =
            connection.query_row("PRAGMA journal_mode=DELETE", [], |r| r.get(0))?;
        if !journal.eq_ignore_ascii_case("delete") {
            return Err(Error::InvalidDatabase);
        }
        connection.execute_batch(
            "PRAGMA synchronous=EXTRA; PRAGMA secure_delete=ON; PRAGMA temp_store=MEMORY;",
        )?;
        if fresh {
            let tx = connection.transaction_with_behavior(TransactionBehavior::Immediate)?;
            for (_, ddl) in DDL {
                tx.execute_batch(ddl)?;
            }
            tx.execute(
                "INSERT INTO owner VALUES(1,?1,?2,?3,?4)",
                params![context.account_id, context.actor_id, source, epoch],
            )?;
            tx.execute("INSERT INTO clock VALUES(1,0,0)", [])?;
            tx.pragma_update(None, "application_id", APPLICATION_ID)?;
            tx.pragma_update(None, "user_version", SCHEMA_VERSION)?;
            tx.commit()?;
            file.sync_all()?;
            File::open(path.parent().ok_or(Error::InvalidInput)?)?.sync_all()?;
        }
        let media_path = super::sibling(&path, ".media");
        let data_version = connection.query_row("PRAGMA data_version", [], |r| r.get(0))?;
        let repository = Self {
            connection,
            file,
            lock,
            path,
            lock_path,
            media_path,
            context,
            source,
            epoch,
            reload_required: false,
            data_version,
        };
        repository.validate_records()?;
        Ok(repository)
    }
    pub fn requires_reload(&self) -> bool {
        self.reload_required
    }
    fn ready(&self) -> Result<()> {
        if self.reload_required {
            return Err(Error::ReloadRequired);
        }
        super::verify_file_identity(&self.path, &self.file)?;
        super::verify_file_identity(&self.lock_path, self.lock.file())?;
        let version: i64 = self
            .connection
            .query_row("PRAGMA data_version", [], |r| r.get(0))?;
        if version != self.data_version {
            return Err(Error::ReloadRequired);
        }
        let synchronous: i64 = self
            .connection
            .query_row("PRAGMA synchronous", [], |r| r.get(0))?;
        if synchronous != 3 {
            return Err(Error::InvalidDatabase);
        }
        Ok(())
    }
    fn finish<T>(&mut self, result: Result<T>) -> Result<T> {
        if matches!(
            &result,
            Err(Error::Storage(_) | Error::Io(_) | Error::Sqlite(_) | Error::InvalidDatabase)
        ) {
            self.reload_required = true;
        }
        result
    }
    pub fn reload(&mut self) -> Result<Value> {
        self.reload_required = false;
        let result = (|| {
            self.data_version = self
                .connection
                .query_row("PRAGMA data_version", [], |r| r.get(0))?;
            self.ready()?;
            validate_schema(&self.connection, &self.context, &self.source, &self.epoch)?;
            self.validate_records()?;
            self.status()
        })();
        if result.is_err() {
            self.reload_required = true;
        }
        result
    }
    pub fn status(&self) -> Result<Value> {
        self.ready()?;
        let (revision, sequence): (i64, i64) =
            self.connection
                .query_row("SELECT revision,sequence FROM clock", [], |r| {
                    Ok((r.get(0)?, r.get(1)?))
                })?;
        let pending: i64 = self.connection.query_row(
            "SELECT count(*) FROM commands WHERE receipt IS NULL",
            [],
            |r| r.get(0),
        )?;
        let preparation_count: i64 =
            self.connection
                .query_row("SELECT count(*) FROM preparations", [], |r| r.get(0))?;
        Ok(
            json!({"authority":"rust-live-command-owner","networkAuthorized":false,"revision":revision,"sequence":sequence,"pendingCount":pending,"preparationCount":preparation_count}),
        )
    }
    pub fn draft_current(&mut self, scope: &Scope) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            let key = scope.key()?;
            current_draft(&self.connection, &key)
        })();
        self.finish(result)
    }
    pub fn draft_save(&mut self, request: &DraftSave) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            request.scope.validate()?;
            identifier(&request.editor_id)?;
            identifier(&request.draft_id)?;
            if request.generation < 0 || request.expected_revision < 0 {
                return Err(Error::InvalidInput);
            }
            let snapshot = decode_base64(&request.snapshot_base64)?;
            let key = request.scope.key()?;
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            if let Some((saved, _)) = find_draft(&tx, &key, &request.editor_id, request.generation)?
            {
                if saved.witness.draft_id != request.draft_id
                    || saved.snapshot_base64 != request.snapshot_base64
                {
                    return Err(Error::Conflict);
                }
                return Ok(
                    json!({"witness":saved.witness,"current":current_draft(&tx,&key)?,"replayed":true}),
                );
            }
            let head = current_draft(&tx, &key)?;
            if head["revision"].as_i64() != Some(request.expected_revision) {
                return Err(Error::StaleDraft);
            }
            if let Some(h) = head["head"].as_object() {
                if h["editorID"] == request.editor_id {
                    if h["generation"]
                        .as_i64()
                        .is_none_or(|g| g >= request.generation)
                        || h["draftID"] != request.draft_id
                    {
                        return Err(Error::StaleDraft);
                    }
                } else {
                    let seen: bool = tx.query_row(
                        "SELECT EXISTS(SELECT 1 FROM drafts WHERE scope=?1 AND editor=?2)",
                        params![key, request.editor_id],
                        |r| r.get(0),
                    )?;
                    if seen {
                        return Err(Error::StaleDraft);
                    }
                }
            }
            let previous: i64 = tx.query_row("SELECT revision FROM clock", [], |r| r.get(0))?;
            let revision = previous.checked_add(1).ok_or(Error::InvalidTransition)?;
            let saved = SavedDraft {
                witness: DraftWitness {
                    scope: request.scope.clone(),
                    editor_id: request.editor_id.clone(),
                    generation: request.generation,
                    draft_id: request.draft_id.clone(),
                    revision,
                    snapshot_hash: hash(&snapshot),
                },
                snapshot_base64: request.snapshot_base64.clone(),
            };
            let bytes = encode(&saved)?;
            tx.execute(
                "INSERT INTO drafts VALUES(?1,?2,?3,?4,?5,?6,NULL)",
                params![
                    key,
                    request.editor_id,
                    request.generation,
                    revision,
                    bytes,
                    hash(&bytes)
                ],
            )?;
            tx.execute("INSERT INTO heads VALUES(?1,?2) ON CONFLICT(scope) DO UPDATE SET revision=excluded.revision",params![key,revision])?;
            tx.execute("UPDATE clock SET revision=?1", [revision])?;
            let current = current_draft(&tx, &key)?;
            tx.commit()?;
            Ok(json!({"witness":saved.witness,"current":current,"replayed":false}))
        })();
        self.finish(result)
    }
    pub fn admit(&mut self, request: &Admit) -> Result<Value> {
        self.admit_inner(request, None)
    }
    pub fn admit_resend(
        &mut self,
        request: &Admit,
        outbox: &mut super::native_outbox::NativeOutboxRepository,
    ) -> Result<Value> {
        if request.kind != Kind::Resend {
            return Err(Error::InvalidInput);
        }
        self.ready()?;
        // An exact replay does not depend on a new native snapshot or on the
        // continued existence of the old source. Original provenance is kept.
        if read_command(&self.connection, &request.operation_id)?.is_some() {
            return self.admit_inner(request, None);
        }
        let ids = request
            .targets
            .iter()
            .map(|t| t.native_id.clone())
            .collect::<Vec<_>>();
        let provenance = outbox
            .resend_provenance(&ids)
            .map_err(|_| Error::InvalidTransition)?;
        if provenance.context != self.context
            || provenance.source_id != self.source
            || provenance.source_epoch != self.epoch
        {
            return Err(Error::WrongSource);
        }
        self.admit_inner(request, Some(provenance))
    }
    fn admit_inner(
        &mut self,
        request: &Admit,
        resend_provenance: Option<super::native_outbox::ResendProvenance>,
    ) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            validate_admit(request)?;
            let fingerprint = fingerprint(&self.context, &self.source, &self.epoch, request)?;
            if let Some(command) = read_command(&self.connection, &request.operation_id)? {
                if command.fingerprint != fingerprint {
                    return Err(Error::Conflict);
                }
                verify_leases(&self.media_path, &command.leases)?;
                return command_value(&self.connection, &command, true);
            }
            if (request.kind == Kind::Resend) != resend_provenance.is_some() {
                return Err(Error::InvalidTransition);
            }
            // Files become durable before the transaction can consume a draft.
            // Orphaned verified files after rollback are retained, never reused
            // as proof of consumption. No cache/command GC runs in this phase.
            let leases = stage_media(&self.media_path, &request.media)?;
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            register_resources(&tx, &leases)?;
            preparation::validate_command_preparation(&tx, request)?;
            if let Some(witness) = &request.draft {
                let (draft, consumed) = find_draft(
                    &tx,
                    &witness.scope.key()?,
                    &witness.editor_id,
                    witness.generation,
                )?
                .ok_or(Error::StaleDraft)?;
                if &draft.witness != witness {
                    return Err(Error::StaleDraft);
                }
                if consumed.is_some() {
                    return Err(Error::AlreadyConsumed);
                }
            }
            validate_targets(&tx, request)?;
            let previous: i64 = tx.query_row("SELECT sequence FROM clock", [], |r| r.get(0))?;
            let sequence = previous.checked_add(1).ok_or(Error::InvalidTransition)?;
            let (client_ids, random_ids, group_ids) =
                identities(&self.context, &self.source, &self.epoch, request)?;
            let command = StoredCommand {
                context: self.context.clone(),
                source_id: self.source.clone(),
                source_epoch: self.epoch.clone(),
                sequence,
                request: request.clone(),
                fingerprint,
                client_ids,
                random_ids,
                group_ids,
                leases,
                resend_provenance,
            };
            let bytes = encode(&command)?;
            tx.execute(
                "INSERT INTO commands VALUES(?1,?2,?3,?4,?5,NULL,NULL)",
                params![
                    request.operation_id,
                    sequence,
                    command.fingerprint,
                    bytes,
                    hash(&bytes)
                ],
            )?;
            for (ordinal, (client, random)) in command
                .client_ids
                .iter()
                .zip(&command.random_ids)
                .enumerate()
            {
                tx.execute(
                    "INSERT INTO members VALUES(?1,?2,?3,?4,NULL,NULL)",
                    params![client, request.operation_id, ordinal as i64, random],
                )?;
            }
            if let Some(w) = &request.draft {
                if tx.execute(
                    "UPDATE drafts SET consumed_by=?1 WHERE revision=?2 AND consumed_by IS NULL",
                    params![request.operation_id, w.revision],
                )? != 1
                {
                    return Err(Error::AlreadyConsumed);
                }
            }
            if request.kind == Kind::Cancel {
                for target in &request.targets {
                    if let Some(client) = &target.client_id {
                        tx.execute("UPDATE members SET cancelled_by=COALESCE(cancelled_by,?1) WHERE client_id=?2",params![request.operation_id,client])?;
                    }
                }
            }
            tx.execute("UPDATE clock SET sequence=?1", [sequence])?;
            let result = command_value(&tx, &command, false)?;
            tx.commit()?;
            Ok(result)
        })();
        self.finish(result)
    }
    pub fn command(&mut self, operation_id: &str) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            identifier(operation_id)?;
            let command = read_command(&self.connection, operation_id)?.ok_or(Error::NotFound)?;
            verify_leases(&self.media_path, &command.leases)?;
            command_value(&self.connection, &command, true)
        })();
        self.finish(result)
    }
    pub fn pending(&mut self) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            let mut statement=self.connection.prepare("SELECT operation_id FROM commands WHERE receipt IS NULL ORDER BY sequence LIMIT 201")?;
            let ids = statement
                .query_map([], |r| r.get::<_, String>(0))?
                .collect::<std::result::Result<Vec<_>, _>>()?;
            let mut commands = Vec::new();
            let mut size = 0;
            let mut next_sequence = None;
            for id in ids {
                let c = read_command(&self.connection, &id)?.ok_or(Error::InvalidDatabase)?;
                verify_leases(&self.media_path, &c.leases)?;
                let v = command_value(&self.connection, &c, true)?;
                let entry_size = v.to_string().len();
                if commands.len() == 200
                    || (!commands.is_empty() && size + entry_size > 64 * 1024 * 1024)
                {
                    next_sequence = Some(c.sequence);
                    break;
                }
                size += entry_size;
                commands.push(v);
            }
            Ok(json!({"commands":commands,"nextSequence":next_sequence}))
        })();
        self.finish(result)
    }
    pub fn projected(&mut self, receipt: &ProjectionReceipt) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            identifier(&receipt.operation_id)?;
            let tx = self
                .connection
                .transaction_with_behavior(TransactionBehavior::Immediate)?;
            let command = read_command(&tx, &receipt.operation_id)?.ok_or(Error::NotFound)?;
            if receipt.fingerprint != command.fingerprint {
                return Err(Error::Conflict);
            }
            validate_projection(&tx, &command, receipt)?;
            let mut ids = BTreeSet::new();
            for id in &receipt.native_ids {
                identifier(id)?;
                if !ids.insert(id) {
                    return Err(Error::InvalidInput);
                }
            }
            if let Some(old) = read_receipt(&tx, &receipt.operation_id)? {
                if old != *receipt {
                    return Err(Error::Conflict);
                }
                return command_value(&tx, &command, true);
            }
            for (client, native) in command.client_ids.iter().zip(&receipt.native_ids) {
                tx.execute(
                    "UPDATE members SET native_id=?1 WHERE client_id=?2",
                    params![native, client],
                )?;
            }
            let bytes = encode(receipt)?;
            tx.execute(
                "UPDATE commands SET receipt=?1,receipt_hash=?2 WHERE operation_id=?3",
                params![bytes, hash(&bytes), receipt.operation_id],
            )?;
            let value = command_value(&tx, &command, false)?;
            tx.commit()?;
            Ok(value)
        })();
        self.finish(result)
    }
    /// Called by the native authority before P12's separate dispatch admission.
    /// This only gates producer identity/cancellation; it never grants transport.
    pub fn dispatch_check(&mut self, native_id: &str) -> Result<Value> {
        self.dispatch_check_with_record(native_id, None)
    }

    pub fn dispatch_check_with_record(
        &mut self,
        native_id: &str,
        record: Option<&super::native_history::DispatchHistoryRecord>,
    ) -> Result<Value> {
        let result = (|| {
            self.ready()?;
            identifier(native_id)?;
            let member: Option<(String, String, Option<String>)> = self
                .connection
                .query_row(
                    "SELECT operation_id,client_id,cancelled_by FROM members WHERE native_id=?1",
                    [native_id],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                )
                .optional()?;
            if let Some((operation, kind)) = terminal_target(
                &self.connection,
                native_id,
                member.as_ref().map(|m| m.1.as_str()),
            )? {
                return Ok(
                    json!({"owned":true,"eligible":false,"operationID":operation,"clientID":member.as_ref().map(|m|&m.1),"reason":if kind==Kind::Cancel {"cancelled"}else{"superseded"}}),
                );
            }
            let Some((op, client, cancelled)) = member else {
                return Ok(
                    json!({"owned":false,"eligible":false,"operationID":null,"clientID":null,"reason":"unowned"}),
                );
            };
            let command = read_command(&self.connection, &op)?.ok_or(Error::InvalidDatabase)?;
            verify_leases(&self.media_path, &command.leases)?;
            let reconciled = resend_lineage_eligible(&self.connection, &command)?;
            let receipt = read_receipt(&self.connection, &op)?;
            let eligible = cancelled.is_none() && reconciled && receipt.is_some();
            if let (true, Some(record), Some(receipt)) = (eligible, record, &receipt) {
                let index = command
                    .client_ids
                    .iter()
                    .position(|id| id == &client)
                    .ok_or(Error::InvalidDatabase)?;
                if receipt.native_ids.get(index).map(String::as_str) != Some(native_id)
                    || command.context != self.context
                    || command.source_id != self.source
                    || command.source_epoch != self.epoch
                {
                    return Err(Error::InvalidDatabase);
                }
                let member = command
                    .request
                    .payload
                    .messages
                    .get(index)
                    .ok_or(Error::InvalidDatabase)?;
                let identity = if member.is_plain_text() && command.leases.is_empty() {
                    record
                        .pending_text_nonces(native_id)
                        .map_err(|_| Error::InvalidInput)?
                } else {
                    None
                };
                if let Some(identity) = identity {
                    let nonce = command
                        .random_ids
                        .get(index)
                        .ok_or(Error::InvalidDatabase)?;
                    let matched = identity
                        .matches(canonical_i64(nonce).map_err(|_| Error::InvalidDatabase)?)
                        && native_id
                            .split_once(':')
                            .is_some_and(|(peer, _)| peer == command.request.scope.peer_id);
                    return Ok(
                        json!({"owned":true,"eligible":matched,"operationID":op,"clientID":client,
                        "reason":if matched {"projected_text_identity"} else {"projection_identity_mismatch"}}),
                    );
                }
            }
            Ok(
                json!({"owned":true,"eligible":eligible,"operationID":op,"clientID":client,"reason":if cancelled.is_some() { "cancelled" } else if !reconciled { "requires_reconciliation" } else if eligible { "projected" } else { "projection_pending" }}),
            )
        })();
        self.finish(result)
    }
    fn validate_records(&self) -> Result<()> {
        let (revision, sequence): (i64, i64) =
            self.connection
                .query_row("SELECT revision,sequence FROM clock", [], |r| {
                    Ok((r.get(0)?, r.get(1)?))
                })?;
        let (drafts, commands): (i64, i64) = self.connection.query_row(
            "SELECT (SELECT count(*) FROM drafts),(SELECT count(*) FROM commands)",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        if revision != drafts || sequence != commands {
            return Err(Error::InvalidDatabase);
        }
        let mut s = self
            .connection
            .prepare("SELECT revision FROM drafts ORDER BY revision")?;
        let revisions = s
            .query_map([], |r| r.get::<_, i64>(0))?
            .collect::<std::result::Result<Vec<_>, _>>()?;
        for (i, r) in revisions.into_iter().enumerate() {
            if r != i as i64 + 1 {
                return Err(Error::InvalidDatabase);
            }
            let (d, consumed) = draft_by_revision(&self.connection, r)?;
            if let Some(op) = consumed {
                let c = read_command(&self.connection, &op)?.ok_or(Error::InvalidDatabase)?;
                if c.request.draft.as_ref() != Some(&d.witness) {
                    return Err(Error::InvalidDatabase);
                }
            }
        }
        let mut s = self
            .connection
            .prepare("SELECT operation_id FROM commands ORDER BY sequence")?;
        let ids = s
            .query_map([], |r| r.get::<_, String>(0))?
            .collect::<std::result::Result<Vec<_>, _>>()?;
        let mut resources = self
            .connection
            .prepare("SELECT resource_id FROM resources")?
            .query_map([], |r| r.get::<_, String>(0))?
            .collect::<std::result::Result<BTreeSet<_>, _>>()?;
        for (i, id) in ids.into_iter().enumerate() {
            let c = read_command(&self.connection, &id)?.ok_or(Error::InvalidDatabase)?;
            if c.sequence != i as i64 + 1
                || c.context != self.context
                || c.source_id != self.source
                || c.source_epoch != self.epoch
            {
                return Err(Error::InvalidDatabase);
            }
            verify_leases(&self.media_path, &c.leases)?;
            for lease in &c.leases {
                resources.remove(&lease.resource_id);
            }
            if let Some(w) = &c.request.draft {
                let (d, consumed) = draft_by_revision(&self.connection, w.revision)?;
                if &d.witness != w || consumed.as_deref() != Some(id.as_str()) {
                    return Err(Error::InvalidDatabase);
                }
            }
            validate_members(&self.connection, &c)?;
            validate_owned_targets(&self.connection, &c)?;
            // A missing cancellation flag is corruption too. Derive expected
            // ownership from immutable commands rather than trusting flags.
            if c.request.kind == Kind::Cancel {
                for target in &c.request.targets {
                    if let Some(client) = &target.client_id {
                        let cancelled: Option<String> = self.connection.query_row(
                            "SELECT cancelled_by FROM members WHERE client_id=?1",
                            [client],
                            |r| r.get(0),
                        )?;
                        let earliest:String=self.connection.query_row("SELECT operation_id FROM commands WHERE operation_id=?1 OR operation_id=?2 ORDER BY sequence LIMIT 1",params![cancelled.as_deref().ok_or(Error::InvalidDatabase)?,id],|r|r.get(0))?;
                        if earliest != cancelled.ok_or(Error::InvalidDatabase)? {
                            return Err(Error::InvalidDatabase);
                        }
                    }
                }
            }
        }
        for resource in preparation::validate_preparations(
            &self.connection,
            &self.context,
            &self.source,
            &self.epoch,
            &self.media_path,
        )? {
            resources.remove(&resource);
        }
        if !resources.is_empty() {
            return Err(Error::InvalidDatabase);
        }
        let wrong_heads:bool=self.connection.query_row("SELECT EXISTS(SELECT 1 FROM heads h JOIN drafts d ON d.revision=h.revision WHERE h.scope!=d.scope OR h.revision!=(SELECT max(revision) FROM drafts WHERE scope=h.scope)) OR EXISTS(SELECT 1 FROM drafts d WHERE NOT EXISTS(SELECT 1 FROM heads h WHERE h.scope=d.scope))",[],|r|r.get(0))?;
        if wrong_heads {
            return Err(Error::InvalidDatabase);
        }
        Ok(())
    }
}

pub fn parse<T: for<'de> Deserialize<'de>>(bytes: &[u8]) -> Result<T> {
    if bytes.len() > MAX_RECORD_BYTES {
        return Err(Error::InvalidInput);
    }
    serde_json::from_value(parse_command_json(bytes).map_err(|_| Error::InvalidInput)?)
        .map_err(|_| Error::InvalidInput)
}
fn encode<T: Serialize>(value: &T) -> Result<Vec<u8>> {
    let b = serde_json::to_vec(value).map_err(|_| Error::InvalidInput)?;
    if b.len() > MAX_RECORD_BYTES {
        return Err(Error::InvalidInput);
    }
    Ok(b)
}
fn hash(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}
fn identifier(s: &str) -> Result<()> {
    if s.is_empty() || s.len() > 4096 || s.chars().any(char::is_control) {
        Err(Error::InvalidInput)
    } else {
        Ok(())
    }
}
fn is_hash(s: &str) -> bool {
    s.len() == 64
        && s.bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}
fn fingerprint(
    context: &DraftContext,
    source: &str,
    epoch: &str,
    request: &Admit,
) -> Result<String> {
    Ok(hash(&encode(&json!([
        "NXC1.command.v1",
        context,
        source,
        epoch,
        request
    ]))?))
}
type Identities = (Vec<String>, Vec<String>, BTreeMap<String, String>);
fn identities(context: &DraftContext, source: &str, epoch: &str, r: &Admit) -> Result<Identities> {
    let seed = encode(&json!([
        "NXC1.identity.v1",
        context,
        source,
        epoch,
        r.operation_id
    ]))?;
    let mut clients = Vec::new();
    let mut randoms = Vec::new();
    let mut groups = BTreeMap::new();
    for (i, m) in r.payload.messages.iter().enumerate() {
        let digest = hash(&encode(&json!([seed, "client", i]))?);
        clients.push(digest.clone());
        randoms.push(decimal_id(&digest)?);
        if let Some(group) = &m.group_key {
            if !groups.contains_key(group) {
                let digest = hash(&encode(&json!([seed, "group", group]))?);
                groups.insert(group.clone(), decimal_id(&digest)?);
            }
        }
    }
    Ok((clients, randoms, groups))
}
fn decimal_id(digest: &str) -> Result<String> {
    let n =
        u64::from_str_radix(&digest[..16], 16).map_err(|_| Error::InvalidInput)? & i64::MAX as u64;
    Ok(n.max(1).to_string())
}
fn validate_admit(r: &Admit) -> Result<()> {
    identifier(&r.operation_id)?;
    r.scope.validate()?;
    if r.preparation_fingerprint
        .as_ref()
        .is_some_and(|s| !is_hash(s))
    {
        return Err(Error::InvalidInput);
    }
    if r.payload.codec != "nexus.native.projection.v1"
        || r.payload.messages.len() > MAX_MEMBERS
        || r.targets.len() > MAX_MEMBERS
        || r.media.len() > MAX_MEDIA
    {
        return Err(Error::InvalidInput);
    }
    let payload = decode_base64(&r.payload.bytes_base64)?;
    match r.kind {
        Kind::Send
            if r.payload.messages.is_empty() || !r.targets.is_empty() || payload.is_empty() =>
        {
            return Err(Error::InvalidInput);
        }
        Kind::Resend
            if r.payload.messages.is_empty()
                || r.targets.is_empty()
                || payload.is_empty()
                || r.draft.is_some() =>
        {
            return Err(Error::InvalidInput);
        }
        Kind::Cancel
            if !r.payload.messages.is_empty()
                || r.targets.is_empty()
                || !r.media.is_empty()
                || r.draft.is_some() =>
        {
            return Err(Error::InvalidInput);
        }
        _ => {}
    }
    if let Some(w) = &r.draft {
        if w.scope != r.scope || w.generation < 0 || w.revision < 1 || !is_hash(&w.snapshot_hash) {
            return Err(Error::InvalidInput);
        }
        identifier(&w.editor_id)?;
        identifier(&w.draft_id)?;
    }
    match (&r.draft, &r.consumption_projection_base64) {
        (Some(_), Some(projection)) => {
            decode_base64(projection)?;
        }
        (None, None) => {}
        _ => return Err(Error::InvalidInput),
    }
    for m in &r.payload.messages {
        canonical_i64(&m.destination_peer_id)?;
        if m.destination_peer_id != r.scope.peer_id {
            return Err(Error::InvalidInput);
        }
        if let Some(thread) = &m.destination_thread_id {
            canonical_i64(thread)?;
        }
        if m.text.len() > 1024 * 1024 {
            return Err(Error::InvalidInput);
        }
        match (&m.kind, &m.forward_source) {
            (MemberKind::Message, None) => {}
            (MemberKind::Forward, Some(s)) => identifier(s)?,
            _ => return Err(Error::InvalidInput),
        }
        if let Some(g) = &m.group_key {
            identifier(g)?;
        }
        validate_entities(&m.text, &m.entities)?;
        if let Some(reply) = &m.reply {
            identifier(&reply.message_id)?;
            if let Some(quote) = &reply.quote {
                if quote.offset.is_some_and(|n| n < 0) {
                    return Err(Error::InvalidInput);
                }
                validate_entities(&quote.text, &quote.entities)?;
            }
        }
        if let Some(story) = &m.story_reply {
            identifier(&story.peer_id)?;
            if story.id < 0 {
                return Err(Error::InvalidInput);
            }
        }
        if let Some(peer) = &m.options.send_as_peer_id {
            identifier(peer)?;
        }
        if let Some(effect) = &m.options.effect_id {
            identifier(effect)?;
        }
        if m.media_references.len() > MAX_MEDIA || m.extensions.len() > 1024 {
            return Err(Error::InvalidInput);
        }
        for reference in &m.media_references {
            identifier(&reference.id)?;
            identifier(&reference.kind)?;
            if reference.resource_ids.len() + reference.remote_resource_ids.len() > MAX_MEDIA {
                return Err(Error::InvalidInput);
            }
            for resource in &reference.resource_ids {
                identifier(resource)?;
                if !r.media.iter().any(|m| &m.resource_id == resource)
                    || reference.remote_resource_ids.contains(resource)
                {
                    return Err(Error::MissingMedia);
                }
            }
            for remote in &reference.remote_resource_ids {
                identifier(remote)?;
            }
        }
        for extension in &m.extensions {
            identifier(&extension.type_name)?;
            if extension.codec != "postbox.attribute.v1" {
                return Err(Error::InvalidInput);
            }
            decode_base64(&extension.bytes_base64)?;
        }
    }
    let mut target_ids = BTreeSet::new();
    for t in &r.targets {
        if !t.native_id.is_empty() {
            identifier(&t.native_id)?;
        }
        if !target_ids.insert((&t.operation_id, &t.client_id, &t.native_id)) {
            return Err(Error::InvalidInput);
        }
        match (&t.operation_id, &t.client_id) {
            (None, None) if !t.native_id.is_empty() => {}
            (Some(o), Some(c)) => {
                identifier(o)?;
                if !is_hash(c) {
                    return Err(Error::InvalidInput);
                }
            }
            _ => return Err(Error::InvalidInput),
        }
    }
    let mut media_ids = BTreeSet::new();
    for m in &r.media {
        identifier(&m.resource_id)?;
        if !media_ids.insert(&m.resource_id)
            || !Path::new(&m.source_path).is_absolute()
            || m.size < 0
        {
            return Err(Error::InvalidInput);
        }
    }
    encode(r)?;
    Ok(())
}
fn validate_entities(text: &str, entities: &[Entity]) -> Result<()> {
    if text.len() > 1024 * 1024 || entities.len() > 65536 {
        return Err(Error::InvalidInput);
    }
    let length = text.encode_utf16().count();
    let mut boundaries = BTreeSet::from([0]);
    let mut offset = 0usize;
    for scalar in text.chars() {
        offset += scalar.len_utf16();
        boundaries.insert(offset);
    }
    for entity in entities {
        identifier(&entity.kind)?;
        if entity.offset < 0
            || entity.length < 0
            || (entity.offset as usize).saturating_add(entity.length as usize) > length
            || !boundaries.contains(&(entity.offset as usize))
            || !boundaries.contains(&(entity.offset as usize + entity.length as usize))
            || entity.data.as_ref().is_some_and(|d| d.len() > 1024 * 1024)
        {
            return Err(Error::InvalidInput);
        }
    }
    Ok(())
}
fn canonical_i64(value: &str) -> Result<i64> {
    let number = value.parse::<i64>().map_err(|_| Error::InvalidInput)?;
    if number.to_string() != value {
        return Err(Error::InvalidInput);
    }
    Ok(number)
}
fn terminal_target(
    c: &Connection,
    native_id: &str,
    client_id: Option<&str>,
) -> Result<Option<(String, Kind)>> {
    let mut s=c.prepare("SELECT operation_id FROM commands WHERE json_extract(CAST(payload AS TEXT),'$.request.kind') IN ('cancel','resend') ORDER BY sequence")?;
    let ids = s
        .query_map([], |r| r.get::<_, String>(0))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    for id in ids {
        let command = read_command(c, &id)?.ok_or(Error::InvalidDatabase)?;
        if command.request.targets.iter().any(|t| {
            t.native_id == native_id || (client_id.is_some() && t.client_id.as_deref() == client_id)
        }) {
            return Ok(Some((id, command.request.kind)));
        }
    }
    Ok(None)
}
fn find_draft(
    c: &Connection,
    key: &str,
    editor: &str,
    generation: i64,
) -> Result<Option<(SavedDraft, Option<String>)>> {
    let revision: Option<i64> = c
        .query_row(
            "SELECT revision FROM drafts WHERE scope=?1 AND editor=?2 AND generation=?3",
            params![key, editor, generation],
            |r| r.get(0),
        )
        .optional()?;
    revision.map(|r| draft_by_revision(c, r)).transpose()
}
fn draft_by_revision(c: &Connection, revision: i64) -> Result<(SavedDraft, Option<String>)> {
    let (scope,editor,generation,bytes,digest,consumed):(String,String,i64,Vec<u8>,String,Option<String>)=c.query_row("SELECT scope,editor,generation,payload,payload_hash,consumed_by FROM drafts WHERE revision=?1",[revision],|r|Ok((r.get(0)?,r.get(1)?,r.get(2)?,r.get(3)?,r.get(4)?,r.get(5)?)))?;
    if hash(&bytes) != digest {
        return Err(Error::InvalidDatabase);
    }
    let d: SavedDraft = parse(&bytes).map_err(|_| Error::InvalidDatabase)?;
    if d.witness.revision != revision
        || d.witness.scope.key()? != scope
        || d.witness.editor_id != editor
        || d.witness.generation != generation
        || d.witness.snapshot_hash != hash(&decode_base64(&d.snapshot_base64)?)
    {
        return Err(Error::InvalidDatabase);
    }
    Ok((d, consumed))
}
fn current_draft(c: &Connection, key: &str) -> Result<Value> {
    let revision: Option<i64> = c
        .query_row("SELECT revision FROM heads WHERE scope=?1", [key], |r| {
            r.get(0)
        })
        .optional()?;
    if let Some(revision) = revision {
        let (d, consumed) = draft_by_revision(c, revision)?;
        let projection = consumed
            .as_ref()
            .map(|op| {
                read_command(c, op)?
                    .ok_or(Error::InvalidDatabase)
                    .map(|command| command.request.consumption_projection_base64)
            })
            .transpose()?
            .flatten();
        Ok(
            json!({"revision":revision,"head":d.witness,"snapshotBase64":d.snapshot_base64,"consumptionProjectionBase64":projection,"consumed":consumed.is_some(),"consumedBy":consumed}),
        )
    } else {
        Ok(
            json!({"revision":0,"head":null,"snapshotBase64":null,"consumptionProjectionBase64":null,"consumed":false,"consumedBy":null}),
        )
    }
}
fn read_command(c: &Connection, id: &str) -> Result<Option<StoredCommand>> {
    let row: Option<(i64, String, Vec<u8>, String)> = c
        .query_row(
            "SELECT sequence,fingerprint,payload,payload_hash FROM commands WHERE operation_id=?1",
            [id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
        )
        .optional()?;
    let Some((sequence, fp, bytes, digest)) = row else {
        return Ok(None);
    };
    if hash(&bytes) != digest {
        return Err(Error::InvalidDatabase);
    }
    let command: StoredCommand = parse(&bytes).map_err(|_| Error::InvalidDatabase)?;
    validate_admit(&command.request).map_err(|_| Error::InvalidDatabase)?;
    let (clients, randoms, groups) = identities(
        &command.context,
        &command.source_id,
        &command.source_epoch,
        &command.request,
    )?;
    if command.sequence != sequence
        || command.request.operation_id != id
        || command.fingerprint != fp
        || fingerprint(
            &command.context,
            &command.source_id,
            &command.source_epoch,
            &command.request,
        )? != fp
        || command.client_ids != clients
        || command.random_ids != randoms
        || command.group_ids != groups
        || command.leases.len() != command.request.media.len()
    {
        return Err(Error::InvalidDatabase);
    }
    for (m, l) in command.request.media.iter().zip(&command.leases) {
        if m.resource_id != l.resource_id || m.size != l.size || !is_hash(&l.sha256) {
            return Err(Error::InvalidDatabase);
        }
        let resource: Option<(String, i64, String)> = c
            .query_row(
                "SELECT digest,size,owned_path FROM resources WHERE resource_id=?1",
                [&l.resource_id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .optional()?;
        if resource != Some((l.sha256.clone(), l.size, l.owned_path.clone())) {
            return Err(Error::InvalidDatabase);
        }
    }
    preparation::validate_command_preparation(c, &command.request)
        .map_err(|_| Error::InvalidDatabase)?;
    match (&command.request.kind, &command.resend_provenance) {
        (Kind::Resend, Some(p)) => {
            if p.context != command.context
                || p.source_id != command.source_id
                || p.source_epoch != command.source_epoch
                || p.targets.iter().map(|t| &t.native_id).ne(command
                    .request
                    .targets
                    .iter()
                    .map(|t| &t.native_id))
            {
                return Err(Error::InvalidDatabase);
            }
            p.validate().map_err(|_| Error::InvalidDatabase)?;
        }
        (Kind::Resend, None) | (_, Some(_)) => return Err(Error::InvalidDatabase),
        (_, None) => {}
    }
    Ok(Some(command))
}
fn read_receipt(c: &Connection, id: &str) -> Result<Option<ProjectionReceipt>> {
    let (bytes, digest): (Option<Vec<u8>>, Option<String>) = c.query_row(
        "SELECT receipt,receipt_hash FROM commands WHERE operation_id=?1",
        [id],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    match (bytes, digest) {
        (None, None) => Ok(None),
        (Some(b), Some(h)) if hash(&b) == h => {
            parse(&b).map(Some).map_err(|_| Error::InvalidDatabase)
        }
        _ => Err(Error::InvalidDatabase),
    }
}
fn command_value(c: &Connection, command: &StoredCommand, replayed: bool) -> Result<Value> {
    let receipt = read_receipt(c, &command.request.operation_id)?;
    let mut s=c.prepare("SELECT client_id FROM members WHERE operation_id=?1 AND cancelled_by IS NOT NULL ORDER BY ordinal")?;
    let cancelled = s
        .query_map([&command.request.operation_id], |r| r.get::<_, String>(0))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    Ok(
        json!({"operationID":command.request.operation_id,"sequence":command.sequence,"kind":command.request.kind,"scope":command.request.scope,"draft":command.request.draft,"consumptionProjectionBase64":command.request.consumption_projection_base64,"preparationFingerprint":command.request.preparation_fingerprint,"payload":command.request.payload,"targets":command.request.targets,"fingerprint":command.fingerprint,"clientIDs":command.client_ids,"randomIDs":command.random_ids,"groupIDs":command.group_ids,"leases":command.leases,"resendProvenance":command.resend_provenance,"projectionState":if receipt.is_some(){"projected"}else{"pending"},"receipt":receipt,"cancelled":!command.client_ids.is_empty()&&cancelled.len()==command.client_ids.len(),"cancelledClientIDs":cancelled,"replayed":replayed,"networkAuthorized":false}),
    )
}
fn validate_targets(c: &Connection, r: &Admit) -> Result<()> {
    for t in &r.targets {
        if t.native_id.is_empty() {
            if r.kind != Kind::Cancel {
                return Err(Error::InvalidInput);
            }
            let (op, native): (String, Option<String>) = c.query_row(
                "SELECT operation_id,native_id FROM members WHERE client_id=?1",
                [t.client_id.as_deref().ok_or(Error::InvalidInput)?],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )?;
            let original = read_command(c, &op)?.ok_or(Error::InvalidDatabase)?;
            if t.operation_id.as_deref() != Some(op.as_str())
                || native.is_some()
                || original.request.scope != r.scope
            {
                return Err(Error::Conflict);
            }
            continue;
        }
        let member: Option<(String, String)> = c
            .query_row(
                "SELECT operation_id,client_id FROM members WHERE native_id=?1",
                [&t.native_id],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .optional()?;
        match (&t.operation_id, &t.client_id, member) {
            (Some(op), Some(client), Some((a, b))) if op == &a && client == &b => {
                let original = read_command(c, op)?.ok_or(Error::InvalidDatabase)?;
                if original.request.scope != r.scope {
                    return Err(Error::Conflict);
                }
            }
            (None, None, None) => {}
            _ => return Err(Error::Conflict),
        }
    }
    Ok(())
}
fn validate_owned_targets(c: &Connection, command: &StoredCommand) -> Result<()> {
    for target in &command.request.targets {
        if let (Some(op), Some(client)) = (&target.operation_id, &target.client_id) {
            let original = read_command(c, op)?.ok_or(Error::InvalidDatabase)?;
            if original.sequence >= command.sequence
                || original.context != command.context
                || original.source_id != command.source_id
                || original.source_epoch != command.source_epoch
                || original.request.scope != command.request.scope
            {
                return Err(Error::InvalidDatabase);
            }
            let ordinal = original
                .client_ids
                .iter()
                .position(|id| id == client)
                .ok_or(Error::InvalidDatabase)?;
            if !target.native_id.is_empty()
                && read_receipt(c, op)?
                    .is_none_or(|r| r.native_ids.get(ordinal) != Some(&target.native_id))
            {
                return Err(Error::InvalidDatabase);
            }
        }
    }
    Ok(())
}
fn resend_lineage_eligible(c: &Connection, command: &StoredCommand) -> Result<bool> {
    let mut pending = vec![command.clone()];
    let mut visited = BTreeSet::new();
    while let Some(current) = pending.pop() {
        if !visited.insert(current.request.operation_id.clone()) {
            continue;
        }
        if current
            .resend_provenance
            .as_ref()
            .is_some_and(|p| p.targets.iter().any(|t| !t.never_dispatched))
        {
            return Ok(false);
        }
        if current.request.kind == Kind::Resend {
            validate_owned_targets(c, &current)?;
            for target in &current.request.targets {
                if let Some(op) = &target.operation_id {
                    pending.push(read_command(c, op)?.ok_or(Error::InvalidDatabase)?);
                }
            }
        }
    }
    Ok(true)
}
fn validate_members(c: &Connection, command: &StoredCommand) -> Result<()> {
    let receipt = read_receipt(c, &command.request.operation_id)?;
    if let Some(r) = &receipt {
        if r.operation_id != command.request.operation_id || r.fingerprint != command.fingerprint {
            return Err(Error::InvalidDatabase);
        }
        validate_projection(c, command, r).map_err(|_| Error::InvalidDatabase)?;
    }
    let mut s=c.prepare("SELECT client_id,random_id,native_id,cancelled_by FROM members WHERE operation_id=?1 ORDER BY ordinal")?;
    let rows = s
        .query_map([&command.request.operation_id], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, Option<String>>(2)?,
                r.get::<_, Option<String>>(3)?,
            ))
        })?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    if rows.len() != command.client_ids.len() {
        return Err(Error::InvalidDatabase);
    }
    for (i, (client, random, native, cancel)) in rows.into_iter().enumerate() {
        if client != command.client_ids[i]
            || random != command.random_ids[i]
            || native.as_ref() != receipt.as_ref().and_then(|r| r.native_ids.get(i))
        {
            return Err(Error::InvalidDatabase);
        }
        if let Some(op) = cancel {
            let cancellation = read_command(c, &op)?.ok_or(Error::InvalidDatabase)?;
            if cancellation.request.kind != Kind::Cancel
                || !cancellation.request.targets.iter().any(|t| {
                    t.client_id.as_deref() == Some(client.as_str())
                        && t.operation_id.as_deref() == Some(command.request.operation_id.as_str())
                        && (t.native_id.is_empty()
                            || t.native_id == native.clone().unwrap_or_default())
                })
            {
                return Err(Error::InvalidDatabase);
            }
        }
    }
    Ok(())
}
fn validate_projection(
    c: &Connection,
    command: &StoredCommand,
    receipt: &ProjectionReceipt,
) -> Result<()> {
    match receipt.disposition {
        ProjectionDisposition::Applied if receipt.native_ids.len() == command.client_ids.len() => {
            Ok(())
        }
        ProjectionDisposition::Cancelled
            if receipt.native_ids.is_empty() && !command.client_ids.is_empty() =>
        {
            let all_cancelled:bool=c.query_row("SELECT NOT EXISTS(SELECT 1 FROM members WHERE operation_id=?1 AND cancelled_by IS NULL)",[&command.request.operation_id],|r|r.get(0))?;
            if all_cancelled {
                Ok(())
            } else {
                Err(Error::InvalidTransition)
            }
        }
        _ => Err(Error::Conflict),
    }
}
fn validate_schema(
    c: &Connection,
    context: &DraftContext,
    source: &str,
    epoch: &str,
) -> Result<()> {
    let app: i32 = c.query_row("PRAGMA application_id", [], |r| r.get(0))?;
    let version: u32 = c.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    if app != APPLICATION_ID {
        return Err(super::Error::ForeignDatabase.into());
    }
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
    let (owners, clocks): (i64, i64) = c.query_row(
        "SELECT (SELECT count(*) FROM owner),(SELECT count(*) FROM clock)",
        [],
        |r| Ok((r.get(0)?, r.get(1)?)),
    )?;
    if owners != 1 || clocks != 1 {
        return Err(Error::InvalidDatabase);
    }
    let (a, b, s, e): (String, String, String, String) =
        c.query_row("SELECT account,actor,source,epoch FROM owner", [], |r| {
            Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?))
        })?;
    if a != context.account_id || b != context.actor_id {
        return Err(Error::WrongOwner);
    }
    if s != source || e != epoch {
        return Err(Error::WrongSource);
    }
    let oversized:bool=c.query_row("SELECT EXISTS(SELECT 1 FROM drafts WHERE length(payload)>?1) OR EXISTS(SELECT 1 FROM commands WHERE length(payload)>?1 OR length(receipt)>65536)",[MAX_RECORD_BYTES as i64],|r|r.get(0))?;
    let check: String = c.query_row("PRAGMA quick_check", [], |r| r.get(0))?;
    if oversized
        || check != "ok"
        || c.prepare("PRAGMA foreign_key_check")?
            .query([])?
            .next()?
            .is_some()
    {
        return Err(Error::InvalidDatabase);
    }
    Ok(())
}
fn reject_special(path: &Path) -> Result<()> {
    match std::fs::symlink_metadata(path) {
        Ok(m) if !m.is_file() || m.file_type().is_symlink() => {
            Err(super::Error::InvalidPath.into())
        }
        Ok(_) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(e.into()),
    }
}
fn media_directory(path: &Path) -> Result<()> {
    match std::fs::symlink_metadata(path) {
        Ok(m) if m.is_dir() && !m.file_type().is_symlink() => Ok(()),
        Ok(_) => Err(Error::MissingMedia),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            let mut builder = std::fs::DirBuilder::new();
            #[cfg(unix)]
            {
                use std::os::unix::fs::DirBuilderExt;
                builder.mode(0o700);
            }
            builder.create(path)?;
            File::open(path.parent().ok_or(Error::InvalidInput)?)?.sync_all()?;
            Ok(())
        }
        Err(e) => Err(e.into()),
    }
}
fn register_resources(c: &Connection, leases: &[MediaLease]) -> Result<()> {
    for lease in leases {
        let previous: Option<(String, i64, String)> = c
            .query_row(
                "SELECT digest,size,owned_path FROM resources WHERE resource_id=?1",
                [&lease.resource_id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .optional()?;
        match previous {
            Some((digest, size, path))
                if digest == lease.sha256 && size == lease.size && path == lease.owned_path => {}
            Some(_) => return Err(Error::Conflict),
            None => {
                c.execute(
                    "INSERT INTO resources VALUES(?1,?2,?3,?4)",
                    params![
                        lease.resource_id,
                        lease.sha256,
                        lease.size,
                        lease.owned_path
                    ],
                )?;
            }
        }
    }
    Ok(())
}
fn stage_media(directory: &Path, sources: &[MediaSource]) -> Result<Vec<MediaLease>> {
    if sources.is_empty() {
        return Ok(Vec::new());
    }
    media_directory(directory)?;
    let mut leases = Vec::new();
    for source in sources {
        let path = Path::new(&source.source_path);
        reject_special(path)?;
        let mut input = File::open(path).map_err(|e| {
            if e.kind() == std::io::ErrorKind::NotFound {
                Error::MissingMedia
            } else {
                Error::Io(e)
            }
        })?;
        super::verify_file_identity(path, &input)?;
        let original = input.metadata()?;
        if !original.is_file() || original.len() != source.size as u64 {
            return Err(Error::MissingMedia);
        }
        let nonce = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_err(|_| Error::InvalidInput)?
            .as_nanos();
        static STAGE_SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let sequence = STAGE_SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let temporary = directory.join(format!(".stage-{nonce}-{sequence}"));
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut output = options.open(&temporary)?;
        let staged = (|| {
            let (size, digest) = copy_hash(&mut input, Some(&mut output))?;
            if size != source.size as u64 {
                return Err(Error::MissingMedia);
            }
            input.seek(SeekFrom::Start(0))?;
            let (second_size, second_digest) = copy_hash(&mut input, None)?;
            super::verify_file_identity(path, &input)?;
            if second_size != size
                || second_digest != digest
                || input.metadata()?.len() != original.len()
            {
                return Err(Error::MissingMedia);
            }
            output.sync_all()?;
            let owned = directory.join(&digest);
            match std::fs::symlink_metadata(&owned) {
                Ok(_) => verify_media_file(&owned, size, &digest)?,
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
                    std::fs::hard_link(&temporary, &owned)?;
                }
                Err(e) => return Err(e.into()),
            }
            File::open(directory)?.sync_all()?;
            Ok(MediaLease {
                resource_id: source.resource_id.clone(),
                owned_path: owned.to_str().ok_or(Error::InvalidInput)?.into(),
                size: source.size,
                sha256: digest,
            })
        })();
        let cleanup = std::fs::remove_file(&temporary);
        let lease = staged?;
        cleanup?;
        File::open(directory)?.sync_all()?;
        leases.push(lease);
    }
    Ok(leases)
}
fn copy_hash(input: &mut File, mut output: Option<&mut File>) -> Result<(u64, String)> {
    let mut digest = Sha256::new();
    let mut size = 0u64;
    let mut buffer = [0u8; 65536];
    loop {
        let n = input.read(&mut buffer)?;
        if n == 0 {
            break;
        }
        size = size.checked_add(n as u64).ok_or(Error::InvalidInput)?;
        digest.update(&buffer[..n]);
        if let Some(out) = output.as_mut() {
            out.write_all(&buffer[..n])?;
        }
    }
    Ok((size, format!("{:x}", digest.finalize())))
}
fn verify_media_file(path: &Path, size: u64, digest: &str) -> Result<()> {
    reject_special(path)?;
    let mut file = File::open(path).map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            Error::MissingMedia
        } else {
            Error::Io(e)
        }
    })?;
    super::verify_file_identity(path, &file)?;
    if !file.metadata()?.is_file() || file.metadata()?.len() != size {
        return Err(Error::MissingMedia);
    }
    let (actual_size, actual_digest) = copy_hash(&mut file, None)?;
    if actual_size != size || actual_digest != digest {
        return Err(Error::MissingMedia);
    }
    super::verify_file_identity(path, &file)?;
    Ok(())
}
fn verify_leases(directory: &Path, leases: &[MediaLease]) -> Result<()> {
    if !leases.is_empty() {
        let m = std::fs::symlink_metadata(directory).map_err(|_| Error::MissingMedia)?;
        if !m.is_dir() || m.file_type().is_symlink() {
            return Err(Error::MissingMedia);
        }
    }
    for lease in leases {
        if lease.size < 0
            || !is_hash(&lease.sha256)
            || Path::new(&lease.owned_path) != directory.join(&lease.sha256)
        {
            return Err(Error::InvalidDatabase);
        }
        verify_media_file(
            Path::new(&lease.owned_path),
            lease.size as u64,
            &lease.sha256,
        )?;
    }
    Ok(())
}
fn decode_base64(value: &str) -> Result<Vec<u8>> {
    if value.len() > MAX_RECORD_BYTES || value.len() % 4 != 0 {
        return Err(Error::InvalidInput);
    }
    fn digit(b: u8) -> Result<u8> {
        match b {
            b'A'..=b'Z' => Ok(b - b'A'),
            b'a'..=b'z' => Ok(b - b'a' + 26),
            b'0'..=b'9' => Ok(b - b'0' + 52),
            b'+' => Ok(62),
            b'/' => Ok(63),
            _ => Err(Error::InvalidInput),
        }
    }
    let mut bytes = Vec::with_capacity(value.len() / 4 * 3);
    for p in value.as_bytes().chunks_exact(4) {
        let a = digit(p[0])?;
        let b = digit(p[1])?;
        bytes.push(a << 2 | b >> 4);
        if p[2] != b'=' {
            let c = digit(p[2])?;
            bytes.push(b << 4 | c >> 2);
            if p[3] != b'=' {
                let d = digit(p[3])?;
                bytes.push(c << 6 | d);
            }
        } else if p[3] != b'=' {
            return Err(Error::InvalidInput);
        }
    }
    if super::native_outbox::encode_base64(&bytes) != value {
        return Err(Error::InvalidInput);
    }
    Ok(bytes)
}

#[cfg(test)]
mod tests;
