//! Independent-process proof that metadata-only checks do not release a live
//! same-process writer's OS lock. Only synthetic, caller-owned fixture files.

use nexus_core::storage::auth_heads::Executor;
use nexus_core::storage::auth_path::PathObservation;
use nexus_core::storage::auth_path::existing_sqlite_flags;
use rusqlite::Connection;
use std::fs;
use std::os::unix::fs::DirBuilderExt;
use std::path::PathBuf;
use std::process::Command;
use std::time::SystemTime;
use std::time::UNIX_EPOCH;

#[test]
fn lock_probe_worker() {
    let Some(path) = std::env::var_os("NEXUS_PATH_TEST_DATABASE") else {
        return;
    };
    let expected = std::env::var("NEXUS_PATH_TEST_EXPECT").unwrap();
    assert!(expected == "busy" || expected == "available");
    let connection =
        Connection::open_with_flags(PathBuf::from(path), existing_sqlite_flags()).unwrap();
    connection.busy_timeout(std::time::Duration::ZERO).unwrap();
    let result = connection.execute_batch("BEGIN IMMEDIATE");
    if expected == "busy" {
        assert_eq!(
            result.unwrap_err().sqlite_error_code(),
            Some(rusqlite::ErrorCode::DatabaseBusy)
        );
    } else {
        result.unwrap();
        connection.execute_batch("ROLLBACK").unwrap();
    }
    println!("NEXUS_PATH_LOCK_RESULT {expected}");
}

#[test]
fn repeated_metadata_checks_preserve_another_connections_process_lock() {
    let base = PathBuf::from("target/auth-path-process-fixtures");
    fs::create_dir_all(&base).unwrap();
    let root = base.join(format!(
        "{}-{}",
        std::process::id(),
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    fs::DirBuilder::new().mode(0o700).create(&root).unwrap();
    let root = fs::canonicalize(root).unwrap();
    let db = root.join("auth.sqlite");
    drop(Executor::create_new(&db, [72; 32]).unwrap());
    let observed = PathObservation::existing(&db).unwrap();
    let owner = Connection::open_with_flags(&db, existing_sqlite_flags()).unwrap();
    owner.busy_timeout(std::time::Duration::ZERO).unwrap();
    owner
        .execute_batch("BEGIN IMMEDIATE; UPDATE meta SET commit_seq=x'0000000000000001';")
        .unwrap();
    for _ in 0..64 {
        observed.revalidate_identity().unwrap();
    }
    for expected in ["busy", "available"] {
        let output = Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "lock_probe_worker", "--nocapture"])
            .env("NEXUS_PATH_TEST_DATABASE", &db)
            .env("NEXUS_PATH_TEST_EXPECT", expected)
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "OS lock probe {expected} failed: stdout={}, stderr={}",
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
        assert!(
            String::from_utf8_lossy(&output.stdout)
                .contains(&format!("NEXUS_PATH_LOCK_RESULT {expected}")),
            "the exact child worker did not report its completed lock probe"
        );
        if expected == "busy" {
            owner.execute_batch("ROLLBACK").unwrap();
            observed.revalidate().unwrap();
        }
    }
}
