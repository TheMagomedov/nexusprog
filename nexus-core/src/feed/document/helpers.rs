use super::{Context, FeedError};
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet};
use unicode_normalization::UnicodeNormalization;
use unicode_segmentation::UnicodeSegmentation;

pub(super) const CATEGORIES: &[&str] = &["technology", "design", "life", "questions"];
pub(super) const ROLES: &[&str] = &["editor", "owner", "curator", "moderator", "administrator"];
pub(super) const REACTIONS: &[&str] = &["heart", "thumbsUp", "fire", "laugh", "wow"];
pub(super) const STICKERS: &[&str] = &[
    "nexus-hello-v1",
    "nexus-love-v1",
    "nexus-thanks-v1",
    "nexus-wow-v1",
    "nexus-celebrate-v1",
    "nexus-idea-v1",
    "nexus-coffee-v1",
    "nexus-support-v1",
];
pub(super) fn invalid(message: &'static str) -> FeedError {
    FeedError::InvalidInput(message)
}
pub(super) fn json_error(error: serde_json::Error) -> FeedError {
    FeedError::InvalidSnapshot(error.to_string())
}
pub(super) fn unique_json(bytes: &[u8]) -> Result<(), FeedError> {
    serde_json::from_slice::<super::super::state::UniqueJson>(bytes)
        .map(|_| ())
        .map_err(json_error)
}
pub(super) fn string<'a>(v: &'a Value, key: &str) -> Result<&'a str, FeedError> {
    v.get(key)
        .and_then(Value::as_str)
        .ok_or(invalid("Ожидается текстовое поле."))
}
pub(super) fn s<'a>(v: &'a Value, key: &str) -> &'a str {
    v.get(key).and_then(Value::as_str).unwrap_or("")
}
pub(super) fn opt_s<'a>(v: &'a Value, key: &str) -> Option<&'a str> {
    v.get(key).and_then(Value::as_str)
}
pub(super) fn present(v: &Value, key: &str) -> bool {
    v.get(key).is_some_and(|v| !v.is_null())
}
pub(super) fn flag(v: &Value, key: &str) -> bool {
    v.get(key).and_then(Value::as_bool).unwrap_or(false)
}
pub(super) fn boolean(v: &Value, key: &str) -> Result<bool, FeedError> {
    v.get(key)
        .and_then(Value::as_bool)
        .ok_or(invalid("Ожидается логическое поле."))
}
pub(super) fn array<'a>(v: &'a Value, key: &str) -> &'a [Value] {
    v.get(key)
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or(&[])
}
pub(super) fn array_mut<'a>(v: &'a mut Value, key: &str) -> &'a mut Vec<Value> {
    if !v.get(key).is_some_and(Value::is_array) {
        v[key] = json!([]);
    }
    v[key].as_array_mut().expect("array was initialized")
}
pub(super) fn object(v: &Value) -> Result<(), FeedError> {
    if v.is_object() {
        Ok(())
    } else {
        Err(invalid("Ожидается объект."))
    }
}
pub(super) fn find_id(values: &[Value], id: &str) -> Result<usize, FeedError> {
    values
        .iter()
        .position(|v| s(v, "id") == id)
        .ok_or(FeedError::NotFound)
}
pub(super) fn contains(v: &Value, key: &str, id: &str) -> bool {
    array(v, key).iter().any(|v| v.as_str() == Some(id))
}
pub(super) fn update_set(v: &mut Value, key: &str, id: &str, included: bool) {
    let a = array_mut(v, key);
    if included {
        if !a.iter().any(|v| v.as_str() == Some(id)) {
            a.push(json!(id));
        }
    } else {
        a.retain(|v| v.as_str() != Some(id));
    }
}
pub(super) fn optional(v: &mut Value, key: &str, value: Option<Value>) {
    if let Some(x) = value {
        v[key] = x;
    } else if let Some(o) = v.as_object_mut() {
        o.remove(key);
    }
}
pub(super) fn enum_value(value: &str, allowed: &[&str]) -> Result<(), FeedError> {
    if allowed.contains(&value) {
        Ok(())
    } else {
        Err(invalid("Неизвестное значение перечисления."))
    }
}
pub(super) fn uuid(value: &str) -> bool {
    value.len() == 36
        && value.bytes().enumerate().all(|(i, b)| {
            if [8, 13, 18, 23].contains(&i) {
                b == b'-'
            } else {
                b.is_ascii_hexdigit()
            }
        })
}
pub(super) fn valid_uuid(value: &str) -> Result<(), FeedError> {
    if uuid(value) {
        Ok(())
    } else {
        Err(FeedError::InvalidIdentifier)
    }
}
pub(super) fn generated<'a>(command: &'a Value, key: &str) -> Result<&'a str, FeedError> {
    let id = string(&command["ids"], key)?;
    valid_uuid(id)?;
    Ok(id)
}
pub(super) fn date(value: &Value) -> Result<f64, FeedError> {
    value
        .as_f64()
        .filter(|n| n.is_finite())
        .ok_or(invalid("Некорректная дата."))
}
pub(super) fn now(command: &Value) -> Result<Value, FeedError> {
    date(&command["now"])?;
    Ok(command["now"].clone())
}
pub(super) fn trim(value: &str) -> &str {
    value.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}')
}
pub(super) fn text(value: &str, max: usize, required: bool) -> Result<String, FeedError> {
    if value.graphemes(true).count() > max {
        return Err(invalid("Текст слишком длинный."));
    }
    let t = trim(value);
    if required && t.is_empty() {
        return Err(invalid("Заполните текст."));
    }
    Ok(t.into())
}
pub(super) fn prefix(value: &str, max: usize) -> String {
    value.graphemes(true).take(max).collect()
}
/// Match Foundation's canonical String equivalence without changing the text
/// retained in a document or treating account/entity identifiers as aliases.
pub(super) fn canonical_key(value: &str) -> String {
    value.nfc().collect()
}
pub(super) fn deduplicate_tags(values: impl Iterator<Item = String>) -> Vec<String> {
    let mut unique = BTreeMap::new();
    for value in values {
        unique.entry(canonical_key(&value)).or_insert(value);
    }
    unique.into_values().collect()
}
pub(super) fn empty_draft(id: &str) -> Value {
    json!({"id":id,"kind":"text","category":"technology","title":"","body":"","tags":[],"media":[]})
}
pub(super) fn empty_comment_draft(id: &str, post_id: &str) -> Value {
    json!({"id":id,"postID":post_id,"body":"","media":[]})
}
pub(super) fn canonical_strings(values: &[Value]) -> Result<Vec<String>, FeedError> {
    let mut out = BTreeSet::new();
    for v in values {
        out.insert(
            v.as_str()
                .ok_or(invalid("Ожидается список строк."))?
                .to_owned(),
        );
    }
    Ok(out.into_iter().collect())
}
pub(super) fn tags(value: &Value) -> Result<Value, FeedError> {
    let a = value.as_array().ok_or(invalid("Ожидается список тем."))?;
    if a.len() > 5 {
        return Err(invalid("Не больше 5 тем."));
    }
    let mut out = Vec::new();
    for t in a {
        out.push(text(
            t.as_str().ok_or(invalid("Некорректная тема."))?,
            32,
            true,
        )?);
    }
    Ok(json!(deduplicate_tags(out.into_iter())))
}

/// Overlay known DTO fields but retain extensions omitted by an older UI. The
/// caller names all known optional fields so clearing a field remains explicit.
pub(super) fn merge_dto(old: Option<&Value>, new: &Value, known: &[&str]) -> Value {
    let mut result = old
        .cloned()
        .filter(Value::is_object)
        .unwrap_or_else(|| json!({}));
    if let Some(map) = result.as_object_mut() {
        for key in known {
            map.remove(*key);
        }
    }
    if let (Some(out), Some(input)) = (result.as_object_mut(), new.as_object()) {
        for (k, v) in input {
            out.insert(k.clone(), v.clone());
        }
    }
    result
}

pub(super) fn media_descriptor(m: &Value) -> Result<(), FeedError> {
    object(m)?;
    let id = string(m, "id")?;
    valid_uuid(id)?;
    let path = string(m, "relativePath")?;
    if !["jpg", "png", "m4a", "mp3", "wav", "mp4", "mov"]
        .iter()
        .any(|ext| path == format!("{id}.{ext}"))
    {
        return Err(FeedError::PermissionDenied);
    }
    for k in ["width", "height", "byteCount"] {
        if m[k].as_u64().is_none() {
            return Err(invalid("Некорректные параметры медиа."));
        }
    }
    if let Some(kind) = opt_s(m, "kind") {
        enum_value(kind, &["photo", "video", "audio"])?;
    }
    if present(m, "durationSeconds") && date(&m["durationSeconds"])? <= 0.0 {
        return Err(invalid("Некорректная длительность медиа."));
    }
    if present(m, "waveform") {
        waveform(&m["waveform"])?;
    }
    Ok(())
}
pub(super) fn waveform(v: &Value) -> Result<(), FeedError> {
    let a = v
        .as_array()
        .ok_or(invalid("Некорректная звуковая дорожка."))?;
    if a.len() > 96
        || a.iter().any(|x| {
            x.as_f64()
                .is_none_or(|f| !f.is_finite() || !(0.0..=1.0).contains(&f))
        })
    {
        Err(invalid("Некорректная звуковая дорожка."))
    } else {
        Ok(())
    }
}

fn require_strings(v: &Value, keys: &[&str]) -> Result<(), FeedError> {
    for k in keys {
        string(v, k)?;
    }
    Ok(())
}
fn strings(v: &Value) -> Result<(), FeedError> {
    let a = v.as_array().ok_or(invalid("Ожидается список строк."))?;
    for i in a {
        if !i.is_string() {
            return Err(invalid("Ожидается список строк."));
        }
    }
    Ok(())
}
fn optional_strings(v: &Value, keys: &[&str]) -> Result<(), FeedError> {
    for k in keys {
        if present(v, k) {
            string(v, k)?;
        }
    }
    Ok(())
}
fn required_array<'a>(v: &'a Value, key: &str) -> Result<&'a [Value], FeedError> {
    v.get(key)
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .ok_or(invalid("Ожидается список."))
}
fn unique_ids(values: &[Value]) -> Result<(), FeedError> {
    let mut ids = BTreeSet::new();
    for v in values {
        if !ids.insert(string(v, "id")?) {
            return Err(FeedError::Conflict);
        }
    }
    Ok(())
}
fn author(v: &Value) -> Result<(), FeedError> {
    object(v)?;
    require_strings(v, &["id", "name"])?;
    optional_strings(v, &["subtitle"])
}
fn reactions(v: &Value) -> Result<(), FeedError> {
    let a = v.as_array().ok_or(invalid("Некорректные реакции."))?;
    let mut kinds = BTreeSet::new();
    for r in a {
        let k = string(r, "kind")?;
        enum_value(k, REACTIONS)?;
        if !kinds.insert(k) {
            return Err(FeedError::Conflict);
        }
        if r["count"].as_i64().is_none_or(|n| n < 0) {
            return Err(invalid("Некорректный счётчик реакции."));
        }
        boolean(r, "isSelected")?;
    }
    Ok(())
}
fn poll(p: &Value) -> Result<(), FeedError> {
    require_strings(p, &["id", "question"])?;
    optional_strings(p, &["selectedOptionID"])?;
    let a = required_array(p, "options")?;
    unique_ids(a)?;
    for o in a {
        require_strings(o, &["id", "text"])?;
        if o["voteCount"].as_i64().is_none_or(|n| n < 0) {
            return Err(invalid("Некорректное число голосов."));
        }
    }
    Ok(())
}
fn voice(v: &Value) -> Result<(), FeedError> {
    media_descriptor(&v["media"])?;
    if date(&v["duration"])? <= 0.0 {
        return Err(invalid("Некорректная длительность."));
    }
    waveform(&v["waveform"])
}
fn comment(c: &Value, post_id: &str) -> Result<(), FeedError> {
    require_strings(c, &["id", "postID", "body"])?;
    if s(c, "postID") != post_id {
        return Err(FeedError::Conflict);
    }
    author(&c["author"])?;
    date(&c["createdAt"])?;
    for k in ["editedAt", "deletedAt"] {
        if present(c, k) {
            date(&c[k])?;
        }
    }
    if present(c, "media") {
        for m in required_array(c, "media")? {
            media_descriptor(m)?;
        }
    }
    if present(c, "sticker") {
        enum_value(string(c, "sticker")?, STICKERS)?;
    }
    if present(c, "voice") {
        voice(&c["voice"])?;
    }
    if present(c, "reply") {
        require_strings(&c["reply"], &["commentID", "authorName", "text"])?;
    }
    if present(c, "reactions") {
        reactions(&c["reactions"])?;
    }
    Ok(())
}
pub(super) fn validate_draft_shape(d: &Value) -> Result<(), FeedError> {
    object(d)?;
    require_strings(d, &["id", "kind", "category", "title", "body"])?;
    enum_value(s(d, "kind"), &["text", "photoCarousel", "question", "poll"])?;
    enum_value(s(d, "category"), CATEGORIES)?;
    strings(&d["tags"])?;
    for m in required_array(d, "media")? {
        media_descriptor(m)?;
    }
    if present(d, "community") {
        author(&d["community"])?;
    }
    if present(d, "poll") {
        poll(&d["poll"])?;
    }
    Ok(())
}
pub(super) fn validate_comment_draft_shape(d: &Value) -> Result<(), FeedError> {
    object(d)?;
    require_strings(d, &["id", "postID", "body"])?;
    for m in required_array(d, "media")? {
        media_descriptor(m)?;
    }
    if present(d, "sticker") {
        enum_value(string(d, "sticker")?, STICKERS)?;
    }
    if present(d, "voice") {
        voice(&d["voice"])?;
    }
    optional_strings(d, &["replyToCommentID"])
}
fn assignment(v: &Value) -> Result<(), FeedError> {
    enum_value(string(v, "role")?, ROLES)?;
    optional_strings(v, &["communityID", "category"])?;
    if let Some(k) = opt_s(v, "category") {
        enum_value(k, CATEGORIES)?;
    }
    Ok(())
}

pub(super) fn validate_document(context: &Context, d: &Value) -> Result<(), FeedError> {
    if context.account_id.is_empty() || context.account_id.len() > 128 || context.user_id.is_empty()
    {
        return Err(FeedError::InvalidIdentifier);
    }
    for r in &context.roles {
        enum_value(&r.role, ROLES)?;
        if let Some(k) = &r.category {
            enum_value(k, CATEGORIES)?;
        }
    }
    object(d)?;
    let version = d["schema"]
        .as_u64()
        .ok_or(invalid("Не указан формат ленты."))?;
    if version != 1 {
        return Err(FeedError::UnsupportedVersion(
            u32::try_from(version).unwrap_or(u32::MAX),
        ));
    }
    if string(d, "accountID")? != context.account_id {
        return Err(FeedError::AccountMismatch);
    }
    if string(d, "ownerID")? != context.user_id {
        return Err(FeedError::ActorMismatch);
    }
    let posts = required_array(d, "posts")?;
    unique_ids(posts)?;
    let mut comment_ids = BTreeSet::new();
    for p in posts {
        require_strings(p, &["id", "kind", "category", "title", "body"])?;
        author(&p["author"])?;
        if present(p, "community") {
            author(&p["community"])?;
        }
        enum_value(s(p, "kind"), &["text", "photoCarousel", "question", "poll"])?;
        enum_value(s(p, "category"), CATEGORIES)?;
        strings(&p["tags"])?;
        for m in required_array(p, "media")? {
            media_descriptor(m)?;
        }
        date(&p["createdAt"])?;
        for k in ["editedAt", "deletedAt"] {
            if present(p, k) {
                date(&p[k])?;
            }
        }
        if p["likeCount"].as_i64().is_none_or(|n| n < 0) {
            return Err(invalid("Некорректное число отметок."));
        }
        for k in [
            "isLiked",
            "isSaved",
            "isFollowingAuthor",
            "isCuratorPick",
            "isRemoved",
            "isIllustrative",
        ] {
            boolean(p, k)?;
        }
        if present(p, "isFollowingCommunity") {
            boolean(p, "isFollowingCommunity")?;
        }
        if present(p, "reactions") {
            reactions(&p["reactions"])?;
        }
        if present(p, "poll") {
            poll(&p["poll"])?;
        }
        optional_strings(p, &["acceptedAnswerID"])?;
        for c in required_array(p, "comments")? {
            comment(c, s(p, "id"))?;
            if !comment_ids.insert(s(c, "id")) {
                return Err(FeedError::Conflict);
            }
        }
    }
    let snap = &d["snapshot"];
    object(snap)?;
    let prefs = &snap["preferences"];
    object(prefs)?;
    for k in [
        "interests",
        "followedAuthorIDs",
        "followedCommunityIDs",
        "hiddenPostIDs",
        "notInterestedPostIDs",
        "blockedAuthorIDs",
        "recentSearches",
    ] {
        if present(prefs, k) {
            strings(&prefs[k])?;
        }
    }
    for category in array(prefs, "interests") {
        enum_value(category.as_str().unwrap_or(""), CATEGORIES)?;
    }
    for k in ["modeScrollAnchors", "commentScrollAnchors"] {
        if present(prefs, k) {
            let map = prefs[k]
                .as_object()
                .ok_or(invalid("Некорректные позиции прокрутки."))?;
            for v in map.values() {
                if !v.is_string() {
                    return Err(invalid("Некорректная позиция прокрутки."));
                }
            }
        }
    }
    for k in ["collections", "reports", "audit", "roleGrants"] {
        unique_ids(required_array(snap, k)?)?;
    }
    for c in array(snap, "collections") {
        require_strings(c, &["id", "name"])?;
        strings(&c["postIDs"])?;
    }
    for r in array(snap, "reports") {
        require_strings(
            r,
            &["id", "postID", "reporterID", "reason", "note", "status"],
        )?;
        enum_value(
            s(r, "reason"),
            &["spam", "harassment", "unsafe", "misinformation", "other"],
        )?;
        enum_value(
            s(r, "status"),
            &["open", "dismissed", "removed", "appealed", "restored"],
        )?;
        date(&r["createdAt"])?;
        optional_strings(r, &["resolutionNote", "appealNote"])?;
    }
    for a in array(snap, "audit") {
        require_strings(a, &["id", "postID", "actorID", "action", "note"])?;
        date(&a["createdAt"])?;
        optional_strings(a, &["reportID"])?;
    }
    for g in array(snap, "roleGrants") {
        require_strings(g, &["id", "userID"])?;
        assignment(&g["assignment"])?;
    }
    validate_draft_shape(&snap["draft"])?;
    if present(d, "media") {
        let media = required_array(d, "media")?;
        unique_ids(media)?;
        for m in media {
            media_descriptor(m)?;
        }
    }
    if present(d, "commentDrafts") {
        let drafts = d["commentDrafts"]
            .as_object()
            .ok_or(invalid("Некорректные черновики."))?;
        for (id, draft) in drafts {
            validate_comment_draft_shape(draft)?;
            if s(draft, "postID") != id {
                return Err(FeedError::Conflict);
            }
        }
    }
    Ok(())
}

pub(super) fn select_reaction(
    target: &mut Value,
    wanted: Option<&str>,
    legacy: bool,
) -> Result<(), FeedError> {
    if let Some(w) = wanted {
        enum_value(w, REACTIONS)?;
    }
    if !present(target, "reactions") {
        target["reactions"] = if legacy
            && (target["likeCount"].as_i64().unwrap_or(0) > 0 || flag(target, "isLiked"))
        {
            json!([{"kind":"heart","count":target["likeCount"],"isSelected":flag(target,"isLiked")}])
        } else {
            json!([])
        };
    }
    let reactions = array_mut(target, "reactions");
    for r in reactions.iter_mut() {
        if flag(r, "isSelected") && Some(s(r, "kind")) != wanted {
            r["count"] = json!(r["count"].as_i64().unwrap_or(0).saturating_sub(1).max(0));
            r["isSelected"] = json!(false);
        }
    }
    if let Some(kind) = wanted {
        if let Some(r) = reactions.iter_mut().find(|r| s(r, "kind") == kind) {
            if !flag(r, "isSelected") {
                r["count"] = json!(
                    r["count"]
                        .as_i64()
                        .unwrap_or(0)
                        .checked_add(1)
                        .ok_or(FeedError::CounterExhausted)?
                );
                r["isSelected"] = json!(true);
            }
        } else {
            reactions.push(json!({"kind":kind,"count":1,"isSelected":true}));
        }
    }
    reactions.retain(|r| r["count"].as_i64().unwrap_or(0) != 0 || flag(r, "isSelected"));
    if legacy {
        let heart = array(target, "reactions")
            .iter()
            .find(|r| s(r, "kind") == "heart")
            .cloned();
        target["likeCount"] = heart
            .as_ref()
            .map(|h| h["count"].clone())
            .unwrap_or(json!(0));
        target["isLiked"] = json!(heart.as_ref().is_some_and(|h| flag(h, "isSelected")));
    }
    Ok(())
}

pub(super) fn default_media(m: &Value) -> Value {
    let mut copy = m.clone();
    if !present(&copy, "kind") {
        copy["kind"] = json!("photo");
    }
    copy
}
pub(super) fn equivalent_media(a: &Value, b: &Value) -> bool {
    let known = [
        "id",
        "relativePath",
        "width",
        "height",
        "byteCount",
        "kind",
        "durationSeconds",
        "mimeType",
        "waveform",
    ];
    let a = default_media(a);
    let b = default_media(b);
    known.iter().all(|k| {
        if ["durationSeconds", "waveform"].contains(k) {
            equivalent_wire_value(&a[*k], &b[*k])
        } else {
            a[*k] == b[*k]
        }
    })
}

/// Equality of known Foundation Double fields is numeric. Their raw decimal
/// spelling is still kept in the stored document, including on retries.
pub(super) fn equivalent_wire_value(a: &Value, b: &Value) -> bool {
    match (a, b) {
        (Value::Number(_), Value::Number(_)) => {
            a == b
                || a.as_f64()
                    .zip(b.as_f64())
                    .is_some_and(|(a, b)| a.is_finite() && b.is_finite() && a == b)
        }
        (Value::Array(a), Value::Array(b)) => {
            a.len() == b.len() && a.iter().zip(b).all(|(a, b)| equivalent_wire_value(a, b))
        }
        _ => a == b,
    }
}
