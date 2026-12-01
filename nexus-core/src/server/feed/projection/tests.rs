use super::{ReadError, post, preferences};
use serde_json::{Value, json};

const ID: &str = "2e680ca3-16ae-4a81-ae36-c777a619f856";
const OTHER: &str = "8e640c86-cce8-4161-b221-c31a26ad6990";
const NOW: &str = "2026-12-01T10:12:34Z";

fn basic() -> Value {
    json!({
        "post_id": ID, "revision": "1", "kind": "text", "author": {"actor_id":OTHER,"display_name":""},
        "community_id":null,"category":"life","title":"🇬🇪", "body":{"text":"e\u{301}👩‍💻"},
        "tags":[],"media":[],"poll":null,"created_at":NOW,"edited_at":null,"deleted_at":null,
        "moderation_state":"visible","accepted_answer_id":null,"is_curator_pick":false,
        "counters":{"revision":"1","comments":"0","reactions":{}}, "viewer":{}
    })
}

fn ref_media() -> Value {
    json!({"document_id":ID,"revision":"1","kind":"photo","mime_type":"image/png","byte_size":"1",
           "download_path":format!("/feed/media/{ID}/content")})
}

fn poll() -> Value {
    json!({"poll_id":ID,"options":[{"option_id":ID,"text":"yes","count":"0"},{"option_id":OTHER,"text":"no","count":"0"}],
           "question":"?","selected_option_id":OTHER,"closed_at":null,"revision":"1"})
}

#[test]
fn requires_each_post_field_and_accepts_omitted_defaults() {
    let good = basic();
    assert_eq!(post(&good), Ok(ID));
    for key in good.as_object().unwrap().keys() {
        let mut bad = good.clone();
        bad.as_object_mut().unwrap().remove(key);
        assert_eq!(post(&bad), Err(ReadError::Invalid), "{key}");
    }
    let mut full = good;
    full["record_type"] = json!("post");
    full["visibility"] = json!("authenticated_nexus");
    full["revision"] = json!("9999999999999999999");
    full["author"]["kind"] = json!("channel");
    full["author"]["verification"] = json!("verified");
    full["author"]["avatar"] = ref_media();
    full["viewer"] = json!({"reaction":null,"permissions_revision":null,"permissions_revision_scope":"live_rechecked_unversioned","saved":false,"hidden":false,"not_interested":true,"following_author":true,"following_community":false,"allowed_actions":["new capability from server",""]});
    assert_eq!(post(&full), Ok(ID));
    for (pointer, replacement) in [
        ("/visibility", json!(null)),
        ("/author/kind", json!(null)),
        ("/author/verification", json!(true)),
        ("/viewer/saved", json!(null)),
        ("/viewer/reaction", json!("like")),
        ("/viewer/allowed_actions", json!(null)),
        ("/community_id", json!(1)),
        ("/accepted_answer_id", json!("invalid")),
        ("/tags", json!([null])),
        ("/created_at", json!(0)),
        ("/edited_at", json!("invalid date")),
        ("/record_type", json!("comment")),
    ] {
        let mut bad = full.clone();
        *bad.pointer_mut(pointer).unwrap() = replacement;
        assert_eq!(post(&bad), Err(ReadError::Invalid), "{pointer}");
    }
}

#[test]
fn rejects_unauthorized_exact_posts_but_not_not_interested() {
    let mut value = basic();
    value["viewer"]["not_interested"] = json!(true);
    assert_eq!(post(&value), Ok(ID));
    for (key, replacement) in [
        ("deleted_at", json!(NOW)),
        ("moderation_state", json!("removed")),
        ("viewer", json!({"hidden":true})),
    ] {
        let mut unavailable = value.clone();
        unavailable[key] = replacement;
        assert_eq!(post(&unavailable), Err(ReadError::Unavailable));
    }
    value["viewer"]["hidden"] = json!("true");
    assert_eq!(post(&value), Err(ReadError::Invalid));
}

#[test]
fn media_uses_the_same_uuid_on_an_exact_authenticated_route_for_post_and_avatar() {
    for place in ["media", "avatar"] {
        let mut v = basic();
        let mut m = ref_media();
        m["width"] = json!(null);
        m["height"] = json!(100);
        m["duration_ms"] = json!(0);
        for (route, pass) in [
            (format!("/api/feed/media/{ID}/content"), true),
            (format!("/feed/media/{ID}/content"), true),
            (format!("/feed/media/{OTHER}/content"), false),
            (
                format!("https://example.test/feed/media/{ID}/content"),
                false,
            ),
            (format!("//feed/media/{ID}/content"), false),
            (format!("/feed/media/{ID}/content?x=1"), false),
            (format!("/feed/media/{ID}/content#fragment"), false),
            (format!("/feed/media/{ID}/content/"), false),
            (format!("/feed/media/../{ID}/content"), false),
            (format!("/feed/media/{ID}/%63ontent"), false),
        ] {
            m["download_path"] = json!(route);
            if place == "avatar" {
                v["author"]["avatar"] = m.clone();
            } else {
                v["media"] = json!([m]);
            }
            assert_eq!(post(&v).is_ok(), pass, "{place} {route}");
        }
    }
    let mut v = basic();
    let mut m = ref_media();
    m["width"] = json!(1.5);
    v["media"] = json!([m]);
    assert_eq!(post(&v), Err(ReadError::Invalid));
}

#[test]
fn checks_unicode_scalar_spans_and_rich_text_bounds_without_rejecting_overlap() {
    let mut v = basic();
    v["body"]["entities"] = json!([{"type":"bold","offset":2,"length":3},{"type":"mention","offset":3,"length":1,"user_id":OTHER},{"type":"link","offset":1,"length":2,"url":"https://example.test/путь"}]);
    v["search_highlights"] =
        json!([{"field":"title","offset":1,"length":1},{"field":"body","offset":4,"length":1}]);
    assert_eq!(post(&v), Ok(ID));
    for (path, bad) in [
        ("/body/entities/0/length", json!(4)),
        ("/body/entities/0/offset", json!(-1)),
        ("/body/entities/0/length", json!(0)),
        ("/body/entities/0/type", json!("unknown")),
        ("/body/entities/1/user_id", json!("bad")),
        ("/body/entities/2/url", json!("http://")),
        ("/body/entities/2/url", json!("https://bad path")),
        ("/body/entities/2/url", json!("ftp://host")),
        ("/search_highlights/0/length", json!(2)),
        ("/search_highlights/1/offset", json!(u64::MAX)),
        ("/search_highlights/0/field", json!("author")),
        ("/search_highlights", json!(null)),
    ] {
        let mut invalid = v.clone();
        *invalid.pointer_mut(path).unwrap() = bad;
        assert_eq!(post(&invalid), Err(ReadError::Invalid), "{path}");
    }
    let entity = json!({"type":"code","offset":19_999,"length":1});
    v["body"] = json!({"text":"😀".repeat(20_000),"entities":vec![entity.clone();128],"encoding_version":1});
    assert_eq!(post(&v), Ok(ID));
    v["body"]["entities"].as_array_mut().unwrap().push(entity);
    assert_eq!(post(&v), Err(ReadError::Invalid));
    v["body"]["entities"] = json!([]);
    v["body"]["text"] = json!("😀".repeat(20_001));
    assert_eq!(post(&v), Err(ReadError::Invalid));
}

#[test]
fn counts_and_total_votes_fit_swift_int_without_narrowing_revision_strings() {
    let mut v = basic();
    v["kind"] = json!("poll");
    v["poll"] = poll();
    v["counters"]["reactions"] = json!({"heart":i64::MAX.to_string()});
    v["counters"]["comments"] = json!(i64::MAX.to_string());
    v["poll"]["options"][0]["count"] = json!(i64::MAX.to_string());
    v["media"] = json!([ref_media()]);
    assert_eq!(post(&v), Ok(ID));
    for pointer in [
        "/poll/options/0/count",
        "/counters/comments",
        "/counters/reactions/heart",
        "/media/0/byte_size",
    ] {
        for bad in [
            json!("9223372036854775808"),
            json!("01"),
            json!("-1"),
            json!(1),
        ] {
            let mut invalid = v.clone();
            *invalid.pointer_mut(pointer).unwrap() = bad;
            assert_eq!(post(&invalid), Err(ReadError::Invalid), "{pointer}");
        }
    }
    v["poll"]["options"][1]["count"] = json!("1");
    assert_eq!(post(&v), Err(ReadError::Invalid));
    v["poll"]["options"][0]["count"] = json!((i64::MAX - 1).to_string());
    assert_eq!(post(&v), Ok(ID));
    for (path, bad) in [
        ("/poll/options/0/option_id", json!(OTHER.to_uppercase())),
        (
            "/poll/selected_option_id",
            json!("11111111-2222-3333-4444-555555555555"),
        ),
        ("/counters/reactions", json!({"like":"1"})),
    ] {
        let mut invalid = v.clone();
        *invalid.pointer_mut(path).unwrap() = bad;
        assert_eq!(post(&invalid), Err(ReadError::Invalid), "{path}");
    }
    v["poll"]["selected_option_id"] = Value::Null;
    v["poll"]["options"] = json!([]);
    assert_eq!(post(&v), Ok(ID));
}

#[test]
fn preferences_check_optional_collections_and_nullable_tombstones() {
    assert_eq!(preferences(&json!({"revision":"1"})), Ok(()));
    let collection =
        json!({"collection_id":ID,"name":"","revision":"7","post_ids":[OTHER],"deleted_at":null});
    let good = json!({"revision":"2","record_type":"preferences","interests":["design","questions"],"bookmarks":[ID],"hidden":[OTHER],"not_interested":[ID],"followed_authors":[],"followed_communities":[],"blocked_authors":[],"collections":[collection]});
    assert_eq!(preferences(&good), Ok(()));
    let mut deleted = good.clone();
    deleted["collections"][0]["deleted_at"] = json!(NOW);
    assert_eq!(preferences(&deleted), Ok(()));
    for (path, bad) in [
        ("/revision", json!("0")),
        ("/collections", json!(null)),
        ("/collections", json!([collection, collection])),
        (
            "/collections/0/post_ids",
            json!([OTHER, OTHER.to_uppercase()]),
        ),
        ("/collections/0/deleted_at", json!(0)),
        ("/hidden", json!(null)),
        ("/interests", json!(["other"])),
        ("/followed_communities", json!(["bad"])),
    ] {
        let mut invalid = good.clone();
        *invalid.pointer_mut(path).unwrap() = bad;
        assert_eq!(preferences(&invalid), Err(ReadError::Invalid), "{path}");
    }
    for key in collection.as_object().unwrap().keys() {
        let mut invalid = good.clone();
        invalid["collections"][0]
            .as_object_mut()
            .unwrap()
            .remove(key);
        assert_eq!(preferences(&invalid), Err(ReadError::Invalid), "{key}");
    }
}
