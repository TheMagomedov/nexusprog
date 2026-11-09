//! Authentication lifecycle for the accepted Nexus REST contract.
//!
//! Requests are effects, not network calls. The executor supplies time and must
//! keep each request ticket unchanged when returning its result. Successful
//! credentials are bound through `/users/me`, then handed to a device-only vault;
//! authentication becomes visible only after the matching vault commit receipt.
//! No transition deletes account data, drafts, history, or queued operations.

use super::profile::BoundProfileCapture;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::fmt;

const MAX_RESPONSE_BYTES: usize = 128 * 1024;
const MAX_SECRET_BYTES: usize = 16 * 1024;

#[derive(Clone, PartialEq, Eq)]
pub struct Secret(String);

impl Secret {
    pub fn new(value: String) -> Result<Self, AuthError> {
        if value.is_empty()
            || value.len() > MAX_SECRET_BYTES
            || !value.bytes().all(|byte| (0x21..=0x7e).contains(&byte))
        {
            return Err(AuthError::MalformedResponse);
        }
        Ok(Self(value))
    }

    /// Only the HTTP or vault executor should expose this value. Never log it.
    pub fn expose(&self) -> &str {
        &self.0
    }
}

impl fmt::Debug for Secret {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Secret([REDACTED])")
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TokenPair {
    pub access: Secret,
    pub refresh: Secret,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccountId(String);

impl AccountId {
    pub fn parse(value: &str) -> Result<Self, AuthError> {
        if value.len() != 36
            || !value.bytes().enumerate().all(|(index, byte)| {
                if [8, 13, 18, 23].contains(&index) {
                    byte == b'-'
                } else {
                    byte.is_ascii_hexdigit()
                }
            })
        {
            return Err(AuthError::MalformedResponse);
        }
        Ok(Self(value.to_ascii_lowercase()))
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AuthMode {
    SignIn,
    Register,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RequestKind {
    SendCode,
    VerifyCode,
    SetProfile,
    CurrentUser,
    Refresh,
    PersistLogin,
    PersistRefresh,
    PersistRefreshIntent,
    PersistRevocation,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RequestTicket {
    /// Opaque owner digest includes the executor-supplied unique instance nonce
    /// and, for a session, its immutable account identity.
    pub owner: [u8; 32],
    pub generation: u64,
    pub sequence: u64,
    pub kind: RequestKind,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HttpMethod {
    Get,
    Post,
}

/// Body and authorization are intentionally absent from Debug output.
pub struct AuthRequest {
    pub ticket: RequestTicket,
    pub method: HttpMethod,
    pub path: &'static str,
    authorization: Option<Secret>,
    body: Vec<u8>,
}

impl AuthRequest {
    pub fn body(&self) -> &[u8] {
        &self.body
    }

    pub fn bearer(&self) -> Option<&Secret> {
        self.authorization.as_ref()
    }

    fn post(ticket: RequestTicket, path: &'static str, body: Value) -> Self {
        Self {
            ticket,
            method: HttpMethod::Post,
            path,
            authorization: None,
            body: body.to_string().into_bytes(),
        }
    }
}

impl fmt::Debug for AuthRequest {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("AuthRequest")
            .field("ticket", &self.ticket)
            .field("method", &self.method)
            .field("path", &self.path)
            .field("authorization", &"[REDACTED]")
            .field("body", &"[REDACTED]")
            .finish()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AuthError {
    InvalidInput,
    InvalidTransition,
    StaleResponse,
    ExhaustedSequence,
    MalformedResponse,
    ResponseTooLarge,
    ChallengeExpired,
    AccountMismatch,
    UnknownOutcomeNeedsNewCode,
    ReauthenticationRequired,
    HttpRejected(u16),
    RateLimited { retry_at_ms: Option<u64> },
    ClockRegressed,
    VaultBindingMismatch,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AuthStage {
    Idle,
    RequestingCode,
    AwaitingCode,
    VerifyingCode,
    AwaitingProfile,
    CompletingProfile,
    LoadingCurrentUser,
    AwaitingVaultCommit,
    Authenticated,
    NeedsNewCode,
}

/// Login candidates follow a successful `/users/me` identity read. Refresh
/// candidates retain the already-bound account; they do not claim a new identity
/// read. The executor stores credentials in Keychain and acknowledges the ticket.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SessionCandidate {
    pub ticket: RequestTicket,
    pub account_id: AccountId,
    pub tokens: TokenPair,
}

#[derive(Debug)]
pub enum AuthEffect {
    AwaitingCode { expires_at_ms: Option<u64> },
    AwaitingProfile,
    Request(AuthRequest),
    Persist(SessionCandidate),
}

enum FlowState {
    Idle,
    SendingCode {
        email: String,
        mode: AuthMode,
    },
    Code {
        email: String,
        mode: AuthMode,
        expires_at_ms: Option<u64>,
    },
    Profile {
        email: String,
        credential: Secret,
        expected_id: Option<AccountId>,
        // Present only when restored from a record with a trusted same-boot
        // deadline. Preserve the evidence across owner claims and retries.
        expiry: Option<super::pending_flow::PendingDeadline>,
    },
    CurrentUser {
        email: String,
        mode: AuthMode,
        tokens: TokenPair,
        expected_id: Option<AccountId>,
        refresh_attempted: bool,
    },
    Persist(SessionCandidate),
    Authenticated(AccountId),
    NeedsNewCode {
        email: String,
        mode: AuthMode,
    },
}

pub struct AuthFlow {
    owner: [u8; 32],
    generation: u64,
    sequence: u64,
    pending: Option<RequestTicket>,
    state: FlowState,
    clock: MonotonicClock,
    cooldowns: [Option<RateLimit>; 5],
    pending_login_write: Option<VaultWrite>,
    profile_capture: Option<BoundProfileCapture>,
}

// Internal persistence hooks for the owning durable authority. They do not
// decode server responses or publish credentials.
impl AuthFlow {
    pub(crate) fn durable_owner(&self) -> [u8; 32] {
        self.owner
    }
    pub(crate) fn durable_pending(&self) -> Option<RequestTicket> {
        self.pending
    }
    pub(crate) fn durable_limits(
        &self,
        clock: super::pending_flow::TrustedBootClock,
    ) -> super::pending_flow::PendingLimits {
        use super::pending_flow::{PendingDeadline, PendingLimits, PendingRetryGate};
        let gate = |index: usize| match self.cooldowns[index] {
            None => PendingRetryGate::Open,
            Some(RateLimit { retry_at_ms: None }) => PendingRetryGate::Hold,
            Some(RateLimit {
                retry_at_ms: Some(deadline),
            }) if deadline <= clock.now_ms => PendingRetryGate::Open,
            Some(RateLimit {
                retry_at_ms: Some(deadline),
            }) => PendingRetryGate::Deadline {
                evidence: PendingDeadline {
                    boot_id: clock.boot_id,
                    observed_ms: clock.now_ms,
                    deadline_ms: deadline,
                },
            },
        };
        PendingLimits {
            send_code: gate(0),
            verify_code: gate(1),
            set_profile: gate(2),
            current_user: gate(3),
            refresh: gate(4),
        }
    }
    pub(crate) fn durable_content(
        &self,
        clock: super::pending_flow::TrustedBootClock,
    ) -> Result<super::pending_flow::PendingContent, AuthError> {
        use super::pending_flow::{PendingContent as C, PendingDeadline, PendingRecoveryReason};
        Ok(match &self.state {
            FlowState::SendingCode { email, mode } => C::FreshChallenge {
                email: email.clone(),
                mode: *mode,
            },
            FlowState::Code {
                email,
                mode,
                expires_at_ms,
            } => C::Challenge {
                email: email.clone(),
                mode: *mode,
                expiry: expires_at_ms.map(|deadline_ms| PendingDeadline {
                    boot_id: clock.boot_id,
                    observed_ms: clock.now_ms.min(deadline_ms),
                    deadline_ms,
                }),
            },
            FlowState::Profile {
                email,
                credential,
                expected_id,
                expiry,
            } => C::Enrollment {
                email: email.clone(),
                credential: credential.clone(),
                expected_id: expected_id.clone(),
                expiry: *expiry,
            },
            FlowState::CurrentUser {
                email,
                mode,
                tokens,
                expected_id,
                refresh_attempted,
            } => C::AcceptedTokens {
                email: email.clone(),
                mode: *mode,
                tokens: tokens.clone(),
                expected_id: expected_id.clone(),
                refresh_attempted: *refresh_attempted,
            },
            FlowState::NeedsNewCode { email, mode } => C::NeedsFreshCode {
                email: email.clone(),
                mode: *mode,
                reason: PendingRecoveryReason::ExplicitFreshCode,
            },
            _ => return Err(AuthError::InvalidTransition),
        })
    }
    pub(crate) fn restore_durable(
        generation: u64,
        nonce: [u8; 16],
        content: super::pending_flow::PendingContent,
        limits: super::pending_flow::PendingLimits,
        clock: super::pending_flow::TrustedBootClock,
    ) -> Result<Self, AuthError> {
        use super::pending_flow::{PendingContent as C, RetryStatus};
        let mut result = Self::new(generation, nonce);
        result.clock.now = clock.now_ms;
        result.state = match content {
            C::FreshChallenge { email, mode } | C::NeedsFreshCode { email, mode, .. } => {
                FlowState::NeedsNewCode { email, mode }
            }
            C::Challenge {
                email,
                mode,
                expiry,
            } => FlowState::Code {
                email,
                mode,
                expires_at_ms: expiry.map(|v| v.deadline_ms),
            },
            C::Enrollment {
                email,
                credential,
                expected_id,
                expiry,
            } => FlowState::Profile {
                email,
                credential,
                expected_id,
                expiry,
            },
            C::AcceptedTokens {
                email,
                mode,
                tokens,
                expected_id,
                refresh_attempted,
            } => FlowState::CurrentUser {
                email,
                mode,
                tokens,
                expected_id,
                refresh_attempted,
            },
            _ => return Err(AuthError::InvalidTransition),
        };
        for (index, gate) in [
            limits.send_code,
            limits.verify_code,
            limits.set_profile,
            limits.current_user,
            limits.refresh,
        ]
        .into_iter()
        .enumerate()
        {
            result.cooldowns[index] = match gate.classify(Some(clock)) {
                RetryStatus::Open => None,
                RetryStatus::Hold => Some(RateLimit { retry_at_ms: None }),
                RetryStatus::Wait(delay) => Some(RateLimit {
                    retry_at_ms: clock.now_ms.checked_add(delay),
                }),
            };
        }
        Ok(result)
    }
}

impl fmt::Debug for AuthFlow {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("AuthFlow")
            .field("generation", &self.generation)
            .field("stage", &self.stage())
            .finish()
    }
}

impl AuthFlow {
    /// `flow_id` is a unique nonce allocated by the platform for this flow.
    /// It must not be reused when reconstructing a different flow instance.
    pub fn new(generation: u64, flow_id: [u8; 16]) -> Self {
        Self {
            owner: ticket_owner(b"login", &flow_id, ""),
            generation,
            sequence: 0,
            pending: None,
            state: FlowState::Idle,
            clock: MonotonicClock::default(),
            cooldowns: [None; 5],
            pending_login_write: None,
            profile_capture: None,
        }
    }

    pub fn stage(&self) -> AuthStage {
        match self.pending.map(|value| value.kind) {
            Some(RequestKind::VerifyCode) => AuthStage::VerifyingCode,
            Some(RequestKind::SetProfile) => AuthStage::CompletingProfile,
            _ => match self.state {
                FlowState::Idle => AuthStage::Idle,
                FlowState::SendingCode { .. } => AuthStage::RequestingCode,
                FlowState::Code { .. } => AuthStage::AwaitingCode,
                FlowState::Profile { .. } => AuthStage::AwaitingProfile,
                FlowState::CurrentUser { .. } => AuthStage::LoadingCurrentUser,
                FlowState::Persist(_) => AuthStage::AwaitingVaultCommit,
                FlowState::Authenticated(_) => AuthStage::Authenticated,
                FlowState::NeedsNewCode { .. } => AuthStage::NeedsNewCode,
            },
        }
    }

    pub fn account_id(&self) -> Option<&AccountId> {
        match &self.state {
            FlowState::Authenticated(id) => Some(id),
            _ => None,
        }
    }

    /// Exact own login capture, available for staging before credential commit
    /// and for the same account after commit. This getter does not authorize UI.
    pub fn profile_capture(
        &self,
        credentials_ticket: RequestTicket,
    ) -> Result<&BoundProfileCapture, AuthError> {
        let capture = self
            .profile_capture
            .as_ref()
            .ok_or(AuthError::InvalidTransition)?;
        if credentials_ticket != capture.credentials_ticket()
            || credentials_ticket.owner != self.owner
            || credentials_ticket.generation != self.generation
        {
            return Err(AuthError::StaleResponse);
        }
        let account = match &self.state {
            FlowState::Persist(candidate) if candidate.ticket == credentials_ticket => {
                &candidate.account_id
            }
            FlowState::Authenticated(account) => account,
            _ => return Err(AuthError::InvalidTransition),
        };
        if account != capture.account_id() {
            return Err(AuthError::AccountMismatch);
        }
        Ok(capture)
    }

    /// Non-secret form values for the fresh-code recovery screen, not a retry
    /// instruction. The user must explicitly request another email challenge.
    pub fn recovery_context(&self) -> Option<(&str, AuthMode)> {
        match &self.state {
            FlowState::NeedsNewCode { email, mode } => Some((email, *mode)),
            _ => None,
        }
    }

    /// Explicit account switch/cancellation; the caller owns persistent data.
    pub fn invalidate(&mut self, generation: u64) -> Result<(), AuthError> {
        if generation <= self.generation {
            return Err(AuthError::InvalidInput);
        }
        self.generation = generation;
        self.sequence = 0;
        self.pending = None;
        self.state = FlowState::Idle;
        self.pending_login_write = None;
        self.profile_capture = None;
        Ok(())
    }

    pub fn send_code(&mut self, email: &str, mode: AuthMode) -> Result<AuthRequest, AuthError> {
        self.send_code_at(email, mode, self.clock.now)
    }

    pub fn send_code_at(
        &mut self,
        email: &str,
        mode: AuthMode,
        now_ms: u64,
    ) -> Result<AuthRequest, AuthError> {
        self.clock.observe(now_ms)?;
        self.check_cooldown(RequestKind::SendCode, now_ms)?;
        validate_email(email)?;
        if self.pending.is_some()
            || matches!(
                self.state,
                FlowState::Persist(_) | FlowState::Authenticated(_)
            )
        {
            return Err(AuthError::InvalidTransition);
        }
        let ticket = self.ticket(RequestKind::SendCode)?;
        self.profile_capture = None;
        self.state = FlowState::SendingCode {
            email: email.to_owned(),
            mode,
        };
        Ok(AuthRequest::post(
            ticket,
            "/send-code",
            json!({"email": email, "is_login": mode == AuthMode::SignIn}),
        ))
    }

    pub fn verify_code(
        &mut self,
        code: &str,
        device_name: Option<&str>,
        device_type: Option<&str>,
        now_ms: u64,
    ) -> Result<AuthRequest, AuthError> {
        self.clock.observe(now_ms)?;
        self.check_cooldown(RequestKind::VerifyCode, now_ms)?;
        validate_device(device_name, device_type)?;
        if code.is_empty() || code.len() > 128 || code.chars().any(char::is_control) {
            return Err(AuthError::InvalidInput);
        }
        let FlowState::Code {
            email,
            expires_at_ms,
            ..
        } = &self.state
        else {
            return Err(AuthError::InvalidTransition);
        };
        if expires_at_ms.is_some_and(|expiry| now_ms >= expiry) {
            return Err(AuthError::ChallengeExpired);
        }
        let body = json!({"email": email, "code": code,
            "device_name": device_name, "device_type": device_type});
        let ticket = self.ticket(RequestKind::VerifyCode)?;
        Ok(AuthRequest::post(ticket, "/verify-code", body))
    }

    pub fn complete_profile(
        &mut self,
        username: &str,
        display_name: &str,
        avatar_url: Option<&str>,
        device_name: Option<&str>,
        device_type: Option<&str>,
    ) -> Result<AuthRequest, AuthError> {
        self.complete_profile_at(
            username,
            display_name,
            avatar_url,
            device_name,
            device_type,
            self.clock.now,
        )
    }

    pub fn complete_profile_at(
        &mut self,
        username: &str,
        display_name: &str,
        avatar_url: Option<&str>,
        device_name: Option<&str>,
        device_type: Option<&str>,
        now_ms: u64,
    ) -> Result<AuthRequest, AuthError> {
        self.clock.observe(now_ms)?;
        self.check_cooldown(RequestKind::SetProfile, now_ms)?;
        validate_device(device_name, device_type)?;
        if !(4..=20).contains(&username.len())
            || !username
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'_')
            || !(1..=100).contains(&display_name.chars().count())
            || avatar_url.is_some_and(|value| value.chars().count() > 2_048)
        {
            return Err(AuthError::InvalidInput);
        }
        let FlowState::Profile {
            credential, expiry, ..
        } = &self.state
        else {
            return Err(AuthError::InvalidTransition);
        };
        if expiry.is_some_and(|expiry| now_ms >= expiry.deadline_ms) {
            return Err(AuthError::ChallengeExpired);
        }
        let credential = credential.clone();
        let body = json!({"temp_token": credential.expose(), "username": username,
            "display_name": display_name, "avatar_url": avatar_url,
            "device_name": device_name, "device_type": device_type});
        let ticket = self.ticket(RequestKind::SetProfile)?;
        Ok(AuthRequest::post(ticket, "/set-profile", body))
    }

    pub fn receive(
        &mut self,
        ticket: RequestTicket,
        status: u16,
        body: &[u8],
        now_ms: u64,
    ) -> Result<AuthEffect, AuthError> {
        self.receive_with_metadata(
            ticket,
            ResponseMetadata::without_retry_after(status)?,
            body,
            now_ms,
        )
    }

    pub fn receive_with_metadata(
        &mut self,
        ticket: RequestTicket,
        metadata: ResponseMetadata,
        body: &[u8],
        now_ms: u64,
    ) -> Result<AuthEffect, AuthError> {
        self.check(ticket)?;
        self.clock.observe(now_ms)?;
        let status = metadata.status;
        if status == 429 {
            self.pending = None;
            let limit = RateLimit::from_metadata(metadata, now_ms);
            self.install_cooldown(ticket.kind, limit);
            // Mutating auth endpoints have no nonacceptance/OTP reuse receipt.
            // A rate-limit status alone cannot authorize replay of a credential.
            if ticket.kind != RequestKind::CurrentUser {
                self.require_new_code(ticket.kind != RequestKind::SendCode);
                self.install_cooldown(RequestKind::SendCode, limit);
            }
            return Err(limit.error());
        }
        if status == 200
            && ticket.kind == RequestKind::SendCode
            && metadata.retry_after != RetryAfter::Absent
        {
            self.install_cooldown(
                RequestKind::SendCode,
                RateLimit::from_metadata(metadata, now_ms),
            );
        }
        if status != 200 {
            self.pending = None;
            if ticket.kind == RequestKind::CurrentUser && status == 401 {
                if let FlowState::CurrentUser {
                    tokens,
                    refresh_attempted,
                    ..
                } = &mut self.state
                {
                    if !*refresh_attempted {
                        *refresh_attempted = true;
                        let body = json!({"refresh_token": tokens.refresh.expose()});
                        let refresh = self.ticket(RequestKind::Refresh)?;
                        return Ok(AuthEffect::Request(AuthRequest::post(
                            refresh,
                            "/refresh-token",
                            body,
                        )));
                    }
                }
            }
            if status >= 500
                && matches!(
                    ticket.kind,
                    RequestKind::VerifyCode | RequestKind::SetProfile | RequestKind::Refresh
                )
            {
                self.require_new_code(true);
                return Err(AuthError::UnknownOutcomeNeedsNewCode);
            }
            if ticket.kind == RequestKind::SendCode {
                self.require_new_code(false);
            } else if (ticket.kind == RequestKind::CurrentUser && (status == 401 || status == 403))
                || ticket.kind == RequestKind::Refresh
                || (ticket.kind == RequestKind::SetProfile
                    && (status == 401
                        || status == 403
                        || (status == 409 && error_code(body) != Some("username_taken"))))
            {
                self.require_new_code(true);
            }
            return Err(AuthError::HttpRejected(status));
        }
        let result = self.accept_success(ticket, body, now_ms);
        if result.is_err() {
            self.pending = None;
            if !matches!(result, Err(AuthError::RateLimited { .. }))
                && matches!(
                    ticket.kind,
                    RequestKind::VerifyCode
                        | RequestKind::SetProfile
                        | RequestKind::SendCode
                        | RequestKind::Refresh
                )
            {
                self.require_new_code(ticket.kind != RequestKind::SendCode);
            }
        }
        result
    }

    /// A lost mutation response is never replayed with a consumed OTP or temp token.
    pub fn transport_unknown(&mut self, ticket: RequestTicket) -> Result<(), AuthError> {
        self.check(ticket)?;
        self.pending = None;
        if matches!(
            ticket.kind,
            RequestKind::VerifyCode | RequestKind::SetProfile | RequestKind::Refresh
        ) {
            self.require_new_code(true);
            return Err(AuthError::UnknownOutcomeNeedsNewCode);
        }
        if ticket.kind == RequestKind::SendCode {
            self.require_new_code(false);
        }
        Ok(())
    }

    /// A read may be retried with the same issued credentials after a lost reply.
    pub fn retry_current_user(&mut self) -> Result<AuthRequest, AuthError> {
        self.retry_current_user_at(self.clock.now)
    }

    pub fn retry_current_user_at(&mut self, now_ms: u64) -> Result<AuthRequest, AuthError> {
        self.clock.observe(now_ms)?;
        self.check_cooldown(RequestKind::CurrentUser, now_ms)?;
        let FlowState::CurrentUser { tokens, .. } = &self.state else {
            return Err(AuthError::InvalidTransition);
        };
        let token = tokens.access.clone();
        let ticket = self.ticket(RequestKind::CurrentUser)?;
        Ok(AuthRequest {
            ticket,
            method: HttpMethod::Get,
            path: "/users/me",
            authorization: Some(token),
            body: Vec::new(),
        })
    }

    /// Freeze the candidate to one account-scoped compare-and-swap revision.
    /// Repeated calls may retry this same write, but cannot silently change it.
    pub fn prepare_credentials_write(
        &mut self,
        expected_revision: u64,
    ) -> Result<VaultWrite, AuthError> {
        let candidate = self
            .pending_credentials()
            .ok_or(AuthError::InvalidTransition)?;
        if let Some(write) = &self.pending_login_write {
            if write.expected_revision != expected_revision {
                return Err(AuthError::VaultBindingMismatch);
            }
            return Ok(write.clone());
        }
        let revision = expected_revision
            .checked_add(1)
            .ok_or(AuthError::ExhaustedSequence)?;
        let record = VaultRecord::from_candidate(&candidate, revision)?;
        let write = VaultWrite {
            ticket: candidate.ticket,
            expected_revision,
            record,
        };
        self.pending_login_write = Some(write.clone());
        Ok(write)
    }

    /// Production vault receipt: verify the actual readback against the already
    /// prepared write before making this login visible. Never prepare implicitly.
    pub fn credentials_vault_readback_committed(
        &mut self,
        ticket: RequestTicket,
        revision: u64,
        committed_bytes: &[u8],
    ) -> Result<AccountId, AuthError> {
        let write = self
            .pending_login_write
            .as_ref()
            .ok_or(AuthError::InvalidTransition)?;
        if write.ticket != ticket
            || write.record.revision != revision
            || ticket.generation != self.generation
        {
            return Err(AuthError::StaleResponse);
        }
        write.verify_committed(committed_bytes)?;
        self.credentials_vault_committed(ticket, revision)
    }

    pub fn credentials_vault_committed(
        &mut self,
        ticket: RequestTicket,
        revision: u64,
    ) -> Result<AccountId, AuthError> {
        let write = self
            .pending_login_write
            .as_ref()
            .ok_or(AuthError::InvalidTransition)?;
        if write.ticket != ticket || write.record.revision != revision {
            return Err(AuthError::StaleResponse);
        }
        self.credentials_committed(ticket)
    }

    /// Repeating a failed vault write returns the identical candidate and never
    /// repeats OTP verification, profile creation, or a network mutation.
    pub fn pending_credentials(&self) -> Option<SessionCandidate> {
        match &self.state {
            FlowState::Persist(candidate) => Some(candidate.clone()),
            _ => None,
        }
    }

    pub fn credentials_write_failed(
        &self,
        ticket: RequestTicket,
    ) -> Result<SessionCandidate, AuthError> {
        let candidate = self
            .pending_credentials()
            .ok_or(AuthError::InvalidTransition)?;
        if candidate.ticket != ticket || ticket.generation != self.generation {
            return Err(AuthError::StaleResponse);
        }
        Ok(candidate)
    }

    fn check_cooldown(&self, kind: RequestKind, now_ms: u64) -> Result<(), AuthError> {
        if let Some(limit) = cooldown_index(kind).and_then(|index| self.cooldowns[index]) {
            limit.check(now_ms)?;
        }
        Ok(())
    }

    fn install_cooldown(&mut self, kind: RequestKind, limit: RateLimit) {
        if let Some(index) = cooldown_index(kind) {
            self.cooldowns[index] =
                Some(self.cooldowns[index].map_or(limit, |old| old.merge(limit)));
        }
    }

    pub fn credentials_committed(&mut self, ticket: RequestTicket) -> Result<AccountId, AuthError> {
        let FlowState::Persist(candidate) = &self.state else {
            return Err(AuthError::InvalidTransition);
        };
        if candidate.ticket != ticket || ticket.generation != self.generation {
            return Err(AuthError::StaleResponse);
        }
        let id = candidate.account_id.clone();
        self.state = FlowState::Authenticated(id.clone());
        self.pending_login_write = None;
        Ok(id)
    }

    fn ticket(&mut self, kind: RequestKind) -> Result<RequestTicket, AuthError> {
        if self.pending.is_some() {
            return Err(AuthError::InvalidTransition);
        }
        self.sequence = self
            .sequence
            .checked_add(1)
            .ok_or(AuthError::ExhaustedSequence)?;
        let ticket = RequestTicket {
            owner: self.owner,
            generation: self.generation,
            sequence: self.sequence,
            kind,
        };
        self.pending = Some(ticket);
        Ok(ticket)
    }

    fn check(&self, ticket: RequestTicket) -> Result<(), AuthError> {
        if ticket.generation != self.generation || self.pending != Some(ticket) {
            return Err(AuthError::StaleResponse);
        }
        Ok(())
    }

    fn require_new_code(&mut self, recover_session: bool) {
        let source = match &self.state {
            FlowState::SendingCode { email, mode }
            | FlowState::Code { email, mode, .. }
            | FlowState::CurrentUser { email, mode, .. }
            | FlowState::NeedsNewCode { email, mode } => Some((email.clone(), *mode)),
            FlowState::Profile { email, .. } => Some((email.clone(), AuthMode::SignIn)),
            _ => None,
        };
        if let Some((email, mode)) = source {
            self.state = FlowState::NeedsNewCode {
                email,
                mode: if recover_session {
                    AuthMode::SignIn
                } else {
                    mode
                },
            };
        }
    }

    fn accept_success(
        &mut self,
        ticket: RequestTicket,
        body: &[u8],
        now_ms: u64,
    ) -> Result<AuthEffect, AuthError> {
        match ticket.kind {
            RequestKind::SendCode => {
                #[derive(Deserialize)]
                struct Sent {
                    ttl: Option<u64>,
                }
                let response: Sent = decode(body)?;
                let expires_at_ms = response
                    .ttl
                    .map(|ttl| {
                        if ttl == 0 || ttl > 86_400 {
                            return Err(AuthError::MalformedResponse);
                        }
                        now_ms
                            .checked_add(ttl * 1_000)
                            .ok_or(AuthError::MalformedResponse)
                    })
                    .transpose()?;
                let FlowState::SendingCode { email, mode } = &self.state else {
                    return Err(AuthError::InvalidTransition);
                };
                self.state = FlowState::Code {
                    email: email.clone(),
                    mode: *mode,
                    expires_at_ms,
                };
                self.pending = None;
                Ok(AuthEffect::AwaitingCode { expires_at_ms })
            }
            RequestKind::VerifyCode => {
                let FlowState::Code { email, mode, .. } = &self.state else {
                    return Err(AuthError::InvalidTransition);
                };
                let email = email.clone();
                let mode = *mode;
                let response = decode_verification(body)?;
                self.pending = None;
                match response {
                    Verification::Profile {
                        credential,
                        expected_id,
                    } => {
                        self.state = FlowState::Profile {
                            email,
                            credential,
                            expected_id,
                            expiry: None,
                        };
                        Ok(AuthEffect::AwaitingProfile)
                    }
                    Verification::Session {
                        tokens,
                        expected_id,
                    } => {
                        self.state = FlowState::CurrentUser {
                            email,
                            mode,
                            tokens,
                            expected_id,
                            refresh_attempted: false,
                        };
                        Ok(AuthEffect::Request(self.retry_current_user()?))
                    }
                }
            }
            RequestKind::SetProfile => {
                let FlowState::Profile {
                    email, expected_id, ..
                } = &self.state
                else {
                    return Err(AuthError::InvalidTransition);
                };
                let email = email.clone();
                let old_id = expected_id.clone();
                let (tokens, expected_id) = decode_tokens(body)?;
                if old_id.is_some() && expected_id.is_some() && old_id != expected_id {
                    return Err(AuthError::AccountMismatch);
                }
                self.pending = None;
                self.state = FlowState::CurrentUser {
                    email,
                    mode: AuthMode::SignIn,
                    tokens,
                    expected_id: expected_id.or(old_id),
                    refresh_attempted: false,
                };
                Ok(AuthEffect::Request(self.retry_current_user()?))
            }
            RequestKind::Refresh => {
                let (fresh, fresh_id) = decode_tokens(body)?;
                let FlowState::CurrentUser {
                    tokens,
                    expected_id,
                    refresh_attempted,
                    ..
                } = &mut self.state
                else {
                    return Err(AuthError::InvalidTransition);
                };
                if expected_id.is_some() && fresh_id.is_some() && *expected_id != fresh_id {
                    return Err(AuthError::AccountMismatch);
                }
                if expected_id.is_none() {
                    *expected_id = fresh_id;
                }
                *tokens = fresh;
                *refresh_attempted = true;
                self.pending = None;
                Ok(AuthEffect::Request(self.retry_current_user()?))
            }
            RequestKind::CurrentUser => {
                #[derive(Deserialize)]
                struct User {
                    id: String,
                }
                let response: User = decode(body)?;
                let account_id = AccountId::parse(&response.id)?;
                let FlowState::CurrentUser {
                    tokens,
                    expected_id,
                    ..
                } = &self.state
                else {
                    return Err(AuthError::InvalidTransition);
                };
                if expected_id.as_ref().is_some_and(|id| *id != account_id) {
                    return Err(AuthError::AccountMismatch);
                }
                let candidate = SessionCandidate {
                    ticket: RequestTicket {
                        kind: RequestKind::PersistLogin,
                        ..ticket
                    },
                    account_id,
                    tokens: tokens.clone(),
                };
                let profile_capture = BoundProfileCapture::new(
                    ticket,
                    candidate.ticket,
                    candidate.account_id.clone(),
                    body,
                );
                self.pending = None;
                self.profile_capture = Some(profile_capture);
                self.state = FlowState::Persist(candidate.clone());
                Ok(AuthEffect::Persist(candidate))
            }
            _ => Err(AuthError::InvalidTransition),
        }
    }
}

pub enum RefreshStart {
    Request(AuthRequest),
    InFlight(RequestTicket),
}

/// In-memory transition engine; platform executors must use `DurableAuthSession`
/// to ensure write-ahead persistence. Refresh ownership is account- and generation-specific. No automatic replay
/// after an unknown rotation outcome; cached account data belongs to other stores.
pub struct AuthSession {
    owner: [u8; 32],
    account_id: AccountId,
    generation: u64,
    sequence: u64,
    tokens: Option<TokenPair>,
    pending: Option<RequestTicket>,
    staged: Option<SessionCandidate>,
    needs_authentication: bool,
}

impl AuthSession {
    /// `session_instance_id` is a unique platform nonce. Account identity is
    /// independently included, so different accounts cannot share tickets even
    /// when their supplied nonce, generation and sequence happen to coincide.
    pub fn new(
        account_id: AccountId,
        generation: u64,
        session_instance_id: [u8; 16],
        tokens: TokenPair,
    ) -> Self {
        Self {
            owner: ticket_owner(b"session", &session_instance_id, account_id.as_str()),
            account_id,
            generation,
            sequence: 0,
            tokens: Some(tokens),
            pending: None,
            staged: None,
            needs_authentication: false,
        }
    }

    pub fn access_token(&self) -> Option<&Secret> {
        if self.needs_authentication {
            None
        } else {
            self.tokens.as_ref().map(|tokens| &tokens.access)
        }
    }

    pub fn begin_refresh(&mut self) -> Result<RefreshStart, AuthError> {
        if self.needs_authentication {
            return Err(AuthError::ReauthenticationRequired);
        }
        if let Some(ticket) = self.pending {
            return Ok(RefreshStart::InFlight(ticket));
        }
        if let Some(candidate) = &self.staged {
            return Ok(RefreshStart::InFlight(candidate.ticket));
        }
        let tokens = self
            .tokens
            .as_ref()
            .ok_or(AuthError::ReauthenticationRequired)?;
        self.sequence = self
            .sequence
            .checked_add(1)
            .ok_or(AuthError::ExhaustedSequence)?;
        let ticket = RequestTicket {
            owner: self.owner,
            generation: self.generation,
            sequence: self.sequence,
            kind: RequestKind::Refresh,
        };
        let request = AuthRequest::post(
            ticket,
            "/refresh-token",
            json!({"refresh_token": tokens.refresh.expose()}),
        );
        self.pending = Some(ticket);
        Ok(RefreshStart::Request(request))
    }

    pub fn receive_refresh(
        &mut self,
        ticket: RequestTicket,
        status: u16,
        body: &[u8],
    ) -> Result<SessionCandidate, AuthError> {
        self.check(ticket)?;
        if status != 200 {
            self.pending = None;
            self.needs_authentication = true;
            if status == 401 || status == 403 {
                self.tokens = None;
            }
            return Err(AuthError::HttpRejected(status));
        }
        let decoded = decode_tokens(body);
        let (tokens, expected_id) = match decoded {
            Ok(value) => value,
            Err(error) => {
                self.pending = None;
                self.needs_authentication = true;
                return Err(error);
            }
        };
        if expected_id
            .as_ref()
            .is_some_and(|id| *id != self.account_id)
        {
            self.pending = None;
            self.needs_authentication = true;
            return Err(AuthError::AccountMismatch);
        }
        let candidate = SessionCandidate {
            ticket: RequestTicket {
                kind: RequestKind::PersistRefresh,
                ..ticket
            },
            account_id: self.account_id.clone(),
            tokens,
        };
        self.pending = None;
        self.staged = Some(candidate.clone());
        Ok(candidate)
    }

    pub fn credentials_committed(&mut self, ticket: RequestTicket) -> Result<(), AuthError> {
        let Some(candidate) = &self.staged else {
            return Err(AuthError::InvalidTransition);
        };
        if candidate.ticket != ticket || ticket.generation != self.generation {
            return Err(AuthError::StaleResponse);
        }
        self.tokens = self.staged.take().map(|candidate| candidate.tokens);
        Ok(())
    }

    pub fn transport_unknown(&mut self, ticket: RequestTicket) -> Result<(), AuthError> {
        self.check(ticket)?;
        self.pending = None;
        self.needs_authentication = true;
        Ok(())
    }

    /// Reject/revoke is terminal for this session. It never deletes local data.
    pub fn invalidate(&mut self, new_generation: u64) -> Result<(), AuthError> {
        if new_generation <= self.generation {
            return Err(AuthError::InvalidInput);
        }
        self.generation = new_generation;
        self.tokens = None;
        self.pending = None;
        self.staged = None;
        self.needs_authentication = true;
        Ok(())
    }

    fn check(&self, ticket: RequestTicket) -> Result<(), AuthError> {
        if ticket.generation != self.generation || self.pending != Some(ticket) {
            return Err(AuthError::StaleResponse);
        }
        Ok(())
    }
}

fn decode<T: for<'de> Deserialize<'de>>(bytes: &[u8]) -> Result<T, AuthError> {
    if bytes.len() > MAX_RESPONSE_BYTES {
        return Err(AuthError::ResponseTooLarge);
    }
    serde_json::from_slice(bytes).map_err(|_| AuthError::MalformedResponse)
}

fn ticket_owner(domain: &[u8], nonce: &[u8; 16], account: &str) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(b"nexus.auth.request-owner.v1\0");
    hasher.update(domain);
    hasher.update([0]);
    hasher.update(nonce);
    hasher.update(account.as_bytes());
    hasher.finalize().into()
}

/// Only exact recognized codes influence auth recovery; raw server detail is
/// never displayed or logged. Legacy detail strings and code objects coexist.
fn error_code(body: &[u8]) -> Option<&'static str> {
    if body.len() > MAX_RESPONSE_BYTES {
        return None;
    }
    #[derive(Deserialize)]
    #[serde(untagged)]
    enum Detail {
        Code(String),
        Object { code: Option<String> },
    }
    #[derive(Deserialize)]
    struct Problem {
        code: Option<String>,
        detail: Option<Detail>,
    }
    let object: Problem = serde_json::from_slice(body).ok()?;
    let detail = match object.detail {
        Some(Detail::Code(code)) => Some(code),
        Some(Detail::Object { code }) => code,
        None => None,
    };
    if object.code.is_some() && detail.is_some() && object.code != detail {
        return None;
    }
    match object.code.or(detail)?.as_str() {
        "username_taken" => Some("username_taken"),
        "registration_already_completed" => Some("registration_already_completed"),
        _ => None,
    }
}

enum Verification {
    Profile {
        credential: Secret,
        expected_id: Option<AccountId>,
    },
    Session {
        tokens: TokenPair,
        expected_id: Option<AccountId>,
    },
}

#[derive(Deserialize)]
struct TokenFields {
    access_token: Option<String>,
    refresh_token: Option<String>,
    temp_token: Option<String>,
    user_id: Option<String>,
}

fn decode_verification(bytes: &[u8]) -> Result<Verification, AuthError> {
    #[derive(Deserialize)]
    struct Response {
        is_new: bool,
        access_token: Option<String>,
        refresh_token: Option<String>,
        temp_token: Option<String>,
        user_id: Option<String>,
    }
    let response: Response = decode(bytes)?;
    let expected_id = response
        .user_id
        .as_deref()
        .map(AccountId::parse)
        .transpose()?;
    if response.is_new {
        if response.access_token.is_some() || response.refresh_token.is_some() {
            return Err(AuthError::MalformedResponse);
        }
        let credential = Secret::new(response.temp_token.ok_or(AuthError::MalformedResponse)?)?;
        Ok(Verification::Profile {
            credential,
            expected_id,
        })
    } else {
        if response.temp_token.is_some() {
            return Err(AuthError::MalformedResponse);
        }
        let tokens = TokenPair {
            access: Secret::new(response.access_token.ok_or(AuthError::MalformedResponse)?)?,
            refresh: Secret::new(response.refresh_token.ok_or(AuthError::MalformedResponse)?)?,
        };
        Ok(Verification::Session {
            tokens,
            expected_id,
        })
    }
}

fn decode_tokens(bytes: &[u8]) -> Result<(TokenPair, Option<AccountId>), AuthError> {
    let response: TokenFields = decode(bytes)?;
    if response.temp_token.is_some() {
        return Err(AuthError::MalformedResponse);
    }
    let tokens = TokenPair {
        access: Secret::new(response.access_token.ok_or(AuthError::MalformedResponse)?)?,
        refresh: Secret::new(response.refresh_token.ok_or(AuthError::MalformedResponse)?)?,
    };
    Ok((
        tokens,
        response
            .user_id
            .as_deref()
            .map(AccountId::parse)
            .transpose()?,
    ))
}

fn validate_email(value: &str) -> Result<(), AuthError> {
    let parts: Vec<_> = value.split('@').collect();
    if value.len() > 254
        || parts.len() != 2
        || parts.iter().any(|part| part.is_empty())
        || value.chars().any(|c| c.is_control() || c.is_whitespace())
    {
        return Err(AuthError::InvalidInput);
    }
    Ok(())
}

fn validate_device(name: Option<&str>, kind: Option<&str>) -> Result<(), AuthError> {
    if name.is_some_and(|v| !(1..=100).contains(&v.chars().count()))
        || kind.is_some_and(|v| v.chars().count() > 20)
    {
        return Err(AuthError::InvalidInput);
    }
    Ok(())
}

/// Parsed HTTP metadata. Retry-After values never enter diagnostics or logs.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ResponseMetadata {
    pub status: u16,
    pub retry_after: RetryAfter,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RetryAfter {
    Absent,
    DelayMillis(u64),
    /// Invalid, conflicting, excessive, or absolute-date values without a clock
    /// cannot authorize an earlier retry. The executor must resolve the hold.
    Unusable,
}

impl ResponseMetadata {
    pub fn without_retry_after(status: u16) -> Result<Self, AuthError> {
        Self::from_retry_after(status, &[], None)
    }

    /// Accepts one bounded delta-seconds or IMF-fixdate field. A duplicate field,
    /// even with identical text, is ambiguous. No header contents are retained.
    pub fn from_retry_after(
        status: u16,
        values: &[&str],
        received_unix_ms: Option<u64>,
    ) -> Result<Self, AuthError> {
        if !(100..=599).contains(&status) {
            return Err(AuthError::InvalidInput);
        }
        let retry_after = match values {
            [] => RetryAfter::Absent,
            [value] if value.len() <= 128 && value.bytes().all(|b| (0x20..=0x7e).contains(&b)) => {
                let value = value.trim_matches(' ');
                let delay = if !value.is_empty() && value.bytes().all(|b| b.is_ascii_digit()) {
                    value.parse::<u64>().ok().and_then(|v| v.checked_mul(1_000))
                } else {
                    http_date_unix_ms(value)
                        .zip(received_unix_ms)
                        .map(|(date, now)| date.saturating_sub(now))
                };
                delay.map_or(RetryAfter::Unusable, RetryAfter::DelayMillis)
            }
            _ => RetryAfter::Unusable,
        };
        Ok(Self {
            status,
            retry_after,
        })
    }
}

#[derive(Default)]
struct MonotonicClock {
    now: u64,
}
impl MonotonicClock {
    fn observe(&mut self, now: u64) -> Result<(), AuthError> {
        if now < self.now {
            return Err(AuthError::ClockRegressed);
        }
        self.now = now;
        Ok(())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct RateLimit {
    retry_at_ms: Option<u64>,
}
impl RateLimit {
    fn from_metadata(metadata: ResponseMetadata, now_ms: u64) -> Self {
        // One second is a local anti-spin policy when the service supplies no
        // delay. It is not an assertion about server acceptance or token reuse.
        let delay = match metadata.retry_after {
            RetryAfter::Absent => Some(1_000),
            RetryAfter::DelayMillis(delay) => Some(delay),
            RetryAfter::Unusable => None,
        };
        Self {
            retry_at_ms: delay.and_then(|delay| now_ms.checked_add(delay)),
        }
    }
    fn error(self) -> AuthError {
        AuthError::RateLimited {
            retry_at_ms: self.retry_at_ms,
        }
    }
    fn check(self, now_ms: u64) -> Result<(), AuthError> {
        if self.retry_at_ms.is_some_and(|deadline| now_ms >= deadline) {
            Ok(())
        } else {
            Err(self.error())
        }
    }
    fn merge(self, other: Self) -> Self {
        Self {
            retry_at_ms: self
                .retry_at_ms
                .zip(other.retry_at_ms)
                .map(|(a, b)| a.max(b)),
        }
    }
}

fn cooldown_index(kind: RequestKind) -> Option<usize> {
    match kind {
        RequestKind::SendCode => Some(0),
        RequestKind::VerifyCode => Some(1),
        RequestKind::SetProfile => Some(2),
        RequestKind::CurrentUser => Some(3),
        RequestKind::Refresh => Some(4),
        _ => None,
    }
}

fn http_date_unix_ms(value: &str) -> Option<u64> {
    let b = value.as_bytes();
    if b.len() != 29
        || &b[3..5] != b", "
        || b[7] != b' '
        || b[11] != b' '
        || b[16] != b' '
        || b[19] != b':'
        || b[22] != b':'
        || &b[25..] != b" GMT"
    {
        return None;
    }
    let decimal = |range: std::ops::Range<usize>| -> Option<u64> {
        let slice = &b[range];
        if !slice.iter().all(u8::is_ascii_digit) {
            return None;
        }
        std::str::from_utf8(slice).ok()?.parse().ok()
    };
    let day = decimal(5..7)?;
    let year = decimal(12..16)?;
    let hour = decimal(17..19)?;
    let minute = decimal(20..22)?;
    let second = decimal(23..25)?;
    let months: [&[u8]; 12] = [
        b"Jan", b"Feb", b"Mar", b"Apr", b"May", b"Jun", b"Jul", b"Aug", b"Sep", b"Oct", b"Nov",
        b"Dec",
    ];
    let month = months.iter().position(|month| *month == &b[8..11])?;
    if !(1970..=9999).contains(&year) || hour > 23 || minute > 59 || second > 59 {
        return None;
    }
    let leap = |y: u64| y % 4 == 0 && (y % 100 != 0 || y % 400 == 0);
    let lengths = [
        31,
        if leap(year) { 29 } else { 28 },
        31,
        30,
        31,
        30,
        31,
        31,
        30,
        31,
        30,
        31,
    ];
    if day == 0 || day > lengths[month] {
        return None;
    }
    let leap_count = |y: u64| y / 4 - y / 100 + y / 400;
    let days = (year - 1970) * 365 + leap_count(year - 1) - leap_count(1969)
        + lengths[..month].iter().sum::<u64>()
        + day
        - 1;
    let weekdays: [&[u8]; 7] = [b"Sun", b"Mon", b"Tue", b"Wed", b"Thu", b"Fri", b"Sat"];
    if weekdays[((days + 4) % 7) as usize] != &b[..3] {
        return None;
    }
    Some((days * 86_400 + hour * 3_600 + minute * 60 + second) * 1_000)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum VaultState {
    Ready,
    RotationPending,
    Revoked,
}

/// Account- and server-bound secure storage record. Encode only for a device-only
/// credential vault. Never write these bytes to account databases or diagnostics.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VaultRecord {
    write_ticket: RequestTicket,
    write_id: String,
    account_id: AccountId,
    revision: u64,
    state: VaultState,
    tokens: Option<TokenPair>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct VaultWire {
    version: u8,
    write_ticket: RequestTicket,
    write_id: String,
    server: String,
    contract: String,
    account_id: String,
    revision: u64,
    state: VaultState,
    access_token: Option<String>,
    refresh_token: Option<String>,
}

impl VaultRecord {
    /// Build after a login candidate has passed the account identity read. The
    /// caller chooses a strictly increasing revision and atomically commits it.
    pub fn from_candidate(candidate: &SessionCandidate, revision: u64) -> Result<Self, AuthError> {
        if revision == 0 || candidate.ticket.kind != RequestKind::PersistLogin {
            return Err(AuthError::InvalidInput);
        }
        Self::bound(
            candidate.ticket,
            candidate.account_id.clone(),
            revision,
            VaultState::Ready,
            Some(candidate.tokens.clone()),
        )
    }
    pub fn write_id(&self) -> &str {
        &self.write_id
    }
    pub fn write_ticket(&self) -> RequestTicket {
        self.write_ticket
    }
    pub fn account_id(&self) -> &AccountId {
        &self.account_id
    }
    pub fn revision(&self) -> u64 {
        self.revision
    }
    pub fn state(&self) -> VaultState {
        self.state
    }
    pub fn encode_for_vault(&self) -> Result<Vec<u8>, AuthError> {
        let wire = VaultWire {
            version: 1,
            write_ticket: self.write_ticket,
            write_id: self.write_id.clone(),
            server: super::REST_BASE_URL.to_owned(),
            contract: super::CONTRACT_ID.to_owned(),
            account_id: self.account_id.as_str().to_owned(),
            revision: self.revision,
            state: self.state,
            access_token: self.tokens.as_ref().map(|v| v.access.expose().to_owned()),
            refresh_token: self.tokens.as_ref().map(|v| v.refresh.expose().to_owned()),
        };
        serde_json::to_vec(&wire).map_err(|_| AuthError::MalformedResponse)
    }
    pub(crate) fn decode_bound(
        bytes: &[u8],
        expected_account: &AccountId,
        expected_revision: u64,
    ) -> Result<Self, AuthError> {
        let wire: VaultWire = decode(bytes)?;
        let account_id = AccountId::parse(&wire.account_id)?;
        if wire.version != 1
            || wire.server != super::REST_BASE_URL
            || wire.contract != super::CONTRACT_ID
            || account_id != *expected_account
            || wire.revision == 0
            || wire.revision != expected_revision
        {
            return Err(AuthError::VaultBindingMismatch);
        }
        let tokens = match (wire.access_token, wire.refresh_token, wire.state) {
            (Some(access), Some(refresh), VaultState::Ready | VaultState::RotationPending) => {
                Some(TokenPair {
                    access: Secret::new(access)?,
                    refresh: Secret::new(refresh)?,
                })
            }
            (None, None, VaultState::Revoked) => None,
            _ => return Err(AuthError::MalformedResponse),
        };
        let record = Self::bound(
            wire.write_ticket,
            account_id,
            wire.revision,
            wire.state,
            tokens,
        )?;
        if record.write_id != wire.write_id {
            return Err(AuthError::VaultBindingMismatch);
        }
        Ok(record)
    }
    fn successor(
        &self,
        state: VaultState,
        tokens: Option<TokenPair>,
        ticket: RequestTicket,
    ) -> Result<Self, AuthError> {
        Self::bound(
            ticket,
            self.account_id.clone(),
            self.revision
                .checked_add(1)
                .ok_or(AuthError::ExhaustedSequence)?,
            state,
            tokens,
        )
    }
    fn bound(
        ticket: RequestTicket,
        account_id: AccountId,
        revision: u64,
        state: VaultState,
        tokens: Option<TokenPair>,
    ) -> Result<Self, AuthError> {
        let valid = matches!(
            (state, ticket.kind),
            (
                VaultState::Ready,
                RequestKind::PersistLogin | RequestKind::PersistRefresh
            ) | (
                VaultState::RotationPending,
                RequestKind::PersistRefreshIntent
            ) | (VaultState::Revoked, RequestKind::PersistRevocation)
        );
        if !valid || ticket.sequence == 0 || revision == 0 {
            return Err(AuthError::VaultBindingMismatch);
        }
        let write_id = vault_write_identity(ticket, &account_id, revision, state, tokens.as_ref());
        Ok(Self {
            write_ticket: ticket,
            write_id,
            account_id,
            revision,
            state,
            tokens,
        })
    }
}

// Durable receipt identity includes origin and content. In particular, two
// processes restoring the same account/revision cannot acknowledge each other's
// identical-looking RotationPending writes and both dispatch the old refresh.
fn vault_write_identity(
    ticket: RequestTicket,
    account: &AccountId,
    revision: u64,
    state: VaultState,
    tokens: Option<&TokenPair>,
) -> String {
    let mut hash = Sha256::new();
    hash.update(b"nexus.auth.vault-write.v1\0");
    hash.update(super::REST_BASE_URL.as_bytes());
    hash.update([0]);
    hash.update(super::CONTRACT_ID.as_bytes());
    hash.update([0]);
    hash.update(ticket.owner);
    hash.update(ticket.generation.to_be_bytes());
    hash.update(ticket.sequence.to_be_bytes());
    hash.update([match ticket.kind {
        RequestKind::PersistLogin => 1,
        RequestKind::PersistRefresh => 2,
        RequestKind::PersistRefreshIntent => 3,
        RequestKind::PersistRevocation => 4,
        _ => 0,
    }]);
    hash.update(account.as_str().as_bytes());
    hash.update(revision.to_be_bytes());
    hash.update([match state {
        VaultState::Ready => 1,
        VaultState::RotationPending => 2,
        VaultState::Revoked => 3,
    }]);
    if let Some(pair) = tokens {
        for secret in [&pair.access, &pair.refresh] {
            hash.update((secret.expose().len() as u64).to_be_bytes());
            hash.update(secret.expose().as_bytes());
        }
    }
    hash.finalize()
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

/// The vault must atomically compare account + server namespace + revision before
/// replacement. A receipt certifies that exact write, not merely enqueueing it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VaultWrite {
    pub ticket: RequestTicket,
    pub expected_revision: u64,
    pub record: VaultRecord,
}

impl VaultWrite {
    /// Resolve an uncertain OS commit only against this exact durable write.
    /// A different session's record at the same revision is not our receipt.
    pub fn verify_committed(&self, vault_bytes: &[u8]) -> Result<(), AuthError> {
        let actual = VaultRecord::decode_bound(
            vault_bytes,
            self.record.account_id(),
            self.record.revision(),
        )?;
        if actual != self.record
            || actual.write_ticket != self.ticket
            || self.expected_revision.checked_add(1) != Some(actual.revision)
        {
            return Err(AuthError::VaultBindingMismatch);
        }
        Ok(())
    }
}

#[derive(Debug)]
pub enum DurableSessionEffect {
    Persist(VaultWrite),
    Request(AuthRequest),
    InFlight(RequestTicket),
    Ready,
    ReauthenticationRequired,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DurableSessionStage {
    Ready,
    AwaitingIntentCommit,
    Refreshing,
    AwaitingCredentialsCommit,
    AwaitingRevocationCommit,
    NeedsAuthentication,
}

enum AfterVaultCommit {
    Send(AuthRequest),
    Credentials(RequestTicket),
    Revoked,
}
struct PendingVault {
    write: VaultWrite,
    after: AfterVaultCommit,
}

/// Production refresh executor API. A rotation marker is durable BEFORE the
/// request leaves Rust. A lost reply, including a 429 with no nonacceptance proof,
/// never clears that marker. Restoring it requires fresh sign-in, not old-token
/// replay. Account history, drafts and outbox are never erased by this module.
pub struct DurableAuthSession {
    inner: AuthSession,
    record: VaultRecord,
    pending_vault: Option<PendingVault>,
    clock: MonotonicClock,
    cooldown: Option<RateLimit>,
    revocation_requested: bool,
}

impl fmt::Debug for DurableAuthSession {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("DurableAuthSession")
            .field("account_id", self.account_id())
            .field("revision", &self.revision())
            .field("stage", &self.stage())
            .finish()
    }
}

impl DurableAuthSession {
    /// The expected binding/revision comes from the vault key and its committed
    /// revision, not from untrusted JSON. Allocate a NEW instance nonce each time.
    pub fn restore(
        expected_account: AccountId,
        expected_revision: u64,
        generation: u64,
        instance_nonce: [u8; 16],
        vault_bytes: &[u8],
        now_ms: u64,
    ) -> Result<Self, AuthError> {
        let record = VaultRecord::decode_bound(vault_bytes, &expected_account, expected_revision)?;
        let inner = AuthSession {
            owner: ticket_owner(b"session", &instance_nonce, expected_account.as_str()),
            account_id: expected_account,
            generation,
            sequence: 0,
            tokens: record.tokens.clone(),
            pending: None,
            staged: None,
            needs_authentication: record.state != VaultState::Ready,
        };
        let revocation_requested = record.state == VaultState::Revoked;
        Ok(Self {
            inner,
            record,
            pending_vault: None,
            clock: MonotonicClock { now: now_ms },
            cooldown: None,
            revocation_requested,
        })
    }
    pub fn account_id(&self) -> &AccountId {
        &self.inner.account_id
    }
    pub fn revision(&self) -> u64 {
        self.record.revision
    }
    pub fn access_token(&self) -> Option<&Secret> {
        self.inner.access_token()
    }
    pub fn needs_authentication(&self) -> bool {
        self.inner.needs_authentication
    }
    pub fn stage(&self) -> DurableSessionStage {
        if let Some(pending) = &self.pending_vault {
            return match pending.after {
                AfterVaultCommit::Send(_) => DurableSessionStage::AwaitingIntentCommit,
                AfterVaultCommit::Credentials(_) => DurableSessionStage::AwaitingCredentialsCommit,
                AfterVaultCommit::Revoked => DurableSessionStage::AwaitingRevocationCommit,
            };
        }
        if self.inner.needs_authentication {
            DurableSessionStage::NeedsAuthentication
        } else if self.inner.pending.is_some() {
            DurableSessionStage::Refreshing
        } else {
            DurableSessionStage::Ready
        }
    }
    pub fn pending_vault_write(&self) -> Option<VaultWrite> {
        self.pending_vault.as_ref().map(|v| v.write.clone())
    }
    /// Failure before the intent receipt cannot have sent HTTP: Rust still owns
    /// the request. Retrying this exact candidate is safe and does not rotate.
    pub fn vault_write_failed(&self, ticket: RequestTicket) -> Result<VaultWrite, AuthError> {
        let pending = self
            .pending_vault
            .as_ref()
            .ok_or(AuthError::InvalidTransition)?;
        if pending.write.ticket != ticket || ticket.generation != self.inner.generation {
            return Err(AuthError::StaleResponse);
        }
        Ok(pending.write.clone())
    }
    pub fn begin_refresh(&mut self, now_ms: u64) -> Result<DurableSessionEffect, AuthError> {
        self.clock.observe(now_ms)?;
        if let Some(pending) = &self.pending_vault {
            return Ok(DurableSessionEffect::InFlight(pending.write.ticket));
        }
        if let Some(limit) = self.cooldown {
            limit.check(now_ms)?;
        }
        // Reserve room for both marker and terminal record before sending HTTP.
        self.record
            .revision
            .checked_add(2)
            .ok_or(AuthError::ExhaustedSequence)?;
        match self.inner.begin_refresh()? {
            RefreshStart::InFlight(ticket) => Ok(DurableSessionEffect::InFlight(ticket)),
            RefreshStart::Request(request) => {
                let ticket = RequestTicket {
                    kind: RequestKind::PersistRefreshIntent,
                    ..request.ticket
                };
                let record = self.record.successor(
                    VaultState::RotationPending,
                    self.record.tokens.clone(),
                    ticket,
                )?;
                let write = VaultWrite {
                    ticket,
                    expected_revision: self.record.revision,
                    record,
                };
                self.pending_vault = Some(PendingVault {
                    write: write.clone(),
                    after: AfterVaultCommit::Send(request),
                });
                Ok(DurableSessionEffect::Persist(write))
            }
        }
    }
    /// Production receipt includes actual vault bytes. A mismatched readback
    /// leaves the pending write intact so the exact write can be recovered.
    pub fn vault_readback_committed(
        &mut self,
        ticket: RequestTicket,
        committed_bytes: &[u8],
    ) -> Result<DurableSessionEffect, AuthError> {
        self.vault_write_failed(ticket)?
            .verify_committed(committed_bytes)?;
        self.vault_committed(ticket)
    }

    pub fn vault_committed(
        &mut self,
        ticket: RequestTicket,
    ) -> Result<DurableSessionEffect, AuthError> {
        self.vault_write_failed(ticket)?; // Validate before consuming anything.
        let pending = self
            .pending_vault
            .take()
            .ok_or(AuthError::InvalidTransition)?;
        self.record = pending.write.record;
        if self.revocation_requested && !matches!(pending.after, AfterVaultCommit::Revoked) {
            // The completed CAS may contain a Ready pair. Settle its exact
            // revision, then replace it with a tombstone before reporting local
            // sign-out complete. Never release held HTTP or publish this pair.
            return self.stage_revocation();
        }
        match pending.after {
            AfterVaultCommit::Send(request) => Ok(DurableSessionEffect::Request(request)),
            AfterVaultCommit::Credentials(candidate_ticket) => {
                self.inner.credentials_committed(candidate_ticket)?;
                Ok(DurableSessionEffect::Ready)
            }
            AfterVaultCommit::Revoked => Ok(DurableSessionEffect::ReauthenticationRequired),
        }
    }
    pub fn receive_refresh(
        &mut self,
        ticket: RequestTicket,
        metadata: ResponseMetadata,
        body: &[u8],
        now_ms: u64,
    ) -> Result<DurableSessionEffect, AuthError> {
        // Reject forged or premature network callbacks before touching the clock.
        self.check_network(ticket)?;
        self.clock.observe(now_ms)?;
        if metadata.status == 429 {
            self.inner.transport_unknown(ticket)?;
            let limit = RateLimit::from_metadata(metadata, now_ms);
            self.cooldown = Some(self.cooldown.map_or(limit, |old| old.merge(limit)));
            // Keep old credentials AND durable pending marker. 429 alone is not
            // evidence that the refresh credential was not consumed/rotated.
            return Err(limit.error());
        }
        match self.inner.receive_refresh(ticket, metadata.status, body) {
            Ok(candidate) => {
                let record = self.record.successor(
                    VaultState::Ready,
                    Some(candidate.tokens.clone()),
                    candidate.ticket,
                )?;
                let write = VaultWrite {
                    ticket: candidate.ticket,
                    expected_revision: self.record.revision,
                    record,
                };
                self.pending_vault = Some(PendingVault {
                    write: write.clone(),
                    after: AfterVaultCommit::Credentials(candidate.ticket),
                });
                Ok(DurableSessionEffect::Persist(write))
            }
            Err(AuthError::HttpRejected(401 | 403)) => {
                let vault_ticket = RequestTicket {
                    kind: RequestKind::PersistRevocation,
                    ..ticket
                };
                let record = self
                    .record
                    .successor(VaultState::Revoked, None, vault_ticket)?;
                let write = VaultWrite {
                    ticket: vault_ticket,
                    expected_revision: self.record.revision,
                    record,
                };
                self.pending_vault = Some(PendingVault {
                    write: write.clone(),
                    after: AfterVaultCommit::Revoked,
                });
                Ok(DurableSessionEffect::Persist(write))
            }
            Err(error) => Err(error),
        }
    }
    pub fn transport_unknown(&mut self, ticket: RequestTicket) -> Result<(), AuthError> {
        self.check_network(ticket)?;
        self.inner.transport_unknown(ticket)
    }
    /// Local credential revocation, NOT remote `/logout`. Access closes now;
    /// completion is reported only after the Revoked record commits. If a vault
    /// write is already in flight, settle that exact write first. Its receipt
    /// produces the tombstone instead of releasing HTTP or authenticating.
    ///
    /// Before completion, the platform must retain this operation and serialize
    /// vault writes; a crash-safe user-intent journal is a platform prerequisite
    /// if sign-out must survive interruption before the tombstone commit.
    pub fn begin_local_revoke(&mut self, now_ms: u64) -> Result<DurableSessionEffect, AuthError> {
        self.clock.observe(now_ms)?;
        self.revocation_requested = true;
        self.inner.needs_authentication = true;
        self.inner.tokens = None;
        if let Some(pending) = &self.pending_vault {
            return Ok(DurableSessionEffect::InFlight(pending.write.ticket));
        }
        if self.record.state == VaultState::Revoked {
            return Ok(DurableSessionEffect::ReauthenticationRequired);
        }
        self.stage_revocation()
    }

    fn stage_revocation(&mut self) -> Result<DurableSessionEffect, AuthError> {
        self.inner.needs_authentication = true;
        self.inner.tokens = None;
        self.inner.pending = None;
        self.inner.staged = None;
        let next_sequence = self
            .inner
            .sequence
            .checked_add(1)
            .ok_or(AuthError::ExhaustedSequence)?;
        let ticket = RequestTicket {
            owner: self.inner.owner,
            generation: self.inner.generation,
            sequence: next_sequence,
            kind: RequestKind::PersistRevocation,
        };
        let record = self.record.successor(VaultState::Revoked, None, ticket)?;
        self.inner.sequence = next_sequence;
        let write = VaultWrite {
            ticket,
            expected_revision: self.record.revision,
            record,
        };
        self.pending_vault = Some(PendingVault {
            write: write.clone(),
            after: AfterVaultCommit::Revoked,
        });
        Ok(DurableSessionEffect::Persist(write))
    }

    /// Detach this in-memory instance; this deliberately preserves vault records
    /// for switching accounts. Use `begin_local_revoke` to remove credentials.
    pub fn invalidate(&mut self, generation: u64) -> Result<(), AuthError> {
        self.inner.invalidate(generation)?;
        self.pending_vault = None;
        Ok(())
    }
    fn check_network(&self, ticket: RequestTicket) -> Result<(), AuthError> {
        if self.pending_vault.is_some() || self.record.state != VaultState::RotationPending {
            return Err(AuthError::StaleResponse);
        }
        self.inner.check(ticket)
    }
}
