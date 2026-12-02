//! A signed-in user's post editor and its outstanding server operations share
//! one Rust SQLite commit. The local draft identity is never a server post ID.
use super::{Error as StorageError, SqliteStore};
use crate::messaging::operation_receipt::canonical_uuid;
use crate::outbox::AccountId;
use crate::server::feed::interaction::{self, Activity, Intent};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::path::Path;

const NAMESPACE: &str = "nexus.feed.server.posts";
const PAYLOAD_LIMIT: usize = 2 * 1024 * 1024;

#[derive(Debug)]
pub enum Error {
    Storage(StorageError),
    Invalid,
    Conflict,
    WrongAccount,
    Corrupt,
}
impl From<StorageError> for Error {
    fn from(error: StorageError) -> Self {
        Self::Storage(error)
    }
}
type Result<T> = std::result::Result<T, Error>;

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    Open {
        new_id: String,
        new_revision: String,
    },
    Save {
        id: String,
        revision: String,
        new_revision: String,
        new_id: Option<String>,
        payload: String,
    },
    Discard {
        id: String,
        revision: String,
        new_id: String,
        new_revision: String,
    },
    Stage {
        intent: Value,
    },
    Find {
        operation: String,
    },
    Pending {
        after: Option<String>,
        limit: usize,
    },
    Advance {
        operation: String,
        expected_state: String,
        activity: Activity,
        new_id: String,
        new_revision: String,
    },
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Draft {
    id: String,
    revision: String,
    payload: Option<String>,
}
impl Draft {
    fn empty(id: String, revision: String) -> Result<Self> {
        if !canonical_uuid(&id) || !canonical_uuid(&revision) {
            return Err(Error::Invalid);
        }
        Ok(Self {
            id,
            revision,
            payload: None,
        })
    }

    fn check(&self, id: &str, revision: &str) -> Result<()> {
        if self.id != id || self.revision != revision {
            return Err(Error::Conflict);
        }
        Ok(())
    }

    fn contents(payload: &str, id: &str) -> Result<Value> {
        if payload.len() > PAYLOAD_LIMIT {
            return Err(Error::Invalid);
        }
        let mut value: Value = serde_json::from_str(payload).map_err(|_| Error::Invalid)?;
        let stored_id = value
            .as_object_mut()
            .and_then(|object| object.remove("id"))
            .ok_or(Error::Invalid)?;
        if !stored_id
            .as_str()
            .is_some_and(|s| s.eq_ignore_ascii_case(id))
        {
            return Err(Error::Invalid);
        }
        Ok(value)
    }

    fn matches(&self, change: &Value) -> Result<bool> {
        let Some(payload) = &self.payload else {
            return Ok(false);
        };
        let draft = Self::contents(payload, &self.id)?;
        let known = [
            "kind",
            "category",
            "title",
            "body",
            "tags",
            "media",
            "community",
            "poll",
        ];
        if draft
            .as_object()
            .is_none_or(|fields| fields.keys().any(|key| !known.contains(&key.as_str())))
        {
            return Ok(false);
        }
        Ok(draft["kind"] == change["post_kind"]
            && draft["category"] == change["category"]
            && draft["tags"] == change["tags"]
            && draft["title"] == change["title"]
            && draft["body"] == change["body"]["text"]
            && draft["media"].as_array().is_some_and(Vec::is_empty)
            && draft["community"].is_null()
            && draft["poll"].is_null()
            && change["body"]["entities"]
                .as_array()
                .is_none_or(Vec::is_empty))
    }
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Row {
    operation: String,
    intent: Value,
    state: String,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Journal {
    account: String,
    draft: Draft,
    rows: BTreeMap<String, Row>,
}
impl Journal {
    fn verify(&self) -> Result<()> {
        if !canonical_uuid(&self.draft.id) || !canonical_uuid(&self.draft.revision) {
            return Err(Error::Corrupt);
        }
        if let Some(payload) = &self.draft.payload {
            Draft::contents(payload, &self.draft.id).map_err(|_| Error::Corrupt)?;
        }
        let mut identities = std::collections::BTreeSet::new();
        for (operation, row) in &self.rows {
            let change = &row.intent["change"];
            if &row.operation != operation
                || !is_operation(operation)
                || row.intent["operation"] != *operation
                || row.intent["account"] != self.account
                || row.intent.get("post").is_some()
                || change["kind"] != "publish_post"
                || !identities.insert(change["draft_id"].as_str().ok_or(Error::Corrupt)?)
            {
                return Err(Error::Corrupt);
            }
            let intent = serde_json::from_value(row.intent.clone()).map_err(|_| Error::Corrupt)?;
            interaction::apply(&intent, Some(&row.state), Activity::Inspect)
                .ok_or(Error::Corrupt)?;
        }
        Ok(())
    }

    fn row_for_draft(&self, id: &str) -> Option<&Row> {
        self.rows
            .values()
            .find(|r| r.intent["change"]["draft_id"] == id)
    }

    fn editor(&self) -> Value {
        json!({"draft":self.draft,"row":self.row_for_draft(&self.draft.id)})
    }

    fn fresh_id(&self, id: &str, revision: &str) -> Result<()> {
        if !canonical_uuid(id)
            || !canonical_uuid(revision)
            || revision == self.draft.revision
            || id == self.draft.id
            || self.row_for_draft(id).is_some()
        {
            return Err(Error::Conflict);
        }
        Ok(())
    }

    fn run(&mut self, command: Command) -> Result<(Value, bool)> {
        match command {
            Command::Open { .. } => Ok((self.editor(), false)),
            Command::Save {
                id,
                revision,
                new_revision,
                new_id,
                payload,
            } => {
                self.draft.check(&id, &revision)?;
                if !canonical_uuid(&new_revision) || new_revision == revision {
                    return Err(Error::Invalid);
                }
                let next_id = new_id.as_deref().unwrap_or(&id);
                let content = Draft::contents(&payload, next_id)?;
                let current = self
                    .draft
                    .payload
                    .as_deref()
                    .map(|p| Draft::contents(p, &id))
                    .transpose()?;
                if current.as_ref() == Some(&content) {
                    if new_id.is_some() {
                        return Err(Error::Conflict);
                    }
                    return Ok((self.editor(), false));
                }
                if self.row_for_draft(&id).is_some() {
                    self.fresh_id(new_id.as_deref().ok_or(Error::Conflict)?, &new_revision)?;
                } else if new_id.is_some() {
                    return Err(Error::Conflict);
                }
                self.draft = Draft {
                    id: new_id.unwrap_or(id),
                    revision: new_revision,
                    payload: Some(payload),
                };
                Ok((self.editor(), true))
            }
            Command::Discard {
                id,
                revision,
                new_id,
                new_revision,
            } => {
                self.draft.check(&id, &revision)?;
                self.fresh_id(&new_id, &new_revision)?;
                self.draft = Draft::empty(new_id, new_revision)?;
                Ok((self.editor(), true))
            }
            Command::Stage { intent } => self.stage(intent),
            Command::Find { operation } => {
                if !is_operation(&operation) {
                    return Err(Error::Invalid);
                }
                Ok((json!({"row": self.rows.get(&operation)}), false))
            }
            Command::Pending { after, limit } => {
                if !(1..=100).contains(&limit) || after.as_ref().is_some_and(|id| !is_operation(id))
                {
                    return Err(Error::Invalid);
                }
                let rows: Vec<_> = self
                    .rows
                    .values()
                    .filter(|row| after.as_ref().is_none_or(|key| row.operation > *key))
                    .take(limit)
                    .collect();
                Ok((json!({"rows":rows}), false))
            }
            Command::Advance {
                operation,
                expected_state,
                activity,
                new_id,
                new_revision,
            } => self.advance(&operation, &expected_state, activity, new_id, new_revision),
        }
    }

    fn stage(&mut self, intent: Value) -> Result<(Value, bool)> {
        let typed: Intent = serde_json::from_value(intent.clone()).map_err(|_| Error::Invalid)?;
        let operation = intent["operation"]
            .as_str()
            .filter(|s| is_operation(s))
            .ok_or(Error::Invalid)?;
        let change = &intent["change"];
        if intent["account"] != self.account
            || change["kind"] != "publish_post"
            || intent.get("post").is_some()
        {
            return Err(Error::Invalid);
        }
        self.draft.check(
            change["draft_id"].as_str().ok_or(Error::Invalid)?,
            change["draft_revision"].as_str().ok_or(Error::Invalid)?,
        )?;
        if !self.draft.matches(change)? {
            return Err(Error::Conflict);
        }
        if let Some(row) = self.row_for_draft(&self.draft.id) {
            // A second caller may have generated its own operation ID. It can only resume the winner.
            if row.intent["change"] != *change {
                return Err(Error::Conflict);
            }
            return Ok((json!({"row":row}), false));
        }
        if self.rows.contains_key(operation) {
            return Err(Error::Conflict);
        }
        let decision = interaction::apply(&typed, None, Activity::Stage).ok_or(Error::Invalid)?;
        let key = operation.to_owned();
        let row = Row {
            operation: key.clone(),
            intent,
            state: decision.state,
        };
        let response = json!({"row":row});
        self.rows.insert(key, row);
        Ok((response, true))
    }

    fn advance(
        &mut self,
        operation: &str,
        expected_state: &str,
        activity: Activity,
        new_id: String,
        new_revision: String,
    ) -> Result<(Value, bool)> {
        let row = self.rows.get(operation).ok_or(Error::Conflict)?;
        if row.state != expected_state {
            return Err(Error::Conflict);
        }
        let intent: Intent =
            serde_json::from_value(row.intent.clone()).map_err(|_| Error::Corrupt)?;
        let decision =
            interaction::apply(&intent, Some(&row.state), activity).ok_or(Error::Invalid)?;
        let effect = json!(decision)["effect"].clone();
        let kind = effect["kind"].as_str().ok_or(Error::Corrupt)?;
        if kind == "rejected" || (kind == "settled_post" && effect["outcome"] == "published") {
            if kind == "settled_post" {
                let clear = &effect["clear_draft_if"];
                let change = &row.intent["change"];
                if clear["account"] != self.account
                    || clear["draft_id"] != change["draft_id"]
                    || clear["draft_revision"] != change["draft_revision"]
                {
                    return Err(Error::Corrupt);
                }
                if clear["draft_id"] == self.draft.id
                    && clear["draft_revision"] == self.draft.revision
                {
                    self.fresh_id(&new_id, &new_revision)?;
                    self.draft = Draft::empty(new_id, new_revision)?;
                }
            }
            self.rows.remove(operation);
            return Ok((json!({"row":null,"effect":effect}), true));
        }
        let row = self.rows.get_mut(operation).ok_or(Error::Conflict)?;
        let dirty = row.state != decision.state;
        if kind == "post" && !dirty {
            return Err(Error::Conflict);
        }
        row.state = decision.state;
        Ok((json!({"row":row,"effect":effect}), dirty))
    }
}

fn is_operation(value: &str) -> bool {
    value.strip_prefix("feed:").is_some_and(canonical_uuid)
}

pub fn execute(path: &Path, account: &str, command: Command) -> Result<Value> {
    if !path.is_absolute() || !canonical_uuid(account) {
        return Err(Error::Invalid);
    }
    let mut store = SqliteStore::open(path)?;
    // The slot has a fixed name. Opening a different user's file fails even on its first read.
    let slot = AccountId::new("server-feed-post-editor").map_err(|_| Error::Invalid)?;
    let saved = store.snapshot(&slot, NAMESPACE, 1)?;
    let version = saved.as_ref().map(|s| s.version);
    let mut journal = match saved {
        Some(snapshot) => {
            serde_json::from_slice::<Journal>(&snapshot.bytes).map_err(|_| Error::Corrupt)?
        }
        None => match &command {
            Command::Open {
                new_id,
                new_revision,
            } => Journal {
                account: account.into(),
                draft: Draft::empty(new_id.clone(), new_revision.clone())?,
                rows: BTreeMap::new(),
            },
            Command::Find { operation } if is_operation(operation) => {
                return Ok(json!({"row":null}));
            }
            Command::Pending { after, limit }
                if (1..=100).contains(limit) && after.as_deref().is_none_or(is_operation) =>
            {
                return Ok(json!({"rows":[]}));
            }
            _ => return Err(Error::Conflict),
        },
    };
    if journal.account != account {
        return Err(Error::WrongAccount);
    }
    journal.verify()?;
    let (result, dirty) = journal.run(command)?;
    if dirty || version.is_none() {
        let bytes = serde_json::to_vec(&journal).map_err(|_| Error::Corrupt)?;
        store.compare_and_swap_snapshot(&slot, NAMESPACE, version, 1, &bytes)?;
    }
    Ok(result)
}

#[cfg(test)]
mod tests;
