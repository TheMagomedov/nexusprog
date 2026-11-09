//! Secure pending-auth codec for the own durable auth authority.
//!
//! Bytes are exclusively for a device-only vault. A codec cannot prove a write
//! committed, make an HTTP response durable, authenticate a user, or authorize
//! replay. Restore classification contains no credentials or fabricated account.

use super::{
    CONTRACT_ID, REST_BASE_URL,
    auth::{AccountId, AuthMode, RequestKind, RequestTicket, Secret, TokenPair},
};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::fmt;

pub const MAX_PENDING_BYTES: usize = 128 * 1024;
pub const PENDING_NAMESPACE: &str = "chat.nexus.pending-auth.v1";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PendingError {
    InvalidInput,
    TooLarge,
    Corrupt,
    BindingMismatch,
    RevisionMismatch,
    ExhaustedRevision,
}

/// Independent persistent flow namespace, never a provisional server account ID.
#[derive(Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct PendingFlowId([u8; 16]);
impl PendingFlowId {
    pub fn new(bytes: [u8; 16]) -> Result<Self, PendingError> {
        if bytes == [0; 16] {
            return Err(PendingError::InvalidInput);
        }
        Ok(Self(bytes))
    }
    pub fn bytes(self) -> [u8; 16] {
        self.0
    }
}

/// A write identity, separate from an HTTP sequence: one request may require
/// marker and result writes. The executor supplies a fresh non-reused owner.
#[derive(Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PendingWriter {
    pub owner: [u8; 32],
    pub generation: u64,
    pub write_sequence: u64,
}

/// Persisted evidence is not its own proof. Only the platform may provide a
/// trusted same-boot witness at restore; a value copied from this record is not
/// a trusted witness. No wall-clock fallback is inferred.
#[derive(Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PendingDeadline {
    pub boot_id: [u8; 16],
    pub observed_ms: u64,
    pub deadline_ms: u64,
}

#[derive(Clone, Copy)]
pub struct TrustedBootClock {
    pub boot_id: [u8; 16],
    pub now_ms: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DeadlineStatus {
    Remaining(u64),
    Elapsed,
    Unproven,
}

impl PendingDeadline {
    fn valid(self) -> bool {
        self.boot_id != [0; 16] && self.deadline_ms >= self.observed_ms
    }
    pub fn classify(self, clock: Option<TrustedBootClock>) -> DeadlineStatus {
        let Some(clock) = clock else {
            return DeadlineStatus::Unproven;
        };
        if !self.valid() || clock.boot_id != self.boot_id || clock.now_ms < self.observed_ms {
            return DeadlineStatus::Unproven;
        }
        if clock.now_ms >= self.deadline_ms {
            DeadlineStatus::Elapsed
        } else {
            DeadlineStatus::Remaining(self.deadline_ms - clock.now_ms)
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum PendingRetryGate {
    Open,
    Hold,
    Deadline { evidence: PendingDeadline },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RetryStatus {
    Open,
    Hold,
    Wait(u64),
}
impl PendingRetryGate {
    fn valid(self) -> bool {
        match self {
            Self::Deadline { evidence } => evidence.valid(),
            _ => true,
        }
    }
    pub fn classify(self, clock: Option<TrustedBootClock>) -> RetryStatus {
        match self {
            Self::Open => RetryStatus::Open,
            Self::Hold => RetryStatus::Hold,
            Self::Deadline { evidence } => match evidence.classify(clock) {
                DeadlineStatus::Elapsed => RetryStatus::Open,
                DeadlineStatus::Remaining(ms) => RetryStatus::Wait(ms),
                DeadlineStatus::Unproven => RetryStatus::Hold,
            },
        }
    }
}

/// Fixed named gates avoid silently losing one endpoint's cooldown on restart.
#[derive(Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PendingLimits {
    pub send_code: PendingRetryGate,
    pub verify_code: PendingRetryGate,
    pub set_profile: PendingRetryGate,
    pub current_user: PendingRetryGate,
    pub refresh: PendingRetryGate,
}
impl PendingLimits {
    pub fn open() -> Self {
        Self {
            send_code: PendingRetryGate::Open,
            verify_code: PendingRetryGate::Open,
            set_profile: PendingRetryGate::Open,
            current_user: PendingRetryGate::Open,
            refresh: PendingRetryGate::Open,
        }
    }
    fn valid(self) -> bool {
        [
            self.send_code,
            self.verify_code,
            self.set_profile,
            self.current_user,
            self.refresh,
        ]
        .into_iter()
        .all(PendingRetryGate::valid)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PendingRecoveryReason {
    ExplicitFreshCode,
    UnknownSendCode,
    UnknownVerification,
    UnknownProfile,
    UnknownRefresh,
    ExpiredChallenge,
    ExpiredEnrollment,
    UnprovenExpiry,
}

/// Input to the future own authority only. There is deliberately no OTP field,
/// no serialized HTTP request body, and no user-visible secret accessor.
#[derive(Clone)]
pub enum PendingContent {
    FreshChallenge {
        email: String,
        mode: AuthMode,
    },
    Challenge {
        email: String,
        mode: AuthMode,
        expiry: Option<PendingDeadline>,
    },
    Enrollment {
        email: String,
        credential: Secret,
        expected_id: Option<AccountId>,
        expiry: Option<PendingDeadline>,
    },
    AcceptedTokens {
        email: String,
        mode: AuthMode,
        tokens: TokenPair,
        expected_id: Option<AccountId>,
        refresh_attempted: bool,
    },
    MutationPending {
        request: RequestTicket,
        previous: PendingSafeContent,
    },
    NeedsFreshCode {
        email: String,
        mode: AuthMode,
        reason: PendingRecoveryReason,
    },
    Cancelled,
}

/// A marker can retain exactly one safe state. Neither this public input nor
/// its wire counterpart can contain another marker, so conversion and Drop
/// cannot recurse through attacker-controlled chains.
#[derive(Clone)]
pub enum PendingSafeContent {
    FreshChallenge {
        email: String,
        mode: AuthMode,
    },
    Challenge {
        email: String,
        mode: AuthMode,
        expiry: Option<PendingDeadline>,
    },
    Enrollment {
        email: String,
        credential: Secret,
        expected_id: Option<AccountId>,
        expiry: Option<PendingDeadline>,
    },
    AcceptedTokens {
        email: String,
        mode: AuthMode,
        tokens: TokenPair,
        expected_id: Option<AccountId>,
        refresh_attempted: bool,
    },
}

impl TryFrom<PendingContent> for PendingSafeContent {
    type Error = PendingError;
    fn try_from(value: PendingContent) -> Result<Self, Self::Error> {
        Ok(match value {
            PendingContent::FreshChallenge { email, mode } => Self::FreshChallenge { email, mode },
            PendingContent::Challenge {
                email,
                mode,
                expiry,
            } => Self::Challenge {
                email,
                mode,
                expiry,
            },
            PendingContent::Enrollment {
                email,
                credential,
                expected_id,
                expiry,
            } => Self::Enrollment {
                email,
                credential,
                expected_id,
                expiry,
            },
            PendingContent::AcceptedTokens {
                email,
                mode,
                tokens,
                expected_id,
                refresh_attempted,
            } => Self::AcceptedTokens {
                email,
                mode,
                tokens,
                expected_id,
                refresh_attempted,
            },
            PendingContent::MutationPending { .. }
            | PendingContent::NeedsFreshCode { .. }
            | PendingContent::Cancelled => return Err(PendingError::InvalidInput),
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PendingResume {
    FreshChallenge,
    AwaitingCode,
    AwaitingProfile,
    ReadIdentity { refresh_attempted: bool },
    Reauthenticate(PendingRecoveryReason),
    Cancelled,
}

#[derive(Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Mode {
    SignIn,
    Register,
}
impl From<AuthMode> for Mode {
    fn from(value: AuthMode) -> Self {
        match value {
            AuthMode::SignIn => Self::SignIn,
            AuthMode::Register => Self::Register,
        }
    }
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "phase", rename_all = "snake_case", deny_unknown_fields)]
enum ContentWire {
    FreshChallenge {
        email: String,
        mode: Mode,
    },
    Challenge {
        email: String,
        mode: Mode,
        expiry: Option<PendingDeadline>,
    },
    Enrollment {
        email: String,
        temp_token: String,
        expected_id: Option<String>,
        expiry: Option<PendingDeadline>,
    },
    AcceptedTokens {
        email: String,
        mode: Mode,
        access_token: String,
        refresh_token: String,
        expected_id: Option<String>,
        refresh_attempted: bool,
    },
    MutationPending {
        request: RequestTicket,
        previous: SafeContentWire,
    },
    NeedsFreshCode {
        email: String,
        mode: Mode,
        reason: PendingRecoveryReason,
    },
    Cancelled,
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "phase", rename_all = "snake_case", deny_unknown_fields)]
enum SafeContentWire {
    FreshChallenge {
        email: String,
        mode: Mode,
    },
    Challenge {
        email: String,
        mode: Mode,
        expiry: Option<PendingDeadline>,
    },
    Enrollment {
        email: String,
        temp_token: String,
        expected_id: Option<String>,
        expiry: Option<PendingDeadline>,
    },
    AcceptedTokens {
        email: String,
        mode: Mode,
        access_token: String,
        refresh_token: String,
        expected_id: Option<String>,
        refresh_attempted: bool,
    },
}

impl From<PendingSafeContent> for SafeContentWire {
    fn from(value: PendingSafeContent) -> Self {
        match value {
            PendingSafeContent::FreshChallenge { email, mode } => Self::FreshChallenge {
                email,
                mode: mode.into(),
            },
            PendingSafeContent::Challenge {
                email,
                mode,
                expiry,
            } => Self::Challenge {
                email,
                mode: mode.into(),
                expiry,
            },
            PendingSafeContent::Enrollment {
                email,
                credential,
                expected_id,
                expiry,
            } => Self::Enrollment {
                email,
                temp_token: credential.expose().to_owned(),
                expected_id: expected_id.map(|id| id.as_str().to_owned()),
                expiry,
            },
            PendingSafeContent::AcceptedTokens {
                email,
                mode,
                tokens,
                expected_id,
                refresh_attempted,
            } => Self::AcceptedTokens {
                email,
                mode: mode.into(),
                access_token: tokens.access.expose().to_owned(),
                refresh_token: tokens.refresh.expose().to_owned(),
                expected_id: expected_id.map(|id| id.as_str().to_owned()),
                refresh_attempted,
            },
        }
    }
}

impl SafeContentWire {
    fn validate(&self) -> bool {
        match self {
            Self::FreshChallenge { email, .. } => email_valid(email),
            Self::Challenge { email, expiry, .. } => {
                email_valid(email) && expiry.is_none_or(PendingDeadline::valid)
            }
            Self::Enrollment {
                email,
                temp_token,
                expected_id,
                expiry,
            } => {
                email_valid(email)
                    && Secret::new(temp_token.clone()).is_ok()
                    && expected_id_valid(expected_id)
                    && expiry.is_none_or(PendingDeadline::valid)
            }
            Self::AcceptedTokens {
                email,
                access_token,
                refresh_token,
                expected_id,
                ..
            } => {
                email_valid(email)
                    && Secret::new(access_token.clone()).is_ok()
                    && Secret::new(refresh_token.clone()).is_ok()
                    && expected_id_valid(expected_id)
            }
        }
    }
}

fn email_valid(email: &str) -> bool {
    email.len() <= 254
        && email.split_once('@').is_some_and(|(local, domain)| {
            !local.is_empty() && !domain.is_empty() && !domain.contains('@')
        })
        && !email
            .chars()
            .any(|ch| ch.is_control() || ch.is_whitespace())
}

fn expected_id_valid(id: &Option<String>) -> bool {
    id.as_ref()
        .is_none_or(|id| AccountId::parse(id).is_ok_and(|parsed| parsed.as_str() == id))
}

impl From<PendingContent> for ContentWire {
    fn from(value: PendingContent) -> Self {
        match value {
            PendingContent::FreshChallenge { email, mode } => Self::FreshChallenge {
                email,
                mode: mode.into(),
            },
            PendingContent::Challenge {
                email,
                mode,
                expiry,
            } => Self::Challenge {
                email,
                mode: mode.into(),
                expiry,
            },
            PendingContent::Enrollment {
                email,
                credential,
                expected_id,
                expiry,
            } => Self::Enrollment {
                email,
                temp_token: credential.expose().to_owned(),
                expected_id: expected_id.map(|id| id.as_str().to_owned()),
                expiry,
            },
            PendingContent::AcceptedTokens {
                email,
                mode,
                tokens,
                expected_id,
                refresh_attempted,
            } => Self::AcceptedTokens {
                email,
                mode: mode.into(),
                access_token: tokens.access.expose().to_owned(),
                refresh_token: tokens.refresh.expose().to_owned(),
                expected_id: expected_id.map(|id| id.as_str().to_owned()),
                refresh_attempted,
            },
            PendingContent::MutationPending { request, previous } => Self::MutationPending {
                request,
                previous: previous.into(),
            },
            PendingContent::NeedsFreshCode {
                email,
                mode,
                reason,
            } => Self::NeedsFreshCode {
                email,
                mode: mode.into(),
                reason,
            },
            PendingContent::Cancelled => Self::Cancelled,
        }
    }
}

impl ContentWire {
    fn validate(&self, writer: PendingWriter) -> bool {
        let deadline_ok =
            |value: &Option<PendingDeadline>| value.is_none_or(PendingDeadline::valid);
        match self {
            Self::FreshChallenge { email, .. } | Self::NeedsFreshCode { email, .. } => {
                email_valid(email)
            }
            Self::Challenge { email, expiry, .. } => email_valid(email) && deadline_ok(expiry),
            Self::Enrollment {
                email,
                temp_token,
                expected_id,
                expiry,
            } => {
                email_valid(email)
                    && Secret::new(temp_token.clone()).is_ok()
                    && expected_id_valid(expected_id)
                    && deadline_ok(expiry)
            }
            Self::AcceptedTokens {
                email,
                access_token,
                refresh_token,
                expected_id,
                ..
            } => {
                email_valid(email)
                    && Secret::new(access_token.clone()).is_ok()
                    && Secret::new(refresh_token.clone()).is_ok()
                    && expected_id_valid(expected_id)
            }
            Self::MutationPending { request, previous } => {
                let valid_pair = matches!(
                    (request.kind, previous),
                    (
                        RequestKind::SendCode,
                        SafeContentWire::FreshChallenge { .. }
                    ) | (RequestKind::VerifyCode, SafeContentWire::Challenge { .. })
                        | (RequestKind::SetProfile, SafeContentWire::Enrollment { .. })
                        | (
                            RequestKind::Refresh,
                            SafeContentWire::AcceptedTokens {
                                refresh_attempted: true,
                                ..
                            }
                        )
                );
                valid_pair
                    && request.owner == writer.owner
                    && request.generation == writer.generation
                    && request.sequence > 0
                    && previous.validate()
            }
            Self::Cancelled => true,
        }
    }
    fn classify(&self, clock: Option<TrustedBootClock>) -> PendingResume {
        let expiry = |deadline: Option<PendingDeadline>, expired| match deadline
            .map(|value| value.classify(clock))
        {
            Some(DeadlineStatus::Elapsed) => Some(PendingResume::Reauthenticate(expired)),
            Some(DeadlineStatus::Unproven) => Some(PendingResume::Reauthenticate(
                PendingRecoveryReason::UnprovenExpiry,
            )),
            _ => None,
        };
        match self {
            Self::FreshChallenge { .. } => PendingResume::FreshChallenge,
            Self::Challenge { expiry: value, .. } => {
                expiry(*value, PendingRecoveryReason::ExpiredChallenge)
                    .unwrap_or(PendingResume::AwaitingCode)
            }
            Self::Enrollment { expiry: value, .. } => {
                expiry(*value, PendingRecoveryReason::ExpiredEnrollment)
                    .unwrap_or(PendingResume::AwaitingProfile)
            }
            Self::AcceptedTokens {
                refresh_attempted, ..
            } => PendingResume::ReadIdentity {
                refresh_attempted: *refresh_attempted,
            },
            Self::MutationPending { request, .. } => {
                PendingResume::Reauthenticate(match request.kind {
                    RequestKind::SendCode => PendingRecoveryReason::UnknownSendCode,
                    RequestKind::VerifyCode => PendingRecoveryReason::UnknownVerification,
                    RequestKind::SetProfile => PendingRecoveryReason::UnknownProfile,
                    _ => PendingRecoveryReason::UnknownRefresh,
                })
            }
            Self::NeedsFreshCode { reason, .. } => PendingResume::Reauthenticate(*reason),
            Self::Cancelled => PendingResume::Cancelled,
        }
    }
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct PendingWire {
    version: u8,
    namespace: String,
    server: String,
    contract: String,
    flow_id: PendingFlowId,
    revision: u64,
    writer: PendingWriter,
    limits: PendingLimits,
    content: ContentWire,
    write_id: String,
}

#[derive(Clone, PartialEq, Eq)]
pub struct PendingRecord {
    wire: PendingWire,
}

#[derive(Clone, PartialEq, Eq)]
pub struct PendingWrite {
    expected_revision: u64,
    record: PendingRecord,
}

impl PendingWrite {
    pub fn initial(
        flow_id: PendingFlowId,
        writer: PendingWriter,
        content: PendingContent,
        limits: PendingLimits,
    ) -> Result<Self, PendingError> {
        Self::build(flow_id, 0, writer, content, limits)
    }
    fn build(
        flow_id: PendingFlowId,
        previous: u64,
        writer: PendingWriter,
        content: PendingContent,
        limits: PendingLimits,
    ) -> Result<Self, PendingError> {
        let revision = previous
            .checked_add(1)
            .ok_or(PendingError::ExhaustedRevision)?;
        let mut wire = PendingWire {
            version: 1,
            namespace: PENDING_NAMESPACE.into(),
            server: REST_BASE_URL.into(),
            contract: CONTRACT_ID.into(),
            flow_id,
            revision,
            writer,
            limits,
            content: content.into(),
            write_id: String::new(),
        };
        if !valid_wire(&wire) {
            return Err(PendingError::InvalidInput);
        }
        wire.write_id = identity(&wire)?;
        let result = Self {
            expected_revision: previous,
            record: PendingRecord { wire },
        };
        result.record.encode_for_vault()?;
        Ok(result)
    }
    pub fn expected_revision(&self) -> u64 {
        self.expected_revision
    }
    pub fn record(&self) -> &PendingRecord {
        &self.record
    }
    /// Exact persisted bytes, not an enqueued write or matching revision alone.
    pub fn verify_committed(&self, bytes: &[u8]) -> Result<(), PendingError> {
        let actual =
            PendingRecord::decode_bound(bytes, self.record.flow_id(), self.record.revision())?;
        if actual != self.record {
            return Err(PendingError::BindingMismatch);
        }
        Ok(())
    }
}

impl PendingRecord {
    /// Secure typed view for the owning Rust authority, never a UI/FFI getter.
    pub(crate) fn content(&self) -> Result<PendingContent, PendingError> {
        fn mode(value: Mode) -> AuthMode {
            match value {
                Mode::SignIn => AuthMode::SignIn,
                Mode::Register => AuthMode::Register,
            }
        }
        fn secret(value: &str) -> Result<Secret, PendingError> {
            Secret::new(value.to_owned()).map_err(|_| PendingError::Corrupt)
        }
        fn account(value: &Option<String>) -> Result<Option<AccountId>, PendingError> {
            value
                .as_ref()
                .map(|v| AccountId::parse(v).map_err(|_| PendingError::Corrupt))
                .transpose()
        }
        fn safe(value: &SafeContentWire) -> Result<PendingSafeContent, PendingError> {
            Ok(match value {
                SafeContentWire::FreshChallenge { email, mode: m } => {
                    PendingSafeContent::FreshChallenge {
                        email: email.clone(),
                        mode: mode(*m),
                    }
                }
                SafeContentWire::Challenge {
                    email,
                    mode: m,
                    expiry,
                } => PendingSafeContent::Challenge {
                    email: email.clone(),
                    mode: mode(*m),
                    expiry: *expiry,
                },
                SafeContentWire::Enrollment {
                    email,
                    temp_token,
                    expected_id,
                    expiry,
                } => PendingSafeContent::Enrollment {
                    email: email.clone(),
                    credential: secret(temp_token)?,
                    expected_id: account(expected_id)?,
                    expiry: *expiry,
                },
                SafeContentWire::AcceptedTokens {
                    email,
                    mode: m,
                    access_token,
                    refresh_token,
                    expected_id,
                    refresh_attempted,
                } => PendingSafeContent::AcceptedTokens {
                    email: email.clone(),
                    mode: mode(*m),
                    tokens: TokenPair {
                        access: secret(access_token)?,
                        refresh: secret(refresh_token)?,
                    },
                    expected_id: account(expected_id)?,
                    refresh_attempted: *refresh_attempted,
                },
            })
        }
        Ok(match &self.wire.content {
            ContentWire::FreshChallenge { email, mode: m } => PendingContent::FreshChallenge {
                email: email.clone(),
                mode: mode(*m),
            },
            ContentWire::Challenge {
                email,
                mode: m,
                expiry,
            } => PendingContent::Challenge {
                email: email.clone(),
                mode: mode(*m),
                expiry: *expiry,
            },
            ContentWire::Enrollment {
                email,
                temp_token,
                expected_id,
                expiry,
            } => PendingContent::Enrollment {
                email: email.clone(),
                credential: secret(temp_token)?,
                expected_id: account(expected_id)?,
                expiry: *expiry,
            },
            ContentWire::AcceptedTokens {
                email,
                mode: m,
                access_token,
                refresh_token,
                expected_id,
                refresh_attempted,
            } => PendingContent::AcceptedTokens {
                email: email.clone(),
                mode: mode(*m),
                tokens: TokenPair {
                    access: secret(access_token)?,
                    refresh: secret(refresh_token)?,
                },
                expected_id: account(expected_id)?,
                refresh_attempted: *refresh_attempted,
            },
            ContentWire::MutationPending { request, previous } => PendingContent::MutationPending {
                request: *request,
                previous: safe(previous)?,
            },
            ContentWire::NeedsFreshCode {
                email,
                mode: m,
                reason,
            } => PendingContent::NeedsFreshCode {
                email: email.clone(),
                mode: mode(*m),
                reason: *reason,
            },
            ContentWire::Cancelled => PendingContent::Cancelled,
        })
    }
    pub fn flow_id(&self) -> PendingFlowId {
        self.wire.flow_id
    }
    pub fn revision(&self) -> u64 {
        self.wire.revision
    }
    pub fn write_id(&self) -> &str {
        &self.wire.write_id
    }
    pub fn writer(&self) -> PendingWriter {
        self.wire.writer
    }
    pub fn limits(&self) -> PendingLimits {
        self.wire.limits
    }
    pub fn classify(&self, clock: Option<TrustedBootClock>) -> PendingResume {
        self.wire.content.classify(clock)
    }
    pub fn encode_for_vault(&self) -> Result<Vec<u8>, PendingError> {
        let bytes = serde_json::to_vec(&self.wire).map_err(|_| PendingError::Corrupt)?;
        if bytes.len() > MAX_PENDING_BYTES {
            return Err(PendingError::TooLarge);
        }
        Ok(bytes)
    }
    pub fn decode_bound(
        bytes: &[u8],
        expected_flow: PendingFlowId,
        expected_revision: u64,
    ) -> Result<Self, PendingError> {
        if bytes.len() > MAX_PENDING_BYTES {
            return Err(PendingError::TooLarge);
        }
        let wire: PendingWire = serde_json::from_slice(bytes).map_err(|_| PendingError::Corrupt)?;
        if wire.flow_id != expected_flow
            || wire.server != REST_BASE_URL
            || wire.namespace != PENDING_NAMESPACE
            || wire.contract != CONTRACT_ID
        {
            return Err(PendingError::BindingMismatch);
        }
        if wire.revision != expected_revision {
            return Err(PendingError::RevisionMismatch);
        }
        if !valid_wire(&wire) {
            return Err(PendingError::Corrupt);
        }
        if wire.write_id != identity(&wire)? {
            return Err(PendingError::BindingMismatch);
        }
        let record = Self { wire };
        // The vault stores our own canonical format. Reject duplicate fields,
        // alternate encodings and unexplained metadata rather than treating empty.
        if record.encode_for_vault()? != bytes {
            return Err(PendingError::Corrupt);
        }
        Ok(record)
    }
    pub fn successor(
        &self,
        writer: PendingWriter,
        content: PendingContent,
        limits: PendingLimits,
    ) -> Result<PendingWrite, PendingError> {
        let old = self.wire.writer;
        if matches!(self.wire.content, ContentWire::Cancelled)
            || writer.generation < old.generation
            || (writer.owner != old.owner && writer.generation <= old.generation)
            || (writer.owner == old.owner
                && writer.generation == old.generation
                && writer.write_sequence <= old.write_sequence)
        {
            return Err(PendingError::InvalidInput);
        }
        PendingWrite::build(
            self.wire.flow_id,
            self.wire.revision,
            writer,
            content,
            limits,
        )
    }
}

fn valid_wire(wire: &PendingWire) -> bool {
    wire.version == 1
        && wire.flow_id.0 != [0; 16]
        && wire.revision > 0
        && wire.writer.owner != [0; 32]
        && wire.writer.write_sequence > 0
        && wire.limits.valid()
        && wire.content.validate(wire.writer)
}

fn identity(wire: &PendingWire) -> Result<String, PendingError> {
    let mut input = wire.clone();
    input.write_id.clear();
    let bytes = serde_json::to_vec(&input).map_err(|_| PendingError::Corrupt)?;
    if bytes.len() > MAX_PENDING_BYTES {
        return Err(PendingError::TooLarge);
    }
    let mut digest = Sha256::new();
    digest.update(b"nexus.pending-auth.write.v1\0");
    digest.update(bytes);
    Ok(format!("{:x}", digest.finalize()))
}

pub enum PendingVaultRead<'a> {
    Missing,
    Unavailable,
    Bytes(&'a [u8]),
}
pub enum PendingLoad {
    Missing,
    Unavailable,
    Corrupt(PendingError),
    Loaded(Box<PendingRecord>),
}
impl PendingLoad {
    pub fn inspect(read: PendingVaultRead<'_>, flow: PendingFlowId, revision: u64) -> Self {
        match read {
            PendingVaultRead::Missing => Self::Missing,
            PendingVaultRead::Unavailable => Self::Unavailable,
            PendingVaultRead::Bytes(bytes) => {
                match PendingRecord::decode_bound(bytes, flow, revision) {
                    Ok(record) => Self::Loaded(Box::new(record)),
                    Err(error) => Self::Corrupt(error),
                }
            }
        }
    }
}

macro_rules! redacted {
    ($($ty:ty),+ $(,)?)=>{$(impl fmt::Debug for $ty {fn fmt(&self,f:&mut fmt::Formatter<'_>)->fmt::Result {f.write_str(concat!(stringify!($ty),"([REDACTED])"))}})+};
}
redacted!(
    PendingFlowId,
    PendingWriter,
    PendingDeadline,
    TrustedBootClock,
    PendingRetryGate,
    PendingLimits,
    PendingContent,
    PendingSafeContent,
    PendingRecord,
    PendingWrite,
    PendingLoad,
    PendingVaultRead<'_>
);

#[cfg(test)]
mod tests;
