use super::*;
const DRAFT: &str = "60000000-0000-4000-8000-000000000001";
const DRAFT_REVISION: &str = "60000000-0000-4000-8000-000000000002";
const REPLY: &str = "70000000-0000-4000-8000-000000000001";
const QUOTE: &str = "70000000-0000-4000-8000-000000000002";

fn rich() -> Value {
    // The UTF-16 offset of @ is four. The wire offset counts three Unicode scalar values.
    json!({"text":"👋е\u{301}@A","entities":[{"type":"mention","offset":3,"length":2,"user_id":B}]})
}
fn change() -> Value {
    json!({"kind":"publish_comment","draft_id":DRAFT,"draft_revision":DRAFT_REVISION,"body":rich(),
           "reply_to_comment_id":REPLY,"quote_comment_id":QUOTE})
}
fn publication() -> Intent {
    intent(change())
}
fn allocated(id: &str) -> Value {
    json!({"operation_id":OP,"status":"accepted","result":{"record_type":"comment","id":id,"post_id":POST,"revision":"7"}})
}
fn with_receipt(i: &Intent) -> Decision {
    apply(i, Some(&acquire(i).state), reply(200, allocated(COMMENT))).unwrap()
}
fn row() -> Value {
    let mut row = canonical_comment();
    row["author"]["actor_id"] = json!(A);
    row["body"] = rich();
    row["body"]["encoding_version"] = json!(1);
    row["body"]["entities"][0]["url"] = Value::Null;
    row["reply_to_comment_id"] = json!(REPLY);
    row["quote"] = json!({"comment_id":QUOTE,"revision":"3","author_label":null,"text":null,"unavailable":true});
    row
}
fn read_body(i: &Intent, previous: &str, status: u16, body: Value) -> Decision {
    apply(
        i,
        Some(previous),
        Activity::ConfirmComment {
            post: POST.into(),
            comment: COMMENT.into(),
            status,
            body: body.to_string(),
        },
    )
    .unwrap()
}

#[test]
fn command_sends_only_contract_fields_and_validates_unicode_ranges_without_fabricating_mentions() {
    let target = publication();
    assert_eq!(
        effect(acquire(&target)),
        json!({"kind":"post","body":{
            "operation_id":OP,"post_id":POST,"command":"comment.publish",
            "body":{"text":"👋е\u{301}@A","encoding_version":1,
                    "entities":[{"type":"mention","offset":3,"length":2,"user_id":B}]},
            "reply_to_comment_id":REPLY,"quote_comment_id":QUOTE
        }})
    );
    for (reply, quote) in [
        (None, None),
        (Some(REPLY), None),
        (None, Some(QUOTE)),
        (Some(REPLY), Some(REPLY)),
    ] {
        let c = json!({"kind":"publish_comment","draft_id":DRAFT,"draft_revision":DRAFT_REVISION,"body":{"text":"@unresolved"},
                      "reply_to_comment_id":reply,"quote_comment_id":quote});
        let posted = effect(acquire(&intent(c)));
        assert_eq!(posted["body"]["body"]["entities"], json!([]));
        assert_eq!(posted["body"]["reply_to_comment_id"], json!(reply));
        assert_eq!(posted["body"]["quote_comment_id"], json!(quote));
    }
    for (path, bad) in [
        ("/draft_id", json!("bad")),
        ("/draft_revision", json!("bad")),
        ("/reply_to_comment_id", json!("bad")),
        ("/quote_comment_id", json!("bad")),
        ("/body/text", json!(" \n")),
        ("/body/text", json!("a".repeat(20_001))),
        ("/body/entities/0/offset", json!(4)),
        ("/body/entities/0/length", json!(0)),
        ("/body/entities/0/user_id", Value::Null),
        ("/body/entities/0/type", json!("unknown")),
    ] {
        let mut v = change();
        *v.pointer_mut(path).unwrap() = bad;
        assert!(apply(&intent(v), None, Activity::Stage).is_none(), "{path}");
    }
    for (key, value) in [
        ("media", json!([{"url":"file:///preview.png"}])),
        ("sticker", json!("preview")),
        ("voice", json!("local")),
    ] {
        let mut v = change();
        v[key] = value;
        assert!(serde_json::from_value::<Intent>(input(v)).is_err());
    }
}

#[test]
fn rich_text_preserves_all_documented_styles_and_the_maximum_scalar_span() {
    let entities = json!([
        {"type":"bold","offset":0,"length":20_000},
        {"type":"italic","offset":0,"length":20_000},
        {"type":"code","offset":19_999,"length":1},
        {"type":"link","offset":0,"length":1,"url":"https://nexus.example/path"},
        {"type":"mention","offset":1,"length":1,"user_id":B}
    ]);
    let mut valid = change();
    valid["body"] = json!({"encoding_version":1,"text":"👋".repeat(20_000),"entities":entities});
    let body = effect(acquire(&intent(valid.clone())))["body"]["body"].clone();
    assert_eq!(body, valid["body"]);
    let mut invalid = valid.clone();
    invalid["body"]["entities"][3]["url"] = json!("file:///local");
    assert!(apply(&intent(invalid), None, Activity::Stage).is_none());
    let mut too_many = valid;
    too_many["body"]["entities"] = json!(vec![entities[0].clone(); 129]);
    assert!(apply(&intent(too_many), None, Activity::Stage).is_none());
}

#[test]
fn generic_acceptance_cannot_guess_the_created_id_or_claim_again_but_the_same_late_reply_can_locate_it()
 {
    let i = publication();
    let pending = acquire(&i);
    for value in [json!({"status":"unknown"}), Value::Null] {
        let d = apply(&i, Some(&pending.state), lookup(value)).unwrap();
        assert_eq!(d.state, pending.state);
    }
    let accepted = apply(&i, Some(&pending.state), lookup(status())).unwrap();
    assert_eq!(
        effect(apply(&i, Some(&accepted.state), Activity::Inspect).unwrap()),
        json!({"kind":"accepted_unlocated"})
    );
    for action in [
        claim(),
        lookup(status()),
        reply(429, Value::Null),
        reply(
            200,
            json!({"operation_id":OP,"status":"rejected","error":{"code":"later"}}),
        ),
    ] {
        assert_eq!(
            apply(&i, Some(&accepted.state), action).unwrap().state,
            accepted.state
        );
    }
    assert!(
        apply(
            &i,
            Some(&accepted.state),
            Activity::Reply {
                attempt: B.into(),
                status: 200,
                body: allocated(COMMENT).to_string(),
                retry_not_before_ms: None
            }
        )
        .is_none()
    );
    let known = apply(&i, Some(&accepted.state), reply(200, allocated(COMMENT))).unwrap();
    assert_eq!(
        effect(known),
        json!({"kind":"refetch_comment","comment":COMMENT})
    );
    for (path, v) in [
        ("/result/id", json!("local")),
        ("/result/post_id", json!(B)),
        ("/result/record_type", json!("post")),
        ("/operation_id", json!(format!("feed:{B}"))),
    ] {
        let mut receipt = allocated(COMMENT);
        *receipt.pointer_mut(path).unwrap() = v;
        assert_eq!(
            apply(&i, Some(&pending.state), reply(200, receipt))
                .unwrap()
                .state,
            pending.state
        );
    }
    let mut no_post = allocated(COMMENT);
    no_post["result"].as_object_mut().unwrap().remove("post_id");
    assert_eq!(
        effect(apply(&i, Some(&pending.state), reply(200, no_post)).unwrap()),
        json!({"kind":"refetch_comment","comment":COMMENT})
    );
}

#[test]
fn only_live_original_content_can_expose_the_exact_draft_clear_token() {
    let i = publication();
    let known = with_receipt(&i).state;
    let clear = json!({"kind":"settled_comment","comment":COMMENT,"outcome":"published","clear_draft_if":{
                       "account":A,"post":POST,"draft_id":DRAFT,"draft_revision":DRAFT_REVISION}});
    assert_eq!(effect(read_body(&i, &known, 200, row())), clear);
    for (path, v) in [
        ("/post_id", json!(B)),
        ("/comment_id", json!(B)),
        ("/author/actor_id", json!(B)),
        ("/revision", json!("6")),
        ("/body/text", json!("different")),
        ("/reply_to_comment_id", json!(B)),
        ("/quote/comment_id", json!(B)),
    ] {
        let mut different = row();
        *different.pointer_mut(path).unwrap() = v;
        assert_eq!(read_body(&i, &known, 200, different).state, known, "{path}");
    }
    for (path, v) in [
        ("/draft_revision", json!(A)),
        ("/draft_id", json!(B)),
        ("/body/text", json!("newer content")),
    ] {
        let mut changed = change();
        *changed.pointer_mut(path).unwrap() = v;
        assert!(apply(&intent(changed), Some(&known), Activity::Inspect).is_none());
    }
    let mut foreign = input(change());
    foreign["account"] = json!(B);
    assert!(
        apply(
            &serde_json::from_value(foreign).unwrap(),
            Some(&known),
            Activity::Inspect
        )
        .is_none()
    );
    let mut edited = row();
    edited["body"]["text"] = json!("edited content");
    edited["revision"] = json!("9");
    edited["edited_at"] = json!("2026-10-28T15:02:00Z");
    assert_eq!(
        effect(read_body(&i, &known, 200, edited)),
        json!({"kind":"settled_comment","comment":COMMENT,"outcome":"edited"})
    );
    for (key, v) in [
        ("moderation_state", json!("removed")),
        ("deleted_at", json!("2026-10-28T15:02:00Z")),
    ] {
        let mut withdrawn = row();
        withdrawn[key] = v;
        assert_eq!(
            effect(read_body(&i, &known, 200, withdrawn)),
            json!({"kind":"settled_comment","comment":COMMENT,"outcome":"unavailable"})
        );
    }
}

#[test]
fn transient_errors_acl_and_disappearance_keep_the_known_locator_and_the_draft() {
    let i = publication();
    let known = with_receipt(&i).state;
    for (http, kind) in [
        (403, "comment_access_denied"),
        (404, "comment_not_found"),
        (410, "comment_not_found"),
        (503, "refetch_comment"),
        (401, "refetch_comment"),
    ] {
        let result = read_body(&i, &known, http, Value::Null);
        assert_eq!(result.state, known);
        assert_eq!(effect(result), json!({"kind":kind,"comment":COMMENT}));
    }
    for (post, comment) in [(B, COMMENT), (POST, B)] {
        assert!(
            apply(
                &i,
                Some(&known),
                Activity::ConfirmComment {
                    post: post.into(),
                    comment: comment.into(),
                    status: 404,
                    body: String::new()
                }
            )
            .is_none()
        )
    }
    let limited = apply(
        &i,
        Some(&acquire(&i).state),
        Activity::Reply {
            attempt: ATTEMPT.into(),
            status: 429,
            body: String::new(),
            retry_not_before_ms: Some(1000),
        },
    )
    .unwrap();
    let action = |now| Activity::Claim {
        attempt: B.into(),
        now_ms: Some(now),
    };
    assert_eq!(
        effect(apply(&i, Some(&limited.state), action(999)).unwrap()),
        json!({"kind":"ready"})
    );
    assert_eq!(
        effect(apply(&i, Some(&limited.state), action(1000)).unwrap())["kind"],
        "post"
    );
}
