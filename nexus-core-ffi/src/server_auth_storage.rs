//! Typed catalog-only storage handle over the existing caller-buffer ABI.
//! No raw Executor, receipt deserialization, auth UI or Keychain invocation.
use crate::engine::ApiError;
use nexus_core::storage::auth_custody::{CustodyError, MaintenanceLease};
use nexus_core::storage::auth_heads::StoreError;
use nexus_core::storage::auth_path::PathError;
use nexus_core::storage::auth_session::AuthStorageSession;
use nexus_core::storage::auth_session::CatalogCommitMetadata;
use nexus_core::storage::auth_session::CatalogPublication;
use nexus_core::storage::auth_session::ObjectEffect;
use nexus_core::storage::auth_session::ObjectEffectKind;
use nexus_core::storage::auth_session::SessionError;
use serde::Deserialize;
use serde_json::Value;
use serde_json::json;
use std::collections::BTreeMap;
use std::path::Path;

#[derive(Deserialize)]
#[serde(tag = "op", deny_unknown_fields)]
pub(super) enum Command {
    #[serde(rename = "server_auth_storage_create")]
    Create {
        path: String,
        instance: [u8; 32],
        owner: [u8; 16],
    },
    #[serde(rename = "server_auth_storage_reserve_installation")]
    ReserveInstallation {
        path: String,
        instance: [u8; 32],
        owner: [u8; 16],
    },
    #[serde(rename = "server_auth_storage_open")]
    Open {
        path: String,
        instance: [u8; 32],
        owner: [u8; 16],
    },
    #[serde(rename = "server_auth_storage_lookup")]
    Lookup {
        owner: [u8; 16],
        path: String,
        instance: [u8; 32],
        mode: OpenKind,
    },
    #[serde(rename = "server_auth_storage_close")]
    Close { session: u64 },
    #[serde(rename = "server_auth_storage_call")]
    Call { session: u64, action: Action },
}
impl Command {
    pub(super) fn needs_slot(&self, registry: &StorageRegistry) -> bool {
        match self {
            Self::Create { owner, .. }
            | Self::Open { owner, .. }
            | Self::ReserveInstallation { owner, .. } => !registry.owners.contains_key(owner),
            _ => false,
        }
    }
}

fn present_nullable<'de, D: serde::Deserializer<'de>, T: Deserialize<'de>>(
    deserializer: D,
) -> Result<Option<T>, D::Error> {
    Option::<T>::deserialize(deserializer)
}
#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "snake_case", deny_unknown_fields)]
pub(super) enum Action {
    CurrentCatalogReference {},
    SelectedCredentialReference {
        head: String,
        actual_selector: String,
        bytes: Vec<u8>,
        revision: u64,
        switch_generation: u64,
        account: String,
    },
    SelectedCredentialReadback {
        read_id: u64,
        actual_selector: String,
        bytes: Vec<u8>,
    },
    CurrentCatalogReadback {
        head: String,
        actual_selector: String,
        bytes: Vec<u8>,
    },
    PrepareCatalog {
        operation_id: [u8; 16],
    },
    RecoverCatalog {},
    Effect {},
    RequestRead {
        effect_id: u64,
    },
    RetryPut {
        effect_id: u64,
    },
    ObjectReadback {
        effect_id: u64,
        actual_selector: String,
        #[serde(deserialize_with = "present_nullable")]
        bytes: Option<Vec<u8>>,
    },
    CatalogReceipt {
        receipt_handle: u64,
    },
}

pub(super) fn execute(
    command: Command,
    registry: &mut StorageRegistry,
    id: u64,
) -> Result<Value, ApiError> {
    match command {
        Command::Create {
            path,
            instance,
            owner,
        } => opened(path, instance, owner, OpenKind::Create, registry, id),
        Command::Open {
            path,
            instance,
            owner,
        } => opened(path, instance, owner, OpenKind::Existing, registry, id),
        Command::ReserveInstallation {
            path,
            instance,
            owner,
        } => opened(
            path,
            instance,
            owner,
            OpenKind::ReserveInstallation,
            registry,
            id,
        ),
        Command::Lookup {
            owner,
            path,
            instance,
            mode,
        } => {
            let expected = OpenBinding {
                path,
                instance,
                kind: mode,
            };
            let record = registry
                .owners
                .get(&owner)
                .ok_or(ApiError::new("auth_storage_owner_unknown"))?;
            if record.binding != expected {
                return Err(ApiError::new("auth_storage_owner_binding_mismatch"));
            }
            owner_result(registry, &owner)
        }
        Command::Close { session } => {
            let owner = registry
                .sessions
                .get(&session)
                .ok_or(ApiError::new("session_closed"))?
                .owner;
            let record = registry
                .owners
                .get_mut(&owner)
                .ok_or(ApiError::new("auth_storage_registry_inconsistent"))?;
            record.phase = OwnerPhase::Closed;
            registry.sessions.remove(&session);
            Ok(json!({"closed":true,"owner_state":"closed"}))
        }
        Command::Call { session, action } => {
            let storage = &mut registry
                .sessions
                .get_mut(&session)
                .ok_or(ApiError::new("session_closed"))?
                .storage;
            let Storage::Catalog(owner) = storage else {
                return Err(ApiError::new("auth_storage_reservation_only"));
            };
            let (effect, publication) = match action {
                Action::CurrentCatalogReference {} => {
                    let (head, reference) = owner.current_catalog_reference().map_err(error)?;
                    return Ok(
                        json!({"session":session,"capability":"catalog_only","account_ready":false,"value":{"head":head,"reference":reference_value(&reference)}}),
                    );
                }
                Action::CurrentCatalogReadback {
                    head,
                    actual_selector,
                    bytes,
                } => {
                    if head.len() != 64 || actual_selector.len() > 128 || bytes.len() > 512 * 1024 {
                        return Err(ApiError::new("auth_storage_invalid_object"));
                    }
                    let view = owner
                        .current_catalog_readback(&head, &actual_selector, &bytes)
                        .map_err(error)?;
                    return Ok(
                        json!({"session":session,"capability":"catalog_only","account_ready":false,"value":{"revision":view.revision,"switch_generation":view.switch_generation,
                        "active_account":view.active_account,"accounts":view.accounts,"has_reservation":view.has_reservation}}),
                    );
                }
                Action::SelectedCredentialReference {
                    head,
                    actual_selector,
                    bytes,
                    revision,
                    switch_generation,
                    account,
                } => {
                    if head.len() != 64
                        || actual_selector.len() > 128
                        || account.len() != 36
                        || bytes.len() > 512 * 1024
                    {
                        return Err(ApiError::new("auth_storage_invalid_object"));
                    }
                    let (read_id, reference) = owner
                        .selected_credential_reference(
                            &head,
                            &actual_selector,
                            &bytes,
                            revision,
                            switch_generation,
                            &account,
                        )
                        .map_err(error)?;
                    return Ok(
                        json!({"session":session,"capability":"catalog_only","account_ready":false,"value":{"read_id":read_id,"reference":reference_value(&reference)}}),
                    );
                }
                Action::SelectedCredentialReadback {
                    read_id,
                    actual_selector,
                    bytes,
                } => {
                    if actual_selector.len() > 128 || bytes.len() > 512 * 1024 {
                        return Err(ApiError::new("auth_storage_invalid_object"));
                    }
                    owner
                        .selected_credential_readback(read_id, &actual_selector, &bytes)
                        .map_err(error)?;
                    return Ok(
                        json!({"session":session,"capability":"catalog_only","account_ready":false,"value":{"local_credential_verified":true}}),
                    );
                }
                Action::PrepareCatalog { operation_id } => (
                    Some(owner.prepare_catalog(operation_id).map_err(error)?),
                    None,
                ),
                Action::RecoverCatalog {} => (owner.recover_catalog().map_err(error)?, None),
                Action::Effect {} => (Some(owner.effect().map_err(error)?), None),
                Action::RequestRead { effect_id } => {
                    (Some(owner.request_read(effect_id).map_err(error)?), None)
                }
                Action::RetryPut { effect_id } => {
                    (Some(owner.retry_put(effect_id).map_err(error)?), None)
                }
                Action::ObjectReadback {
                    effect_id,
                    actual_selector,
                    bytes,
                } => {
                    if actual_selector.len() > 128
                        || bytes.as_ref().is_some_and(|b| b.len() > 512 * 1024)
                    {
                        return Err(ApiError::new("auth_storage_invalid_object"));
                    }
                    (
                        None,
                        Some(publication(
                            owner
                                .object_readback(effect_id, &actual_selector, bytes.as_deref())
                                .map_err(error)?,
                        )),
                    )
                }
                Action::CatalogReceipt { receipt_handle } => (
                    None,
                    Some(committed(
                        owner
                            .catalog_receipt_metadata(receipt_handle)
                            .map_err(error)?,
                    )),
                ),
            };
            Ok(
                json!({"session":session,"capability":"catalog_only","effect":effect.map(effect_value),"publication":publication}),
            )
        }
    }
}

// Nonces are idempotency identifiers inside this process, not authentication.
// Never evict tombstones: a late caller must not recreate a closed authority.
const MAX_OWNER_RECORDS: usize = 64;
#[derive(Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub(super) enum OpenKind {
    Create,
    Existing,
    ReserveInstallation,
}
#[derive(PartialEq, Eq)]
struct OpenBinding {
    path: String,
    instance: [u8; 32],
    kind: OpenKind,
}
enum OwnerPhase {
    Opening,
    Live(u64),
    Closed,
    Failed(&'static str),
}
struct OwnerRecord {
    binding: OpenBinding,
    phase: OwnerPhase,
}
enum Storage {
    Catalog(Box<AuthStorageSession>),
    Reservation { _lease: Box<MaintenanceLease> },
}
struct OwnedStorage {
    owner: [u8; 16],
    storage: Storage,
}
#[derive(Default)]
pub(super) struct StorageRegistry {
    sessions: BTreeMap<u64, OwnedStorage>,
    owners: BTreeMap<[u8; 16], OwnerRecord>,
}
impl StorageRegistry {
    pub(super) fn live_count(&self) -> usize {
        self.sessions.len()
    }
}
fn owner_result(registry: &StorageRegistry, owner: &[u8; 16]) -> Result<Value, ApiError> {
    let record = registry
        .owners
        .get(owner)
        .ok_or(ApiError::new("auth_storage_owner_unknown"))?;
    let (session, state, failure) = match record.phase {
        OwnerPhase::Opening => return Err(ApiError::new("auth_storage_open_outcome_unknown")),
        OwnerPhase::Live(id) => {
            if !registry.sessions.contains_key(&id) {
                return Err(ApiError::new("auth_storage_registry_inconsistent"));
            }
            (Some(id), "live", None)
        }
        OwnerPhase::Closed => (None, "closed", None),
        OwnerPhase::Failed(code) => (None, "failed", Some(code)),
    };
    let capability = match record.binding.kind {
        OpenKind::ReserveInstallation => "installation_reservation",
        _ => "catalog_only",
    };
    Ok(
        json!({"session":session,"owner_state":state,"failure_code":failure,"capability":capability,"effect":null,"publication":null}),
    )
}
fn opened(
    path: String,
    instance: [u8; 32],
    owner: [u8; 16],
    kind: OpenKind,
    registry: &mut StorageRegistry,
    id: u64,
) -> Result<Value, ApiError> {
    if owner == [0; 16] || instance == [0; 32] || path.len() > 4096 {
        return Err(ApiError::new("auth_storage_invalid_input"));
    }
    let binding = OpenBinding {
        path,
        instance,
        kind,
    };
    if let Some(record) = registry.owners.get(&owner) {
        if record.binding != binding {
            return Err(ApiError::new("auth_storage_owner_binding_mismatch"));
        }
        match record.phase {
            OwnerPhase::Live(_) => return owner_result(registry, &owner),
            OwnerPhase::Closed => return Err(ApiError::new("auth_storage_owner_closed")),
            OwnerPhase::Failed(_) => return Err(ApiError::new("auth_storage_owner_failed")),
            OwnerPhase::Opening => return Err(ApiError::new("auth_storage_open_outcome_unknown")),
        }
    }
    if registry.owners.len() >= MAX_OWNER_RECORDS {
        return Err(ApiError::new("auth_storage_owner_capacity"));
    }
    registry.owners.insert(
        owner,
        OwnerRecord {
            binding,
            phase: OwnerPhase::Opening,
        },
    );
    let binding = &registry
        .owners
        .get(&owner)
        .ok_or(ApiError::new("auth_storage_registry_inconsistent"))?
        .binding;
    let result = match kind {
        OpenKind::Create => AuthStorageSession::create_new(Path::new(&binding.path), instance)
            .map(|session| Storage::Catalog(Box::new(session))),
        OpenKind::Existing => AuthStorageSession::open_existing(Path::new(&binding.path), instance)
            .map(|session| Storage::Catalog(Box::new(session))),
        OpenKind::ReserveInstallation => {
            MaintenanceLease::reserve_new_installation(Path::new(&binding.path))
                .map(|lease| Storage::Reservation {
                    _lease: Box::new(lease),
                })
                .map_err(SessionError::from)
        }
    };
    match result {
        Ok(storage) => {
            registry
                .sessions
                .insert(id, OwnedStorage { owner, storage });
            registry
                .owners
                .get_mut(&owner)
                .ok_or(ApiError::new("auth_storage_registry_inconsistent"))?
                .phase = OwnerPhase::Live(id);
            owner_result(registry, &owner)
        }
        Err(value) => {
            let value = error(value);
            registry
                .owners
                .get_mut(&owner)
                .ok_or(ApiError::new("auth_storage_registry_inconsistent"))?
                .phase = OwnerPhase::Failed(value.code);
            Err(value)
        }
    }
}

fn reference_value(reference: &nexus_core::storage::auth_heads::ObjectRef) -> Value {
    json!({"service":reference.service(),"selector":reference.selector(),"payload_hash":reference.payload_hash(),"payload_length":reference.payload_length()})
}
fn effect_value(effect: ObjectEffect) -> Value {
    let reference = effect.reference();
    json!({"effect_id":effect.id(),"kind":match effect.kind(){ObjectEffectKind::Put=>"immutable_put",ObjectEffectKind::Read=>"immutable_read"},
        "reference":reference_value(reference),
        "bytes":effect.bytes_for_secure_store()})
}
fn committed(value: CatalogCommitMetadata) -> Value {
    json!({"kind":"catalog_committed","receipt_handle":value.receipt_handle,"operation_id":value.operation_id,"commit_sequence":value.commit_sequence,"account_ready":false})
}
fn publication(value: CatalogPublication) -> Value {
    match value {
        CatalogPublication::Committed(value) => committed(value),
        CatalogPublication::HistoricalCommit => {
            json!({"kind":"historical_commit","account_ready":false})
        }
    }
}
fn error(value: SessionError) -> ApiError {
    ApiError::new(match value {
        SessionError::Custody(CustodyError::Busy) | SessionError::Store(StoreError::Busy) => {
            "auth_storage_busy"
        }
        SessionError::RecoveryRequired
        | SessionError::Custody(CustodyError::Path(PathError::RecoveryRequired)) => {
            "auth_storage_recovery_required"
        }
        SessionError::Custody(CustodyError::LockIdentityChanged)
        | SessionError::Custody(CustodyError::Path(PathError::Changed)) => {
            "auth_storage_path_changed"
        }
        SessionError::Custody(_) => "auth_storage_unsafe_or_unavailable_path",
        SessionError::PendingEffect => "auth_storage_pending_effect",
        SessionError::NoEffect => "auth_storage_no_effect",
        SessionError::StaleEffect => "auth_storage_stale_effect",
        SessionError::ObjectUnavailable => "auth_storage_object_unavailable",
        SessionError::ReceiptUnavailable => "auth_storage_receipt_unavailable",
        SessionError::Exhausted | SessionError::Store(StoreError::Exhausted) => {
            "auth_storage_exhausted"
        }
        SessionError::Store(StoreError::CommitOutcomeUnknown) => {
            "auth_storage_commit_outcome_unknown"
        }
        SessionError::Store(StoreError::AlreadyExists) => "auth_storage_already_exists",
        SessionError::Store(StoreError::WrongStore) => "auth_storage_binding_mismatch",
        SessionError::Store(StoreError::Corrupt) => "auth_storage_corrupt",
        SessionError::Store(StoreError::InvalidInput) => "auth_storage_invalid_input",
        SessionError::Store(StoreError::Stale) | SessionError::Store(StoreError::Conflict) => {
            "auth_storage_stale"
        }
        SessionError::Store(_) => "auth_storage_unavailable",
    })
}
