//! Only a publication receipt can identify a newly allocated personal post.
use super::publication::{Outcome, RichText};
use super::{Effect, MutationResult, Phase, canonical_uuid};
use crate::server::feed::{CATEGORIES, ReadError, decimal, projection, uuid};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(super) struct PostPublication {
    draft_id: String,
    draft_revision: String,
    post_kind: String,
    category: String,
    title: String,
    body: RichText,
    tags: Vec<String>,
}

#[derive(Serialize)]
pub(super) struct DraftGuard {
    account: String,
    draft_id: String,
    draft_revision: String,
}

impl PostPublication {
    pub(super) fn valid(&self) -> bool {
        canonical_uuid(&self.draft_id)
            && canonical_uuid(&self.draft_revision)
            && matches!(self.post_kind.as_str(), "text" | "question")
            && CATEGORIES
                .split_ascii_whitespace()
                .any(|c| c == self.category)
            && self.title.chars().count() <= 200
            && (!self.title.trim().is_empty() || self.body.has_text())
            && self.body.valid()
            && self.tags.len() <= 12
            && self
                .tags
                .iter()
                .all(|tag| (1..=40).contains(&tag.chars().count()))
    }

    pub(super) fn command(&self) -> Value {
        json!({"command":"post.publish","kind":self.post_kind,"category":self.category,
               "title":self.title,"body":self.body,"tags":self.tags})
    }

    pub(super) fn accepted(result: &MutationResult) -> Option<Phase> {
        (result.record_type == "post"
            && uuid(&result.id)
            && result
                .post_id
                .as_deref()
                .is_none_or(|id| id.eq_ignore_ascii_case(&result.id)))
        .then(|| Phase::RefetchPost {
            post: result.id.to_ascii_lowercase(),
            minimum_revision: result.revision.clone(),
        })
    }

    pub(super) fn outcome(
        &self,
        account: &str,
        post: &str,
        minimum: &str,
        body: &str,
    ) -> Option<Outcome> {
        if body.len() > 2 * 1024 * 1024 {
            return None;
        }
        let value: Value = serde_json::from_str(body).ok()?;
        let revision = value["revision"].as_str()?;
        decimal(&value["revision"], false).ok()?;
        if !post.eq_ignore_ascii_case(value["post_id"].as_str()?)
            || (revision.len(), revision) < (minimum.len(), minimum)
        {
            return None;
        }
        match projection::post(&value) {
            Ok(_) => {}
            Err(ReadError::Unavailable) => return Some(Outcome::Unavailable),
            Err(_) => return None,
        }
        // post.edit can change the title, body, tags and media. It cannot change
        // the publishing identity, kind or category, or create a poll on this post.
        if !account.eq_ignore_ascii_case(value["author"]["actor_id"].as_str()?)
            || value["author"]
                .get("kind")
                .is_some_and(|kind| kind != "user")
            || !value["community_id"].is_null()
            || value["kind"] != self.post_kind
            || value["category"] != self.category
            || !value["poll"].is_null()
        {
            return None;
        }
        if !value["edited_at"].is_null() {
            return (revision != minimum).then_some(Outcome::Edited);
        }
        (value["title"] == self.title
            && self.body.equals_canonical(&value["body"])
            && value["tags"] == json!(self.tags)
            && value["media"].as_array()?.is_empty())
        .then_some(Outcome::Published)
    }

    pub(super) fn settled(&self, account: &str, post: &str, outcome: Outcome) -> Effect {
        Effect::SettledPost {
            post: post.to_owned(),
            outcome,
            clear_draft_if: (outcome == Outcome::Published).then(|| DraftGuard {
                account: account.to_owned(),
                draft_id: self.draft_id.clone(),
                draft_revision: self.draft_revision.clone(),
            }),
        }
    }
}
