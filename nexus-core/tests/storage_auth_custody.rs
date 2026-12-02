//! Synthetic, owned-process lease checks. No native paths or production routing.
#![cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
use nexus_core::storage::auth_custody::CustodyError;
use nexus_core::storage::auth_custody::MaintenanceLease;
use nexus_core::storage::auth_custody::RecoveryObservation;
use nexus_core::storage::auth_custody::SharedLease;
use nexus_core::storage::auth_path::PathError;
use nexus_core::storage::auth_path::existing_sqlite_flags;
use rusqlite::Connection;
use serde_json::json;
use std::fs;
use std::fs::OpenOptions;
use std::io::BufRead;
use std::io::BufReader;
use std::io::Read;
use std::io::Write;
use std::os::unix::fs::DirBuilderExt;
use std::os::unix::fs::MetadataExt;
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;
use std::path::PathBuf;
use std::process::Child;
use std::process::Command;
use std::process::Stdio;
use std::sync::Arc;
use std::sync::Barrier;
use std::sync::atomic::AtomicU64;
use std::sync::atomic::Ordering;
use std::sync::mpsc;
use std::thread;
use std::time::Duration;
use std::time::Instant;
use std::time::SystemTime;
use std::time::UNIX_EPOCH;

const PREFIX: &str = "NEXUS_CUSTODY_EVENT ";
static NEXT_FIXTURE: AtomicU64 = AtomicU64::new(0);

fn emit(mode: &str, nonce: &str, result: &str) {
    println!(
        "\n{PREFIX}{}",
        json!({"mode":mode,"nonce":nonce,"result":result})
    );
    std::io::stdout().flush().unwrap();
}
fn hold() -> ! {
    let _ = std::io::stdin().read_exact(&mut [0u8; 1]);
    panic!("held checkpoint returned from stdin; must not continue");
}

#[test]
fn custody_process_worker() {
    let Some(request) = std::env::var_os("NEXUS_CUSTODY_TEST_REQUEST") else {
        return;
    };
    let request: serde_json::Value = serde_json::from_slice(&fs::read(request).unwrap()).unwrap();
    let mode = request["mode"].as_str().unwrap();
    let nonce = request["nonce"].as_str().unwrap();
    let db = PathBuf::from(request["database"].as_str().unwrap());
    assert_eq!(db.parent().unwrap(), std::env::current_dir().unwrap());
    match mode {
        "shared" | "hold-shared" => match SharedLease::try_acquire(&db) {
            Ok(_lease) => {
                emit(mode, nonce, "acquired");
                if mode == "hold-shared" {
                    hold();
                }
            }
            Err(CustodyError::Busy) => emit(mode, nonce, "busy"),
            Err(other) => panic!("unexpected shared admission: {other:?}"),
        },
        "exclusive" | "hold-exclusive" => match MaintenanceLease::try_acquire(&db) {
            Ok(_lease) => {
                emit(mode, nonce, "acquired");
                if mode == "hold-exclusive" {
                    hold();
                }
            }
            Err(CustodyError::Busy) => emit(mode, nonce, "busy"),
            Err(other) => panic!("unexpected exclusive admission: {other:?}"),
        },
        "sql-probe" => {
            // Test-only external observer of SQLite's OS writer lock. It does
            // not join the runtime protocol or qualify journal recovery.
            let conn = Connection::open_with_flags(&db, existing_sqlite_flags()).unwrap();
            conn.busy_timeout(Duration::ZERO).unwrap();
            match conn.execute_batch("BEGIN IMMEDIATE") {
                Ok(()) => {
                    conn.execute_batch("ROLLBACK").unwrap();
                    emit(mode, nonce, "available");
                }
                Err(error) => {
                    assert_eq!(
                        error.sqlite_error_code(),
                        Some(rusqlite::ErrorCode::DatabaseBusy)
                    );
                    emit(mode, nonce, "busy");
                }
            }
        }
        "crash-writer" => {
            let _lease = SharedLease::try_acquire(&db).unwrap();
            let conn = Connection::open_with_flags(&db, existing_sqlite_flags()).unwrap();
            conn.execute_batch("PRAGMA synchronous=FULL; PRAGMA cache_size=1; PRAGMA cache_spill=ON; BEGIN IMMEDIATE; UPDATE synthetic SET value=randomblob(4096);").unwrap();
            emit(mode, nonce, "writer-ready");
            hold();
        }
        _ => panic!("unknown worker mode"),
    }
}

struct Fixture {
    root: PathBuf,
    db: PathBuf,
    nonce: String,
}
impl Fixture {
    fn new() -> Self {
        let base = Path::new("target/auth-custody-process-fixtures");
        fs::create_dir_all(base).unwrap();
        let nonce = format!(
            "{:032x}-{:016x}",
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos(),
            NEXT_FIXTURE.fetch_add(1, Ordering::Relaxed)
        );
        let root = base.join(format!("{}-{nonce}", std::process::id()));
        fs::DirBuilder::new().mode(0o700).create(&root).unwrap();
        let root = fs::canonicalize(root).unwrap();
        let db = root.join("synthetic.sqlite");
        drop(
            OpenOptions::new()
                .create_new(true)
                .write(true)
                .mode(0o600)
                .open(&db)
                .unwrap(),
        );
        let conn = Connection::open_with_flags(&db, existing_sqlite_flags()).unwrap();
        conn.execute_batch("CREATE TABLE synthetic(value BLOB); INSERT INTO synthetic VALUES(zeroblob(4096)),(zeroblob(4096)),(zeroblob(4096)),(zeroblob(4096)),(zeroblob(4096)),(zeroblob(4096));").unwrap();
        drop(conn);
        Self { root, db, nonce }
    }
    fn child(&self, mode: &str, ordinal: u32) -> OwnedChild {
        let request = self.root.join(format!("request-{mode}-{ordinal}.json"));
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&request)
            .unwrap();
        write!(
            file,
            "{}",
            json!({"mode":mode,"nonce":self.nonce,"database":self.db})
        )
        .unwrap();
        drop(file);
        let stderr = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(self.root.join(format!("stderr-{mode}-{ordinal}.log")))
            .unwrap();
        let mut child = Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "custody_process_worker",
                "--nocapture",
                "--test-threads=1",
            ])
            .env("NEXUS_CUSTODY_TEST_REQUEST", request)
            .current_dir(&self.root)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(stderr)
            .spawn()
            .unwrap();
        let stdout = child.stdout.take().unwrap();
        let mut stdout_log = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(self.root.join(format!("stdout-{mode}-{ordinal}.log")))
            .unwrap();
        let (sender, lines) = mpsc::channel();
        let reader = thread::spawn(move || {
            for line in BufReader::new(stdout).lines() {
                let line = line.unwrap();
                writeln!(stdout_log, "{line}").unwrap();
                stdout_log.flush().unwrap();
                if sender.send(line).is_err() {
                    break;
                }
            }
        });
        OwnedChild {
            child,
            lines,
            reader: Some(reader),
            mode: mode.into(),
            nonce: self.nonce.clone(),
        }
    }
    fn probe(&self, mode: &str, ordinal: u32, expected: &str) {
        let mut child = self.child(mode, ordinal);
        child.event(expected);
        child.finish();
    }
}

struct OwnedChild {
    child: Child,
    lines: mpsc::Receiver<String>,
    reader: Option<thread::JoinHandle<()>>,
    mode: String,
    nonce: String,
}
impl OwnedChild {
    fn event(&mut self, result: &str) {
        let deadline = Instant::now() + Duration::from_secs(10);
        loop {
            let line = self
                .lines
                .recv_timeout(deadline.saturating_duration_since(Instant::now()))
                .expect("exact worker event deadline");
            if let Some(value) = line.strip_prefix(PREFIX) {
                let actual: serde_json::Value = serde_json::from_str(value).unwrap();
                assert_eq!(
                    actual,
                    json!({"mode":self.mode,"nonce":self.nonce,"result":result})
                );
                return;
            }
        }
    }
    fn finish(&mut self) {
        let deadline = Instant::now() + Duration::from_secs(5);
        loop {
            if let Some(status) = self.child.try_wait().unwrap() {
                assert!(status.success());
                return;
            }
            assert!(Instant::now() < deadline, "worker completion deadline");
            thread::sleep(Duration::from_millis(10));
        }
    }
    fn kill_owned(&mut self) {
        assert!(self.child.try_wait().unwrap().is_none());
        self.child.kill().unwrap();
        let status = self.child.wait().unwrap();
        assert!(!status.success());
        assert_eq!(status.code(), None);
    }
}
impl Drop for OwnedChild {
    fn drop(&mut self) {
        if self.child.try_wait().ok().flatten().is_none() {
            let _ = self.child.kill();
            let _ = self.child.wait();
        }
        self.child.stdin.take();
        if let Some(reader) = self.reader.take() {
            let _ = reader.join();
        }
    }
}

#[test]
fn shared_processes_coexist_exclusive_waits_for_every_owner() {
    let f = Fixture::new();
    let parent = SharedLease::try_acquire(&f.db).unwrap();
    f.probe("shared", 0, "acquired");
    f.probe("exclusive", 0, "busy");
    let mut child = f.child("hold-shared", 0);
    child.event("acquired");
    drop(parent);
    f.probe("exclusive", 1, "busy");
    child.kill_owned();
    f.probe("exclusive", 2, "acquired");
}

#[test]
fn exclusive_process_excludes_others_and_kill_releases_admission() {
    let f = Fixture::new();
    let mut child = f.child("hold-exclusive", 0);
    child.event("acquired");
    f.probe("shared", 0, "busy");
    f.probe("exclusive", 0, "busy");
    child.kill_owned();
    f.probe("shared", 1, "acquired");
    f.probe("exclusive", 1, "acquired");
}

#[test]
fn concurrent_first_shared_creation_uses_one_permanent_lock_inode() {
    let f = Fixture::new();
    let ready = Arc::new(Barrier::new(3));
    let (sender, receiver) = mpsc::channel();
    let threads: Vec<_> = (0..2)
        .map(|_| {
            let path = f.db.clone();
            let ready = ready.clone();
            let sender = sender.clone();
            thread::spawn(move || {
                ready.wait();
                sender.send(SharedLease::try_acquire(&path)).unwrap();
            })
        })
        .collect();
    ready.wait();
    let first = receiver
        .recv_timeout(Duration::from_secs(10))
        .unwrap()
        .unwrap();
    let second = receiver
        .recv_timeout(Duration::from_secs(10))
        .unwrap()
        .unwrap();
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::Busy)
    ));
    let lock = f.root.join("synthetic.sqlite.auth-custody.lock");
    let inode = fs::metadata(&lock).unwrap().ino();
    for thread in threads {
        thread.join().unwrap();
    }
    first.verify_identity().unwrap();
    second.verify_identity().unwrap();
    drop(first);
    drop(second);
    drop(MaintenanceLease::try_acquire(&f.db).unwrap());
    assert_eq!(fs::metadata(lock).unwrap().ino(), inode);
}

#[test]
fn multiple_sqlite_connections_work_under_shared_leases_without_losing_os_locks() {
    let f = Fixture::new();
    let first = SharedLease::try_acquire(&f.db).unwrap();
    let second = SharedLease::try_acquire(&f.db).unwrap();
    let a = Connection::open_with_flags(&f.db, existing_sqlite_flags()).unwrap();
    let b = Connection::open_with_flags(&f.db, existing_sqlite_flags()).unwrap();
    a.busy_timeout(Duration::ZERO).unwrap();
    b.busy_timeout(Duration::ZERO).unwrap();
    a.execute_batch("BEGIN IMMEDIATE; UPDATE synthetic SET value=zeroblob(4096);")
        .unwrap();
    first.verify_identity().unwrap();
    second.verify_identity().unwrap();
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::Busy)
    ));
    f.probe("sql-probe", 0, "busy");
    assert_eq!(
        b.execute_batch("BEGIN IMMEDIATE")
            .unwrap_err()
            .sqlite_error_code(),
        Some(rusqlite::ErrorCode::DatabaseBusy)
    );
    a.execute_batch("ROLLBACK").unwrap();
    b.execute_batch("BEGIN IMMEDIATE; ROLLBACK").unwrap();
    f.probe("sql-probe", 1, "available");
    drop(a);
    drop(first);
    assert!(matches!(
        MaintenanceLease::try_acquire(&f.db),
        Err(CustodyError::Busy)
    ));
    drop(b);
    drop(second);
    drop(MaintenanceLease::try_acquire(&f.db).unwrap());
}

#[test]
fn crashed_writer_releases_lease_but_its_real_journal_is_not_recovered_or_deleted() {
    let f = Fixture::new();
    let mut child = f.child("crash-writer", 0);
    child.event("writer-ready");
    child.kill_owned();
    let journal = f.root.join("synthetic.sqlite-journal");
    let before = fs::read(&journal).unwrap();
    let db_before = fs::read(&f.db).unwrap();
    assert!(
        before.starts_with(&[0xd9, 0xd5, 0x05, 0xf9, 0x20, 0xa1, 0x63, 0xd7]),
        "spilled rollback journal must have real SQLite journal magic"
    );
    assert!(matches!(
        SharedLease::try_acquire(&f.db),
        Err(CustodyError::Path(PathError::RecoveryRequired))
    ));
    let maintenance = MaintenanceLease::try_acquire(&f.db).unwrap();
    assert_eq!(
        maintenance.observe_recovery_requirement().unwrap(),
        RecoveryObservation::RollbackJournalRetained
    );
    drop(maintenance);
    assert_eq!(fs::read(journal).unwrap(), before);
    assert_eq!(fs::read(&f.db).unwrap(), db_before);
}
