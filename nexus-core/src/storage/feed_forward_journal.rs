//! Per-recipient progress for one explicit forwarding gesture. An uncertain target
//! keeps its first operation and client message IDs while the other chats settle.
use super::{Error as StorageError, SqliteStore};
use crate::messaging::operation_receipt::canonical_uuid;
use crate::outbox::AccountId;
use crate::server::feed::interaction::{self, Activity, Intent};
use rusqlite::{Connection, TransactionBehavior, params};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

#[derive(Debug)]
pub enum Error {
    Storage(StorageError),
    Invalid,
    Conflict,
    WrongAccount,
    Corrupt,
}
impl From<StorageError> for Error {
    fn from(v: StorageError) -> Self {
        Self::Storage(v)
    }
}
type Result<T> = std::result::Result<T, Error>;
const SLOT: &str = "nexus-feed-forwards-v1";

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    Stage {
        batch: String,
        intents: Vec<Value>,
    },
    Batch {
        batch: String,
    },
    Source {
        post: String,
        comment: Option<String>,
    },
    Inbox {
        after: Option<String>,
        limit: usize,
    },
    Pending {
        after: Option<String>,
        limit: usize,
    },
    Advance {
        batch: String,
        operation: String,
        expected_state: String,
        activity: Activity,
    },
    CancelReady {
        batch: String,
    },
    Acknowledge {
        batch: String,
    },
}

#[derive(Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
enum Outcome {
    Cancelled,
    Rejected,
    Created { message: String },
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Row {
    operation: String,
    chat: String,
    client: String,
    intent: Option<Value>,
    state: Option<String>,
    outcome: Option<Outcome>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Batch {
    digest: String,
    rows: Vec<Row>,
    acknowledged: bool,
}

fn operation(id: &str) -> bool {
    id.strip_prefix("feed:").is_some_and(canonical_uuid)
}
fn digest(intents: &[&Value]) -> Result<String> {
    serde_json::to_vec(intents)
        .map(|data| format!("{:x}", Sha256::digest(data)))
        .map_err(|_| Error::Invalid)
}
fn typed(row: &Value, account: &str) -> Result<Intent> {
    if row["account"] != account || row["change"]["kind"] != "forward" {
        return Err(Error::Invalid);
    }
    serde_json::from_value(row.clone()).map_err(|_| Error::Invalid)
}

fn load(db: &Connection, key: &str) -> Result<Option<Value>> {
    let owner = AccountId::new(SLOT).map_err(|_| Error::Invalid)?;
    let Some(snapshot) = super::read_snapshot(db, &owner, key)? else {
        return Ok(None);
    };
    if snapshot.version.schema != 1 {
        return Err(Error::Corrupt);
    }
    serde_json::from_slice(&snapshot.bytes)
        .map(Some)
        .map_err(|_| Error::Corrupt)
}

// All callers hold an immediate SQLite transaction. Existing rows can only
// advance within the expected schema. Index rows are always insert-only.
fn put(db: &Connection, key: &str, value: &Value, insert: bool) -> Result<()> {
    let bytes = serde_json::to_vec(value).map_err(|_| Error::Corrupt)?;
    let sql = if insert {
        "INSERT INTO snapshots(account,namespace,schema_version,revision,payload) VALUES(?1,?2,1,1,?3)
        ON CONFLICT(account,namespace) DO NOTHING"
    } else {
        "UPDATE snapshots SET revision=revision+1,payload=?3 WHERE account=?1 AND namespace=?2 AND schema_version=1 AND revision<9223372036854775807"
    };
    if db
        .execute(sql, params![SLOT, key, bytes])
        .map_err(StorageError::from)?
        != 1
    {
        return Err(Error::Conflict);
    }
    Ok(())
}

impl Batch {
    fn check(&self, account: &str) -> Result<()> {
        if self.rows.is_empty()
            || self.rows.len() > 200
            || self.digest.len() != 64
            || !self
                .digest
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
        {
            return Err(Error::Corrupt);
        }
        let mut originals = Vec::new();
        let mut operations = BTreeSet::new();
        let mut clients = BTreeSet::new();
        let mut chats = BTreeSet::new();
        for row in &self.rows {
            if !operation(&row.operation)
                || !canonical_uuid(&row.chat)
                || !canonical_uuid(&row.client)
                || !operations.insert(&row.operation)
                || !clients.insert(&row.client)
                || !chats.insert(&row.chat)
                || matches!(&row.outcome, Some(Outcome::Created { message }) if !canonical_uuid(message))
            {
                return Err(Error::Corrupt);
            }
            if self.acknowledged {
                if row.intent.is_some() || row.state.is_some() || row.outcome.is_none() {
                    return Err(Error::Corrupt);
                }
                continue;
            }
            let intent = row.intent.as_ref().ok_or(Error::Corrupt)?;
            if intent["operation"] != row.operation
                || intent["change"]["chat"] != row.chat
                || intent["change"]["client"] != row.client
            {
                return Err(Error::Corrupt);
            }
            let decision = interaction::apply(
                &typed(intent, account)?,
                Some(row.state.as_deref().ok_or(Error::Corrupt)?),
                Activity::Inspect,
            )
            .ok_or(Error::Corrupt)?;
            let effect = json!(decision)["effect"].clone();
            let valid = match (&row.outcome, effect["kind"].as_str()) {
                (Some(Outcome::Created { message }), Some("settled_forward")) => {
                    effect["message"] == *message
                }
                (Some(Outcome::Rejected), Some("rejected"))
                | (Some(Outcome::Cancelled), Some("ready")) => true,
                (None, Some(name)) => !matches!(name, "settled_forward" | "rejected"),
                _ => false,
            };
            if !valid {
                return Err(Error::Corrupt);
            }
            originals.push(intent);
        }
        if !self.acknowledged && digest(&originals)? != self.digest {
            return Err(Error::Corrupt);
        }
        Ok(())
    }
}
fn batch(db: &Connection, account: &str, id: &str) -> Result<Option<Batch>> {
    if !canonical_uuid(id) {
        return Err(Error::Invalid);
    }
    let Some(raw) = load(db, &format!("batch.{id}"))? else {
        return Ok(None);
    };
    let b: Batch = serde_json::from_value(raw).map_err(|_| Error::Corrupt)?;
    b.check(account)?;
    Ok(Some(b))
}
// Keep an explicitly sent selection available if the app stops after the last
// server confirmation but before the person sees or dismisses the result.
fn source_key(post: &str, comment: Option<&str>) -> Result<String> {
    if !canonical_uuid(post) || comment.is_some_and(|id| !canonical_uuid(id)) {
        return Err(Error::Invalid);
    }
    Ok(match comment {
        Some(id) => format!("source.{post}.{id}"),
        None => format!("source.{post}"),
    })
}
fn intent_source(intent: &Value) -> Result<String> {
    let source = &intent["change"]["source"];
    let comment = match source["kind"].as_str() {
        Some("feed_post") => None,
        Some("feed_comment") => Some(source["comment_id"].as_str().ok_or(Error::Invalid)?),
        _ => return Err(Error::Invalid),
    };
    source_key(intent["post"].as_str().ok_or(Error::Invalid)?, comment)
}
fn current_source(db: &Connection, account: &str, key: &str) -> Result<Value> {
    let Some(value) = load(db, key)? else {
        return Ok(json!({"batch_id":null,"batch":null}));
    };
    let id = value.as_str().ok_or(Error::Corrupt)?;
    let b = batch(db, account, id)?.ok_or(Error::Corrupt)?;
    if b.acknowledged
        || b.rows.iter().any(|row| {
            row.intent
                .as_ref()
                .and_then(|i| intent_source(i).ok())
                .as_deref()
                != Some(key)
        })
    {
        return Err(Error::Corrupt);
    }
    Ok(json!({"batch_id":id,"batch":b}))
}
fn remove_index(db: &Connection, key: &str, expected_batch: &str) -> Result<()> {
    let expected = serde_json::to_vec(expected_batch).map_err(|_| Error::Corrupt)?;
    let removed = db.execute(
        "DELETE FROM snapshots WHERE account=?1 AND namespace=?2 AND schema_version=1 AND payload=?3",
        params![SLOT,key,expected],
    ).map_err(StorageError::from)?;
    if removed == 1 {
        Ok(())
    } else {
        Err(Error::Corrupt)
    }
}
fn remove_pending(db: &Connection, operation: &str, id: &str) -> Result<()> {
    let suffix = operation.strip_prefix("feed:").ok_or(Error::Corrupt)?;
    remove_index(db, &format!("pending.{suffix}"), id)
}

fn cancel_ready(db: &Connection, account: &str, id: &str) -> Result<Value> {
    let mut b = batch(db, account, id)?.ok_or(Error::Conflict)?;
    let mut changed = false;
    for row in &mut b.rows {
        if row.outcome.is_some() {
            continue;
        }
        let intent = typed(row.intent.as_ref().ok_or(Error::Corrupt)?, account)?;
        let decision = interaction::apply(&intent, row.state.as_deref(), Activity::Inspect)
            .ok_or(Error::Corrupt)?;
        if decision.ready_for_dispatch() {
            remove_pending(db, &row.operation, id)?;
            row.outcome = Some(Outcome::Cancelled);
            changed = true;
        }
    }
    if changed {
        put(db, &format!("batch.{id}"), &json!(b), false)?;
    }
    Ok(json!({"batch":b}))
}

fn stage(db: &Connection, account: &str, id: String, intents: Vec<Value>) -> Result<Value> {
    if !(1..=200).contains(&intents.len()) {
        return Err(Error::Invalid);
    }
    let fingerprint = digest(&intents.iter().collect::<Vec<_>>())?;
    if let Some(b) = batch(db, account, &id)? {
        if b.digest != fingerprint {
            return Err(Error::Conflict);
        }
        return Ok(json!(b));
    }
    let first = &intents[0];
    let key = intent_source(first)?;
    put(db, &key, &json!(id), true)?;
    if intents.iter().any(|i| {
        i["post"] != first["post"]
            || i["change"]["source"] != first["change"]["source"]
            || i["change"]["commentary"] != first["change"]["commentary"]
    }) {
        return Err(Error::Invalid);
    }
    let mut chats = BTreeSet::new();
    let mut rows = Vec::with_capacity(intents.len());
    for intent in intents {
        let state = interaction::apply(&typed(&intent, account)?, None, Activity::Stage)
            .ok_or(Error::Invalid)?
            .state;
        let change = &intent["change"];
        let chat = change["chat"].as_str().ok_or(Error::Invalid)?.to_owned();
        if !chats.insert(chat.clone()) {
            return Err(Error::Conflict);
        }
        let client = change["client"].as_str().ok_or(Error::Invalid)?.to_owned();
        let op = intent["operation"]
            .as_str()
            .ok_or(Error::Invalid)?
            .to_owned();
        let suffix = op.strip_prefix("feed:").ok_or(Error::Invalid)?;
        // Only identifiers enter global indexes. A conflicting later target rolls back the entire batch.
        for key in [
            format!("op.{suffix}"),
            format!("client.{client}"),
            format!("pending.{suffix}"),
        ] {
            put(db, &key, &json!(id), true)?;
        }
        rows.push(Row {
            chat,
            client,
            operation: op,
            intent: Some(intent),
            state: Some(state),
            outcome: None,
        });
    }
    put(db, &format!("inbox.{id}"), &json!(&id), true)?;
    let b = json!(Batch {
        digest: fingerprint,
        rows,
        acknowledged: false
    });
    put(db, &format!("batch.{id}"), &b, true)?;
    Ok(b)
}

fn pending(db: &Connection, account: &str, after: Option<String>, limit: usize) -> Result<Value> {
    if !(1..=100).contains(&limit) || after.as_deref().is_some_and(|id| !operation(id)) {
        return Err(Error::Invalid);
    }
    let start = format!(
        "pending.{}",
        after
            .as_deref()
            .and_then(|id| id.strip_prefix("feed:"))
            .unwrap_or("")
    );
    let mut stmt = db
        .prepare(
            "SELECT namespace,payload,schema_version FROM snapshots
         WHERE account=?1 AND namespace>?2 AND namespace<'pending/'
         ORDER BY namespace LIMIT ?3",
        )
        .map_err(StorageError::from)?;
    let mut records = stmt
        .query(params![SLOT, start, limit as i64])
        .map_err(StorageError::from)?;
    let mut loaded = BTreeMap::new();
    let mut result = Vec::new();
    while let Some(record) = records.next().map_err(StorageError::from)? {
        let key: String = record.get(0).map_err(StorageError::from)?;
        let bytes: Vec<u8> = record.get(1).map_err(StorageError::from)?;
        let schema: u32 = record.get(2).map_err(StorageError::from)?;
        if schema != 1 || bytes.len() != 38 {
            return Err(Error::Corrupt);
        }
        let id: String = serde_json::from_slice(&bytes).map_err(|_| Error::Corrupt)?;
        let op = format!(
            "feed:{}",
            key.strip_prefix("pending.").ok_or(Error::Corrupt)?
        );
        if !loaded.contains_key(&id) {
            loaded.insert(id.clone(), batch(db, account, &id)?.ok_or(Error::Corrupt)?);
        }
        let b = loaded.get(&id).ok_or(Error::Corrupt)?;
        let row = b
            .rows
            .iter()
            .find(|r| r.operation == op && r.outcome.is_none())
            .ok_or(Error::Corrupt)?;
        result.push(json!({"batch":id,"row":row}));
    }
    Ok(json!({"rows":result}))
}

// Keep only identifiers and outcomes in the summary even if the original
// Feed item is no longer visible to this account.
fn inbox(db: &Connection, account: &str, after: Option<String>, limit: usize) -> Result<Value> {
    if !(1..=100).contains(&limit) || after.as_deref().is_some_and(|id| !canonical_uuid(id)) {
        return Err(Error::Invalid);
    }
    let start = format!("inbox.{}", after.as_deref().unwrap_or(""));
    let mut stmt = db.prepare(
        "SELECT namespace FROM snapshots WHERE account=?1 AND namespace>?2 AND namespace<'inbox/'
         ORDER BY namespace LIMIT ?3"
    ).map_err(StorageError::from)?;
    let records = stmt
        .query_map(params![SLOT, start, limit as i64], |r| {
            r.get::<_, String>(0)
        })
        .map_err(StorageError::from)?;
    let mut summaries = Vec::new();
    for record in records {
        let key = record.map_err(StorageError::from)?;
        let id = key.strip_prefix("inbox.").ok_or(Error::Corrupt)?;
        if load(db, &key)?.and_then(|v| v.as_str().map(|s| s == id)) != Some(true) {
            return Err(Error::Corrupt);
        }
        let b = batch(db, account, id)?.ok_or(Error::Corrupt)?;
        if b.acknowledged {
            return Err(Error::Corrupt);
        }
        let mut rows = Vec::with_capacity(b.rows.len());
        for row in &b.rows {
            let phase = match &row.outcome {
                Some(Outcome::Created { .. }) => "settled_forward",
                Some(Outcome::Cancelled) => "cancelled",
                Some(Outcome::Rejected) => "rejected",
                None => {
                    let intent = typed(row.intent.as_ref().ok_or(Error::Corrupt)?, account)?;
                    interaction::apply(&intent, row.state.as_deref(), Activity::Inspect)
                        .and_then(|decision| decision.pending_forward_phase())
                        .ok_or(Error::Corrupt)?
                }
            };
            rows.push(
                json!({"operation":row.operation,"chat":row.chat,"client":row.client,
                             "phase":phase,"outcome":row.outcome}),
            );
        }
        summaries.push(json!({"batch_id":id,"rows":rows}));
    }
    Ok(json!({"batches":summaries}))
}

pub fn execute(path: &Path, account: &str, command: Command) -> Result<Value> {
    if !path.is_absolute() || !canonical_uuid(account) {
        return Err(Error::Invalid);
    }
    let mut store = SqliteStore::open(path)?;
    let tx = store
        .connection
        .transaction_with_behavior(TransactionBehavior::Immediate)
        .map_err(StorageError::from)?;
    match load(&tx, "owner")? {
        Some(id) if id != account => return Err(Error::WrongAccount),
        None => {
            let orphaned: bool = tx
                .query_row(
                    "SELECT EXISTS(SELECT 1 FROM snapshots WHERE account=?1)",
                    [SLOT],
                    |row| row.get(0),
                )
                .map_err(StorageError::from)?;
            if orphaned {
                return Err(Error::Corrupt);
            }
            if matches!(command, Command::Stage { .. }) {
                put(&tx, "owner", &json!(account), true)?;
            }
        }
        _ => (),
    }
    let result = match command {
        Command::Stage { batch: id, intents } => stage(&tx, account, id, intents)?,
        Command::Batch { batch: id } => json!({"batch":batch(&tx,account,&id)?}),
        Command::Pending { after, limit } => pending(&tx, account, after, limit)?,
        Command::Inbox { after, limit } => inbox(&tx, account, after, limit)?,
        Command::Source { post, comment } => {
            current_source(&tx, account, &source_key(&post, comment.as_deref())?)?
        }
        Command::Advance {
            batch: id,
            operation: op,
            expected_state,
            activity,
        } => {
            let mut b = batch(&tx, account, &id)?.ok_or(Error::Conflict)?;
            if b.acknowledged {
                return Err(Error::Conflict);
            }
            let row = b
                .rows
                .iter_mut()
                .find(|r| r.operation == op)
                .ok_or(Error::Conflict)?;
            if row.state.as_deref() != Some(&expected_state) || row.outcome.is_some() {
                return Err(Error::Conflict);
            }
            let intent = typed(row.intent.as_ref().ok_or(Error::Corrupt)?, account)?;
            let decision = interaction::apply(&intent, row.state.as_deref(), activity)
                .ok_or(Error::Invalid)?;
            let effect = json!(decision)["effect"].clone();
            let kind = effect["kind"].as_str().ok_or(Error::Corrupt)?;
            let changed = decision.state != expected_state;
            if kind == "post_forward" && !changed {
                return Err(Error::Conflict);
            }
            row.state = Some(decision.state);
            row.outcome = match kind {
                "settled_forward" => Some(Outcome::Created {
                    message: effect["message"].as_str().ok_or(Error::Corrupt)?.into(),
                }),
                "rejected" => Some(Outcome::Rejected),
                _ => None,
            };
            if row.outcome.is_some() {
                remove_pending(&tx, &op, &id)?;
            }
            let result = json!({"row":row,"effect":effect});
            if changed {
                put(&tx, &format!("batch.{id}"), &json!(b), false)?;
            }
            result
        }
        Command::CancelReady { batch: id } => cancel_ready(&tx, account, &id)?,
        Command::Acknowledge { batch: id } => {
            let mut b = batch(&tx, account, &id)?.ok_or(Error::Conflict)?;
            if !b.acknowledged {
                if !b.rows.iter().all(|r| r.outcome.is_some()) {
                    return Err(Error::Conflict);
                }
                let key = intent_source(b.rows[0].intent.as_ref().ok_or(Error::Corrupt)?)?;
                remove_index(&tx, &key, &id)?;
                remove_index(&tx, &format!("inbox.{id}"), &id)?;
                for r in &mut b.rows {
                    r.intent = None;
                    r.state = None;
                }
                b.acknowledged = true;
                put(&tx, &format!("batch.{id}"), &json!(b), false)?;
            }
            json!(b)
        }
    };
    tx.commit().map_err(StorageError::from)?;
    Ok(result)
}
