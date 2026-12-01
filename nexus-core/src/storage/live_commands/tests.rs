use super::*;
use std::sync::atomic::{AtomicU64, Ordering};

struct Sandbox(PathBuf);
impl Sandbox {
    fn new() -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let p = PathBuf::from("/tmp").join(format!(
            "nxc1-{}-{}",
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::create_dir(&p).unwrap();
        Self(p)
    }
    fn path(&self) -> PathBuf {
        self.0.join("commands.sqlite")
    }
    fn open(&self) -> LiveCommandRepository {
        LiveCommandRepository::open(self.path(), context(), "source".into(), "epoch".into())
            .unwrap()
    }
}
impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}
fn context() -> DraftContext {
    DraftContext {
        account_id: "account".into(),
        actor_id: "self".into(),
    }
}
fn scope() -> Scope {
    Scope {
        peer_id: "-99".into(),
        thread_id: Some("100".into()),
    }
}
fn b64(bytes: &[u8]) -> String {
    super::super::native_outbox::encode_base64(bytes)
}
fn save(r: &mut LiveCommandRepository, editor: &str, generation: i64, text: &str) -> DraftWitness {
    let expected_revision = r.draft_current(&scope()).unwrap()["revision"]
        .as_i64()
        .unwrap();
    let result = r
        .draft_save(&DraftSave {
            scope: scope(),
            editor_id: editor.into(),
            generation,
            draft_id: format!("draft-{editor}"),
            expected_revision,
            snapshot_base64: b64(text.as_bytes()),
        })
        .unwrap();
    serde_json::from_value(result["witness"].clone()).unwrap()
}
fn member(text: &str) -> Member {
    Member {
        kind: MemberKind::Message,
        destination_peer_id: "-99".into(),
        destination_thread_id: Some("100".into()),
        text: text.into(),
        forward_source: None,
        group_key: None,
        entities: Vec::new(),
        reply: None,
        story_reply: None,
        options: SendOptions {
            silent: false,
            schedule_time: None,
            send_as_peer_id: None,
            effect_id: None,
            forward_hide_names: false,
            forward_hide_captions: false,
        },
        media_references: Vec::new(),
        extensions: Vec::new(),
    }
}
fn send(operation: &str, draft: Option<DraftWitness>) -> Admit {
    Admit {
        operation_id: operation.into(),
        kind: Kind::Send,
        scope: scope(),
        consumption_projection_base64: draft.as_ref().map(|_| b64(b"after-send")),
        preparation_fingerprint: None,
        draft,
        payload: Payload {
            codec: "nexus.native.projection.v1".into(),
            bytes_base64: b64(b"complete native projection"),
            messages: vec![member("text")],
        },
        targets: Vec::new(),
        media: Vec::new(),
    }
}
fn receipt(command: &Value, native: &str) -> ProjectionReceipt {
    ProjectionReceipt {
        operation_id: command["operationID"].as_str().unwrap().into(),
        fingerprint: command["fingerprint"].as_str().unwrap().into(),
        native_ids: vec![native.into()],
        disposition: ProjectionDisposition::Applied,
    }
}
fn cancel(command: &Value, pending: bool) -> Admit {
    Admit {
        operation_id: "cancel".into(),
        kind: Kind::Cancel,
        scope: scope(),
        draft: None,
        consumption_projection_base64: None,
        preparation_fingerprint: None,
        payload: Payload {
            codec: "nexus.native.projection.v1".into(),
            bytes_base64: String::new(),
            messages: Vec::new(),
        },
        targets: vec![Target {
            operation_id: Some(command["operationID"].as_str().unwrap().into()),
            client_id: Some(command["clientIDs"][0].as_str().unwrap().into()),
            native_id: if pending {
                String::new()
            } else {
                "-99:-3:1".into()
            },
        }],
        media: Vec::new(),
    }
}

#[test]
fn consumes_exact_older_generation_preserving_newer_and_a_b_a() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let a = save(&mut r, "editor", 1, "A");
    let b = save(&mut r, "editor", 2, "B");
    let newest_a = save(&mut r, "editor", 3, "A");
    let request = send("send-A", Some(a.clone()));
    let command = r.admit(&request).unwrap();
    assert_eq!(command["draft"]["revision"], a.revision);
    let current = r.draft_current(&scope()).unwrap();
    assert_eq!(current["head"]["revision"], newest_a.revision);
    assert_eq!(current["consumed"], false);
    assert_eq!(current["consumptionProjectionBase64"], Value::Null);
    let old = r
        .draft_save(&DraftSave {
            scope: scope(),
            editor_id: "editor".into(),
            generation: 2,
            draft_id: b.draft_id,
            expected_revision: 0,
            snapshot_base64: b64(b"B"),
        })
        .unwrap();
    assert_eq!(old["replayed"], true);
    assert_eq!(old["current"]["head"]["revision"], newest_a.revision);
    let replay = r.admit(&request).unwrap();
    assert_eq!(replay["replayed"], true);
    assert_eq!(replay["clientIDs"], command["clientIDs"]);
    let mut duplicate = request;
    duplicate.operation_id = "another-op".into();
    assert!(matches!(r.admit(&duplicate), Err(Error::AlreadyConsumed)));
    assert_eq!(
        r.pending().unwrap()["commands"].as_array().unwrap().len(),
        1
    );
    drop(r);
    let mut r = sandbox.open();
    assert_eq!(
        r.draft_current(&scope()).unwrap()["head"]["revision"],
        newest_a.revision
    );
}

#[test]
fn consumed_head_restores_exact_field_specific_projection_and_recreation_fences_old_saves() {
    for after in [
        r#"{"text":"","reply":null,"unknown":{"large":18446744073709551616}}"#,
        r#"{"text":"keep typed text","reply":null,"mediaDraft":null}"#,
        r#"{"text":"keep typed text","reply":null,"effect":null}"#,
    ] {
        let sandbox = Sandbox::new();
        let mut r = sandbox.open();
        let witness = save(&mut r, "first", 9, "all original fields");
        let mut request = send("send", Some(witness));
        request.consumption_projection_base64 = Some(b64(after.as_bytes()));
        r.admit(&request).unwrap();
        let current = r.draft_current(&scope()).unwrap();
        assert_eq!(current["snapshotBase64"], b64(b"all original fields"));
        assert_eq!(
            current["consumptionProjectionBase64"],
            b64(after.as_bytes())
        );
        assert_eq!(current["consumed"], true);
        let latest = save(&mut r, "second", 0, "new controller state");
        let obsolete = DraftSave {
            scope: scope(),
            editor_id: "first".into(),
            generation: 10,
            draft_id: "draft-first".into(),
            expected_revision: latest.revision,
            snapshot_base64: b64(b"late obsolete save"),
        };
        assert!(matches!(r.draft_save(&obsolete), Err(Error::StaleDraft)));
        drop(r);
        let mut r = sandbox.open();
        assert_eq!(
            r.draft_current(&scope()).unwrap()["head"]["revision"],
            latest.revision
        );
    }
}

#[test]
fn thread_scope_revision_and_altered_generation_cannot_consume_other_draft() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let witness = save(&mut r, "editor", 0, "A");
    let mut request = send("send", Some(witness));
    request.draft.as_mut().unwrap().generation = 1;
    assert!(matches!(r.admit(&request), Err(Error::StaleDraft)));
    assert_eq!(r.draft_current(&scope()).unwrap()["consumed"], false);
    request.draft.as_mut().unwrap().generation = 0;
    request.scope.thread_id = Some("other".into());
    assert!(matches!(r.admit(&request), Err(Error::InvalidInput)));
}

#[test]
fn rich_payload_and_stable_batch_identities_survive_restart_and_conflicting_replay() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let mut request = send("rich", None);
    let mut first = member("Привет 🐳\nworld");
    first.entities = vec![Entity {
        offset: 7,
        length: 2,
        kind: "customEmoji".into(),
        data: Some("9223372036854775807".into()),
    }];
    first.reply = Some(Reply {
        message_id: "2:0:9".into(),
        quote: Some(Quote {
            text: "quoted".into(),
            offset: Some(3),
            entities: vec![Entity {
                offset: 0,
                length: 6,
                kind: "bold".into(),
                data: None,
            }],
        }),
    });
    first.story_reply = Some(StoryReply {
        peer_id: "7".into(),
        id: 3,
    });
    first.options = SendOptions {
        silent: true,
        schedule_time: Some(1234),
        send_as_peer_id: Some("10".into()),
        effect_id: Some("18446744073709551615".into()),
        forward_hide_names: true,
        forward_hide_captions: true,
    };
    first.extensions = vec![NativeExtension {
        type_name: "UnknownFutureAttribute".into(),
        codec: "postbox.attribute.v1".into(),
        bytes_base64: b64(&[0, 255, 42, 0]),
    }];
    first.group_key = Some("album".into());
    let mut second = member("caption");
    second.kind = MemberKind::Forward;
    second.forward_source = Some("2:0:10".into());
    second.group_key = Some("album".into());
    request.payload.messages = vec![first, second];
    request.payload.bytes_base64 = b64(&[0, 255, 77, 4, 99]);
    let first = r.admit(&request).unwrap();
    assert_ne!(first["randomIDs"][0], first["randomIDs"][1]);
    assert_eq!(first["groupIDs"].as_object().unwrap().len(), 1);
    assert_eq!(
        serde_json::from_value::<Payload>(first["payload"].clone()).unwrap(),
        request.payload
    );
    drop(r);
    let mut r = sandbox.open();
    let recovered = r.pending().unwrap()["commands"][0].clone();
    assert_eq!(recovered["payload"], first["payload"]);
    assert_eq!(recovered["randomIDs"], first["randomIDs"]);
    assert_eq!(recovered["groupIDs"], first["groupIDs"]);
    let mut changed = request.clone();
    changed.payload.messages[0].options.silent = false;
    assert!(matches!(r.admit(&changed), Err(Error::Conflict)));
    assert_eq!(r.admit(&request).unwrap()["clientIDs"], first["clientIDs"]);
}

#[test]
fn projection_replay_after_restart_preserves_native_ids_and_conflicts_cannot_reallocate() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let command = r.admit(&send("send", None)).unwrap();
    let original = receipt(&command, "-99:-3:1");
    r.projected(&original).unwrap();
    assert_eq!(r.pending().unwrap()["commands"], json!([]));
    assert_eq!(r.dispatch_check("-99:-3:1").unwrap()["eligible"], true);
    drop(r);
    let mut r = sandbox.open();
    assert_eq!(r.projected(&original).unwrap()["replayed"], true);
    let mut altered = original.clone();
    altered.native_ids[0] = "-99:-3:2".into();
    assert!(matches!(r.projected(&altered), Err(Error::Conflict)));
    assert_eq!(
        r.command("send").unwrap()["receipt"]["nativeIDs"],
        json!(["-99:-3:1"])
    );
}

#[test]
fn cancel_before_projection_suppresses_original_and_late_receipt_cannot_revive() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let command = r.admit(&send("send", None)).unwrap();
    let cancel_request = cancel(&command, true);
    let cancellation = r.admit(&cancel_request).unwrap();
    assert_eq!(r.command("send").unwrap()["cancelled"], true);
    assert_eq!(
        r.pending().unwrap()["commands"].as_array().unwrap().len(),
        2
    );
    let suppressed = ProjectionReceipt {
        operation_id: "send".into(),
        fingerprint: command["fingerprint"].as_str().unwrap().into(),
        native_ids: Vec::new(),
        disposition: ProjectionDisposition::Cancelled,
    };
    r.projected(&suppressed).unwrap();
    let done = ProjectionReceipt {
        operation_id: "cancel".into(),
        fingerprint: cancellation["fingerprint"].as_str().unwrap().into(),
        native_ids: Vec::new(),
        disposition: ProjectionDisposition::Applied,
    };
    r.projected(&done).unwrap();
    assert!(matches!(
        r.projected(&receipt(&command, "-99:-3:1")),
        Err(Error::Conflict)
    ));
    drop(r);
    let mut r = sandbox.open();
    assert_eq!(
        r.command("send").unwrap()["receipt"]["disposition"],
        "cancelled"
    );
    assert_eq!(r.pending().unwrap()["commands"], json!([]));
}

#[test]
fn cancellation_is_durable_and_missing_mutable_flag_fails_reload() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let command = r.admit(&send("send", None)).unwrap();
    r.projected(&receipt(&command, "-99:-3:1")).unwrap();
    let cancellation = r.admit(&cancel(&command, false)).unwrap();
    assert_eq!(r.dispatch_check("-99:-3:1").unwrap()["eligible"], false);
    r.connection
        .execute("UPDATE members SET cancelled_by=NULL", [])
        .unwrap();
    assert_eq!(r.dispatch_check("-99:-3:1").unwrap()["eligible"], false);
    assert!(matches!(r.reload(), Err(Error::InvalidDatabase)));
    assert!(r.requires_reload());
    assert_eq!(cancellation["kind"], "cancel");
}

#[test]
fn cancellation_of_legacy_target_fences_native_reinsertion_without_fabricating_ownership() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let mut request = cancel(
        &json!({"operationID":"unused","clientIDs":["a".repeat(64)]}),
        false,
    );
    request.targets[0].operation_id = None;
    request.targets[0].client_id = None;
    r.admit(&request).unwrap();
    let check = r.dispatch_check("-99:-3:1").unwrap();
    assert_eq!(check["eligible"], false);
    assert_eq!(check["reason"], "cancelled");
    assert_eq!(check["clientID"], Value::Null);
}

#[test]
fn owned_media_survives_original_deletion_and_replay_never_reads_mutable_source() {
    let sandbox = Sandbox::new();
    let source = sandbox.0.join("source.bin");
    std::fs::write(&source, b"immutable resource bytes").unwrap();
    let mut r = sandbox.open();
    let mut request = send("media", None);
    request.media = vec![MediaSource {
        resource_id: "video".into(),
        source_path: source.to_str().unwrap().into(),
        size: 24,
    }];
    request.payload.messages[0].media_references = vec![MediaReference {
        id: "asset".into(),
        kind: "video".into(),
        resource_ids: vec!["video".into()],
        remote_resource_ids: vec!["thumbnail-on-server".into()],
    }];
    let command = r.admit(&request).unwrap();
    let owned = command["leases"][0]["ownedPath"].as_str().unwrap();
    assert_eq!(std::fs::read(owned).unwrap(), b"immutable resource bytes");
    std::fs::remove_file(source).unwrap();
    assert_eq!(r.admit(&request).unwrap()["leases"], command["leases"]);
    drop(r);
    let mut r = sandbox.open();
    assert_eq!(
        r.pending().unwrap()["commands"][0]["leases"],
        command["leases"]
    );
}

#[test]
fn missing_incomplete_or_unleased_media_never_consumes_draft() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let draft = save(&mut r, "editor", 0, "preserved");
    let mut request = send("media", Some(draft));
    request.media = vec![MediaSource {
        resource_id: "photo".into(),
        source_path: sandbox.0.join("missing").to_str().unwrap().into(),
        size: 100,
    }];
    assert!(matches!(r.admit(&request), Err(Error::MissingMedia)));
    assert_eq!(r.draft_current(&scope()).unwrap()["consumed"], false);
    request.media.clear();
    request.payload.messages[0].media_references = vec![MediaReference {
        id: "photo".into(),
        kind: "image".into(),
        resource_ids: vec!["missing-reference".into()],
        remote_resource_ids: Vec::new(),
    }];
    assert!(matches!(r.admit(&request), Err(Error::MissingMedia)));
    assert_eq!(r.pending().unwrap()["commands"], json!([]));
}

#[test]
fn sqlite_failure_rolls_back_consumption_and_command_together() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let draft = save(&mut r, "editor", 0, "preserved");
    r.connection.execute_batch("CREATE TRIGGER injection BEFORE INSERT ON commands BEGIN SELECT RAISE(ABORT,'synthetic full disk'); END;").unwrap();
    assert!(matches!(
        r.admit(&send("send", Some(draft))),
        Err(Error::Sqlite(_))
    ));
    assert!(r.requires_reload());
    r.connection
        .execute_batch("DROP TRIGGER injection;")
        .unwrap();
    r.reload().unwrap();
    assert_eq!(r.draft_current(&scope()).unwrap()["consumed"], false);
    assert_eq!(r.pending().unwrap()["commands"], json!([]));
}

#[test]
fn corrupt_owned_resource_fences_recovery_without_erasing_command() {
    let sandbox = Sandbox::new();
    let source = sandbox.0.join("source");
    std::fs::write(&source, b"bytes").unwrap();
    let mut r = sandbox.open();
    let mut request = send("send", None);
    request.media = vec![MediaSource {
        resource_id: "resource".into(),
        source_path: source.to_str().unwrap().into(),
        size: 5,
    }];
    let command = r.admit(&request).unwrap();
    std::fs::write(
        command["leases"][0]["ownedPath"].as_str().unwrap(),
        b"wrong",
    )
    .unwrap();
    drop(r);
    assert!(matches!(
        LiveCommandRepository::open(sandbox.path(), context(), "source".into(), "epoch".into()),
        Err(Error::MissingMedia)
    ));
    let c = Connection::open(sandbox.path()).unwrap();
    assert_eq!(
        c.query_row("SELECT count(*) FROM commands", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        1
    );
}

#[test]
fn pending_pages_allow_more_than_200_durable_intents_to_drain() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    for i in 0..205 {
        r.admit(&send(&format!("send-{i}"), None)).unwrap();
    }
    let first = r.pending().unwrap();
    assert_eq!(first["commands"].as_array().unwrap().len(), 200);
    assert_eq!(first["nextSequence"], 201);
    for (i, c) in first["commands"].as_array().unwrap().iter().enumerate() {
        r.projected(&receipt(c, &format!("-99:-3:{i}"))).unwrap();
    }
    assert_eq!(
        r.pending().unwrap()["commands"].as_array().unwrap().len(),
        5
    );
}

#[test]
fn expected_existing_rejects_missing_and_truncated_without_reinitialization() {
    let sandbox = Sandbox::new();
    assert!(matches!(
        LiveCommandRepository::open_checked(
            sandbox.path(),
            context(),
            "source".into(),
            "epoch".into(),
            true
        ),
        Err(Error::Conflict)
    ));
    assert!(!sandbox.path().exists());
    let r = sandbox.open();
    drop(r);
    std::fs::write(sandbox.path(), b"").unwrap();
    assert!(matches!(
        LiveCommandRepository::open_checked(
            sandbox.path(),
            context(),
            "source".into(),
            "epoch".into(),
            true
        ),
        Err(Error::Conflict)
    ));
    assert_eq!(std::fs::metadata(sandbox.path()).unwrap().len(), 0);
}

#[test]
fn wrong_owner_source_or_schema_cannot_replace_existing_commands() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    r.admit(&send("send", None)).unwrap();
    drop(r);
    let mut other = context();
    other.actor_id = "other".into();
    assert!(matches!(
        LiveCommandRepository::open(sandbox.path(), other, "source".into(), "epoch".into()),
        Err(Error::WrongOwner)
    ));
    assert!(matches!(
        LiveCommandRepository::open(sandbox.path(), context(), "wrong".into(), "epoch".into()),
        Err(Error::WrongSource)
    ));
    let c = Connection::open(sandbox.path()).unwrap();
    c.execute_batch("PRAGMA user_version=2").unwrap();
    drop(c);
    assert!(matches!(
        LiveCommandRepository::open(sandbox.path(), context(), "source".into(), "epoch".into()),
        Err(Error::Storage(super::super::Error::NewerSchema { .. }))
    ));
}

#[test]
fn strict_json_rejects_duplicate_unknown_and_noncanonical_base64() {
    let valid = send("send", None);
    let mut value = serde_json::to_value(&valid).unwrap();
    value["future"] = json!(true);
    assert!(parse::<Admit>(&serde_json::to_vec(&value).unwrap()).is_err());
    let mut value = serde_json::to_value(&valid).unwrap();
    value["payload"]["bytesBase64"] = json!("AB==");
    let invalid: Admit = parse(&serde_json::to_vec(&value).unwrap()).unwrap();
    assert!(matches!(validate_admit(&invalid), Err(Error::InvalidInput)));
    assert!(parse::<Admit>(br#"{"operationID":"a","operationID":"b"}"#).is_err());
}

#[test]
fn native_resource_identity_cannot_be_rebound_to_different_owned_bytes() {
    let sandbox = Sandbox::new();
    let source = sandbox.0.join("mutable-native-resource");
    std::fs::write(&source, b"original").unwrap();
    let mut r = sandbox.open();
    let mut first = send("first", None);
    first.media = vec![MediaSource {
        resource_id: "shared-native-id".into(),
        source_path: source.to_str().unwrap().into(),
        size: 8,
    }];
    r.admit(&first).unwrap();
    let witness = save(&mut r, "editor", 0, "preserve");
    let mut second = send("second", Some(witness));
    second.media = first.media.clone();
    std::fs::write(source, b"modified").unwrap();
    assert!(matches!(r.admit(&second), Err(Error::Conflict)));
    assert_eq!(r.draft_current(&scope()).unwrap()["consumed"], false);
    assert_eq!(
        r.pending().unwrap()["commands"].as_array().unwrap().len(),
        1
    );
    drop(r);
    let mut r = sandbox.open();
    assert_eq!(
        r.pending().unwrap()["commands"].as_array().unwrap().len(),
        1
    );
}

#[test]
fn prepared_source_survives_conversion_interruption_and_newer_editor_before_consumption() {
    let sandbox = Sandbox::new();
    let source = sandbox.0.join("recording.pcm");
    std::fs::write(&source, b"original recording").unwrap();
    let mut r = sandbox.open();
    let a = save(&mut r, "editor", 1, "recording draft");
    let prepared = Prepare {
        operation_id: "voice".into(),
        scope: scope(),
        draft: Some(a.clone()),
        consumption_projection_base64: Some(b64(b"text retained, recording cleared")),
        input_fingerprint: hash(b"raw initial input"),
        codec: "nexus.native.enqueue.prepare.v1".into(),
        payload_base64: b64(b"full native enqueue original recording and attributes"),
        media: vec![MediaSource {
            resource_id: "raw-recording".into(),
            source_path: source.to_str().unwrap().into(),
            size: 18,
        }],
    };
    let result = r.prepare(&prepared).unwrap();
    assert_eq!(r.draft_current(&scope()).unwrap()["consumed"], false);
    assert_eq!(r.pending().unwrap()["commands"], json!([]));
    let b = save(&mut r, "editor", 2, "new typing B");
    std::fs::remove_file(source).unwrap();
    drop(r);
    let mut r = sandbox.open();
    let recovery = r.preparations(None).unwrap();
    assert_eq!(
        recovery["preparations"][0]["payloadBase64"],
        prepared.payload_base64
    );
    assert_eq!(
        std::fs::read(result["leases"][0]["ownedPath"].as_str().unwrap()).unwrap(),
        b"original recording"
    );
    assert_eq!(
        r.prepare(&prepared).unwrap()["fingerprint"],
        result["fingerprint"]
    );
    let mut request = send("voice", Some(a));
    request.consumption_projection_base64 = prepared.consumption_projection_base64;
    assert!(matches!(r.admit(&request), Err(Error::Conflict)));
    request.preparation_fingerprint = Some(result["fingerprint"].as_str().unwrap().into());
    r.admit(&request).unwrap();
    assert_eq!(
        r.draft_current(&scope()).unwrap()["head"]["revision"],
        b.revision
    );
    assert_eq!(r.draft_current(&scope()).unwrap()["consumed"], false);
    assert_eq!(r.preparations(None).unwrap()["preparations"], json!([]));
    assert_eq!(r.preparation("voice").unwrap()["admitted"], true);
    drop(r);
    let mut r = sandbox.open();
    assert_eq!(
        r.command("voice").unwrap()["preparationFingerprint"],
        result["fingerprint"]
    );
    assert_eq!(r.preparation("voice").unwrap()["leases"], result["leases"]);
}

#[test]
fn preparation_replay_cannot_substitute_scope_snapshot_or_post_send_clear_policy() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let draft = save(&mut r, "editor", 0, "draft");
    let prepared = Prepare {
        operation_id: "send".into(),
        scope: scope(),
        draft: Some(draft.clone()),
        consumption_projection_base64: Some(b64(b"retain text")),
        input_fingerprint: hash(b"initial"),
        codec: "nexus.native.enqueue.prepare.v1".into(),
        payload_base64: b64(b"native source"),
        media: Vec::new(),
    };
    let receipt = r.prepare(&prepared).unwrap();
    let mut changed = prepared.clone();
    changed.payload_base64 = b64(b"different source");
    assert!(matches!(r.prepare(&changed), Err(Error::Conflict)));
    let mut request = send("send", Some(draft));
    request.preparation_fingerprint = Some(receipt["fingerprint"].as_str().unwrap().into());
    assert!(matches!(r.admit(&request), Err(Error::Conflict)));
    assert_eq!(r.draft_current(&scope()).unwrap()["consumed"], false);
    request.consumption_projection_base64 = prepared.consumption_projection_base64;
    r.admit(&request).unwrap();
    assert_eq!(
        r.draft_current(&scope()).unwrap()["consumptionProjectionBase64"],
        b64(b"retain text")
    );
}

#[test]
fn durable_acknowledgement_requires_extra_on_the_live_writer_and_external_mutation_fences() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    assert_eq!(
        r.connection
            .query_row("PRAGMA synchronous", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        3
    );
    r.connection
        .execute_batch("PRAGMA synchronous=FULL")
        .unwrap();
    assert!(matches!(
        r.admit(&send("send", None)),
        Err(Error::InvalidDatabase)
    ));
    r.connection
        .execute_batch("PRAGMA synchronous=EXTRA")
        .unwrap();
    r.reload().unwrap();
    let command = r.admit(&send("send", None)).unwrap();
    r.projected(&receipt(&command, "-99:-3:1")).unwrap();
    let external = Connection::open(sandbox.path()).unwrap();
    external
        .execute("UPDATE members SET native_id='-99:-3:2'", [])
        .unwrap();
    assert!(matches!(
        r.dispatch_check("-99:-3:2"),
        Err(Error::ReloadRequired)
    ));
    assert!(r.reload().is_err());
}

#[test]
fn source_editor_scope_and_resolved_destination_thread_are_separate_and_stable() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let original = save(&mut r, "old-controller", 1, "source thread draft");
    let latest = save(&mut r, "recreated-controller", 1, "new view draft");
    let mut request = send("redirect-to-topic", Some(original));
    request.payload.messages[0].destination_thread_id = Some(i64::MIN.to_string());
    let result = r.admit(&request).unwrap();
    assert_eq!(result["scope"]["threadID"], "100");
    assert_eq!(
        result["payload"]["messages"][0]["destinationThreadID"],
        i64::MIN.to_string()
    );
    assert_eq!(
        r.draft_current(&scope()).unwrap()["head"]["revision"],
        latest.revision
    );
    assert_eq!(r.draft_current(&scope()).unwrap()["consumed"], false);
    let mut different = send("different-peer", None);
    different.payload.messages[0].destination_peer_id = "-100".into();
    assert!(matches!(r.admit(&different), Err(Error::InvalidInput)));
    let mut noncanonical = send("noncanonical", None);
    noncanonical.payload.messages[0].destination_thread_id = Some("01".into());
    assert!(matches!(r.admit(&noncanonical), Err(Error::InvalidInput)));
    drop(r);
    let mut r = sandbox.open();
    assert_eq!(
        r.command("redirect-to-topic").unwrap()["payload"],
        result["payload"]
    );
}

#[test]
fn auxiliary_unchanged_composer_is_not_consumed_and_repeated_deliberate_sends_get_distinct_ids() {
    let sandbox = Sandbox::new();
    let mut r = sandbox.open();
    let witness = save(
        &mut r,
        "editor",
        0,
        "empty composer or retained unsent text",
    );
    let first = r.admit(&send("sticker-first", None)).unwrap();
    let second = r.admit(&send("sticker-second", None)).unwrap();
    assert_ne!(first["clientIDs"], second["clientIDs"]);
    assert_ne!(first["randomIDs"], second["randomIDs"]);
    assert_eq!(
        r.draft_current(&scope()).unwrap()["head"]["revision"],
        witness.revision
    );
    assert_eq!(r.draft_current(&scope()).unwrap()["consumed"], false);
    let replay = r.admit(&send("sticker-first", None)).unwrap();
    assert_eq!(replay["clientIDs"], first["clientIDs"]);
    let mut altered = send("sticker-first", None);
    altered.payload.bytes_base64 = b64(b"new visual plan accidentally rebuilt");
    assert!(matches!(r.admit(&altered), Err(Error::Conflict)));
    let invalid = Entity {
        offset: 1,
        length: 1,
        kind: "bold".into(),
        data: None,
    };
    assert!(validate_entities("🐳", &[invalid]).is_err());
}

#[test]
fn pending_text_identity_is_bound_to_projected_member_and_persisted_source_record() {
    use crate::storage::native_history::DispatchHistoryRecord;
    let sandbox = Sandbox::new();
    let mut repo = sandbox.open();
    let mut request = send("typed-delivery", None);
    request.scope.thread_id = None;
    request.payload.messages[0].destination_thread_id = None;
    let mut second = request.payload.messages[0].clone();
    second.text = "edited independently".into();
    request.payload.messages.push(second);
    let command = repo.admit(&request).unwrap();
    let first = "-99:-3:4";
    let mut projected = receipt(&command, first);
    projected.native_ids.push("-99:-3:5".into());
    repo.projected(&projected).unwrap();
    let nonce = |i: usize| {
        command["randomIDs"][i]
            .as_str()
            .unwrap()
            .parse::<i64>()
            .unwrap()
    };
    fn record(
        global: Option<i64>,
        attribute: Option<i64>,
        id: i32,
        media: bool,
    ) -> DispatchHistoryRecord {
        let mut key = (-99_i64).to_be_bytes().to_vec();
        key.extend((-3_i32).to_be_bytes());
        key.extend(356_i32.to_be_bytes());
        key.extend(id.to_be_bytes());
        let mut bytes = vec![0; 9];
        bytes.push(u8::from(global.is_some()));
        if let Some(nonce) = global {
            bytes.extend(nonce.to_le_bytes());
        }
        bytes.extend([0; 10]); // message flags, tags, forward and author flags
        let text = b"updated text";
        bytes.extend((text.len() as i32).to_le_bytes());
        bytes.extend(text);
        bytes.extend(i32::from(attribute.is_some()).to_le_bytes());
        if let Some(nonce) = attribute {
            let mut fields = vec![1, b'u', 1];
            fields.extend(nonce.to_le_bytes());
            let mut root = vec![1, b'_', 5];
            root.extend(0xc0eb89dc_u32.to_le_bytes());
            root.extend((fields.len() as i32).to_le_bytes());
            root.extend(fields);
            bytes.extend((root.len() as i32).to_le_bytes());
            bytes.extend(root);
        }
        bytes.extend(i32::from(media).to_le_bytes());
        if media {
            bytes.extend(1_i32.to_le_bytes());
            bytes.push(0xab);
        }
        bytes.extend(0_i32.to_le_bytes());
        DispatchHistoryRecord {
            key_base64: b64(&key),
            payload_base64: b64(&bytes),
        }
    }
    let correct = record(Some(nonce(0)), Some(nonce(0)), 4, false);
    let check = repo
        .dispatch_check_with_record(first, Some(&correct))
        .unwrap();
    assert_eq!(
        (check["eligible"].as_bool(), check["reason"].as_str()),
        (Some(true), Some("projected_text_identity"))
    );
    assert_eq!(check["clientID"], command["clientIDs"][0]);
    for row in [
        record(None, Some(nonce(0)), 4, false),
        record(Some(nonce(0)), None, 4, false),
        record(Some(nonce(0)), Some(nonce(1)), 4, false),
        record(Some(nonce(1)), Some(nonce(1)), 4, false),
        record(Some(-1), Some(-1), 4, false),
    ] {
        let check = repo.dispatch_check_with_record(first, Some(&row)).unwrap();
        assert_eq!(
            (check["eligible"].as_bool(), check["reason"].as_str()),
            (Some(false), Some("projection_identity_mismatch"))
        );
    }
    let other_key = record(Some(nonce(0)), Some(nonce(0)), 5, false);
    assert!(matches!(
        repo.dispatch_check_with_record(first, Some(&other_key)),
        Err(Error::InvalidInput)
    ));
    let oversized = DispatchHistoryRecord {
        payload_base64: b64(&vec![1; 65_537]),
        ..correct.clone()
    };
    assert!(matches!(
        repo.dispatch_check_with_record(first, Some(&oversized)),
        Err(Error::InvalidInput)
    ));
    let media = record(Some(nonce(1)), Some(nonce(1)), 4, true);
    for witness in [None, Some(&media)] {
        let check = repo.dispatch_check_with_record(first, witness).unwrap();
        assert_eq!(
            (check["eligible"].as_bool(), check["reason"].as_str()),
            (Some(true), Some("projected"))
        );
    }
    assert_eq!(
        repo.dispatch_check_with_record("1:0:9", Some(&correct))
            .unwrap()["reason"],
        "unowned"
    );
    drop(repo);
    let check = sandbox
        .open()
        .dispatch_check_with_record(first, Some(&correct))
        .unwrap();
    assert_eq!(check["reason"], "projected_text_identity");
}
