use nexus_core::messaging::draft::{
    DraftContext, DraftError, DraftScope, DraftState, MAX_DOCUMENT_BYTES, parse_command_json,
};
use serde_json::{Value, json};

const A: &str = "ABCD1234-1111-4111-8111-111111111111";
const B: &str = "22222222-2222-4222-8222-222222222222";
fn context() -> DraftContext {
    DraftContext {
        account_id: "аккаунт 🪐".into(),
        actor_id: "автор/1".into(),
    }
}
fn scope(thread: Option<&str>) -> DraftScope {
    DraftScope {
        account_id: context().account_id,
        actor_id: context().actor_id,
        chat_id: "чат:ключ/без-нормализации".into(),
        thread_id: thread.map(str::to_owned),
    }
}
fn save(id: &str, revision: u64, document: Value) -> Value {
    json!({"op":"save","operationID":id,"expectedRevision":revision,
        "atMilliseconds":1_000.125,"document":document})
}
fn finish(op: &str, request: &str, revision: u64, draft: &str) -> Value {
    json!({"op":op,"operationID":request,"expectedRevision":revision,
        "atMilliseconds":2_000,"draftID":draft})
}
fn document(id: &str, text: &str) -> Value {
    json!({"id":id,"text":text})
}
fn read(state: &mut DraftState, scope: &DraftScope) -> Value {
    state.execute(scope, json!({"op":"read"})).unwrap()
}
fn reopen(state: &DraftState) -> DraftState {
    DraftState::from_json(context(), &state.snapshot_json().unwrap()).unwrap()
}

#[test]
fn rich_and_structural_state_survives_save_consume_and_reopen_without_field_loss() {
    let rich = json!({"id":A,"text":"A😀e\u{301}",
        "entities":[{"type":"bold","offset":0,"length":5,"futureStyle":{"weight":900}},
            {"type":"customEmoji","offset":1,"length":2,"fileID":"opaque/💫"}],
        "selection":{"offset":3,"length":2},
        "reply":{"messageID":"reply/1","chatID":"source chat","quote":{"text":"😀 quote",
            "entities":[{"type":"spoiler","offset":0,"length":2}],"offset":123},"future":true},
        "forwarding":{"sourceChatID":"another chat","messageIDs":["1","2"],"hideNames":true,
            "unhideNamesOnCaptionChange":true},
        "editing":{"messageID":"edit/1","originalEntities":[{"unknown":true}]},
        "media":[{"id":"photo 1","kind":"photo","byteCount":123,"width":100,"height":200,
            "durationMilliseconds":0,"capability":{"expires":345,"token":"opaque"}}],
        "scrollAnchor":{"messageID":"anchor 1","offset":-12.5,"future":{"index":4}},
        "silent":true,"language":"ru-RU","effect":{"id":"effect/1","parameters":[1,2]},
        "content":{"blocks":[{"kind":"table","rows":[[{"kind":"paragraph","text":"cell"}]]},
            {"kind":"blockQuote","blocks":[{"kind":"code","language":"rust","text":"fn main() {}"}]}]},
        "structuralSelection":{"start":{"path":[0,0,0],"offset":1},"end":{"path":[1,0],"offset":2}},
        "composeInputState":{"opaqueFutureNativeField":{"kept":true}},
        "composeDisableUrlPreviews":["https://example.invalid"],"replyMessageSubject":{"raw":1},
        "forwardMessageIds":["raw-1"],"forwardOptionsState":{"raw":2},"editMessage":{"raw":3},
        "selectionState":{"raw":4},"messageActionsState":{"raw":5},"historyScrollState":{"raw":6},
        "mediaRecordingMode":"video","mediaDraftState":{"frames":[{"handle":"live-only"}]},
        "silentPosting":false,"inputLanguage":"ar","sendMessageEffect":123,"postSuggestionState":{"raw":7},
        "extensions":{"futureVersion":42,"unknownArray":[null,false,{"x":"unchanged"}]}});
    let mut state = DraftState::new(context()).unwrap();
    let saved = state
        .execute(&scope(None), save("save rich", 0, rich.clone()))
        .unwrap();
    assert_eq!(saved["draft"], rich);
    state = reopen(&state);
    assert_eq!(read(&mut state, &scope(None))["draft"], rich);
    let consumed = state
        .execute(&scope(None), finish("consume", "consume rich", 1, A))
        .unwrap();
    assert_eq!(consumed["consumed"], rich);
    assert!(consumed["draft"].is_null());
    state = reopen(&state);
    assert_eq!(
        state
            .execute(&scope(None), finish("consume", "consume rich", 1, A))
            .unwrap(),
        consumed
    );
}

#[test]
fn opaque_number_lexemes_and_envelope_extensions_survive() {
    let huge = "9".repeat(400);
    let input =
        format!(r#"{{"id":"{A}","text":"","unknown":{huge},"effect":1.230000,"timestamp":1e+4}}"#);
    let rich: Value = serde_json::from_str(&input).unwrap();
    let mut state = DraftState::new(context()).unwrap();
    state
        .execute(&scope(None), save("numbers", 0, rich.clone()))
        .unwrap();
    let mut envelope: Value = serde_json::from_slice(&state.snapshot_json().unwrap()).unwrap();
    envelope["futureEnvelope"] = rich["unknown"].clone();
    envelope["slots"][0]["futureSlot"] = json!({"keep":"yes"});
    let bytes = serde_json::to_vec(&envelope).unwrap();
    let restored = DraftState::from_json(context(), &bytes).unwrap();
    let output: Value = serde_json::from_slice(&restored.snapshot_json().unwrap()).unwrap();
    assert_eq!(output, envelope);
    let output_text = String::from_utf8(restored.snapshot_json().unwrap()).unwrap();
    assert!(output_text.contains(&huge));
    assert!(output_text.contains("1.230000"));
    assert!(output_text.contains("1e+4"));
}

#[test]
fn utf16_entity_and_selection_boundaries_reject_half_surrogates() {
    let mut state = DraftState::new(context()).unwrap();
    for (offset, length) in [(1, 1), (2, 1), (2, 0), (0, 5), (u64::MAX, 1)] {
        for field in ["entities", "selection"] {
            let mut doc = document(A, "a😀b");
            doc[field] = if field == "entities" {
                json!([{"type":"bold","offset":offset,"length":length}])
            } else {
                json!({"offset":offset,"length":length})
            };
            let before = state.snapshot_json().unwrap();
            assert!(
                state
                    .execute(&scope(None), save("invalid", 0, doc))
                    .is_err()
            );
            assert_eq!(state.snapshot_json().unwrap(), before);
        }
    }
    let mut doc = document(A, "a😀b");
    doc["entities"] = json!([{"type":"future-kind","offset":1,"length":2}]);
    doc["selection"] = json!({"offset":4,"length":0});
    state.execute(&scope(None), save("valid", 0, doc)).unwrap();
}

#[test]
fn combining_scalars_are_not_incorrectly_treated_as_surrogate_pairs() {
    let mut state = DraftState::new(context()).unwrap();
    let doc = json!({"id":A,"text":"e\u{301}","entities":[{"type":"bold","offset":1,"length":1}],
        "selection":{"offset":1,"length":0}});
    state.execute(&scope(None), save("scalar", 0, doc)).unwrap();
}

#[test]
fn quote_has_its_own_utf16_ranges() {
    let mut state = DraftState::new(context()).unwrap();
    let doc = json!({"id":A,"reply":{"quote":{"text":"😀","entities":[{"type":"italic","offset":1,"length":1}]}}});
    assert!(state.execute(&scope(None), save("quote", 0, doc)).is_err());
    assert_eq!(state.revision(), 0);
}

#[test]
fn account_actor_and_thread_identity_are_independent() {
    let mut state = DraftState::new(context()).unwrap();
    assert_eq!(
        read(&mut state, &scope(None)),
        json!({"revision":0,"draft":null})
    );
    assert!(state.scopes().is_empty());
    for (thread, text) in [
        (None, "main"),
        (Some("é"), "composed"),
        (Some("e\u{301}"), "decomposed"),
    ] {
        state
            .execute(&scope(thread), save("same operation", 0, document(A, text)))
            .unwrap();
    }
    assert_eq!(state.revision(), 3);
    assert_eq!(
        read(&mut state, &scope(Some("é")))["draft"]["text"],
        "composed"
    );
    assert_eq!(
        read(&mut state, &scope(Some("e\u{301}")))["draft"]["text"],
        "decomposed"
    );
    let before = state.snapshot_json().unwrap();
    let mut foreign = scope(None);
    foreign.account_id = "another".into();
    assert_eq!(
        state.execute(&foreign, json!({"op":"read"})),
        Err(DraftError::AccountMismatch)
    );
    foreign = scope(None);
    foreign.actor_id = "another".into();
    assert_eq!(
        state.execute(&foreign, json!({"op":"read"})),
        Err(DraftError::ActorMismatch)
    );
    assert_eq!(state.snapshot_json().unwrap(), before);
    assert_eq!(reopen(&state).scopes(), state.scopes());
}

#[test]
fn slot_cas_and_exact_replay_survive_later_changes() {
    let mut state = DraftState::new(context()).unwrap();
    let first = save("first", 0, document(A, "one"));
    let first_result = state.execute(&scope(None), first.clone()).unwrap();
    state
        .execute(&scope(None), save("second", 1, document(A, "two")))
        .unwrap();
    let before = state.snapshot_json().unwrap();
    assert_eq!(
        state.execute(&scope(None), first.clone()).unwrap(),
        first_result
    );
    assert_eq!(state.snapshot_json().unwrap(), before);
    assert_eq!(
        state.execute(&scope(None), save("third", 1, document(A, "stale"))),
        Err(DraftError::Conflict)
    );
    assert_eq!(
        state.execute(&scope(None), save("first", 0, document(A, "changed"))),
        Err(DraftError::IdempotencyConflict)
    );
    let mut restored = reopen(&state);
    assert_eq!(restored.execute(&scope(None), first).unwrap(), first_result);
    assert_eq!(read(&mut restored, &scope(None))["draft"]["text"], "two");
}

#[test]
fn clear_before_first_autosave_fences_the_generation() {
    let mut state = DraftState::new(context()).unwrap();
    state
        .execute(&scope(None), finish("clear", "discard new draft", 0, A))
        .unwrap();
    assert_eq!(
        state.execute(&scope(None), save("late", 0, document(A, "late"))),
        Err(DraftError::Conflict)
    );
    assert_eq!(
        state.execute(
            &scope(None),
            save("late retry", 1, document(&A.to_lowercase(), "late"))
        ),
        Err(DraftError::StaleDraft)
    );
    state = reopen(&state);
    state
        .execute(&scope(None), save("new generation", 1, document(B, "new")))
        .unwrap();
    assert_eq!(
        state.execute(&scope(None), finish("clear", "old clear", 2, A)),
        Err(DraftError::StaleDraft)
    );
    assert_eq!(read(&mut state, &scope(None))["draft"]["id"], B);
}

#[test]
fn consume_and_replacement_cannot_resurrect_old_drafts() {
    let mut state = DraftState::new(context()).unwrap();
    state
        .execute(&scope(None), save("first", 0, document(A, "one")))
        .unwrap();
    state
        .execute(&scope(None), save("replacement", 1, document(B, "two")))
        .unwrap();
    assert_eq!(
        state.execute(&scope(None), save("late old", 2, document(A, "old"))),
        Err(DraftError::StaleDraft)
    );
    let consume = finish("consume", "send local", 2, B);
    let consumed = state.execute(&scope(None), consume.clone()).unwrap();
    assert_eq!(consumed["consumed"]["text"], "two");
    assert_eq!(
        state.execute(&scope(None), save("late new", 3, document(B, "resurrect"))),
        Err(DraftError::StaleDraft)
    );
    assert_eq!(
        state.execute(&scope(None), finish("consume", "other consume", 3, B)),
        Err(DraftError::NotFound)
    );
    state = reopen(&state);
    assert_eq!(state.execute(&scope(None), consume).unwrap(), consumed);
}

#[test]
fn malformed_documents_cannot_replace_a_valid_draft() {
    let mut state = DraftState::new(context()).unwrap();
    state
        .execute(&scope(None), save("good", 0, document(A, "kept")))
        .unwrap();
    let before = state.snapshot_json().unwrap();
    for invalid in [
        json!({"id":"bad"}),
        json!({"id":B,"accountID":"foreign"}),
        json!({"id":B,"threadID":123}),
        json!({"id":B,"silent":1}),
        json!({"id":B,"inputLanguage":false}),
        json!({"id":B,"media":[{"id":"same"},{"id":"same"}]}),
        json!({"id":B,"media":[{"id":"file","accountID":"foreign"}]}),
        json!({"id":B,"media":[{"id":"file","durationMilliseconds":-1}]}),
        json!({"id":B,"reply":{"accountID":"foreign"}}),
        json!({"id":B,"text":"short","entities":[{"type":"bold","offset":0,"length":0}]}),
    ] {
        assert!(
            state
                .execute(&scope(None), save("bad", 1, invalid))
                .is_err()
        );
        assert_eq!(state.snapshot_json().unwrap(), before);
    }
}

#[test]
fn size_limit_rejects_without_losing_existing_draft_or_allocating_a_receipt() {
    let mut state = DraftState::new(context()).unwrap();
    state
        .execute(&scope(None), save("good", 0, document(A, "kept")))
        .unwrap();
    let before = state.snapshot_json().unwrap();
    assert_eq!(
        state.execute(
            &scope(None),
            save("large", 1, document(A, &"x".repeat(MAX_DOCUMENT_BYTES)))
        ),
        Err(DraftError::LimitExceeded)
    );
    assert_eq!(state.snapshot_json().unwrap(), before);
    state
        .execute(
            &scope(None),
            save("large", 1, document(A, "valid replacement")),
        )
        .unwrap();
}

#[test]
fn corrupt_snapshot_or_scope_cannot_be_adopted() {
    let mut state = DraftState::new(context()).unwrap();
    state
        .execute(&scope(None), save("one", 0, document(A, "one")))
        .unwrap();
    let original: Value = serde_json::from_slice(&state.snapshot_json().unwrap()).unwrap();
    for change in [
        "version",
        "account",
        "actor",
        "duplicate",
        "revision",
        "receipt",
        "active-retired",
    ] {
        let mut corrupt = original.clone();
        match change {
            "version" => corrupt["version"] = json!(2),
            "account" => corrupt["context"]["accountID"] = json!("foreign"),
            "actor" => corrupt["context"]["actorID"] = json!("foreign"),
            "duplicate" => {
                let duplicate = corrupt["slots"][0].clone();
                corrupt["slots"].as_array_mut().unwrap().push(duplicate);
            }
            "revision" => corrupt["revision"] = json!(10),
            "receipt" => {
                corrupt["slots"][0]["receipts"]["one"]["result"]["draft"]["text"] =
                    json!("different")
            }
            "active-retired" => corrupt["slots"][0]["retiredDraftIDs"] = json!([A.to_lowercase()]),
            _ => unreachable!(),
        }
        assert!(
            DraftState::from_json(context(), &serde_json::to_vec(&corrupt).unwrap()).is_err(),
            "{change}"
        );
    }
    let bytes = String::from_utf8(state.snapshot_json().unwrap()).unwrap();
    let duplicate = bytes.replacen("\"revision\":1", "\"revision\":1,\"revision\":1", 1);
    assert!(DraftState::from_json(context(), duplicate.as_bytes()).is_err());
}

#[test]
fn invalid_timestamp_and_unknown_command_fields_are_atomic() {
    let mut state = DraftState::new(context()).unwrap();
    for at in [
        json!(null),
        json!("now"),
        serde_json::from_str::<Value>("1e9999").unwrap(),
    ] {
        let mut command = save("time", 0, document(A, "one"));
        command["atMilliseconds"] = at;
        assert!(state.execute(&scope(None), command).is_err());
        assert_eq!(state.revision(), 0);
    }
    let mut command = save("unknown", 0, document(A, "one"));
    command["unexpected"] = json!(true);
    assert!(state.execute(&scope(None), command).is_err());
    assert!(state.scopes().is_empty());
}

#[test]
fn structural_only_draft_needs_no_flattened_text_projection() {
    let doc = json!({"id":A,"content":{"blocks":[{"kind":"formula","source":"x²"},
        {"kind":"pullQuote","children":[]}]},"structuralSelection":{"block":1,"cell":[2,3]},
        "mediaDraftState":{"unknownRecording":{"opaque":true}}});
    let mut state = DraftState::new(context()).unwrap();
    state
        .execute(&scope(None), save("structure", 0, doc.clone()))
        .unwrap();
    assert_eq!(read(&mut reopen(&state), &scope(None))["draft"], doc);
}

#[test]
fn raw_command_parser_rejects_duplicate_fields_before_decoding() {
    assert!(parse_command_json(br#"{"op":"read","op":"save"}"#).is_err());
    assert!(parse_command_json(br#"{"op":"save","document":{"x":1,"x":2}}"#).is_err());
    let huge = "8".repeat(400);
    let raw = format!(r#"{{"op":"save","document":{{"future":{huge}}}}}"#);
    let parsed = parse_command_json(raw.as_bytes()).unwrap();
    assert_eq!(parsed["document"]["future"].to_string(), huge);
}

#[test]
fn reserved_json_marker_is_rejected_instead_of_silently_changing_metadata() {
    for raw in [
        br#"{"future":{"$serde_json::private::Number":"123"}}"#.as_slice(),
        br#"{"future":{"$serde_json::private::\u004eumber":"123"}}"#.as_slice(),
    ] {
        assert!(parse_command_json(raw).is_err());
    }
    let mut state = DraftState::new(context()).unwrap();
    let mut doc = document(A, "unchanged");
    doc["metadata"] = json!({"$serde_json::private::Number":"123"});
    assert!(
        state
            .execute(&scope(None), save("reserved", 0, doc))
            .is_err()
    );
    assert_eq!(state.revision(), 0);
    let snapshot = String::from_utf8(state.snapshot_json().unwrap()).unwrap();
    let altered = snapshot.replacen(
        "{",
        r#"{"future":{"$serde_json::private::Number":"123"},"#,
        1,
    );
    assert!(DraftState::from_json(context(), altered.as_bytes()).is_err());
    assert_eq!(
        parse_command_json(br#"{"text":"$serde_json::private::Number"}"#).unwrap()["text"],
        "$serde_json::private::Number"
    );
}
