//! Durable admission around the existing own auth authority.
//! No I/O, UI activation, account adoption, or legacy vault mutation.
use super::auth::{
    AccountId, AuthEffect, AuthError, AuthFlow, AuthMode, AuthRequest, AuthStage, RequestKind,
    RequestTicket, ResponseMetadata,
};
use super::pending_flow::{
    PendingContent, PendingError, PendingFlowId, PendingLimits, PendingRecord,
    PendingRecoveryReason, PendingResume, PendingSafeContent, PendingWrite, PendingWriter,
    RetryStatus, TrustedBootClock,
};
use super::profile::BoundProfileCapture;
use std::fmt;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DurableFlowError {
    Auth(AuthError),
    Codec(PendingError),
    InvalidClock,
    Busy,
    StaleReceipt,
    AlreadyConsumed,
    RecoveryOnly,
    AdoptionRequired,
    Cancelled,
}
impl From<AuthError> for DurableFlowError {
    fn from(v: AuthError) -> Self {
        Self::Auth(v)
    }
}
impl From<PendingError> for DurableFlowError {
    fn from(v: PendingError) -> Self {
        Self::Codec(v)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WriteFailure {
    DefinitelyNotWritten,
    OutcomeUnknown,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DurableFlowStage {
    Active(AuthStage),
    AwaitingPendingWrite,
    RequestInFlight,
    DeferredRequest,
    RecoveryOnly,
    AdoptionRequired,
    CancellationSettlement,
    Cancelled,
}

pub enum DurableFlowEffect {
    PersistPending(PendingWrite),
    Request(AuthRequest),
    AwaitingCode {
        expires_at_ms: Option<u64>,
    },
    AwaitingProfile,
    Restored(PendingResume),
    Failure(AuthError),
    ReadRetryAvailable,
    AwaitingRequestCooldown {
        retry_at_ms: Option<u64>,
    },
    RecoveryOnly(PendingRecoveryReason),
    AdoptionRequired {
        credentials_ticket: RequestTicket,
        account_id: AccountId,
    },
    /// The old OS write must settle. This effect is not a completed cancellation
    /// or permission to release its held HTTP request after readback.
    SettlementRequired(PendingWrite),
    Cancelled,
}
impl fmt::Debug for DurableFlowEffect {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::PersistPending(_) => "PersistPending([REDACTED])",
            Self::Request(_) => "Request([REDACTED])",
            Self::AwaitingCode { .. } => "AwaitingCode",
            Self::AwaitingProfile => "AwaitingProfile",
            Self::Restored(_) => "Restored",
            Self::Failure(_) => "Failure",
            Self::ReadRetryAvailable => "ReadRetryAvailable",
            Self::AwaitingRequestCooldown { .. } => "AwaitingRequestCooldown",
            Self::RecoveryOnly(_) => "RecoveryOnly",
            Self::AdoptionRequired { .. } => "AdoptionRequired([REDACTED])",
            Self::SettlementRequired(_) => "SettlementRequired([REDACTED])",
            Self::Cancelled => "Cancelled",
        })
    }
}

enum HeldEffect {
    Request(AuthRequest),
    Code(Option<u64>),
    Profile,
    Restored(PendingResume),
    Failure(AuthError),
    ReadRetryAvailable,
    Adoption(RequestTicket, AccountId),
    Cancelled,
}
struct Transition {
    write: PendingWrite,
    release: HeldEffect,
    failure: Option<WriteFailure>,
}
enum Gate {
    Active,
    Recovery(PendingRecoveryReason),
    Adoption(RequestTicket),
    Cancelled,
}

/// The wrapper is the sole owner of inner AuthFlow. The platform receives opaque
/// writes and requests, never the inner handle or a credential-commit bypass.
pub struct DurableAuthFlow {
    inner: AuthFlow,
    flow_id: PendingFlowId,
    instance_nonce: [u8; 16],
    generation: u64,
    clock: TrustedBootClock,
    sequence: u64,
    committed: Option<PendingRecord>,
    pending: Option<Transition>,
    in_flight: Option<RequestTicket>,
    deferred: Option<AuthRequest>,
    gate: Gate,
    cancel_requested: bool,
}
impl fmt::Debug for DurableAuthFlow {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("DurableAuthFlow")
            .field("stage", &self.stage())
            .finish()
    }
}

impl DurableAuthFlow {
    // Storage-only custody binding; no credential/profile export to UI.
    pub(crate) fn storage_source(&self) -> (PendingFlowId, Option<&PendingRecord>) {
        (self.flow_id, self.committed.as_ref())
    }
    // Private prototype hook. The adoption authority takes this entire flow by
    // value, so the source cannot continue through another public handle.
    pub(crate) fn adoption_source(
        &self,
        ticket: RequestTicket,
    ) -> Result<(super::auth::SessionCandidate, PendingRecord), DurableFlowError> {
        self.profile_capture(ticket)?;
        let candidate = self
            .inner
            .pending_credentials()
            .ok_or(AuthError::InvalidTransition)?;
        let record = self.committed.clone().ok_or(AuthError::InvalidTransition)?;
        if candidate.ticket != ticket {
            return Err(AuthError::StaleResponse.into());
        }
        Ok((candidate, record))
    }
    /// Platform supplies a globally fresh per-instance nonce and trusted boot
    /// evidence. Persistent flow_id is separate and must not reset rate limits.
    pub fn new(
        flow_id: PendingFlowId,
        instance_nonce: [u8; 16],
        generation: u64,
        clock: TrustedBootClock,
    ) -> Result<Self, DurableFlowError> {
        if instance_nonce == [0; 16] || clock.boot_id == [0; 16] {
            return Err(DurableFlowError::InvalidClock);
        }
        Ok(Self {
            inner: AuthFlow::new(generation, instance_nonce),
            flow_id,
            instance_nonce,
            generation,
            clock,
            sequence: 0,
            committed: None,
            pending: None,
            in_flight: None,
            deferred: None,
            gate: Gate::Active,
            cancel_requested: false,
        })
    }

    /// The caller must distinguish Missing/Unavailable/Corrupt before this API.
    /// Restored mutation markers remain untouched and cannot acquire replay
    /// authority under a fresh owner. Safe states require a new claim CAS first.
    pub fn restore(
        record: PendingRecord,
        instance_nonce: [u8; 16],
        generation: u64,
        clock: TrustedBootClock,
    ) -> Result<(Self, DurableFlowEffect), DurableFlowError> {
        let mut this = Self::new(record.flow_id(), instance_nonce, generation, clock)?;
        if generation <= record.writer().generation
            || this.inner.durable_owner() == record.writer().owner
        {
            return Err(AuthError::InvalidInput.into());
        }
        let resume = record.classify(Some(clock));
        this.committed = Some(record.clone());
        match resume {
            PendingResume::Reauthenticate(reason) => {
                this.gate = Gate::Recovery(reason);
                Ok((this, DurableFlowEffect::RecoveryOnly(reason)))
            }
            PendingResume::Cancelled => {
                this.gate = Gate::Cancelled;
                Ok((this, DurableFlowEffect::Cancelled))
            }
            _ => {
                this.inner = AuthFlow::restore_durable(
                    generation,
                    instance_nonce,
                    record.content()?,
                    record.limits(),
                    clock,
                )?;
                let content = this.inner.durable_content(clock)?;
                let effect = this.checkpoint(content, HeldEffect::Restored(resume))?;
                Ok((this, effect))
            }
        }
    }

    pub fn stage(&self) -> DurableFlowStage {
        if self.cancel_requested {
            return DurableFlowStage::CancellationSettlement;
        }
        if self.pending.is_some() {
            return DurableFlowStage::AwaitingPendingWrite;
        }
        if self.in_flight.is_some() {
            return DurableFlowStage::RequestInFlight;
        }
        if self.deferred.is_some() {
            return DurableFlowStage::DeferredRequest;
        }
        match self.gate {
            Gate::Active => DurableFlowStage::Active(self.inner.stage()),
            Gate::Recovery(_) => DurableFlowStage::RecoveryOnly,
            Gate::Adoption(_) => DurableFlowStage::AdoptionRequired,
            Gate::Cancelled => DurableFlowStage::Cancelled,
        }
    }
    pub fn revision(&self) -> u64 {
        self.committed.as_ref().map_or(0, PendingRecord::revision)
    }
    pub fn recovery_reason(&self) -> Option<PendingRecoveryReason> {
        match self.gate {
            Gate::Recovery(reason) => Some(reason),
            _ => None,
        }
    }
    pub fn pending_write(&self) -> Option<&PendingWrite> {
        self.pending.as_ref().map(|v| &v.write)
    }
    pub fn pending_write_failure(&self) -> Option<WriteFailure> {
        self.pending.as_ref().and_then(|v| v.failure)
    }

    /// Repeating an exact CAS may resolve an unknown OS outcome. It never emits
    /// HTTP; only readback of this owned write can consume the held effect.
    pub fn retry_pending_write(&self) -> Result<DurableFlowEffect, DurableFlowError> {
        let p = self
            .pending
            .as_ref()
            .ok_or(DurableFlowError::AlreadyConsumed)?;
        Ok(if self.cancel_requested {
            DurableFlowEffect::SettlementRequired(p.write.clone())
        } else {
            DurableFlowEffect::PersistPending(p.write.clone())
        })
    }
    pub fn pending_write_failed(
        &mut self,
        writer: PendingWriter,
        write_id: &str,
        outcome: WriteFailure,
    ) -> Result<(), DurableFlowError> {
        self.check_receipt(writer, write_id)?;
        let pending = self.pending.as_mut().expect("checked pending");
        // A later definite failure of a retry cannot prove the earlier unknown
        // attempt did not commit. Only exact readback resolves that uncertainty.
        if pending.failure != Some(WriteFailure::OutcomeUnknown) {
            pending.failure = Some(outcome);
        }
        Ok(())
    }
    pub fn pending_readback_committed(
        &mut self,
        writer: PendingWriter,
        write_id: &str,
        actual_bytes: &[u8],
    ) -> Result<DurableFlowEffect, DurableFlowError> {
        self.check_receipt(writer, write_id)?;
        self.pending
            .as_ref()
            .expect("checked pending")
            .write
            .verify_committed(actual_bytes)?;
        let transition = self.pending.take().expect("checked pending");
        self.committed = Some(transition.write.record().clone());
        if self.cancel_requested && !matches!(transition.release, HeldEffect::Cancelled) {
            return self.checkpoint(PendingContent::Cancelled, HeldEffect::Cancelled);
        }
        self.release(transition.release)
    }

    pub fn send_code(
        &mut self,
        email: &str,
        mode: AuthMode,
        now_ms: u64,
    ) -> Result<DurableFlowEffect, DurableFlowError> {
        self.admit(now_ms)?;
        // Accepted credentials cannot be discarded by merely editing an email.
        // The explicit cancellation/retention path owns that transition.
        if !matches!(
            self.inner.stage(),
            AuthStage::Idle | AuthStage::AwaitingCode | AuthStage::NeedsNewCode
        ) {
            return Err(AuthError::InvalidTransition.into());
        }
        let request = self.inner.send_code_at(email, mode, now_ms)?;
        self.clock.now_ms = now_ms;
        self.stage_request(request)
    }
    pub fn verify_code(
        &mut self,
        code: &str,
        device_name: Option<&str>,
        device_type: Option<&str>,
        now_ms: u64,
    ) -> Result<DurableFlowEffect, DurableFlowError> {
        self.admit(now_ms)?;
        let request = self
            .inner
            .verify_code(code, device_name, device_type, now_ms)?;
        self.clock.now_ms = now_ms;
        self.stage_request(request)
    }
    #[allow(clippy::too_many_arguments)]
    pub fn complete_profile(
        &mut self,
        username: &str,
        display_name: &str,
        avatar_url: Option<&str>,
        device_name: Option<&str>,
        device_type: Option<&str>,
        now_ms: u64,
    ) -> Result<DurableFlowEffect, DurableFlowError> {
        self.admit(now_ms)?;
        let request = self.inner.complete_profile_at(
            username,
            display_name,
            avatar_url,
            device_name,
            device_type,
            now_ms,
        )?;
        self.clock.now_ms = now_ms;
        self.stage_request(request)
    }
    /// Explicit safe GET retry. A checkpoint still owns the request release;
    /// GET loss does not turn an accepted token pair into consumed-OTP recovery.
    pub fn retry_current_user(
        &mut self,
        now_ms: u64,
    ) -> Result<DurableFlowEffect, DurableFlowError> {
        self.admit(now_ms)?;
        let request = self.inner.retry_current_user_at(now_ms)?;
        self.clock.now_ms = now_ms;
        self.stage_request(request)
    }

    /// Automatic refresh also respects the retained endpoint cooldown. Its
    /// marker already committed; resume consumes this held request once.
    pub fn resume_deferred_request(
        &mut self,
        now_ms: u64,
    ) -> Result<DurableFlowEffect, DurableFlowError> {
        if self.pending.is_some() || self.cancel_requested || self.in_flight.is_some() {
            return Err(DurableFlowError::Busy);
        }
        let request = self
            .deferred
            .as_ref()
            .ok_or(DurableFlowError::AlreadyConsumed)?;
        self.check_clock(now_ms)?;
        if let Some(retry_at_ms) = self.request_limit(request.ticket.kind, now_ms) {
            return Err(AuthError::RateLimited { retry_at_ms }.into());
        }
        self.clock.now_ms = now_ms;
        let request = self.deferred.take().expect("checked deferred");
        self.in_flight = Some(request.ticket);
        Ok(DurableFlowEffect::Request(request))
    }

    pub fn receive(
        &mut self,
        ticket: RequestTicket,
        metadata: ResponseMetadata,
        body: &[u8],
        now_ms: u64,
    ) -> Result<DurableFlowEffect, DurableFlowError> {
        self.check_network(ticket)?;
        self.check_clock(now_ms)?;
        self.capacity()?;
        if !(100..=599).contains(&metadata.status) {
            return Err(AuthError::InvalidInput.into());
        }
        let before = self.inner.durable_content(self.clock)?;
        let result = self
            .inner
            .receive_with_metadata(ticket, metadata, body, now_ms);
        // Rejected callbacks (including clock regression) have not consumed the
        // pending request and cannot clear its in-flight ownership.
        if self.inner.durable_pending() == Some(ticket) {
            return Err(result.err().unwrap_or(AuthError::InvalidTransition).into());
        }
        self.in_flight = None;
        self.clock.now_ms = now_ms;
        match result {
            Ok(AuthEffect::Request(request)) => self.stage_request(request),
            Ok(AuthEffect::AwaitingCode { expires_at_ms }) => self.checkpoint(
                self.inner.durable_content(self.clock)?,
                HeldEffect::Code(expires_at_ms),
            ),
            Ok(AuthEffect::AwaitingProfile) => {
                self.checkpoint(self.inner.durable_content(self.clock)?, HeldEffect::Profile)
            }
            Ok(AuthEffect::Persist(candidate)) => {
                let PendingContent::AcceptedTokens {
                    email,
                    mode,
                    refresh_attempted,
                    ..
                } = before
                else {
                    return Err(AuthError::InvalidTransition.into());
                };
                let content = PendingContent::AcceptedTokens {
                    email,
                    mode,
                    tokens: candidate.tokens,
                    expected_id: Some(candidate.account_id.clone()),
                    refresh_attempted,
                };
                self.checkpoint(
                    content,
                    HeldEffect::Adoption(candidate.ticket, candidate.account_id),
                )
            }
            Err(error) => self.checkpoint_error(ticket.kind, error),
        }
    }
    pub fn transport_unknown(
        &mut self,
        ticket: RequestTicket,
        now_ms: u64,
    ) -> Result<DurableFlowEffect, DurableFlowError> {
        self.check_network(ticket)?;
        self.check_clock(now_ms)?;
        self.capacity()?;
        let result = self.inner.transport_unknown(ticket);
        self.in_flight = None;
        self.clock.now_ms = now_ms;
        if ticket.kind == RequestKind::CurrentUser {
            result?;
            self.checkpoint(
                self.inner.durable_content(self.clock)?,
                HeldEffect::ReadRetryAvailable,
            )
        } else {
            self.checkpoint_error(
                ticket.kind,
                result
                    .err()
                    .unwrap_or(AuthError::UnknownOutcomeNeedsNewCode),
            )
        }
    }

    /// Records intent in memory and blocks all new effects. The platform must
    /// durably journal cancellation before it settles OS writes; this API alone
    /// does not survive process death or promise sign-out completion.
    pub fn request_cancel(&mut self, now_ms: u64) -> Result<DurableFlowEffect, DurableFlowError> {
        if matches!(self.gate, Gate::Cancelled) {
            return Ok(DurableFlowEffect::Cancelled);
        }
        self.check_clock(now_ms)?;
        self.capacity()?;
        self.clock.now_ms = now_ms;
        self.cancel_requested = true;
        if let Some(pending) = &self.pending {
            return Ok(DurableFlowEffect::SettlementRequired(pending.write.clone()));
        }
        self.in_flight = None;
        self.checkpoint(PendingContent::Cancelled, HeldEffect::Cancelled)
    }

    /// Profile is inspectable only for the exact adoption candidate. No method
    /// here commits account credentials or transitions to Authenticated.
    pub fn profile_capture(
        &self,
        ticket: RequestTicket,
    ) -> Result<&BoundProfileCapture, DurableFlowError> {
        if self.cancel_requested
            || self.pending.is_some()
            || !matches!(self.gate, Gate::Adoption(own) if own == ticket)
        {
            return Err(AuthError::InvalidTransition.into());
        }
        Ok(self.inner.profile_capture(ticket)?)
    }

    fn stage_request(
        &mut self,
        request: AuthRequest,
    ) -> Result<DurableFlowEffect, DurableFlowError> {
        let safe = self.inner.durable_content(self.clock)?;
        let content = if request.ticket.kind == RequestKind::CurrentUser {
            safe
        } else {
            PendingContent::MutationPending {
                request: request.ticket,
                previous: PendingSafeContent::try_from(safe)?,
            }
        };
        self.checkpoint(content, HeldEffect::Request(request))
    }
    fn checkpoint_error(
        &mut self,
        kind: RequestKind,
        error: AuthError,
    ) -> Result<DurableFlowEffect, DurableFlowError> {
        let content =
            if kind != RequestKind::CurrentUser && self.inner.stage() == AuthStage::NeedsNewCode {
                // Preserve the committed marker's secure prior payload. An unknown
                // mutation is not rewritten as a replayable safe state.
                self.committed
                    .as_ref()
                    .ok_or(AuthError::InvalidTransition)?
                    .content()?
            } else {
                self.inner.durable_content(self.clock)?
            };
        self.checkpoint(content, HeldEffect::Failure(error))
    }
    fn checkpoint(
        &mut self,
        content: PendingContent,
        release: HeldEffect,
    ) -> Result<DurableFlowEffect, DurableFlowError> {
        if self.pending.is_some() {
            return Err(DurableFlowError::Busy);
        }
        self.capacity()?;
        let sequence = self.sequence + 1;
        let writer = PendingWriter {
            owner: self.inner.durable_owner(),
            generation: self.generation,
            write_sequence: sequence,
        };
        let limits = if matches!(self.gate, Gate::Recovery(_)) {
            self.committed
                .as_ref()
                .map_or(PendingLimits::open(), PendingRecord::limits)
        } else {
            self.inner.durable_limits(self.clock)
        };
        let write = if let Some(record) = &self.committed {
            record.successor(writer, content, limits)?
        } else {
            PendingWrite::initial(self.flow_id, writer, content, limits)?
        };
        self.sequence = sequence;
        self.pending = Some(Transition {
            write: write.clone(),
            release,
            failure: None,
        });
        Ok(DurableFlowEffect::PersistPending(write))
    }
    fn release(&mut self, held: HeldEffect) -> Result<DurableFlowEffect, DurableFlowError> {
        Ok(match held {
            HeldEffect::Request(request) => {
                if let Some(retry_at_ms) =
                    self.request_limit(request.ticket.kind, self.clock.now_ms)
                {
                    self.deferred = Some(request);
                    DurableFlowEffect::AwaitingRequestCooldown { retry_at_ms }
                } else {
                    self.in_flight = Some(request.ticket);
                    DurableFlowEffect::Request(request)
                }
            }
            HeldEffect::Code(expires_at_ms) => DurableFlowEffect::AwaitingCode { expires_at_ms },
            HeldEffect::Profile => DurableFlowEffect::AwaitingProfile,
            HeldEffect::Restored(resume) => DurableFlowEffect::Restored(resume),
            HeldEffect::Failure(error) => {
                if let Some(PendingResume::Reauthenticate(reason)) = self
                    .committed
                    .as_ref()
                    .map(|v| v.classify(Some(self.clock)))
                {
                    self.gate = Gate::Recovery(reason);
                }
                DurableFlowEffect::Failure(error)
            }
            HeldEffect::ReadRetryAvailable => DurableFlowEffect::ReadRetryAvailable,
            HeldEffect::Adoption(credentials_ticket, account_id) => {
                self.gate = Gate::Adoption(credentials_ticket);
                DurableFlowEffect::AdoptionRequired {
                    credentials_ticket,
                    account_id,
                }
            }
            HeldEffect::Cancelled => {
                self.gate = Gate::Cancelled;
                self.cancel_requested = false;
                self.in_flight = None;
                self.deferred = None;
                self.inner = AuthFlow::new(self.generation, self.instance_nonce);
                DurableFlowEffect::Cancelled
            }
        })
    }
    fn admit(&self, now_ms: u64) -> Result<(), DurableFlowError> {
        if self.pending.is_some()
            || self.in_flight.is_some()
            || self.deferred.is_some()
            || self.cancel_requested
        {
            return Err(DurableFlowError::Busy);
        }
        match self.gate {
            Gate::Active => (),
            Gate::Recovery(_) => return Err(DurableFlowError::RecoveryOnly),
            Gate::Adoption(_) => return Err(DurableFlowError::AdoptionRequired),
            Gate::Cancelled => return Err(DurableFlowError::Cancelled),
        }
        self.check_clock(now_ms)?;
        self.capacity()
    }
    fn check_clock(&self, now_ms: u64) -> Result<(), DurableFlowError> {
        if now_ms < self.clock.now_ms {
            Err(AuthError::ClockRegressed.into())
        } else {
            Ok(())
        }
    }
    fn check_network(&self, ticket: RequestTicket) -> Result<(), DurableFlowError> {
        if self.cancel_requested || self.pending.is_some() || self.in_flight != Some(ticket) {
            return Err(AuthError::StaleResponse.into());
        }
        Ok(())
    }
    fn check_receipt(&self, writer: PendingWriter, write_id: &str) -> Result<(), DurableFlowError> {
        let pending = self
            .pending
            .as_ref()
            .ok_or(DurableFlowError::AlreadyConsumed)?;
        if writer != pending.write.record().writer()
            || write_id != pending.write.record().write_id()
        {
            return Err(DurableFlowError::StaleReceipt);
        }
        Ok(())
    }
    fn capacity(&self) -> Result<(), DurableFlowError> {
        if self.sequence == u64::MAX || self.revision() == u64::MAX {
            return Err(PendingError::ExhaustedRevision.into());
        }
        Ok(())
    }
    fn request_limit(&self, kind: RequestKind, now_ms: u64) -> Option<Option<u64>> {
        let limits = self.committed.as_ref()?.limits();
        let gate = match kind {
            RequestKind::SendCode => limits.send_code,
            RequestKind::VerifyCode => limits.verify_code,
            RequestKind::SetProfile => limits.set_profile,
            RequestKind::CurrentUser => limits.current_user,
            RequestKind::Refresh => limits.refresh,
            _ => return Some(None),
        };
        match gate.classify(Some(TrustedBootClock {
            now_ms,
            ..self.clock
        })) {
            RetryStatus::Open => None,
            RetryStatus::Hold => Some(None),
            RetryStatus::Wait(delay) => Some(now_ms.checked_add(delay)),
        }
    }
}

#[cfg(test)]
mod tests;
