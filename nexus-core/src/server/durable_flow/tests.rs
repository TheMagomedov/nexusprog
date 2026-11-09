use super::*;
use crate::server::auth::{HttpMethod, RetryAfter};
use crate::server::pending_flow::{PendingDeadline, PendingRetryGate, RetryStatus};
use serde_json::json;

const ACCOUNT: &str = "7ffb69b0-5f36-4a13-b71f-3ab1247890ef";
fn clock(now_ms: u64) -> TrustedBootClock {
    TrustedBootClock {
        boot_id: [9; 16],
        now_ms,
    }
}
fn fresh() -> DurableAuthFlow {
    DurableAuthFlow::new(PendingFlowId::new([1; 16]).unwrap(), [2; 16], 7, clock(0)).unwrap()
}
fn meta(status: u16) -> ResponseMetadata {
    ResponseMetadata::without_retry_after(status).unwrap()
}
fn write(effect: DurableFlowEffect) -> PendingWrite {
    if let DurableFlowEffect::PersistPending(value) = effect {
        value
    } else {
        panic!("expected pending persistence")
    }
}
fn request(effect: DurableFlowEffect) -> AuthRequest {
    if let DurableFlowEffect::Request(value) = effect {
        value
    } else {
        panic!("expected released HTTP request")
    }
}
fn ack(flow: &mut DurableAuthFlow, write: &PendingWrite) -> DurableFlowEffect {
    flow.pending_readback_committed(
        write.record().writer(),
        write.record().write_id(),
        &write.record().encode_for_vault().unwrap(),
    )
    .unwrap()
}
fn ready_code() -> DurableAuthFlow {
    let mut flow = fresh();
    let w = write(
        flow.send_code("fixture@example.invalid", AuthMode::SignIn, 1)
            .unwrap(),
    );
    let r = request(ack(&mut flow, &w));
    let w = write(
        flow.receive(r.ticket, meta(200), br#"{"ttl":300}"#, 2)
            .unwrap(),
    );
    assert!(matches!(
        ack(&mut flow, &w),
        DurableFlowEffect::AwaitingCode {
            expires_at_ms: Some(300_002)
        }
    ));
    flow
}
fn verifying(flow: &mut DurableAuthFlow) -> AuthRequest {
    let w = write(
        flow.verify_code("001234", Some("Synthetic device"), Some("ios"), 3)
            .unwrap(),
    );
    request(ack(flow, &w))
}
fn tokens() -> Vec<u8> {
    serde_json::to_vec(&json!({"is_new":false, "access_token":"accepted-access", "refresh_token":"accepted-refresh"})).unwrap()
}
fn ready_read() -> (DurableAuthFlow, AuthRequest) {
    let mut flow = ready_code();
    let r = verifying(&mut flow);
    let w = write(flow.receive(r.ticket, meta(200), &tokens(), 4).unwrap());
    let read = request(ack(&mut flow, &w));
    (flow, read)
}

#[test]
fn write_ahead_has_no_otp_and_one_receipt_releases_exactly_one_request() {
    let mut flow = ready_code();
    let w = write(flow.verify_code("001234", None, None, 3).unwrap());
    let bytes = w.record().encode_for_vault().unwrap();
    assert!(!String::from_utf8(bytes.clone()).unwrap().contains("001234"));
    assert_eq!(flow.stage(), DurableFlowStage::AwaitingPendingWrite);
    assert_eq!(
        flow.verify_code("999999", None, None, 4).unwrap_err(),
        DurableFlowError::Busy
    );
    let r = request(ack(&mut flow, &w));
    assert_eq!(
        serde_json::from_slice::<serde_json::Value>(r.body()).unwrap()["code"],
        "001234"
    );
    assert_eq!(
        flow.pending_readback_committed(w.record().writer(), w.record().write_id(), &bytes)
            .unwrap_err(),
        DurableFlowError::AlreadyConsumed
    );
    assert!(flow.pending_write().is_none());
    assert_eq!(flow.stage(), DurableFlowStage::RequestInFlight);
}

#[test]
fn both_write_failures_retain_exact_effect_and_unknown_cannot_be_downgraded() {
    let mut flow = fresh();
    let w = write(
        flow.send_code("fixture@example.invalid", AuthMode::SignIn, 1)
            .unwrap(),
    );
    for failure in [
        WriteFailure::DefinitelyNotWritten,
        WriteFailure::OutcomeUnknown,
        WriteFailure::DefinitelyNotWritten,
    ] {
        flow.pending_write_failed(w.record().writer(), w.record().write_id(), failure)
            .unwrap();
        assert_eq!(write(flow.retry_pending_write().unwrap()), w);
        assert_eq!(flow.stage(), DurableFlowStage::AwaitingPendingWrite);
    }
    assert_eq!(
        flow.pending_write_failure(),
        Some(WriteFailure::OutcomeUnknown)
    );
    assert_eq!(request(ack(&mut flow, &w)).path, "/send-code");
}

#[test]
fn wrong_receipts_or_other_instances_never_consume_the_owned_write() {
    let mut a = fresh();
    let mut b = DurableAuthFlow::new(a.flow_id, [3; 16], 7, clock(0)).unwrap();
    let aw = write(
        a.send_code("fixture@example.invalid", AuthMode::SignIn, 1)
            .unwrap(),
    );
    let bw = write(
        b.send_code("fixture@example.invalid", AuthMode::SignIn, 1)
            .unwrap(),
    );
    assert_ne!(aw.record().write_id(), bw.record().write_id());
    let bbytes = bw.record().encode_for_vault().unwrap();
    assert_eq!(
        a.pending_readback_committed(bw.record().writer(), bw.record().write_id(), &bbytes)
            .unwrap_err(),
        DurableFlowError::StaleReceipt
    );
    assert!(
        a.pending_readback_committed(aw.record().writer(), aw.record().write_id(), &bbytes)
            .is_err()
    );
    assert!(
        a.pending_readback_committed(aw.record().writer(), aw.record().write_id(), b"{}")
            .is_err()
    );
    assert_eq!(a.pending_write(), Some(&aw));
    assert_eq!(request(ack(&mut a, &aw)).path, "/send-code");
}

#[test]
fn lost_receipt_response_restart_sees_mutation_marker_not_permission_to_replay() {
    let mut flow = ready_code();
    let w = write(flow.verify_code("001234", None, None, 3).unwrap());
    // Model crash both before ACK and after ACK result was lost. Vault bytes are
    // identical in those two windows and neither proves whether HTTP was sent.
    for delivered in [false, true] {
        if delivered {
            let _lost = ack(&mut flow, &w);
        }
        let (mut restored, effect) =
            DurableAuthFlow::restore(w.record().clone(), [5; 16], 8, clock(4)).unwrap();
        assert!(matches!(
            effect,
            DurableFlowEffect::RecoveryOnly(PendingRecoveryReason::UnknownVerification)
        ));
        assert_eq!(restored.stage(), DurableFlowStage::RecoveryOnly);
        assert!(restored.pending_write().is_none());
        assert_eq!(
            restored.verify_code("001234", None, None, 4).unwrap_err(),
            DurableFlowError::RecoveryOnly
        );
        assert_eq!(
            restored
                .send_code("fixture@example.invalid", AuthMode::SignIn, 4)
                .unwrap_err(),
            DurableFlowError::RecoveryOnly
        );
    }
}

#[test]
fn accepted_challenge_and_profile_are_hidden_until_their_checkpoint_commits() {
    let mut flow = fresh();
    let w = write(
        flow.send_code("fixture@example.invalid", AuthMode::Register, 1)
            .unwrap(),
    );
    let sent = request(ack(&mut flow, &w));
    let challenge = write(
        flow.receive(sent.ticket, meta(200), br#"{"ttl":300}"#, 2)
            .unwrap(),
    );
    assert_eq!(
        flow.verify_code("001234", None, None, 3).unwrap_err(),
        DurableFlowError::Busy
    );
    ack(&mut flow, &challenge);
    let verify = verifying(&mut flow);
    let enrollment = write(
        flow.receive(
            verify.ticket,
            meta(200),
            br#"{"is_new":true,"temp_token":"accepted-temp"}"#,
            4,
        )
        .unwrap(),
    );
    assert_eq!(
        flow.complete_profile("valid_name", "Name", None, None, None, 5)
            .unwrap_err(),
        DurableFlowError::Busy
    );
    assert!(
        String::from_utf8(enrollment.record().encode_for_vault().unwrap())
            .unwrap()
            .contains("accepted-temp")
    );
    assert!(matches!(
        ack(&mut flow, &enrollment),
        DurableFlowEffect::AwaitingProfile
    ));
    let w = write(
        flow.complete_profile("valid_name", "Name", None, None, None, 5)
            .unwrap(),
    );
    let submit = request(ack(&mut flow, &w));
    assert!(submit.bearer().is_none());
    assert_eq!(
        serde_json::from_slice::<serde_json::Value>(submit.body()).unwrap()["temp_token"],
        "accepted-temp"
    );
}

#[test]
fn accepted_tokens_are_saved_before_get_and_restore_requires_new_owner_claim() {
    let mut flow = ready_code();
    let r = verifying(&mut flow);
    let accepted = write(flow.receive(r.ticket, meta(200), &tokens(), 4).unwrap());
    assert_eq!(
        accepted.record().classify(Some(clock(4))),
        PendingResume::ReadIdentity {
            refresh_attempted: false
        }
    );
    let PendingContent::AcceptedTokens { expected_id, .. } = accepted.record().content().unwrap()
    else {
        panic!()
    };
    assert_eq!(expected_id, None);
    let (mut restored, effect) =
        DurableAuthFlow::restore(accepted.record().clone(), [6; 16], 8, clock(5)).unwrap();
    let claim = write(effect);
    assert_eq!(claim.expected_revision(), accepted.record().revision());
    assert_ne!(
        claim.record().writer().owner,
        accepted.record().writer().owner
    );
    assert_eq!(
        restored.retry_current_user(5).unwrap_err(),
        DurableFlowError::Busy
    );
    assert!(matches!(
        ack(&mut restored, &claim),
        DurableFlowEffect::Restored(PendingResume::ReadIdentity { .. })
    ));
    let read_checkpoint = write(restored.retry_current_user(6).unwrap());
    let read = request(ack(&mut restored, &read_checkpoint));
    assert_eq!(read.method, HttpMethod::Get);
    assert_eq!(read.bearer().unwrap().expose(), "accepted-access");
    assert_eq!(
        flow.receive(read.ticket, meta(200), b"{}", u64::MAX)
            .unwrap_err(),
        DurableFlowError::Auth(AuthError::StaleResponse)
    );
}

#[test]
fn safe_read_loss_preserves_tokens_and_explicit_retry_get_has_new_ticket() {
    let (mut flow, read) = ready_read();
    let w = write(flow.transport_unknown(read.ticket, 5).unwrap());
    assert!(matches!(
        ack(&mut flow, &w),
        DurableFlowEffect::ReadRetryAvailable
    ));
    let w = write(flow.retry_current_user(6).unwrap());
    let again = request(ack(&mut flow, &w));
    assert_ne!(read.ticket, again.ticket);
    assert_eq!(again.bearer().unwrap().expose(), "accepted-access");
}

#[test]
fn bounded_login_refresh_requires_its_own_marker_and_rotated_token_checkpoint() {
    let (mut flow, read) = ready_read();
    let w = write(flow.receive(read.ticket, meta(401), b"{}", 5).unwrap());
    assert_eq!(
        w.record().classify(Some(clock(5))),
        PendingResume::Reauthenticate(PendingRecoveryReason::UnknownRefresh)
    );
    let refresh = request(ack(&mut flow, &w));
    assert_eq!(refresh.ticket.kind, RequestKind::Refresh);
    let w = write(
        flow.receive(
            refresh.ticket,
            meta(200),
            br#"{"access_token":"new-access","refresh_token":"new-refresh"}"#,
            6,
        )
        .unwrap(),
    );
    let read = request(ack(&mut flow, &w));
    assert_eq!(read.bearer().unwrap().expose(), "new-access");
    let w = write(flow.receive(read.ticket, meta(401), b"{}", 7).unwrap());
    assert!(matches!(
        ack(&mut flow, &w),
        DurableFlowEffect::Failure(AuthError::HttpRejected(401))
    ));
    assert_eq!(flow.stage(), DurableFlowStage::RecoveryOnly);
}

#[test]
fn mutating_429_persists_both_gates_and_retains_marker_secure_payload() {
    let (mut flow, read) = ready_read();
    let w = write(flow.receive(read.ticket, meta(401), b"{}", 5).unwrap());
    let refresh = request(ack(&mut flow, &w));
    let rate = ResponseMetadata {
        status: 429,
        retry_after: RetryAfter::DelayMillis(60_000),
    };
    let w = write(flow.receive(refresh.ticket, rate, b"{}", 6).unwrap());
    assert_eq!(flow.stage(), DurableFlowStage::AwaitingPendingWrite);
    assert_eq!(
        w.record().limits().refresh.classify(Some(clock(6))),
        RetryStatus::Wait(60_000)
    );
    assert_eq!(
        w.record().limits().send_code.classify(Some(clock(6))),
        RetryStatus::Wait(60_000)
    );
    assert!(
        String::from_utf8(w.record().encode_for_vault().unwrap())
            .unwrap()
            .contains("accepted-refresh")
    );
    assert!(matches!(
        ack(&mut flow, &w),
        DurableFlowEffect::Failure(AuthError::RateLimited { .. })
    ));
    assert_eq!(flow.stage(), DurableFlowStage::RecoveryOnly);
    let (restored, effect) =
        DurableAuthFlow::restore(w.record().clone(), [6; 16], 8, clock(60_007)).unwrap();
    assert!(matches!(effect, DurableFlowEffect::RecoveryOnly(_)));
    assert!(restored.pending_write().is_none());
}

#[test]
fn accepted_tokens_with_existing_read_cooldown_remain_durable_and_retry_later() {
    let code = ready_code();
    let record = code.committed.as_ref().unwrap();
    let mut limits = record.limits();
    limits.current_user = PendingRetryGate::Deadline {
        evidence: PendingDeadline {
            boot_id: [9; 16],
            observed_ms: 2,
            deadline_ms: 70_000,
        },
    };
    let w = record
        .successor(
            PendingWriter {
                write_sequence: 50,
                ..record.writer()
            },
            record.content().unwrap(),
            limits,
        )
        .unwrap();
    let (mut flow, effect) =
        DurableAuthFlow::restore(w.record().clone(), [6; 16], 8, clock(3)).unwrap();
    ack(&mut flow, &write(effect));
    let r = verifying(&mut flow);
    let accepted = write(flow.receive(r.ticket, meta(200), &tokens(), 4).unwrap());
    assert!(matches!(
        accepted.record().content().unwrap(),
        PendingContent::AcceptedTokens {
            expected_id: None,
            ..
        }
    ));
    assert!(matches!(
        ack(&mut flow, &accepted),
        DurableFlowEffect::Failure(AuthError::RateLimited {
            retry_at_ms: Some(70_000)
        })
    ));
    assert_eq!(
        flow.retry_current_user(5).unwrap_err(),
        DurableFlowError::Auth(AuthError::RateLimited {
            retry_at_ms: Some(70_000)
        })
    );
    let w = write(flow.retry_current_user(70_000).unwrap());
    assert_eq!(
        request(ack(&mut flow, &w)).bearer().unwrap().expose(),
        "accepted-access"
    );
}

#[test]
fn known_rejection_is_checkpointed_before_another_explicit_code_attempt() {
    let mut flow = ready_code();
    let r = verifying(&mut flow);
    let w = write(flow.receive(r.ticket, meta(400), b"{}", 4).unwrap());
    assert_eq!(
        w.record().classify(Some(clock(4))),
        PendingResume::AwaitingCode
    );
    assert_eq!(
        flow.verify_code("112233", None, None, 5).unwrap_err(),
        DurableFlowError::Busy
    );
    assert!(matches!(
        ack(&mut flow, &w),
        DurableFlowEffect::Failure(AuthError::HttpRejected(400))
    ));
    let next = write(flow.verify_code("112233", None, None, 5).unwrap());
    assert_ne!(request(ack(&mut flow, &next)).ticket, r.ticket);
}

#[test]
fn unknown_mutation_and_malformed_success_keep_marker_until_explicit_recovery() {
    for transport in [true, false] {
        let mut flow = ready_code();
        let r = verifying(&mut flow);
        let w = write(
            if transport {
                flow.transport_unknown(r.ticket, 4)
            } else {
                flow.receive(r.ticket, meta(200), b"{}", 4)
            }
            .unwrap(),
        );
        assert_eq!(
            w.record().classify(Some(clock(4))),
            PendingResume::Reauthenticate(PendingRecoveryReason::UnknownVerification)
        );
        ack(&mut flow, &w);
        assert_eq!(flow.stage(), DurableFlowStage::RecoveryOnly);
        assert_eq!(
            flow.verify_code("001234", None, None, 5).unwrap_err(),
            DurableFlowError::RecoveryOnly
        );
    }
}

#[test]
fn cancel_settles_pending_write_then_tombstone_without_releasing_held_request() {
    let mut flow = ready_code();
    let marker = write(flow.verify_code("001234", None, None, 3).unwrap());
    assert!(matches!(
        flow.request_cancel(4).unwrap(),
        DurableFlowEffect::SettlementRequired(_)
    ));
    assert_eq!(flow.stage(), DurableFlowStage::CancellationSettlement);
    let tombstone = write(ack(&mut flow, &marker));
    assert_eq!(tombstone.record().classify(None), PendingResume::Cancelled);
    assert_eq!(tombstone.expected_revision(), marker.record().revision());
    assert!(
        !String::from_utf8(tombstone.record().encode_for_vault().unwrap())
            .unwrap()
            .contains("fixture@")
    );
    assert!(matches!(
        flow.request_cancel(5).unwrap(),
        DurableFlowEffect::SettlementRequired(_)
    ));
    assert!(matches!(
        ack(&mut flow, &tombstone),
        DurableFlowEffect::Cancelled
    ));
    assert_eq!(flow.stage(), DurableFlowStage::Cancelled);
    assert_eq!(
        flow.verify_code("001234", None, None, 5).unwrap_err(),
        DurableFlowError::Cancelled
    );
}

#[test]
fn cancel_accepted_result_before_commit_does_not_publish_ui_or_get() {
    let mut flow = ready_code();
    let r = verifying(&mut flow);
    let tokens = write(flow.receive(r.ticket, meta(200), &tokens(), 4).unwrap());
    flow.request_cancel(5).unwrap();
    let tombstone = write(ack(&mut flow, &tokens));
    assert!(matches!(
        ack(&mut flow, &tombstone),
        DurableFlowEffect::Cancelled
    ));
    assert!(flow.in_flight.is_none());
}

#[test]
fn cancel_inflight_ignores_late_http_before_clock_and_preserves_tombstone() {
    let (mut flow, read) = ready_read();
    let tombstone = write(flow.request_cancel(5).unwrap());
    assert_eq!(
        flow.receive(
            read.ticket,
            meta(200),
            &serde_json::to_vec(&json!({"id":ACCOUNT})).unwrap(),
            u64::MAX
        )
        .unwrap_err(),
        DurableFlowError::Auth(AuthError::StaleResponse)
    );
    assert_eq!(
        flow.transport_unknown(read.ticket, u64::MAX).unwrap_err(),
        DurableFlowError::Auth(AuthError::StaleResponse)
    );
    assert_eq!(flow.pending_write(), Some(&tombstone));
    assert_eq!(flow.clock.now_ms, 5);
    assert!(matches!(
        ack(&mut flow, &tombstone),
        DurableFlowEffect::Cancelled
    ));
}

#[test]
fn identity_success_requires_durable_checkpoint_and_separate_account_adoption() {
    let (mut flow, read) = ready_read();
    let body = serde_json::to_vec(&json!({"id":ACCOUNT,"display_name":"Private Name"})).unwrap();
    let accepted = write(flow.receive(read.ticket, meta(200), &body, 5).unwrap());
    let ticket = RequestTicket {
        kind: RequestKind::PersistLogin,
        ..read.ticket
    };
    assert!(flow.profile_capture(ticket).is_err());
    let DurableFlowEffect::AdoptionRequired {
        credentials_ticket,
        account_id,
    } = ack(&mut flow, &accepted)
    else {
        panic!()
    };
    assert_eq!(credentials_ticket, ticket);
    assert_eq!(account_id.as_str(), ACCOUNT);
    assert!(flow.profile_capture(ticket).is_ok());
    assert_eq!(flow.stage(), DurableFlowStage::AdoptionRequired);
    assert_eq!(flow.inner.account_id(), None);
    assert_eq!(
        flow.retry_current_user(6).unwrap_err(),
        DurableFlowError::AdoptionRequired
    );
    let (restored, effect) =
        DurableAuthFlow::restore(accepted.record().clone(), [6; 16], 8, clock(6)).unwrap();
    assert!(matches!(effect, DurableFlowEffect::PersistPending(_)));
    assert_eq!(restored.inner.account_id(), None);
}

#[test]
fn restore_unknown_clock_holds_limits_and_expired_enrollment_never_claims() {
    let mut flow = ready_code();
    let r = verifying(&mut flow);
    let enrollment = write(
        flow.receive(
            r.ticket,
            meta(200),
            br#"{"is_new":true,"temp_token":"retained"}"#,
            4,
        )
        .unwrap(),
    );
    let PendingContent::Enrollment {
        email,
        credential,
        expected_id,
        ..
    } = enrollment.record().content().unwrap()
    else {
        panic!()
    };
    let content = PendingContent::Enrollment {
        email,
        credential,
        expected_id,
        expiry: Some(PendingDeadline {
            boot_id: [9; 16],
            observed_ms: 4,
            deadline_ms: 10,
        }),
    };
    let expired = enrollment
        .record()
        .successor(
            PendingWriter {
                write_sequence: 50,
                ..enrollment.record().writer()
            },
            content,
            PendingLimits::open(),
        )
        .unwrap();
    let (restored, effect) =
        DurableAuthFlow::restore(expired.record().clone(), [6; 16], 8, clock(10)).unwrap();
    assert!(matches!(
        effect,
        DurableFlowEffect::RecoveryOnly(PendingRecoveryReason::ExpiredEnrollment)
    ));
    assert!(restored.pending_write().is_none());
    assert_eq!(restored.committed.as_ref().unwrap(), expired.record());

    let (mut ready, read) = ready_read();
    let rate = ResponseMetadata {
        status: 429,
        retry_after: RetryAfter::DelayMillis(60_000),
    };
    let checkpoint = write(ready.receive(read.ticket, rate, b"{}", 5).unwrap());
    let (claimed, effect) = DurableAuthFlow::restore(
        checkpoint.record().clone(),
        [6; 16],
        8,
        TrustedBootClock {
            boot_id: [10; 16],
            now_ms: 1,
        },
    )
    .unwrap();
    assert_eq!(
        write(effect).record().limits().current_user,
        PendingRetryGate::Hold
    );
    assert_eq!(claimed.stage(), DurableFlowStage::AwaitingPendingWrite);
}

#[test]
fn rejected_stale_or_regressed_callbacks_do_not_consume_pending_request() {
    let (mut flow, read) = ready_read();
    let mut stale = read.ticket;
    stale.owner[0] ^= 1;
    assert_eq!(
        flow.receive(stale, meta(200), b"{}", u64::MAX).unwrap_err(),
        DurableFlowError::Auth(AuthError::StaleResponse)
    );
    assert_eq!(
        flow.receive(read.ticket, meta(200), b"{}", 3).unwrap_err(),
        DurableFlowError::Auth(AuthError::ClockRegressed)
    );
    assert_eq!(flow.in_flight, Some(read.ticket));
    assert_eq!(flow.clock.now_ms, 4);
    let w = write(flow.receive(read.ticket, meta(500), b"{}", 5).unwrap());
    assert!(matches!(
        ack(&mut flow, &w),
        DurableFlowEffect::Failure(AuthError::HttpRejected(500))
    ));
}

#[test]
fn exhausted_generation_or_revision_cannot_authorize_new_effects() {
    let flow = ready_code();
    let record = flow.committed.clone().unwrap();
    assert!(DurableAuthFlow::restore(record.clone(), [2; 16], 8, clock(3)).is_err());
    assert!(DurableAuthFlow::restore(record, [6; 16], 7, clock(3)).is_err());
    let mut flow = fresh();
    flow.sequence = u64::MAX;
    assert_eq!(
        flow.send_code("fixture@example.invalid", AuthMode::SignIn, 1)
            .unwrap_err(),
        DurableFlowError::Codec(PendingError::ExhaustedRevision)
    );
    assert!(flow.in_flight.is_none());
    assert!(flow.pending.is_none());
}

#[test]
fn diagnostics_do_not_print_email_otp_tokens_or_profile() {
    let (mut flow, read) = ready_read();
    let w = write(
        flow.receive(
            read.ticket,
            meta(200),
            &serde_json::to_vec(&json!({"id":ACCOUNT,"display_name":"Private Name"})).unwrap(),
            5,
        )
        .unwrap(),
    );
    let effect = ack(&mut flow, &w);
    let debug = format!("{flow:?} {effect:?} {w:?}");
    for value in [
        "fixture@example.invalid",
        "001234",
        "accepted-access",
        "accepted-refresh",
        ACCOUNT,
        "Private Name",
    ] {
        assert!(!debug.contains(value));
    }
}

fn deferred_refresh(gate: PendingRetryGate) -> (DurableAuthFlow, PendingWrite) {
    let (original, _) = ready_read();
    let record = original.committed.as_ref().unwrap();
    let mut limits = record.limits();
    limits.refresh = gate;
    let stored = record
        .successor(
            PendingWriter {
                write_sequence: 50,
                ..record.writer()
            },
            record.content().unwrap(),
            limits,
        )
        .unwrap();
    let (mut flow, effect) =
        DurableAuthFlow::restore(stored.record().clone(), [6; 16], 8, clock(5)).unwrap();
    ack(&mut flow, &write(effect));
    let get = write(flow.retry_current_user(6).unwrap());
    let get = request(ack(&mut flow, &get));
    let marker = write(flow.receive(get.ticket, meta(401), b"{}", 7).unwrap());
    assert!(matches!(
        ack(&mut flow, &marker),
        DurableFlowEffect::AwaitingRequestCooldown { .. }
    ));
    (flow, marker)
}

#[test]
fn automatic_refresh_does_not_bypass_retained_endpoint_cooldown() {
    let gate = PendingRetryGate::Deadline {
        evidence: PendingDeadline {
            boot_id: [9; 16],
            observed_ms: 4,
            deadline_ms: 10,
        },
    };
    let (mut flow, marker) = deferred_refresh(gate);
    assert_eq!(flow.stage(), DurableFlowStage::DeferredRequest);
    assert_eq!(
        flow.resume_deferred_request(9).unwrap_err(),
        DurableFlowError::Auth(AuthError::RateLimited {
            retry_at_ms: Some(10)
        })
    );
    assert_eq!(
        flow.verify_code("001234", None, None, 10).unwrap_err(),
        DurableFlowError::Busy
    );
    assert!(
        flow.pending_readback_committed(
            marker.record().writer(),
            marker.record().write_id(),
            &marker.record().encode_for_vault().unwrap()
        )
        .is_err()
    );
    let request = request(flow.resume_deferred_request(10).unwrap());
    assert_eq!(request.ticket.kind, RequestKind::Refresh);
    assert_eq!(
        flow.resume_deferred_request(11).unwrap_err(),
        DurableFlowError::Busy
    );
    let (_, restore) =
        DurableAuthFlow::restore(marker.record().clone(), [8; 16], 9, clock(20)).unwrap();
    assert!(matches!(
        restore,
        DurableFlowEffect::RecoveryOnly(PendingRecoveryReason::UnknownRefresh)
    ));
}

#[test]
fn unknown_refresh_hold_cannot_expire_and_cancellation_discards_deferred_effect() {
    let (mut flow, _) = deferred_refresh(PendingRetryGate::Hold);
    assert_eq!(
        flow.resume_deferred_request(u64::MAX).unwrap_err(),
        DurableFlowError::Auth(AuthError::RateLimited { retry_at_ms: None })
    );
    let tombstone = write(flow.request_cancel(8).unwrap());
    assert!(matches!(
        ack(&mut flow, &tombstone),
        DurableFlowEffect::Cancelled
    ));
    assert!(flow.deferred.is_none());
    assert_eq!(
        flow.resume_deferred_request(10).unwrap_err(),
        DurableFlowError::AlreadyConsumed
    );
}

#[test]
fn cancel_before_initial_cas_settles_that_exact_candidate_before_terminal_record() {
    let mut flow = fresh();
    let initial = write(
        flow.send_code("fixture@example.invalid", AuthMode::SignIn, 1)
            .unwrap(),
    );
    flow.pending_write_failed(
        initial.record().writer(),
        initial.record().write_id(),
        WriteFailure::OutcomeUnknown,
    )
    .unwrap();
    assert!(matches!(
        flow.request_cancel(2).unwrap(),
        DurableFlowEffect::SettlementRequired(_)
    ));
    let cancelled = write(ack(&mut flow, &initial));
    assert_eq!(cancelled.expected_revision(), 1);
    assert_eq!(cancelled.record().revision(), 2);
    assert!(matches!(
        ack(&mut flow, &cancelled),
        DurableFlowEffect::Cancelled
    ));
    let (_, restored) =
        DurableAuthFlow::restore(cancelled.record().clone(), [8; 16], 8, clock(3)).unwrap();
    assert!(matches!(restored, DurableFlowEffect::Cancelled));
}

#[test]
fn cancelling_empty_flow_still_requires_tombstone_readback_before_completion() {
    let mut flow = fresh();
    let cancelled = write(flow.request_cancel(1).unwrap());
    assert_eq!(cancelled.expected_revision(), 0);
    assert_eq!(flow.stage(), DurableFlowStage::CancellationSettlement);
    assert!(matches!(
        ack(&mut flow, &cancelled),
        DurableFlowEffect::Cancelled
    ));
}

#[test]
fn profile_success_persists_accepted_session_before_identity_read() {
    let mut flow = ready_code();
    let verify = verifying(&mut flow);
    let profile = write(
        flow.receive(
            verify.ticket,
            meta(200),
            br#"{"is_new":true,"temp_token":"accepted-temp"}"#,
            4,
        )
        .unwrap(),
    );
    ack(&mut flow, &profile);
    let marker = write(
        flow.complete_profile("valid_name", "Name", Some("avatar-value"), None, None, 5)
            .unwrap(),
    );
    let submit = request(ack(&mut flow, &marker));
    let accepted = write(
        flow.receive(
            submit.ticket,
            meta(200),
            br#"{"access_token":"profile-access","refresh_token":"profile-refresh"}"#,
            6,
        )
        .unwrap(),
    );
    assert!(matches!(
        accepted.record().classify(Some(clock(6))),
        PendingResume::ReadIdentity { .. }
    ));
    assert_eq!(
        request(ack(&mut flow, &accepted))
            .bearer()
            .unwrap()
            .expose(),
        "profile-access"
    );
}

#[test]
fn lost_profile_response_retains_temp_marker_and_forbids_resubmission() {
    let mut flow = ready_code();
    let verify = verifying(&mut flow);
    let profile = write(
        flow.receive(
            verify.ticket,
            meta(200),
            br#"{"is_new":true,"temp_token":"retained-temp"}"#,
            4,
        )
        .unwrap(),
    );
    ack(&mut flow, &profile);
    let marker = write(
        flow.complete_profile("valid_name", "Name", None, None, None, 5)
            .unwrap(),
    );
    let submit = request(ack(&mut flow, &marker));
    let unknown = write(flow.transport_unknown(submit.ticket, 6).unwrap());
    assert!(
        String::from_utf8(unknown.record().encode_for_vault().unwrap())
            .unwrap()
            .contains("retained-temp")
    );
    ack(&mut flow, &unknown);
    assert_eq!(
        flow.recovery_reason(),
        Some(PendingRecoveryReason::UnknownProfile)
    );
    assert_eq!(
        flow.complete_profile("new_name", "Name", None, None, None, 7)
            .unwrap_err(),
        DurableFlowError::RecoveryOnly
    );
}

fn enrollment_deadline() -> PendingDeadline {
    PendingDeadline {
        boot_id: [9; 16],
        observed_ms: 4,
        deadline_ms: 10,
    }
}

fn enrollment_record(expiry: Option<PendingDeadline>) -> PendingRecord {
    PendingWrite::initial(
        PendingFlowId::new([1; 16]).unwrap(),
        PendingWriter {
            owner: [2; 32],
            generation: 7,
            write_sequence: 1,
        },
        PendingContent::Enrollment {
            email: "fixture@example.invalid".into(),
            credential: crate::server::auth::Secret::new("retained-temp".into()).unwrap(),
            expected_id: Some(AccountId::parse(ACCOUNT).unwrap()),
            expiry,
        },
        PendingLimits::open(),
    )
    .unwrap()
    .record()
    .clone()
}

#[test]
fn restored_enrollment_claim_preserves_deadline_across_second_restart() {
    let original = enrollment_record(Some(enrollment_deadline()));
    let (mut first, effect) = DurableAuthFlow::restore(original, [6; 16], 8, clock(5)).unwrap();
    let claim = write(effect);
    let PendingContent::Enrollment {
        email,
        credential,
        expected_id,
        expiry,
    } = claim.record().content().unwrap()
    else {
        panic!("expected enrollment claim")
    };
    assert_eq!(email, "fixture@example.invalid");
    assert_eq!(credential.expose(), "retained-temp");
    assert_eq!(expected_id.unwrap().as_str(), ACCOUNT);
    assert!(expiry == Some(enrollment_deadline()));
    assert!(matches!(
        ack(&mut first, &claim),
        DurableFlowEffect::Restored(PendingResume::AwaitingProfile)
    ));
    let (mut second, effect) =
        DurableAuthFlow::restore(claim.record().clone(), [7; 16], 9, clock(6)).unwrap();
    let second_claim = write(effect);
    let PendingContent::Enrollment { expiry, .. } = second_claim.record().content().unwrap() else {
        panic!("expected enrollment after second restart")
    };
    assert!(expiry == Some(enrollment_deadline()));
    ack(&mut second, &second_claim);
    let (expired, effect) =
        DurableAuthFlow::restore(second_claim.record().clone(), [8; 16], 10, clock(10)).unwrap();
    assert!(matches!(
        effect,
        DurableFlowEffect::RecoveryOnly(PendingRecoveryReason::ExpiredEnrollment)
    ));
    assert!(expired.pending_write().is_none());
    assert_eq!(expired.committed.as_ref(), Some(second_claim.record()));
}

#[test]
fn restored_enrollment_rejects_profile_at_and_after_deadline_without_a_marker() {
    let (mut flow, effect) = DurableAuthFlow::restore(
        enrollment_record(Some(enrollment_deadline())),
        [6; 16],
        8,
        clock(9),
    )
    .unwrap();
    let claim = write(effect);
    ack(&mut flow, &claim);
    for now in [10, 11] {
        assert_eq!(
            flow.complete_profile("valid_name", "Name", None, None, None, now)
                .unwrap_err(),
            DurableFlowError::Auth(AuthError::ChallengeExpired)
        );
        assert!(flow.pending_write().is_none());
        assert!(flow.in_flight.is_none());
        assert!(flow.inner.durable_pending().is_none());
        assert_eq!(flow.committed.as_ref(), Some(claim.record()));
    }
}

#[test]
fn restored_enrollment_before_deadline_retains_expiry_in_profile_marker() {
    let (mut flow, effect) = DurableAuthFlow::restore(
        enrollment_record(Some(enrollment_deadline())),
        [6; 16],
        8,
        clock(8),
    )
    .unwrap();
    let claim = write(effect);
    ack(&mut flow, &claim);
    let marker = write(
        flow.complete_profile("valid_name", "Name", None, None, None, 9)
            .unwrap(),
    );
    let PendingContent::MutationPending {
        previous: PendingSafeContent::Enrollment { expiry, .. },
        ..
    } = marker.record().content().unwrap()
    else {
        panic!("expected profile mutation marker")
    };
    assert!(expiry == Some(enrollment_deadline()));
    assert_eq!(request(ack(&mut flow, &marker)).path, "/set-profile");
}

#[test]
fn restored_enrollment_unknown_boot_or_regressed_clock_never_claims() {
    let original = enrollment_record(Some(enrollment_deadline()));
    for witness in [
        TrustedBootClock {
            boot_id: [10; 16],
            now_ms: 5,
        },
        clock(3),
    ] {
        let (mut flow, effect) =
            DurableAuthFlow::restore(original.clone(), [6; 16], 8, witness).unwrap();
        assert!(matches!(
            effect,
            DurableFlowEffect::RecoveryOnly(PendingRecoveryReason::UnprovenExpiry)
        ));
        assert!(flow.pending_write().is_none());
        assert_eq!(flow.committed.as_ref(), Some(&original));
        assert_eq!(
            flow.complete_profile("valid_name", "Name", None, None, None, 11)
                .unwrap_err(),
            DurableFlowError::RecoveryOnly
        );
    }
}

#[test]
fn restored_enrollment_without_expiry_does_not_invent_a_deadline() {
    let (mut flow, effect) = DurableAuthFlow::restore(
        enrollment_record(None),
        [6; 16],
        8,
        TrustedBootClock {
            boot_id: [10; 16],
            now_ms: 1_000_000,
        },
    )
    .unwrap();
    let claim = write(effect);
    assert!(matches!(
        claim.record().content().unwrap(),
        PendingContent::Enrollment { expiry: None, .. }
    ));
    ack(&mut flow, &claim);
    let marker = write(
        flow.complete_profile("valid_name", "Name", None, None, None, 1_000_001)
            .unwrap(),
    );
    assert_eq!(request(ack(&mut flow, &marker)).path, "/set-profile");
}
