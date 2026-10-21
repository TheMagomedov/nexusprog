use nexus_core::messaging::history::{
    HistoryContext, HistoryCursor, HistoryError, MAX_RECORD_BYTES, MessageRecord, MessageScope,
    OrderKey, OutboxRecord, OutboxState, parse_record_json,
};
use serde_json::{Value, json};

fn scope() -> MessageScope {
    MessageScope {
        account_id: "native-account:-123".into(),
        actor_id: "peer:456".into(),
        chat_id: "чат/😀".into(),
        thread_id: None,
        lane: "regular".into(),
    }
}
fn document() -> Value {
    let mut doc = serde_json::to_value(scope()).unwrap();
    doc["messageKey"] = json!("local-message/1");
    doc["clientID"] = json!("client/9223372036854775807");
    doc["order"] = json!({"timestamp":1_200_000,"namespace":-1,"id":12});
    doc["content"] = json!({"text":"a😀e\u{301}","entities":[
        {"type":"customEmoji","offset":1,"length":2,"id":"emoji/1"},
        {"type":"unknownStyle","offset":3,"length":2,"future":"kept"}
    ]});
    doc
}
fn record() -> MessageRecord {
    MessageRecord::from_document(&scope(), document()).unwrap()
}
fn queued() -> OutboxRecord {
    OutboxRecord::queued(&scope(), &record(), 1_200_000).unwrap()
}
fn command(op: &str, revision: u64) -> Value {
    json!({"op":op,"expectedRevision":revision,"atMilliseconds":1_201_000})
}
fn attempt_command(op: &str, revision: u64, generation: u64, token: &str) -> Value {
    let mut command = command(op, revision);
    command["generation"] = json!(generation);
    command["token"] = json!(token);
    command
}
fn begin(outbox: &OutboxRecord, token: &str) -> OutboxRecord {
    let mut command = command("begin_attempt", outbox.revision());
    command["token"] = json!(token);
    outbox.transition(command).unwrap()
}

#[test]
fn message_projection_preserves_every_native_family_and_numeric_lexeme() {
    let mut doc = document();
    let families = json!({
        "customStableID":"4294967295","stableVersion":"18446744073709551615",
        "globallyUniqueID":"-9223372036854775808","groupingKey":"9223372036854775807",
        "flags":{"raw":4294967295u32,"unknownBit":true},
        "tags":{"raw":123},"globalTags":{"raw":456},"localTags":{"raw":789},
        "forwardInfo":{"authorID":"author","sourceID":"source","sourceMessageID":"composite",
            "date":42,"authorSignature":"signature","psaType":"notice","flags":65535},
        "attributes":[{"type":"entities","rawBase64":"AAEC"},
            {"type":"richText","instantPage":{"blocks":[{"kind":"table","cells":["a"]}]}},
            {"type":"future-opaque-codec","version":999,"rawBase64":"AwQF"}],
        "media":[{"type":"video","rawBase64":"BgcI","resources":[{"id":"resource:1"}]},
            {"type":"future-kind","rawBase64":"CQoL"}],
        "associatedMessages":{"reply":{"kind":"unknown"}},"associatedPeers":["peer/1"],
        "associatedStories":[{"raw":true}],
        "reply":{"messageKey":"reply/1","chatID":"other/chat","quote":{"text":"😀",
            "entities":[{"type":"bold","offset":0,"length":2}],"offset":17}},
        "source":{"timestampSeconds":1200,"rawRow":{"keyBase64":"AA==","valueBase64":"AQ=="},
            "outgoingInfo":{"uniqueID":"-123","acknowledged":true}},
        "unknownRoot":{"future":[null,true,"unchanged"]}
    });
    doc.as_object_mut()
        .unwrap()
        .extend(families.as_object().unwrap().clone());
    let huge = "9".repeat(400);
    let raw = format!(r#"{{"huge":{huge},"fraction":1.2300000000000000000001,"exponent":1e+77}}"#);
    doc["unknownNumbers"] = parse_record_json(raw.as_bytes()).unwrap();
    let bytes = serde_json::to_vec(&doc).unwrap();
    let message =
        MessageRecord::from_document(&scope(), parse_record_json(&bytes).unwrap()).unwrap();
    assert_eq!(message.document(), &doc);
    assert_eq!(message.order().timestamp, 1_200_000);
    assert_eq!(message.order().namespace, -1);
    assert_eq!(message.order().tie_breaker, "local-message/1");
    let output = serde_json::to_string(message.document()).unwrap();
    assert!(output.contains(&huge));
    assert!(output.contains("1.2300000000000000000001"));
    assert!(output.contains("1e+77"));
    assert_eq!(message.into_document(), doc);
}

#[test]
fn account_actor_chat_thread_and_lane_are_exact_boundaries() {
    let context = HistoryContext {
        account_id: scope().account_id,
        actor_id: scope().actor_id,
    };
    scope().validate_owner(&context).unwrap();
    assert_eq!(scope().draft_scope().thread_id, None);
    for (field, expected) in [
        ("accountID", HistoryError::AccountMismatch),
        ("actorID", HistoryError::ActorMismatch),
        ("chatID", HistoryError::ScopeMismatch),
        ("threadID", HistoryError::ScopeMismatch),
        ("lane", HistoryError::ScopeMismatch),
    ] {
        let mut doc = document();
        doc[field] = json!("other");
        assert_eq!(
            MessageRecord::from_document(&scope(), doc).unwrap_err(),
            expected
        );
    }
    let mut other = scope();
    other.account_id = "other".into();
    assert_eq!(
        other.validate_owner(&context),
        Err(HistoryError::AccountMismatch)
    );
    other = scope();
    other.actor_id = "other".into();
    assert_eq!(
        other.validate_owner(&context),
        Err(HistoryError::ActorMismatch)
    );
    for invalid_thread in [json!(2), json!(false), json!({})] {
        let mut doc = document();
        doc["threadID"] = invalid_thread;
        assert_eq!(
            MessageRecord::from_document(&scope(), doc).unwrap_err(),
            HistoryError::ScopeMismatch
        );
    }
    let mut threaded = scope();
    threaded.thread_id = Some("thread:-9223372036854775808".into());
    let mut doc = document();
    doc["threadID"] = json!(threaded.thread_id);
    MessageRecord::from_document(&threaded, doc.clone()).unwrap();
    doc.as_object_mut().unwrap().remove("threadID");
    assert_eq!(
        MessageRecord::from_document(&threaded, doc).unwrap_err(),
        HistoryError::ScopeMismatch
    );
}

#[test]
fn identifiers_are_opaque_not_ascii_or_unicode_normalized() {
    let mut a = scope();
    a.chat_id = "e\u{301}".into();
    let mut b = a.clone();
    b.chat_id = "é".into();
    a.validate().unwrap();
    b.validate().unwrap();
    assert_ne!(a, b);
    for invalid in ["".to_owned(), "x\0y".to_owned(), "x".repeat(4097)] {
        let mut scope = scope();
        scope.lane = invalid;
        assert!(scope.validate().is_err());
    }
    for field in ["messageKey", "clientID", "serverID"] {
        let mut doc = document();
        doc[field] = json!(42);
        assert!(MessageRecord::from_document(&scope(), doc).is_err());
    }
}

#[test]
fn total_history_order_and_cursor_reject_cross_snapshot_or_scope() {
    let mut orders = [
        OrderKey {
            timestamp: 1,
            namespace: 1,
            id: 2,
            tie_breaker: "b".into(),
        },
        OrderKey {
            timestamp: -1,
            namespace: 9,
            id: 99,
            tie_breaker: "z".into(),
        },
        OrderKey {
            timestamp: 1,
            namespace: 0,
            id: i64::MAX,
            tie_breaker: "z".into(),
        },
        OrderKey {
            timestamp: 1,
            namespace: 1,
            id: 2,
            tie_breaker: "a".into(),
        },
        OrderKey {
            timestamp: 1,
            namespace: 1,
            id: -1,
            tie_breaker: "z".into(),
        },
    ];
    orders.sort();
    assert_eq!(
        orders
            .iter()
            .map(|v| v.tie_breaker.as_str())
            .collect::<Vec<_>>(),
        vec!["z", "z", "z", "a", "b"]
    );
    let cursor = HistoryCursor::new(scope(), 12, orders[3].clone()).unwrap();
    let roundtrip: HistoryCursor =
        serde_json::from_value(serde_json::to_value(&cursor).unwrap()).unwrap();
    roundtrip.validate(&scope(), 12).unwrap();
    assert_eq!(
        roundtrip.validate(&scope(), 13),
        Err(HistoryError::Conflict)
    );
    for field in ["account", "actor", "chat", "thread", "lane"] {
        let mut other = scope();
        match field {
            "account" => other.account_id = "another".into(),
            "actor" => other.actor_id = "another".into(),
            "chat" => other.chat_id = "another".into(),
            "thread" => other.thread_id = Some("another".into()),
            _ => other.lane = "scheduled".into(),
        }
        assert!(roundtrip.validate(&other, 12).is_err());
    }
}

#[test]
fn exact_integer_order_rejects_float_overflow_or_substituted_tie_breaker() {
    for (field, invalid) in [
        ("timestamp", json!(1.5)),
        ("timestamp", json!(u64::MAX)),
        ("namespace", json!(2147483648i64)),
        ("namespace", json!(-2147483649i64)),
        ("id", json!("12")),
        ("id", json!(u64::MAX)),
        ("tieBreaker", json!("other")),
    ] {
        let mut doc = document();
        doc["order"][field] = invalid;
        assert!(MessageRecord::from_document(&scope(), doc).is_err());
    }
    let mut doc = document();
    doc["order"] =
        json!({"timestamp":i64::MIN,"namespace":i32::MIN,"id":i64::MAX,"futureOrderMetadata":true});
    assert_eq!(
        MessageRecord::from_document(&scope(), doc.clone())
            .unwrap()
            .document(),
        &doc
    );
}

#[test]
fn rich_text_ranges_are_utf16_and_opaque_structural_content_is_kept() {
    for (offset, length) in [(1, 1), (2, 1), (2, 0), (0, 6), (u64::MAX, 1)] {
        let mut doc = document();
        doc["content"]["entities"] = json!([{"type":"bold","offset":offset,"length":length}]);
        assert!(MessageRecord::from_document(&scope(), doc).is_err());
    }
    let mut doc = document();
    doc["content"]["entities"] = json!([{"type":"underline","offset":4,"length":1}]);
    doc["content"]["structuralContent"] = json!({"blocks":[{"kind":"formula","text":"x²"},
        {"kind":"nestedQuote","children":[{"kind":"table","rows":[["cell"]]}]}]});
    assert_eq!(
        MessageRecord::from_document(&scope(), doc.clone())
            .unwrap()
            .document(),
        &doc
    );
    for field in ["media", "attributes"] {
        let mut doc = document();
        doc[field] = json!([{"accountID":"another"}]);
        assert_eq!(
            MessageRecord::from_document(&scope(), doc).unwrap_err(),
            HistoryError::AccountMismatch
        );
    }
}

#[test]
fn raw_parser_rejects_duplicates_reserved_keys_and_per_record_limit() {
    for raw in [
        r#"{"a":1,"a":2}"#,
        r#"{"x":{"b":1,"b":2}}"#,
        r#"{"$serde_json::private::Number":"123"}"#,
        r#"{"\u0024serde_json::private::Number":"123"}"#,
    ] {
        assert!(parse_record_json(raw.as_bytes()).is_err());
    }
    assert_eq!(
        parse_record_json(br#"{"x":"$serde_json::private::Number"}"#).unwrap()["x"],
        "$serde_json::private::Number"
    );
    assert_eq!(
        parse_record_json(&vec![b' '; MAX_RECORD_BYTES + 1]),
        Err(HistoryError::LimitExceeded)
    );
    let mut doc = document();
    doc["unknown"] = json!("x".repeat(MAX_RECORD_BYTES));
    assert_eq!(
        MessageRecord::from_document(&scope(), doc).unwrap_err(),
        HistoryError::LimitExceeded
    );
}

#[test]
fn local_enqueue_needs_client_identity_and_never_requeues_a_server_record() {
    let mut doc = document();
    doc.as_object_mut().unwrap().remove("clientID");
    let message = MessageRecord::from_document(&scope(), doc).unwrap();
    assert!(OutboxRecord::queued(&scope(), &message, 0).is_err());
    let mut doc = document();
    doc["serverID"] = json!("server/composite/1");
    let message = MessageRecord::from_document(&scope(), doc).unwrap();
    assert!(OutboxRecord::queued(&scope(), &message, 0).is_err());
    assert_eq!(queued().state(), OutboxState::Queued);
    assert_eq!(queued().revision(), 0);
    assert!(queued().attempt().is_none());
}

#[test]
fn ambiguity_never_retries_and_cancellation_during_send_needs_reconciliation() {
    let in_flight = begin(&queued(), "attempt/1");
    let mut failure = attempt_command("failure", 1, 1, "attempt/1");
    failure["outcome"] = json!("unknown");
    failure["reason"] = json!("socket closed after write");
    let uncertain = in_flight.transition(failure).unwrap();
    assert_eq!(uncertain.state(), OutboxState::AwaitingReconciliation);
    let mut retry = command("begin_attempt", 2);
    retry["token"] = json!("attempt/2");
    assert_eq!(
        uncertain.transition(retry).unwrap_err(),
        HistoryError::InvalidTransition
    );
    let cancelled = in_flight
        .transition(attempt_command("cancel", 1, 1, "attempt/1"))
        .unwrap();
    assert_eq!(cancelled.state(), OutboxState::AwaitingReconciliation);
    assert!(cancelled.document().get("acceptance").is_none());
    assert!(cancelled.document().get("delivered").is_none());
    let mut unknown = attempt_command("reconcile", 2, 1, "attempt/1");
    unknown["outcome"] = json!("unknown");
    unknown["evidence"] = json!({"lookup":"not yet definitive"});
    assert_eq!(
        uncertain.transition(unknown).unwrap().state(),
        OutboxState::AwaitingReconciliation
    );
}

#[test]
fn retries_are_explicit_and_old_attempt_callbacks_cannot_mutate_new_attempt() {
    let first = begin(&queued(), "attempt/1");
    let mut failure = attempt_command("failure", 1, 1, "attempt/1");
    failure["outcome"] = json!("not_accepted");
    let failed = first.transition(failure).unwrap();
    assert_eq!(failed.state(), OutboxState::Failed);
    let second = begin(&failed, "attempt/2");
    assert_eq!(second.attempt().unwrap().generation, 2);
    for op in ["failure", "accepted", "cancel"] {
        let mut old = attempt_command(op, 3, 1, "attempt/1");
        old["outcome"] = json!("unknown");
        old["serverID"] = json!("server/1");
        old["evidence"] = json!({"ack":"old attempt"});
        let before = second.document().clone();
        assert_eq!(
            second.transition(old).unwrap_err(),
            HistoryError::StaleAttempt
        );
        assert_eq!(second.document(), &before);
    }
    let mut duplicate = command("begin_attempt", 2);
    duplicate["token"] = json!("attempt/1");
    assert_eq!(
        failed.transition(duplicate).unwrap_err(),
        HistoryError::StaleAttempt
    );
}

#[test]
fn server_acceptance_is_exact_and_does_not_fabricate_delivery_read_or_content() {
    let in_flight = begin(&queued(), "attempt/1");
    let mut accepted = attempt_command("accepted", 1, 1, "attempt/1");
    accepted["serverID"] = json!("server:peer/namespace/123");
    assert!(in_flight.transition(accepted.clone()).is_err());
    accepted["evidence"] = json!({"transportReceipt":"receipt/1","authoritative":true});
    accepted["messageKey"] = json!("wrong");
    assert_eq!(
        in_flight.transition(accepted.clone()).unwrap_err(),
        HistoryError::ScopeMismatch
    );
    accepted["messageKey"] = json!(in_flight.message_key());
    accepted["clientID"] = json!("wrong client");
    assert_eq!(
        in_flight.transition(accepted.clone()).unwrap_err(),
        HistoryError::ScopeMismatch
    );
    accepted["clientID"] = json!(in_flight.client_id());
    let complete = in_flight.transition(accepted.clone()).unwrap();
    assert_eq!(complete.state(), OutboxState::Accepted);
    assert_eq!(complete.message_key(), in_flight.message_key());
    assert_eq!(complete.client_id(), in_flight.client_id());
    assert_eq!(
        complete.document()["acceptance"]["serverID"],
        accepted["serverID"]
    );
    for forbidden in ["delivery", "delivered", "read", "content"] {
        assert!(complete.document().get(forbidden).is_none());
    }
    assert_eq!(
        complete.transition(accepted).unwrap_err(),
        HistoryError::Conflict
    );
    assert_eq!(
        complete.transition(command("cancel", 2)).unwrap_err(),
        HistoryError::InvalidTransition
    );
}

#[test]
fn imported_pending_is_always_uncertain_and_opaque_flags_are_preserved() {
    let mut doc = document();
    doc.as_object_mut().unwrap().remove("clientID");
    let message = MessageRecord::from_document(&scope(), doc).unwrap();
    let source = json!({"state":"sent","acknowledged":true,"unsent":true,"sending":true,
        "uniqueID":"-9223372036854775808","future":{"rawBase64":"AQID"}});
    let pending = OutboxRecord::import_pending(&scope(), &message, source.clone(), 99).unwrap();
    assert_eq!(pending.state(), OutboxState::AwaitingReconciliation);
    assert_eq!(pending.document()["source"], source);
    let mut accepted = command("reconcile", 0);
    accepted["outcome"] = json!("accepted");
    accepted["serverID"] = json!("server/1");
    accepted["evidence"] = json!({"lookup":"authoritative matching record"});
    let completed = pending.transition(accepted.clone()).unwrap();
    assert_eq!(completed.state(), OutboxState::Accepted);
    assert_eq!(completed.document()["source"], source);
    accepted["outcome"] = json!("not_accepted");
    let rejected = pending.transition(accepted).unwrap();
    let mut retry = command("begin_attempt", 1);
    retry["token"] = json!("invented-new-send");
    assert_eq!(
        rejected.transition(retry).unwrap_err(),
        HistoryError::InvalidTransition
    );
}

#[test]
fn cancellation_before_transport_is_terminal_and_revision_guards_are_atomic() {
    let outbox = queued();
    let cancelled = outbox.transition(command("cancel", 0)).unwrap();
    assert_eq!(cancelled.state(), OutboxState::Cancelled);
    assert_eq!(outbox.state(), OutboxState::Queued);
    assert_eq!(
        outbox.transition(command("cancel", 1)).unwrap_err(),
        HistoryError::Conflict
    );
    let mut begin = command("begin_attempt", 1);
    begin["token"] = json!("late send");
    assert_eq!(
        cancelled.transition(begin).unwrap_err(),
        HistoryError::InvalidTransition
    );
    let mut forged = queued().into_document();
    forged["revision"] = json!(u64::MAX);
    let full = OutboxRecord::from_document(&scope(), forged).unwrap();
    assert_eq!(
        full.transition(command("cancel", u64::MAX)).unwrap_err(),
        HistoryError::CounterExhausted
    );
}

#[test]
fn outbox_reopen_validates_consistency_and_preserves_future_metadata() {
    let mut raw = begin(&queued(), "attempt/1").into_document();
    raw["future"] = parse_record_json(br#"{"number":1.200000,"nested":{"keep":true}}"#).unwrap();
    raw["attempt"]["futureAttempt"] = json!({"nonce":"opaque"});
    let reloaded = OutboxRecord::from_document(&scope(), raw.clone()).unwrap();
    assert_eq!(reloaded.document(), &raw);
    let mut failure = attempt_command("failure", 1, 1, "attempt/1");
    failure["outcome"] = json!("unknown");
    failure["futureCommandEvidence"] = json!({"kept":true});
    let next = reloaded.transition(failure.clone()).unwrap();
    assert_eq!(next.document()["future"], raw["future"]);
    assert_eq!(next.document()["attempt"], raw["attempt"]);
    assert_eq!(next.document()["lastTransition"], failure);
    for (field, value) in [
        ("state", json!("future_state")),
        ("attempt", Value::Null),
        ("updatedAtMilliseconds", json!(1.5)),
        ("clientID", Value::Null),
    ] {
        let mut invalid = raw.clone();
        invalid[field] = value;
        assert!(OutboxRecord::from_document(&scope(), invalid).is_err());
    }
    let mut malformed_accepted = raw;
    malformed_accepted["state"] = json!("accepted");
    assert!(OutboxRecord::from_document(&scope(), malformed_accepted).is_err());
}

#[test]
fn retry_retains_old_attempt_metadata_and_rejects_forged_attempt_history() {
    let mut raw = begin(&queued(), "attempt/1").into_document();
    raw["attempt"]["futureAttempt"] = json!({"opaqueTicket":"do not drop"});
    let first = OutboxRecord::from_document(&scope(), raw.clone()).unwrap();
    let mut failed = attempt_command("failure", 1, 1, "attempt/1");
    failed["outcome"] = json!("not_accepted");
    let second = begin(&first.transition(failed).unwrap(), "attempt/2");
    assert_eq!(second.document()["priorAttempts"], json!([raw["attempt"]]));
    assert_eq!(second.attempt().unwrap().generation, 2);
    let mut invalid = second.into_document();
    invalid["priorAttempts"][0]["generation"] = json!(2);
    assert!(OutboxRecord::from_document(&scope(), invalid).is_err());
}

#[test]
fn malformed_callbacks_and_oversized_transitions_cannot_destroy_current_record() {
    let mut message = document();
    message.as_object_mut().unwrap().remove("clientID");
    let message = MessageRecord::from_document(&scope(), message).unwrap();
    let unknown =
        OutboxRecord::import_pending(&scope(), &message, json!({"raw":"original"}), 0).unwrap();
    let mut callback = command("reconcile", 0);
    callback["outcome"] = json!("not_accepted");
    callback["evidence"] = json!({"proof":"known rejection"});
    callback["clientID"] = json!(123);
    assert_eq!(
        unknown.transition(callback).unwrap_err(),
        HistoryError::ScopeMismatch
    );
    let original = queued();
    let before = original.document().clone();
    let mut huge = command("cancel", 0);
    huge["future"] = json!("x".repeat(MAX_RECORD_BYTES));
    assert_eq!(
        original.transition(huge).unwrap_err(),
        HistoryError::LimitExceeded
    );
    assert_eq!(original.document(), &before);
    let mut overflow = begin(&original, "attempt/1").into_document();
    overflow["attempt"]["generation"] = json!(u64::MAX);
    let maximum = OutboxRecord::from_document(&scope(), overflow).unwrap();
    let mut failed = attempt_command("failure", 1, u64::MAX, "attempt/1");
    failed["outcome"] = json!("not_accepted");
    let failed = maximum.transition(failed).unwrap();
    let mut retry = command("begin_attempt", 2);
    retry["token"] = json!("next");
    assert_eq!(
        failed.transition(retry).unwrap_err(),
        HistoryError::CounterExhausted
    );
}
