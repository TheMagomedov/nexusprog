//! Persist the returned state in the account's operation row with a compare-and-swap
//! before performing its effect. Once a POST may have left the process, recovery
//! can only look up its receipt; UI always refetches the canonical post.
use crate::messaging::operation_receipt::{canonical_uuid, retained_feed_outcome};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

mod forward;
mod post_publication;
mod publication;
#[cfg(test)]
mod tests;

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Intent {
    account: String,
    operation: String,
    #[serde(
        default,
        deserialize_with = "supplied_post",
        skip_serializing_if = "Option::is_none"
    )]
    post: Option<String>,
    change: Change,
}

#[derive(Deserialize, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
enum Change {
    Forward(forward::Forward),
    PublishPost(post_publication::PostPublication),
    PublishComment(publication::Publication),
    PostReaction {
        #[serde(deserialize_with = "selected_reaction")]
        reaction: Option<Reaction>,
    },
    CommentReaction {
        comment: String,
        #[serde(deserialize_with = "selected_reaction")]
        reaction: Option<Reaction>,
    },
    Bookmark {
        enabled: bool,
    },
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
enum Reaction {
    Heart,
    ThumbsUp,
    Fire,
    Laugh,
    Wow,
}

// Missing data cannot clear a reaction. Only an explicit JSON null can do that.
fn selected_reaction<'de, D: serde::Deserializer<'de>>(
    input: D,
) -> Result<Option<Reaction>, D::Error> {
    Option::<Reaction>::deserialize(input)
}

// Omitting the locator is reserved for a server-allocated post. Explicit null is invalid.
fn supplied_post<'de, D: serde::Deserializer<'de>>(input: D) -> Result<Option<String>, D::Error> {
    String::deserialize(input).map(Some)
}

impl Change {
    fn is_publication(&self) -> bool {
        matches!(self, Self::PublishComment(_) | Self::PublishPost(_))
    }
}

impl Intent {
    fn valid(&self) -> bool {
        canonical_uuid(&self.account)
            && match &self.change {
                Change::PublishPost(_) => self.post.is_none(),
                _ => self.post.as_deref().is_some_and(canonical_uuid),
            }
            && self
                .operation
                .strip_prefix("feed:")
                .is_some_and(canonical_uuid)
            && match &self.change {
                Change::Forward(forward) => forward.valid(),
                Change::PublishPost(draft) => draft.valid(),
                Change::PublishComment(draft) => draft.valid(),
                Change::CommentReaction { comment, .. } => canonical_uuid(comment),
                _ => true,
            }
    }

    fn body(&self) -> Option<Value> {
        let mut body = match &self.change {
            Change::Forward(forward) => {
                return Some(forward.body(self.post.as_deref()?, &self.operation));
            }
            Change::PublishPost(draft) => draft.command(),
            Change::PublishComment(draft) => draft.command(),
            Change::PostReaction { reaction } => {
                json!({"command":"post.reaction.set","reaction":reaction})
            }
            Change::CommentReaction { comment, reaction } => {
                json!({"command":"comment.reaction.set","comment_id":comment,"reaction":reaction})
            }
            Change::Bookmark { enabled } => json!({"command":"bookmark.set","enabled":enabled}),
        };
        if let Some(post) = &self.post {
            body["post_id"] = json!(post);
        }
        body["operation_id"] = json!(self.operation);
        Some(body)
    }

    fn receipt_result(&self, result: &MutationResult) -> Option<Phase> {
        if let Change::Forward(forward) = &self.change {
            return forward.accepted(self.post.as_deref()?, result);
        }
        if result.chat_id.is_some()
            || !result.refetch_required
            || super::decimal(&json!(result.revision), false).is_err()
        {
            return None;
        }
        if self
            .post
            .as_deref()
            .zip(result.post_id.as_deref())
            .is_some_and(|(post, id)| {
                id != post
                    && !(matches!(self.change, Change::PublishComment(_))
                        && id.eq_ignore_ascii_case(post))
            })
        {
            return None;
        }
        let targets_existing_post =
            result.record_type == "post" && self.post.as_ref() == Some(&result.id);
        let matches = match &self.change {
            Change::Forward(_) => unreachable!(),
            Change::PublishPost(_) => return post_publication::PostPublication::accepted(result),
            Change::PublishComment(draft) => return draft.accepted(result),
            Change::PostReaction { .. } => targets_existing_post,
            Change::CommentReaction { comment, .. } => {
                result.record_type == "comment" && result.id == *comment
            }
            Change::Bookmark { .. } => {
                (result.record_type == "preferences" && result.id == self.account)
                    || targets_existing_post
            }
        };
        matches.then(|| Phase::Refetch {
            minimum_revision: (result.record_type != "preferences")
                .then(|| result.revision.clone()),
        })
    }

    fn observes(&self, body: &str, minimum_revision: Option<&str>) -> Option<bool> {
        if body.len() > 2 * 1024 * 1024 {
            return None;
        }
        let value: Value = serde_json::from_str(body).ok()?;
        let post = self.post.as_deref()?;
        if !post.eq_ignore_ascii_case(value["post_id"].as_str()?) {
            return None;
        }
        let revision = value["revision"].as_str()?;
        if super::decimal(&value["revision"], false).is_err()
            || minimum_revision
                .is_some_and(|minimum| (revision.len(), revision) < (minimum.len(), minimum))
        {
            return None;
        }
        if let Change::CommentReaction { comment, reaction } = &self.change {
            if !comment.eq_ignore_ascii_case(value["comment_id"].as_str()?) {
                return None;
            }
            let checked = super::comments::comment(value, post).ok()?;
            return Some(
                checked["record_type"] != "unavailable_comment"
                    && checked["selected_reaction"] == json!(reaction),
            );
        }
        match super::projection::post(&value) {
            Ok(_) => {}
            Err(super::ReadError::Unavailable) => return Some(false),
            Err(_) => return None,
        }
        match &self.change {
            Change::PostReaction { reaction } => {
                Some(value["viewer"]["reaction"] == json!(reaction))
            }
            Change::Bookmark { enabled } => {
                Some(value["viewer"]["saved"].as_bool().unwrap_or(false) == *enabled)
            }
            Change::CommentReaction { .. } => unreachable!(),
            Change::Forward(_) | Change::PublishComment(_) | Change::PublishPost(_) => None,
        }
    }

    fn receipt(&self, status: u16, body: &str) -> Option<Phase> {
        if status != 200 || body.len() > 16 * 1024 {
            return None;
        }
        let receipt: Receipt = serde_json::from_str(body).ok()?;
        if receipt.operation_id != self.operation {
            return None;
        }
        match (receipt.status.as_str(), receipt.result, receipt.error) {
            ("accepted", Some(result), None) => self.receipt_result(&result),
            ("rejected", None, Some(error))
                if !error.code.is_empty()
                    && error.code.len() <= 128
                    && error
                        .current_revision
                        .as_ref()
                        .is_none_or(|v| super::decimal(&json!(v), false).is_ok()) =>
            {
                Some(Phase::Rejected)
            }
            _ => None,
        }
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Receipt {
    operation_id: String,
    status: String,
    result: Option<MutationResult>,
    error: Option<CommandError>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct MutationResult {
    record_type: String,
    id: String,
    post_id: Option<String>,
    chat_id: Option<String>,
    revision: String,
    #[serde(default = "yes")]
    refetch_required: bool,
}
fn yes() -> bool {
    true
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct CommandError {
    code: String,
    current_revision: Option<String>,
}

#[derive(Deserialize, Serialize, PartialEq)]
#[serde(tag = "phase", rename_all = "snake_case", deny_unknown_fields)]
enum Phase {
    RefetchForward {
        message: String,
    },
    SettledForward {
        message: String,
    },
    Ready,
    Unknown {
        attempt: String,
    },
    AcceptedUnlocated {
        attempt: String,
    },
    RefetchPost {
        post: String,
        minimum_revision: String,
    },
    SettledPost {
        post: String,
        outcome: publication::Outcome,
    },
    RefetchComment {
        comment: String,
        minimum_revision: String,
    },
    SettledComment {
        comment: String,
        outcome: publication::Outcome,
    },
    Refetch {
        minimum_revision: Option<String>,
    },
    Settled {
        matches: bool,
    },
    Rejected,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Saved {
    version: u8,
    fingerprint: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    retry_not_before_ms: Option<u64>,
    state: Phase,
}

#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum Activity {
    ConfirmForward(forward::MessageRead),
    Stage,
    Inspect,
    Claim {
        attempt: String,
        now_ms: Option<u64>,
    },
    Reply {
        retry_not_before_ms: Option<u64>,
        attempt: String,
        status: u16,
        body: String,
    },
    Lookup {
        status: u16,
        body: String,
    },
    Confirm {
        body: String,
    },
    ConfirmPost {
        post: String,
        status: u16,
        body: String,
    },
    ConfirmComment {
        post: String,
        comment: String,
        status: u16,
        body: String,
    },
}

#[derive(Serialize)]
pub struct Decision {
    pub state: String,
    effect: Effect,
}

impl Decision {
    pub(crate) fn pending_forward_phase(&self) -> Option<&'static str> {
        match self.effect {
            Effect::Ready => Some("ready"),
            Effect::Lookup => Some("lookup"),
            Effect::AcceptedUnlocated => Some("accepted_unlocated"),
            Effect::RefetchForward { .. } => Some("refetch_forward"),
            _ => None,
        }
    }

    pub(crate) fn ready_for_dispatch(&self) -> bool {
        matches!(self.effect, Effect::Ready)
    }
}

#[derive(Serialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
enum Effect {
    PostForward {
        body: Value,
    },
    RefetchForward {
        chat: String,
        message: String,
    },
    ForwardAccessDenied {
        chat: String,
        message: String,
    },
    ForwardNotFound {
        chat: String,
        message: String,
    },
    SettledForward {
        chat: String,
        message: String,
    },
    Ready,
    Post {
        body: Value,
    },
    Lookup,
    AcceptedUnlocated,
    RefetchPost {
        post: String,
    },
    PostAccessDenied {
        post: String,
    },
    PostNotFound {
        post: String,
    },
    SettledPost {
        post: String,
        outcome: publication::Outcome,
        #[serde(skip_serializing_if = "Option::is_none")]
        clear_draft_if: Option<post_publication::DraftGuard>,
    },
    RefetchComment {
        comment: String,
    },
    CommentAccessDenied {
        comment: String,
    },
    CommentNotFound {
        comment: String,
    },
    SettledComment {
        comment: String,
        outcome: publication::Outcome,
        #[serde(skip_serializing_if = "Option::is_none")]
        clear_draft_if: Option<publication::DraftGuard>,
    },
    Refetch,
    Settled {
        matches: bool,
    },
    Rejected,
}

fn valid_phase(intent: &Intent, phase: &Phase) -> bool {
    let publishing = intent.change.is_publication();
    let forwarding = matches!(intent.change, Change::Forward(_));
    let comment_publication = matches!(intent.change, Change::PublishComment(_));
    let post_publication = matches!(intent.change, Change::PublishPost(_));
    match phase {
        Phase::Ready | Phase::Rejected => true,
        Phase::Unknown { attempt } => canonical_uuid(attempt),
        Phase::AcceptedUnlocated { attempt } => {
            (publishing || forwarding) && canonical_uuid(attempt)
        }
        Phase::RefetchForward { message } | Phase::SettledForward { message } => {
            forwarding && canonical_uuid(message)
        }
        Phase::RefetchPost {
            post,
            minimum_revision,
        } => {
            post_publication
                && canonical_uuid(post)
                && super::decimal(&json!(minimum_revision), false).is_ok()
        }
        Phase::SettledPost { post, .. } => post_publication && canonical_uuid(post),
        Phase::RefetchComment {
            comment,
            minimum_revision,
        } => {
            comment_publication
                && canonical_uuid(comment)
                && super::decimal(&json!(minimum_revision), false).is_ok()
        }
        Phase::SettledComment { comment, .. } => comment_publication && canonical_uuid(comment),
        Phase::Refetch { minimum_revision } => {
            !publishing
                && !forwarding
                && minimum_revision
                    .as_ref()
                    .is_none_or(|v| super::decimal(&json!(v), false).is_ok())
        }
        Phase::Settled { .. } => !publishing && !forwarding,
    }
}

pub fn apply(intent: &Intent, previous: Option<&str>, activity: Activity) -> Option<Decision> {
    if !intent.valid() {
        return None;
    }
    let fingerprint = format!("{:x}", Sha256::digest(serde_json::to_vec(intent).ok()?));
    let mut saved = match previous {
        Some(raw) if raw.len() <= 2048 => {
            let item: Saved = serde_json::from_str(raw).ok()?;
            if item.version != 1
                || item.fingerprint != fingerprint
                || (item.retry_not_before_ms.is_some() && item.state != Phase::Ready)
                || !valid_phase(intent, &item.state)
            {
                return None;
            }
            item
        }
        None if matches!(activity, Activity::Stage) => Saved {
            version: 1,
            fingerprint,
            retry_not_before_ms: None,
            state: Phase::Ready,
        },
        _ => return None,
    };
    let mut immediate = None;
    match activity {
        Activity::Stage | Activity::Inspect => {}
        Activity::Claim { attempt, now_ms } => {
            if !canonical_uuid(&attempt) {
                return None;
            }
            if saved.state == Phase::Ready
                && saved
                    .retry_not_before_ms
                    .is_none_or(|t| now_ms.is_some_and(|now| now >= t))
            {
                saved.retry_not_before_ms = None;
                saved.state = Phase::Unknown { attempt };
                let body = intent.body()?;
                immediate = Some(if matches!(intent.change, Change::Forward(_)) {
                    Effect::PostForward { body }
                } else {
                    Effect::Post { body }
                });
            }
        }
        Activity::Reply {
            attempt,
            status,
            body,
            retry_not_before_ms,
        } => {
            let accepted = match &saved.state {
                Phase::Unknown { attempt: owner } if owner == &attempt => false,
                Phase::AcceptedUnlocated { attempt: owner } if owner == &attempt => true,
                _ => return None,
            };
            // The documented rate limit rejects new work before its transaction.
            // Auth failures require a new trusted session, so retain the unknown record.
            if status == 429 && !accepted {
                saved.retry_not_before_ms = retry_not_before_ms;
                saved.state = Phase::Ready;
            } else if let Some(next) = intent.receipt(status, &body) {
                if !accepted
                    || matches!(
                        next,
                        Phase::RefetchComment { .. }
                            | Phase::RefetchPost { .. }
                            | Phase::RefetchForward { .. }
                    )
                {
                    saved.state = next;
                }
            }
        }
        Activity::ConfirmForward(read) => {
            let (Change::Forward(forward), Phase::RefetchForward { message }) =
                (&intent.change, &saved.state)
            else {
                return None;
            };
            let (next, effect) = forward.confirm(&intent.account, message, read)?;
            if let Some(next) = next {
                saved.state = next;
            }
            immediate = effect;
        }
        Activity::ConfirmPost { post, status, body } => {
            let Change::PublishPost(draft) = &intent.change else {
                return None;
            };
            let Phase::RefetchPost {
                post: expected,
                minimum_revision,
            } = &saved.state
            else {
                return None;
            };
            if post != *expected {
                return None;
            }
            match status {
                200 => {
                    if let Some(outcome) =
                        draft.outcome(&intent.account, &post, minimum_revision, &body)
                    {
                        saved.state = Phase::SettledPost { post, outcome };
                    }
                }
                403 => immediate = Some(Effect::PostAccessDenied { post }),
                404 | 410 => immediate = Some(Effect::PostNotFound { post }),
                _ => (),
            }
        }
        Activity::ConfirmComment {
            post,
            comment,
            status,
            body,
        } => {
            let Change::PublishComment(draft) = &intent.change else {
                return None;
            };
            let Phase::RefetchComment {
                comment: expected,
                minimum_revision,
            } = &saved.state
            else {
                return None;
            };
            if post != intent.post.as_deref()? || comment != *expected {
                return None;
            }
            match status {
                200 => {
                    if let Some(outcome) =
                        draft.outcome(&intent.account, &post, &comment, minimum_revision, &body)
                    {
                        saved.state = Phase::SettledComment { comment, outcome };
                    }
                }
                403 => immediate = Some(Effect::CommentAccessDenied { comment }),
                404 | 410 => immediate = Some(Effect::CommentNotFound { comment }),
                _ => (),
            }
        }
        Activity::Confirm { body } => {
            let matches = match &saved.state {
                Phase::Refetch { minimum_revision } => {
                    intent.observes(&body, minimum_revision.as_deref())
                }
                _ => None,
            };
            if let Some(matches) = matches {
                saved.state = Phase::Settled { matches };
            }
        }
        Activity::Lookup { status, body } => {
            if let Change::Forward(forward) = &intent.change {
                if let Phase::Unknown { attempt } | Phase::AcceptedUnlocated { attempt } =
                    &saved.state
                {
                    if let Some(next) = forward.lookup(
                        &intent.operation,
                        attempt,
                        matches!(saved.state, Phase::AcceptedUnlocated { .. }),
                        status,
                        &body,
                    ) {
                        saved.state = next;
                    }
                }
            } else if let Phase::Unknown { attempt } = &saved.state {
                match retained_feed_outcome(status, body.as_bytes(), &intent.operation) {
                    Some(true) if intent.change.is_publication() => {
                        saved.state = Phase::AcceptedUnlocated {
                            attempt: attempt.clone(),
                        };
                    }
                    Some(true) => {
                        saved.state = Phase::Refetch {
                            minimum_revision: None,
                        }
                    }
                    Some(false) => saved.state = Phase::Rejected,
                    None => {}
                }
            }
        }
    }
    let effect = if let Some(effect) = immediate {
        effect
    } else {
        match saved.state {
            Phase::RefetchForward { ref message } | Phase::SettledForward { ref message } => {
                let Change::Forward(forward) = &intent.change else {
                    return None;
                };
                let chat = forward.chat.clone();
                if matches!(saved.state, Phase::SettledForward { .. }) {
                    Effect::SettledForward {
                        chat,
                        message: message.clone(),
                    }
                } else {
                    Effect::RefetchForward {
                        chat,
                        message: message.clone(),
                    }
                }
            }
            Phase::Ready => Effect::Ready,
            Phase::Unknown { .. } => Effect::Lookup,
            Phase::AcceptedUnlocated { .. } => Effect::AcceptedUnlocated,
            Phase::RefetchPost { ref post, .. } => Effect::RefetchPost { post: post.clone() },
            Phase::SettledPost { ref post, outcome } => {
                let Change::PublishPost(draft) = &intent.change else {
                    return None;
                };
                draft.settled(&intent.account, post, outcome)
            }
            Phase::RefetchComment { ref comment, .. } => Effect::RefetchComment {
                comment: comment.clone(),
            },
            Phase::SettledComment {
                ref comment,
                outcome,
            } => {
                let Change::PublishComment(draft) = &intent.change else {
                    return None;
                };
                draft.settled(&intent.account, intent.post.as_deref()?, comment, outcome)
            }
            Phase::Refetch { .. } => Effect::Refetch,
            Phase::Settled { matches } => Effect::Settled { matches },
            Phase::Rejected => Effect::Rejected,
        }
    };
    Some(Decision {
        state: serde_json::to_string(&saved).ok()?,
        effect,
    })
}
