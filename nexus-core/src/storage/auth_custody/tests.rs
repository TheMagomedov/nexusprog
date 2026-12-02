use super::*;
use std::fs::DirBuilder;
use std::io::Write;
use std::os::unix::fs::DirBuilderExt;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::fs::symlink;
use std::sync::atomic::AtomicU64;
use std::sync::atomic::Ordering;
use std::time::SystemTime;
use std::time::UNIX_EPOCH;

static NEXT: AtomicU64 = AtomicU64::new(0);
struct Fixture {
    root: PathBuf,
    db: PathBuf,
    lock: PathBuf,
}
impl Fixture {
    fn new() -> Self {
        let base = Path::new("target/auth-custody-fixtures");
        fs::create_dir_all(base).unwrap();
        let root = base.join(format!(
            "{}-{}",
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        DirBuilder::new().mode(0o700).create(&root).unwrap();
        let root = fs::canonicalize(root).unwrap();
        Self {
            db: root.join("auth.sqlite"),
            lock: root.join("auth.sqlite.auth-custody.lock"),
            root,
        }
    }
    fn file(&self, path: &Path, bytes: &[u8]) {
        let mut file = OpenOptions::new()
            .create_new(true)
            .write(true)
            .mode(0o600)
            .open(path)
            .unwrap();
        file.write_all(bytes).unwrap();
        file.sync_all().unwrap();
    }
    fn database(&self) {
        self.file(&self.db, b"synthetic bytes; not SQL qualification");
    }
}

#[test]
fn independent_shared_leases_coexist_and_both_must_close_before_exclusive() {
    let f = Fixture::new();
    f.database();
    let first = SharedLease::try_acquire(&f.db).unwrap();
    let second = SharedLease::try_acquire(&f.db).unwrap();
    first.verify_identity().unwrap();
    second.verify_identity().unwrap();
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::Busy)
    ));
    drop(first);
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::Busy)
    ));
    drop(second);
    let maintenance = MaintenanceLease::try_acquire(&f.db).unwrap();
    assert_eq!(
        maintenance.observe_recovery_requirement().unwrap(),
        RecoveryObservation::NoRollbackJournalObserved
    );
}

#[test]
fn exclusive_excludes_shared_and_exclusive_without_waiting_or_upgrade() {
    let f = Fixture::new();
    f.database();
    let maintenance = MaintenanceLease::try_acquire(&f.db).unwrap();
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::Busy)
    ));
    assert!(matches!(
        SharedLease::try_acquire(&f.db),
        Err(CustodyError::Busy)
    ));
    maintenance.verify_identity().unwrap();
    drop(maintenance);
    let shared = SharedLease::try_acquire(&f.db).unwrap();
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::Busy)
    ));
    shared.verify_identity().unwrap();
}

#[test]
fn normal_drop_unlocks_a_duplicate_without_releasing_other_shared_owner() {
    let f = Fixture::new();
    f.database();
    let first = SharedLease::try_acquire(&f.db).unwrap();
    let duplicate = first.0.lock.file().try_clone().unwrap();
    let second = SharedLease::try_acquire(&f.db).unwrap();
    drop(first);
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::Busy)
    ));
    drop(second);
    let maintenance = MaintenanceLease::try_acquire(&f.db).unwrap();
    drop(duplicate);
    assert!(matches!(
        SharedLease::try_acquire(&f.db),
        Err(CustodyError::Busy)
    ));
    maintenance.verify_identity().unwrap();
}

#[test]
fn error_after_exclusive_acquisition_releases_lease_without_removing_evidence() {
    let f = Fixture::new();
    f.database();
    let wal = f.root.join("auth.sqlite-wal");
    f.file(&wal, b"retain foreign WAL");
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::Path(PathError::UnsupportedWal))
    ));
    assert_eq!(fs::read(&wal).unwrap(), b"retain foreign WAL");
    // Explicit removal belongs only to this synthetic fixture, not the module.
    fs::remove_file(&wal).unwrap();
    drop(MaintenanceLease::try_acquire(&f.db).unwrap());
}

#[test]
fn permanent_lock_inode_survives_drop_and_reopen() {
    let f = Fixture::new();
    f.database();
    drop(SharedLease::try_acquire(&f.db).unwrap());
    let first = fs::symlink_metadata(&f.lock).unwrap();
    drop(MaintenanceLease::try_acquire(&f.db).unwrap());
    let last = fs::symlink_metadata(&f.lock).unwrap();
    assert_eq!((first.dev(), first.ino()), (last.dev(), last.ino()));
    assert_eq!(last.mode() & 0o7777, 0o600);
    assert_eq!(last.len(), 0);
}

#[test]
fn rollback_journal_is_retained_and_only_exclusive_admission_is_available() {
    for bytes in [b"".as_slice(), b"unresolved rollback journal"] {
        let f = Fixture::new();
        f.database();
        let journal = f.root.join("auth.sqlite-journal");
        f.file(&journal, bytes);
        assert!(matches!(
            SharedLease::try_acquire(&f.db),
            Err(CustodyError::Path(PathError::RecoveryRequired))
        ));
        assert!(!f.lock.exists());
        let lease = MaintenanceLease::try_acquire(&f.db).unwrap();
        assert_eq!(
            lease.observe_recovery_requirement().unwrap(),
            RecoveryObservation::RollbackJournalRetained
        );
        assert_eq!(fs::read(&journal).unwrap(), bytes);
        assert!(matches!(
            MaintenanceLease::try_acquire(&f.db),
            Err(CustodyError::Busy)
        ));
        drop(lease);
        assert_eq!(fs::read(journal).unwrap(), bytes);
        assert_eq!(
            fs::read(&f.db).unwrap(),
            b"synthetic bytes; not SQL qualification"
        );
    }
}

#[test]
fn missing_database_never_creates_database_or_lock() {
    let f = Fixture::new();
    assert!(matches!(
        SharedLease::try_acquire(&f.db),
        Err(CustodyError::Path(PathError::MissingDatabase))
    ));
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::Path(PathError::MissingDatabase))
    ));
    assert!(!f.db.exists());
    assert!(!f.lock.exists());
}

#[test]
fn unsafe_lock_files_are_neither_followed_nor_repaired() {
    let f = Fixture::new();
    f.database();
    let target = f.root.join("target");
    f.file(&target, b"unchanged");
    symlink(&target, &f.lock).unwrap();
    assert!(matches!(
        SharedLease::try_acquire(&f.db),
        Err(CustodyError::InvalidLockFile)
    ));
    assert_eq!(fs::read(target).unwrap(), b"unchanged");
    let f = Fixture::new();
    f.database();
    f.file(&f.lock, b"");
    fs::hard_link(&f.lock, f.root.join("alias")).unwrap();
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::InvalidLockFile)
    ));
    for mode in [0o644, 0o660, 0o1600] {
        let f = Fixture::new();
        f.database();
        f.file(&f.lock, b"");
        fs::set_permissions(&f.lock, fs::Permissions::from_mode(mode)).unwrap();
        assert!(matches!(
            SharedLease::try_acquire(&f.db),
            Err(CustodyError::InvalidLockFile)
        ));
    }
    let f = Fixture::new();
    f.database();
    f.file(&f.lock, b"foreign marker");
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::InvalidLockFile)
    ));
    assert_eq!(fs::read(&f.lock).unwrap(), b"foreign marker");
}

#[test]
fn lock_and_db_replacement_are_detected_without_claiming_race_prevention() {
    let f = Fixture::new();
    f.database();
    let lease = SharedLease::try_acquire(&f.db).unwrap();
    fs::rename(&f.lock, f.root.join("old-lock")).unwrap();
    f.file(&f.lock, b"");
    assert_eq!(
        lease.verify_identity(),
        Err(CustodyError::LockIdentityChanged)
    );
    drop(lease);
    let lease = MaintenanceLease::try_acquire(&f.db).unwrap();
    fs::rename(&f.db, f.root.join("old-db")).unwrap();
    f.database();
    assert_eq!(
        lease.verify_identity(),
        Err(CustodyError::Path(PathError::Changed))
    );
}

#[test]
fn observed_journal_after_shared_admission_blocks_independent_open_preconditions() {
    let f = Fixture::new();
    f.database();
    let lease = SharedLease::try_acquire(&f.db).unwrap();
    f.file(&f.root.join("auth.sqlite-journal"), b"active journal");
    lease.verify_identity().unwrap();
    assert_eq!(
        lease.check_independent_open_preconditions(),
        Err(CustodyError::Path(PathError::RecoveryRequired))
    );
}
