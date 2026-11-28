use super::*;
use crate::storage::auth_heads::Executor;
use rusqlite::Connection;
use std::fs::DirBuilder;
use std::fs::OpenOptions;
use std::io::Write;
use std::os::unix::fs::DirBuilderExt;
use std::os::unix::fs::OpenOptionsExt;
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
}
impl Fixture {
    fn new() -> Self {
        let base = Path::new("target/auth-path-fixtures");
        fs::create_dir_all(base).unwrap();
        let name = format!(
            "{}-{}",
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        );
        let relative = base.join(name);
        DirBuilder::new().mode(0o700).create(&relative).unwrap();
        let root = fs::canonicalize(relative).unwrap();
        Self {
            db: root.join("auth.sqlite"),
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
    fn db(&self) {
        self.file(&self.db, b"synthetic private bytes");
    }
    fn sidecar(&self, suffix: &str) -> PathBuf {
        self.root.join(format!("auth.sqlite{suffix}"))
    }
}

fn error(result: Result<PathObservation, PathError>, expected: PathError) {
    assert_eq!(result.unwrap_err(), expected);
}

#[test]
fn absence_is_not_creation_or_reservation() {
    let f = Fixture::new();
    let absent = PathObservation::for_creation(&f.db).unwrap();
    absent.revalidate().unwrap();
    assert!(!f.db.exists());
    f.db();
    assert_eq!(absent.revalidate(), Err(PathError::AlreadyExists));
    let existing = PathObservation::existing(&f.db).unwrap();
    existing.revalidate().unwrap();
    assert_eq!(fs::read(&f.db).unwrap(), b"synthetic private bytes");
}

#[test]
fn missing_existing_never_creates() {
    let f = Fixture::new();
    error(PathObservation::existing(&f.db), PathError::MissingDatabase);
    assert!(!f.db.exists());
}

#[test]
fn lexical_aliases_and_nonabsolute_paths_are_rejected() {
    let f = Fixture::new();
    for path in [
        "",
        ":memory:",
        "relative.sqlite",
        "/",
        "/auth.sqlite",
        "/a//b",
        "/a/./b",
        "/a/../b",
        "/a/b/",
    ] {
        error(
            PathObservation::for_creation(Path::new(path)),
            PathError::InvalidPath,
        );
    }
    error(
        PathObservation::for_creation(&f.root.join("./auth.sqlite")),
        PathError::InvalidPath,
    );
}

#[test]
fn directory_must_be_private_and_special_bits_are_rejected() {
    let f = Fixture::new();
    for mode in [0o755, 0o770, 0o1700, 0o2700] {
        fs::set_permissions(&f.root, fs::Permissions::from_mode(mode)).unwrap();
        error(PathObservation::for_creation(&f.db), PathError::NotPrivate);
    }
    fs::set_permissions(&f.root, fs::Permissions::from_mode(0o700)).unwrap();
    PathObservation::for_creation(&f.db).unwrap();
}

#[test]
fn database_private_mode_is_exact() {
    let f = Fixture::new();
    f.db();
    for mode in [0o644, 0o660, 0o400, 0o1600, 0o4600] {
        fs::set_permissions(&f.db, fs::Permissions::from_mode(mode)).unwrap();
        error(PathObservation::existing(&f.db), PathError::NotPrivate);
    }
    fs::set_permissions(&f.db, fs::Permissions::from_mode(0o600)).unwrap();
    PathObservation::existing(&f.db).unwrap();
}

#[test]
fn final_symlink_is_not_followed_and_target_is_unchanged() {
    let f = Fixture::new();
    let outside = f.root.join("outside");
    f.file(&outside, b"do not touch");
    symlink(&outside, &f.db).unwrap();
    error(
        PathObservation::existing(&f.db),
        PathError::LinkedOrSpecialFile,
    );
    error(
        PathObservation::for_creation(&f.db),
        PathError::LinkedOrSpecialFile,
    );
    assert_eq!(fs::read(outside).unwrap(), b"do not touch");
}

#[test]
fn every_ancestor_is_checked_without_accepting_aliases() {
    let f = Fixture::new();
    let actual = f.root.join("actual");
    DirBuilder::new().mode(0o700).create(&actual).unwrap();
    let alias = f.root.join("alias");
    symlink(&actual, &alias).unwrap();
    error(
        PathObservation::for_creation(&alias.join("auth.sqlite")),
        PathError::LinkedOrSpecialFile,
    );
    assert!(!actual.join("auth.sqlite").exists());
}

#[test]
fn hardlinked_database_and_special_file_are_rejected() {
    let f = Fixture::new();
    f.db();
    let link = f.root.join("db-alias");
    fs::hard_link(&f.db, link).unwrap();
    error(
        PathObservation::existing(&f.db),
        PathError::LinkedOrSpecialFile,
    );
    let g = Fixture::new();
    fs::create_dir(&g.db).unwrap();
    error(
        PathObservation::existing(&g.db),
        PathError::LinkedOrSpecialFile,
    );
}

#[test]
fn all_symlink_sidecars_fail_without_following_target() {
    for suffix in ["-wal", "-shm", "-journal"] {
        let f = Fixture::new();
        f.db();
        let target = f.root.join("outside");
        f.file(&target, b"preserve sidecar target");
        symlink(&target, f.sidecar(suffix)).unwrap();
        error(
            PathObservation::existing(&f.db),
            PathError::LinkedOrSpecialFile,
        );
        assert_eq!(fs::read(target).unwrap(), b"preserve sidecar target");
    }
}

#[test]
fn all_hardlinked_and_nonprivate_sidecars_fail() {
    for suffix in ["-wal", "-shm", "-journal"] {
        let f = Fixture::new();
        f.db();
        let sidecar = f.sidecar(suffix);
        f.file(&sidecar, b"journal");
        fs::hard_link(&sidecar, f.root.join("alias")).unwrap();
        error(
            PathObservation::existing(&f.db),
            PathError::LinkedOrSpecialFile,
        );
        let g = Fixture::new();
        g.db();
        let sidecar = g.sidecar(suffix);
        g.file(&sidecar, b"journal");
        fs::set_permissions(sidecar, fs::Permissions::from_mode(0o644)).unwrap();
        error(PathObservation::existing(&g.db), PathError::NotPrivate);
    }
}

#[test]
fn wal_and_shm_are_retained_and_not_imported() {
    for suffix in ["-wal", "-shm"] {
        let f = Fixture::new();
        f.db();
        let sidecar = f.sidecar(suffix);
        f.file(&sidecar, b"foreign WAL bytes");
        error(PathObservation::existing(&f.db), PathError::UnsupportedWal);
        assert_eq!(fs::read(sidecar).unwrap(), b"foreign WAL bytes");
        assert_eq!(fs::read(&f.db).unwrap(), b"synthetic private bytes");
    }
}

#[test]
fn any_journal_including_empty_requires_coordinated_recovery() {
    for bytes in [b"".as_slice(), b"foreign rollback journal"] {
        let f = Fixture::new();
        f.db();
        let sidecar = f.sidecar("-journal");
        f.file(&sidecar, bytes);
        error(
            PathObservation::existing(&f.db),
            PathError::RecoveryRequired,
        );
        assert_eq!(fs::read(sidecar).unwrap(), bytes);
        assert_eq!(fs::read(&f.db).unwrap(), b"synthetic private bytes");
    }
}

#[test]
fn metadata_owner_comparison_is_explicit_not_current_uid_proof() {
    let f = Fixture::new();
    f.db();
    let meta = fs::symlink_metadata(&f.db).unwrap();
    validate_file(&meta, meta.uid()).unwrap();
    assert_eq!(
        validate_file(&meta, meta.uid().wrapping_add(1)),
        Err(PathError::OwnerMismatch)
    );
}

#[test]
fn database_replacement_is_observed_without_reopening_old_inode() {
    let f = Fixture::new();
    f.db();
    let snapshot = PathObservation::existing(&f.db).unwrap();
    fs::rename(&f.db, f.root.join("old.sqlite")).unwrap();
    f.db();
    assert_eq!(snapshot.revalidate_identity(), Err(PathError::Changed));
    assert_eq!(snapshot.revalidate(), Err(PathError::Changed));
}

#[test]
fn directory_replacement_is_observed_even_with_same_database_bytes() {
    let f = Fixture::new();
    f.db();
    let snapshot = PathObservation::existing(&f.db).unwrap();
    let old = f.root.with_file_name(format!(
        "{}-old",
        f.root.file_name().unwrap().to_string_lossy()
    ));
    fs::rename(&f.root, old).unwrap();
    DirBuilder::new().mode(0o700).create(&f.root).unwrap();
    f.db();
    assert_eq!(snapshot.revalidate_identity(), Err(PathError::Changed));
}

#[test]
fn content_change_is_not_misclassified_as_path_replacement() {
    let f = Fixture::new();
    f.db();
    let snapshot = PathObservation::existing(&f.db).unwrap();
    fs::write(&f.db, b"different content and length").unwrap();
    snapshot.revalidate().unwrap();
}

#[test]
fn limitation_swap_back_can_escape_metadata_snapshots_even_with_nofollow() {
    let f = Fixture::new();
    f.file(&f.db, b"");
    let original = Connection::open_with_flags(&f.db, existing_sqlite_flags()).unwrap();
    original
        .execute_batch("CREATE TABLE proof(value TEXT); INSERT INTO proof VALUES('original');")
        .unwrap();
    drop(original);
    let snapshot = PathObservation::existing(&f.db).unwrap();
    let original_path = f.root.join("original.sqlite");
    fs::rename(&f.db, &original_path).unwrap();
    f.file(&f.db, b"");
    let swapped = Connection::open_with_flags(&f.db, existing_sqlite_flags()).unwrap();
    swapped
        .execute_batch("CREATE TABLE proof(value TEXT); INSERT INTO proof VALUES('swapped');")
        .unwrap();
    fs::rename(&f.db, f.root.join("swapped.sqlite")).unwrap();
    fs::rename(&original_path, &f.db).unwrap();
    // This is the deliberate limitation: snapshots see the original path again,
    // but cannot bind SQLite's actual descriptor to it. Activation must retain
    // the trusted-directory/no-replacement condition or add stronger OS custody.
    snapshot.revalidate().unwrap();
    let actual: String = swapped
        .query_row("SELECT value FROM proof", [], |r| r.get(0))
        .unwrap();
    assert_eq!(actual, "swapped");
}

#[test]
fn nofollow_sqlite_flags_reject_final_and_parent_symlinks() {
    let f = Fixture::new();
    drop(Executor::create_new(&f.db, [71; 32]).unwrap());
    let alias = f.root.join("alias.sqlite");
    symlink(&f.db, &alias).unwrap();
    assert!(Connection::open_with_flags(alias, existing_sqlite_flags()).is_err());
    let parent_alias = f.root.with_file_name(format!(
        "{}-alias",
        f.root.file_name().unwrap().to_string_lossy()
    ));
    symlink(&f.root, &parent_alias).unwrap();
    assert!(
        Connection::open_with_flags(parent_alias.join("auth.sqlite"), existing_sqlite_flags())
            .is_err()
    );
}

#[test]
fn nofollow_existing_flags_do_not_create_missing_database() {
    let f = Fixture::new();
    assert!(Connection::open_with_flags(&f.db, existing_sqlite_flags()).is_err());
    assert!(!f.db.exists());
}

#[test]
fn foreign_schema_is_a_separate_nonmutating_validation() {
    let f = Fixture::new();
    f.file(&f.db, b"");
    let foreign = Connection::open_with_flags(&f.db, existing_sqlite_flags()).unwrap();
    foreign.execute_batch("CREATE TABLE foreign_data(value TEXT); INSERT INTO foreign_data VALUES('keep'); PRAGMA application_id=1234; PRAGMA user_version=99;").unwrap();
    drop(foreign);
    let before = fs::read(&f.db).unwrap();
    // Metadata preflight does not pretend that it knows the SQL format.
    let path = PathObservation::existing(&f.db).unwrap();
    assert!(Executor::open_existing(&f.db, [71; 32]).is_err());
    path.revalidate().unwrap();
    assert_eq!(fs::read(&f.db).unwrap(), before);
    assert!(!f.sidecar("-journal").exists());
}

#[test]
fn live_connections_remain_concurrent_and_live_journal_is_explicit() {
    let f = Fixture::new();
    drop(Executor::create_new(&f.db, [71; 32]).unwrap());
    let path = PathObservation::existing(&f.db).unwrap();
    let a = Connection::open_with_flags(&f.db, existing_sqlite_flags()).unwrap();
    let b = Connection::open_with_flags(&f.db, existing_sqlite_flags()).unwrap();
    a.busy_timeout(std::time::Duration::ZERO).unwrap();
    b.busy_timeout(std::time::Duration::ZERO).unwrap();
    a.execute_batch("BEGIN IMMEDIATE; UPDATE meta SET commit_seq=x'0000000000000001';")
        .unwrap();
    assert_eq!(path.revalidate(), Err(PathError::RecoveryRequired));
    path.revalidate_identity().unwrap();
    assert_eq!(
        b.execute_batch("BEGIN IMMEDIATE")
            .unwrap_err()
            .sqlite_error_code(),
        Some(rusqlite::ErrorCode::DatabaseBusy)
    );
    a.execute_batch("ROLLBACK").unwrap();
    path.revalidate().unwrap();
    b.execute_batch("BEGIN IMMEDIATE; ROLLBACK;").unwrap();
    drop(a);
    drop(b);
    drop(Executor::open_existing(&f.db, [71; 32]).unwrap());
}
