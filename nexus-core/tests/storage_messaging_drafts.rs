use nexus_core::messaging::draft::{DraftContext, DraftScope};
use nexus_core::storage::messaging_drafts::{DraftRepository, Error};
use serde_json::{Value, json};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};

static NEXT: AtomicU64 = AtomicU64::new(0);
const ID: &str = "11111111-1111-4111-8111-111111111111";
struct Sandbox(PathBuf);
impl Sandbox {
    fn new() -> Self {
        let n = NEXT.fetch_add(1, Ordering::Relaxed);
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let root = std::env::temp_dir().join(format!(
            "nexus-draft-storage-{}-{now}-{n}",
            std::process::id()
        ));
        fs::create_dir(&root).unwrap();
        Self(root)
    }
    fn path(&self) -> PathBuf {
        self.0.join("drafts.sqlite")
    }
    fn open(&self) -> DraftRepository {
        DraftRepository::open(self.path(), context()).unwrap()
    }
}
impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}
fn context() -> DraftContext {
    DraftContext {
        account_id: "аккаунт-🟦".into(),
        actor_id: "владелец".into(),
    }
}
fn scope(thread: Option<&str>) -> DraftScope {
    DraftScope {
        account_id: context().account_id,
        actor_id: context().actor_id,
        chat_id: "чат/точный:123".into(),
        thread_id: thread.map(str::to_owned),
    }
}
fn document() -> Value {
    json!({"id":ID,"text":"A😀é","entities":[{"type":"bold","offset":1,"length":2,"future":true}],"selection":{"offset":3,"length":0},
        "composeInputState":{"content":{"version":7,"blocks":[{"kind":"table","rows":[{"cells":[{"text":"untouched"}]}]}]},"selection":{"start":{"path":[{"blockIndex":0,"slot":0}],"offset":0},"end":{"path":[{"blockIndex":0,"slot":1}],"offset":1}}},
        "replyMessageSubject":{"messageID":{"peer":"90000001","namespace":0,"id":27},"quote":{"text":"quoted","offset":3}},
        "forwardMessageIds":[{"id":"001"},{"id":"002"}],"forwardOptionsState":{"hideNames":true,"hideCaptions":false,"unhideNamesOnCaptionChange":true},
        "editMessage":{"id":"source","input":{"text":"caption"}},"mediaDraftState":{"kind":"audio","resourceID":"owned-audio","resumeData":"opaque","waveform":[0.1,0.7]},
        "historyScrollState":{"id":"90000000000000001","offset":17.25},"inputLanguage":"ru-RU","silentPosting":true,"sendMessageEffect":9223372036854775807i64,"future":{"nested":[null,false,{"v":"keep"}]}})
}
fn save(revision: u64, operation: &str, doc: Value) -> Value {
    json!({"op":"save","operationID":operation,"expectedRevision":revision,"atMilliseconds":123456789.125,"document":doc})
}
fn read(repo: &mut DraftRepository, scope: &DraftScope) -> Value {
    repo.execute(scope, json!({"op":"read"})).unwrap()
}

#[test]
fn complete_rich_document_survives_restart_and_exact_request_retry() {
    let s = Sandbox::new();
    let key = scope(Some("тема/1"));
    let command = save(0, "save-rich", document());
    let response = {
        let mut repo = s.open();
        repo.execute(&key, command.clone()).unwrap()
    };
    let mut repo = s.open();
    assert_eq!(read(&mut repo, &key)["draft"], document());
    assert_eq!(repo.execute(&key, command).unwrap(), response);
    let snapshot = repo.snapshot(&key).unwrap();
    assert!(!snapshot.is_empty());
}

#[test]
fn thread_rows_are_independent_and_owner_cannot_be_changed() {
    let s = Sandbox::new();
    let mut repo = s.open();
    repo.execute(&scope(None), save(0, "same-operation", document()))
        .unwrap();
    let mut second = document();
    second["text"] = json!("Second");
    second.as_object_mut().unwrap().remove("entities");
    second.as_object_mut().unwrap().remove("selection");
    repo.execute(
        &scope(Some("thread")),
        save(0, "same-operation", second.clone()),
    )
    .unwrap();
    assert_eq!(read(&mut repo, &scope(None))["draft"], document());
    assert_eq!(read(&mut repo, &scope(Some("thread")))["draft"], second);
    let mut foreign = scope(None);
    foreign.account_id = "other".into();
    assert!(repo.snapshot(&foreign).is_err());
    assert!(!repo.requires_reload());
    drop(repo);
    let bytes = fs::read(s.path()).unwrap();
    let mut owner = context();
    owner.actor_id = "other".into();
    assert!(matches!(
        DraftRepository::open(s.path(), owner),
        Err(Error::WrongOwner)
    ));
    assert_eq!(bytes, fs::read(s.path()).unwrap());
}

#[test]
fn consume_is_durable_and_late_autosave_cannot_restore_it() {
    let s = Sandbox::new();
    let key = scope(None);
    let consume = json!({"op":"consume","operationID":"consume-1","expectedRevision":1,"atMilliseconds":4,"draftID":ID});
    {
        let mut repo = s.open();
        repo.execute(&key, save(0, "save-1", document())).unwrap();
        repo.execute(&key, consume.clone()).unwrap();
    }
    let mut repo = s.open();
    assert!(read(&mut repo, &key)["draft"].is_null());
    let before = repo.snapshot(&key).unwrap();
    assert!(
        repo.execute(&key, save(1, "late-save", document()))
            .is_err()
    );
    assert!(
        repo.execute(&key, save(2, "late-save-with-current-revision", document()))
            .is_err()
    );
    assert_eq!(before, repo.snapshot(&key).unwrap());
    let replay = repo.execute(&key, consume).unwrap();
    assert_eq!(replay["consumed"], document());
}

#[test]
fn failed_sql_commit_is_atomic_and_requires_explicit_reload() {
    let s = Sandbox::new();
    let key = scope(None);
    let mut repo = s.open();
    repo.execute(&key, save(0, "initial", document())).unwrap();
    let before = repo.snapshot(&key).unwrap();
    let external = rusqlite::Connection::open(s.path()).unwrap();
    external.execute_batch("CREATE TRIGGER fail_write BEFORE UPDATE ON draft_slots BEGIN SELECT RAISE(ABORT, 'synthetic-disk-failure'); END;").unwrap();
    let mut updated = document();
    updated["silentPosting"] = json!(false);
    assert!(matches!(
        repo.execute(&key, save(1, "fails", updated.clone())),
        Err(Error::Sqlite(_))
    ));
    assert!(repo.requires_reload());
    assert!(matches!(repo.snapshot(&key), Err(Error::ReloadRequired)));
    assert!(repo.reload().is_err());
    external.execute_batch("DROP TRIGGER fail_write;").unwrap();
    repo.reload().unwrap();
    assert_eq!(before, repo.snapshot(&key).unwrap());
    assert_eq!(
        repo.execute(&key, save(1, "fails", updated.clone()))
            .unwrap()["draft"],
        updated
    );
}

#[test]
fn existing_foreign_database_is_not_modified() {
    let s = Sandbox::new();
    {
        let db = rusqlite::Connection::open(s.path()).unwrap();
        db.execute_batch("CREATE TABLE personal_records(content TEXT); INSERT INTO personal_records VALUES ('preserve');").unwrap();
    }
    let before = fs::read(s.path()).unwrap();
    assert!(DraftRepository::open(s.path(), context()).is_err());
    assert_eq!(before, fs::read(s.path()).unwrap());
}

#[test]
fn prototype_outbox_database_is_rejected_without_recovering_pending_send() {
    use nexus_core::outbox::{AccountId, ClientMessageId, ConversationId, TextContent};
    use nexus_core::storage::SqliteStore;
    let s = Sandbox::new();
    {
        let mut store = SqliteStore::open(s.path()).unwrap();
        let owner = AccountId::new("source-account").unwrap();
        let id = ClientMessageId::new("pending-client-id").unwrap();
        store
            .enqueue(
                owner.clone(),
                ConversationId::new("chat").unwrap(),
                id.clone(),
                TextContent::new("unsent original").unwrap(),
            )
            .unwrap();
        store.claim(&owner, &id).unwrap();
    }
    let before = fs::read(s.path()).unwrap();
    assert!(matches!(
        DraftRepository::open(s.path(), context()),
        Err(Error::Storage(nexus_core::storage::Error::ForeignDatabase))
    ));
    assert_eq!(before, fs::read(s.path()).unwrap());
    let db = rusqlite::Connection::open(s.path()).unwrap();
    let state: i64 = db
        .query_row("SELECT state FROM outbox", [], |row| row.get(0))
        .unwrap();
    assert_eq!(
        state, 1,
        "draft opener must not recover another subsystem's send"
    );
}

#[test]
fn opaque_media_references_do_not_read_modify_or_delete_source_files() {
    let s = Sandbox::new();
    let resource = s.0.join("private-source.bin");
    fs::write(&resource, b"preserved original media bytes").unwrap();
    let mut draft = document();
    draft["futureFileMetadata"] =
        json!({"path": resource.to_string_lossy(), "missingPath":"/not/a/real/file"});
    let key = scope(None);
    let mut repo = s.open();
    repo.execute(&key, save(0, "save-with-media-reference", draft))
        .unwrap();
    repo.execute(&key, json!({"op":"clear","operationID":"clear-reference","expectedRevision":1,"atMilliseconds":5,"draftID":ID})).unwrap();
    assert_eq!(
        fs::read(resource).unwrap(),
        b"preserved original media bytes"
    );
}

#[test]
fn only_one_live_owner_and_no_reads_allocate_empty_slots() {
    let s = Sandbox::new();
    let mut repo = s.open();
    assert!(matches!(
        DraftRepository::open(s.path(), context()),
        Err(Error::Storage(nexus_core::storage::Error::Busy))
    ));
    assert!(read(&mut repo, &scope(None))["draft"].is_null());
    drop(repo);
    let db = rusqlite::Connection::open(s.path()).unwrap();
    let count: i64 = db
        .query_row("SELECT count(*) FROM draft_slots", [], |r| r.get(0))
        .unwrap();
    assert_eq!(count, 0);
}

#[cfg(unix)]
#[test]
fn symlinks_hardlinks_and_replaced_live_database_are_rejected() {
    use std::os::unix::fs::symlink;
    let s = Sandbox::new();
    let mut repo = s.open();
    repo.execute(&scope(None), save(0, "s", document()))
        .unwrap();
    drop(repo);
    let bytes = fs::read(s.path()).unwrap();
    let alias = s.0.join("alias.sqlite");
    symlink(s.path(), &alias).unwrap();
    assert!(DraftRepository::open(&alias, context()).is_err());
    fs::remove_file(&alias).unwrap();
    fs::hard_link(s.path(), &alias).unwrap();
    assert!(DraftRepository::open(&alias, context()).is_err());
    fs::remove_file(&alias).unwrap();
    assert_eq!(bytes, fs::read(s.path()).unwrap());
    let mut repo = s.open();
    let moved = s.0.join("moved.sqlite");
    fs::rename(s.path(), &moved).unwrap();
    fs::copy(&moved, s.path()).unwrap();
    assert!(
        repo.execute(&scope(None), save(1, "after-replacement", document()))
            .is_err()
    );
    assert!(repo.requires_reload());
    assert_eq!(bytes, fs::read(s.path()).unwrap());
    assert_eq!(bytes, fs::read(&moved).unwrap());
}

#[test]
fn tampered_scope_or_snapshot_revision_cannot_be_read() {
    let s = Sandbox::new();
    {
        let mut repo = s.open();
        repo.execute(&scope(None), save(0, "s", document()))
            .unwrap();
    }
    let db = rusqlite::Connection::open(s.path()).unwrap();
    db.execute("UPDATE draft_slots SET revision=revision+1", [])
        .unwrap();
    drop(db);
    let repo = s.open();
    assert!(matches!(
        repo.snapshot(&scope(None)),
        Err(Error::InvalidDatabase)
    ));
}

#[test]
fn changed_or_oversized_payload_is_rejected_before_a_new_write() {
    let s = Sandbox::new();
    let key = scope(None);
    let mut repo = s.open();
    repo.execute(&key, save(0, "original", document())).unwrap();
    let original = repo.snapshot(&key).unwrap();
    let external = rusqlite::Connection::open(s.path()).unwrap();

    // The repository is already open, so this exercises the per-read bound,
    // not only the schema validation performed when the file is opened.
    external
        .execute(
            "UPDATE draft_slots SET payload=zeroblob(?1)",
            [nexus_core::limits::MAX_SNAPSHOT_BYTES as i64 + 1],
        )
        .unwrap();
    assert!(matches!(repo.snapshot(&key), Err(Error::InvalidDatabase)));
    assert!(matches!(
        repo.execute(&key, save(1, "must-not-replace", document())),
        Err(Error::InvalidDatabase)
    ));
    assert!(repo.requires_reload());
    let stored_length: i64 = external
        .query_row("SELECT length(payload) FROM draft_slots", [], |row| {
            row.get(0)
        })
        .unwrap();
    assert_eq!(
        stored_length,
        nexus_core::limits::MAX_SNAPSHOT_BYTES as i64 + 1
    );

    external
        .execute("UPDATE draft_slots SET payload=?1", [&original])
        .unwrap();
    repo.reload().unwrap();
    external
        .execute(
            "UPDATE draft_slots SET payload=?1",
            [b"not-json".as_slice()],
        )
        .unwrap();
    assert!(matches!(
        repo.execute(&key, save(1, "must-not-repair", document())),
        Err(Error::InvalidDatabase)
    ));
    assert!(repo.requires_reload());
    let untouched: Vec<u8> = external
        .query_row("SELECT payload FROM draft_slots", [], |row| row.get(0))
        .unwrap();
    assert_eq!(untouched, b"not-json");

    external
        .execute("UPDATE draft_slots SET payload=?1", [&original])
        .unwrap();
    repo.reload().unwrap();
    assert_eq!(repo.snapshot(&key).unwrap(), original);
}
