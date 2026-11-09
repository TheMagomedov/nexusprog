//! Account-fenced auth effects over the existing caller-buffer ABI.
//!
//! This adapter does not execute HTTP, persist credentials or log requests.
//! Secret-bearing effects are only for the platform HTTP/Keychain executor.
//! Domain errors include the resulting public state: a consumed-code failure
//! may change that state even though it does not produce a successful login.
use crate::engine::ApiError;
use nexus_core::server::auth::{
    AccountId, AuthEffect, AuthError, AuthFlow, AuthMode, AuthRequest, AuthStage,
    DurableAuthSession, DurableSessionEffect, DurableSessionStage, HttpMethod, RequestKind,
    RequestTicket, ResponseMetadata, SessionCandidate, VaultState, VaultWrite,
};
use nexus_core::server::profile::{
    BoundProfileCapture, ProfileCapture, ProfileField, ProfileSnapshot,
};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;

#[derive(Deserialize)]
#[serde(tag = "op", deny_unknown_fields)]
pub(super) enum Command {
    #[serde(rename = "server_auth_flow_open")]
    Open { generation: u64, nonce: [u8; 16] },
    #[serde(rename = "server_auth_flow_close")]
    Close { session: u64 },
    #[serde(rename = "server_auth_flow_call")]
    Call { session: u64, action: Action },
    #[serde(rename = "server_auth_session_restore")]
    RestoreSession {
        account_id: String,
        expected_revision: u64,
        generation: u64,
        nonce: [u8; 16],
        vault_bytes: Vec<u8>,
        now_ms: u64,
    },
    #[serde(rename = "server_auth_session_close")]
    CloseSession { session: u64 },
    #[serde(rename = "server_auth_session_call")]
    CallSession { session: u64, action: SessionAction },
}

impl Command {
    pub(super) fn is_open(&self) -> bool {
        matches!(self, Self::Open { .. } | Self::RestoreSession { .. })
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
pub(super) enum Mode {
    SignIn,
    Register,
}

impl From<Mode> for AuthMode {
    fn from(value: Mode) -> Self {
        match value {
            Mode::SignIn => Self::SignIn,
            Mode::Register => Self::Register,
        }
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Ticket {
    owner: [u8; 32],
    generation: u64,
    sequence: u64,
    kind: String,
}

impl Ticket {
    pub(super) fn decode(self) -> Result<RequestTicket, AuthError> {
        let kind = match self.kind.as_str() {
            "send_code" => RequestKind::SendCode,
            "verify_code" => RequestKind::VerifyCode,
            "set_profile" => RequestKind::SetProfile,
            "current_user" => RequestKind::CurrentUser,
            "refresh" => RequestKind::Refresh,
            "persist_login" => RequestKind::PersistLogin,
            "persist_refresh" => RequestKind::PersistRefresh,
            "persist_refresh_intent" => RequestKind::PersistRefreshIntent,
            "persist_revocation" => RequestKind::PersistRevocation,
            _ => return Err(AuthError::InvalidInput),
        };
        Ok(RequestTicket {
            owner: self.owner,
            generation: self.generation,
            sequence: self.sequence,
            kind,
        })
    }
}

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "snake_case", deny_unknown_fields)]
pub(super) enum Action {
    Read,
    ProfileCapture {
        credentials_ticket: Ticket,
    },
    Invalidate {
        generation: u64,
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
    },
    RetryCurrentUser {
        now_ms: u64,
    },
    PendingCredentials,
    PrepareCredentialsWrite {
        expected_revision: u64,
    },
    CredentialsWriteFailed {
        ticket: Ticket,
    },
    CredentialsCommitted {
        ticket: Ticket,
        revision: u64,
        committed_bytes: Vec<u8>,
    },
}

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "snake_case", deny_unknown_fields)]
pub(super) enum SessionAction {
    Read,
    AccessToken,
    BeginRefresh {
        now_ms: u64,
    },
    BeginLocalRevocation {
        now_ms: u64,
    },
    PendingVaultWrite,
    VaultWriteFailed {
        ticket: Ticket,
    },
    VaultCommitted {
        ticket: Ticket,
        committed_bytes: Vec<u8>,
    },
    ReceiveRefresh {
        ticket: Ticket,
        status: u16,
        body: Vec<u8>,
        retry_after: Vec<String>,
        received_unix_ms: Option<u64>,
        now_ms: u64,
    },
    TransportUnknown {
        ticket: Ticket,
    },
    // Detaching an in-memory executor preserves the account vault. This is not
    // logout: durable revocation must use its own persisted state transition.
    Detach {
        generation: u64,
    },
}

pub(super) fn execute(
    command: Command,
    flows: &mut BTreeMap<u64, AuthFlow>,
    sessions: &mut BTreeMap<u64, DurableAuthSession>,
    id: u64,
) -> Result<Value, ApiError> {
    match command {
        Command::Open { generation, nonce } => {
            // The caller supplies a fresh random per-flow nonce. Zero is never
            // a valid production nonce, and accidental default initialization
            // must fail rather than share a ticket owner with another flow.
            if nonce == [0; 16] {
                return Err(ApiError::new("invalid_input"));
            }
            let flow = AuthFlow::new(generation, nonce);
            let state = state(&flow);
            flows.insert(id, flow);
            Ok(json!({"session":id,"state":state}))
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
            let result = act(flow, action);
            let (effect, failure) = match result {
                Ok(effect) => (effect, Value::Null),
                Err(error) => (Value::Null, failure(error)),
            };
            Ok(json!({"state":state(flow),"effect":effect,"failure":failure}))
        }
        Command::RestoreSession {
            account_id,
            expected_revision,
            generation,
            nonce,
            vault_bytes,
            now_ms,
        } => {
            if nonce == [0; 16] {
                return Err(ApiError::new("invalid_input"));
            }
            let opened = AccountId::parse(&account_id).and_then(|account| {
                DurableAuthSession::restore(
                    account,
                    expected_revision,
                    generation,
                    nonce,
                    &vault_bytes,
                    now_ms,
                )
            });
            match opened {
                Ok(session) => {
                    let state = session_state(&session);
                    sessions.insert(id, session);
                    Ok(json!({"session":id,"state":state,"failure":null}))
                }
                Err(error) => Ok(json!({"session":null,"state":null,"failure":failure(error)})),
            }
        }
        Command::CloseSession { session } => {
            sessions
                .remove(&session)
                .ok_or(ApiError::new("session_closed"))?;
            Ok(json!({"closed":true}))
        }
        Command::CallSession { session, action } => {
            let session = sessions
                .get_mut(&session)
                .ok_or(ApiError::new("session_closed"))?;
            let result = session_act(session, action);
            let (effect, failure) = match result {
                Ok(effect) => (effect, Value::Null),
                Err(error) => (Value::Null, failure(error)),
            };
            Ok(json!({"state":session_state(session),"effect":effect,"failure":failure}))
        }
    }
}

fn act(flow: &mut AuthFlow, action: Action) -> Result<Value, AuthError> {
    match action {
        Action::Read => Ok(Value::Null),
        Action::ProfileCapture { credentials_ticket } => flow
            .profile_capture(credentials_ticket.decode()?)
            .map(profile_capture),
        Action::Invalidate { generation } => flow.invalidate(generation).map(|()| Value::Null),
        Action::SendCode {
            email,
            mode,
            now_ms,
        } => flow.send_code_at(&email, mode.into(), now_ms).map(request),
        Action::VerifyCode {
            code,
            device_name,
            device_type,
            now_ms,
        } => flow
            .verify_code(
                &code,
                device_name.as_deref(),
                device_type.as_deref(),
                now_ms,
            )
            .map(request),
        Action::CompleteProfile {
            username,
            display_name,
            avatar_url,
            device_name,
            device_type,
            now_ms,
        } => flow
            .complete_profile_at(
                &username,
                &display_name,
                avatar_url.as_deref(),
                device_name.as_deref(),
                device_type.as_deref(),
                now_ms,
            )
            .map(request),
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
            flow.receive_with_metadata(ticket.decode()?, metadata, &body, now_ms)
                .map(effect)
        }
        Action::TransportUnknown { ticket } => flow
            .transport_unknown(ticket.decode()?)
            .map(|()| Value::Null),
        Action::RetryCurrentUser { now_ms } => flow.retry_current_user_at(now_ms).map(request),
        Action::PendingCredentials => Ok(flow
            .pending_credentials()
            .as_ref()
            .map(candidate)
            .unwrap_or(Value::Null)),
        Action::PrepareCredentialsWrite { expected_revision } => {
            vault_write(flow.prepare_credentials_write(expected_revision)?)
        }
        Action::CredentialsWriteFailed { ticket } => flow
            .credentials_write_failed(ticket.decode()?)
            .map(|value| candidate(&value)),
        Action::CredentialsCommitted {
            ticket,
            revision,
            committed_bytes,
        } => flow
            .credentials_vault_readback_committed(ticket.decode()?, revision, &committed_bytes)
            .map(|_| Value::Null),
    }
}

fn session_act(
    session: &mut DurableAuthSession,
    action: SessionAction,
) -> Result<Value, AuthError> {
    match action {
        SessionAction::Read => Ok(Value::Null),
        SessionAction::AccessToken => Ok(
            json!({"kind":"access_token","bearer":session.access_token().map(|value|value.expose())}),
        ),
        SessionAction::BeginRefresh { now_ms } => session_effect(session.begin_refresh(now_ms)?),
        SessionAction::BeginLocalRevocation { now_ms } => {
            session_effect(session.begin_local_revoke(now_ms)?)
        }
        SessionAction::PendingVaultWrite => session
            .pending_vault_write()
            .map(vault_write)
            .transpose()
            .map(|value| value.unwrap_or(Value::Null)),
        SessionAction::VaultWriteFailed { ticket } => {
            vault_write(session.vault_write_failed(ticket.decode()?)?)
        }
        SessionAction::VaultCommitted {
            ticket,
            committed_bytes,
        } => session_effect(session.vault_readback_committed(ticket.decode()?, &committed_bytes)?),
        SessionAction::ReceiveRefresh {
            ticket,
            status,
            body,
            retry_after,
            received_unix_ms,
            now_ms,
        } => {
            let headers: Vec<&str> = retry_after.iter().map(String::as_str).collect();
            let metadata = ResponseMetadata::from_retry_after(status, &headers, received_unix_ms)?;
            session_effect(session.receive_refresh(ticket.decode()?, metadata, &body, now_ms)?)
        }
        SessionAction::TransportUnknown { ticket } => session
            .transport_unknown(ticket.decode()?)
            .map(|()| Value::Null),
        SessionAction::Detach { generation } => {
            session.invalidate(generation).map(|()| Value::Null)
        }
    }
}

fn session_state(session: &DurableAuthSession) -> Value {
    let stage = match session.stage() {
        DurableSessionStage::Ready => "ready",
        DurableSessionStage::AwaitingIntentCommit => "awaiting_intent_commit",
        DurableSessionStage::Refreshing => "refreshing",
        DurableSessionStage::AwaitingCredentialsCommit => "awaiting_credentials_commit",
        DurableSessionStage::AwaitingRevocationCommit => "awaiting_revocation_commit",
        DurableSessionStage::NeedsAuthentication => "needs_authentication",
    };
    json!({"stage":stage,"account_id":session.account_id().as_str(),"revision":session.revision(),"needs_authentication":session.needs_authentication()})
}

fn state(flow: &AuthFlow) -> Value {
    let stage = match flow.stage() {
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
    };
    let recovery = flow.recovery_context().map(|(email, mode)| {
        json!({"email":email,"mode":match mode { AuthMode::SignIn => "sign_in", AuthMode::Register => "register" }})
    });
    json!({"stage":stage,"account_id":flow.account_id().map(|id|id.as_str()),"recovery":recovery})
}

pub(super) fn ticket(value: RequestTicket) -> Value {
    let kind = match value.kind {
        RequestKind::SendCode => "send_code",
        RequestKind::VerifyCode => "verify_code",
        RequestKind::SetProfile => "set_profile",
        RequestKind::CurrentUser => "current_user",
        RequestKind::Refresh => "refresh",
        RequestKind::PersistLogin => "persist_login",
        RequestKind::PersistRefresh => "persist_refresh",
        RequestKind::PersistRefreshIntent => "persist_refresh_intent",
        RequestKind::PersistRevocation => "persist_revocation",
    };
    json!({"owner":value.owner,"generation":value.generation,"sequence":value.sequence,"kind":kind})
}

pub(super) fn request(value: AuthRequest) -> Value {
    json!({"kind":"request","ticket":ticket(value.ticket),
        "method":match value.method { HttpMethod::Get => "GET", HttpMethod::Post => "POST" },
        "path":value.path,"bearer":value.bearer().map(|secret|secret.expose()),"body":value.body()})
}

fn candidate(value: &SessionCandidate) -> Value {
    json!({"kind":"credentials_ready","ticket":ticket(value.ticket),
        "account_id":value.account_id.as_str()})
}

fn profile_field<T>(field: &ProfileField<T>, present: impl FnOnce(&T) -> Value) -> Value {
    match field {
        ProfileField::Missing => json!({"presence":"missing"}),
        ProfileField::Null => json!({"presence":"null"}),
        ProfileField::Value(value) => json!({"presence":"value","value":present(value)}),
    }
}

fn profile_string(field: &ProfileField<String>) -> Value {
    profile_field(field, |value| Value::String(value.clone()))
}

fn profile_snapshot(value: &ProfileSnapshot) -> Value {
    json!({
        "id":value.account_id.as_str(), "display_name":value.display_name,
        "email":profile_string(&value.email), "username":profile_string(&value.username),
        "avatar_url":profile_string(&value.avatar_url), "bio":profile_string(&value.bio),
        "created_at":profile_field(&value.created_at, |date| Value::String(date.as_str().to_owned())),
        "is_online":profile_field(&value.is_online, |online| Value::Bool(*online)),
        "status":profile_string(&value.status),
        "compatibility":{
            "local_name":profile_string(&value.compatibility.local_name),
            "last_seen":profile_string(&value.compatibility.last_seen),
            "is_blocked":profile_field(&value.compatibility.is_blocked, |blocked| Value::Bool(*blocked)),
            "blocked_me":profile_field(&value.compatibility.blocked_me, |blocked| Value::Bool(*blocked))
        }
    })
}

pub(super) fn profile_capture(value: &BoundProfileCapture) -> Value {
    let (availability, profile, issue) = match value.result() {
        ProfileCapture::Available(snapshot) => {
            ("available", profile_snapshot(snapshot), Value::Null)
        }
        ProfileCapture::Unavailable(issue) => (
            "unavailable",
            Value::Null,
            json!({"field":issue.field.code(),"reason":issue.reason.code()}),
        ),
    };
    json!({"kind":"profile_capture", "account_id":value.account_id().as_str(),
        "current_user_ticket":ticket(value.current_user_ticket()),
        "credentials_ticket":ticket(value.credentials_ticket()),
        "availability":availability, "profile":profile, "issue":issue})
}

fn vault_write(value: VaultWrite) -> Result<Value, AuthError> {
    let state = match value.record.state() {
        VaultState::Ready => "ready",
        VaultState::RotationPending => "rotation_pending",
        VaultState::Revoked => "revoked",
    };
    Ok(json!({"kind":"persist_vault","ticket":ticket(value.ticket),
        "account_id":value.record.account_id().as_str(),"expected_revision":value.expected_revision,
        "revision":value.record.revision(),"state":state,"write_id":value.record.write_id(),"bytes":value.record.encode_for_vault()?}))
}

fn session_effect(value: DurableSessionEffect) -> Result<Value, AuthError> {
    match value {
        DurableSessionEffect::Persist(value) => vault_write(value),
        DurableSessionEffect::Request(value) => Ok(request(value)),
        DurableSessionEffect::InFlight(value) => {
            Ok(json!({"kind":"in_flight","ticket":ticket(value)}))
        }
        DurableSessionEffect::Ready => Ok(json!({"kind":"ready"})),
        DurableSessionEffect::ReauthenticationRequired => {
            Ok(json!({"kind":"reauthentication_required"}))
        }
    }
}

fn effect(value: AuthEffect) -> Value {
    match value {
        AuthEffect::AwaitingCode { expires_at_ms } => {
            json!({"kind":"awaiting_code","expires_at_ms":expires_at_ms})
        }
        AuthEffect::AwaitingProfile => json!({"kind":"awaiting_profile"}),
        AuthEffect::Request(value) => request(value),
        AuthEffect::Persist(value) => candidate(&value),
    }
}

pub(super) fn failure(value: AuthError) -> Value {
    let code = match value {
        AuthError::InvalidInput => "invalid_input",
        AuthError::InvalidTransition => "invalid_transition",
        AuthError::StaleResponse => "stale_response",
        AuthError::ExhaustedSequence => "sequence_exhausted",
        AuthError::MalformedResponse => "malformed_response",
        AuthError::ResponseTooLarge => "response_too_large",
        AuthError::ChallengeExpired => "challenge_expired",
        AuthError::AccountMismatch => "account_mismatch",
        AuthError::UnknownOutcomeNeedsNewCode => "unknown_outcome_needs_new_code",
        AuthError::ReauthenticationRequired => "reauthentication_required",
        AuthError::ClockRegressed => "clock_regressed",
        AuthError::VaultBindingMismatch => "vault_binding_mismatch",
        AuthError::RateLimited { retry_at_ms } => {
            return json!({"code":"rate_limited","retry_at_ms":retry_at_ms});
        }
        AuthError::HttpRejected(status) => return json!({"code":"http_rejected","status":status}),
    };
    json!({"code":code})
}
