//! New-store and pre-account admission. No platform I/O or synthetic account.
//! These heads share the same SQL transaction authority as adoption.
use super::*;
use crate::server::adoption::Catalog;
use crate::server::durable_flow::{DurableAuthFlow, DurableFlowEffect};
use crate::server::pending_flow::{PendingFlowId, PendingRecord, TrustedBootClock};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OperationState {
    Unregistered,
    Prepared,
    Superseded,
    CommittedCurrent,
    HistoricalCommit,
}
#[derive(Clone)]
struct Admission {
    kind: i64,
    flow: Option<[u8; 16]>,
    descriptor: String,
    expected: Vec<Head>,
    desired: Head,
    state: i64,
    sequence: Option<u64>,
    committed: Option<Vec<Head>>,
}
impl PartialEq for Admission {
    fn eq(&self, other: &Self) -> bool {
        self.kind == other.kind
            && self.flow == other.flow
            && self.descriptor == other.descriptor
            && self.expected == other.expected
            && self.desired == other.desired
            && self.state == other.state
            && self.sequence == other.sequence
            && self.committed == other.committed
    }
}
/// Opaque evidence of this committed preauth operation, never an auth session.
pub struct AdmissionReceipt {
    instance: [u8; 32],
    operation: [u8; 16],
    kind: i64,
    flow: Option<[u8; 16]>,
    record_write_id: Option<String>,
    heads: Vec<Head>,
    sequence: u64,
}
impl fmt::Debug for AdmissionReceipt {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("AdmissionReceipt([REDACTED])")
    }
}
impl AdmissionReceipt {
    pub fn operation_id(&self) -> [u8; 16] {
        self.operation
    }
    pub fn commit_sequence(&self) -> u64 {
        self.sequence
    }
}
#[derive(Debug)]
pub enum AdmissionPublication {
    Committed(Box<AdmissionReceipt>),
    HistoricalCommit,
}
pub struct PendingReads {
    instance: [u8; 32],
    flow: PendingFlowId,
    heads: Vec<Head>,
}
impl PendingReads {
    pub fn objects(&self) -> Vec<ObjectRef> {
        self.heads.iter().filter_map(|h| h.object.clone()).collect()
    }
}
pub struct PendingSnapshot {
    instance: [u8; 32],
    flow: PendingFlowId,
    heads: Vec<Head>,
    pending: Option<Vec<u8>>,
}
impl fmt::Debug for PendingSnapshot {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("PendingSnapshot([REDACTED])")
    }
}
impl PendingSnapshot {
    pub fn flow_id(&self) -> PendingFlowId {
        self.flow
    }
}

fn catalog_selector() -> String {
    format!(
        "catalog-v1:{}",
        digest(format!("{}\0{}\0{}", CATALOG_NS, REST_BASE_URL, CONTRACT_ID).as_bytes())
    )
}
fn flow_selector(flow: PendingFlowId, journal: bool) -> String {
    let (namespace, prefix) = if journal {
        (JOURNAL_NS, "adoption-flow-v1:")
    } else {
        ("chat.nexus.pending-auth.v1", "pending-auth-v1:")
    };
    let mut bytes = format!("{}\0{}\0{}\0", namespace, REST_BASE_URL, CONTRACT_ID).into_bytes();
    bytes.extend_from_slice(&flow.bytes());
    format!("{prefix}{}", digest(&bytes))
}
fn logical_scopes(flow: PendingFlowId) -> [(&'static str, String); 3] {
    [
        (CATALOG_NS, catalog_selector()),
        (JOURNAL_NS, flow_selector(flow, true)),
        (
            "chat.nexus.rust-pending-auth.v1",
            flow_selector(flow, false),
        ),
    ]
}
fn insert_missing(
    tx: &Transaction<'_>,
    instance: [u8; 32],
    service: &str,
    selector: String,
) -> Result<Head, StoreError> {
    let h = make_logical_head(instance, service, selector, 0, None)?;
    tx.execute("INSERT INTO heads(scope_key,service,selector,revision,object_ref,identity) VALUES(?1,?2,?3,?4,NULL,?5) ON CONFLICT(scope_key) DO NOTHING",params![h.key,h.service,h.selector,0u64.to_be_bytes().as_slice(),h.identity])?;
    read_logical(tx, instance, service, &h.selector)
}
fn read_logical(
    c: &Connection,
    instance: [u8; 32],
    service: &str,
    selector: &str,
) -> Result<Head, StoreError> {
    let row: Option<HeadRow> = c
        .query_row(
            "SELECT service,selector,revision,object_ref,identity FROM heads WHERE scope_key=?1",
            params![logical_head_key(service, selector)],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
        )
        .optional()?;
    let (s, k, revision, object, identity) = row.ok_or(StoreError::UnknownScope)?;
    if s != service || k != selector {
        return Err(StoreError::Corrupt);
    }
    let h = make_logical_head(
        instance,
        service,
        selector.into(),
        decode_u64(&revision)?,
        object.map(|b| decode_refs(&b)).transpose()?,
    )?;
    if h.identity != identity {
        return Err(StoreError::Corrupt);
    }
    validate_stored_head(instance, &h)?;
    Ok(h)
}
fn current_heads(
    c: &Connection,
    instance: [u8; 32],
    expected: &[Head],
) -> Result<Vec<Head>, StoreError> {
    expected
        .iter()
        .map(|h| read_logical(c, instance, &h.service, &h.selector))
        .collect()
}
fn pending_heads(
    c: &Connection,
    instance: [u8; 32],
    flow: PendingFlowId,
) -> Result<Vec<Head>, StoreError> {
    logical_scopes(flow)
        .iter()
        .map(|(s, k)| read_logical(c, instance, s, k))
        .collect()
}
pub(super) fn operation_exists(c: &Connection, id: [u8; 16]) -> Result<bool, StoreError> {
    Ok(c.query_row(
        "SELECT 1 FROM preauth_operations WHERE operation_id=?1",
        params![id.as_slice()],
        |_| Ok(()),
    )
    .optional()?
    .is_some())
}
type AdmissionRow = (
    i64,
    Option<Vec<u8>>,
    String,
    String,
    Vec<u8>,
    Vec<u8>,
    i64,
    Option<Vec<u8>>,
    Option<Vec<u8>>,
);
fn load(c: &Connection, id: [u8; 16]) -> Result<Option<Admission>, StoreError> {
    let row:Option<AdmissionRow>=c.query_row("SELECT kind,flow_id,descriptor_id,target_key,expected_heads,desired_head,state,committed_seq,committed_heads FROM preauth_operations WHERE operation_id=?1",params![id.as_slice()],|r|Ok((r.get(0)?,r.get(1)?,r.get(2)?,r.get(3)?,r.get(4)?,r.get(5)?,r.get(6)?,r.get(7)?,r.get(8)?))).optional()?;
    row.map(|r| {
        let desired: Head = decode_refs(&r.5)?;
        if desired.key != r.3 {
            return Err(StoreError::Corrupt);
        }
        Ok(Admission {
            kind: r.0,
            flow: r
                .1
                .map(|b| b.try_into().map_err(|_| StoreError::Corrupt))
                .transpose()?,
            descriptor: r.2,
            expected: decode_refs(&r.4)?,
            desired,
            state: r.6,
            sequence: r.7.map(|b| decode_u64(&b)).transpose()?,
            committed: r.8.map(|b| decode_refs(&b)).transpose()?,
        })
    })
    .transpose()
}
fn validate(instance: [u8; 32], id: [u8; 16], op: &Admission) -> Result<(), StoreError> {
    if id == [0; 16] || !valid_id(&op.descriptor) || !matches!(op.state, 0 | 1) {
        return Err(StoreError::Corrupt);
    }
    let target = match (op.kind, op.flow) {
        (0, None) if op.expected.len() == 1 => {
            let h = &op.expected[0];
            if h.service != CATALOG_NS
                || h.selector != catalog_selector()
                || h.object.is_some()
                || h.revision != 0
                || op.desired.revision != 0
            {
                return Err(StoreError::Corrupt);
            }
            0
        }
        (1, Some(flow)) if op.expected.len() == 3 => {
            let flow = PendingFlowId::new(flow).map_err(|_| StoreError::Corrupt)?;
            for (h, (s, k)) in op.expected.iter().zip(logical_scopes(flow)) {
                if h.service != s || h.selector != k {
                    return Err(StoreError::Corrupt);
                }
            }
            if op.expected[0].object.is_none()
                || op.expected[1].object.is_some()
                || op.expected[2].revision.checked_add(1) != Some(op.desired.revision)
            {
                return Err(StoreError::Corrupt);
            }
            2
        }
        _ => return Err(StoreError::Corrupt),
    };
    for h in &op.expected {
        validate_stored_head(instance, h)?;
    }
    validate_stored_head(instance, &op.desired)?;
    let old = &op.expected[target];
    if old.key != op.desired.key
        || old.service != op.desired.service
        || old.selector != op.desired.selector
    {
        return Err(StoreError::Corrupt);
    }
    let object = op.desired.object.as_ref().ok_or(StoreError::Corrupt)?;
    let selector = format!(
        "authobj-v1:{}",
        digest(&tuple_bytes(&[
            b"nexus-auth-object-v1",
            &instance,
            REST_BASE_URL.as_bytes(),
            CONTRACT_ID.as_bytes(),
            op.desired.key.as_bytes(),
            &id,
            op.descriptor.as_bytes(),
            object.payload_hash.as_bytes()
        ]))
    );
    if selector != object.selector {
        return Err(StoreError::Corrupt);
    }
    match (op.state, op.sequence, &op.committed) {
        (0, None, None) => {}
        (1, Some(n), Some(after)) if n > 0 => {
            let mut expected = op.expected.clone();
            expected[target] = op.desired.clone();
            if &expected != after {
                return Err(StoreError::Corrupt);
            }
        }
        _ => return Err(StoreError::Corrupt),
    }
    Ok(())
}
fn prepare(
    tx: &Transaction<'_>,
    instance: [u8; 32],
    id: [u8; 16],
    op: &Admission,
) -> Result<(), StoreError> {
    validate(instance, id, op)?;
    if load_operation(tx, id)?.is_some() {
        return Err(StoreError::Conflict);
    }
    if current_heads(tx, instance, &op.expected)? != op.expected {
        return Err(StoreError::Stale);
    }
    if let Some(old) = load(tx, id)? {
        validate(instance, id, &old)?;
        if old != *op {
            return Err(StoreError::Conflict);
        }
    } else {
        if tx
            .query_row(
                "SELECT 1 FROM preauth_operations WHERE descriptor_id=?1",
                params![op.descriptor],
                |_| Ok(()),
            )
            .optional()?
            .is_some()
        {
            return Err(StoreError::Conflict);
        }
        tx.execute(
            "INSERT INTO preauth_operations VALUES(?1,?2,?3,?4,?5,?6,?7,0,NULL,NULL)",
            params![
                id.as_slice(),
                op.kind,
                op.flow.as_ref().map(|v| v.as_slice()),
                op.descriptor,
                op.desired.key,
                encode_refs(&op.expected)?,
                encode_refs(&op.desired)?
            ],
        )?;
    }
    Ok(())
}
fn object_put(
    instance: [u8; 32],
    id: [u8; 16],
    op: &Admission,
    bytes: Vec<u8>,
) -> Result<ObjectPut, StoreError> {
    let reference = op.desired.object.clone().ok_or(StoreError::Corrupt)?;
    verify_object(&reference, &bytes)?;
    Ok(ObjectPut {
        instance,
        operation: id,
        descriptor_id: op.descriptor.clone(),
        reference,
        bytes,
    })
}

fn verified_catalog(
    tx: &Transaction<'_>,
    instance: [u8; 32],
    expected_head: &str,
    selector: &str,
    bytes: &[u8],
) -> Result<Catalog, StoreError> {
    let head = read_logical(tx, instance, CATALOG_NS, &catalog_selector())?;
    if head.identity != expected_head {
        return Err(StoreError::Stale);
    }
    let reference = head.object.ok_or(StoreError::Unavailable)?;
    if reference.selector() != selector {
        return Err(StoreError::WrongStore);
    }
    verify_object(&reference, bytes)?;
    let catalog = Catalog::decode(bytes).map_err(|_| StoreError::Corrupt)?;
    if catalog.revision != head.revision {
        return Err(StoreError::Corrupt);
    }
    Ok(catalog)
}

impl Executor {
    /// Read the current catalog, including revisions installed by account adoption.
    /// The immutable reference can be read after this transaction has returned.
    pub(in crate::storage) fn current_catalog_reference(
        &mut self,
    ) -> Result<(String, ObjectRef), StoreError> {
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        let head = read_logical(&tx, self.instance, CATALOG_NS, &catalog_selector())?;
        let reference = head.object.ok_or(StoreError::Unavailable)?;
        tx.commit()?;
        Ok((head.identity, reference))
    }

    pub(in crate::storage) fn current_catalog_readback(
        &mut self,
        expected_head: &str,
        selector: &str,
        bytes: &[u8],
    ) -> Result<Catalog, StoreError> {
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        let catalog = verified_catalog(&tx, self.instance, expected_head, selector, bytes)?;
        tx.commit()?;
        Ok(catalog)
    }

    pub(in crate::storage) fn selected_credential_reference(
        &mut self,
        expected_catalog: &str,
        catalog_selector: &str,
        catalog_bytes: &[u8],
        revision: u64,
        switch_generation: u64,
        selected: &str,
    ) -> Result<SelectedCredential, StoreError> {
        use crate::server::adoption::lifecycle::{ACCOUNT_VAULT_SERVICE, account_vault_selector};
        use crate::server::auth::AccountId;
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        let catalog = verified_catalog(
            &tx,
            self.instance,
            expected_catalog,
            catalog_selector,
            catalog_bytes,
        )?;
        if catalog.has_reservation()
            || catalog.revision != revision
            || catalog.switch_generation != switch_generation
        {
            return Err(StoreError::Stale);
        }
        let entry = catalog
            .entries
            .iter()
            .find(|entry| entry.account_id == selected)
            .ok_or(StoreError::WrongStore)?;
        let account = AccountId::parse(selected).map_err(|_| StoreError::InvalidInput)?;
        let head = read_logical(
            &tx,
            self.instance,
            ACCOUNT_VAULT_SERVICE,
            &account_vault_selector(&account),
        )?;
        if head.revision != entry.credential_revision {
            return Err(StoreError::Stale);
        }
        let reference = head.object.clone().ok_or(StoreError::MissingObject)?;
        tx.commit()?;
        Ok(SelectedCredential {
            catalog_head: expected_catalog.to_owned(),
            account,
            write_id: entry.credential_write_id.clone(),
            head,
            reference,
        })
    }

    /// Recheck both logical heads together after secure-object I/O. The vault
    /// remains local; the caller obtains neither a session nor a bearer token.
    pub(in crate::storage) fn selected_credential_readback(
        &mut self,
        selection: &SelectedCredential,
        actual_selector: &str,
        bytes: &[u8],
    ) -> Result<(), StoreError> {
        use crate::server::auth::{VaultRecord, VaultState};
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        let catalog = read_logical(&tx, self.instance, CATALOG_NS, &catalog_selector())?;
        let credential = read_logical(
            &tx,
            self.instance,
            &selection.head.service,
            &selection.head.selector,
        )?;
        if catalog.identity != selection.catalog_head || credential != selection.head {
            return Err(StoreError::Stale);
        }
        if actual_selector != selection.reference.selector() {
            return Err(StoreError::WrongStore);
        }
        verify_object(&selection.reference, bytes)?;
        let vault = VaultRecord::decode_bound(bytes, &selection.account, credential.revision)
            .map_err(|_| StoreError::Corrupt)?;
        if vault.write_id() != selection.write_id || vault.state() != VaultState::Ready {
            return Err(StoreError::TerminalState);
        }
        tx.commit()?;
        Ok(())
    }

    /// Initializes only this explicitly created v2 store. This is not proof that
    /// old v1 credentials elsewhere do not exist and never changes old routing.
    pub fn prepare_initial_catalog(&mut self, id: [u8; 16]) -> Result<ObjectPut, StoreError> {
        if id == [0; 16] {
            return Err(StoreError::InvalidInput);
        }
        let bytes = Catalog::explicit_empty()
            .encode()
            .map_err(|_| StoreError::Corrupt)?;
        let descriptor = digest(&tuple_bytes(&[
            b"nexus-new-store-catalog-v1",
            &self.instance,
            &bytes,
        ]));
        #[cfg(test)]
        let probe = self.test_probe;
        let lose_reply = self.take_commit_reply_fault();
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        validate_database(&tx, self.instance)?;
        if let Some(old) = load(&tx, id)? {
            validate(self.instance, id, &old)?;
            if old.kind != 0 || old.descriptor != descriptor {
                return Err(StoreError::Conflict);
            }
            let put = object_put(self.instance, id, &old, bytes)?;
            tx.commit()?;
            return Ok(put);
        }
        let before = insert_missing(&tx, self.instance, CATALOG_NS, catalog_selector())?;
        if before.object.is_some() {
            return Err(StoreError::AlreadyExists);
        }
        let objects: i64 = tx.query_row(
            "SELECT count(*) FROM heads WHERE object_ref IS NOT NULL",
            [],
            |r| r.get(0),
        )?;
        if objects != 0 {
            return Err(StoreError::Corrupt);
        }
        let reference = object_ref_for_head(self.instance, id, &before.key, &descriptor, &bytes);
        let desired = make_logical_head(
            self.instance,
            CATALOG_NS,
            catalog_selector(),
            0,
            Some(reference),
        )?;
        let op = Admission {
            kind: 0,
            flow: None,
            descriptor,
            expected: vec![before],
            desired,
            state: 0,
            sequence: None,
            committed: None,
        };
        prepare(&tx, self.instance, id, &op)?;
        #[cfg(test)]
        probe_checkpoint(
            probe,
            CheckpointKind::CatalogPrepare,
            CommitPhase::Before,
            Some(id),
        );
        commit_write(tx, lose_reply)?;
        #[cfg(test)]
        probe_checkpoint(
            probe,
            CheckpointKind::CatalogPrepare,
            CommitPhase::After,
            Some(id),
        );
        object_put(self.instance, id, &op, bytes)
    }
    /// Bootstrap survives losing the caller's random operation ID. This finds
    /// only this store's single validated deterministic catalog operation; it
    /// never scans objects or manufactures a receipt from metadata.
    pub fn recover_initial_catalog(&mut self) -> Result<Option<ObjectPut>, StoreError> {
        let bytes = Catalog::explicit_empty()
            .encode()
            .map_err(|_| StoreError::Corrupt)?;
        let descriptor = digest(&tuple_bytes(&[
            b"nexus-new-store-catalog-v1",
            &self.instance,
            &bytes,
        ]));
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        let id: Option<Vec<u8>> = tx
            .query_row(
                "SELECT operation_id FROM preauth_operations WHERE kind=0 AND descriptor_id=?1",
                params![descriptor],
                |r| r.get(0),
            )
            .optional()?;
        let Some(id) = id else { return Ok(None) };
        let id: [u8; 16] = id.try_into().map_err(|_| StoreError::Corrupt)?;
        let op = load(&tx, id)?.ok_or(StoreError::Corrupt)?;
        validate(self.instance, id, &op)?;
        let put = object_put(self.instance, id, &op, bytes)?;
        tx.commit()?;
        Ok(Some(put))
    }
    pub fn register_pending(&mut self, flow: PendingFlowId) -> Result<(), StoreError> {
        let lose_reply = self.take_commit_reply_fault();
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        validate_database(&tx, self.instance)?;
        let catalog = read_logical(&tx, self.instance, CATALOG_NS, &catalog_selector())?;
        if catalog.object.is_none() {
            return Err(StoreError::Unavailable);
        }
        for (s, k) in logical_scopes(flow).into_iter().skip(1) {
            insert_missing(&tx, self.instance, s, k)?;
        }
        commit_write(tx, lose_reply)
    }
    pub fn observe_pending(&mut self, flow: PendingFlowId) -> Result<PendingReads, StoreError> {
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        let heads = pending_heads(&tx, self.instance, flow)?;
        tx.commit()?;
        Ok(PendingReads {
            instance: self.instance,
            flow,
            heads,
        })
    }
    pub fn materialize_pending(
        &mut self,
        reads: PendingReads,
        objects: &BTreeMap<String, Vec<u8>>,
    ) -> Result<PendingSnapshot, StoreError> {
        if reads.instance != self.instance {
            return Err(StoreError::WrongStore);
        }
        if objects.len() != reads.objects().len() {
            return Err(StoreError::InvalidInput);
        }
        let mut actual = Vec::new();
        for h in &reads.heads {
            actual.push(match &h.object {
                None => None,
                Some(r) => {
                    let bytes = objects.get(&r.selector).ok_or(StoreError::MissingObject)?;
                    verify_object(r, bytes)?;
                    Some(bytes.clone())
                }
            });
        }
        let catalog = Catalog::decode(actual[0].as_deref().ok_or(StoreError::Unavailable)?)
            .map_err(|_| StoreError::Corrupt)?;
        if catalog.revision != reads.heads[0].revision {
            return Err(StoreError::Corrupt);
        }
        if actual[1].is_some() || catalog.reserves_flow(reads.flow.bytes()) {
            return Err(StoreError::TerminalState);
        }
        if let Some(bytes) = actual[2].as_deref() {
            match crate::server::adoption::lifecycle::read_pending(
                bytes,
                reads.flow.bytes(),
                reads.heads[2].revision,
            )
            .map_err(|_| StoreError::Corrupt)?
            {
                crate::server::adoption::lifecycle::PendingDisposition::Active(_) => {}
                _ => return Err(StoreError::TerminalState),
            }
        }
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        if current_heads(&tx, self.instance, &reads.heads)? != reads.heads {
            return Err(StoreError::Stale);
        }
        tx.commit()?;
        Ok(PendingSnapshot {
            instance: self.instance,
            flow: reads.flow,
            heads: reads.heads,
            pending: actual[2].take(),
        })
    }
    /// Uses the sole owning DurableAuthFlow's actual pending descriptor and its
    /// committed source, not a caller-created revision or credential payload.
    pub fn prepare_pending(
        &mut self,
        flow: &DurableAuthFlow,
        snapshot: &PendingSnapshot,
        id: [u8; 16],
    ) -> Result<ObjectPut, StoreError> {
        if snapshot.instance != self.instance || id == [0; 16] {
            return Err(StoreError::WrongStore);
        }
        let (flow_id, source) = flow.storage_source();
        if flow_id != snapshot.flow {
            return Err(StoreError::WrongStore);
        }
        let source = source
            .map(PendingRecord::encode_for_vault)
            .transpose()
            .map_err(|_| StoreError::Corrupt)?;
        if source != snapshot.pending {
            return Err(StoreError::Stale);
        }
        let write = flow.pending_write().ok_or(StoreError::Unavailable)?;
        if write.expected_revision() != snapshot.heads[2].revision
            || write.record().flow_id() != flow_id
        {
            return Err(StoreError::Stale);
        }
        let bytes = write
            .record()
            .encode_for_vault()
            .map_err(|_| StoreError::Corrupt)?;
        let descriptor = pending_descriptor(write.record().write_id(), &snapshot.heads)?;
        let reference = object_ref_for_head(
            self.instance,
            id,
            &snapshot.heads[2].key,
            &descriptor,
            &bytes,
        );
        let desired = make_logical_head(
            self.instance,
            "chat.nexus.rust-pending-auth.v1",
            flow_selector(flow_id, false),
            write.record().revision(),
            Some(reference),
        )?;
        let op = Admission {
            kind: 1,
            flow: Some(flow_id.bytes()),
            descriptor,
            expected: snapshot.heads.clone(),
            desired,
            state: 0,
            sequence: None,
            committed: None,
        };
        #[cfg(test)]
        let probe = self.test_probe;
        let lose_reply = self.take_commit_reply_fault();
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        validate_database(&tx, self.instance)?;
        prepare(&tx, self.instance, id, &op)?;
        #[cfg(test)]
        probe_checkpoint(
            probe,
            CheckpointKind::PendingPrepare,
            CommitPhase::Before,
            Some(id),
        );
        commit_write(tx, lose_reply)?;
        #[cfg(test)]
        probe_checkpoint(
            probe,
            CheckpointKind::PendingPrepare,
            CommitPhase::After,
            Some(id),
        );
        object_put(self.instance, id, &op, bytes)
    }
    pub fn publish_admission(
        &mut self,
        id: [u8; 16],
        actual_selector: &str,
        bytes: &[u8],
    ) -> Result<AdmissionPublication, StoreError> {
        self.validate_meta()?;
        let op = load(&self.connection, id)?.ok_or(StoreError::Unavailable)?;
        validate(self.instance, id, &op)?;
        let r = op.desired.object.as_ref().ok_or(StoreError::Corrupt)?;
        if r.selector != actual_selector {
            return Err(StoreError::WrongStore);
        }
        verify_object(r, bytes)?;
        let record_write_id = match op.kind {
            0 => {
                if bytes
                    != Catalog::explicit_empty()
                        .encode()
                        .map_err(|_| StoreError::Corrupt)?
                {
                    return Err(StoreError::Corrupt);
                }
                None
            }
            1 => {
                let record = PendingRecord::decode_bound(
                    bytes,
                    PendingFlowId::new(op.flow.ok_or(StoreError::Corrupt)?)
                        .map_err(|_| StoreError::Corrupt)?,
                    op.desired.revision,
                )
                .map_err(|_| StoreError::Corrupt)?;
                if pending_descriptor(record.write_id(), &op.expected)? != op.descriptor {
                    return Err(StoreError::Corrupt);
                }
                Some(record.write_id().to_owned())
            }
            _ => return Err(StoreError::Corrupt),
        };
        #[cfg(test)]
        let probe = self.test_probe;
        let lose_reply = self.take_commit_reply_fault();
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        validate_database(&tx, self.instance)?;
        if load(&tx, id)?.as_ref() != Some(&op) {
            return Err(StoreError::Stale);
        }
        let heads = current_heads(&tx, self.instance, &op.expected)?;
        if op.state == 1 {
            let committed = op.committed.ok_or(StoreError::Corrupt)?;
            if heads != committed {
                return Ok(AdmissionPublication::HistoricalCommit);
            }
            let receipt = AdmissionReceipt {
                instance: self.instance,
                operation: id,
                kind: op.kind,
                flow: op.flow,
                record_write_id,
                heads: committed,
                sequence: op.sequence.ok_or(StoreError::Corrupt)?,
            };
            tx.commit()?;
            return Ok(AdmissionPublication::Committed(Box::new(receipt)));
        }
        if heads != op.expected {
            return Err(StoreError::Stale);
        }
        let previous: Vec<u8> =
            tx.query_row("SELECT commit_seq FROM meta WHERE singleton=1", [], |r| {
                r.get(0)
            })?;
        let sequence = decode_u64(&previous)?
            .checked_add(1)
            .ok_or(StoreError::Exhausted)?;
        let index = if op.kind == 0 { 0 } else { 2 };
        let changed=tx.execute("UPDATE heads SET revision=?1,object_ref=?2,identity=?3 WHERE scope_key=?4 AND identity=?5",params![op.desired.revision.to_be_bytes().as_slice(),encode_refs(r)?,op.desired.identity,op.desired.key,op.expected[index].identity])?;
        if changed != 1 {
            return Err(StoreError::Stale);
        }
        let mut after = op.expected;
        after[index] = op.desired;
        tx.execute(
            "UPDATE meta SET commit_seq=?1 WHERE singleton=1 AND commit_seq=?2",
            params![sequence.to_be_bytes().as_slice(), previous],
        )?;
        let changed=tx.execute("UPDATE preauth_operations SET state=1,committed_seq=?1,committed_heads=?2 WHERE operation_id=?3 AND state=0",params![sequence.to_be_bytes().as_slice(),encode_refs(&after)?,id.as_slice()])?;
        if changed != 1 {
            return Err(StoreError::Stale);
        }
        #[cfg(test)]
        probe_checkpoint(
            probe,
            if op.kind == 0 {
                CheckpointKind::CatalogPublish
            } else {
                CheckpointKind::PendingPublish
            },
            CommitPhase::Before,
            Some(id),
        );
        commit_write(tx, lose_reply)?;
        #[cfg(test)]
        probe_checkpoint(
            probe,
            if op.kind == 0 {
                CheckpointKind::CatalogPublish
            } else {
                CheckpointKind::PendingPublish
            },
            CommitPhase::After,
            Some(id),
        );
        Ok(AdmissionPublication::Committed(Box::new(
            AdmissionReceipt {
                instance: self.instance,
                operation: id,
                kind: op.kind,
                flow: op.flow,
                record_write_id,
                heads: after,
                sequence,
            },
        )))
    }
    pub fn admission_object(&self, id: [u8; 16]) -> Result<ObjectRef, StoreError> {
        self.validate_meta()?;
        let op = load(&self.connection, id)?.ok_or(StoreError::Unavailable)?;
        validate(self.instance, id, &op)?;
        op.desired.object.ok_or(StoreError::Corrupt)
    }
    /// Metadata inspection is not actual object readback, a domain ACK, or proof
    /// that an old external add stopped. Only publish with readback mints receipt.
    pub fn inspect_admission(&mut self, id: [u8; 16]) -> Result<OperationState, StoreError> {
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        let Some(op) = load(&tx, id)? else {
            return Ok(OperationState::Unregistered);
        };
        validate(self.instance, id, &op)?;
        let state = if op.state == 0 {
            if current_heads(&tx, self.instance, &op.expected)? == op.expected {
                OperationState::Prepared
            } else {
                OperationState::Superseded
            }
        } else if current_heads(&tx, self.instance, &op.expected)?
            == op.committed.ok_or(StoreError::Corrupt)?
        {
            OperationState::CommittedCurrent
        } else {
            OperationState::HistoricalCommit
        };
        tx.commit()?;
        Ok(state)
    }
    pub fn inspect_operation(&mut self, id: [u8; 16]) -> Result<OperationState, StoreError> {
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        let Some(op) = load_operation(&tx, id)? else {
            return Ok(OperationState::Unregistered);
        };
        validate_operation(self.instance, id, &op)?;
        let state = if op.state == 0 {
            if read_heads_from_stored(&tx, self.instance, &op.expected)? == op.expected {
                OperationState::Prepared
            } else {
                OperationState::Superseded
            }
        } else if read_heads_from_stored(&tx, self.instance, &op.expected)?
            == op.committed_heads.ok_or(StoreError::Corrupt)?
        {
            OperationState::CommittedCurrent
        } else {
            OperationState::HistoricalCommit
        };
        tx.commit()?;
        Ok(state)
    }
    fn validate_pending_snapshot(&mut self, snapshot: &PendingSnapshot) -> Result<(), StoreError> {
        if snapshot.instance != self.instance {
            return Err(StoreError::WrongStore);
        }
        let tx = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Deferred)?;
        validate_database(&tx, self.instance)?;
        if current_heads(&tx, self.instance, &snapshot.heads)? != snapshot.heads {
            return Err(StoreError::Stale);
        }
        tx.commit()?;
        Ok(())
    }
    pub fn acknowledge_pending(
        &mut self,
        flow: &mut DurableAuthFlow,
        receipt: &AdmissionReceipt,
        snapshot: &PendingSnapshot,
    ) -> Result<DurableFlowEffect, StoreError> {
        if receipt.instance != self.instance
            || receipt.kind != 1
            || receipt.flow != Some(snapshot.flow.bytes())
            || receipt.heads != snapshot.heads
        {
            return Err(StoreError::Stale);
        }
        self.validate_pending_snapshot(snapshot)?;
        let write = flow.pending_write().ok_or(StoreError::Unavailable)?;
        if Some(write.record().write_id()) != receipt.record_write_id.as_deref()
            || write.record().flow_id() != snapshot.flow
        {
            return Err(StoreError::Stale);
        }
        let writer = write.record().writer();
        let id = write.record().write_id().to_owned();
        flow.pending_readback_committed(
            writer,
            &id,
            snapshot
                .pending
                .as_deref()
                .ok_or(StoreError::MissingObject)?,
        )
        .map_err(|_| StoreError::Stale)
    }
    pub fn restore_pending(
        &mut self,
        snapshot: &PendingSnapshot,
        nonce: [u8; 16],
        generation: u64,
        clock: TrustedBootClock,
    ) -> Result<(DurableAuthFlow, DurableFlowEffect), StoreError> {
        self.validate_pending_snapshot(snapshot)?;
        let record = PendingRecord::decode_bound(
            snapshot.pending.as_deref().ok_or(StoreError::Unavailable)?,
            snapshot.flow,
            snapshot.heads[2].revision,
        )
        .map_err(|_| StoreError::Corrupt)?;
        DurableAuthFlow::restore(record, nonce, generation, clock).map_err(|_| StoreError::Stale)
    }
}

fn pending_descriptor(record_id: &str, heads: &[Head]) -> Result<String, StoreError> {
    Ok(digest(&tuple_bytes(&[
        b"nexus-pending-guarded-write-v1",
        record_id.as_bytes(),
        &encode_refs(&heads)?,
    ])))
}
