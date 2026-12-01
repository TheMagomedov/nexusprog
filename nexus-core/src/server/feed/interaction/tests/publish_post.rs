use super::*;

const DRAFT: &str = "60000000-0000-4000-8000-000000000001";
const REV: &str = "60000000-0000-4000-8000-000000000002";
const SERVER_POST: &str = "abcdef00-0000-4000-8000-000000000001";
const TEXT: &str = "  👋e\u{301}!  ";
const TITLE: &str = "  Cafe\u{301}?  ";

fn raw() -> Value {
    json!({"account":A,"operation":OP,"change":{"kind":"publish_post","draft_id":DRAFT,
           "draft_revision":REV,"post_kind":"question","category":"questions","title":TITLE,
           "body":{"text":TEXT,"entities":[{"type":"italic","offset":3,"length":2}]},
           "tags":["Café","Café","β"]}})
}

fn parsed(value: Value) -> Intent {
    serde_json::from_value(value).unwrap()
}

fn run_known(i: &Intent) -> Decision {
    let accepted = receipt("post", &SERVER_POST.to_ascii_uppercase());
    apply(i, Some(&acquire(i).state), reply(200, accepted)).unwrap()
}

fn row() -> Value {
    let mut row = canonical_post();
    let raw = raw();
    let c = &raw["change"];
    row["post_id"] = json!(SERVER_POST.to_ascii_uppercase());
    row["author"]["actor_id"] = json!(A);
    row["kind"] = c["post_kind"].clone();
    for field in ["title", "category", "body", "tags"] {
        row[field] = c[field].clone();
    }
    row
}

fn read(i: &Intent, previous: &str, http: u16, row: Value) -> Decision {
    apply(
        i,
        Some(previous),
        Activity::ConfirmPost {
            post: SERVER_POST.into(),
            status: http,
            body: row.to_string(),
        },
    )
    .unwrap()
}

#[test]
fn own_question_preserves_exact_text_tags_and_uses_only_contract_fields() {
    let i = parsed(raw());
    let posted = effect(acquire(&i));
    assert_eq!(
        posted,
        json!({"kind":"post","body":{"command":"post.publish","operation_id":OP,
        "kind":"question","category":"questions","title":TITLE,"body":{"encoding_version":1,
        "text":TEXT,"entities":[{"type":"italic","offset":3,"length":2}]},"tags":["Café","Café","β"]}})
    );
    for (kind, title, body) in [("text", "Only title", ""), ("question", "", "Body only")] {
        let mut v = raw();
        v["change"]["title"] = json!(title);
        v["change"]["body"] = json!({"text":body});
        v["change"]["post_kind"] = json!(kind);
        let i = parsed(v);
        let cmd = effect(acquire(&i));
        assert_eq!(
            (
                cmd["body"]["title"].as_str(),
                cmd["body"]["body"]["text"].as_str()
            ),
            (Some(title), Some(body))
        );
    }
}

#[test]
fn validates_scoped_input_and_binds_every_draft_field_before_resume() {
    let mut max = raw();
    max["change"]["title"] = json!("🥇".repeat(200));
    max["change"]["tags"] = json!(vec!["🥇".repeat(40); 12]);
    max["change"]["body"] = json!({"text":"🥇".repeat(20_000)});
    assert!(apply(&parsed(max), None, Activity::Stage).is_some());
    for (path, bad) in [
        ("/change/post_kind", json!("poll")),
        ("/change/category", json!("all")),
        ("/change/title", json!("🥇".repeat(201))),
        ("/change/tags", json!([""])),
        ("/change/tags", json!(["🥇".repeat(41)])),
        ("/change/tags", json!(vec!["a"; 13])),
        ("/change/draft_revision", json!("")),
        ("/change/draft_id", json!("local")),
        ("/change/body/text", json!("🥇".repeat(20_001))),
        ("/change/body/entities/0/length", json!(99)),
    ] {
        let mut v = raw();
        *v.pointer_mut(path).unwrap() = bad;
        assert!(apply(&parsed(v), None, Activity::Stage).is_none(), "{path}");
    }
    let mut blank = raw();
    blank["change"]["title"] = json!(" \n");
    blank["change"]["body"] = json!({"text":"\t "});
    assert!(apply(&parsed(blank), None, Activity::Stage).is_none());

    for key in ["author", "community_id", "poll", "media", "post_id"] {
        let mut v = raw();
        v["change"][key] = Value::Null;
        assert!(serde_json::from_value::<Intent>(v).is_err(), "{key}");
    }
    let mut v = raw();
    v["post"] = Value::Null;
    assert!(serde_json::from_value::<Intent>(v).is_err());
    let mut v = raw();
    v["post"] = json!(DRAFT);
    assert!(apply(&parsed(v), None, Activity::Stage).is_none());
    let mut old = input(json!({"kind":"bookmark","enabled":true}));
    old.as_object_mut().unwrap().remove("post");
    assert!(apply(&parsed(old), None, Activity::Stage).is_none());

    let saved = acquire(&parsed(raw())).state;
    for (path, change) in [
        ("/account", json!(B)),
        ("/change/post_kind", json!("text")),
        ("/change/body/text", json!("  👋é!  ")),
        ("/change/category", json!("life")),
        ("/change/tags", json!(["Café", "β"])),
        ("/change/title", json!(TITLE.trim())),
        ("/change/draft_id", json!(B)),
        ("/change/draft_revision", json!(B)),
    ] {
        let mut v = raw();
        *v.pointer_mut(path).unwrap() = change;
        assert!(
            apply(&parsed(v), Some(&saved), Activity::Inspect).is_none(),
            "{path}"
        );
    }
}

#[test]
fn publication_resumes_only_its_original_claim_and_never_guesses_a_post_id() {
    let i = parsed(raw());
    let claimed = acquire(&i).state;
    assert_eq!(
        effect(apply(&i, Some(&claimed), claim()).unwrap()),
        json!({"kind":"lookup"})
    );
    for (path, bad) in [
        ("/result/record_type", json!("comment")),
        ("/result/id", json!("")),
        ("/result/revision", json!("01")),
        ("/operation_id", json!(format!("feed:{B}"))),
    ] {
        let mut r = receipt("post", SERVER_POST);
        *r.pointer_mut(path).unwrap() = bad;
        assert_eq!(
            apply(&i, Some(&claimed), reply(200, r)).unwrap().state,
            claimed
        );
    }
    for key in ["chat_id", "post_id"] {
        let mut r = receipt("post", SERVER_POST);
        r["result"][key] = json!(B);
        assert_eq!(
            apply(&i, Some(&claimed), reply(200, r)).unwrap().state,
            claimed
        );
    }
    let accepted = apply(&i, Some(&claimed), lookup(status())).unwrap().state;
    for activity in [
        claim(),
        Activity::Inspect,
        lookup(status()),
        reply(429, Value::Null),
        reply(
            200,
            json!({"operation_id":OP,"status":"rejected","error":{"code":"denied"}}),
        ),
    ] {
        let current = apply(&i, Some(&accepted), activity).unwrap();
        assert_eq!(current.state, accepted);
        assert_eq!(effect(current), json!({"kind":"accepted_unlocated"}));
    }
    let mut r = receipt("post", &SERVER_POST.to_ascii_uppercase());
    r["result"]["post_id"] = json!(SERVER_POST);
    assert!(
        apply(
            &i,
            Some(&accepted),
            Activity::Reply {
                attempt: B.into(),
                status: 200,
                body: r.to_string(),
                retry_not_before_ms: None
            }
        )
        .is_none()
    );
    let known = apply(&i, Some(&accepted), reply(200, r)).unwrap();
    assert_eq!(
        effect(known),
        json!({"kind":"refetch_post","post":SERVER_POST})
    );
    let limited = apply(
        &i,
        Some(&claimed),
        Activity::Reply {
            attempt: ATTEMPT.into(),
            status: 429,
            body: String::new(),
            retry_not_before_ms: Some(100),
        },
    )
    .unwrap();
    for (now, kind) in [(99, "ready"), (100, "post")] {
        assert_eq!(
            effect(
                apply(
                    &i,
                    Some(&limited.state),
                    Activity::Claim {
                        attempt: B.into(),
                        now_ms: Some(now)
                    }
                )
                .unwrap()
            )["kind"],
            kind
        );
    }
}

#[test]
fn exact_live_personal_post_alone_can_clear_the_matching_draft_revision() {
    let i = parsed(raw());
    let known = run_known(&i).state;
    assert_eq!(
        effect(read(&i, &known, 200, row())),
        json!({"kind":"settled_post","post":SERVER_POST,
        "outcome":"published","clear_draft_if":{"account":A,"draft_id":DRAFT,"draft_revision":REV}})
    );
    for (path, bad) in [
        ("/post_id", json!(DRAFT)),
        ("/revision", json!("6")),
        ("/author/actor_id", json!(B)),
        ("/community_id", json!(B)),
        ("/kind", json!("text")),
        ("/category", json!("technology")),
        ("/title", json!("  Café?  ")),
        ("/body/text", json!("  👋é!  ")),
        ("/body/entities", json!([])),
        ("/tags", json!(["β", "Café", "Café"])),
        ("/tags", json!(["Cafe\u{301}", "Café", "β"])),
        ("/media", json!([{}])),
        ("/poll", json!({})),
        ("/edited_at", json!("2026-10-28T15:02:00Z")),
    ] {
        let mut v = row();
        *v.pointer_mut(path).unwrap() = bad;
        assert_eq!(read(&i, &known, 200, v).state, known, "{path}");
    }
    let mut v = row();
    v["author"]["kind"] = json!("channel");
    assert_eq!(read(&i, &known, 200, v).state, known);

    let mut edited = row();
    edited["revision"] = json!("10");
    edited["edited_at"] = json!("2026-10-28T15:02:00Z");
    edited["title"] = json!("Later edit");
    assert_eq!(
        effect(read(&i, &known, 200, edited.clone())),
        json!({"kind":"settled_post","post":SERVER_POST,"outcome":"edited"})
    );
    edited["kind"] = json!("text");
    assert_eq!(read(&i, &known, 200, edited).state, known);
    for (path, value) in [
        ("/moderation_state", json!("removed")),
        ("/deleted_at", json!("2026-10-28T15:02:00Z")),
        ("/viewer/hidden", json!(true)),
    ] {
        let mut v = row();
        if path == "/viewer/hidden" {
            v["viewer"]["hidden"] = json!(false)
        }
        *v.pointer_mut(path).unwrap() = value;
        assert_eq!(
            effect(read(&i, &known, 200, v)),
            json!({"kind":"settled_post","post":SERVER_POST,"outcome":"unavailable"})
        );
    }
    for (code, kind) in [
        (403, "post_access_denied"),
        (404, "post_not_found"),
        (410, "post_not_found"),
        (401, "refetch_post"),
        (503, "refetch_post"),
    ] {
        let current = read(&i, &known, code, Value::Null);
        assert_eq!(current.state, known);
        assert_eq!(effect(current), json!({"kind":kind,"post":SERVER_POST}));
    }
    assert!(
        apply(
            &i,
            Some(&known),
            Activity::ConfirmPost {
                post: DRAFT.into(),
                status: 403,
                body: String::new()
            }
        )
        .is_none()
    );
}

#[test]
fn restores_p28_v1_inflight_rows_with_their_original_fingerprints() {
    // Produced by the P28 core at a0556db using these four intents.
    for (change, fingerprint) in [
        (
            json!({"kind":"bookmark","enabled":true}),
            "38f47c8eb6f9961a2b3a7b2cae11b291262f36c00906ceb6dc84f547dbc690af",
        ),
        (
            json!({"kind":"post_reaction","reaction":"heart"}),
            "370a298db408803e9c847fed4ac610308e6a425f263dd5f65c9241caf19819e5",
        ),
        (
            json!({"kind":"comment_reaction","comment":COMMENT,"reaction":null}),
            "82a75e62ea38a914af9f57b3195a29b492125fc6824a2acd58d2390ad4291ca6",
        ),
        (
            json!({"kind":"publish_comment","draft_id":DRAFT,"draft_revision":REV,"body":{"text":"старый 🦀"}}),
            "71a7b10b92c6521d615aa196fe0c1badb3a17adfc29382d7baebc2b74c54d5a3",
        ),
    ] {
        let i = intent(change);
        let prior=json!({"version":1,"fingerprint":fingerprint,"state":{"phase":"unknown","attempt":ATTEMPT}}).to_string();
        let recovered = apply(&i, Some(&prior), claim()).unwrap();
        assert_eq!(effect(recovered), json!({"kind":"lookup"}));
    }
}
