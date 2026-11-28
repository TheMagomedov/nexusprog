use super::*;
use crate::storage::auth_custody::SharedLease;
use std::fs;
use std::fs::OpenOptions;
use std::io::Write;
use std::os::unix::fs::DirBuilderExt;
use std::os::unix::fs::OpenOptionsExt;
use std::path::PathBuf;
use std::sync::atomic::AtomicU64;
use std::sync::atomic::Ordering;
use std::time::SystemTime;
use std::time::UNIX_EPOCH;

static NEXT: AtomicU64 = AtomicU64::new(0);
fn fixture() -> PathBuf {
    let root = Path::new("target/auth-session-fixtures");
    fs::create_dir_all(root).unwrap();
    let path = root.join(format!(
        "{}-{}",
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    fs::DirBuilder::new().mode(0o700).create(&path).unwrap();
    fs::canonicalize(path).unwrap().join("auth.sqlite")
}
fn write_private(path: &Path, bytes: &[u8]) {
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(path)
        .unwrap();
    file.write_all(bytes).unwrap();
    file.sync_all().unwrap();
}

#[test]
fn catalog_commit_requires_actual_readback_and_retains_owned_receipt() {
    let path = fixture();
    let mut session = AuthStorageSession::create_new(&path, [71; 32]).unwrap();
    let effect = session.prepare_catalog([72; 16]).unwrap();
    assert_eq!(effect.kind(), ObjectEffectKind::Put);
    assert!(matches!(
        session.object_readback(effect.id(), effect.reference().selector(), None),
        Err(SessionError::ObjectUnavailable)
    ));
    let committed = session
        .object_readback(
            effect.id(),
            effect.reference().selector(),
            effect.bytes_for_secure_store(),
        )
        .unwrap();
    let CatalogPublication::Committed(metadata) = committed else {
        panic!("new commit expected")
    };
    assert_eq!(metadata.operation_id, [72; 16]);
    assert_eq!(metadata.commit_sequence, 1);
    assert_eq!(
        session
            .catalog_receipt_metadata(metadata.receipt_handle)
            .unwrap(),
        metadata
    );
    assert_eq!(
        session.catalog_receipt_metadata(metadata.receipt_handle + 1),
        Err(SessionError::ReceiptUnavailable)
    );
    assert!(matches!(session.effect(), Err(SessionError::NoEffect)));
}

#[test]
fn session_lifetime_is_exclusive_and_close_allows_reopen_without_deletion() {
    let path = fixture();
    let session = AuthStorageSession::create_new(&path, [71; 32]).unwrap();
    assert!(matches!(
        AuthStorageSession::open_existing(&path, [71; 32]),
        Err(SessionError::Custody(CustodyError::Busy))
    ));
    assert!(matches!(
        SharedLease::try_acquire(&path),
        Err(CustodyError::Busy)
    ));
    drop(session);
    let bytes = fs::read(&path).unwrap();
    drop(AuthStorageSession::open_existing(&path, [71; 32]).unwrap());
    assert_eq!(fs::read(&path).unwrap(), bytes);
    drop(SharedLease::try_acquire(&path).unwrap());
}

#[test]
fn restart_recovers_same_operation_and_missing_does_not_authorize_commit() {
    let path = fixture();
    let mut first = AuthStorageSession::create_new(&path, [71; 32]).unwrap();
    let old = first.prepare_catalog([72; 16]).unwrap();
    let bytes = old.bytes_for_secure_store().unwrap().to_vec();
    let selector = old.reference().selector().to_string();
    drop(first);
    let mut restored = AuthStorageSession::open_existing(&path, [71; 32]).unwrap();
    let read = restored.recover_catalog().unwrap().unwrap();
    assert_eq!(read.kind(), ObjectEffectKind::Read);
    assert!(read.bytes_for_secure_store().is_none());
    assert_eq!(read.reference().selector(), selector);
    assert_eq!(
        restored.object_readback(read.id(), &selector, None),
        Err(SessionError::ObjectUnavailable)
    );
    let retry = restored.retry_put(read.id()).unwrap();
    assert_eq!(retry.bytes_for_secure_store().unwrap(), bytes);
    assert_eq!(
        restored.object_readback(read.id(), &selector, Some(&bytes)),
        Err(SessionError::StaleEffect)
    );
    assert!(matches!(
        restored
            .object_readback(retry.id(), &selector, Some(&bytes))
            .unwrap(),
        CatalogPublication::Committed(_)
    ));
}

#[test]
fn wrong_selector_or_bytes_never_consumes_the_pending_authority() {
    let path = fixture();
    let mut session = AuthStorageSession::create_new(&path, [71; 32]).unwrap();
    let put = session.prepare_catalog([72; 16]).unwrap();
    assert_eq!(
        session.object_readback(put.id(), "authobj-v1:wrong", put.bytes_for_secure_store()),
        Err(SessionError::Store(StoreError::WrongStore))
    );
    assert!(
        session
            .object_readback(put.id(), put.reference().selector(), Some(b"wrong"))
            .is_err()
    );
    assert_eq!(session.effect().unwrap().id(), put.id());
    let read = session.request_read(put.id()).unwrap();
    assert_ne!(read.id(), put.id());
    assert_eq!(
        session.object_readback(
            put.id(),
            put.reference().selector(),
            put.bytes_for_secure_store()
        ),
        Err(SessionError::StaleEffect)
    );
    assert!(matches!(
        session
            .object_readback(
                read.id(),
                put.reference().selector(),
                put.bytes_for_secure_store()
            )
            .unwrap(),
        CatalogPublication::Committed(_)
    ));
}

#[test]
fn committed_catalog_recovery_is_idempotent_and_not_an_account_session() {
    let path = fixture();
    let mut first = AuthStorageSession::create_new(&path, [71; 32]).unwrap();
    let put = first.prepare_catalog([72; 16]).unwrap();
    let CatalogPublication::Committed(original) = first
        .object_readback(
            put.id(),
            put.reference().selector(),
            put.bytes_for_secure_store(),
        )
        .unwrap()
    else {
        panic!()
    };
    drop(first);
    let mut reopened = AuthStorageSession::open_existing(&path, [71; 32]).unwrap();
    let read = reopened.recover_catalog().unwrap().unwrap();
    let CatalogPublication::Committed(recovered) = reopened
        .object_readback(
            read.id(),
            put.reference().selector(),
            put.bytes_for_secure_store(),
        )
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(recovered.commit_sequence, original.commit_sequence);
    assert_eq!(recovered.operation_id, original.operation_id);
}

#[test]
fn journal_before_open_is_preserved_without_sql_read_or_recovery() {
    let path = fixture();
    drop(AuthStorageSession::create_new(&path, [71; 32]).unwrap());
    let before = fs::read(&path).unwrap();
    let journal = path.with_file_name("auth.sqlite-journal");
    write_private(&journal, b"unknown recovery bytes");
    assert!(matches!(
        AuthStorageSession::open_existing(&path, [71; 32]),
        Err(SessionError::RecoveryRequired)
    ));
    assert_eq!(fs::read(&path).unwrap(), before);
    assert_eq!(fs::read(journal).unwrap(), b"unknown recovery bytes");
}

#[test]
fn create_rejects_orphan_journal_and_existing_or_incomplete_files() {
    let path = fixture();
    let journal = path.with_file_name("auth.sqlite-journal");
    write_private(&journal, b"orphan");
    assert!(AuthStorageSession::create_new(&path, [71; 32]).is_err());
    assert!(!path.exists());
    assert_eq!(fs::read(journal).unwrap(), b"orphan");
    let path = fixture();
    write_private(&path, b"");
    assert!(AuthStorageSession::open_existing(&path, [71; 32]).is_err());
    assert_eq!(fs::read(&path).unwrap(), b"");
    assert!(AuthStorageSession::create_new(&path, [71; 32]).is_err());
    assert_eq!(fs::read(&path).unwrap(), b"");
}

#[test]
fn wrong_instance_and_foreign_file_remain_unchanged_and_release_custody() {
    let path = fixture();
    drop(AuthStorageSession::create_new(&path, [71; 32]).unwrap());
    let before = fs::read(&path).unwrap();
    assert!(AuthStorageSession::open_existing(&path, [70; 32]).is_err());
    assert_eq!(fs::read(&path).unwrap(), before);
    drop(AuthStorageSession::open_existing(&path, [71; 32]).unwrap());
    let path = fixture();
    write_private(&path, b"foreign bytes");
    assert!(AuthStorageSession::open_existing(&path, [71; 32]).is_err());
    assert_eq!(fs::read(path).unwrap(), b"foreign bytes");
}

#[test]
fn handle_exhaustion_precedes_durable_prepare_and_pending_cannot_be_replaced() {
    let path = fixture();
    let mut session = AuthStorageSession::create_new(&path, [71; 32]).unwrap();
    session.next_handle = u64::MAX;
    assert!(matches!(
        session.prepare_catalog([72; 16]),
        Err(SessionError::Exhausted)
    ));
    drop(session);
    let mut restored = AuthStorageSession::open_existing(&path, [71; 32]).unwrap();
    assert!(restored.recover_catalog().unwrap().is_none());
    let effect = restored.prepare_catalog([72; 16]).unwrap();
    assert!(matches!(
        restored.prepare_catalog([73; 16]),
        Err(SessionError::PendingEffect)
    ));
    assert_eq!(restored.effect().unwrap().id(), effect.id());
}

#[test]
fn only_guarded_session_requires_canonical_parent() {
    let db = fixture();
    let directory = db.parent().unwrap();
    let alias = directory.with_extension("alias");
    std::os::unix::fs::symlink(directory, &alias).unwrap();
    let aliased_db = alias.join("auth.sqlite");
    assert!(AuthStorageSession::create_new(&aliased_db, [71; 32]).is_err());
    assert!(!db.exists());
    drop(Executor::create_new(&aliased_db, [71; 32]).unwrap());
    let before = fs::read(&db).unwrap();
    drop(Executor::open_existing(&aliased_db, [71; 32]).unwrap());
    assert!(AuthStorageSession::open_existing(&aliased_db, [71; 32]).is_err());
    drop(AuthStorageSession::open_existing(&db, [71; 32]).unwrap());
    assert_eq!(fs::read(&db).unwrap(), before);
    let linked_db = directory.join("linked.sqlite");
    std::os::unix::fs::symlink(&db, &linked_db).unwrap();
    assert!(Executor::open_existing(&linked_db, [71; 32]).is_err());
    assert!(AuthStorageSession::open_existing(&linked_db, [71; 32]).is_err());
    fs::remove_file(alias).unwrap();
    fs::remove_dir_all(directory).unwrap();
}
