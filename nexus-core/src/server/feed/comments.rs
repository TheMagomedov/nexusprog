//! Project a server discussion page under the same post revision seen by its reader.
//! Deleted anchors carry no author, quote, body or media to Swift.
use super::{
    Binding, REACTIONS, ReadError, Result, array, bounded_token, decimal, fields, nullable, one_of,
    projection, require, text, time, uuid, uuid_field,
};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::BTreeSet;

fn quote(v: &mut Value, reply: Option<&str>) -> Result<()> {
    fields(v, "comment_id revision author_label text", "unavailable")?;
    let id = uuid_field(&v["comment_id"])?;
    require(reply.is_some_and(|reply| reply.eq_ignore_ascii_case(id)))?;
    projection::revision(&v["revision"])?;
    for key in ["text", "author_label"] {
        nullable(&v[key], |s| text(s).map(|_| ()))?;
    }
    require(v.get("unavailable").is_none_or(Value::is_boolean))?;
    if v["unavailable"] == true {
        v["author_label"] = Value::Null;
        v["text"] = Value::Null;
    }
    Ok(())
}

pub(super) fn comment(v: Value, post_id: &str) -> Result<Value> {
    let reply = v["reply_to_comment_id"]
        .as_str()
        .filter(|id| id.len() == 36)
        .map(str::to_owned);
    comment_with_quote(v, post_id, reply.as_deref())
}

// A publishing client can also bind the quote to the independently supplied
// quote_comment_id from its own immutable command.
pub(super) fn comment_with_quote(
    mut v: Value,
    post_id: &str,
    quote_id: Option<&str>,
) -> Result<Value> {
    fields(
        &v,
        "comment_id post_id revision author body media voice sticker reply_to_comment_id quote created_at edited_at deleted_at moderation_state reactions selected_reaction allowed_actions",
        "record_type",
    )?;
    require(uuid_field(&v["post_id"])?.eq_ignore_ascii_case(post_id))?;
    let id = uuid_field(&v["comment_id"])?;
    projection::optional_constant(&v, "record_type", "comment")?;
    projection::revision(&v["revision"])?;
    time(&v["created_at"])?;
    nullable(&v["deleted_at"], time)?;
    nullable(&v["edited_at"], time)?;
    one_of(&v["moderation_state"], "visible removed")?;
    if v["moderation_state"] == "removed" || !v["deleted_at"].is_null() {
        return Ok(
            json!({"record_type":"unavailable_comment","comment_id":id,"post_id":post_id,
            "created_at":v["created_at"],"deleted_at":v["deleted_at"],"revision":v["revision"]}),
        );
    }
    projection::author(&v["author"])?;
    projection::rich_text(&v["body"])?;
    for m in array(&v["media"])? {
        projection::media(m)?;
    }
    for (field, kind) in [("voice", "audio"), ("sticker", "sticker")] {
        nullable(&v[field], |asset| {
            projection::media(asset)?;
            one_of(&asset["kind"], kind)
        })?;
    }
    projection::string_array(&v["allowed_actions"])?;
    nullable(&v["selected_reaction"], |s| one_of(s, REACTIONS))?;
    fields(&v["reactions"], "", REACTIONS)?;
    for n in v["reactions"]
        .as_object()
        .ok_or(ReadError::Invalid)?
        .values()
    {
        projection::count(n)?;
    }
    projection::nullable_id(&v["reply_to_comment_id"])?;
    if !v["quote"].is_null() {
        quote(&mut v["quote"], quote_id)?;
    }
    Ok(v)
}

pub(super) fn page(
    account: &str,
    post_id: &str,
    post_revision: &str,
    limit: u8,
    cursor: Option<&str>,
    prior: Option<&Binding>,
    mut v: Value,
) -> Result<Value> {
    require(uuid(post_id) && (1..=100).contains(&limit))?;
    decimal(&json!(post_revision), false)?;
    fields(
        &v,
        "items next_cursor total post_revision feed_session_id query_fingerprint window_limit_reached",
        "",
    )?;
    projection::revision(&v["post_revision"])?;
    if text(&v["post_revision"])? != post_revision {
        return Err(ReadError::Stale);
    }
    let total = projection::count(&v["total"])?;
    require(v["window_limit_reached"].is_boolean())?;
    let scope = format!("feed_comments/{}", post_id.to_ascii_lowercase());
    let binding = Binding {
        account: account.to_ascii_lowercase(),
        query_sha256: format!("{:x}", Sha256::digest(scope.as_bytes())),
        session: uuid_field(&v["feed_session_id"])?.to_ascii_lowercase(),
        fingerprint: bounded_token(&v["query_fingerprint"], 512)?.into(),
        watermark: post_revision.to_owned(),
        next_cursor: if v["next_cursor"].is_null() {
            None
        } else {
            Some(bounded_token(&v["next_cursor"], 2048)?.into())
        },
    };
    if !binding.follows(cursor, prior) {
        return Err(ReadError::Stale);
    }
    let items = v
        .get_mut("items")
        .and_then(Value::as_array_mut)
        .ok_or(ReadError::Invalid)?;
    require(items.len() <= usize::from(limit))?;
    let mut ids = BTreeSet::new();
    let mut visible = 0;
    for item in items {
        *item = comment(item.take(), post_id)?;
        require(ids.insert(uuid_field(&item["comment_id"])?.to_ascii_lowercase()))?;
        if item["record_type"] != "unavailable_comment" {
            visible += 1;
        }
    }
    require(visible <= total)?;
    Ok(json!({"body":v,"binding":binding}))
}

#[cfg(test)]
mod tests {
    use super::*;
    const POST: &str = "25b7e642-d4de-43d3-964d-7a13abaaa81a";
    const COMMENT: &str = "d831cc77-938a-485a-a4e9-1946beed121a";
    const ACCOUNT: &str = "1cadccb9-a230-4139-8a69-8ca02da2f39f";

    fn item() -> Value {
        json!({"comment_id":COMMENT,"post_id":POST,"revision":"1","author":{"actor_id":ACCOUNT,"display_name":"Maria"},
               "body":{"text":"Private example"},"media":[],"voice":null,"sticker":null,"reply_to_comment_id":null,
               "quote":null,"created_at":"2026-10-28T15:00:00Z","edited_at":null,"deleted_at":null,"moderation_state":"visible",
               "reactions":{"heart":"2"},"selected_reaction":"heart","allowed_actions":[]})
    }

    fn envelope(items: Vec<Value>) -> Value {
        json!({"items":items,"next_cursor":"opaque","total":"1","post_revision":"9","feed_session_id":ACCOUNT,
               "query_fingerprint":"fingerprint","window_limit_reached":false})
    }

    #[test]
    fn restricts_rows_to_the_exact_post_and_revision() {
        let row = item();
        let run = |body| page(ACCOUNT, POST, "9", 20, None, None, body);
        assert_eq!(
            run(envelope(vec![row.clone()])).unwrap()["body"]["items"][0],
            row
        );
        let mut other = row.clone();
        other["post_id"] = json!(ACCOUNT);
        assert_eq!(run(envelope(vec![other])), Err(ReadError::Invalid));
        assert_eq!(
            run(envelope(vec![row.clone(), row.clone()])),
            Err(ReadError::Invalid)
        );
        let mut changed = envelope(vec![row.clone()]);
        changed["post_revision"] = json!("10");
        assert_eq!(run(changed), Err(ReadError::Stale));
        let mut changed = envelope(vec![row]);
        changed["total"] = json!("0");
        assert_eq!(run(changed), Err(ReadError::Invalid));
    }

    #[test]
    fn strips_author_and_content_from_withdrawn_anchors_and_unavailable_quotes() {
        for deleted in [false, true] {
            let mut row = item();
            if deleted {
                row["deleted_at"] = json!("2026-10-28T16:00:00Z");
            } else {
                row["moderation_state"] = json!("removed");
            }
            let mut page_body = envelope(vec![row]);
            page_body["total"] = json!("0");
            let result = page(ACCOUNT, POST, "9", 20, None, None, page_body).unwrap();
            let saved = &result["body"]["items"][0];
            assert_eq!(saved["comment_id"], COMMENT);
            assert_eq!(saved["record_type"], "unavailable_comment");
            for field in [
                "author",
                "body",
                "media",
                "voice",
                "sticker",
                "quote",
                "reactions",
                "allowed_actions",
            ] {
                assert!(saved.get(field).is_none());
            }
        }
        let mut row = item();
        row["reply_to_comment_id"] = json!(ACCOUNT);
        row["quote"] = json!({"comment_id":ACCOUNT,"revision":"2","author_label":"Marina","text":"old","unavailable":true});
        let projected = comment(row.clone(), POST).unwrap();
        assert!(
            projected["quote"]["author_label"].is_null() && projected["quote"]["text"].is_null()
        );
        row["quote"]["comment_id"] = json!(POST);
        assert_eq!(comment(row, POST), Err(ReadError::Invalid));
    }

    #[test]
    fn pagination_cannot_cross_accounts_or_posts_even_when_pages_have_no_rows() {
        let mut body = envelope(vec![]);
        let first = page(ACCOUNT, POST, "9", 10, None, None, body.clone()).unwrap();
        let prior: Binding = serde_json::from_value(first["binding"].clone()).unwrap();
        body["next_cursor"] = Value::Null;
        assert!(
            page(
                ACCOUNT,
                POST,
                "9",
                10,
                Some("opaque"),
                Some(&prior),
                body.clone()
            )
            .is_ok()
        );
        assert_eq!(
            page(
                COMMENT,
                POST,
                "9",
                10,
                Some("opaque"),
                Some(&prior),
                body.clone()
            ),
            Err(ReadError::Stale)
        );
        assert_eq!(
            page(
                ACCOUNT,
                COMMENT,
                "9",
                10,
                Some("opaque"),
                Some(&prior),
                body.clone()
            ),
            Err(ReadError::Stale)
        );
        assert_eq!(
            page(ACCOUNT, POST, "9", 10, Some("bad"), Some(&prior), body),
            Err(ReadError::Stale)
        );
    }
}
