use nexus_core::outbox::{
    AccountId, ClientMessageId, ConversationId, EnqueueResult, Failure, ServerMessageId, State,
    TextContent,
};
use nexus_core::storage::{
    APPLICATION_ID, Error, MAX_SNAPSHOT_BYTES, Resolution, SCHEMA_VERSION, SnapshotVersion,
    SqliteStore,
};
use rusqlite::{Connection, params};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

static NEXT: AtomicU64 = AtomicU64::new(0);

struct Fixture {
    directory: PathBuf,
}

impl Fixture {
    fn new() -> Self {
        let directory = std::env::temp_dir().join(format!(
            "nexus-storage-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::create_dir(&directory).unwrap();
        Self { directory }
    }

    fn path(&self) -> PathBuf {
        self.directory.join("synthetic.sqlite")
    }

    fn open(&self) -> SqliteStore {
        SqliteStore::open(self.path()).unwrap()
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.directory);
    }
}

fn account(value: &str) -> AccountId {
    AccountId::new(value).unwrap()
}

fn id(value: &str) -> ClientMessageId {
    ClientMessageId::new(value).unwrap()
}

fn server(value: &str) -> ServerMessageId {
    ServerMessageId::new(value).unwrap()
}

fn enqueue(store: &mut SqliteStore, owner: &str, key: &str) -> EnqueueResult {
    store
        .enqueue(
            account(owner),
            ConversationId::new("chat").unwrap(),
            id(key),
            TextContent::new("  Привет 👋\nбез нормализации  ").unwrap(),
        )
        .unwrap()
}

fn state(store: &SqliteStore, owner: &str, key: &str) -> State {
    store.get(&account(owner), &id(key)).unwrap().unwrap().state
}

#[test]
fn restart_preserves_bytes_idempotency_and_account_isolation() {
    let fixture = Fixture::new();
    {
        let mut store = fixture.open();
        assert_eq!(enqueue(&mut store, "a", "one"), EnqueueResult::Added);
        assert_eq!(enqueue(&mut store, "b", "one"), EnqueueResult::Added);
        assert_eq!(
            enqueue(&mut store, "a", "one"),
            EnqueueResult::AlreadyPresent
        );
        assert!(matches!(
            store.enqueue(
                account("a"),
                ConversationId::new("different").unwrap(),
                id("one"),
                TextContent::new("changed").unwrap()
            ),
            Err(Error::IdempotencyConflict)
        ));
    }
    let store = fixture.open();
    assert_eq!(store.pending(&account("a"), 10).unwrap().len(), 1);
    assert_eq!(store.pending(&account("b"), 10).unwrap().len(), 1);
    assert!(store.get(&account("other"), &id("one")).unwrap().is_none());
    assert_eq!(
        store
            .get(&account("a"), &id("one"))
            .unwrap()
            .unwrap()
            .content
            .as_str(),
        "  Привет 👋\nбез нормализации  "
    );
}

#[test]
fn recovery_requires_explicit_resolution_and_rejects_previous_handle_tokens() {
    let fixture = Fixture::new();
    let stale = {
        let mut store = fixture.open();
        enqueue(&mut store, "a", "one");
        store.claim(&account("a"), &id("one")).unwrap()
    };
    let mut store = fixture.open();
    assert_eq!(state(&store, "a", "one"), State::AwaitingReconciliation);
    assert!(matches!(
        store.acknowledge(&stale, server("remote")),
        Err(Error::WrongInstance)
    ));
    assert!(matches!(
        store.retry(&account("a"), &id("one")),
        Err(Error::InvalidTransition)
    ));
    assert!(matches!(
        store.cancel(&account("a"), &id("one")),
        Err(Error::InvalidTransition)
    ));
    assert!(store.claim_next(&account("a")).unwrap().is_none());
    let resolution = store.reconciliation(&account("a"), &id("one")).unwrap();
    store
        .resolve(&resolution, Resolution::Accepted(server("remote")))
        .unwrap();
    assert_eq!(
        state(&store, "a", "one"),
        State::Accepted {
            server_id: server("remote")
        }
    );
    drop(store);
    assert_eq!(
        state(&fixture.open(), "a", "one"),
        State::Accepted {
            server_id: server("remote")
        }
    );
}

#[test]
fn authoritative_rejection_retries_same_id_but_fences_stale_callbacks() {
    let fixture = Fixture::new();
    let mut store = fixture.open();
    enqueue(&mut store, "a", "one");
    let first = store.claim(&account("a"), &id("one")).unwrap();
    store.fail(&first, Failure::OutcomeUnknown).unwrap();
    let reconciliation = store.reconciliation(&account("a"), &id("one")).unwrap();
    store
        .resolve(&reconciliation, Resolution::DefinitelyNotAccepted)
        .unwrap();
    store.retry(&account("a"), &id("one")).unwrap();
    let second = store.claim(&account("a"), &id("one")).unwrap();
    assert!(matches!(
        store.acknowledge(&first, server("old")),
        Err(Error::StaleToken)
    ));
    assert!(matches!(
        store.fail(&first, Failure::OutcomeUnknown),
        Err(Error::StaleToken)
    ));
    assert!(matches!(
        store.resolve(&reconciliation, Resolution::Accepted(server("old"))),
        Err(Error::StaleToken)
    ));
    store.acknowledge(&second, server("new")).unwrap();
    store.acknowledge(&second, server("new")).unwrap();
    assert!(matches!(
        store.acknowledge(&second, server("different")),
        Err(Error::ConflictingAcknowledgement)
    ));
    assert_eq!(
        store
            .get(&account("a"), &id("one"))
            .unwrap()
            .unwrap()
            .attempt_count,
        2
    );
}

#[test]
fn late_ack_can_resolve_ambiguity_only_in_own_live_instance() {
    let fixture = Fixture::new();
    let other_fixture = Fixture::new();
    let mut store = fixture.open();
    let mut other = other_fixture.open();
    enqueue(&mut store, "a", "one");
    enqueue(&mut other, "a", "one");
    let claim = store.claim(&account("a"), &id("one")).unwrap();
    other.claim(&account("a"), &id("one")).unwrap();
    store.fail(&claim, Failure::OutcomeUnknown).unwrap();
    assert!(matches!(
        other.acknowledge(&claim, server("x")),
        Err(Error::WrongInstance)
    ));
    store.acknowledge(&claim, server("x")).unwrap();
    assert_eq!(state(&other, "a", "one"), State::Sending);
}

#[test]
fn cancellation_is_durable_reserves_id_and_never_cancels_inflight() {
    let fixture = Fixture::new();
    let mut store = fixture.open();
    enqueue(&mut store, "a", "cancel");
    store.cancel(&account("a"), &id("cancel")).unwrap();
    store.cancel(&account("a"), &id("cancel")).unwrap();
    assert_eq!(
        enqueue(&mut store, "a", "cancel"),
        EnqueueResult::AlreadyPresent
    );
    enqueue(&mut store, "a", "send");
    let claim = store.claim(&account("a"), &id("send")).unwrap();
    assert!(matches!(
        store.cancel(&account("a"), &id("send")),
        Err(Error::InvalidTransition)
    ));
    store.fail(&claim, Failure::DefinitelyNotAccepted).unwrap();
    store.cancel(&account("a"), &id("send")).unwrap();
    drop(store);
    let mut store = fixture.open();
    assert_eq!(state(&store, "a", "cancel"), State::Cancelled);
    assert_eq!(state(&store, "a", "send"), State::Cancelled);
    assert!(store.claim_next(&account("a")).unwrap().is_none());
}

#[test]
fn failed_second_insert_rolls_back_message_and_outbox_together() {
    let fixture = Fixture::new();
    let mut store = fixture.open();
    // Deliberate test-only fault injection via raw SQLite while the cooperative
    // owner is idle. Production adapters must not bypass the owner lock.
    let injector = Connection::open(fixture.path()).unwrap();
    injector
        .execute_batch(
            "CREATE TRIGGER fail_outbox BEFORE INSERT ON outbox BEGIN
         SELECT RAISE(ABORT, 'synthetic storage failure'); END;",
        )
        .unwrap();
    assert!(matches!(
        store.enqueue(
            account("a"),
            ConversationId::new("chat").unwrap(),
            id("one"),
            TextContent::new("body").unwrap()
        ),
        Err(Error::Sqlite(_))
    ));
    let counts: (i64, i64) = injector
        .query_row(
            "SELECT (SELECT count(*) FROM messages), (SELECT count(*) FROM outbox)",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!(counts, (0, 0));
    assert!(store.get(&account("a"), &id("one")).unwrap().is_none());
    injector.execute_batch("DROP TRIGGER fail_outbox").unwrap();
    enqueue(&mut store, "a", "one");
}

#[test]
fn exclusive_second_open_does_not_recover_live_worker() {
    let fixture = Fixture::new();
    let mut store = fixture.open();
    enqueue(&mut store, "a", "one");
    let claim = store.claim(&account("a"), &id("one")).unwrap();
    let path = fixture.path();
    assert!(
        std::thread::spawn(move || matches!(SqliteStore::open(path), Err(Error::Busy)))
            .join()
            .unwrap()
    );
    assert_eq!(state(&store, "a", "one"), State::Sending);
    store.acknowledge(&claim, server("remote")).unwrap();
    drop(store);
    assert_eq!(
        state(&fixture.open(), "a", "one"),
        State::Accepted {
            server_id: server("remote")
        }
    );
}

#[test]
fn one_claim_wins_under_concurrent_access_to_single_owner() {
    let fixture = Fixture::new();
    let mut store = fixture.open();
    enqueue(&mut store, "a", "one");
    let store = std::sync::Arc::new(std::sync::Mutex::new(store));
    let workers: Vec<_> = (0..8)
        .map(|_| {
            let store = store.clone();
            std::thread::spawn(move || {
                store
                    .lock()
                    .unwrap()
                    .claim_next(&account("a"))
                    .unwrap()
                    .is_some()
            })
        })
        .collect();
    assert_eq!(
        workers
            .into_iter()
            .map(|worker| worker.join().unwrap())
            .filter(|won| *won)
            .count(),
        1
    );
}

#[test]
fn claim_next_is_account_scoped_fifo_and_pending_is_bounded() {
    let fixture = Fixture::new();
    let mut store = fixture.open();
    enqueue(&mut store, "b", "before");
    enqueue(&mut store, "a", "z-first");
    enqueue(&mut store, "a", "a-second");
    assert_eq!(
        store.pending(&account("a"), 1).unwrap()[0].client_id,
        id("z-first")
    );
    assert!(store.pending(&account("a"), 0).unwrap().is_empty());
    assert_eq!(
        store
            .claim_next(&account("a"))
            .unwrap()
            .unwrap()
            .client_id(),
        &id("z-first")
    );
    assert_eq!(
        store
            .claim_next(&account("a"))
            .unwrap()
            .unwrap()
            .client_id(),
        &id("a-second")
    );
    assert!(store.claim_next(&account("a")).unwrap().is_none());
    assert_eq!(state(&store, "b", "before"), State::Queued);
}

#[test]
fn opaque_snapshots_cas_schema_revision_accounts_and_restart() {
    let fixture = Fixture::new();
    let mut store = fixture.open();
    let first = store
        .compare_and_swap_snapshot(&account("a"), "feed", None, 1, &[0, 255, 1])
        .unwrap();
    assert_eq!(
        first,
        SnapshotVersion {
            schema: 1,
            revision: 1
        }
    );
    assert!(matches!(
        store.compare_and_swap_snapshot(&account("a"), "feed", None, 1, b"overwrite"),
        Err(Error::SnapshotConflict)
    ));
    let second = store
        .compare_and_swap_snapshot(&account("a"), "feed", Some(first), 2, b"upgraded")
        .unwrap();
    assert_eq!(
        second,
        SnapshotVersion {
            schema: 2,
            revision: 2
        }
    );
    assert!(matches!(
        store.snapshot(&account("a"), "feed", 1),
        Err(Error::NewerSnapshotSchema {
            found: 2,
            supported: 1
        })
    ));
    assert!(matches!(
        store.compare_and_swap_snapshot(&account("a"), "feed", Some(first), 2, b"stale"),
        Err(Error::SnapshotConflict)
    ));
    assert!(matches!(
        store.compare_and_swap_snapshot(&account("a"), "feed", Some(second), 1, b"down"),
        Err(Error::SnapshotSchemaDowngrade)
    ));
    store
        .compare_and_swap_snapshot(&account("b"), "feed", None, 1, b"other account")
        .unwrap();
    store
        .compare_and_swap_snapshot(&account("a"), "drafts", None, 1, b"other namespace")
        .unwrap();
    drop(store);
    let store = fixture.open();
    assert_eq!(
        store
            .snapshot(&account("a"), "feed", 2)
            .unwrap()
            .unwrap()
            .bytes,
        b"upgraded"
    );
    assert_eq!(
        store
            .snapshot(&account("b"), "feed", 1)
            .unwrap()
            .unwrap()
            .bytes,
        b"other account"
    );
    assert_eq!(
        store
            .snapshot(&account("a"), "drafts", 1)
            .unwrap()
            .unwrap()
            .bytes,
        b"other namespace"
    );
}

#[test]
fn snapshots_reject_invalid_keys_versions_and_size_without_overwrite() {
    let fixture = Fixture::new();
    let mut store = fixture.open();
    for namespace in ["", "../feed", "é"] {
        assert!(matches!(
            store.compare_and_swap_snapshot(&account("a"), namespace, None, 1, b""),
            Err(Error::InvalidIdentifier)
        ));
    }
    assert!(matches!(
        store.compare_and_swap_snapshot(&account("a"), "feed", None, 0, b""),
        Err(Error::InvalidSnapshotVersion)
    ));
    assert!(matches!(
        store.compare_and_swap_snapshot(
            &account("a"),
            "feed",
            None,
            1,
            &vec![0; MAX_SNAPSHOT_BYTES + 1]
        ),
        Err(Error::SnapshotTooLarge)
    ));
    assert!(store.snapshot(&account("a"), "feed", 1).unwrap().is_none());
}

#[test]
fn snapshot_at_shared_limit_survives_reopen_and_oversized_update_keeps_old_value() {
    let fixture = Fixture::new();
    // The original storage ceiling was 50 MiB while Feed accepted 64 MiB.
    // Exercise the exact domain/storage boundary, including the read guard.
    let payload = vec![0x5a; MAX_SNAPSHOT_BYTES];
    let mut store = fixture.open();
    let version = store
        .compare_and_swap_snapshot(&account("a"), "feed", None, 1, &payload)
        .unwrap();
    drop(store);
    let mut store = fixture.open();
    let saved = store.snapshot(&account("a"), "feed", 1).unwrap().unwrap();
    assert_eq!(saved.version, version);
    assert_eq!(saved.bytes, payload);
    drop(saved);
    assert!(matches!(
        store.compare_and_swap_snapshot(
            &account("a"),
            "feed",
            Some(version),
            1,
            &vec![0; MAX_SNAPSHOT_BYTES + 1]
        ),
        Err(Error::SnapshotTooLarge)
    ));
    drop(store);
    let saved = fixture
        .open()
        .snapshot(&account("a"), "feed", 1)
        .unwrap()
        .unwrap();
    assert_eq!(saved.version, version);
    assert_eq!(saved.bytes, payload);
}

fn bytes(path: &Path) -> Vec<u8> {
    std::fs::read(path).unwrap()
}

#[test]
fn future_foreign_and_corrupt_files_are_not_replaced_or_rewritten() {
    let future = Fixture::new();
    {
        let db = Connection::open(future.path()).unwrap();
        db.pragma_update(None, "application_id", APPLICATION_ID)
            .unwrap();
        db.pragma_update(None, "user_version", SCHEMA_VERSION + 1)
            .unwrap();
        db.execute_batch("CREATE TABLE future(value BLOB); INSERT INTO future VALUES (X'00FF');")
            .unwrap();
    }
    let before = bytes(&future.path());
    assert!(matches!(
        SqliteStore::open(future.path()),
        Err(Error::NewerSchema { .. })
    ));
    assert_eq!(bytes(&future.path()), before);
    let foreign = Fixture::new();
    {
        let db = Connection::open(foreign.path()).unwrap();
        db.execute_batch(
            "CREATE TABLE unrelated(value TEXT); INSERT INTO unrelated VALUES ('keep me');",
        )
        .unwrap();
    }
    let before = bytes(&foreign.path());
    assert!(matches!(
        SqliteStore::open(foreign.path()),
        Err(Error::ForeignDatabase)
    ));
    assert_eq!(bytes(&foreign.path()), before);
    let corrupt = Fixture::new();
    std::fs::write(corrupt.path(), b"not a sqlite file; preserve every byte").unwrap();
    let before = bytes(&corrupt.path());
    assert!(SqliteStore::open(corrupt.path()).is_err());
    assert_eq!(bytes(&corrupt.path()), before);
}

#[test]
fn logical_corruption_is_rejected_before_sending_recovery() {
    let fixture = Fixture::new();
    {
        let mut store = fixture.open();
        enqueue(&mut store, "a", "one");
        store.claim(&account("a"), &id("one")).unwrap();
    }
    {
        let db = Connection::open(fixture.path()).unwrap();
        db.execute("UPDATE messages SET content = ?1", [" \n\t"])
            .unwrap();
    }
    let before = bytes(&fixture.path());
    assert!(matches!(
        SqliteStore::open(fixture.path()),
        Err(Error::InvalidDatabase)
    ));
    assert_eq!(bytes(&fixture.path()), before);
}

#[test]
fn changed_schema_or_unpaired_message_fails_closed() {
    for ddl in [
        "ALTER TABLE messages ADD COLUMN unexpected TEXT",
        "INSERT INTO messages(account,client_id,conversation,content) VALUES ('a','orphan','chat','text')",
        "CREATE TABLE sqliteXforeign(value TEXT)",
    ] {
        let fixture = Fixture::new();
        drop(fixture.open());
        let db = Connection::open(fixture.path()).unwrap();
        db.execute_batch(ddl).unwrap();
        drop(db);
        let before = bytes(&fixture.path());
        assert!(matches!(
            SqliteStore::open(fixture.path()),
            Err(Error::InvalidDatabase)
        ));
        assert_eq!(bytes(&fixture.path()), before);
    }
}

#[test]
fn sqlite_like_prefix_is_not_mistaken_for_an_empty_database() {
    let fixture = Fixture::new();
    {
        let db = Connection::open(fixture.path()).unwrap();
        db.execute_batch("CREATE TABLE sqliteXforeign(value TEXT); INSERT INTO sqliteXforeign VALUES ('preserve');").unwrap();
    }
    let before = bytes(&fixture.path());
    assert!(matches!(
        SqliteStore::open(fixture.path()),
        Err(Error::ForeignDatabase)
    ));
    assert_eq!(bytes(&fixture.path()), before);
}

#[test]
fn exhausted_attempt_counter_does_not_change_state() {
    let fixture = Fixture::new();
    let mut store = fixture.open();
    enqueue(&mut store, "a", "one");
    let injector = Connection::open(fixture.path()).unwrap();
    injector
        .execute("UPDATE outbox SET attempt = ?1", [i64::MAX])
        .unwrap();
    assert!(matches!(
        store.claim(&account("a"), &id("one")),
        Err(Error::CounterExhausted)
    ));
    assert_eq!(state(&store, "a", "one"), State::Queued);
    let v = store
        .compare_and_swap_snapshot(&account("a"), "feed", None, 1, b"original")
        .unwrap();
    injector
        .execute(
            "UPDATE snapshots SET revision = ?1 WHERE account = ?2",
            params![i64::MAX, "a"],
        )
        .unwrap();
    assert!(matches!(
        store.compare_and_swap_snapshot(
            &account("a"),
            "feed",
            Some(SnapshotVersion {
                revision: i64::MAX as u64,
                ..v
            }),
            1,
            b"changed"
        ),
        Err(Error::CounterExhausted)
    ));
    assert_eq!(
        store
            .snapshot(&account("a"), "feed", 1)
            .unwrap()
            .unwrap()
            .bytes,
        b"original"
    );
}

#[cfg(unix)]
#[test]
fn symlink_and_hardlink_aliases_are_rejected_without_mutation() {
    let fixture = Fixture::new();
    drop(fixture.open());
    let symlink = fixture.directory.join("symlink.sqlite");
    std::os::unix::fs::symlink(fixture.path(), &symlink).unwrap();
    assert!(matches!(
        SqliteStore::open(symlink),
        Err(Error::InvalidPath)
    ));
    let hardlink = fixture.directory.join("hardlink.sqlite");
    std::fs::hard_link(fixture.path(), &hardlink).unwrap();
    assert!(matches!(
        SqliteStore::open(hardlink),
        Err(Error::InvalidPath)
    ));
}

#[test]
#[ignore = "subprocess fixture; invoked only by the parent process tests"]
fn storage_subprocess_worker() {
    let path = std::env::var_os("NEXUS_STORAGE_TEST_PATH").expect("synthetic fixture path");
    let action = std::env::var("NEXUS_STORAGE_TEST_ACTION").expect("fixture action");
    match action.as_str() {
        "abrupt-exit" => {
            let mut store = SqliteStore::open(path).unwrap();
            enqueue(&mut store, "a", "abrupt");
            store.claim(&account("a"), &id("abrupt")).unwrap();
            // Exit without Rust destructors or SQLite connection close. All
            // published operations have committed, but no ACK was received.
            std::process::exit(0);
        }
        "hot-journal" => {
            let mut store = SqliteStore::open(&path).unwrap();
            enqueue(&mut store, "a", "abrupt");
            store.claim(&account("a"), &id("abrupt")).unwrap();
            drop(store);
            // Test-only raw SQLite simulates a writer killed mid-transaction.
            let db = Connection::open(&path).unwrap();
            db.execute_batch(
                "PRAGMA cache_size = 1; PRAGMA synchronous = FULL;
                 BEGIN IMMEDIATE;
                 UPDATE messages SET content = 'uncommitted';
                 INSERT INTO snapshots(account,namespace,schema_version,revision,payload)
                 VALUES ('a','uncommitted',1,1,zeroblob(1048576));",
            )
            .unwrap();
            std::process::exit(0);
        }
        "locked" => assert!(matches!(SqliteStore::open(path), Err(Error::Busy))),
        _ => panic!("unknown synthetic action"),
    }
}

fn subprocess(path: &Path, action: &str) {
    let result = std::process::Command::new(std::env::current_exe().unwrap())
        .args(["--exact", "storage_subprocess_worker", "--ignored"])
        .env("NEXUS_STORAGE_TEST_PATH", path)
        .env("NEXUS_STORAGE_TEST_ACTION", action)
        .output()
        .unwrap();
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
}

#[test]
fn process_exit_releases_lock_and_recovers_committed_inflight_work() {
    let fixture = Fixture::new();
    subprocess(&fixture.path(), "abrupt-exit");
    let mut store = fixture.open();
    assert_eq!(state(&store, "a", "abrupt"), State::AwaitingReconciliation);
    let token = store.reconciliation(&account("a"), &id("abrupt")).unwrap();
    store
        .resolve(&token, Resolution::DefinitelyNotAccepted)
        .unwrap();
    store.retry(&account("a"), &id("abrupt")).unwrap();
    assert_eq!(
        store
            .claim_next(&account("a"))
            .unwrap()
            .unwrap()
            .client_id(),
        &id("abrupt")
    );
}

#[test]
fn another_process_cannot_invalidate_live_claim() {
    let fixture = Fixture::new();
    let mut store = fixture.open();
    enqueue(&mut store, "a", "one");
    let claim = store.claim(&account("a"), &id("one")).unwrap();
    subprocess(&fixture.path(), "locked");
    assert_eq!(state(&store, "a", "one"), State::Sending);
    store.acknowledge(&claim, server("remote")).unwrap();
}

fn sidecar(path: &Path, suffix: &str) -> PathBuf {
    let mut value = path.as_os_str().to_os_string();
    value.push(suffix);
    PathBuf::from(value)
}

#[test]
fn own_hot_journal_recovers_transaction_before_outbox_reconciliation() {
    let fixture = Fixture::new();
    subprocess(&fixture.path(), "hot-journal");
    let journal = sidecar(&fixture.path(), "-journal");
    assert!(std::fs::metadata(&journal).unwrap().len() > 0);
    let store = fixture.open();
    assert_eq!(state(&store, "a", "abrupt"), State::AwaitingReconciliation);
    assert_eq!(
        store
            .get(&account("a"), &id("abrupt"))
            .unwrap()
            .unwrap()
            .content
            .as_str(),
        "  Привет 👋\nбез нормализации  "
    );
    assert!(
        store
            .snapshot(&account("a"), "uncommitted", 1)
            .unwrap()
            .is_none()
    );
}

#[test]
fn journal_identity_gate_preserves_foreign_future_invalid_and_partial_initialization() {
    for case in ["foreign", "future", "corrupt", "initialization"] {
        let fixture = Fixture::new();
        match case {
            "future" => {
                drop(fixture.open());
                let db = Connection::open(fixture.path()).unwrap();
                db.pragma_update(None, "user_version", SCHEMA_VERSION + 1)
                    .unwrap();
            }
            "foreign" => {
                let db = Connection::open(fixture.path()).unwrap();
                db.pragma_update(None, "application_id", 12345).unwrap();
                db.execute_batch("CREATE TABLE private_data(value TEXT)")
                    .unwrap();
            }
            "corrupt" => std::fs::write(fixture.path(), [0_u8; 100]).unwrap(),
            "initialization" => std::fs::write(fixture.path(), []).unwrap(),
            _ => unreachable!(),
        }
        let journal = sidecar(&fixture.path(), "-journal");
        let mut journal_bytes = vec![0_u8; 512];
        journal_bytes[..8].copy_from_slice(&[0xd9, 0xd5, 0x05, 0xf9, 0x20, 0xa1, 0x63, 0xd7]);
        std::fs::write(&journal, &journal_bytes).unwrap();
        let before = bytes(&fixture.path());
        let result = SqliteStore::open(fixture.path());
        match case {
            "future" => assert!(matches!(result, Err(Error::NewerSchema { .. }))),
            "foreign" => assert!(matches!(result, Err(Error::ForeignDatabase))),
            "corrupt" => assert!(matches!(result, Err(Error::InvalidDatabase))),
            "initialization" => assert!(matches!(result, Err(Error::UnverifiedJournalIdentity))),
            _ => unreachable!(),
        }
        assert_eq!(bytes(&fixture.path()), before);
        assert_eq!(bytes(&journal), journal_bytes);
    }
}

#[test]
fn unexpected_wal_or_shm_is_never_opened_or_checkpointed() {
    for suffix in ["-wal", "-shm"] {
        let fixture = Fixture::new();
        drop(fixture.open());
        let path = sidecar(&fixture.path(), suffix);
        std::fs::write(&path, b"do not recover or remove").unwrap();
        let before = bytes(&fixture.path());
        assert!(matches!(
            SqliteStore::open(fixture.path()),
            Err(Error::UnsupportedJournalMode)
        ));
        assert_eq!(bytes(&fixture.path()), before);
        assert_eq!(bytes(&path), b"do not recover or remove");
    }
}
