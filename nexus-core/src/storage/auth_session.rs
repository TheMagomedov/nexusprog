//! Short-lived exclusive auth storage session for immutable-object effects.
//!
//! This first vertical slice admits only the new-store catalog. A catalog commit
//! is never an authenticated account. All SQL happens while an actual exclusive
//! cooperative lease is held. Native routing remains off; private parent custody
//! and no replacement by cooperating participants remain caller obligations.

use super::auth_custody::CustodyError;
use super::auth_custody::MaintenanceLease;
use super::auth_custody::RecoveryObservation;
use super::auth_heads::AdmissionPublication;
use super::auth_heads::AdmissionReceipt;
use super::auth_heads::Executor;
use super::auth_heads::ObjectPut;
use super::auth_heads::ObjectRef;
use super::auth_heads::StoreError;
use std::fmt;
use std::path::Path;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum SessionError {
    Custody(CustodyError),
    Store(StoreError),
    RecoveryRequired,
    PendingEffect,
    NoEffect,
    StaleEffect,
    ObjectUnavailable,
    ReceiptUnavailable,
    Exhausted,
}
impl From<CustodyError> for SessionError {
    fn from(value: CustodyError) -> Self {
        Self::Custody(value)
    }
}
impl From<StoreError> for SessionError {
    fn from(value: StoreError) -> Self {
        Self::Store(value)
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum ObjectEffectKind {
    Put,
    Read,
}

/// This is a request to the platform object store, never commit evidence.
pub struct ObjectEffect {
    id: u64,
    kind: ObjectEffectKind,
    reference: ObjectRef,
    bytes: Option<Vec<u8>>,
}
impl ObjectEffect {
    pub fn id(&self) -> u64 {
        self.id
    }
    pub fn kind(&self) -> ObjectEffectKind {
        self.kind
    }
    pub fn reference(&self) -> &ObjectRef {
        &self.reference
    }
    pub fn bytes_for_secure_store(&self) -> Option<&[u8]> {
        self.bytes.as_deref()
    }
}
impl fmt::Debug for ObjectEffect {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("ObjectEffect([REDACTED])")
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct CatalogCommitMetadata {
    pub receipt_handle: u64,
    pub operation_id: [u8; 16],
    pub commit_sequence: u64,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum CatalogPublication {
    Committed(CatalogCommitMetadata),
    HistoricalCommit,
}

/// Display metadata only. Credential values and receipt authority remain in Rust.
pub struct CurrentCatalog {
    pub revision: u64,
    pub switch_generation: u64,
    pub active_account: Option<String>,
    pub accounts: Vec<String>,
    pub has_reservation: bool,
}

struct PendingEffect {
    id: u64,
    kind: ObjectEffectKind,
    put: ObjectPut,
}
struct OwnedReceipt {
    id: u64,
    receipt: Box<AdmissionReceipt>,
}

/// Has no constructor from a raw Executor and never exports one. SQLite drops
/// before the lease, including on errors/unwind. Close releases memory/custody,
/// not SQL rows, objects, accounts, pending work or authentication state.
pub struct AuthStorageSession {
    executor: Executor,
    custody: MaintenanceLease,
    next_handle: u64,
    pending: Option<PendingEffect>,
    receipt: Option<OwnedReceipt>,
    selection: Option<(u64, super::auth_heads::SelectedCredential)>,
}

impl AuthStorageSession {
    pub fn create_new(path: &Path, instance: [u8; 32]) -> Result<Self, SessionError> {
        let mut custody = MaintenanceLease::for_exclusive_creation(path)?;
        let executor = Executor::create_guarded(path, instance)?;
        custody.bind_exclusive_creation()?;
        Ok(Self {
            executor,
            custody,
            next_handle: 0,
            pending: None,
            receipt: None,
            selection: None,
        })
    }
    pub fn open_existing(path: &Path, instance: [u8; 32]) -> Result<Self, SessionError> {
        let custody = MaintenanceLease::try_acquire(path)?;
        if custody.observe_recovery_requirement()? != RecoveryObservation::NoRollbackJournalObserved
        {
            return Err(SessionError::RecoveryRequired);
        }
        // No cooperating SQL connection/writer may exist under this actual
        // exclusive lease, so a new journal cannot appear in the startup gap.
        let executor = Executor::open_guarded(path, instance)?;
        custody.verify_identity()?;
        Ok(Self {
            executor,
            custody,
            next_handle: 0,
            pending: None,
            receipt: None,
            selection: None,
        })
    }
    fn verify(&self) -> Result<(), SessionError> {
        if self.custody.observe_recovery_requirement()?
            != RecoveryObservation::NoRollbackJournalObserved
        {
            return Err(SessionError::RecoveryRequired);
        }
        Ok(())
    }
    fn reserve(&mut self) -> Result<u64, SessionError> {
        self.next_handle = self
            .next_handle
            .checked_add(1)
            .ok_or(SessionError::Exhausted)?;
        Ok(self.next_handle)
    }
    fn require_idle(&self) -> Result<(), SessionError> {
        if self.pending.is_some() {
            Err(SessionError::PendingEffect)
        } else {
            Ok(())
        }
    }
    pub fn current_catalog_reference(&mut self) -> Result<(String, ObjectRef), SessionError> {
        self.verify()?;
        Ok(self.executor.current_catalog_reference()?)
    }
    pub fn current_catalog_readback(
        &mut self,
        expected_head: &str,
        selector: &str,
        bytes: &[u8],
    ) -> Result<CurrentCatalog, SessionError> {
        self.verify()?;
        let catalog = self
            .executor
            .current_catalog_readback(expected_head, selector, bytes)?;
        Ok(CurrentCatalog {
            has_reservation: catalog.has_reservation(),
            revision: catalog.revision,
            switch_generation: catalog.switch_generation,
            active_account: catalog.active_account,
            accounts: catalog
                .entries
                .into_iter()
                .map(|entry| entry.account_id)
                .collect(),
        })
    }

    pub fn selected_credential_reference(
        &mut self,
        catalog_head: &str,
        catalog_selector: &str,
        catalog_bytes: &[u8],
        revision: u64,
        switch_generation: u64,
        account: &str,
    ) -> Result<(u64, ObjectRef), SessionError> {
        self.selection = None;
        self.verify()?;
        self.require_idle()?;
        let selection = self.executor.selected_credential_reference(
            catalog_head,
            catalog_selector,
            catalog_bytes,
            revision,
            switch_generation,
            account,
        )?;
        let reference = selection.reference().clone();
        let id = self.reserve()?;
        self.selection = Some((id, selection));
        Ok((id, reference))
    }
    pub fn selected_credential_readback(
        &mut self,
        id: u64,
        selector: &str,
        bytes: &[u8],
    ) -> Result<(), SessionError> {
        self.verify()?;
        self.require_idle()?;
        if !self
            .selection
            .as_ref()
            .is_some_and(|(current, _)| *current == id)
        {
            return Err(SessionError::StaleEffect);
        }
        let (_, selection) = self.selection.take().ok_or(SessionError::StaleEffect)?;
        Ok(self
            .executor
            .selected_credential_readback(&selection, selector, bytes)?)
    }

    pub fn prepare_catalog(&mut self, operation: [u8; 16]) -> Result<ObjectEffect, SessionError> {
        self.verify()?;
        self.require_idle()?;
        let id = self.reserve()?;
        let put = self.executor.prepare_initial_catalog(operation)?;
        self.pending = Some(PendingEffect {
            id,
            kind: ObjectEffectKind::Put,
            put,
        });
        self.effect()
    }
    /// Reconciles the same durable catalog operation even if its caller lost the
    /// original random operation ID. Reads first; Missing never proves no Add.
    pub fn recover_catalog(&mut self) -> Result<Option<ObjectEffect>, SessionError> {
        self.verify()?;
        self.require_idle()?;
        let id = self.reserve()?;
        let Some(put) = self.executor.recover_initial_catalog()? else {
            return Ok(None);
        };
        self.pending = Some(PendingEffect {
            id,
            kind: ObjectEffectKind::Read,
            put,
        });
        self.effect().map(Some)
    }
    pub fn effect(&self) -> Result<ObjectEffect, SessionError> {
        self.verify()?;
        let pending = self.pending.as_ref().ok_or(SessionError::NoEffect)?;
        Ok(ObjectEffect {
            id: pending.id,
            kind: pending.kind,
            reference: pending.put.reference().clone(),
            bytes: match pending.kind {
                ObjectEffectKind::Put => Some(pending.put.bytes_for_immutable_store().to_vec()),
                ObjectEffectKind::Read => None,
            },
        })
    }
    pub fn request_read(&mut self, effect: u64) -> Result<ObjectEffect, SessionError> {
        self.replace_effect(effect, ObjectEffectKind::Read)
    }
    pub fn retry_put(&mut self, effect: u64) -> Result<ObjectEffect, SessionError> {
        self.replace_effect(effect, ObjectEffectKind::Put)
    }
    fn replace_effect(
        &mut self,
        effect: u64,
        kind: ObjectEffectKind,
    ) -> Result<ObjectEffect, SessionError> {
        self.verify()?;
        if self.pending.as_ref().ok_or(SessionError::NoEffect)?.id != effect {
            return Err(SessionError::StaleEffect);
        }
        let id = self.reserve()?;
        let pending = self.pending.as_mut().ok_or(SessionError::NoEffect)?;
        pending.id = id;
        pending.kind = kind;
        self.effect()
    }
    /// Only exact actual readback may reach guarded SQL publication. No API
    /// accepts an AdmissionReceipt, successful-Add boolean or caller-made proof.
    pub fn object_readback(
        &mut self,
        effect: u64,
        selector: &str,
        bytes: Option<&[u8]>,
    ) -> Result<CatalogPublication, SessionError> {
        self.verify()?;
        let pending = self.pending.as_ref().ok_or(SessionError::NoEffect)?;
        if pending.id != effect {
            return Err(SessionError::StaleEffect);
        }
        if pending.put.reference().selector() != selector {
            return Err(StoreError::WrongStore.into());
        }
        let bytes = bytes.ok_or(SessionError::ObjectUnavailable)?;
        let operation = pending.put.operation_id();
        // Reserve before any durable commit; exhaustion can never follow a
        // committed write without enough room to retain its owned receipt.
        let receipt_handle = self.reserve()?;
        match self
            .executor
            .publish_admission(operation, selector, bytes)?
        {
            AdmissionPublication::Committed(receipt) => {
                let metadata = CatalogCommitMetadata {
                    receipt_handle,
                    operation_id: receipt.operation_id(),
                    commit_sequence: receipt.commit_sequence(),
                };
                self.receipt = Some(OwnedReceipt {
                    id: receipt_handle,
                    receipt,
                });
                self.pending = None;
                Ok(CatalogPublication::Committed(metadata))
            }
            AdmissionPublication::HistoricalCommit => {
                self.pending = None;
                Ok(CatalogPublication::HistoricalCommit)
            }
        }
    }
    /// Metadata only. The actual authority value remains owned by this session;
    /// catalog evidence cannot be fed to any authentication/adoption action.
    pub fn catalog_receipt_metadata(
        &self,
        handle: u64,
    ) -> Result<CatalogCommitMetadata, SessionError> {
        self.verify()?;
        let owned = self
            .receipt
            .as_ref()
            .filter(|r| r.id == handle)
            .ok_or(SessionError::ReceiptUnavailable)?;
        Ok(CatalogCommitMetadata {
            receipt_handle: owned.id,
            operation_id: owned.receipt.operation_id(),
            commit_sequence: owned.receipt.commit_sequence(),
        })
    }
}

#[cfg(test)]
mod tests;
