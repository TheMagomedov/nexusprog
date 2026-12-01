mod forward_to_chat;
mod publish;
mod publish_post;
use super::*;
const A: &str = "10000000-0000-4000-8000-000000000001";
const B: &str = "10000000-0000-4000-8000-000000000002";
const POST: &str = "20000000-0000-4000-8000-000000000001";
const COMMENT: &str = "30000000-0000-4000-8000-000000000001";
const OP: &str = "feed:40000000-0000-4000-8000-000000000001";
const ATTEMPT: &str = "50000000-0000-4000-8000-000000000001";
fn input(change: Value) -> Value {
    json!({"account":A,"operation":OP,"post":POST,"change":change})
}
fn intent(change: Value) -> Intent {
    serde_json::from_value(input(change)).unwrap()
}
fn post() -> Intent {
    intent(json!({"kind":"post_reaction","reaction":"heart"}))
}
fn claim() -> Activity {
    Activity::Claim {
        now_ms: None,
        attempt: ATTEMPT.into(),
    }
}
fn ready(i: &Intent) -> Decision {
    apply(i, None, Activity::Stage).unwrap()
}
fn acquire(i: &Intent) -> Decision {
    apply(i, Some(&ready(i).state), claim()).unwrap()
}
fn reply(status: u16, body: Value) -> Activity {
    Activity::Reply {
        retry_not_before_ms: None,
        attempt: ATTEMPT.into(),
        status,
        body: body.to_string(),
    }
}
fn receipt(kind: &str, id: &str) -> Value {
    json!({"operation_id":OP,"status":"accepted","result":{"record_type":kind,"id":id,"revision":"7"}})
}
fn effect(d: Decision) -> Value {
    serde_json::to_value(d.effect).unwrap()
}
fn lookup(body: Value) -> Activity {
    Activity::Lookup {
        status: 200,
        body: body.to_string(),
    }
}
fn status() -> Value {
    json!({"schema_version":2,"operation_id":OP,"status":"accepted","terminal_receipt_found":true,"refetch_required":true,"reason":"retained_receipt","references":{}})
}
#[test]
fn command_body_contains_only_the_server_fields_and_clear_requires_explicit_null() {
    for (change, body) in [
        (
            json!({"kind":"post_reaction","reaction":null}),
            json!({"command":"post.reaction.set","reaction":null}),
        ),
        (
            json!({"kind":"comment_reaction","comment":COMMENT,"reaction":"thumbsUp"}),
            json!({"command":"comment.reaction.set","comment_id":COMMENT,"reaction":"thumbsUp"}),
        ),
        (
            json!({"kind":"bookmark","enabled":false}),
            json!({"command":"bookmark.set","enabled":false}),
        ),
    ] {
        let mut expected = body;
        expected["operation_id"] = json!(OP);
        expected["post_id"] = json!(POST);
        assert_eq!(
            effect(acquire(&intent(change))),
            json!({"kind":"post","body":expected})
        );
    }
    for value in [
        json!({"kind":"post_reaction"}),
        json!({"kind":"comment_reaction","comment":COMMENT}),
        json!({"kind":"post_reaction","reaction":"unexpected"}),
        json!({"kind":"bookmark","enabled":true,"author_id":B}),
    ] {
        assert!(serde_json::from_value::<Intent>(input(value)).is_err());
    }
}
#[test]
fn restart_and_concurrent_claim_cannot_reissue_a_post() {
    let i = post();
    assert!(apply(&i, None, claim()).is_none());
    let taken = acquire(&i);
    for action in [
        Activity::Inspect,
        Activity::Stage,
        claim(),
        Activity::Claim {
            now_ms: None,
            attempt: B.into(),
        },
    ] {
        let d = apply(&i, Some(&taken.state), action).unwrap();
        assert_eq!(d.state, taken.state);
        assert_eq!(effect(d), json!({"kind":"lookup"}));
    }
    assert!(
        apply(
            &i,
            Some(&taken.state),
            Activity::Reply {
                retry_not_before_ms: None,
                attempt: B.into(),
                status: 429,
                body: String::new()
            }
        )
        .is_none()
    );
    let next = apply(&i, Some(&taken.state), reply(429, Value::Null)).unwrap();
    assert_eq!(
        effect(apply(&i, Some(&next.state), Activity::Inspect).unwrap()),
        json!({"kind":"ready"})
    );
}
#[test]
fn saved_state_binds_full_intent_and_account() {
    let state = acquire(&post()).state;
    for (field, change) in [
        ("post", json!(B)),
        ("account", json!(B)),
        ("operation", json!(format!("feed:{B}"))),
        ("change", json!({"kind":"post_reaction","reaction":null})),
    ] {
        let mut wire = input(json!({"kind":"post_reaction","reaction":"heart"}));
        wire[field] = change;
        assert!(
            apply(
                &serde_json::from_value(wire).unwrap(),
                Some(&state),
                Activity::Inspect
            )
            .is_none()
        );
    }
    let mut broken: Value = serde_json::from_str(&state).unwrap();
    broken["version"] = json!(99);
    assert!(apply(&post(), Some(&broken.to_string()), Activity::Inspect).is_none());
}
#[test]
fn terminal_receipts_require_matching_operation_result_and_error() {
    for (i, kind, id) in [
        (post(), "post", POST),
        (
            intent(json!({"kind":"comment_reaction","comment":COMMENT,"reaction":null})),
            "comment",
            COMMENT,
        ),
        (
            intent(json!({"kind":"bookmark","enabled":true})),
            "preferences",
            A,
        ),
    ] {
        let state = acquire(&i).state;
        let accepted = receipt(kind, id);
        assert_eq!(
            effect(apply(&i, Some(&state), reply(200, accepted.clone())).unwrap()),
            json!({"kind":"refetch"})
        );
        for (k, v) in [
            ("id", json!(B)),
            ("revision", json!("01")),
            ("post_id", json!(B)),
            ("refetch_required", json!(false)),
            ("chat_id", json!(POST)),
        ] {
            let mut other = accepted.clone();
            other["result"][k] = v;
            assert_eq!(
                effect(apply(&i, Some(&state), reply(200, other)).unwrap()),
                json!({"kind":"lookup"})
            );
        }
        let rejected =
            json!({"operation_id":OP,"status":"rejected","error":{"code":"access_denied"}});
        assert_eq!(
            effect(apply(&i, Some(&state), reply(200, rejected)).unwrap()),
            json!({"kind":"rejected"})
        );
        let mut foreign = accepted.clone();
        foreign["operation_id"] = json!(format!("feed:{B}"));
        for (http, body) in [
            (200, foreign),
            (500, accepted.clone()),
            (409, accepted.clone()),
            (200, json!({"operation_id":OP,"status":"accepted"})),
        ] {
            assert_eq!(
                effect(apply(&i, Some(&state), reply(http, body)).unwrap()),
                json!({"kind":"lookup"})
            );
        }
    }
}
#[test]
fn generic_receipt_only_allows_refetch_and_never_resurrects_a_post_permission() {
    let i = post();
    let state = acquire(&i).state;
    let yes = status();
    let done = apply(&i, Some(&state), lookup(yes.clone())).unwrap();
    assert_eq!(
        effect(apply(&i, Some(&done.state), claim()).unwrap()),
        json!({"kind":"refetch"})
    );
    for (key, value) in [
        ("status", json!("unknown")),
        ("refetch_required", json!(false)),
        ("terminal_receipt_found", json!(false)),
        ("references", json!({"message_id":POST})),
        ("reason", json!("receipt_unavailable")),
        ("schema_version", json!(1)),
    ] {
        let mut other = yes.clone();
        other[key] = value;
        assert_eq!(
            effect(apply(&i, Some(&state), lookup(other)).unwrap()),
            json!({"kind":"lookup"})
        );
    }
    let result = apply(
        &i,
        Some(&state),
        Activity::Lookup {
            status: 404,
            body: String::new(),
        },
    )
    .unwrap();
    assert_eq!(result.state, state);
}

fn canonical_post() -> Value {
    json!({"post_id":POST,"revision":"7","kind":"text","author":{"actor_id":B,"display_name":"Author"},"community_id":null,
        "category":"life","title":"Post","body":{"text":"Hello"},"tags":[],"media":[],"poll":null,"created_at":"2026-10-28T15:00:00Z",
        "edited_at":null,"deleted_at":null,"moderation_state":"visible","accepted_answer_id":null,"is_curator_pick":false,
        "counters":{"revision":"7","comments":"0","reactions":{"heart":"1"}},"viewer":{"reaction":"heart","saved":true}})
}
fn canonical_comment() -> Value {
    json!({"comment_id":COMMENT,"post_id":POST,"revision":"7","author":{"actor_id":B,"display_name":"A"},"body":{"text":"Comment"},
        "media":[],"voice":null,"sticker":null,"reply_to_comment_id":null,"quote":null,"created_at":"2026-10-28T15:00:00Z",
        "edited_at":null,"deleted_at":null,"moderation_state":"visible","reactions":{"heart":"1"},"selected_reaction":"heart","allowed_actions":[]})
}
#[test]
fn confirmation_requires_exact_authorized_source_and_at_least_the_receipt_revision() {
    for (i, record, k, target, field) in [
        (post(), canonical_post(), "post", POST, "post_id"),
        (
            intent(json!({"kind":"comment_reaction","comment":COMMENT,"reaction":"heart"})),
            canonical_comment(),
            "comment",
            COMMENT,
            "comment_id",
        ),
        (
            intent(json!({"kind":"bookmark","enabled":true})),
            canonical_post(),
            "preferences",
            A,
            "post_id",
        ),
    ] {
        let acquired = acquire(&i);
        let awaiting = apply(&i, Some(&acquired.state), reply(200, receipt(k, target))).unwrap();
        let confirm = |record: Value| {
            effect(
                apply(
                    &i,
                    Some(&awaiting.state),
                    Activity::Confirm {
                        body: record.to_string(),
                    },
                )
                .unwrap(),
            )
        };
        assert_eq!(
            confirm(record.clone()),
            json!({"kind":"settled","matches":true})
        );
        let mut bad = record.clone();
        bad[field] = json!(B);
        assert_eq!(confirm(bad), json!({"kind":"refetch"}));
        let mut stale = record.clone();
        stale["revision"] = json!("6");
        if k != "preferences" {
            assert_eq!(confirm(stale), json!({"kind":"refetch"}));
        }
        let mut differs = record.clone();
        if k == "comment" {
            differs["selected_reaction"] = Value::Null;
        } else {
            differs["viewer"] = json!({});
        }
        assert_eq!(confirm(differs), json!({"kind":"settled","matches":false}));
        let mut removed = record;
        removed["moderation_state"] = json!("removed");
        assert_eq!(confirm(removed), json!({"kind":"settled","matches":false}));
    }
}
#[test]
fn exact_comment_reads_check_both_ids_before_redaction() {
    let read = |id: &str, body: Value| {
        super::super::Command::Read {
            account: A.into(),
            read: super::super::Read::Comment {
                post_id: POST.into(),
                id: id.into(),
            },
            body,
        }
        .validate()
    };
    assert_eq!(
        read(COMMENT, canonical_comment()).unwrap()["body"]["body"]["text"],
        "Comment"
    );
    let mut withdrawn = canonical_comment();
    withdrawn["moderation_state"] = json!("removed");
    assert!(read(B, withdrawn.clone()).is_err());
    let projected = read(COMMENT, withdrawn).unwrap();
    assert_eq!(projected["body"]["record_type"], "unavailable_comment");
    assert!(projected["body"].get("author").is_none());
    let mut foreign = canonical_comment();
    foreign["post_id"] = json!(B);
    assert!(read(COMMENT, foreign).is_err());
}
#[test]
fn retry_after_survives_restart_and_no_tap_can_post_early() {
    let i = post();
    let pending = acquire(&i);
    let limited = apply(
        &i,
        Some(&pending.state),
        Activity::Reply {
            attempt: ATTEMPT.into(),
            status: 429,
            body: String::new(),
            retry_not_before_ms: Some(50_000),
        },
    )
    .unwrap();
    for now_ms in [None, Some(49_999)] {
        let d = apply(
            &i,
            Some(&limited.state),
            Activity::Claim {
                attempt: B.into(),
                now_ms,
            },
        )
        .unwrap();
        assert_eq!(d.state, limited.state);
        assert_eq!(effect(d), json!({"kind":"ready"}));
    }
    let due = apply(
        &i,
        Some(&limited.state),
        Activity::Claim {
            attempt: B.into(),
            now_ms: Some(50_000),
        },
    )
    .unwrap();
    assert_eq!(effect(due)["kind"], "post");
}
