//! Private integrated lifecycle. No I/O. Its scoped four-store descriptor MUST
//! be checked and mutated under one real cross-process exclusion. A snapshot
//! alone is not cancellation proof; the committed intent fences old descriptors.
use super::*;
use crate::server::auth::{DurableAuthSession, DurableSessionEffect, VaultState, VaultWrite};

pub(crate) const ACCOUNT_VAULT_SERVICE: &str = "chat.nexus.rust-auth.vault.v1";
pub(crate) fn account_vault_selector(account: &AccountId) -> String {
    digest(format!("{}\0{}", REST_BASE_URL, account.as_str()).as_bytes())
}

const CANCEL_KIND: &str = "adoption_cancel";
const TERMINAL_KIND: &str = "adoption_terminal";

#[derive(Clone)]
pub struct Scope {
    store: Store,
    flow: [u8; 16],
    adoption: [u8; 16],
    account: AccountId,
}
impl Scope {
    pub fn for_candidate(
        flow: &DurableAuthFlow,
        ticket: RequestTicket,
        adoption: [u8; 16],
    ) -> Result<Self, Error> {
        if adoption == [0; 16] {
            return Err(Error::InvalidInput);
        }
        let (candidate, record) = flow
            .adoption_source(ticket)
            .map_err(|_| Error::WrongBinding)?;
        Ok(Self {
            store: Store::Journal,
            flow: record.flow_id().bytes(),
            adoption,
            account: candidate.account_id,
        })
    }

    pub(crate) fn with_store(&self, store: Store) -> Self {
        let mut result = self.clone();
        result.store = store;
        result
    }
    pub fn store(&self) -> Store {
        self.store
    }
    pub fn flow_id(&self) -> [u8; 16] {
        self.flow
    }
    pub fn adoption_id(&self) -> [u8; 16] {
        self.adoption
    }
    pub fn account_id(&self) -> &AccountId {
        &self.account
    }
    pub fn server(&self) -> &'static str {
        REST_BASE_URL
    }
    pub fn contract(&self) -> &'static str {
        CONTRACT_ID
    }
    pub fn service(&self) -> &'static str {
        match self.store {
            Store::Journal => JOURNAL_NS,
            Store::Account => ACCOUNT_VAULT_SERVICE,
            Store::Pending => "chat.nexus.rust-pending-auth.v1",
            Store::Catalog => CATALOG_NS,
        }
    }
    /// Fixed store selectors. Journal is per flow (not per adoption attempt),
    /// catalog is global for server/contract, and existing vault keys stay exact.
    pub fn storage_key(&self) -> String {
        match self.store {
            Store::Account => account_vault_selector(&self.account),
            Store::Pending => {
                let mut bytes = format!(
                    "chat.nexus.pending-auth.v1\0{}\0{}\0",
                    REST_BASE_URL, CONTRACT_ID
                )
                .into_bytes();
                bytes.extend_from_slice(&self.flow);
                format!("pending-auth-v1:{}", digest(&bytes))
            }
            Store::Journal => {
                let mut bytes =
                    format!("{}\0{}\0{}\0", JOURNAL_NS, REST_BASE_URL, CONTRACT_ID).into_bytes();
                bytes.extend_from_slice(&self.flow);
                format!("adoption-flow-v1:{}", digest(&bytes))
            }
            Store::Catalog => format!(
                "catalog-v1:{}",
                digest(format!("{}\0{}\0{}", CATALOG_NS, REST_BASE_URL, CONTRACT_ID).as_bytes())
            ),
        }
    }
}
impl fmt::Debug for Scope {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Scope([REDACTED])")
    }
}
#[derive(Clone, Debug)]
pub struct ScopedWrite {
    scope: Scope,
    write: Write,
}
impl ScopedWrite {
    pub fn scope(&self) -> &Scope {
        &self.scope
    }
    pub fn descriptor(&self) -> &Write {
        &self.write
    }
}
#[derive(Debug)]
pub enum Outcome {
    Persist(Box<ScopedWrite>),
    CompletedNonactivating,
    Cancelled,
    CancelledNonactivating,
}

/// v1 active records and v2 terminal records are deliberately distinct types.
/// No terminal branch can be supplied to DurableAuthFlow::restore.
pub enum PendingDisposition {
    Active(Box<PendingRecord>),
    Adopted,
    Cancelled,
}
impl fmt::Debug for PendingDisposition {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::Active(_) => "Active([REDACTED])",
            Self::Adopted => "Adopted",
            Self::Cancelled => "Cancelled",
        })
    }
}

#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct CancelledPending {
    version: u8,
    namespace: String,
    server: String,
    contract: String,
    flow_id: [u8; 16],
    revision: u64,
    adoption_id: [u8; 16],
    account_id: String,
    source_pending_hash: String,
    intent_binding: String,
    revoked_write_id: Option<String>,
    write_id: String,
}
impl CancelledPending {
    fn seal(&mut self) -> Result<Vec<u8>, Error> {
        self.write_id.clear();
        self.write_id = digest(&encode(self)?);
        encode(self)
    }
    fn decode(bytes: &[u8], flow: [u8; 16], revision: u64) -> Result<Self, Error> {
        let value: Self = decode(bytes)?;
        if value.version != 2
            || value.namespace != TERMINAL_NS
            || value.server != REST_BASE_URL
            || value.contract != CONTRACT_ID
            || value.flow_id != flow
            || value.flow_id == [0; 16]
            || value.adoption_id == [0; 16]
            || value.revision != revision
            || revision == 0
            || !valid_id(&value.source_pending_hash)
            || !valid_id(&value.intent_binding)
            || value
                .revoked_write_id
                .as_ref()
                .is_some_and(|v| !valid_id(v))
        {
            return Err(Error::WrongBinding);
        }
        valid_account(&value.account_id)?;
        let mut unsigned = value.clone();
        unsigned.write_id.clear();
        if value.write_id != digest(&encode(&unsigned)?) {
            return Err(Error::WrongBinding);
        }
        Ok(value)
    }
}

pub fn read_pending(
    bytes: &[u8],
    flow: [u8; 16],
    revision: u64,
) -> Result<PendingDisposition, Error> {
    if bytes.is_empty() || bytes.len() > MAX_BYTES {
        return Err(Error::Oversized);
    }
    // This header only selects a strict decoder. Malformed/unknown v2 NEVER
    // falls back to v1 or Missing; canonical decoders reject duplicate headers.
    let header: serde_json::Value = serde_json::from_slice(bytes).map_err(|_| Error::Corrupt)?;
    match header.get("version").and_then(|v| v.as_u64()) {
        Some(1) => Ok(PendingDisposition::Active(Box::new(
            PendingRecord::decode_bound(
                bytes,
                PendingFlowId::new(flow).map_err(|_| Error::WrongBinding)?,
                revision,
            )
            .map_err(|_| Error::Corrupt)?,
        ))),
        Some(2) if header.get("intent_binding").is_some() => {
            CancelledPending::decode(bytes, flow, revision)?;
            Ok(PendingDisposition::Cancelled)
        }
        Some(2) => {
            let value: Terminal = decode(bytes)?;
            if value.version != 2
                || value.namespace != TERMINAL_NS
                || value.server != REST_BASE_URL
                || value.contract != CONTRACT_ID
                || value.flow_id != flow
                || flow == [0; 16]
                || value.adoption_id == [0; 16]
                || value.revision != revision
                || revision == 0
                || !valid_id(&value.source_write_id)
                || !valid_id(&value.account_write_id)
            {
                return Err(Error::WrongBinding);
            }
            valid_account(&value.account_id)?;
            Ok(PendingDisposition::Adopted)
        }
        _ => Err(Error::MigrationRequired),
    }
}

#[derive(Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Debug)]
#[serde(rename_all = "snake_case")]
enum Completion {
    Adopted,
    Cancelled,
}
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct Compact {
    version: u8,
    kind: String,
    namespace: String,
    server: String,
    contract: String,
    flow_id: [u8; 16],
    adoption_id: [u8; 16],
    account_id: String,
    owner: [u8; 32],
    generation: u64,
    revision: u64,
    source_journal_hash: String,
    completion: Completion,
    account_revision: Option<u64>,
    account_write_id: Option<String>,
    account_hash: Option<String>,
    pending_revision: u64,
    pending_hash: String,
    catalog_revision: u64,
    switch_generation: u64,
    catalog_hash: String,
    profile_bytes: Option<Vec<u8>>,
    write_id: String,
}
impl Compact {
    fn seal(&mut self) -> Result<Vec<u8>, Error> {
        self.write_id.clear();
        self.write_id = digest(&encode(self)?);
        encode(self)
    }
    fn decode(bytes: &[u8], flow: [u8; 16], adoption: [u8; 16]) -> Result<Self, Error> {
        let value: Self = decode(bytes)?;
        if value.version != 3
            || value.kind != TERMINAL_KIND
            || value.namespace != JOURNAL_NS
            || value.server != REST_BASE_URL
            || value.contract != CONTRACT_ID
            || value.flow_id != flow
            || value.adoption_id != adoption
            || flow == [0; 16]
            || adoption == [0; 16]
            || value.owner == [0; 32]
            || value.revision == 0
            || value.pending_revision == 0
        {
            return Err(Error::WrongBinding);
        }
        let account = valid_account(&value.account_id)?;
        for id in [
            &value.source_journal_hash,
            &value.pending_hash,
            &value.catalog_hash,
        ] {
            if !valid_id(id) {
                return Err(Error::Corrupt);
            }
        }
        match (
            &value.account_revision,
            &value.account_write_id,
            &value.account_hash,
        ) {
            (None, None, None) if value.completion == Completion::Cancelled => {}
            (Some(revision), Some(id), Some(hash))
                if *revision
                    == if value.completion == Completion::Adopted {
                        1
                    } else {
                        2
                    }
                    && valid_id(id)
                    && valid_id(hash) => {}
            _ => return Err(Error::Corrupt),
        }
        match (&value.profile_bytes, value.completion) {
            (Some(bytes), Completion::Adopted) => {
                ProfileSnapshot::decode(bytes, &account).map_err(|_| Error::Corrupt)?;
            }
            (None, Completion::Cancelled) => {}
            _ => return Err(Error::Corrupt),
        }
        let mut unsigned = value.clone();
        unsigned.write_id.clear();
        if value.write_id != digest(&encode(&unsigned)?) {
            return Err(Error::WrongBinding);
        }
        Ok(value)
    }
}

#[derive(Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Debug)]
#[serde(rename_all = "snake_case")]
enum CancelPhase {
    Intent,
    AccountSettled,
    PendingCancelled,
    CatalogCancelled,
    Complete,
}
#[derive(Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
enum BeforePending {
    Source,
    Adopted,
}
// Cancellation needs credential binding and original selection provenance, not
// the entire profile or three copies of the initial account catalog.
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct CancelSource {
    adoption_id: [u8; 16],
    flow_id: [u8; 16],
    account_id: String,
    ticket: RequestTicket,
    source_pending: Vec<u8>,
    source_revision: u64,
    account_bytes: Vec<u8>,
    account_write_id: String,
    previous_active: Option<String>,
    previous_switch_generation: u64,
    terminal_pending: Vec<u8>,
}
trait SourceIdentity {
    fn flow(&self) -> [u8; 16];
    fn adoption(&self) -> [u8; 16];
    fn account(&self) -> &str;
    fn account_write(&self) -> &str;
    fn previous_selection(&self) -> Result<(Option<String>, u64), Error>;
}
impl SourceIdentity for Payload {
    fn flow(&self) -> [u8; 16] {
        self.flow_id
    }
    fn adoption(&self) -> [u8; 16] {
        self.adoption_id
    }
    fn account(&self) -> &str {
        &self.account_id
    }
    fn account_write(&self) -> &str {
        &self.account_write_id
    }
    fn previous_selection(&self) -> Result<(Option<String>, u64), Error> {
        let c = Catalog::decode(&self.before_catalog)?;
        Ok((c.active_account, c.switch_generation))
    }
}
impl SourceIdentity for CancelSource {
    fn flow(&self) -> [u8; 16] {
        self.flow_id
    }
    fn adoption(&self) -> [u8; 16] {
        self.adoption_id
    }
    fn account(&self) -> &str {
        &self.account_id
    }
    fn account_write(&self) -> &str {
        &self.account_write_id
    }
    fn previous_selection(&self) -> Result<(Option<String>, u64), Error> {
        Ok((
            self.previous_active.clone(),
            self.previous_switch_generation,
        ))
    }
}
impl CancelSource {
    fn from_payload(p: &Payload) -> Result<Self, Error> {
        let (previous_active, previous_switch_generation) = p.previous_selection()?;
        let source = Self {
            adoption_id: p.adoption_id,
            flow_id: p.flow_id,
            account_id: p.account_id.clone(),
            ticket: p.ticket,
            source_pending: p.source_pending.clone(),
            source_revision: p.source_revision,
            account_bytes: p.account_bytes.clone(),
            account_write_id: p.account_write_id.clone(),
            previous_active,
            previous_switch_generation,
            terminal_pending: p.terminal_pending.clone(),
        };
        source.validate()?;
        Ok(source)
    }
    fn validate(&self) -> Result<(), Error> {
        let account = valid_account(&self.account_id)?;
        if self.adoption_id == [0; 16] {
            return Err(Error::WrongBinding);
        }
        if let Some(previous) = &self.previous_active {
            valid_account(previous)?;
            if previous == &self.account_id {
                return Err(Error::WrongBinding);
            }
        }
        let source = PendingRecord::decode_bound(
            &self.source_pending,
            PendingFlowId::new(self.flow_id).map_err(|_| Error::WrongBinding)?,
            self.source_revision,
        )
        .map_err(|_| Error::Corrupt)?;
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
        let candidate = SessionCandidate {
            ticket: self.ticket,
            account_id: expected,
            tokens,
        };
        let vault = VaultRecord::from_candidate(&candidate, 1).map_err(|_| Error::Corrupt)?;
        if vault.write_id() != self.account_write_id
            || vault.encode_for_vault().map_err(|_| Error::Corrupt)? != self.account_bytes
        {
            return Err(Error::WrongBinding);
        }
        let expected = Terminal {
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
        if encode(&expected)? != self.terminal_pending {
            return Err(Error::WrongBinding);
        }
        Ok(())
    }
}
// Canonical Catalog fields are fixed strings/UUIDs/identities/u64 plus at most
// 64 entries; 16KiB bounds the full record even at maximum integer widths.
const MAX_CATALOG_BYTES: usize = 16 * 1024;
const CANCEL_FIXED_HEADROOM: usize = 2 * (4 * MAX_CATALOG_BYTES + 2) + 16 * 1024;
fn preflight_cancellation(p: &Payload) -> Result<(), Error> {
    let source = CancelSource::from_payload(p)?;
    if encode(&source)?
        .len()
        .checked_add(CANCEL_FIXED_HEADROOM)
        .is_none_or(|size| size > MAX_BYTES)
    {
        return Err(Error::Oversized);
    }
    source
        .previous_switch_generation
        .checked_add(2)
        .ok_or(Error::Exhausted)?;
    Ok(())
}

#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct CancelPlan {
    source: CancelSource,
    account_was_installed: bool,
    before_pending: BeforePending,
    initial_catalog_hash: String,
    revoke_bytes: Option<Vec<u8>>,
    cancelled_pending: Vec<u8>,
    intent_binding: String,
}
impl CancelPlan {
    fn before_account(&self) -> Option<&[u8]> {
        self.account_was_installed
            .then_some(self.source.account_bytes.as_slice())
    }
    fn settled_account(&self) -> Option<&[u8]> {
        self.revoke_bytes.as_deref()
    }
    fn pending_before(&self) -> &[u8] {
        match self.before_pending {
            BeforePending::Source => &self.source.source_pending,
            BeforePending::Adopted => &self.source.terminal_pending,
        }
    }
    fn pending_revision(&self) -> u64 {
        self.source.source_revision + u64::from(self.before_pending == BeforePending::Adopted)
    }
    fn binding(&self) -> Result<String, Error> {
        Ok(digest(&encode(&(
            "nexus-cancellation-intent-v1",
            self.source.flow_id,
            self.source.adoption_id,
            &self.source.account_id,
            self.source.account_write_id.clone(),
            self.account_was_installed,
            digest(self.pending_before()),
            &self.initial_catalog_hash,
            self.revoke_bytes.as_ref().map(|v| digest(v)),
        ))?))
    }
    fn validate(&self) -> Result<(), Error> {
        self.source.validate()?;
        let account = valid_account(&self.source.account_id)?;
        let revoked = match &self.revoke_bytes {
            None if !self.account_was_installed => None,
            Some(bytes) if self.account_was_installed => {
                let record =
                    VaultRecord::decode_bound(bytes, &account, 2).map_err(|_| Error::Corrupt)?;
                if record.state() != VaultState::Revoked
                    || record.write_ticket().kind != RequestKind::PersistRevocation
                {
                    return Err(Error::WrongBinding);
                }
                Some(record)
            }
            _ => return Err(Error::WrongBinding),
        };
        if self.before_pending == BeforePending::Adopted && !self.account_was_installed {
            return Err(Error::WrongBinding);
        }
        if self.intent_binding != self.binding()? {
            return Err(Error::WrongBinding);
        }
        let terminal = CancelledPending::decode(
            &self.cancelled_pending,
            self.source.flow_id,
            increment(self.pending_revision())?,
        )?;
        if terminal.adoption_id != self.source.adoption_id
            || terminal.account_id != self.source.account_id
            || terminal.source_pending_hash != digest(self.pending_before())
            || terminal.intent_binding != self.intent_binding
            || terminal.revoked_write_id != revoked.as_ref().map(|v| v.write_id().to_string())
        {
            return Err(Error::WrongBinding);
        }
        if !valid_id(&self.initial_catalog_hash) {
            return Err(Error::WrongBinding);
        }
        Ok(())
    }
}
#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
struct CancelJournal {
    version: u8,
    kind: String,
    namespace: String,
    server: String,
    contract: String,
    owner: [u8; 32],
    generation: u64,
    revision: u64,
    phase: CancelPhase,
    plan: CancelPlan,
    catalog_before: Vec<u8>,
    catalog_after: Vec<u8>,
    write_id: String,
}
impl CancelJournal {
    fn seal(&mut self) -> Result<Vec<u8>, Error> {
        self.write_id.clear();
        self.write_id = digest(&encode(self)?);
        encode(self)
    }
    fn decode(bytes: &[u8]) -> Result<Self, Error> {
        let value: Self = decode(bytes)?;
        if value.version != 2
            || value.kind != CANCEL_KIND
            || value.namespace != JOURNAL_NS
            || value.server != REST_BASE_URL
            || value.contract != CONTRACT_ID
            || value.owner == [0; 32]
            || value.revision == 0
        {
            return Err(Error::WrongBinding);
        }
        let mut unsigned = value.clone();
        unsigned.write_id.clear();
        if value.write_id != digest(&encode(&unsigned)?) {
            return Err(Error::WrongBinding);
        }
        value.plan.validate()?;
        if value.catalog_before.len() > MAX_CATALOG_BYTES
            || value.catalog_after.len() > MAX_CATALOG_BYTES
        {
            return Err(Error::Oversized);
        }
        if cleanup_catalog(&Catalog::decode(&value.catalog_before)?, &value.plan.source)?
            .encode()?
            != value.catalog_after
        {
            return Err(Error::WrongBinding);
        }
        Ok(value)
    }
}

struct CancelAuthority {
    journal: CancelJournal,
    actual: Observation,
    pending: Option<Write>,
    last_consumed: Option<String>,
    failure: Option<Failure>,
    // Kept only until the first cancellation intent commits. It permits exact
    // reconciliation if the previously issued adoption write wins the race.
    start: Option<CancelStart>,
}
struct CancelStart {
    source: Box<Authority>,
    extra_journal: Option<Vec<u8>>,
    nonce: [u8; 16],
    generation: u64,
    now_ms: u64,
}
impl CancelAuthority {
    fn begin(
        start: CancelStart,
        actual: Observation,
    ) -> Result<(Self, Write), (CancelStart, Error)> {
        let prepared = (|| {
            if start.nonce == [0; 16]
                || start.generation <= start.source.journal.generation
                || start.source.activation_emitted
            {
                return Err(Error::CancellationSettlementRequired);
            }
            validate_cancel_observation(&start.source, start.extra_journal.as_deref(), &actual)?;
            let source = CancelSource::from_payload(&start.source.journal.payload)?;
            let account_was_installed = actual.account.is_some();
            let before_pending =
                if actual.pending.as_deref() == Some(source.source_pending.as_slice()) {
                    BeforePending::Source
                } else {
                    BeforePending::Adopted
                };
            let revoke_bytes = if account_was_installed {
                let mut session = DurableAuthSession::restore(
                    valid_account(&source.account_id)?,
                    1,
                    start.generation,
                    start.nonce,
                    &source.account_bytes,
                    start.now_ms,
                )
                .map_err(|_| Error::Corrupt)?;
                let DurableSessionEffect::Persist(w) = session
                    .begin_local_revoke(start.now_ms)
                    .map_err(|_| Error::Corrupt)?
                else {
                    return Err(Error::Corrupt);
                };
                // The existing authority verifies the actual bytes when the
                // account readback returns; this persisted exact write is reused.
                Some(w.record.encode_for_vault().map_err(|_| Error::Corrupt)?)
            } else {
                None
            };
            let mut plan = CancelPlan {
                source,
                account_was_installed,
                before_pending,
                initial_catalog_hash: digest(&actual.catalog),
                revoke_bytes,
                cancelled_pending: vec![],
                intent_binding: String::new(),
            };
            plan.intent_binding = plan.binding()?;
            let revoked_id = plan
                .revoke_bytes
                .as_ref()
                .map(|v| {
                    VaultRecord::decode_bound(v, &valid_account(&plan.source.account_id)?, 2)
                        .map(|r| r.write_id().to_string())
                        .map_err(|_| Error::Corrupt)
                })
                .transpose()?;
            plan.cancelled_pending = CancelledPending {
                version: 2,
                namespace: TERMINAL_NS.into(),
                server: REST_BASE_URL.into(),
                contract: CONTRACT_ID.into(),
                flow_id: plan.source.flow_id,
                revision: increment(plan.pending_revision())?,
                adoption_id: plan.source.adoption_id,
                account_id: plan.source.account_id.clone(),
                source_pending_hash: digest(plan.pending_before()),
                intent_binding: plan.intent_binding.clone(),
                revoked_write_id: revoked_id,
                write_id: String::new(),
            }
            .seal()?;
            let catalog_after =
                cleanup_catalog(&Catalog::decode(&actual.catalog)?, &plan.source)?.encode()?;
            plan.validate()?;
            let previous_revision = journal_revision(actual.journal.as_deref())?;
            previous_revision.checked_add(12).ok_or(Error::Exhausted)?;
            let revision = increment(previous_revision)?;
            let owner = Sha256::digest(encode(&(
                "nexus-adoption-cancel-owner-v1",
                start.nonce,
                plan.source.flow_id,
                plan.source.adoption_id,
            ))?)
            .into();
            let mut journal = CancelJournal {
                version: 2,
                kind: CANCEL_KIND.into(),
                namespace: JOURNAL_NS.into(),
                server: REST_BASE_URL.into(),
                contract: CONTRACT_ID.into(),
                owner,
                generation: start.generation,
                revision,
                phase: CancelPhase::Intent,
                catalog_before: actual.catalog.clone(),
                catalog_after,
                plan,
                write_id: String::new(),
            };
            let bytes = journal.seal()?;
            let write = make_write(Store::Journal, revision - 1, bytes, &actual)?;
            Ok((journal, write))
        })();
        let (journal, write) = match prepared {
            Ok(v) => v,
            Err(e) => return Err((start, e)),
        };
        let this = Self {
            journal,
            actual,
            pending: Some(write.clone()),
            last_consumed: None,
            failure: None,
            start: Some(start),
        };
        Ok((this, write))
    }
    fn restore(
        actual: Observation,
        flow: [u8; 16],
        adoption: [u8; 16],
        owner: [u8; 32],
        generation: u64,
    ) -> Result<(Self, Write), Error> {
        let mut journal =
            CancelJournal::decode(actual.journal.as_deref().ok_or(Error::Unavailable)?)?;
        if journal.plan.source.flow_id != flow
            || journal.plan.source.adoption_id != adoption
            || owner == [0; 32]
            || owner == journal.owner
            || generation <= journal.generation
        {
            return Err(Error::WrongBinding);
        }
        journal.revision.checked_add(12).ok_or(Error::Exhausted)?;
        journal.phase = match reconcile_cancel(&journal, &actual) {
            Ok(phase) => phase,
            Err(error) => {
                if actual.catalog == journal.catalog_before
                    || actual.catalog == journal.catalog_after
                {
                    return Err(error);
                }
                let phase = reconcile_cancel_catalog_change(&journal, &actual)?;
                journal.catalog_before = actual.catalog.clone();
                journal.catalog_after =
                    cleanup_catalog(&Catalog::decode(&actual.catalog)?, &journal.plan.source)?
                        .encode()?;
                phase
            }
        };
        journal.owner = owner;
        journal.generation = generation;
        journal.revision = increment(journal.revision)?;
        let bytes = journal.seal()?;
        let write = make_write(Store::Journal, journal.revision - 1, bytes, &actual)?;
        Ok((
            Self {
                journal,
                actual,
                pending: Some(write.clone()),
                last_consumed: None,
                failure: None,
                start: None,
            },
            write,
        ))
    }
    fn acknowledge(&mut self, id: &str, actual: Observation) -> Result<Option<Write>, Error> {
        if self.last_consumed.as_deref() == Some(id) {
            return Err(Error::AlreadyConsumed);
        }
        let w = self.pending.as_ref().ok_or(Error::Busy)?;
        if w.id() != id {
            return Err(Error::WrongBinding);
        }
        w.verify_readback(&actual)?;
        let store = w.store;
        if store == Store::Account {
            let record = VaultRecord::decode_bound(
                self.journal
                    .plan
                    .revoke_bytes
                    .as_deref()
                    .ok_or(Error::WrongBinding)?,
                &valid_account(&self.journal.plan.source.account_id)?,
                2,
            )
            .map_err(|_| Error::Corrupt)?;
            VaultWrite {
                ticket: record.write_ticket(),
                expected_revision: 1,
                record,
            }
            .verify_committed(actual.account.as_deref().ok_or(Error::Unavailable)?)
            .map_err(|_| Error::WrongBinding)?;
        }
        self.pending = None;
        self.actual = actual;
        self.last_consumed = Some(id.into());
        self.failure = None;
        if store == Store::Journal {
            self.start = None;
            return self.after_journal();
        }
        self.journal.phase = match store {
            Store::Account => CancelPhase::AccountSettled,
            Store::Pending => CancelPhase::PendingCancelled,
            Store::Catalog => CancelPhase::CatalogCancelled,
            Store::Journal => unreachable!(),
        };
        self.persist().map(Some)
    }
    fn after_journal(&mut self) -> Result<Option<Write>, Error> {
        let plan = &self.journal.plan;
        let write = match self.journal.phase {
            CancelPhase::Intent => {
                if let Some(bytes) = &plan.revoke_bytes {
                    self.issue(Store::Account, 1, bytes.clone())?
                } else {
                    self.journal.phase = CancelPhase::AccountSettled;
                    self.persist()?
                }
            }
            CancelPhase::AccountSettled => self.issue(
                Store::Pending,
                plan.pending_revision(),
                plan.cancelled_pending.clone(),
            )?,
            CancelPhase::PendingCancelled => self.issue(
                Store::Catalog,
                Catalog::decode(&self.journal.catalog_before)?.revision,
                self.journal.catalog_after.clone(),
            )?,
            CancelPhase::CatalogCancelled => {
                self.journal.phase = CancelPhase::Complete;
                self.persist()?
            }
            CancelPhase::Complete => return Ok(None),
        };
        Ok(Some(write))
    }
    fn persist(&mut self) -> Result<Write, Error> {
        self.journal.revision = increment(self.journal.revision)?;
        let bytes = self.journal.seal()?;
        self.issue(Store::Journal, self.journal.revision - 1, bytes)
    }
    fn issue(&mut self, store: Store, revision: u64, bytes: Vec<u8>) -> Result<Write, Error> {
        if self.pending.is_some() {
            return Err(Error::Busy);
        }
        let w = make_write(store, revision, bytes, &self.actual)?;
        self.pending = Some(w.clone());
        Ok(w)
    }
}

fn validate_cancel_observation(
    source: &Authority,
    extra: Option<&[u8]>,
    actual: &Observation,
) -> Result<(), Error> {
    let p = &source.journal.payload;
    let own_journal = actual.journal == source.actual.journal
        || source.pending.as_ref().is_some_and(|w| {
            w.store == Store::Journal && actual.journal.as_deref() == Some(w.bytes.as_slice())
        })
        || extra.is_some_and(|bytes| actual.journal.as_deref() == Some(bytes));
    if !own_journal {
        return Err(Error::StaleWitness);
    }
    let account_allowed = actual.account == source.actual.account
        || source.pending.as_ref().is_some_and(|w| {
            w.store == Store::Account && actual.account.as_deref() == Some(w.bytes.as_slice())
        });
    if !account_allowed {
        return Err(Error::ExistingAccountSettlementRequired);
    }
    let pending_allowed = actual.pending == source.actual.pending
        || source.pending.as_ref().is_some_and(|w| {
            w.store == Store::Pending && actual.pending.as_deref() == Some(w.bytes.as_slice())
        });
    if !pending_allowed {
        return Err(Error::ReconciliationRequired);
    }
    if actual.account.is_none() && actual.pending.as_deref() == Some(p.terminal_pending.as_slice())
    {
        return Err(Error::ReconciliationRequired);
    }
    let catalog = Catalog::decode(&actual.catalog)?;
    validate_catalog_successor(&Catalog::decode(&source.actual.catalog)?, &catalog)?;
    if catalog
        .entries
        .iter()
        .any(|entry| entry.account_id == p.account_id)
    {
        let known = Catalog::decode(&source.actual.catalog)?
            .entries
            .iter()
            .any(|entry| entry.account_id == p.account_id)
            || source.pending.as_ref().is_some_and(|w| {
                w.store == Store::Catalog
                    && Catalog::decode(&w.bytes).is_ok_and(|c| {
                        c.entries
                            .iter()
                            .any(|entry| entry.account_id == p.account_id)
                    })
            });
        if !known {
            return Err(Error::ReconciliationRequired);
        }
    }
    cleanup_catalog(&Catalog::decode(&actual.catalog)?, p)?;
    Ok(())
}
fn validate_catalog_successor(before: &Catalog, actual: &Catalog) -> Result<(), Error> {
    if actual.revision < before.revision
        || actual.switch_generation < before.switch_generation
        || (actual.revision == before.revision && actual != before)
        || (actual.switch_generation == before.switch_generation
            && actual.active_account != before.active_account)
    {
        return Err(Error::ReconciliationRequired);
    }
    Ok(())
}
fn cleanup_catalog(before: &Catalog, p: &impl SourceIdentity) -> Result<Catalog, Error> {
    if before.encode()?.len() > MAX_CATALOG_BYTES {
        return Err(Error::Oversized);
    }
    let mut cleaned = before.clone();
    if let Some(reservation) = &cleaned.reservation {
        if reservation.account_id == p.account()
            && (reservation.adoption_id != p.adoption() || reservation.flow_id != p.flow())
        {
            return Err(Error::ReconciliationRequired);
        }
        if reservation.adoption_id == p.adoption()
            && reservation.flow_id == p.flow()
            && reservation.account_id == p.account()
        {
            cleaned.reservation = None;
        }
    }
    if let Some(index) = cleaned
        .entries
        .iter()
        .position(|entry| entry.account_id == p.account())
    {
        let own = &cleaned.entries[index];
        if own.credential_revision != 1 || own.credential_write_id != p.account_write() {
            return Err(Error::ExistingAccountSettlementRequired);
        }
        if cleaned.active_account.as_deref() == Some(p.account()) {
            let (previous_active, previous_generation) = p.previous_selection()?;
            if cleaned.switch_generation != increment(previous_generation)? {
                return Err(Error::CancellationSettlementRequired);
            }
            cleaned.active_account = previous_active
                .filter(|id| cleaned.entries.iter().any(|entry| &entry.account_id == id));
            cleaned.switch_generation = increment(cleaned.switch_generation)?;
        }
        // Remove only this never-published adoption entry. Credentials receive a
        // durable Revoked successor; no account database or media is touched.
        cleaned.entries.remove(index);
    }
    cleaned.revision = increment(cleaned.revision)?;
    cleaned.validate()?;
    Ok(cleaned)
}
fn reconcile_cancel(j: &CancelJournal, actual: &Observation) -> Result<CancelPhase, Error> {
    let p = &j.plan;
    let a = actual.account.as_deref();
    let s = actual.pending.as_deref();
    let c = actual.catalog.as_slice();
    let phase = if a == p.before_account()
        && s == Some(p.pending_before())
        && c == j.catalog_before
        && j.phase == CancelPhase::Intent
    {
        CancelPhase::Intent
    } else if a == p.settled_account() && s == Some(p.pending_before()) && c == j.catalog_before {
        CancelPhase::AccountSettled
    } else if a == p.settled_account()
        && s == Some(p.cancelled_pending.as_slice())
        && c == j.catalog_before
    {
        CancelPhase::PendingCancelled
    } else if a == p.settled_account()
        && s == Some(p.cancelled_pending.as_slice())
        && c == j.catalog_after
    {
        if j.phase == CancelPhase::Complete {
            CancelPhase::Complete
        } else {
            CancelPhase::CatalogCancelled
        }
    } else {
        return Err(Error::ReconciliationRequired);
    };
    let rank = |p| match p {
        CancelPhase::Intent => 0,
        CancelPhase::AccountSettled => 1,
        CancelPhase::PendingCancelled => 2,
        CancelPhase::CatalogCancelled => 3,
        CancelPhase::Complete => 4,
    };
    if rank(phase) < rank(j.phase) || rank(phase) > rank(j.phase) + 1 {
        return Err(Error::ReconciliationRequired);
    }
    Ok(phase)
}
fn reconcile_cancel_catalog_change(
    j: &CancelJournal,
    actual: &Observation,
) -> Result<CancelPhase, Error> {
    // Only unrelated catalog mutations can be rebased. Never reinterpret a
    // missing/foreign credential or a rewound pending record as settled.
    let p = &j.plan;
    let floor = if matches!(
        j.phase,
        CancelPhase::CatalogCancelled | CancelPhase::Complete
    ) {
        &j.catalog_after
    } else {
        &j.catalog_before
    };
    validate_catalog_successor(&Catalog::decode(floor)?, &Catalog::decode(&actual.catalog)?)?;
    let a = actual.account.as_deref();
    let s = actual.pending.as_deref();
    if j.phase == CancelPhase::Intent && a == p.before_account() && s == Some(p.pending_before()) {
        return Ok(CancelPhase::Intent);
    }
    if matches!(j.phase, CancelPhase::Intent | CancelPhase::AccountSettled)
        && a == p.settled_account()
        && s == Some(p.pending_before())
    {
        return Ok(CancelPhase::AccountSettled);
    }
    if j.phase != CancelPhase::Intent
        && a == p.settled_account()
        && s == Some(p.cancelled_pending.as_slice())
    {
        return Ok(CancelPhase::PendingCancelled);
    }
    Err(Error::ReconciliationRequired)
}
fn journal_revision(bytes: Option<&[u8]>) -> Result<u64, Error> {
    match bytes {
        None => Ok(0),
        Some(bytes) => {
            let h: serde_json::Value = serde_json::from_slice(bytes).map_err(|_| Error::Corrupt)?;
            h.get("revision")
                .and_then(|v| v.as_u64())
                .ok_or(Error::Corrupt)
        }
    }
}
fn make_write(
    store: Store,
    expected_revision: u64,
    bytes: Vec<u8>,
    before: &Observation,
) -> Result<Write, Error> {
    if bytes.len() > MAX_BYTES {
        return Err(Error::Oversized);
    }
    let id = digest(&encode(&(
        "nexus-auth-adoption-write-v1",
        store_code(store),
        expected_revision,
        digest(&bytes),
        observation_fingerprint(before),
    ))?);
    Ok(Write {
        store,
        expected_revision,
        revision: increment(expected_revision)?,
        id,
        bytes,
        before: before.clone(),
    })
}

fn compact_for_adoption(source: &Authority) -> Result<Compact, Error> {
    let p = &source.journal.payload;
    let actual = &source.actual;
    if actual.account.as_deref() != Some(p.account_bytes.as_slice())
        || actual.pending.as_deref() != Some(p.terminal_pending.as_slice())
    {
        return Err(Error::ReconciliationRequired);
    }
    compact_record(
        &source.actual,
        p,
        source.journal.owner,
        source.journal.generation,
        source.journal.revision,
        Completion::Adopted,
        Some(p.profile_bytes.clone()),
    )
}
fn compact_for_cancel(source: &CancelAuthority) -> Result<Compact, Error> {
    if reconcile_cancel(&source.journal, &source.actual)? != CancelPhase::Complete {
        return Err(Error::ReconciliationRequired);
    }
    compact_record(
        &source.actual,
        &source.journal.plan.source,
        source.journal.owner,
        source.journal.generation,
        source.journal.revision,
        Completion::Cancelled,
        None,
    )
}
#[allow(clippy::too_many_arguments)]
fn compact_record(
    actual: &Observation,
    p: &impl SourceIdentity,
    owner: [u8; 32],
    generation: u64,
    previous_revision: u64,
    completion: Completion,
    profile_bytes: Option<Vec<u8>>,
) -> Result<Compact, Error> {
    let pending = actual.pending.as_deref().ok_or(Error::Unavailable)?;
    let header: serde_json::Value = serde_json::from_slice(pending).map_err(|_| Error::Corrupt)?;
    let pending_revision = header
        .get("revision")
        .and_then(|v| v.as_u64())
        .ok_or(Error::Corrupt)?;
    match (
        read_pending(pending, p.flow(), pending_revision)?,
        completion,
    ) {
        (PendingDisposition::Adopted, Completion::Adopted)
        | (PendingDisposition::Cancelled, Completion::Cancelled) => {}
        _ => return Err(Error::WrongBinding),
    }
    let account = actual
        .account
        .as_ref()
        .map(|bytes| {
            let revision = if completion == Completion::Adopted {
                1
            } else {
                2
            };
            let record = VaultRecord::decode_bound(bytes, &valid_account(p.account())?, revision)
                .map_err(|_| Error::Corrupt)?;
            if (completion == Completion::Adopted && record.state() != VaultState::Ready)
                || (completion == Completion::Cancelled && record.state() != VaultState::Revoked)
            {
                return Err(Error::WrongBinding);
            }
            Ok(record)
        })
        .transpose()?;
    let catalog = Catalog::decode(&actual.catalog)?;
    let mut compact = Compact {
        version: 3,
        kind: TERMINAL_KIND.into(),
        namespace: JOURNAL_NS.into(),
        server: REST_BASE_URL.into(),
        contract: CONTRACT_ID.into(),
        flow_id: p.flow(),
        adoption_id: p.adoption(),
        account_id: p.account().to_string(),
        owner,
        generation,
        revision: increment(previous_revision)?,
        source_journal_hash: digest(actual.journal.as_deref().ok_or(Error::Unavailable)?),
        completion,
        account_revision: account.as_ref().map(|v| v.revision()),
        account_write_id: account.as_ref().map(|v| v.write_id().to_string()),
        account_hash: actual.account.as_ref().map(|v| digest(v)),
        pending_revision,
        pending_hash: digest(pending),
        catalog_revision: catalog.revision,
        switch_generation: catalog.switch_generation,
        catalog_hash: digest(&actual.catalog),
        profile_bytes,
        write_id: String::new(),
    };
    let bytes = compact.seal()?;
    Compact::decode(&bytes, p.flow(), p.adoption())?;
    Ok(compact)
}
fn scope(p: &impl SourceIdentity, store: Store) -> Scope {
    Scope {
        store,
        flow: p.flow(),
        adoption: p.adoption(),
        account: valid_account(p.account()).expect("validated payload account"),
    }
}
fn compact_scope(p: &Compact, store: Store) -> Scope {
    Scope {
        store,
        flow: p.flow_id,
        adoption: p.adoption_id,
        account: valid_account(&p.account_id).expect("validated compact account"),
    }
}

enum Mode {
    Adopting(Box<Authority>),
    Cancelling(Box<CancelAuthority>),
    Compacting {
        source: Option<Box<Authority>>,
        compact: Compact,
        write: Write,
        failure: Option<Failure>,
        activation_allowed: bool,
    },
    Finished {
        compact: Compact,
        observation_fingerprint: String,
        activation_available: bool,
    },
    Poison,
}
/// Only this owner should be exported by the eventual registry. It never emits
/// a legacy completion before terminal compaction; it owns/consumes each source.
pub struct Lifecycle {
    mode: Mode,
    cancel_hold: bool,
}
impl fmt::Debug for Lifecycle {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Lifecycle([REDACTED])")
    }
}
impl Lifecycle {
    pub fn begin_from_executor(
        flow: DurableAuthFlow,
        ticket: RequestTicket,
        adoption: [u8; 16],
        snapshot: &crate::storage::auth_heads::SnapshotToken,
        legacy_complete: bool,
    ) -> Result<(Self, Outcome), (Box<DurableAuthFlow>, Error)> {
        let binding = flow
            .adoption_source(ticket)
            .map_err(|_| Error::WrongBinding);
        match binding {
            Ok((candidate, record))
                if candidate.account_id == *snapshot.scope().account_id()
                    && record.flow_id().bytes() == snapshot.scope().flow_id()
                    && adoption == snapshot.scope().adoption_id() => {}
            _ => return Err((Box::new(flow), Error::WrongBinding)),
        }
        Self::begin(
            flow,
            ticket,
            adoption,
            snapshot.observation().clone(),
            legacy_complete,
        )
    }
    pub fn restore_from_executor(
        snapshot: &crate::storage::auth_heads::SnapshotToken,
        owner: [u8; 32],
        generation: u64,
    ) -> Result<(Self, Outcome), Error> {
        Self::restore(
            snapshot.observation().clone(),
            snapshot.scope().flow_id(),
            snapshot.scope().adoption_id(),
            owner,
            generation,
        )
    }
    pub fn begin_cancel_from_executor(
        self,
        snapshot: &crate::storage::auth_heads::SnapshotToken,
        nonce: [u8; 16],
        generation: u64,
        now_ms: u64,
    ) -> Result<(Self, Outcome), (Box<Self>, Error)> {
        if self.scope_binding()
            != Some((
                snapshot.scope().flow_id(),
                snapshot.scope().adoption_id(),
                snapshot.scope().account_id().as_str(),
            ))
        {
            return Err((Box::new(self), Error::WrongBinding));
        }
        self.begin_cancel(snapshot.observation().clone(), nonce, generation, now_ms)
    }
    pub fn reconcile_cancel_start_from_executor(
        self,
        snapshot: &crate::storage::auth_heads::SnapshotToken,
    ) -> Result<(Self, Outcome), (Box<Self>, Error)> {
        if self.scope_binding()
            != Some((
                snapshot.scope().flow_id(),
                snapshot.scope().adoption_id(),
                snapshot.scope().account_id().as_str(),
            ))
        {
            return Err((Box::new(self), Error::WrongBinding));
        }
        self.reconcile_cancel_start(snapshot.observation().clone())
    }
    pub fn acknowledge_committed(
        &mut self,
        receipt: &crate::storage::auth_heads::HeadCommitReceipt,
        snapshot: &crate::storage::auth_heads::SnapshotToken,
    ) -> Result<Outcome, Error> {
        let actual = receipt
            .checked_observation(snapshot)
            .map_err(|_| Error::StaleWitness)?;
        self.acknowledge(receipt.descriptor_id(), actual.clone())
    }
    fn scope_binding(&self) -> Option<([u8; 16], [u8; 16], &str)> {
        match &self.mode {
            Mode::Adopting(a) => Some((
                a.journal.payload.flow_id,
                a.journal.payload.adoption_id,
                &a.journal.payload.account_id,
            )),
            Mode::Cancelling(a) => Some((
                a.journal.plan.source.flow_id,
                a.journal.plan.source.adoption_id,
                &a.journal.plan.source.account_id,
            )),
            Mode::Compacting { compact, .. } | Mode::Finished { compact, .. } => {
                Some((compact.flow_id, compact.adoption_id, &compact.account_id))
            }
            Mode::Poison => None,
        }
    }

    pub(super) fn begin(
        flow: DurableAuthFlow,
        ticket: RequestTicket,
        adoption: [u8; 16],
        actual: Observation,
        legacy_complete: bool,
    ) -> Result<(Self, Outcome), (Box<DurableAuthFlow>, Error)> {
        if ticket.generation == u64::MAX {
            return Err((Box::new(flow), Error::Exhausted));
        }
        let (mut authority, effect) =
            Authority::begin(flow, ticket, adoption, actual, legacy_complete)?;
        if let Err(error) = preflight_cancellation(&authority.journal.payload) {
            return Err((
                Box::new(
                    authority
                        ._source
                        .take()
                        .expect("owned source before issuance"),
                ),
                error,
            ));
        }
        let Effect::Persist(write) = effect else {
            unreachable!("initial intent")
        };
        let effect = Outcome::Persist(Box::new(ScopedWrite {
            scope: scope(&authority.journal.payload, write.store),
            write,
        }));
        Ok((
            Self {
                mode: Mode::Adopting(Box::new(authority)),
                cancel_hold: false,
            },
            effect,
        ))
    }
    pub(super) fn restore(
        actual: Observation,
        flow: [u8; 16],
        adoption: [u8; 16],
        new_owner: [u8; 32],
        generation: u64,
    ) -> Result<(Self, Outcome), Error> {
        let bytes = actual.journal.as_deref().ok_or(Error::Unavailable)?;
        if bytes.len() > MAX_BYTES {
            return Err(Error::Oversized);
        }
        let header: serde_json::Value =
            serde_json::from_slice(bytes).map_err(|_| Error::Corrupt)?;
        let kind = header.get("kind").and_then(|v| v.as_str());
        match (header.get("version").and_then(|v| v.as_u64()), kind) {
            (Some(3), Some(TERMINAL_KIND)) => {
                let compact = Compact::decode(bytes, flow, adoption)?;
                let outcome = match compact.completion {
                    Completion::Adopted => Outcome::CompletedNonactivating,
                    Completion::Cancelled => Outcome::CancelledNonactivating,
                };
                Ok((
                    Self {
                        mode: Mode::Finished {
                            compact,
                            observation_fingerprint: observation_fingerprint(&actual),
                            activation_available: false,
                        },
                        cancel_hold: false,
                    },
                    outcome,
                ))
            }
            (Some(2), Some(CANCEL_KIND)) => {
                let (authority, write) =
                    CancelAuthority::restore(actual, flow, adoption, new_owner, generation)?;
                let effect = Outcome::Persist(Box::new(ScopedWrite {
                    scope: scope(&authority.journal.plan.source, write.store),
                    write,
                }));
                Ok((
                    Self {
                        mode: Mode::Cancelling(Box::new(authority)),
                        cancel_hold: false,
                    },
                    effect,
                ))
            }
            (Some(1), None) => {
                journal_revision(Some(bytes))?
                    .checked_add(12)
                    .ok_or(Error::Exhausted)?;
                if generation == u64::MAX {
                    return Err(Error::Exhausted);
                }
                let (authority, effect) =
                    Authority::restore(actual, flow, adoption, new_owner, generation)?;
                let mut this = Self {
                    mode: Mode::Adopting(Box::new(authority)),
                    cancel_hold: false,
                };
                let effect = this.accept_adoption_effect(effect, false)?;
                Ok((this, effect))
            }
            _ => Err(Error::MigrationRequired),
        }
    }
    pub fn pending_write(&self) -> Result<ScopedWrite, Error> {
        if self.cancel_hold {
            return Err(Error::CancellationSettlementRequired);
        }
        match &self.mode {
            Mode::Adopting(a) => {
                let w = a.pending_write().ok_or(Error::Busy)?.clone();
                Ok(ScopedWrite {
                    scope: scope(&a.journal.payload, w.store),
                    write: w,
                })
            }
            Mode::Cancelling(a) => {
                let w = a.pending.clone().ok_or(Error::Busy)?;
                Ok(ScopedWrite {
                    scope: scope(&a.journal.plan.source, w.store),
                    write: w,
                })
            }
            Mode::Compacting { compact, write, .. } => Ok(ScopedWrite {
                scope: compact_scope(compact, write.store),
                write: write.clone(),
            }),
            _ => Err(Error::Busy),
        }
    }
    pub fn retry(&self) -> Result<Outcome, Error> {
        self.pending_write()
            .map(|write| Outcome::Persist(Box::new(write)))
    }
    pub fn failed(&mut self, id: &str, failure: Failure) -> Result<(), Error> {
        if self.cancel_hold {
            return Err(Error::CancellationSettlementRequired);
        }
        match &mut self.mode {
            Mode::Adopting(a) => a.failed(id, failure),
            Mode::Cancelling(a) => {
                if a.pending.as_ref().is_none_or(|w| w.id() != id) {
                    return Err(Error::WrongBinding);
                }
                if a.failure != Some(Failure::OutcomeUnknown) {
                    a.failure = Some(failure);
                }
                Ok(())
            }
            Mode::Compacting {
                write,
                failure: stored,
                ..
            } => {
                if write.id() != id {
                    return Err(Error::WrongBinding);
                }
                if *stored != Some(Failure::OutcomeUnknown) {
                    *stored = Some(failure);
                }
                Ok(())
            }
            _ => Err(Error::Busy),
        }
    }
    pub(super) fn acknowledge(&mut self, id: &str, actual: Observation) -> Result<Outcome, Error> {
        if self.cancel_hold {
            return Err(Error::CancellationSettlementRequired);
        }
        match &mut self.mode {
            Mode::Adopting(a) => {
                let effect = a.acknowledge(id, actual)?;
                self.accept_adoption_effect(effect, true)
            }
            Mode::Cancelling(a) => {
                if let Some(write) = a.acknowledge(id, actual)? {
                    return Ok(Outcome::Persist(Box::new(ScopedWrite {
                        scope: scope(&a.journal.plan.source, write.store),
                        write,
                    })));
                }
                let compact = compact_for_cancel(a)?;
                let before = a.actual.clone();
                self.begin_compaction(compact, before, None, false)
            }
            Mode::Compacting {
                compact,
                write,
                activation_allowed,
                ..
            } => {
                if write.id() != id {
                    return Err(Error::WrongBinding);
                }
                write.verify_readback(&actual)?;
                let verified = Compact::decode(
                    actual.journal.as_deref().ok_or(Error::Unavailable)?,
                    compact.flow_id,
                    compact.adoption_id,
                )?;
                if &verified != compact {
                    return Err(Error::WrongBinding);
                }
                let outcome = match compact.completion {
                    Completion::Adopted => Outcome::CompletedNonactivating,
                    Completion::Cancelled => Outcome::Cancelled,
                };
                self.mode = Mode::Finished {
                    compact: compact.clone(),
                    observation_fingerprint: observation_fingerprint(&actual),
                    activation_available: *activation_allowed,
                };
                Ok(outcome)
            }
            Mode::Finished { .. } => Err(Error::AlreadyConsumed),
            Mode::Poison => Err(Error::Busy),
        }
    }
    fn accept_adoption_effect(
        &mut self,
        effect: Effect,
        normal_completion: bool,
    ) -> Result<Outcome, Error> {
        let Mode::Adopting(a) = &self.mode else {
            return Err(Error::Busy);
        };
        match effect {
            Effect::Persist(write) => Ok(Outcome::Persist(Box::new(ScopedWrite {
                scope: scope(&a.journal.payload, write.store),
                write,
            }))),
            Effect::CompletedNonactivating => {
                let compact = compact_for_adoption(a)?;
                let before = a.actual.clone();
                let Mode::Adopting(source) = std::mem::replace(&mut self.mode, Mode::Poison) else {
                    unreachable!()
                };
                self.begin_compaction(compact, before, Some(source), normal_completion)
            }
            Effect::CancellationSettlementRequired => Err(Error::CancellationSettlementRequired),
        }
    }
    fn begin_compaction(
        &mut self,
        mut compact: Compact,
        before: Observation,
        source: Option<Box<Authority>>,
        activation_allowed: bool,
    ) -> Result<Outcome, Error> {
        let bytes = compact.seal()?;
        let write = make_write(Store::Journal, compact.revision - 1, bytes, &before)?;
        let outcome = Outcome::Persist(Box::new(ScopedWrite {
            scope: compact_scope(&compact, Store::Journal),
            write: write.clone(),
        }));
        self.mode = Mode::Compacting {
            source,
            compact,
            write,
            failure: None,
            activation_allowed,
        };
        Ok(outcome)
    }
    /// Consumes the owner. A rejected attempt returns a stopped owner which may
    /// only retry cancellation admission; late adoption ACKs cannot release work.
    pub(super) fn begin_cancel(
        mut self,
        actual: Observation,
        nonce: [u8; 16],
        generation: u64,
        now_ms: u64,
    ) -> Result<(Self, Outcome), (Box<Self>, Error)> {
        self.cancel_hold = true;
        let prior = std::mem::replace(&mut self.mode, Mode::Poison);
        match prior {
            Mode::Adopting(source) => {
                let start = CancelStart {
                    source,
                    extra_journal: None,
                    nonce,
                    generation,
                    now_ms,
                };
                match CancelAuthority::begin(start, actual) {
                    Ok((authority, write)) => {
                        let outcome = Outcome::Persist(Box::new(ScopedWrite {
                            scope: scope(&authority.journal.plan.source, write.store),
                            write,
                        }));
                        self.mode = Mode::Cancelling(Box::new(authority));
                        self.cancel_hold = false;
                        Ok((self, outcome))
                    }
                    Err((start, error)) => {
                        self.mode = Mode::Adopting(start.source);
                        Err((Box::new(self), error))
                    }
                }
            }
            Mode::Compacting {
                source: Some(source),
                compact,
                write,
                failure,
                activation_allowed,
            } if compact.completion == Completion::Adopted => {
                let start = CancelStart {
                    source,
                    extra_journal: Some(write.bytes.clone()),
                    nonce,
                    generation,
                    now_ms,
                };
                match CancelAuthority::begin(start, actual) {
                    Ok((authority, newwrite)) => {
                        let outcome = Outcome::Persist(Box::new(ScopedWrite {
                            scope: scope(&authority.journal.plan.source, newwrite.store),
                            write: newwrite,
                        }));
                        self.mode = Mode::Cancelling(Box::new(authority));
                        self.cancel_hold = false;
                        Ok((self, outcome))
                    }
                    Err((start, error)) => {
                        self.mode = Mode::Compacting {
                            source: Some(start.source),
                            compact,
                            write,
                            failure,
                            activation_allowed,
                        };
                        Err((Box::new(self), error))
                    }
                }
            }
            Mode::Cancelling(authority) => {
                self.mode = Mode::Cancelling(authority);
                self.cancel_hold = false;
                match self.retry() {
                    Ok(effect) => Ok((self, effect)),
                    Err(error) => Err((Box::new(self), error)),
                }
            }
            mode @ Mode::Compacting {
                compact:
                    Compact {
                        completion: Completion::Cancelled,
                        ..
                    },
                ..
            } => {
                self.mode = mode;
                self.cancel_hold = false;
                match self.retry() {
                    Ok(effect) => Ok((self, effect)),
                    Err(error) => Err((Box::new(self), error)),
                }
            }
            mode @ Mode::Finished {
                compact:
                    Compact {
                        completion: Completion::Cancelled,
                        ..
                    },
                ..
            } => {
                self.mode = mode;
                self.cancel_hold = false;
                Ok((self, Outcome::CancelledNonactivating))
            }
            other => {
                self.mode = other;
                Err((Box::new(self), Error::CancellationSettlementRequired))
            }
        }
    }
    /// Reconcile an unknown cancellation-intent attempt if the older write won.
    /// Once intent is exact-ACKed, normal cancellation restore owns continuation.
    pub(super) fn reconcile_cancel_start(
        mut self,
        actual: Observation,
    ) -> Result<(Self, Outcome), (Box<Self>, Error)> {
        let Mode::Cancelling(a) = &mut self.mode else {
            return Err((Box::new(self), Error::Busy));
        };
        if a.start.is_none() {
            return Err((Box::new(self), Error::Busy));
        }
        let w = a.pending.as_ref().expect("unacknowledged intent").clone();
        if w.verify_readback(&actual).is_ok() {
            return match self.acknowledge(w.id(), actual) {
                Ok(effect) => Ok((self, effect)),
                Err(error) => Err((Box::new(self), error)),
            };
        }
        if actual == w.before {
            let effect = self.retry().expect("owned intent");
            return Ok((self, effect));
        }
        let start = a.start.take().expect("checked start");
        match CancelAuthority::begin(start, actual) {
            Ok((authority, write)) => {
                let effect = Outcome::Persist(Box::new(ScopedWrite {
                    scope: scope(&authority.journal.plan.source, write.store),
                    write,
                }));
                self.mode = Mode::Cancelling(Box::new(authority));
                Ok((self, effect))
            }
            Err((start, error)) => {
                let Mode::Cancelling(a) = &mut self.mode else {
                    unreachable!()
                };
                a.start = Some(start);
                Err((Box::new(self), error))
            }
        }
    }
    pub(crate) fn activation_witness(
        &mut self,
        actual: &Observation,
    ) -> Result<ActivationWitness, Error> {
        if self.cancel_hold {
            return Err(Error::CancellationSettlementRequired);
        }
        let Mode::Finished {
            compact,
            observation_fingerprint: owned,
            activation_available,
        } = &mut self.mode
        else {
            return Err(Error::Busy);
        };
        if compact.completion != Completion::Adopted {
            return Err(Error::CancellationSettlementRequired);
        }
        if !*activation_available {
            return Err(Error::AlreadyConsumed);
        }
        if observation_fingerprint(actual) != *owned {
            return Err(Error::StaleWitness);
        }
        let catalog = Catalog::decode(&actual.catalog)?;
        if catalog.active_account.as_deref() != Some(compact.account_id.as_str())
            || actual.account.as_ref().map(|v| digest(v)) != compact.account_hash
        {
            return Err(Error::StaleWitness);
        }
        *activation_available = false;
        Ok(ActivationWitness {
            catalog_revision: catalog.revision,
            switch_generation: catalog.switch_generation,
            account_id: valid_account(&compact.account_id)?,
            credential_write_id: compact
                .account_write_id
                .clone()
                .ok_or(Error::WrongBinding)?,
            observation_fingerprint: observation_fingerprint(actual),
        })
    }
}

#[cfg(test)]
mod tests;
