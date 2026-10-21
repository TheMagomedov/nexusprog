//! Production Feed domain. Foundation DTOs are a compatibility boundary, not
//! the source of truth for business rules. Unknown fields and numeric lexemes
//! are retained alongside explicitly validated, independently implemented rules.
//! No clock, randomness, file access, network or platform UI lives here.
mod actions;
mod drafts;
mod helpers;
mod query;

use super::FeedError;
use helpers::*;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::BTreeMap;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct RoleAssignment {
    pub role: String,
    #[serde(rename = "communityID", default)]
    pub community_id: Option<String>,
    #[serde(default)]
    pub category: Option<String>,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct Context {
    #[serde(rename = "accountID")]
    pub account_id: String,
    #[serde(rename = "userID")]
    pub user_id: String,
    pub display_name: String,
    #[serde(default)]
    pub roles: Vec<RoleAssignment>,
}

#[derive(Clone, Debug)]
pub struct DocumentState {
    context: Context,
    document: Value,
    revision: u64,
    draft_revisions: BTreeMap<String, u64>,
    extensions: BTreeMap<String, Value>,
}
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Envelope {
    format: String,
    version: u32,
    revision: u64,
    document: Value,
    #[serde(default)]
    draft_revisions: BTreeMap<String, u64>,
    #[serde(flatten)]
    extensions: BTreeMap<String, Value>,
}

impl DocumentState {
    /// Import never edits, cleans up, normalizes, truncates or seeds the source.
    pub fn import_legacy(context: Context, bytes: &[u8]) -> Result<Self, FeedError> {
        if bytes.len() > crate::limits::MAX_SNAPSHOT_BYTES {
            return Err(invalid("Хранилище ленты превышает 64 МБ."));
        }
        unique_json(bytes)?;
        let document = serde_json::from_slice(bytes).map_err(json_error)?;
        validate_document(&context, &document)?;
        Ok(Self {
            context,
            document,
            revision: 0,
            draft_revisions: BTreeMap::new(),
            extensions: BTreeMap::new(),
        })
    }
    /// Explicit initialization is separate from import; only callers that have
    /// established the absence of an old store may create this document.
    pub fn empty(context: Context, draft_id: &str, posts: Vec<Value>) -> Result<Self, FeedError> {
        valid_uuid(draft_id)?;
        let document = json!({"schema":1,"accountID":context.account_id,"ownerID":context.user_id,
            "posts":posts,"media":[],"commentDrafts":{},"snapshot":{
            "preferences":{},"collections":[],"reports":[],"audit":[],"roleGrants":[],"draft":empty_draft(draft_id)}});
        Self::import_legacy(context, &serde_json::to_vec(&document).map_err(json_error)?)
    }
    pub fn from_json(context: Context, bytes: &[u8]) -> Result<Self, FeedError> {
        if bytes.len() > crate::limits::MAX_SNAPSHOT_BYTES * 2 {
            return Err(invalid("Хранилище ленты слишком велико."));
        }
        unique_json(bytes)?;
        let e: Envelope = serde_json::from_slice(bytes).map_err(json_error)?;
        if e.format != "nexus.feed.document" {
            return Err(FeedError::InvalidSnapshot(
                "incorrect document format".into(),
            ));
        }
        if e.version != 1 {
            return Err(FeedError::UnsupportedVersion(e.version));
        }
        validate_document(&context, &e.document)?;
        if serde_json::to_vec(&e.document).map_err(json_error)?.len()
            > crate::limits::MAX_SNAPSHOT_BYTES
        {
            return Err(invalid("Хранилище ленты превышает 64 МБ."));
        }
        Ok(Self {
            context,
            document: e.document,
            revision: e.revision,
            draft_revisions: e.draft_revisions,
            extensions: e.extensions,
        })
    }
    pub fn snapshot_json(&self) -> Result<Vec<u8>, FeedError> {
        serde_json::to_vec(&Envelope {
            format: "nexus.feed.document".into(),
            version: 1,
            revision: self.revision,
            document: self.document.clone(),
            draft_revisions: self.draft_revisions.clone(),
            extensions: self.extensions.clone(),
        })
        .map_err(json_error)
    }
    pub fn legacy_json(&self) -> Result<Vec<u8>, FeedError> {
        serde_json::to_vec(&self.document).map_err(json_error)
    }
    pub fn revision(&self) -> u64 {
        self.revision
    }
    pub fn context(&self) -> &Context {
        &self.context
    }
    pub fn document(&self) -> &Value {
        &self.document
    }

    /// Mutations are transactional in memory. The durable repository commits
    /// the resulting envelope before exposing the replacement state.
    pub fn execute(&mut self, command: Value) -> Result<Value, FeedError> {
        let op = string(&command, "op")?;
        match op {
            "snapshot" => return Ok(self.document["snapshot"].clone()),
            "post" => return self.projected_post(string(&command, "postID")?),
            "page" => return self.page(&command),
            "all_posts" => {
                return Ok(Value::Array(
                    self.posts().iter().map(|p| self.project(p)).collect(),
                ));
            }
            "search_candidates" => {
                return Ok(json!({"revision":self.revision,"posts":self.posts()}));
            }
            "media_catalog" => {
                return Ok(self
                    .document
                    .get("media")
                    .cloned()
                    .unwrap_or_else(|| json!([])));
            }
            "load_comment_draft" => {
                let id = string(&command, "postID")?;
                let p = self.post_ref(id)?;
                if flag(p, "isRemoved") {
                    return Err(FeedError::NotFound);
                }
                if let Some(d) = self.document["commentDrafts"].get(id) {
                    return Ok(d.clone());
                }
                let draft_id = generated(&command, "id")?;
                return Ok(empty_comment_draft(draft_id, id));
            }
            _ => {}
        }
        let mut next = self.clone();
        let output = match op {
            "perform" => {
                next.perform(&command)?;
                next.document["snapshot"].clone()
            }
            "save_draft" => {
                next.save_draft(&command)?;
                next.document["snapshot"].clone()
            }
            "save_comment_draft" => {
                next.save_comment_draft(&command)?;
                next.document["snapshot"].clone()
            }
            "publish" => next.publish(&command)?,
            "register_media" => next.register_media(&command)?,
            "discard_media" => {
                next.discard_media(string(&command, "mediaID")?)?;
                Value::Null
            }
            _ => return Err(invalid("Неизвестная команда ленты.")),
        };
        // Only references removed by this successful command are eligible.
        // An imported, already-unreferenced catalogue entry remains intact.
        let retained = next.referenced_media_ids();
        for id in self.referenced_media_ids().difference(&retained) {
            next.discard_media(id)?;
        }
        if next.document != self.document || next.draft_revisions != self.draft_revisions {
            next.revision = self
                .revision
                .checked_add(1)
                .ok_or(FeedError::CounterExhausted)?;
            if next.legacy_json()?.len() > crate::limits::MAX_SNAPSHOT_BYTES {
                return Err(invalid("Локальное хранилище публикаций заполнено (64 МБ)."));
            }
            *self = next;
        }
        Ok(output)
    }
    fn posts(&self) -> &[Value] {
        array(&self.document, "posts")
    }
    fn preferences(&self) -> &Value {
        &self.document["snapshot"]["preferences"]
    }
    fn post_index(&self, id: &str) -> Result<usize, FeedError> {
        find_id(self.posts(), id)
    }
    fn post_ref(&self, id: &str) -> Result<&Value, FeedError> {
        Ok(&self.posts()[self.post_index(id)?])
    }
    fn visible_index(&self, id: &str) -> Result<usize, FeedError> {
        let i = self.post_index(id)?;
        let p = &self.posts()[i];
        if flag(p, "isRemoved")
            || contains(
                self.preferences(),
                "blockedAuthorIDs",
                s(&p["author"], "id"),
            )
        {
            Err(FeedError::NotFound)
        } else {
            Ok(i)
        }
    }
    fn author(&self) -> Value {
        json!({"id":self.context.user_id,"name":self.context.display_name})
    }
    fn referenced_media_ids(&self) -> std::collections::BTreeSet<String> {
        fn add(value: &Value, ids: &mut std::collections::BTreeSet<String>) {
            for item in array(value, "media") {
                ids.insert(s(item, "id").to_owned());
            }
            if let Some(id) = opt_s(&value["voice"]["media"], "id") {
                ids.insert(id.to_owned());
            }
        }
        let mut ids = std::collections::BTreeSet::new();
        for post in self.posts() {
            add(post, &mut ids);
            for comment in array(post, "comments") {
                add(comment, &mut ids);
            }
        }
        add(&self.document["snapshot"]["draft"], &mut ids);
        if let Some(drafts) = self.document["commentDrafts"].as_object() {
            for draft in drafts.values() {
                add(draft, &mut ids);
            }
        }
        ids
    }
    fn permits(&self, role: &str, community: Option<&str>, category: Option<&str>) -> bool {
        fn allows(
            r: &str,
            c: Option<&str>,
            k: Option<&str>,
            want: &str,
            community: Option<&str>,
            category: Option<&str>,
        ) -> bool {
            (r == want || r == "administrator" || r == "owner" && want != "administrator")
                && (c.is_none() || c == community)
                && (k.is_none() || k == category)
        }
        self.context.roles.iter().any(|r| {
            allows(
                &r.role,
                r.community_id.as_deref(),
                r.category.as_deref(),
                role,
                community,
                category,
            )
        }) || array(&self.document["snapshot"], "roleGrants")
            .iter()
            .any(|g| {
                s(g, "userID") == self.context.user_id
                    && allows(
                        s(&g["assignment"], "role"),
                        opt_s(&g["assignment"], "communityID"),
                        opt_s(&g["assignment"], "category"),
                        role,
                        community,
                        category,
                    )
            })
    }
    fn audit(
        &mut self,
        command: &Value,
        post_id: &str,
        report_id: Option<&str>,
        action: &str,
        note: &str,
    ) -> Result<(), FeedError> {
        let id = generated(command, "auditID")?;
        if array(&self.document["snapshot"], "audit")
            .iter()
            .any(|a| s(a, "id") == id)
        {
            return Err(FeedError::Conflict);
        }
        let mut entry = json!({"id":id,"postID":post_id,"actorID":self.context.user_id,"action":action,"note":note,"createdAt":now(command)?});
        if let Some(r) = report_id {
            entry["reportID"] = json!(r);
        }
        array_mut(&mut self.document["snapshot"], "audit").push(entry);
        Ok(())
    }
}
