//! Isolated durable-flow handles over the existing caller-buffer ABI.
//! PersistPending is a secure platform effect. Its bytes are never UI payloads.
//! This adapter performs no HTTP/vault I/O and cannot complete account adoption.
use crate::engine::ApiError;
use crate::server_auth::{self, Mode, Ticket};
use nexus_core::server::auth::{AuthStage, ResponseMetadata};
use nexus_core::server::durable_flow::{
    DurableAuthFlow, DurableFlowEffect, DurableFlowError, DurableFlowStage, WriteFailure,
};
use nexus_core::server::pending_flow::{
    PENDING_NAMESPACE, PendingError, PendingFlowId, PendingRecord, PendingRecoveryReason,
    PendingResume, PendingWrite, PendingWriter, TrustedBootClock,
};
use nexus_core::server::{CONTRACT_ID, REST_BASE_URL};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;

#[derive(Deserialize)]
#[serde(tag = "op", deny_unknown_fields)]
pub(super) enum Command {
    #[serde(rename = "server_auth_durable_open")]
    Open {
        flow_id: [u8; 16],
        nonce: [u8; 16],
        generation: u64,
        boot_id: [u8; 16],
        now_ms: u64,
    },
    #[serde(rename = "server_auth_durable_restore")]
    Restore {
        flow_id: [u8; 16],
        expected_revision: u64,
        vault_bytes: Vec<u8>,
        nonce: [u8; 16],
        generation: u64,
        boot_id: [u8; 16],
        now_ms: u64,
    },
    /// Close detaches memory only; it is neither cancellation nor vault deletion.
    #[serde(rename = "server_auth_durable_close")]
    Close { session: u64 },
    #[serde(rename = "server_auth_durable_call")]
    Call { session: u64, action: Action },
}
impl Command {
    pub(super) fn is_open(&self) -> bool {
        matches!(self, Self::Open { .. } | Self::Restore { .. })
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
pub(super) enum FailureOutcome {
    DefinitelyNotWritten,
    OutcomeUnknown,
}

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "snake_case", deny_unknown_fields)]
pub(super) enum Action {
    Read {},
    PendingWrite {},
    RetryPendingWrite {},
    PendingWriteFailed {
        writer: PendingWriter,
        write_id: String,
        outcome: FailureOutcome,
    },
    PendingReadbackCommitted {
        writer: PendingWriter,
        write_id: String,
        committed_bytes: Vec<u8>,
    },
    SendCode {
        email: String,
        mode: Mode,
        now_ms: u64,
    },
    VerifyCode {
        code: String,
        device_name: Option<String>,
        device_type: Option<String>,
        now_ms: u64,
    },
    CompleteProfile {
        username: String,
        display_name: String,
        avatar_url: Option<String>,
        device_name: Option<String>,
        device_type: Option<String>,
        now_ms: u64,
    },
    Receive {
        ticket: Ticket,
        status: u16,
        body: Vec<u8>,
        retry_after: Vec<String>,
        received_unix_ms: Option<u64>,
        now_ms: u64,
    },
    TransportUnknown {
        ticket: Ticket,
        now_ms: u64,
    },
    RetryCurrentUser {
        now_ms: u64,
    },
    ResumeDeferredRequest {
        now_ms: u64,
    },
    RequestCancel {
        now_ms: u64,
    },
    ProfileCapture {
        credentials_ticket: Ticket,
    },
}

pub(super) fn execute(
    command: Command,
    flows: &mut BTreeMap<u64, DurableAuthFlow>,
    id: u64,
) -> Result<Value, ApiError> {
    match command {
        Command::Open {
            flow_id,
            nonce,
            generation,
            boot_id,
            now_ms,
        } => {
            let result = PendingFlowId::new(flow_id)
                .map_err(DurableFlowError::from)
                .and_then(|flow_id| {
                    DurableAuthFlow::new(
                        flow_id,
                        nonce,
                        generation,
                        TrustedBootClock { boot_id, now_ms },
                    )
                });
            Ok(opened(result.map(|flow| (flow, Value::Null)), flows, id))
        }
        Command::Restore {
            flow_id,
            expected_revision,
            vault_bytes,
            nonce,
            generation,
            boot_id,
            now_ms,
        } => {
            let result = PendingFlowId::new(flow_id)
                .map_err(DurableFlowError::from)
                .and_then(|flow_id| {
                    PendingRecord::decode_bound(&vault_bytes, flow_id, expected_revision)
                        .map_err(DurableFlowError::from)
                })
                .and_then(|record| {
                    DurableAuthFlow::restore(
                        record,
                        nonce,
                        generation,
                        TrustedBootClock { boot_id, now_ms },
                    )
                })
                .and_then(|(flow, restored)| Ok((flow, effect(restored)?)));
            Ok(opened(result, flows, id))
        }
        Command::Close { session } => {
            flows
                .remove(&session)
                .ok_or(ApiError::new("session_closed"))?;
            Ok(json!({"closed":true}))
        }
        Command::Call { session, action } => {
            let flow = flows
                .get_mut(&session)
                .ok_or(ApiError::new("session_closed"))?;
            let (effect, failure) = match act(flow, action) {
                Ok(effect) => (effect, Value::Null),
                Err(error) => (Value::Null, failure(error)),
            };
            Ok(json!({"state":state(flow),"effect":effect,"failure":failure}))
        }
    }
}

fn opened(
    result: Result<(DurableAuthFlow, Value), DurableFlowError>,
    flows: &mut BTreeMap<u64, DurableAuthFlow>,
    id: u64,
) -> Value {
    match result {
        Ok((flow, effect)) => {
            let state = state(&flow);
            flows.insert(id, flow);
            json!({"session":id,"state":state,"effect":effect,"failure":null})
        }
        Err(error) => json!({"session":null,"state":null,"effect":null,"failure":failure(error)}),
    }
}
fn act(flow: &mut DurableAuthFlow, action: Action) -> Result<Value, DurableFlowError> {
    let value = match action {
        Action::Read {} => return Ok(Value::Null),
        Action::PendingWrite {} => {
            return flow.pending_write().map(write).transpose().map(|value| {
                value.map_or(
                    Value::Null,
                    |value| json!({"kind":"pending_write","write":value}),
                )
            });
        }
        Action::RetryPendingWrite {} => flow.retry_pending_write()?,
        Action::PendingWriteFailed {
            writer,
            write_id,
            outcome,
        } => {
            flow.pending_write_failed(
                writer,
                &write_id,
                match outcome {
                    FailureOutcome::DefinitelyNotWritten => WriteFailure::DefinitelyNotWritten,
                    FailureOutcome::OutcomeUnknown => WriteFailure::OutcomeUnknown,
                },
            )?;
            return Ok(Value::Null);
        }
        Action::PendingReadbackCommitted {
            writer,
            write_id,
            committed_bytes,
        } => flow.pending_readback_committed(writer, &write_id, &committed_bytes)?,
        Action::SendCode {
            email,
            mode,
            now_ms,
        } => flow.send_code(&email, mode.into(), now_ms)?,
        Action::VerifyCode {
            code,
            device_name,
            device_type,
            now_ms,
        } => flow.verify_code(
            &code,
            device_name.as_deref(),
            device_type.as_deref(),
            now_ms,
        )?,
        Action::CompleteProfile {
            username,
            display_name,
            avatar_url,
            device_name,
            device_type,
            now_ms,
        } => flow.complete_profile(
            &username,
            &display_name,
            avatar_url.as_deref(),
            device_name.as_deref(),
            device_type.as_deref(),
            now_ms,
        )?,
        Action::Receive {
            ticket,
            status,
            body,
            retry_after,
            received_unix_ms,
            now_ms,
        } => {
            let headers: Vec<&str> = retry_after.iter().map(String::as_str).collect();
            let metadata = ResponseMetadata::from_retry_after(status, &headers, received_unix_ms)?;
            flow.receive(ticket.decode()?, metadata, &body, now_ms)?
        }
        Action::TransportUnknown { ticket, now_ms } => {
            flow.transport_unknown(ticket.decode()?, now_ms)?
        }
        Action::RetryCurrentUser { now_ms } => flow.retry_current_user(now_ms)?,
        Action::ResumeDeferredRequest { now_ms } => flow.resume_deferred_request(now_ms)?,
        Action::RequestCancel { now_ms } => flow.request_cancel(now_ms)?,
        Action::ProfileCapture { credentials_ticket } => {
            return flow
                .profile_capture(credentials_ticket.decode()?)
                .map(server_auth::profile_capture);
        }
    };
    effect(value)
}

fn write(value: &PendingWrite) -> Result<Value, DurableFlowError> {
    let record = value.record();
    Ok(
        json!({"server":REST_BASE_URL,"contract":CONTRACT_ID,"namespace":PENDING_NAMESPACE,
        "flow_id":record.flow_id().bytes(),"expected_revision":value.expected_revision(),
        "revision":record.revision(),"writer":record.writer(),"write_id":record.write_id(),
        "terminal_cancelled":record.classify(None)==PendingResume::Cancelled,
        "bytes":record.encode_for_vault()?}),
    )
}
fn effect(value: DurableFlowEffect) -> Result<Value, DurableFlowError> {
    Ok(match value {
        DurableFlowEffect::PersistPending(value) => {
            json!({"kind":"persist_pending","write":write(&value)?})
        }
        DurableFlowEffect::SettlementRequired(value) => {
            json!({"kind":"settlement_required","write":write(&value)?})
        }
        DurableFlowEffect::Request(value) => server_auth::request(value),
        DurableFlowEffect::AwaitingCode { expires_at_ms } => {
            json!({"kind":"awaiting_code","expires_at_ms":expires_at_ms})
        }
        DurableFlowEffect::AwaitingProfile => json!({"kind":"awaiting_profile"}),
        DurableFlowEffect::ReadRetryAvailable => json!({"kind":"read_retry_available"}),
        DurableFlowEffect::AwaitingRequestCooldown { retry_at_ms } => {
            json!({"kind":"awaiting_request_cooldown","retry_at_ms":retry_at_ms})
        }
        DurableFlowEffect::Restored(value) => json!({"kind":"restored","resume":resume(value)}),
        DurableFlowEffect::Failure(value) => {
            json!({"kind":"failure","failure":server_auth::failure(value)})
        }
        DurableFlowEffect::RecoveryOnly(reason) => {
            json!({"kind":"recovery_only","reason":recovery_reason(reason)})
        }
        DurableFlowEffect::AdoptionRequired {
            credentials_ticket,
            account_id,
        } => {
            json!({"kind":"adoption_required","credentials_ticket":server_auth::ticket(credentials_ticket),"account_id":account_id.as_str()})
        }
        DurableFlowEffect::Cancelled => json!({"kind":"cancelled"}),
    })
}
fn resume(value: PendingResume) -> Value {
    match value {
        PendingResume::FreshChallenge => json!({"stage":"fresh_challenge"}),
        PendingResume::AwaitingCode => json!({"stage":"awaiting_code"}),
        PendingResume::AwaitingProfile => json!({"stage":"awaiting_profile"}),
        PendingResume::ReadIdentity { refresh_attempted } => {
            json!({"stage":"read_identity","refresh_attempted":refresh_attempted})
        }
        PendingResume::Reauthenticate(reason) => {
            json!({"stage":"reauthenticate","reason":recovery_reason(reason)})
        }
        PendingResume::Cancelled => json!({"stage":"cancelled"}),
    }
}
fn state(flow: &DurableAuthFlow) -> Value {
    let stage = match flow.stage() {
        DurableFlowStage::Active(stage) => match stage {
            AuthStage::Idle => "idle",
            AuthStage::RequestingCode => "requesting_code",
            AuthStage::AwaitingCode => "awaiting_code",
            AuthStage::VerifyingCode => "verifying_code",
            AuthStage::AwaitingProfile => "awaiting_profile",
            AuthStage::CompletingProfile => "completing_profile",
            AuthStage::LoadingCurrentUser => "loading_current_user",
            AuthStage::AwaitingVaultCommit => "awaiting_vault_commit",
            AuthStage::Authenticated => "authenticated",
            AuthStage::NeedsNewCode => "needs_new_code",
        },
        DurableFlowStage::AwaitingPendingWrite => "awaiting_pending_write",
        DurableFlowStage::RequestInFlight => "request_in_flight",
        DurableFlowStage::DeferredRequest => "deferred_request",
        DurableFlowStage::RecoveryOnly => "recovery_only",
        DurableFlowStage::AdoptionRequired => "adoption_required",
        DurableFlowStage::CancellationSettlement => "cancellation_settlement",
        DurableFlowStage::Cancelled => "cancelled",
    };
    let write_failure = flow.pending_write_failure().map(|value| match value {
        WriteFailure::DefinitelyNotWritten => "definitely_not_written",
        WriteFailure::OutcomeUnknown => "outcome_unknown",
    });
    json!({"stage":stage,"revision":flow.revision(),"recovery_reason":flow.recovery_reason().map(recovery_reason),"pending_write_failure":write_failure})
}
fn recovery_reason(value: PendingRecoveryReason) -> &'static str {
    match value {
        PendingRecoveryReason::ExplicitFreshCode => "explicit_fresh_code",
        PendingRecoveryReason::UnknownSendCode => "unknown_send_code",
        PendingRecoveryReason::UnknownVerification => "unknown_verification",
        PendingRecoveryReason::UnknownProfile => "unknown_profile",
        PendingRecoveryReason::UnknownRefresh => "unknown_refresh",
        PendingRecoveryReason::ExpiredChallenge => "expired_challenge",
        PendingRecoveryReason::ExpiredEnrollment => "expired_enrollment",
        PendingRecoveryReason::UnprovenExpiry => "unproven_expiry",
    }
}
fn failure(value: DurableFlowError) -> Value {
    let code = match value {
        DurableFlowError::Auth(error) => return server_auth::failure(error),
        DurableFlowError::Codec(error) => match error {
            PendingError::InvalidInput => "invalid_pending_input",
            PendingError::TooLarge => "pending_too_large",
            PendingError::Corrupt => "pending_corrupt",
            PendingError::BindingMismatch => "pending_binding_mismatch",
            PendingError::RevisionMismatch => "pending_revision_mismatch",
            PendingError::ExhaustedRevision => "pending_revision_exhausted",
        },
        DurableFlowError::InvalidClock => "invalid_clock",
        DurableFlowError::Busy => "busy",
        DurableFlowError::StaleReceipt => "stale_receipt",
        DurableFlowError::AlreadyConsumed => "already_consumed",
        DurableFlowError::RecoveryOnly => "recovery_only",
        DurableFlowError::AdoptionRequired => "adoption_required",
        DurableFlowError::Cancelled => "cancelled",
    };
    json!({"code":code})
}
