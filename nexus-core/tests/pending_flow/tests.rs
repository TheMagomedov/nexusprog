use super::*;
use serde_json::{Value, json};

const ALICE: &str = "7ffb69b0-5f36-4a13-b71f-3ab1247890ef";
fn flow() -> PendingFlowId {
    PendingFlowId::new([1; 16]).unwrap()
}
fn writer(sequence: u64) -> PendingWriter {
    PendingWriter {
        owner: [2; 32],
        generation: 7,
        write_sequence: sequence,
    }
}
fn deadline() -> PendingDeadline {
    PendingDeadline {
        boot_id: [3; 16],
        observed_ms: 100,
        deadline_ms: 200,
    }
}
fn clock(now: u64) -> Option<TrustedBootClock> {
    Some(TrustedBootClock {
        boot_id: [3; 16],
        now_ms: now,
    })
}
fn secret(value: &str) -> Secret {
    Secret::new(value.to_owned()).unwrap()
}
fn challenge() -> PendingContent {
    PendingContent::Challenge {
        email: "fixture@example.invalid".into(),
        mode: AuthMode::Register,
        expiry: Some(deadline()),
    }
}
fn enrollment(expiry: Option<PendingDeadline>) -> PendingContent {
    PendingContent::Enrollment {
        email: "fixture@example.invalid".into(),
        credential: secret("temporary-secret"),
        expected_id: None,
        expiry,
    }
}
fn tokens(attempted: bool) -> PendingContent {
    PendingContent::AcceptedTokens {
        email: "fixture@example.invalid".into(),
        mode: AuthMode::SignIn,
        tokens: TokenPair {
            access: secret("access-secret"),
            refresh: secret("refresh-secret"),
        },
        expected_id: None,
        refresh_attempted: attempted,
    }
}
fn initial(content: PendingContent) -> PendingWrite {
    PendingWrite::initial(flow(), writer(1), content, PendingLimits::open()).unwrap()
}
fn marker(kind: RequestKind, previous: PendingContent) -> PendingContent {
    PendingContent::MutationPending {
        request: RequestTicket {
            owner: [2; 32],
            generation: 7,
            sequence: 12,
            kind,
        },
        previous: PendingSafeContent::try_from(previous).unwrap(),
    }
}
fn roundtrip(write: &PendingWrite) -> PendingRecord {
    let bytes = write.record().encode_for_vault().unwrap();
    write.verify_committed(&bytes).unwrap();
    PendingRecord::decode_bound(&bytes, flow(), write.record().revision()).unwrap()
}

#[test]
fn all_safe_phases_roundtrip_without_an_otp_or_provisional_account() {
    let cases = [
        (
            PendingContent::FreshChallenge {
                email: "fixture@example.invalid".into(),
                mode: AuthMode::Register,
            },
            PendingResume::FreshChallenge,
        ),
        (challenge(), PendingResume::AwaitingCode),
        (enrollment(None), PendingResume::AwaitingProfile),
        (
            tokens(false),
            PendingResume::ReadIdentity {
                refresh_attempted: false,
            },
        ),
        (
            PendingContent::NeedsFreshCode {
                email: "fixture@example.invalid".into(),
                mode: AuthMode::SignIn,
                reason: PendingRecoveryReason::ExplicitFreshCode,
            },
            PendingResume::Reauthenticate(PendingRecoveryReason::ExplicitFreshCode),
        ),
        (PendingContent::Cancelled, PendingResume::Cancelled),
    ];
    for (content, expected) in cases {
        let write = initial(content);
        assert_eq!(write.expected_revision(), 0);
        let record = roundtrip(&write);
        assert_eq!(record.classify(clock(150)), expected);
        assert_eq!(record.flow_id().bytes(), [1; 16]);
        assert_eq!(record.writer(), writer(1));
        let raw = String::from_utf8(record.encode_for_vault().unwrap()).unwrap();
        assert!(
            !raw.contains("otp") && !raw.contains("pending-auth-") && !raw.contains("provisional")
        );
    }
}

#[test]
fn absent_identity_stays_absent_and_server_identity_is_preserved() {
    let write = initial(tokens(false));
    let bytes = write.record().encode_for_vault().unwrap();
    let wire: Value = serde_json::from_slice(&bytes).unwrap();
    assert!(wire["content"]["expected_id"].is_null());
    let mut content = tokens(false);
    if let PendingContent::AcceptedTokens { expected_id, .. } = &mut content {
        *expected_id = Some(AccountId::parse(ALICE).unwrap());
    }
    let bound = roundtrip(&initial(content));
    let wire: Value = serde_json::from_slice(&bound.encode_for_vault().unwrap()).unwrap();
    assert_eq!(wire["content"]["expected_id"], ALICE);
    assert!(!wire.as_object().unwrap().contains_key("account_id"));
}

#[test]
fn restored_mutation_markers_never_authorize_replay_but_retain_credentials() {
    let cases = [
        (
            RequestKind::SendCode,
            PendingContent::FreshChallenge {
                email: "fixture@example.invalid".into(),
                mode: AuthMode::Register,
            },
            PendingRecoveryReason::UnknownSendCode,
        ),
        (
            RequestKind::VerifyCode,
            challenge(),
            PendingRecoveryReason::UnknownVerification,
        ),
        (
            RequestKind::SetProfile,
            enrollment(None),
            PendingRecoveryReason::UnknownProfile,
        ),
        (
            RequestKind::Refresh,
            tokens(true),
            PendingRecoveryReason::UnknownRefresh,
        ),
    ];
    for (kind, previous, reason) in cases {
        let write = initial(marker(kind, previous));
        let record = roundtrip(&write);
        assert_eq!(record.classify(None), PendingResume::Reauthenticate(reason));
        assert_eq!(
            record.classify(clock(150)),
            PendingResume::Reauthenticate(reason)
        );
        let bytes = record.encode_for_vault().unwrap();
        if kind == RequestKind::SetProfile {
            assert!(bytes.windows(16).any(|v| v == b"temporary-secret"));
        }
        if kind == RequestKind::Refresh {
            let raw = String::from_utf8(bytes).unwrap();
            assert!(raw.contains("access-secret") && raw.contains("refresh-secret"));
        }
        assert!(!format!("{write:?} {record:?}").contains("secret"));
    }
}

#[test]
fn wrong_mutation_state_or_request_owner_cannot_form_a_record() {
    for content in [
        marker(RequestKind::Refresh, tokens(false)),
        marker(RequestKind::VerifyCode, enrollment(None)),
        marker(RequestKind::CurrentUser, tokens(false)),
        marker(RequestKind::SetProfile, challenge()),
    ] {
        assert_eq!(
            PendingWrite::initial(flow(), writer(1), content, PendingLimits::open()).unwrap_err(),
            PendingError::InvalidInput
        );
    }
    for field in 0..3 {
        let mut content = marker(RequestKind::VerifyCode, challenge());
        if let PendingContent::MutationPending { request, .. } = &mut content {
            match field {
                0 => request.owner = [9; 32],
                1 => request.generation = 6,
                _ => request.sequence = 0,
            }
        }
        assert!(PendingWrite::initial(flow(), writer(1), content, PendingLimits::open()).is_err());
    }
}

#[test]
fn marker_previous_is_structurally_shallow_and_nested_wire_is_rejected() {
    // Exhaustive safe-state coverage deliberately has no wildcard. A future
    // recursive marker addition to this public type must break this proof.
    fn shallow(value: PendingSafeContent) {
        match value {
            PendingSafeContent::FreshChallenge { .. }
            | PendingSafeContent::Challenge { .. }
            | PendingSafeContent::Enrollment { .. }
            | PendingSafeContent::AcceptedTokens { .. } => {}
        }
    }
    shallow(PendingSafeContent::try_from(challenge()).unwrap());
    for _ in 0..100_000 {
        assert!(matches!(
            PendingSafeContent::try_from(marker(RequestKind::VerifyCode, challenge())),
            Err(PendingError::InvalidInput)
        ));
    }
    let write = initial(marker(RequestKind::VerifyCode, challenge()));
    let mut wire: Value =
        serde_json::from_slice(&write.record().encode_for_vault().unwrap()).unwrap();
    let previous = wire["content"]["previous"].clone();
    wire["content"]["previous"] = json!({"phase":"mutation_pending", "request":wire["content"]["request"], "previous":previous});
    assert_eq!(
        PendingRecord::decode_bound(&serde_json::to_vec(&wire).unwrap(), flow(), 1).unwrap_err(),
        PendingError::Corrupt
    );
    // Malicious bytes remain bounded and are not represented by recursive Rust
    // public/wire values. No nested serde_json::Value or recursive Drop is built.
    wire["content"]["previous"] = json!("DEPTH_SENTINEL");
    let raw = serde_json::to_string(&wire).unwrap();
    let deep = raw.replace(
        "\"DEPTH_SENTINEL\"",
        &format!("{}0{}", "[".repeat(4096), "]".repeat(4096)),
    );
    assert!(deep.len() < MAX_PENDING_BYTES);
    assert_eq!(
        PendingRecord::decode_bound(deep.as_bytes(), flow(), 1).unwrap_err(),
        PendingError::Corrupt
    );
}

#[test]
fn deadline_requires_external_same_boot_evidence_and_never_uses_wall_clock() {
    let record = roundtrip(&initial(challenge()));
    assert_eq!(record.classify(clock(150)), PendingResume::AwaitingCode);
    assert_eq!(
        deadline().classify(clock(150)),
        DeadlineStatus::Remaining(50)
    );
    assert_eq!(
        record.classify(clock(200)),
        PendingResume::Reauthenticate(PendingRecoveryReason::ExpiredChallenge)
    );
    assert_eq!(
        record.classify(None),
        PendingResume::Reauthenticate(PendingRecoveryReason::UnprovenExpiry)
    );
    assert_eq!(
        record.classify(clock(99)),
        PendingResume::Reauthenticate(PendingRecoveryReason::UnprovenExpiry)
    );
    let reboot = Some(TrustedBootClock {
        boot_id: [4; 16],
        now_ms: 150,
    });
    assert_eq!(
        record.classify(reboot),
        PendingResume::Reauthenticate(PendingRecoveryReason::UnprovenExpiry)
    );
    let no_server_ttl = PendingContent::Challenge {
        email: "fixture@example.invalid".into(),
        mode: AuthMode::SignIn,
        expiry: None,
    };
    assert_eq!(
        roundtrip(&initial(no_server_ttl)).classify(None),
        PendingResume::AwaitingCode
    );
}

#[test]
fn expired_enrollment_and_unknown_clock_preserve_secure_record() {
    let record = roundtrip(&initial(enrollment(Some(deadline()))));
    let before = record.encode_for_vault().unwrap();
    assert_eq!(
        record.classify(clock(200)),
        PendingResume::Reauthenticate(PendingRecoveryReason::ExpiredEnrollment)
    );
    assert_eq!(
        record.classify(None),
        PendingResume::Reauthenticate(PendingRecoveryReason::UnprovenExpiry)
    );
    assert_eq!(record.encode_for_vault().unwrap(), before);
    assert!(
        String::from_utf8(before)
            .unwrap()
            .contains("temporary-secret")
    );
}

#[test]
fn all_cooldowns_survive_restart_and_unproven_time_remains_a_hold() {
    let gate = PendingRetryGate::Deadline {
        evidence: deadline(),
    };
    let limits = PendingLimits {
        send_code: gate,
        verify_code: PendingRetryGate::Hold,
        set_profile: gate,
        current_user: gate,
        refresh: PendingRetryGate::Hold,
    };
    let record =
        roundtrip(&PendingWrite::initial(flow(), writer(1), tokens(false), limits).unwrap());
    assert_eq!(record.limits(), limits);
    for gate in [limits.send_code, limits.set_profile, limits.current_user] {
        assert_eq!(gate.classify(clock(150)), RetryStatus::Wait(50));
        assert_eq!(gate.classify(clock(200)), RetryStatus::Open);
        assert_eq!(gate.classify(None), RetryStatus::Hold);
    }
    assert_eq!(limits.refresh.classify(clock(u64::MAX)), RetryStatus::Hold);
    assert_eq!(limits.verify_code.classify(None), RetryStatus::Hold);
    assert_eq!(PendingRetryGate::Open.classify(None), RetryStatus::Open);
    assert_eq!(
        record.classify(None),
        PendingResume::ReadIdentity {
            refresh_attempted: false
        }
    );
}

#[test]
fn exact_receipt_distinguishes_same_flow_parallel_writes() {
    let first = initial(tokens(false));
    let mut other_writer = writer(1);
    other_writer.owner = [8; 32];
    let second =
        PendingWrite::initial(flow(), other_writer, tokens(false), PendingLimits::open()).unwrap();
    assert_ne!(first.record().write_id(), second.record().write_id());
    assert_ne!(
        first.record().encode_for_vault().unwrap(),
        second.record().encode_for_vault().unwrap()
    );
    assert_eq!(
        first.verify_committed(&second.record().encode_for_vault().unwrap()),
        Err(PendingError::BindingMismatch)
    );
    first
        .verify_committed(&first.record().encode_for_vault().unwrap())
        .unwrap();
}

#[test]
fn revisions_and_owner_handoff_are_monotonic_and_overflow_is_not_success() {
    let first = initial(challenge());
    let second = first
        .record()
        .successor(writer(2), enrollment(None), PendingLimits::open())
        .unwrap();
    assert_eq!(second.expected_revision(), 1);
    assert_eq!(second.record().revision(), 2);
    assert!(
        first
            .record()
            .successor(writer(1), challenge(), PendingLimits::open())
            .is_err()
    );
    let mut other = writer(1);
    other.owner = [7; 32];
    assert!(
        second
            .record()
            .successor(other, tokens(false), PendingLimits::open())
            .is_err()
    );
    other.generation = 8;
    let third = second
        .record()
        .successor(other, tokens(false), PendingLimits::open())
        .unwrap();
    assert_eq!(third.record().revision(), 3);
    let mut exhausted = third.record().clone();
    exhausted.wire.revision = u64::MAX;
    other.write_sequence += 1;
    assert_eq!(
        exhausted
            .successor(other, tokens(false), PendingLimits::open())
            .unwrap_err(),
        PendingError::ExhaustedRevision
    );
}

#[test]
fn cancelled_tombstone_contains_no_credentials_and_cannot_reopen_the_flow() {
    let first = initial(enrollment(None));
    let tombstone = first
        .record()
        .successor(writer(2), PendingContent::Cancelled, PendingLimits::open())
        .unwrap();
    let record = roundtrip(&tombstone);
    let bytes = String::from_utf8(record.encode_for_vault().unwrap()).unwrap();
    for forbidden in [
        "temporary-secret",
        "access_token",
        "refresh_token",
        "email",
        "expected_id",
    ] {
        assert!(!bytes.contains(forbidden));
    }
    assert_eq!(record.classify(None), PendingResume::Cancelled);
    assert!(
        record
            .successor(writer(3), challenge(), PendingLimits::open())
            .is_err()
    );
    assert!(
        tombstone
            .verify_committed(&first.record().encode_for_vault().unwrap())
            .is_err()
    );
}

#[test]
fn unavailable_missing_and_corrupt_stores_are_never_collapsed() {
    assert!(matches!(
        PendingLoad::inspect(PendingVaultRead::Missing, flow(), 0),
        PendingLoad::Missing
    ));
    assert!(matches!(
        PendingLoad::inspect(PendingVaultRead::Unavailable, flow(), 1),
        PendingLoad::Unavailable
    ));
    for bytes in [b"".as_slice(), b"null", b"{}", b"not-json"] {
        assert!(matches!(
            PendingLoad::inspect(PendingVaultRead::Bytes(bytes), flow(), 1),
            PendingLoad::Corrupt(_)
        ));
    }
    let bytes = initial(tokens(false)).record().encode_for_vault().unwrap();
    match PendingLoad::inspect(PendingVaultRead::Bytes(&bytes), flow(), 1) {
        PendingLoad::Loaded(record) => assert_eq!(
            record.classify(None),
            PendingResume::ReadIdentity {
                refresh_attempted: false
            }
        ),
        _ => panic!("expected exact secure record"),
    }
    if let PendingLoad::Corrupt(error) =
        PendingLoad::inspect(PendingVaultRead::Bytes(b"{}"), flow(), 1)
    {
        assert_eq!(error, PendingError::Corrupt);
    } else {
        panic!()
    }
}

#[test]
fn malformed_unknown_duplicate_cross_scope_and_tampered_bytes_fail_closed() {
    let write = initial(tokens(false));
    let bytes = write.record().encode_for_vault().unwrap();
    assert_eq!(
        PendingRecord::decode_bound(&bytes, PendingFlowId::new([4; 16]).unwrap(), 1).unwrap_err(),
        PendingError::BindingMismatch
    );
    assert_eq!(
        PendingRecord::decode_bound(&bytes, flow(), 2).unwrap_err(),
        PendingError::RevisionMismatch
    );
    let base: Value = serde_json::from_slice(&bytes).unwrap();
    for (key, value) in [
        ("version", json!(2)),
        ("server", json!("https://other.invalid")),
        ("namespace", json!("account-namespace")),
        ("contract", json!("other-contract")),
        ("extra", json!("unknown")),
        ("revision", json!(0)),
        ("write_id", json!("0".repeat(64))),
    ] {
        let mut changed = base.clone();
        changed[key] = value;
        assert!(
            PendingRecord::decode_bound(&serde_json::to_vec(&changed).unwrap(), flow(), 1).is_err()
        );
    }
    for (key, value) in [
        ("otp", json!("001234")),
        ("expected_id", json!("pending-auth-fake")),
        ("access_token", json!("changed")),
        ("refresh_token", Value::Null),
    ] {
        let mut changed = base.clone();
        changed["content"][key] = value;
        assert!(
            PendingRecord::decode_bound(&serde_json::to_vec(&changed).unwrap(), flow(), 1).is_err()
        );
    }
    let text = String::from_utf8(bytes.clone()).unwrap();
    for changed in [
        text.replace("\"version\":1", "\"version\":1,\"version\":1"),
        text.replace("\"version\":1", "\"version\":1,\"ver\\u0073ion\":1"),
        format!("{text} "),
        text[..text.len() - 1].into(),
    ] {
        assert!(PendingRecord::decode_bound(changed.as_bytes(), flow(), 1).is_err());
    }
    assert_eq!(
        PendingRecord::decode_bound(&vec![b' '; MAX_PENDING_BYTES + 1], flow(), 1).unwrap_err(),
        PendingError::TooLarge
    );
}

#[test]
fn invalid_inputs_and_secret_diagnostics_do_not_escape() {
    assert!(PendingFlowId::new([0; 16]).is_err());
    for email in ["@", "a@@b", "a b@c", "a@", "@b", "a\n@b"] {
        assert!(
            PendingWrite::initial(
                flow(),
                writer(1),
                PendingContent::FreshChallenge {
                    email: email.to_owned(),
                    mode: AuthMode::SignIn,
                },
                PendingLimits::open()
            )
            .is_err()
        );
    }
    for mut bad in [writer(0), writer(1)] {
        if bad.write_sequence == 1 {
            bad.owner = [0; 32];
        }
        assert!(PendingWrite::initial(flow(), bad, challenge(), PendingLimits::open()).is_err());
    }
    let mut bad_deadline = deadline();
    bad_deadline.deadline_ms = 99;
    assert!(
        PendingWrite::initial(
            flow(),
            writer(1),
            enrollment(Some(bad_deadline)),
            PendingLimits::open()
        )
        .is_err()
    );
    let content = enrollment(None);
    let write = initial(content.clone());
    let bytes = write.record().encode_for_vault().unwrap();
    let diagnostics = format!(
        "{content:?} {write:?} {:?} {:?} {:?}",
        write.record(),
        PendingVaultRead::Bytes(&bytes),
        PendingLoad::Loaded(Box::new(write.record().clone()))
    );
    for secret in [
        "fixture@example.invalid",
        "temporary-secret",
        "temp_token",
        ALICE,
    ] {
        assert!(!diagnostics.contains(secret));
    }
}
