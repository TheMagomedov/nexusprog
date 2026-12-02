//! Validate the authenticated Feed's read contract before publishing content.
//! The HTTP caller checks the credential on response and supplies its account.
//! A browsing window is scoped to the complete query and cannot advance WS sync.
use super::profile::valid_rfc3339;
use crate::messaging::operation_receipt::canonical_uuid;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::BTreeSet;

mod comments;
pub mod interaction;
mod projection;

#[derive(Debug, PartialEq)]
pub enum ReadError {
    Invalid,
    Unavailable,
    Stale,
}

impl ReadError {
    pub fn code(&self) -> &'static str {
        match self {
            Self::Invalid => "feed_invalid",
            Self::Unavailable => "feed_unavailable",
            Self::Stale => "feed_stale",
        }
    }
}

type Result<T> = std::result::Result<T, ReadError>;

#[derive(Deserialize)]
#[serde(tag = "op", deny_unknown_fields)]
pub enum Command {
    #[serde(rename = "feed_server_read")]
    Read {
        account: String,
        read: Read,
        body: Value,
    },
}

#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum Read {
    Preferences,
    Comment {
        post_id: String,
        id: String,
    },
    Comments {
        post_id: String,
        post_revision: String,
        limit: u8,
        requested_cursor: Option<String>,
        previous: Option<Binding>,
    },
    Post {
        id: String,
    },
    Page {
        query: Value,
        limit: u8,
        requested_cursor: Option<String>,
        previous: Option<Binding>,
    },
}

#[derive(Debug, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Binding {
    account: String,
    query_sha256: String,
    session: String,
    fingerprint: String,
    watermark: String,
    next_cursor: Option<String>,
}

impl Binding {
    fn follows(&self, cursor: Option<&str>, previous: Option<&Self>) -> bool {
        match (cursor, previous) {
            (None, None) => true,
            (Some(cursor), Some(p)) => {
                p.next_cursor.as_deref() == Some(cursor)
                    && self.next_cursor.as_deref() != Some(cursor)
                    && self.account == p.account
                    && self.query_sha256 == p.query_sha256
                    && self.session == p.session
                    && self.fingerprint == p.fingerprint
                    && self.watermark == p.watermark
            }
            _ => false,
        }
    }
}

impl Command {
    pub fn validate(self) -> Result<Value> {
        let Self::Read {
            account,
            read,
            body,
        } = self;
        require(uuid(&account))?;
        let binding = match read {
            Read::Comment { post_id, id } => {
                require(uuid(&post_id) && uuid(&id))?;
                require(uuid_field(&body["comment_id"])?.eq_ignore_ascii_case(&id))?;
                let row = comments::comment(body, &post_id)?;
                return Ok(json!({"body":row,"binding":null}));
            }
            Read::Comments {
                post_id,
                post_revision,
                limit,
                requested_cursor,
                previous,
            } => {
                return comments::page(
                    &account,
                    &post_id,
                    &post_revision,
                    limit,
                    requested_cursor.as_deref(),
                    previous.as_ref(),
                    body,
                );
            }
            Read::Preferences => {
                projection::preferences(&body)?;
                None
            }
            Read::Post { id } => {
                require(uuid(&id))?;
                require(id.eq_ignore_ascii_case(uuid_field(&body["post_id"])?))?;
                projection::post(&body)?;
                None
            }
            Read::Page {
                query,
                limit,
                requested_cursor,
                previous,
            } => Some(page(
                &account,
                &query,
                limit,
                requested_cursor.as_deref(),
                previous.as_ref(),
                &body,
            )?),
        };
        Ok(json!({"body":body,"binding":binding}))
    }
}

fn require(condition: bool) -> Result<()> {
    condition.then_some(()).ok_or(ReadError::Invalid)
}

fn fields(v: &Value, required: &str, optional: &str) -> Result<()> {
    let obj = v.as_object().ok_or(ReadError::Invalid)?;
    require(
        required
            .split_ascii_whitespace()
            .all(|k| obj.contains_key(k))
            && obj.keys().all(|name| {
                required
                    .split_ascii_whitespace()
                    .chain(optional.split_ascii_whitespace())
                    .any(|k| k == name)
            }),
    )
}

fn text(v: &Value) -> Result<&str> {
    v.as_str().ok_or(ReadError::Invalid)
}

fn array(v: &Value) -> Result<&[Value]> {
    v.as_array().map(Vec::as_slice).ok_or(ReadError::Invalid)
}

fn uuid(s: &str) -> bool {
    s.len() == 36 && canonical_uuid(&s.to_ascii_lowercase())
}

fn uuid_field(v: &Value) -> Result<&str> {
    let s = text(v)?;
    require(uuid(s))?;
    Ok(s)
}

fn id_list(v: &Value) -> Result<()> {
    let mut ids = BTreeSet::new();
    for x in array(v)? {
        require(ids.insert(uuid_field(x)?.to_ascii_lowercase()))?;
    }
    Ok(())
}

fn one_of(v: &Value, choices: &str) -> Result<()> {
    let s = text(v)?;
    require(choices.split_ascii_whitespace().any(|entry| entry == s))
}

fn nullable(v: &Value, check: impl FnOnce(&Value) -> Result<()>) -> Result<()> {
    if v.is_null() { Ok(()) } else { check(v) }
}

fn time(v: &Value) -> Result<()> {
    require(valid_rfc3339(text(v)?.as_bytes()))
}

fn decimal(v: &Value, allow_zero: bool) -> Result<()> {
    let s = text(v)?;
    require(
        (allow_zero && s == "0")
            || (!s.is_empty()
                && s.len() <= 19
                && !s.starts_with('0')
                && s.bytes().all(|c| c.is_ascii_digit())),
    )
}

fn bounded_token(v: &Value, max: usize) -> Result<&str> {
    let s = text(v)?;
    require(
        !s.is_empty()
            && s.len() <= max
            && !s.chars().any(|ch| ch.is_control() || ch.is_whitespace()),
    )?;
    Ok(s)
}

const CATEGORIES: &str = "technology design life questions";
const REACTIONS: &str = "heart thumbsUp fire laugh wow";

fn query_digest(q: &Value) -> Result<String> {
    fields(
        q,
        "",
        "mode category search saved_only collection_id curator_picks_only author_id tag",
    )?;
    let mut canonical = q.clone();
    let query = canonical.as_object_mut().ok_or(ReadError::Invalid)?;
    for (key, default) in [
        ("mode", json!("forYou")),
        ("search", json!("")),
        ("saved_only", json!(false)),
        ("curator_picks_only", json!(false)),
    ] {
        query.entry(key).or_insert(default);
    }
    for key in ["category", "collection_id", "author_id", "tag"] {
        query.entry(key).or_insert(Value::Null);
    }
    for key in ["collection_id", "author_id"] {
        if !query[key].is_null() {
            query.insert(
                key.into(),
                json!(uuid_field(&query[key])?.to_ascii_lowercase()),
            );
        }
    }
    one_of(&query["mode"], "forYou subscriptions")?;
    nullable(&query["category"], |v| one_of(v, CATEGORIES))?;
    require(
        text(&query["search"])?.chars().count() <= 160
            && ["saved_only", "curator_picks_only"]
                .iter()
                .all(|k| query[*k].is_boolean()),
    )?;
    nullable(&query["tag"], |v| require(text(v)?.chars().count() <= 40))?;
    let bytes = serde_json::to_vec(&canonical).map_err(|_| ReadError::Invalid)?;
    Ok(format!("{:x}", Sha256::digest(bytes)))
}

fn page(
    account: &str,
    query: &Value,
    limit: u8,
    cursor: Option<&str>,
    previous: Option<&Binding>,
    v: &Value,
) -> Result<Binding> {
    fields(
        v,
        "items next_cursor feed_session_id query_fingerprint snapshot_watermark window_limit_reached",
        "watermark_kind ranking_version",
    )?;
    if let Some(kind) = v.get("watermark_kind") {
        one_of(kind, "browsing_session_not_ws_cursor")?;
    }
    if let Some(version) = v.get("ranking_version") {
        one_of(version, "chronological-interest-v1")?;
    }
    let items = array(&v["items"])?;
    require(
        (1..=100).contains(&limit)
            && items.len() <= usize::from(limit)
            && v["window_limit_reached"].is_boolean(),
    )?;
    let binding = Binding {
        account: account.to_ascii_lowercase(),
        query_sha256: query_digest(query)?,
        session: uuid_field(&v["feed_session_id"])?.to_ascii_lowercase(),
        fingerprint: bounded_token(&v["query_fingerprint"], 512)?.into(),
        watermark: bounded_token(&v["snapshot_watermark"], 512)?.into(),
        next_cursor: if v["next_cursor"].is_null() {
            None
        } else {
            Some(bounded_token(&v["next_cursor"], 2048)?.into())
        },
    };
    require(binding.follows(cursor, previous))?;
    let mut ids = BTreeSet::new();
    for item in items {
        require(ids.insert(projection::post(item)?.to_ascii_lowercase()))?;
    }
    Ok(binding)
}

#[cfg(test)]
mod tests {
    use super::*;
    const ACCOUNT: &str = "dd187a63-c2e8-47d7-af4b-431401da291a";
    const OTHER: &str = "045dbf77-594a-4035-9ac8-a669b595b377";
    const SESSION: &str = "6d8e7313-5191-4170-9d8b-25c834675aba";

    fn response() -> Value {
        json!({"items":[],"next_cursor":"opaque-1","feed_session_id": SESSION,
           "query_fingerprint":"fingerprint","snapshot_watermark":"2026-10-28T15:00:00Z",
           "window_limit_reached":false})
    }

    fn call(
        account: &str,
        query: Value,
        cursor: Value,
        previous: Value,
        body: Value,
    ) -> Result<Value> {
        let c: Command=serde_json::from_value(json!({"op":"feed_server_read","account":account,
            "read":{"kind":"page","query":query,"limit":20,"requested_cursor":cursor,"previous":previous},
            "body":body})).unwrap();
        c.validate()
    }

    #[test]
    fn cursor_is_bound_to_query_account_window_and_immediately_preceding_response() {
        let page1 = response();
        let initial = call(ACCOUNT, json!({}), Value::Null, Value::Null, page1.clone()).unwrap();
        assert_eq!(initial["body"], page1);
        let binding = initial["binding"].clone();
        let mut page2 = page1.clone();
        page2["next_cursor"] = Value::Null;
        let result = call(
            &ACCOUNT.to_ascii_uppercase(),
            json!({"search":"","mode":"forYou"}),
            json!("opaque-1"),
            binding.clone(),
            page2.clone(),
        )
        .unwrap();
        assert_eq!(result["binding"]["next_cursor"], Value::Null);
        let retry = |account: &str, query: Value, cursor: Value, prior: Value, body: Value| {
            assert_eq!(
                call(account, query, cursor, prior, body),
                Err(ReadError::Invalid)
            )
        };
        retry(
            OTHER,
            json!({}),
            json!("opaque-1"),
            binding.clone(),
            page2.clone(),
        );
        retry(
            ACCOUNT,
            json!({"mode":"subscriptions"}),
            json!("opaque-1"),
            binding.clone(),
            page2.clone(),
        );
        retry(
            ACCOUNT,
            json!({}),
            json!("opaque-2"),
            binding.clone(),
            page2.clone(),
        );
        retry(
            ACCOUNT,
            json!({}),
            Value::Null,
            binding.clone(),
            page2.clone(),
        );
        retry(
            ACCOUNT,
            json!({}),
            json!("opaque-1"),
            Value::Null,
            page2.clone(),
        );
        retry(
            ACCOUNT,
            json!({}),
            json!("opaque-1"),
            binding.clone(),
            page1,
        );
        for (field, new_value) in [
            ("feed_session_id", OTHER),
            ("query_fingerprint", "changed"),
            ("snapshot_watermark", "changed"),
            ("watermark_kind", "websocket"),
        ] {
            let mut changed = page2.clone();
            changed[field] = json!(new_value);
            retry(
                ACCOUNT,
                json!({}),
                json!("opaque-1"),
                binding.clone(),
                changed,
            );
        }
    }

    #[test]
    fn query_validates_contract_limits_and_counts_unicode_scalars() {
        let q = json!({"search":"👩‍💻".repeat(53),"author_id":OTHER.to_ascii_uppercase()});
        let mut canonical = q.clone();
        canonical["author_id"] = json!(OTHER);
        assert_eq!(query_digest(&q), query_digest(&canonical));
        for q in [
            json!({"search":"я".repeat(161)}),
            json!({"collection_id":"locally-created"}),
            json!({"author_id":1}),
            json!({"mode":"saved"}),
            json!({"category":"other"}),
            json!({"tag":"a".repeat(41)}),
            json!({"role":"admin"}),
            json!({"curator_picks_only":1}),
        ] {
            assert_eq!(query_digest(&q), Err(ReadError::Invalid));
        }
    }

    #[test]
    fn exact_post_never_reports_an_unrelated_tombstone_as_requested_content() {
        let command = Command::Read {
            account: ACCOUNT.into(),
            read: Read::Post { id: OTHER.into() },
            body: json!({"post_id":ACCOUNT,"deleted_at":"2026-10-28T15:00:00Z"}),
        };
        assert_eq!(command.validate(), Err(ReadError::Invalid));
    }

    #[test]
    fn rejects_wrong_types_missing_privacy_fields_and_unsupported_window_kinds() {
        for (key, value) in [
            ("next_cursor", json!(false)),
            ("items", json!({})),
            ("window_limit_reached", json!(1)),
            ("feed_session_id", json!("abc")),
            ("query_fingerprint", json!("\n")),
            ("snapshot_watermark", Value::Null),
            ("watermark_kind", json!("ws")),
            ("ranking_version", json!("unreviewed")),
        ] {
            let mut page = response();
            page[key] = value;
            assert_eq!(
                call(ACCOUNT, json!({}), Value::Null, Value::Null, page),
                Err(ReadError::Invalid)
            );
        }
        let mut page = response();
        page.as_object_mut().unwrap().remove("next_cursor");
        assert_eq!(
            call(ACCOUNT, json!({}), Value::Null, Value::Null, page),
            Err(ReadError::Invalid)
        );
        assert_eq!(
            call("unowned", json!({}), Value::Null, Value::Null, response()),
            Err(ReadError::Invalid)
        );
        for limit in [0, 101] {
            assert_eq!(
                super::page(ACCOUNT, &json!({}), limit, None, None, &response()),
                Err(ReadError::Invalid)
            );
        }
    }
}
