//! A publish receipt allocates its comment UUID on the server. An account-ledger
//! lookup without that UUID cannot identify a comment, even if its text is unique.
use super::{Effect, MutationResult, Phase, canonical_uuid};
use crate::server::feed::{comments, decimal, projection};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Publication {
    draft_id: String,
    draft_revision: String,
    body: RichText,
    reply_to_comment_id: Option<String>,
    quote_comment_id: Option<String>,
}

#[derive(Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub(super) struct RichText {
    #[serde(default = "one")]
    encoding_version: u8,
    text: String,
    #[serde(default)]
    entities: Vec<Entity>,
}

fn one() -> u8 {
    1
}

#[derive(Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Entity {
    #[serde(rename = "type")]
    kind: String,
    offset: u32,
    length: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    user_id: Option<String>,
}

impl RichText {
    pub(super) fn has_text(&self) -> bool {
        !self.text.trim().is_empty()
    }

    pub(super) fn valid(&self) -> bool {
        self.text.len() <= 4 * 20_000
            && self.entities.len() <= 128
            && self.entities.iter().all(|e| match e.kind.as_str() {
                "mention" => e.url.is_none() && e.user_id.as_deref().is_some_and(canonical_uuid),
                "link" => {
                    e.url.as_ref().is_some_and(|url| url.len() <= 4 * 2048) && e.user_id.is_none()
                }
                "bold" | "italic" | "code" => e.url.is_none() && e.user_id.is_none(),
                _ => false,
            })
            && projection::rich_text(&json!(self)).is_ok()
    }

    pub(super) fn equals_canonical(&self, value: &Value) -> bool {
        let Ok(mut other) = serde_json::from_value::<Self>(value.clone()) else {
            return false;
        };
        for entity in &mut other.entities {
            if let Some(id) = &mut entity.user_id {
                id.make_ascii_lowercase();
            }
        }
        *self == other
    }
}

#[derive(Clone, Copy, PartialEq, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub(super) enum Outcome {
    Published,
    Edited,
    Unavailable,
}

#[derive(Serialize)]
pub(super) struct DraftGuard {
    account: String,
    post: String,
    draft_id: String,
    draft_revision: String,
}

impl Publication {
    pub(super) fn valid(&self) -> bool {
        canonical_uuid(&self.draft_id)
            && canonical_uuid(&self.draft_revision)
            && self
                .reply_to_comment_id
                .as_deref()
                .is_none_or(canonical_uuid)
            && self.quote_comment_id.as_deref().is_none_or(canonical_uuid)
            && self.body.has_text()
            && self.body.valid()
    }

    pub(super) fn command(&self) -> Value {
        json!({"command":"comment.publish","body":self.body,
               "reply_to_comment_id":self.reply_to_comment_id,"quote_comment_id":self.quote_comment_id})
    }

    pub(super) fn accepted(&self, r: &MutationResult) -> Option<Phase> {
        (r.record_type == "comment" && crate::server::feed::uuid(&r.id)).then(|| {
            Phase::RefetchComment {
                comment: r.id.to_ascii_lowercase(),
                minimum_revision: r.revision.clone(),
            }
        })
    }

    pub(super) fn outcome(
        &self,
        account: &str,
        post: &str,
        comment: &str,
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
            || !comment.eq_ignore_ascii_case(value["comment_id"].as_str()?)
            || (revision.len(), revision) < (minimum.len(), minimum)
        {
            return None;
        }
        let newer = revision != minimum;
        let checked =
            comments::comment_with_quote(value, post, self.quote_comment_id.as_deref()).ok()?;
        if checked["record_type"] == "unavailable_comment" {
            return Some(Outcome::Unavailable);
        }
        if !account.eq_ignore_ascii_case(checked["author"]["actor_id"].as_str()?)
            || checked["author"]
                .get("kind")
                .is_some_and(|kind| kind != "user")
        {
            return None;
        }
        if !checked["edited_at"].is_null() {
            return newer.then_some(Outcome::Edited);
        }
        let reply = checked["reply_to_comment_id"]
            .as_str()
            .map(str::to_ascii_lowercase);
        let quote = checked["quote"]["comment_id"]
            .as_str()
            .map(str::to_ascii_lowercase);
        (self.body.equals_canonical(&checked["body"])
            && reply == self.reply_to_comment_id
            && quote == self.quote_comment_id
            && checked["media"].as_array()?.is_empty()
            && checked["sticker"].is_null()
            && checked["voice"].is_null())
        .then_some(Outcome::Published)
    }

    pub(super) fn settled(
        &self,
        account: &str,
        post: &str,
        comment: &str,
        outcome: Outcome,
    ) -> Effect {
        Effect::SettledComment {
            comment: comment.to_owned(),
            outcome,
            clear_draft_if: (outcome == Outcome::Published).then(|| DraftGuard {
                account: account.to_owned(),
                post: post.to_owned(),
                draft_id: self.draft_id.clone(),
                draft_revision: self.draft_revision.clone(),
            }),
        }
    }
}
