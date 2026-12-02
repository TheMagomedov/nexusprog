use super::{
    CATEGORIES, REACTIONS, ReadError, Result, array, bounded_token, decimal, fields, id_list,
    nullable, one_of, require, text, time, uuid_field,
};
use serde_json::Value;
use std::collections::BTreeSet;

#[cfg(test)]
mod tests;

pub(super) fn revision(value: &Value) -> Result<()> {
    decimal(value, false)
}

pub(super) fn count(value: &Value) -> Result<i64> {
    decimal(value, true)?;
    text(value)?.parse().map_err(|_| ReadError::Invalid)
}

pub(super) fn string_array(value: &Value) -> Result<()> {
    require(array(value)?.iter().all(Value::is_string))
}

pub(super) fn optional_constant(object: &Value, key: &str, value: &str) -> Result<()> {
    if let Some(entry) = object.get(key) {
        one_of(entry, value)?;
    }
    Ok(())
}

pub(super) fn nullable_id(value: &Value) -> Result<()> {
    nullable(value, |id| uuid_field(id).map(|_| ()))
}

pub(super) fn media(value: &Value) -> Result<()> {
    fields(
        value,
        "document_id revision kind mime_type byte_size download_path",
        "width height duration_ms",
    )?;
    let id = uuid_field(&value["document_id"])?;
    revision(&value["revision"])?;
    one_of(&value["kind"], "photo video audio sticker")?;
    text(&value["mime_type"])?;
    count(&value["byte_size"])?;
    let path = bounded_token(
        &value["download_path"],
        "/api/feed/media//content".len() + 36,
    )?;
    let path_id = path
        .strip_prefix("/feed/media/")
        .or_else(|| path.strip_prefix("/api/feed/media/"))
        .and_then(|path| path.strip_suffix("/content"));
    require(path_id.is_some_and(|candidate| candidate.eq_ignore_ascii_case(id)))?;
    for key in ["width", "height", "duration_ms"] {
        nullable(&value[key], |n| require(n.as_i64().is_some()))?;
    }
    Ok(())
}

pub(super) fn author(value: &Value) -> Result<()> {
    fields(value, "actor_id display_name", "kind avatar verification")?;
    uuid_field(&value["actor_id"])?;
    text(&value["display_name"])?;
    optional_constant(value, "kind", "user channel")?;
    nullable(&value["verification"], |v| one_of(v, "verified"))?;
    nullable(&value["avatar"], media)
}

// Offsets on the wire count Unicode scalar values. Bound them before indexing or adding.
fn span(value: &Value, code_points: u64) -> Result<()> {
    let offset = value["offset"].as_u64().ok_or(ReadError::Invalid)?;
    let length = value["length"].as_u64().ok_or(ReadError::Invalid)?;
    require(
        length > 0
            && offset
                .checked_add(length)
                .is_some_and(|end| end <= code_points),
    )
}

fn entity_url(value: &Value) -> Result<()> {
    let url = text(value)?;
    let target = url
        .strip_prefix("https://")
        .or_else(|| url.strip_prefix("http://"));
    require(
        url.chars().count() <= 2048
            && target.is_some_and(|s| !s.is_empty() && !s.chars().any(char::is_whitespace)),
    )
}

pub(super) fn rich_text(value: &Value) -> Result<u64> {
    fields(value, "text", "encoding_version entities")?;
    require(
        value
            .get("encoding_version")
            .is_none_or(|v| v.as_u64() == Some(1)),
    )?;
    let length = text(&value["text"])?.chars().count() as u64;
    require(length <= 20_000)?;
    if let Some(entities) = value.get("entities") {
        let entities = array(entities)?;
        require(entities.len() <= 128)?;
        for entity in entities {
            fields(entity, "type offset length", "url user_id")?;
            one_of(&entity["type"], "bold italic code link mention")?;
            span(entity, length)?;
            nullable(&entity["url"], entity_url)?;
            nullable_id(&entity["user_id"])?;
        }
    }
    Ok(length)
}

fn poll(value: &Value) -> Result<()> {
    fields(
        value,
        "poll_id question options selected_option_id closed_at revision",
        "results_visibility",
    )?;
    uuid_field(&value["poll_id"])?;
    text(&value["question"])?;
    revision(&value["revision"])?;
    nullable(&value["closed_at"], time)?;
    optional_constant(value, "results_visibility", "aggregate_only")?;
    let mut ids = BTreeSet::new();
    let mut total = 0i64;
    for option in array(&value["options"])? {
        fields(option, "option_id text count", "")?;
        require(ids.insert(uuid_field(&option["option_id"])?.to_ascii_lowercase()))?;
        text(&option["text"])?;
        // FeedPoll.totalVotes adds every option count using a signed machine integer.
        total = total
            .checked_add(count(&option["count"])?)
            .ok_or(ReadError::Invalid)?;
    }
    nullable(&value["selected_option_id"], |v| {
        require(ids.contains(&uuid_field(v)?.to_ascii_lowercase()))
    })
}

fn counters(value: &Value) -> Result<()> {
    fields(value, "revision comments reactions", "as_of_cursor")?;
    revision(&value["revision"])?;
    count(&value["comments"])?;
    require(value["as_of_cursor"].is_null())?;
    let reactions = &value["reactions"];
    fields(reactions, "", REACTIONS)?;
    for n in reactions.as_object().ok_or(ReadError::Invalid)?.values() {
        count(n)?;
    }
    Ok(())
}

fn viewer(value: &Value) -> Result<()> {
    fields(
        value,
        "",
        "allowed_actions following_author following_community hidden not_interested permissions_revision permissions_revision_scope reaction saved",
    )?;
    optional_constant(
        value,
        "permissions_revision_scope",
        "live_rechecked_unversioned",
    )?;
    nullable(&value["permissions_revision"], revision)?;
    nullable(&value["reaction"], |v| one_of(v, REACTIONS))?;
    if let Some(actions) = value.get("allowed_actions") {
        string_array(actions)?;
    }
    for key in [
        "following_author",
        "following_community",
        "hidden",
        "not_interested",
        "saved",
    ] {
        require(value.get(key).is_none_or(Value::is_boolean))?;
    }
    Ok(())
}

pub(super) fn post(value: &Value) -> Result<&str> {
    fields(
        value,
        "post_id revision kind author community_id category title body tags media poll created_at edited_at deleted_at moderation_state accepted_answer_id is_curator_pick counters viewer",
        "record_type visibility search_highlights",
    )?;
    let id = uuid_field(&value["post_id"])?;
    one_of(&value["moderation_state"], "visible removed")?;
    nullable(&value["deleted_at"], time)?;
    viewer(&value["viewer"])?;
    if value["moderation_state"] == "removed"
        || !value["deleted_at"].is_null()
        || value["viewer"]["hidden"] == true
    {
        return Err(ReadError::Unavailable);
    }
    optional_constant(value, "record_type", "post")?;
    optional_constant(value, "visibility", "authenticated_nexus")?;
    revision(&value["revision"])?;
    one_of(&value["kind"], "text photoCarousel question poll")?;
    author(&value["author"])?;
    nullable_id(&value["community_id"])?;
    one_of(&value["category"], CATEGORIES)?;
    let title_length = text(&value["title"])?.chars().count() as u64;
    let body_length = rich_text(&value["body"])?;
    if let Some(highlights) = value.get("search_highlights") {
        for highlight in array(highlights)? {
            fields(highlight, "field offset length", "")?;
            let length = match text(&highlight["field"])? {
                "title" => title_length,
                "body" => body_length,
                _ => return Err(ReadError::Invalid),
            };
            span(highlight, length)?;
        }
    }
    string_array(&value["tags"])?;
    for item in array(&value["media"])? {
        media(item)?;
    }
    nullable(&value["poll"], poll)?;
    time(&value["created_at"])?;
    nullable(&value["edited_at"], time)?;
    nullable_id(&value["accepted_answer_id"])?;
    require(value["is_curator_pick"].is_boolean())?;
    counters(&value["counters"])?;
    Ok(id)
}

pub(super) fn preferences(value: &Value) -> Result<()> {
    fields(
        value,
        "revision",
        "record_type blocked_authors bookmarks collections followed_authors followed_communities hidden interests not_interested",
    )?;
    revision(&value["revision"])?;
    optional_constant(value, "record_type", "preferences")?;
    for key in [
        "blocked_authors",
        "bookmarks",
        "followed_authors",
        "followed_communities",
        "hidden",
        "not_interested",
    ] {
        if let Some(ids) = value.get(key) {
            id_list(ids)?;
        }
    }
    if let Some(interests) = value.get("interests") {
        for interest in array(interests)? {
            one_of(interest, CATEGORIES)?;
        }
    }
    if let Some(collections) = value.get("collections") {
        let mut ids = BTreeSet::new();
        for collection in array(collections)? {
            fields(
                collection,
                "collection_id name revision post_ids deleted_at",
                "record_type",
            )?;
            require(ids.insert(uuid_field(&collection["collection_id"])?.to_ascii_lowercase()))?;
            optional_constant(collection, "record_type", "collection")?;
            text(&collection["name"])?;
            revision(&collection["revision"])?;
            id_list(&collection["post_ids"])?;
            nullable(&collection["deleted_at"], time)?;
        }
    }
    Ok(())
}
