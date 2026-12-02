//! PRIVATE prototype. No platform, FFI, production catalog or UI activation.
//! Each descriptor requires a four-scope read/compare/store under one exclusion.
//! Opaque secret bytes are solely for secure persistence; no token getter exists.

use super::{
    CONTRACT_ID, REST_BASE_URL,
    auth::{AccountId, RequestKind, RequestTicket, SessionCandidate, VaultRecord},
    durable_flow::DurableAuthFlow,
    pending_flow::{PendingContent, PendingFlowId, PendingRecord},
    profile::{ProfileCapture, ProfileSnapshot},
};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use sha2::{Digest, Sha256};
use std::{collections::BTreeSet, fmt};

const MAX_BYTES: usize = 512 * 1024;
const JOURNAL_NS: &str = "chat.nexus.auth-adoption.v1";
const CATALOG_NS: &str = "chat.nexus.auth-catalog.v1";
const TERMINAL_NS: &str = "chat.nexus.pending-auth.v2";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    InvalidInput,
    Corrupt,
    Oversized,
    Exhausted,
    WrongBinding,
    Busy,
    ExistingAccountSettlementRequired,
    Unavailable,
    MigrationRequired,
    StaleWitness,
    AlreadyConsumed,
    UnknownOutcome,
    ReconciliationRequired,
    CancellationSettlementRequired,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Store {
    Journal,
    Account,
    Pending,
    Catalog,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Failure {
    DefinitelyNotWritten,
    OutcomeUnknown,
}

/// Actual observed bytes. Missing is explicit; an unreadable item is never None.
/// The platform must read these under the same exclusion used for mutation.
#[derive(Clone, PartialEq, Eq)]
pub struct Observation {
    pub journal: Option<Vec<u8>>,
    pub account: Option<Vec<u8>>,
    pub pending: Option<Vec<u8>>,
    pub catalog: Vec<u8>,
}
impl Observation {
    fn value(&self, store: Store) -> Option<&[u8]> {
        match store {
            Store::Journal => self.journal.as_deref(),
            Store::Account => self.account.as_deref(),
            Store::Pending => self.pending.as_deref(),
            Store::Catalog => Some(&self.catalog),
        }
    }
    fn with(&self, store: Store, bytes: Vec<u8>) -> Self {
        let mut next = self.clone();
        match store {
            Store::Journal => next.journal = Some(bytes),
            Store::Account => next.account = Some(bytes),
            Store::Pending => next.pending = Some(bytes),
            Store::Catalog => next.catalog = bytes,
        }
        next
    }
}
impl fmt::Debug for Observation {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Observation([REDACTED])")
    }
}

#[derive(Clone)]
pub struct Write {
    store: Store,
    expected_revision: u64,
    revision: u64,
    id: String,
    bytes: Vec<u8>,
    before: Observation,
}
impl Write {
    pub fn id(&self) -> &str {
        &self.id
    }
    pub fn store(&self) -> Store {
        self.store
    }
    pub fn expected_revision(&self) -> u64 {
        self.expected_revision
    }
    pub fn revision(&self) -> u64 {
        self.revision
    }
    pub fn bytes_for_secure_store(&self) -> &[u8] {
        &self.bytes
    }
    /// Mandatory immediately before the atomic store, never merely at issuance.
    pub fn verify_before_store(&self, actual: &Observation) -> Result<(), Error> {
        if actual != &self.before {
            return Err(Error::StaleWitness);
        }
        Ok(())
    }
    pub fn verify_readback(&self, actual: &Observation) -> Result<(), Error> {
        if actual != &self.before.with(self.store, self.bytes.clone()) {
            return Err(Error::StaleWitness);
        }
        Ok(())
    }
}
impl fmt::Debug for Write {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Write")
            .field("store", &self.store)
            .finish_non_exhaustive()
    }
}

#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct CatalogEntry {
    pub account_id: String,
    pub credential_revision: u64,
    pub credential_write_id: String,
}
impl fmt::Debug for CatalogEntry {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("CatalogEntry([REDACTED])")
    }
}
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct Reservation {
    adoption_id: [u8; 16],
    flow_id: [u8; 16],
    account_id: String,
}
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct Catalog {
    version: u8,
    namespace: String,
    server: String,
    contract: String,
    pub revision: u64,
    pub switch_generation: u64,
    pub active_account: Option<String>,
    pub entries: Vec<CatalogEntry>,
    reservation: Option<Reservation>,
}
impl Catalog {
    /// Explicit baseline fixture/API. Calling this is not an OS Missing proof.
    pub fn explicit_empty() -> Self {
        Self {
            version: 1,
            namespace: CATALOG_NS.into(),
            server: REST_BASE_URL.into(),
            contract: CONTRACT_ID.into(),
            revision: 0,
            switch_generation: 0,
            active_account: None,
            entries: vec![],
            reservation: None,
        }
    }
    /// An incomplete adoption owns the catalog until its durable journal is settled.
    pub fn has_reservation(&self) -> bool {
        self.reservation.is_some()
    }
    pub(crate) fn reserves_flow(&self, flow: [u8; 16]) -> bool {
        self.reservation.as_ref().is_some_and(|r| r.flow_id == flow)
    }
    pub fn encode(&self) -> Result<Vec<u8>, Error> {
        self.validate()?;
        encode(self)
    }
    pub fn decode(bytes: &[u8]) -> Result<Self, Error> {
        let value: Self = decode(bytes)?;
        value.validate()?;
        Ok(value)
    }
    fn validate(&self) -> Result<(), Error> {
        if self.version != 1
            || self.namespace != CATALOG_NS
            || self.server != REST_BASE_URL
            || self.contract != CONTRACT_ID
            || self.entries.len() > 64
        {
            return Err(Error::Corrupt);
        }
        let mut ids = BTreeSet::new();
        for entry in &self.entries {
            valid_account(&entry.account_id)?;
            if entry.credential_revision == 0
                || !valid_id(&entry.credential_write_id)
                || !ids.insert(&entry.account_id)
            {
                return Err(Error::Corrupt);
            }
        }
        if let Some(active) = &self.active_account {
            if !ids.contains(active) {
                return Err(Error::Corrupt);
            }
        }
        if let Some(reservation) = &self.reservation {
            valid_account(&reservation.account_id)?;
            if reservation.adoption_id == [0; 16]
                || reservation.flow_id == [0; 16]
                || ids.contains(&reservation.account_id)
            {
                return Err(Error::Corrupt);
            }
        }
        Ok(())
    }
    /// Synthetic/account-switch protocol helper. It never changes credentials.
    pub fn selecting(&self, account: &str) -> Result<Self, Error> {
        if !self.entries.iter().any(|v| v.account_id == account) {
            return Err(Error::WrongBinding);
        }
        let mut next = self.clone();
        next.revision = increment(next.revision)?;
        next.switch_generation = increment(next.switch_generation)?;
        next.active_account = Some(account.into());
        Ok(next)
    }
}
impl fmt::Debug for Catalog {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Catalog([REDACTED])")
    }
}

#[derive(Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Debug)]
#[serde(rename_all = "snake_case")]
enum Phase {
    Intent,
    Reserved,
    AccountInstalled,
    PendingInstalled,
    CatalogInstalled,
    Complete,
}

#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct Terminal {
    version: u8,
    namespace: String,
    server: String,
    contract: String,
    flow_id: [u8; 16],
    revision: u64,
    source_write_id: String,
    adoption_id: [u8; 16],
    account_id: String,
    account_write_id: String,
}
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct Payload {
    adoption_id: [u8; 16],
    flow_id: [u8; 16],
    account_id: String,
    ticket: RequestTicket,
    source_pending: Vec<u8>,
    source_revision: u64,
    account_bytes: Vec<u8>,
    account_write_id: String,
    profile_bytes: Vec<u8>,
    profile_ticket: RequestTicket,
    before_catalog: Vec<u8>,
    reserved_catalog: Vec<u8>,
    active_catalog: Vec<u8>,
    terminal_pending: Vec<u8>,
}
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct Journal {
    version: u8,
    namespace: String,
    server: String,
    contract: String,
    owner: [u8; 32],
    generation: u64,
    revision: u64,
    phase: Phase,
    payload: Payload,
    write_id: String,
}
impl Journal {
    fn seal(&mut self) -> Result<Vec<u8>, Error> {
        self.write_id.clear();
        self.write_id = digest(&encode(self)?);
        encode(self)
    }
    fn decode(bytes: &[u8]) -> Result<Self, Error> {
        let value: Self = decode(bytes)?;
        if value.version != 1
            || value.namespace != JOURNAL_NS
            || value.server != REST_BASE_URL
            || value.contract != CONTRACT_ID
            || value.owner == [0; 32]
            || value.revision == 0
        {
            return Err(Error::Corrupt);
        }
        let mut unsigned = value.clone();
        unsigned.write_id.clear();
        if value.write_id != digest(&encode(&unsigned)?) {
            return Err(Error::WrongBinding);
        }
        value.payload.validate()?;
        Ok(value)
    }
}
impl Payload {
    fn validate(&self) -> Result<(), Error> {
        let account = valid_account(&self.account_id)?;
        if self.adoption_id == [0; 16] {
            return Err(Error::Corrupt);
        }
        let flow = PendingFlowId::new(self.flow_id).map_err(|_| Error::WrongBinding)?;
        let source = PendingRecord::decode_bound(&self.source_pending, flow, self.source_revision)
            .map_err(|_| Error::Corrupt)?;
        let vault = VaultRecord::decode_bound(&self.account_bytes, &account, 1)
            .map_err(|_| Error::Corrupt)?;
        if vault.write_ticket() != self.ticket || vault.write_id() != self.account_write_id {
            return Err(Error::WrongBinding);
        }
        let PendingContent::AcceptedTokens {
            tokens,
            expected_id: Some(expected),
            ..
        } = source.content().map_err(|_| Error::Corrupt)?
        else {
            return Err(Error::WrongBinding);
        };
        if expected != account
            || source.writer().owner != self.ticket.owner
            || source.writer().generation != self.ticket.generation
        {
            return Err(Error::WrongBinding);
        }
        let source_candidate = SessionCandidate {
            ticket: self.ticket,
            account_id: expected,
            tokens,
        };
        if VaultRecord::from_candidate(&source_candidate, 1)
            .map_err(|_| Error::Corrupt)?
            .encode_for_vault()
            .map_err(|_| Error::Corrupt)?
            != self.account_bytes
        {
            return Err(Error::WrongBinding);
        }
        if self.profile_ticket.kind != RequestKind::CurrentUser
            || (RequestTicket {
                kind: RequestKind::PersistLogin,
                ..self.profile_ticket
            }) != self.ticket
        {
            return Err(Error::WrongBinding);
        }
        ProfileSnapshot::decode(&self.profile_bytes, &account).map_err(|_| Error::Corrupt)?;
        let before = Catalog::decode(&self.before_catalog)?;
        if before.reservation.is_some()
            || before
                .entries
                .iter()
                .any(|v| v.account_id == self.account_id)
        {
            return Err(Error::ExistingAccountSettlementRequired);
        }
        let reserved = reserved_catalog(&before, self)?;
        if reserved.encode()? != self.reserved_catalog
            || active_catalog(&reserved, self)?.encode()? != self.active_catalog
        {
            return Err(Error::WrongBinding);
        }
        let terminal = Terminal {
            version: 2,
            namespace: TERMINAL_NS.into(),
            server: REST_BASE_URL.into(),
            contract: CONTRACT_ID.into(),
            flow_id: self.flow_id,
            revision: increment(source.revision())?,
            source_write_id: source.write_id().into(),
            adoption_id: self.adoption_id,
            account_id: self.account_id.clone(),
            account_write_id: self.account_write_id.clone(),
        };
        if encode(&terminal)? != self.terminal_pending {
            return Err(Error::WrongBinding);
        }
        Ok(())
    }
}

#[derive(Debug)]
pub enum Effect {
    Persist(Write),
    CompletedNonactivating,
    CancellationSettlementRequired,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stage {
    AwaitingWrite,
    Complete,
    CancellationSettlement,
    Recovery,
}
pub struct ActivationWitness {
    pub catalog_revision: u64,
    pub switch_generation: u64,
    account_id: AccountId,
    credential_write_id: String,
    observation_fingerprint: String,
}
impl ActivationWitness {
    pub fn account_id(&self) -> &AccountId {
        &self.account_id
    }
    pub fn credential_write_id(&self) -> &str {
        &self.credential_write_id
    }
    /// The presentation executor must compare freshly read state immediately
    /// before routing. A previously emitted event is not an unconditional switch.
    pub fn verify_for_presentation(&self, actual: &Observation) -> Result<(), Error> {
        if observation_fingerprint(actual) != self.observation_fingerprint {
            return Err(Error::StaleWitness);
        }
        Ok(())
    }
}
impl fmt::Debug for ActivationWitness {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("ActivationWitness([REDACTED])")
    }
}

pub struct Authority {
    // Sole owner, retained only for profile inspection in the eventual bridge.
    _source: Option<DurableAuthFlow>,
    journal: Journal,
    actual: Observation,
    pending: Option<Write>,
    last_consumed: Option<String>,
    failure: Option<Failure>,
    cancelled: bool,
    complete: bool,
    activation_emitted: bool,
}
impl fmt::Debug for Authority {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Authority")
            .field("stage", &self.stage())
            .finish()
    }
}

impl Authority {
    /// Requires an explicitly completed legacy inventory. No import is attempted.
    pub fn begin(
        flow: DurableAuthFlow,
        ticket: RequestTicket,
        adoption_id: [u8; 16],
        actual: Observation,
        legacy_inventory_complete: bool,
    ) -> Result<(Self, Effect), (Box<DurableAuthFlow>, Error)> {
        let prepared = (|| {
            if !legacy_inventory_complete {
                return Err(Error::MigrationRequired);
            }
            if adoption_id == [0; 16] || actual.journal.is_some() {
                return Err(Error::InvalidInput);
            }
            if actual.account.is_some() {
                return Err(Error::ExistingAccountSettlementRequired);
            }
            let (candidate, source) = flow
                .adoption_source(ticket)
                .map_err(|_| Error::WrongBinding)?;
            let capture = flow
                .profile_capture(ticket)
                .map_err(|_| Error::WrongBinding)?;
            let ProfileCapture::Available(profile) = capture.result() else {
                return Err(Error::Corrupt);
            };
            let profile_bytes = profile
                .encode_for_local_snapshot()
                .map_err(|_| Error::Corrupt)?;
            let source_bytes = source.encode_for_vault().map_err(|_| Error::Corrupt)?;
            if actual.pending.as_deref() != Some(source_bytes.as_slice()) {
                return Err(Error::StaleWitness);
            }
            let before = Catalog::decode(&actual.catalog)?;
            if before.reservation.is_some()
                || before
                    .entries
                    .iter()
                    .any(|v| v.account_id == candidate.account_id.as_str())
            {
                return Err(Error::ExistingAccountSettlementRequired);
            }
            let vault = VaultRecord::from_candidate(&candidate, 1).map_err(|_| Error::Corrupt)?;
            let mut payload = Payload {
                adoption_id,
                flow_id: source.flow_id().bytes(),
                account_id: candidate.account_id.as_str().into(),
                ticket,
                source_pending: source_bytes,
                source_revision: source.revision(),
                account_bytes: vault.encode_for_vault().map_err(|_| Error::Corrupt)?,
                account_write_id: vault.write_id().into(),
                profile_bytes,
                profile_ticket: capture.current_user_ticket(),
                before_catalog: actual.catalog.clone(),
                reserved_catalog: vec![],
                active_catalog: vec![],
                terminal_pending: vec![],
            };
            let reserved = reserved_catalog(&before, &payload)?;
            payload.reserved_catalog = reserved.encode()?;
            payload.active_catalog = active_catalog(&reserved, &payload)?.encode()?;
            payload.terminal_pending = encode(&Terminal {
                version: 2,
                namespace: TERMINAL_NS.into(),
                server: REST_BASE_URL.into(),
                contract: CONTRACT_ID.into(),
                flow_id: payload.flow_id,
                revision: increment(source.revision())?,
                source_write_id: source.write_id().into(),
                adoption_id,
                account_id: payload.account_id.clone(),
                account_write_id: payload.account_write_id.clone(),
            })?;
            payload.validate()?;
            let mut journal = Journal {
                version: 1,
                namespace: JOURNAL_NS.into(),
                server: REST_BASE_URL.into(),
                contract: CONTRACT_ID.into(),
                owner: ticket.owner,
                generation: ticket.generation,
                revision: 1,
                phase: Phase::Intent,
                payload,
                write_id: String::new(),
            };
            journal.seal()?; // Validate the full envelope before consuming the caller's flow.
            Ok(journal)
        })();
        let journal = match prepared {
            Ok(v) => v,
            Err(e) => return Err((Box::new(flow), e)),
        };
        let mut this = Self {
            _source: Some(flow),
            journal,
            actual,
            pending: None,
            last_consumed: None,
            failure: None,
            cancelled: false,
            complete: false,
            activation_emitted: false,
        };
        let effect = match this.persist_journal(false) {
            Ok(value) => value,
            Err(error) => {
                return Err((Box::new(this._source.take().expect("owned source")), error));
            }
        };
        Ok((this, effect))
    }
    pub fn stage(&self) -> Stage {
        if self.cancelled {
            Stage::CancellationSettlement
        } else if self.complete {
            Stage::Complete
        } else if self.pending.is_some() {
            Stage::AwaitingWrite
        } else {
            Stage::Recovery
        }
    }
    pub fn pending_write(&self) -> Option<&Write> {
        self.pending.as_ref()
    }
    pub fn failed(&mut self, id: &str, failure: Failure) -> Result<(), Error> {
        if self.pending.as_ref().is_none_or(|v| v.id != id) {
            return Err(Error::WrongBinding);
        }
        if self.failure != Some(Failure::OutcomeUnknown) {
            self.failure = Some(failure);
        }
        Ok(())
    }
    pub fn retry(&self) -> Result<Effect, Error> {
        self.pending.clone().map(Effect::Persist).ok_or(Error::Busy)
    }
    pub fn acknowledge(&mut self, id: &str, actual: Observation) -> Result<Effect, Error> {
        if self.last_consumed.as_deref() == Some(id) {
            return Err(Error::AlreadyConsumed);
        }
        let write = self.pending.as_ref().ok_or(Error::Busy)?;
        if write.id != id {
            return Err(Error::WrongBinding);
        }
        write.verify_readback(&actual)?;
        let store = write.store;
        self.pending = None;
        self.failure = None;
        self.last_consumed = Some(id.into());
        self.actual = actual;
        if self.cancelled {
            return Ok(Effect::CancellationSettlementRequired);
        }
        if store == Store::Journal {
            return self.after_journal();
        }
        self.journal.phase = match store {
            Store::Catalog if self.journal.phase == Phase::Intent => Phase::Reserved,
            Store::Account => Phase::AccountInstalled,
            Store::Pending => Phase::PendingInstalled,
            Store::Catalog => Phase::CatalogInstalled,
            Store::Journal => unreachable!(),
        };
        self.persist_journal(true)
    }
    /// Volatile stop fence only. The caller MUST durably retain cancellation intent
    /// before releasing this owner or attempting restore. Full journaled cancel
    /// continuation/revocation is not implemented; this is never Cancelled.
    /// Deliberately no fake cancel completion, even after observed account Missing.
    pub fn request_cancel(&mut self) -> Effect {
        self.cancelled = true;
        Effect::CancellationSettlementRequired
    }
    pub fn activation_witness(&mut self, actual: &Observation) -> Result<ActivationWitness, Error> {
        if self.cancelled {
            return Err(Error::CancellationSettlementRequired);
        }
        if !self.complete || self.activation_emitted {
            return Err(Error::Busy);
        }
        if actual != &self.actual {
            return Err(Error::StaleWitness);
        }
        let catalog = Catalog::decode(&actual.catalog)?;
        if actual.account.as_deref() != Some(self.journal.payload.account_bytes.as_slice())
            || catalog.active_account.as_deref() != Some(&self.journal.payload.account_id)
        {
            return Err(Error::WrongBinding);
        }
        self.activation_emitted = true;
        Ok(ActivationWitness {
            catalog_revision: catalog.revision,
            switch_generation: catalog.switch_generation,
            account_id: valid_account(&self.journal.payload.account_id)?,
            credential_write_id: self.journal.payload.account_write_id.clone(),
            observation_fingerprint: observation_fingerprint(actual),
        })
    }
    /// Claim a validated journal only after an actual, exclusively observed prefix.
    /// Already prepared payloads/tickets remain unchanged. Complete is observational.
    pub fn restore(
        actual: Observation,
        flow_id: [u8; 16],
        adoption_id: [u8; 16],
        new_owner: [u8; 32],
        generation: u64,
    ) -> Result<(Self, Effect), Error> {
        let mut journal = Journal::decode(actual.journal.as_deref().ok_or(Error::Unavailable)?)?;
        if journal.payload.flow_id != flow_id
            || journal.payload.adoption_id != adoption_id
            || new_owner == [0; 32]
            || new_owner == journal.owner
            || generation <= journal.generation
        {
            return Err(Error::WrongBinding);
        }
        let complete = journal.phase == Phase::Complete;
        if !complete {
            journal.phase = reconcile_prefix(&journal, &actual)?;
        }
        journal.owner = new_owner;
        journal.generation = generation;
        let mut this = Self {
            _source: None,
            journal,
            actual,
            pending: None,
            last_consumed: None,
            failure: None,
            cancelled: false,
            complete,
            activation_emitted: complete,
        };
        if complete {
            return Ok((this, Effect::CompletedNonactivating));
        }
        let effect = this.persist_journal(true)?;
        Ok((this, effect))
    }
    fn after_journal(&mut self) -> Result<Effect, Error> {
        let p = &self.journal.payload;
        match self.journal.phase {
            Phase::Intent => self.issue(
                Store::Catalog,
                Catalog::decode(&p.before_catalog)?.revision,
                p.reserved_catalog.clone(),
            ),
            Phase::Reserved => self.issue(Store::Account, 0, p.account_bytes.clone()),
            Phase::AccountInstalled => self.issue(
                Store::Pending,
                p.source_revision,
                p.terminal_pending.clone(),
            ),
            Phase::PendingInstalled => self.issue(
                Store::Catalog,
                Catalog::decode(&p.reserved_catalog)?.revision,
                p.active_catalog.clone(),
            ),
            Phase::CatalogInstalled => {
                self.journal.phase = Phase::Complete;
                self.persist_journal(true)
            }
            Phase::Complete => {
                self.complete = true;
                Ok(Effect::CompletedNonactivating)
            }
        }
    }
    fn persist_journal(&mut self, advance: bool) -> Result<Effect, Error> {
        if advance {
            self.journal.revision = increment(self.journal.revision)?;
        }
        let bytes = self.journal.seal()?;
        self.issue(Store::Journal, self.journal.revision - 1, bytes)
    }
    fn issue(
        &mut self,
        store: Store,
        expected_revision: u64,
        bytes: Vec<u8>,
    ) -> Result<Effect, Error> {
        if self.pending.is_some() {
            return Err(Error::Busy);
        }
        let id = digest(&encode(&(
            "nexus-auth-adoption-write-v1",
            store_code(store),
            expected_revision,
            digest(&bytes),
            observation_fingerprint(&self.actual),
        ))?);
        let write = Write {
            store,
            expected_revision,
            revision: increment(expected_revision)?,
            id,
            bytes,
            before: self.actual.clone(),
        };
        self.pending = Some(write.clone());
        Ok(Effect::Persist(write))
    }
}

fn reconcile_prefix(journal: &Journal, actual: &Observation) -> Result<Phase, Error> {
    let p = &journal.payload;
    let observed = match (
        actual.catalog.as_slice(),
        actual.account.as_deref(),
        actual.pending.as_deref(),
    ) {
        (c, None, Some(s)) if c == p.before_catalog && s == p.source_pending => Phase::Intent,
        (c, None, Some(s)) if c == p.reserved_catalog && s == p.source_pending => Phase::Reserved,
        (c, Some(a), Some(s))
            if c == p.reserved_catalog && a == p.account_bytes && s == p.source_pending =>
        {
            Phase::AccountInstalled
        }
        (c, Some(a), Some(s))
            if c == p.reserved_catalog && a == p.account_bytes && s == p.terminal_pending =>
        {
            Phase::PendingInstalled
        }
        (c, Some(a), Some(s))
            if c == p.active_catalog && a == p.account_bytes && s == p.terminal_pending =>
        {
            Phase::CatalogInstalled
        }
        _ => return Err(Error::ReconciliationRequired),
    };
    let index = |phase| match phase {
        Phase::Intent => 0,
        Phase::Reserved => 1,
        Phase::AccountInstalled => 2,
        Phase::PendingInstalled => 3,
        Phase::CatalogInstalled => 4,
        Phase::Complete => 5,
    };
    if index(observed) < index(journal.phase) || index(observed) > index(journal.phase) + 1 {
        return Err(Error::ReconciliationRequired);
    }
    Ok(observed)
}
fn reserved_catalog(before: &Catalog, p: &Payload) -> Result<Catalog, Error> {
    let mut value = before.clone();
    value.revision = increment(value.revision)?;
    value.reservation = Some(Reservation {
        adoption_id: p.adoption_id,
        flow_id: p.flow_id,
        account_id: p.account_id.clone(),
    });
    Ok(value)
}
fn active_catalog(reserved: &Catalog, p: &Payload) -> Result<Catalog, Error> {
    let mut value = reserved.clone();
    value.revision = increment(value.revision)?;
    value.switch_generation = increment(value.switch_generation)?;
    value.reservation = None;
    value.entries.push(CatalogEntry {
        account_id: p.account_id.clone(),
        credential_revision: 1,
        credential_write_id: p.account_write_id.clone(),
    });
    value.active_account = Some(p.account_id.clone());
    Ok(value)
}
fn observation_fingerprint(observation: &Observation) -> String {
    let mut hash = Sha256::new();
    hash.update(b"nexus-auth-adoption-observation-v1");
    for store in [
        Store::Journal,
        Store::Account,
        Store::Pending,
        Store::Catalog,
    ] {
        hash.update([store_code(store)]);
        match observation.value(store) {
            None => hash.update([0]),
            Some(bytes) => {
                hash.update([1]);
                hash.update((bytes.len() as u64).to_be_bytes());
                hash.update(bytes);
            }
        }
    }
    hash.finalize().iter().map(|v| format!("{v:02x}")).collect()
}
fn store_code(store: Store) -> u8 {
    match store {
        Store::Journal => 1,
        Store::Account => 2,
        Store::Pending => 3,
        Store::Catalog => 4,
    }
}
fn increment(v: u64) -> Result<u64, Error> {
    v.checked_add(1).ok_or(Error::Exhausted)
}
fn valid_account(value: &str) -> Result<AccountId, Error> {
    let id = AccountId::parse(value).map_err(|_| Error::Corrupt)?;
    if id.as_str() != value {
        return Err(Error::Corrupt);
    }
    Ok(id)
}
fn valid_id(value: &str) -> bool {
    value.len() == 64
        && value
            .bytes()
            .all(|v| v.is_ascii_digit() || (b'a'..=b'f').contains(&v))
}
fn encode<T: Serialize>(value: &T) -> Result<Vec<u8>, Error> {
    let bytes = serde_json::to_vec(value).map_err(|_| Error::Corrupt)?;
    if bytes.len() > MAX_BYTES {
        return Err(Error::Oversized);
    }
    Ok(bytes)
}
fn decode<T: DeserializeOwned + Serialize>(bytes: &[u8]) -> Result<T, Error> {
    if bytes.is_empty() || bytes.len() > MAX_BYTES {
        return Err(Error::Oversized);
    }
    let value: T = serde_json::from_slice(bytes).map_err(|_| Error::Corrupt)?;
    if encode(&value)? != bytes {
        return Err(Error::Corrupt);
    }
    Ok(value)
}
fn digest(bytes: &[u8]) -> String {
    Sha256::digest(bytes)
        .iter()
        .map(|v| format!("{v:02x}"))
        .collect()
}

#[cfg(test)]
pub(crate) mod tests;

/// Sole-owner durable lifecycle prototype, including cancellation and compaction.
pub mod lifecycle;
