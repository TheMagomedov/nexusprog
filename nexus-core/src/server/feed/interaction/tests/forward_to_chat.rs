use super::*;
const CHAT: &str = "60000000-0000-4000-8000-000000000001";
const CLIENT: &str = "70000000-0000-4000-8000-000000000001";
const MESSAGE: &str = "80000000-0000-4000-8000-000000000001";
const CAPTION: &str = "  Комментарий e\u{301} 🌙  ";
fn change(source: Value) -> Value {
    json!({"kind":"forward","chat":CHAT,"client":CLIENT,"source":source,"commentary":CAPTION})
}
fn comment() -> Value {
    json!({"kind":"feed_comment","comment_id":COMMENT,"expected_revision":"11"})
}
fn window() -> Value {
    json!({"chat_id":CHAT,"target_message_id":MESSAGE,
    "messages":[{"id":MESSAGE,"chat_id":CHAT,"sender_id":A,"client_temp_id":CLIENT,
              "status":"sent","is_forwarded":true,"is_e2ee":false,"is_deleted":false}],
    "has_older":true,"older_cursor":MESSAGE,"has_newer":false,"newer_cursor":null})
}
fn exact(chat: &str, msg: &str, status: u16, body: Value) -> Activity {
    serde_json::from_value(json!({"kind":"confirm_forward","chat":chat,"message":msg,"status":status,"body":body.to_string()})).unwrap()
}
fn ack() -> Value {
    json!({"operation_id":OP,"status":"accepted","result":{"record_type":"message","id":MESSAGE,"chat_id":CHAT,"post_id":POST,"revision":"1","refetch_required":true}})
}

#[test]
fn forward_wire_uses_only_source_identifiers_and_separate_commentary() {
    for source in [
        comment(),
        json!({"kind":"feed_post","expected_revision":"3"}),
    ] {
        let i = intent(change(source.clone()));
        let posted = effect(acquire(&i));
        let mut wire_source = source;
        wire_source["post_id"] = json!(POST);
        assert_eq!(
            posted,
            json!({"kind":"post_forward","body":{"source":wire_source,"target_chat_id":CHAT,
            "client_message_id":CLIENT,"operation_id":OP,"include_author":true,"commentary":CAPTION}})
        );
    }
    for v in [
        json!({"kind":"feed_post","comment_id":COMMENT,"expected_revision":"1"}),
        json!({"kind":"feed_comment","expected_revision":"3"}),
        json!({"kind":"feed_post","cached_text":"other","expected_revision":"2"}),
    ] {
        assert!(serde_json::from_value::<Intent>(input(change(v))).is_err());
    }
    let mut invalid = change(comment());
    invalid["source"]["expected_revision"] = json!("01");
    assert!(apply(&intent(invalid), None, Activity::Stage).is_none());
    let mut long = change(comment());
    long["commentary"] = json!("🌙".repeat(4001));
    assert!(apply(&intent(long), None, Activity::Stage).is_none());
}

#[test]
fn lost_ack_can_only_locate_the_matching_target_and_confirm_an_authorized_ordinary_message() {
    let i = intent(change(comment()));
    let sent = acquire(&i);
    let mut absent = status();
    absent["references"] = json!({});
    let unknown = apply(&i, Some(&sent.state), lookup(absent)).unwrap();
    assert_eq!(
        effect(apply(&i, Some(&unknown.state), claim()).unwrap())["kind"],
        "accepted_unlocated"
    );
    let mut receipt = status();
    receipt["references"] = json!({"chat_id":B,"message_id":MESSAGE});
    assert_eq!(
        apply(&i, Some(&unknown.state), lookup(receipt.clone()))
            .unwrap()
            .state,
        unknown.state
    );
    receipt["references"]["chat_id"] = json!(CHAT);
    let located = apply(&i, Some(&unknown.state), lookup(receipt)).unwrap();
    assert_eq!(
        effect(apply(&i, Some(&located.state), Activity::Inspect).unwrap()),
        json!({"kind":"refetch_forward","chat":CHAT,"message":MESSAGE})
    );
    for (field, wrong) in [
        ("is_forwarded", json!(false)),
        ("is_e2ee", json!(true)),
        ("is_deleted", json!(true)),
        ("chat_id", json!(B)),
        ("sender_id", json!(B)),
        ("client_temp_id", json!(MESSAGE)),
        ("id", json!(CLIENT)),
    ] {
        let mut incorrect = window();
        incorrect["messages"][0][field] = wrong;
        assert_eq!(
            apply(
                &i,
                Some(&located.state),
                exact(CHAT, MESSAGE, 200, incorrect)
            )
            .unwrap()
            .state,
            located.state
        );
    }
    assert!(apply(&i, Some(&located.state), exact(B, MESSAGE, 200, window())).is_none());
    assert_eq!(
        effect(
            apply(
                &i,
                Some(&located.state),
                exact(CHAT, MESSAGE, 403, Value::Null)
            )
            .unwrap()
        )["kind"],
        "forward_access_denied"
    );
    assert_eq!(
        effect(
            apply(
                &i,
                Some(&located.state),
                exact(CHAT, MESSAGE, 200, window())
            )
            .unwrap()
        ),
        json!({"kind":"settled_forward","chat":CHAT,"message":MESSAGE})
    );
}

#[test]
fn direct_receipt_and_durable_claim_are_bound_to_source_client_and_recipient() {
    let i = intent(change(comment()));
    let sent = acquire(&i);
    for (key, value) in [
        ("record_type", json!("post")),
        ("chat_id", json!(B)),
        ("post_id", json!(COMMENT)),
        ("revision", json!("2")),
    ] {
        let mut wrong = ack();
        wrong["result"][key] = value;
        assert_eq!(
            apply(&i, Some(&sent.state), reply(200, wrong))
                .unwrap()
                .state,
            sent.state
        );
    }
    for (key, value) in [
        ("chat", json!(B)),
        ("client", json!(B)),
        ("commentary", json!("other")),
        (
            "source",
            json!({"kind":"feed_post","expected_revision":"11"}),
        ),
    ] {
        let mut other = change(comment());
        other[key] = value;
        assert!(apply(&intent(other), Some(&sent.state), claim()).is_none());
    }
    let located = apply(&i, Some(&sent.state), reply(200, ack())).unwrap();
    assert_eq!(
        effect(located),
        json!({"kind":"refetch_forward","chat":CHAT,"message":MESSAGE})
    );
}
