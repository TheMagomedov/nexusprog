//! Executable behavior contracts for the production document domain. Fixtures
//! describe DTOs and user outcomes; no historical implementation is embedded.
use nexus_core::feed::{
    FeedError,
    document::{Context, DocumentState, RoleAssignment},
};
use serde_json::{Value, json};
fn id(n: u64) -> String {
    format!("00000000-0000-4000-8000-{n:012x}")
}
fn context() -> Context {
    Context {
        account_id: "учётная-😀".into(),
        user_id: "me".into(),
        display_name: "Моё имя".into(),
        roles: vec![],
    }
}
fn admin() -> Context {
    let mut c = context();
    c.roles.push(RoleAssignment {
        role: "administrator".into(),
        community_id: None,
        category: None,
    });
    c
}
fn post(key: &str, owner: &str, time: Value) -> Value {
    json!({"id":key,"author":{"id":owner,"name":owner,"authorExtension":{"future":1}},"kind":"text","category":"technology","title":"Заголовок","body":"Текст","tags":["rust"],"media":[],"createdAt":time,"likeCount":2,"isLiked":false,"isSaved":false,"isFollowingAuthor":false,"comments":[],"isCuratorPick":false,"isRemoved":false,"isIllustrative":true,"futurePost":{"counter":9007199254740993u64}})
}
fn state_with(ctx: Context, posts: Vec<Value>) -> DocumentState {
    DocumentState::empty(ctx, &id(1), posts).unwrap()
}
fn state() -> DocumentState {
    state_with(
        context(),
        vec![
            post("p", "me", json!(1.125)),
            post("q", "other", json!(2.25)),
        ],
    )
}
fn command(op: &str) -> Value {
    json!({"op":op,"now":1000.123456789,"ids":{"id":id(100),"newDraftID":id(101),"auditID":id(102)}})
}
fn action(state: &mut DocumentState, a: Value, n: u64) -> Result<Value, FeedError> {
    let mut c = command("perform");
    c["action"] = a;
    c["ids"] = json!({"id":id(n),"newDraftID":id(n+1),"auditID":id(n+2)});
    state.execute(c)
}
fn get(state: &mut DocumentState, key: &str) -> Value {
    state.execute(json!({"op":"post","postID":key})).unwrap()
}
fn snap(state: &mut DocumentState) -> Value {
    state.execute(json!({"op":"snapshot"})).unwrap()
}
fn page(state: &mut DocumentState, query: Value, limit: i64, cursor: Value) -> Value {
    let mut c = command("page");
    c["query"] = query;
    c["limit"] = json!(limit);
    c["cursor"] = cursor;
    state.execute(c).unwrap()
}
fn draft(n: u64) -> Value {
    json!({"id":id(n),"kind":"text","category":"technology","title":"","body":"Новый текст","tags":[],"media":[]})
}
fn comment(n: u64, post: &str, body: &str) -> Value {
    json!({"id":id(n),"postID":post,"body":body,"media":[]})
}
fn save(state: &mut DocumentState, op: &str, draft: Value) -> Result<Value, FeedError> {
    let mut c = command(op);
    c["draft"] = draft;
    state.execute(c)
}
fn media(n: u64, ext: &str) -> Value {
    json!({"id":id(n),"relativePath":format!("{}.{ext}",id(n)),"width":80,"height":60,"byteCount":32,"kind":"photo","futureMedia":{"color":"wide"}})
}
fn register(state: &mut DocumentState, m: Value) {
    let mut c = command("register_media");
    c["media"] = m;
    state.execute(c).unwrap();
}

#[test]
fn legacy_round_trip_preserves_complete_document_and_precise_numbers() {
    let mut d = state().document().clone();
    d["futureRoot"] = json!({"nested":[1,{"valid":true}],"large":u64::MAX});
    d["posts"][0]["createdAt"] = serde_json::from_str("813456789.123456789123456789").unwrap();
    d["posts"][0]["futurePost"]["decimal"] =
        serde_json::from_str("0.000000000000000000000123").unwrap();
    d["posts"][0]["comments"] = json!([{"id":"old-comment","postID":"p","author":{"id":"other","name":"Имя"},"body":"старый","createdAt":-42.25,"reply":{"commentID":"unknown-historical","authorName":"Удалённый","text":"Версия неизвестна","futureQuote":7}}]);
    d["snapshot"]["draft"]["futureDraft"] = json!(["extension"]);
    let original = serde_json::to_vec(&d).unwrap();
    let mut s = DocumentState::import_legacy(context(), &original).unwrap();
    assert_eq!(
        serde_json::from_slice::<Value>(&s.legacy_json().unwrap()).unwrap(),
        d
    );
    assert_eq!(s.revision(), 0);
    let bytes = s.snapshot_json().unwrap();
    s = DocumentState::from_json(context(), &bytes).unwrap();
    action(
        &mut s,
        json!({"kind":"set_saved","postID":"p","value":true}),
        10,
    )
    .unwrap();
    let current = s.document();
    assert_eq!(current["futureRoot"], d["futureRoot"]);
    assert_eq!(current["posts"][0]["createdAt"], d["posts"][0]["createdAt"]);
    assert_eq!(
        current["posts"][0]["futurePost"],
        d["posts"][0]["futurePost"]
    );
    assert_eq!(current["posts"][0]["comments"], d["posts"][0]["comments"]);
    assert!(
        current["posts"][0]["comments"][0]["reply"]
            .get("sourceRevision")
            .is_none()
    );
    assert!(
        String::from_utf8(s.legacy_json().unwrap())
            .unwrap()
            .contains("813456789.123456789123456789")
    );
}
#[test]
fn import_rejects_unknown_version_duplicates_and_cross_account_without_repair() {
    let d = state().legacy_json().unwrap();
    let mut c = context();
    c.account_id = "other".into();
    assert_eq!(
        DocumentState::import_legacy(c, &d).unwrap_err(),
        FeedError::AccountMismatch
    );
    let mut v: Value = serde_json::from_slice(&d).unwrap();
    v["schema"] = json!(9);
    assert_eq!(
        DocumentState::import_legacy(context(), &serde_json::to_vec(&v).unwrap()).unwrap_err(),
        FeedError::UnsupportedVersion(9)
    );
    let raw =
        String::from_utf8(d)
            .unwrap()
            .replacen("\"schema\":1", "\"schema\":1,\"schema\":1", 1);
    assert!(DocumentState::import_legacy(context(), raw.as_bytes()).is_err());
}
#[test]
fn all_mutations_are_atomic_and_counter_exhaustion_never_wraps() {
    let mut s = state();
    let before = s.snapshot_json().unwrap();
    let mut cmd = command("perform");
    cmd["action"] =
        json!({"kind":"update_post","postID":"p","title":"new","body":"body","tags":[]});
    cmd["ids"].as_object_mut().unwrap().remove("auditID");
    assert!(s.execute(cmd).is_err());
    assert_eq!(s.snapshot_json().unwrap(), before);
    let mut v: Value = serde_json::from_slice(&before).unwrap();
    v["revision"] = json!(u64::MAX);
    let mut full = DocumentState::from_json(context(), &serde_json::to_vec(&v).unwrap()).unwrap();
    let b = full.snapshot_json().unwrap();
    assert_eq!(
        action(
            &mut full,
            json!({"kind":"set_saved","postID":"p","value":true}),
            20
        )
        .unwrap_err(),
        FeedError::CounterExhausted
    );
    assert_eq!(full.snapshot_json().unwrap(), b);
}
#[test]
fn reactions_switch_idempotently_and_sync_legacy_hearts() {
    let mut s = state();
    action(
        &mut s,
        json!({"kind":"set_like","postID":"q","value":true}),
        10,
    )
    .unwrap();
    assert_eq!(get(&mut s, "q")["likeCount"], 3);
    let revision = s.revision();
    action(
        &mut s,
        json!({"kind":"set_like","postID":"q","value":true}),
        11,
    )
    .unwrap();
    assert_eq!(s.revision(), revision);
    action(
        &mut s,
        json!({"kind":"set_reaction","postID":"q","reaction":"fire"}),
        12,
    )
    .unwrap();
    let p = get(&mut s, "q");
    assert_eq!(p["likeCount"], 2);
    assert_eq!(p["isLiked"], false);
    assert_eq!(p["reactions"][1]["count"], 1);
    action(
        &mut s,
        json!({"kind":"set_like","postID":"q","value":false}),
        13,
    )
    .unwrap();
    assert_eq!(get(&mut s, "q")["reactions"][1]["isSelected"], true);
    action(
        &mut s,
        json!({"kind":"set_reaction","postID":"q","reaction":null}),
        14,
    )
    .unwrap();
    assert_eq!(get(&mut s, "q")["reactions"].as_array().unwrap().len(), 1);
}
#[test]
fn preferences_projection_filtering_search_and_collection_order_work() {
    let mut s = state();
    action(
        &mut s,
        json!({"kind":"set_following","authorID":"other","value":true}),
        10,
    )
    .unwrap();
    assert_eq!(get(&mut s, "q")["isFollowingAuthor"], true);
    let p = page(&mut s, json!({"mode":"subscriptions"}), 20, Value::Null);
    assert_eq!(p["items"].as_array().unwrap().len(), 1);
    for (kind, value) in [
        ("set_hidden", true),
        ("set_hidden", false),
        ("set_not_interested", true),
    ] {
        action(&mut s, json!({"kind":kind,"postID":"q","value":value}), 20).unwrap();
    }
    assert_eq!(
        page(&mut s, json!({}), 20, Value::Null)["items"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    action(
        &mut s,
        json!({"kind":"set_not_interested","postID":"q","value":false}),
        21,
    )
    .unwrap();
    action(
        &mut s,
        json!({"kind":"set_blocked","authorID":"other","value":true}),
        22,
    )
    .unwrap();
    assert!(
        action(
            &mut s,
            json!({"kind":"set_saved","postID":"q","value":true}),
            23
        )
        .is_err()
    );
    action(
        &mut s,
        json!({"kind":"set_blocked","authorID":"other","value":false}),
        24,
    )
    .unwrap();
    action(
        &mut s,
        json!({"kind":"create_collection","name":"  Читаю  "}),
        30,
    )
    .unwrap();
    let collection = id(30);
    for post in ["q", "p"] {
        action(&mut s,json!({"kind":"set_collection_post","collectionID":collection,"postID":post,"included":true}),31).unwrap();
    }
    assert_eq!(snap(&mut s)["collections"][0]["postIDs"], json!(["q", "p"]));
    action(
        &mut s,
        json!({"kind":"set_saved","postID":"q","value":false}),
        32,
    )
    .unwrap();
    assert_eq!(snap(&mut s)["collections"][0]["postIDs"], json!(["p"]));
    action(
        &mut s,
        json!({"kind":"rename_collection","id":collection,"name":"Избранное"}),
        33,
    )
    .unwrap();
    assert_eq!(
        page(&mut s, json!({"collectionID":collection}), 10, Value::Null)["items"][0]["id"],
        "p"
    );
    action(
        &mut s,
        json!({"kind":"delete_collection","id":collection}),
        34,
    )
    .unwrap();
    assert!(snap(&mut s)["collections"].as_array().unwrap().is_empty());
    for text in ["  Rust  ", "swift", "RUST"] {
        action(&mut s, json!({"kind":"remember_search","text":text}), 40).unwrap();
    }
    assert_eq!(
        snap(&mut s)["preferences"]["recentSearches"],
        json!(["RUST", "swift"])
    );
    action(&mut s, json!({"kind":"clear_recent_searches"}), 41).unwrap();
    action(
        &mut s,
        json!({"kind":"set_mode_scroll_anchor","mode":"forYou","postID":"feed-top"}),
        42,
    )
    .unwrap();
    assert_eq!(
        snap(&mut s)["preferences"]["modeScrollAnchors"]["forYou"],
        "feed-top"
    );
}
#[test]
fn keyset_pages_keep_cutoff_and_restore_after_process_restart() {
    let mut posts = vec![
        post("a", "other", json!(2)),
        post("b", "other", json!(2)),
        post("c", "other", json!(3)),
    ];
    posts[0]["category"] = json!("design");
    let mut s = state_with(context(), posts);
    action(
        &mut s,
        json!({"kind":"set_interests","values":["design"]}),
        10,
    )
    .unwrap();
    let first = page(&mut s, json!({}), 1, Value::Null);
    assert_eq!(first["items"][0]["id"], "a");
    let cursor = first["nextCursor"].clone();
    s = DocumentState::from_json(context(), &s.snapshot_json().unwrap()).unwrap();
    let second = page(&mut s, json!({}), 1, cursor.clone());
    assert_eq!(second["items"][0]["id"], "c");
    let third = page(&mut s, json!({}), 1, second["nextCursor"].clone());
    assert_eq!(third["items"][0]["id"], "b");
    assert!(third["nextCursor"].is_null());
    action(&mut s, json!({"kind":"set_interests","values":[]}), 11).unwrap();
    let mut q = command("page");
    q["query"] = json!({});
    q["cursor"] = cursor;
    assert_eq!(s.execute(q).unwrap_err(), FeedError::StaleCursor);
}
#[test]
fn foundation_locale_matches_are_revision_bound_but_cannot_bypass_visibility() {
    let mut s = state();
    let mut c = command("page");
    c["query"] = json!({"search":"platform locale result"});
    c["matchRevision"] = json!(s.revision());
    c["localeMatchPostIDs"] = json!(["q"]);
    assert_eq!(s.execute(c.clone()).unwrap()["items"][0]["id"], "q");
    action(
        &mut s,
        json!({"kind":"set_hidden","postID":"q","value":true}),
        1,
    )
    .unwrap();
    assert_eq!(s.execute(c.clone()).unwrap_err(), FeedError::StaleCursor);
    c["matchRevision"] = json!(s.revision());
    assert!(
        s.execute(c).unwrap()["items"]
            .as_array()
            .unwrap()
            .is_empty()
    );
}
#[test]
fn publish_retry_late_autosave_grapheme_limits_and_unknown_draft_fields() {
    let mut s = state();
    let mut d = draft(1);
    d["futureDraft"] = json!({"future":true});
    d["body"] = json!("👨‍👩‍👧‍👦".repeat(8000));
    save(&mut s, "save_draft", d.clone()).unwrap();
    let mut too_long = d.clone();
    too_long["body"] = json!("👨‍👩‍👧‍👦".repeat(8001));
    assert!(save(&mut s, "save_draft", too_long).is_err());
    let p = save(&mut s, "publish", d.clone()).unwrap();
    assert_eq!(p["futureDraft"], d["futureDraft"]);
    assert_eq!(snap(&mut s)["draft"]["id"], id(101));
    let revision = s.revision();
    assert_eq!(save(&mut s, "publish", d.clone()).unwrap()["id"], id(1));
    save(&mut s, "save_draft", d).unwrap();
    assert_eq!(s.revision(), revision);
    assert_eq!(snap(&mut s)["draft"]["id"], id(101));
    let mut c = command("save_draft");
    c["draft"] = draft(500);
    c["expectedDraftRevision"] = json!(0);
    assert_eq!(s.execute(c).unwrap_err(), FeedError::StaleDraft);
}
#[test]
fn comments_have_stable_retries_quotes_reactions_edits_tombstones_and_anchors() {
    let mut s = state();
    let d = comment(10, "p", "  Первый  ");
    save(&mut s, "save_comment_draft", d.clone()).unwrap();
    action(&mut s, json!({"kind":"submit_comment","draft":d}), 20).unwrap();
    let revision = s.revision();
    save(&mut s, "save_comment_draft", comment(10, "p", "stale text")).unwrap();
    assert_eq!(s.revision(), revision);
    action(
        &mut s,
        json!({"kind":"submit_comment","draft":comment(10,"p","Первый")}),
        21,
    )
    .unwrap();
    assert_eq!(get(&mut s, "p")["comments"].as_array().unwrap().len(), 1);
    assert!(
        action(
            &mut s,
            json!({"kind":"submit_comment","draft":comment(10,"q","Первый")}),
            22
        )
        .is_err()
    );
    let mut reply = comment(11, "p", "Ответ");
    reply["replyToCommentID"] = json!(id(10));
    action(&mut s, json!({"kind":"submit_comment","draft":reply}), 23).unwrap();
    action(
        &mut s,
        json!({"kind":"edit_comment","postID":"p","commentID":id(10),"body":"Изменён"}),
        24,
    )
    .unwrap();
    assert_eq!(get(&mut s, "p")["comments"][1]["reply"]["text"], "Первый");
    action(
        &mut s,
        json!({"kind":"set_comment_reaction","postID":"p","commentID":id(11),"reaction":"wow"}),
        25,
    )
    .unwrap();
    action(
        &mut s,
        json!({"kind":"set_comment_scroll_anchor","postID":"p","commentID":id(11)}),
        26,
    )
    .unwrap();
    assert_eq!(
        snap(&mut s)["preferences"]["commentScrollAnchors"]["p"],
        id(11)
    );
    action(
        &mut s,
        json!({"kind":"delete_own_comment","postID":"p","commentID":id(10)}),
        27,
    )
    .unwrap();
    let p = get(&mut s, "p");
    assert_eq!(p["comments"][0]["body"], "");
    assert!(p["comments"][0].get("deletedAt").is_some());
    assert_eq!(p["comments"][1]["reply"]["text"], "Первый");
}
#[test]
fn sticker_voice_and_media_fields_survive_save_send_reload_and_quota_checks() {
    let mut s = state();
    let m = media(50, "png");
    register(&mut s, m.clone());
    let mut d = comment(10, "p", "");
    let mut ui_media = m.clone();
    ui_media.as_object_mut().unwrap().remove("futureMedia");
    d["media"] = json!([ui_media]);
    save(&mut s, "save_comment_draft", d.clone()).unwrap();
    action(&mut s, json!({"kind":"submit_comment","draft":d}), 30).unwrap();
    assert_eq!(
        get(&mut s, "p")["comments"][0]["media"][0]["futureMedia"],
        m["futureMedia"]
    );
    let mut sticker = comment(11, "p", "");
    sticker["sticker"] = json!("nexus-hello-v1");
    action(&mut s, json!({"kind":"submit_comment","draft":sticker}), 31).unwrap();
    let voice_media = json!({"id":id(51),"relativePath":format!("{}.m4a",id(51)),"width":0,"height":0,"byteCount":512,"kind":"audio","durationSeconds":10.25,"mimeType":"audio/mp4","waveform":[0.0,0.5,1.0]});
    register(&mut s, voice_media.clone());
    let mut voice = comment(12, "p", "");
    voice["voice"] = json!({"media":voice_media,"duration":10.25,"waveform":[0.0,0.5,1.0],"futureVoice":"retain"});
    save(&mut s, "save_comment_draft", voice.clone()).unwrap();
    action(&mut s, json!({"kind":"submit_comment","draft":voice}), 32).unwrap();
    s = DocumentState::from_json(context(), &s.snapshot_json().unwrap()).unwrap();
    let p = get(&mut s, "p");
    assert_eq!(p["comments"][2]["voice"]["futureVoice"], "retain");
    assert_eq!(
        p["comments"][2]["voice"]["waveform"],
        json!([0.0, 0.5, 1.0])
    );
    let before = s.revision();
    let mut invalid = media(99, "png");
    invalid["byteCount"] = json!(13 * 1024 * 1024);
    let mut c = command("register_media");
    c["media"] = invalid;
    assert!(s.execute(c).is_err());
    assert_eq!(s.revision(), before);
}
#[test]
fn poll_vote_switch_and_accepted_answer_permissions_are_independent() {
    let mut s = state();
    let mut d = draft(90);
    d["kind"] = json!("poll");
    d["poll"] = json!({"id":id(91),"question":"Что выбрать?","options":[{"id":id(92),"text":"Rust","voteCount":0},{"id":id(93),"text":"Swift","voteCount":0}]});
    save(&mut s, "publish", d).unwrap();
    action(
        &mut s,
        json!({"kind":"vote","postID":id(90),"optionID":id(92)}),
        94,
    )
    .unwrap();
    action(
        &mut s,
        json!({"kind":"vote","postID":id(90),"optionID":id(93)}),
        95,
    )
    .unwrap();
    let p = get(&mut s, &id(90));
    assert_eq!(p["poll"]["options"][0]["voteCount"], 0);
    assert_eq!(p["poll"]["options"][1]["voteCount"], 1);
    let mut d = draft(200);
    d["kind"] = json!("question");
    d["title"] = json!("Вопрос");
    save(&mut s, "publish", d).unwrap();
    action(
        &mut s,
        json!({"kind":"add_comment","postID":id(200),"body":"Ответ"}),
        201,
    )
    .unwrap();
    action(
        &mut s,
        json!({"kind":"accept_answer","postID":id(200),"commentID":id(201)}),
        205,
    )
    .unwrap();
    assert_eq!(get(&mut s, &id(200))["acceptedAnswerID"], id(201));
    action(
        &mut s,
        json!({"kind":"delete_own_comment","postID":id(200),"commentID":id(201)}),
        210,
    )
    .unwrap();
    assert!(get(&mut s, &id(200)).get("acceptedAnswerID").is_none());
}
#[test]
fn moderation_appeals_restore_and_author_delete_have_distinct_states() {
    let mut s = state_with(admin(), vec![post("p", "me", json!(1))]);
    action(
        &mut s,
        json!({"kind":"report","postID":"p","reason":"other","note":"Проверить"}),
        10,
    )
    .unwrap();
    action(
        &mut s,
        json!({"kind":"resolve_report","id":id(10),"decision":"remove","note":"Причина"}),
        20,
    )
    .unwrap();
    assert_eq!(get(&mut s, "p")["isRemoved"], true);
    action(
        &mut s,
        json!({"kind":"appeal_report","id":id(10),"note":"Объяснение"}),
        30,
    )
    .unwrap();
    action(
        &mut s,
        json!({"kind":"resolve_report","id":id(10),"decision":"restore","note":"Проверено"}),
        40,
    )
    .unwrap();
    assert_eq!(get(&mut s, "p")["isRemoved"], false);
    action(
        &mut s,
        json!({"kind":"report","postID":"p","reason":"spam","note":""}),
        50,
    )
    .unwrap();
    action(
        &mut s,
        json!({"kind":"resolve_report","id":id(50),"decision":"remove","note":"Причина"}),
        60,
    )
    .unwrap();
    action(
        &mut s,
        json!({"kind":"appeal_report","id":id(50),"note":"Объяснение"}),
        70,
    )
    .unwrap();
    action(&mut s, json!({"kind":"delete_own_post","postID":"p"}), 80).unwrap();
    assert!(
        action(
            &mut s,
            json!({"kind":"resolve_report","id":id(50),"decision":"restore","note":"Нет"}),
            90
        )
        .is_err()
    );
    assert_eq!(snap(&mut s)["audit"].as_array().unwrap().len(), 8);
}
#[test]
fn roles_are_explicit_and_scope_checked_for_editor_curator_moderator_and_admin() {
    let mut c = context();
    c.roles.push(RoleAssignment {
        role: "administrator".into(),
        community_id: Some("c1".into()),
        category: Some("technology".into()),
    });
    let mut p = post("p", "other", json!(1));
    p["community"] = json!({"id":"c1","name":"Сообщество"});
    let mut s = state_with(c.clone(), vec![p]);
    action(
        &mut s,
        json!({"kind":"set_following_community","communityID":"c1","value":true}),
        5,
    )
    .unwrap();
    assert_eq!(get(&mut s, "p")["isFollowingCommunity"], true);
    action(
        &mut s,
        json!({"kind":"set_curator_pick","postID":"p","value":true}),
        10,
    )
    .unwrap();
    assert!(
        action(
            &mut s,
            json!({"kind":"grant_role","userID":"me","role":"administrator"}),
            20
        )
        .is_err()
    );
    action(&mut s,json!({"kind":"grant_role","userID":"me","role":"owner","communityID":"c1","category":"technology"}),30).unwrap();
    assert_eq!(snap(&mut s)["roleGrants"].as_array().unwrap().len(), 1);
    let mut editor = draft(80);
    editor["community"] = json!({"id":"c1","name":"Сообщество"});
    save(&mut s, "publish", editor.clone()).unwrap();
    editor["id"] = json!(id(81));
    editor["category"] = json!("design");
    assert_eq!(
        save(&mut s, "publish", editor).unwrap_err(),
        FeedError::PermissionDenied
    );
    action(&mut s, json!({"kind":"revoke_role","grantID":id(30)}), 40).unwrap();
    assert!(snap(&mut s)["roleGrants"].as_array().unwrap().is_empty());
    c.roles.clear();
    s = DocumentState::from_json(c, &s.snapshot_json().unwrap()).unwrap();
    assert_eq!(
        action(
            &mut s,
            json!({"kind":"set_curator_pick","postID":"p","value":false}),
            50
        )
        .unwrap_err(),
        FeedError::PermissionDenied
    );
}
#[test]
fn media_cleanup_only_releases_explicitly_removed_references_not_imported_orphans() {
    let mut s = state();
    let m = media(600, "jpg");
    let orphan = media(601, "png");
    register(&mut s, m.clone());
    register(&mut s, orphan.clone());
    let mut d = draft(1);
    d["kind"] = json!("photoCarousel");
    d["media"] = json!([m]);
    save(&mut s, "save_draft", d.clone()).unwrap();
    save(&mut s, "publish", d).unwrap();
    assert_eq!(s.document()["media"].as_array().unwrap().len(), 2);
    action(&mut s,json!({"kind":"update_post","postID":id(1),"title":"title","body":"body","tags":[],"media":[]}),610).unwrap();
    assert_eq!(s.document()["media"], json!([orphan]));
    action(
        &mut s,
        json!({"kind":"set_saved","postID":"p","value":true}),
        620,
    )
    .unwrap();
    assert_eq!(s.document()["media"].as_array().unwrap().len(), 1);
}
#[test]
fn localized_recent_search_matches_require_the_same_revision() {
    let mut s = state();
    action(
        &mut s,
        json!({"kind":"remember_search","text":"Ångström"}),
        1,
    )
    .unwrap();
    let mut c = command("perform");
    c["action"] = json!({"kind":"remember_search","text":"ångström"});
    c["equalSearches"] = json!(["Ångström"]);
    c["matchRevision"] = json!(0);
    assert_eq!(s.execute(c.clone()).unwrap_err(), FeedError::StaleCursor);
    c["matchRevision"] = json!(s.revision());
    s.execute(c).unwrap();
    assert_eq!(
        snap(&mut s)["preferences"]["recentSearches"],
        json!(["ångström"])
    );
}
#[test]
fn foundation_double_reencoding_is_equal_without_rewriting_source_numbers() {
    let mut s = state();
    let mut original:Value=serde_json::from_str(r#"{"id":"00000000-0000-4000-8000-000000000001","relativePath":"00000000-0000-4000-8000-000000000001.m4a","width":0,"height":0,"byteCount":512,"kind":"audio","durationSeconds":10.000,"waveform":[0.00,0.50,1.00]}"#).unwrap();
    original["id"] = json!(id(700));
    original["relativePath"] = json!(format!("{}.m4a", id(700)));
    register(&mut s, original.clone());
    let mut ui = original.clone();
    ui["durationSeconds"] = json!(10);
    ui["waveform"] = json!([0, 0.5, 1]);
    let mut d = comment(701, "p", "");
    d["voice"] = json!({"media":ui,"duration":10,"waveform":[0,0.5,1]});
    action(
        &mut s,
        json!({"kind":"submit_comment","draft":d.clone()}),
        710,
    )
    .unwrap();
    let revision = s.revision();
    d["voice"]["duration"] = json!(10.0);
    d["voice"]["waveform"] = json!([0.0, 0.5, 1.0]);
    action(&mut s, json!({"kind":"submit_comment","draft":d}), 720).unwrap();
    assert_eq!(s.revision(), revision);
    assert_eq!(
        get(&mut s, "p")["comments"][0]["voice"]["media"]["durationSeconds"],
        original["durationSeconds"]
    );
}
#[test]
fn explicit_empty_reactions_override_legacy_like_fallback() {
    let mut p = post("p", "me", json!(0));
    p["reactions"] = json!([]);
    p["isLiked"] = json!(true);
    let mut s = state_with(context(), vec![p]);
    action(
        &mut s,
        json!({"kind":"set_like","postID":"p","value":false}),
        1,
    )
    .unwrap();
    assert_eq!(get(&mut s, "p")["likeCount"], 0);
    assert_eq!(get(&mut s, "p")["isLiked"], false);
}
#[test]
fn canonical_unicode_tags_and_poll_choices_match_foundation_without_rewriting_text() {
    let mut s = state();
    let mut d = draft(1);
    d["tags"] = json!(["e\u{301}", "é", "f"]);
    d["body"] = json!("e\u{301}");
    let p = save(&mut s, "publish", d).unwrap();
    assert_eq!(p["tags"], json!(["f", "e\u{301}"]));
    assert_eq!(p["body"], "e\u{301}");
    action(&mut s,json!({"kind":"update_post","postID":id(1),"title":"","body":"text","tags":["é","e\u{301}","f"]}),300).unwrap();
    assert_eq!(get(&mut s, &id(1))["tags"], json!(["f", "é"]));
    let mut d = draft(400);
    d["kind"] = json!("poll");
    d["poll"] = json!({"id":id(401),"question":"Choice?","options":[{"id":id(402),"text":"É","voteCount":0},{"id":id(403),"text":"E\u{301}","voteCount":0}]});
    assert!(save(&mut s, "publish", d).is_err());
}
