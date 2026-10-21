use nexus_core::feed::*;
use nexus_core::feed_repository::{Error as RepositoryError, FeedRepository, SNAPSHOT_NAMESPACE};
use nexus_core::outbox;
use nexus_core::storage::{self, SqliteStore};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};

static NEXT: AtomicU64 = AtomicU64::new(0);

struct Database(PathBuf);
impl Database {
    fn new() -> Self {
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let directory = std::env::temp_dir().join(format!(
            "nexus-feed-repository-{}-{stamp}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::create_dir(&directory).unwrap();
        Self(directory.join("independent.sqlite"))
    }
    fn open(&self, owner: &str) -> FeedRepository {
        FeedRepository::open(
            SqliteStore::open(&self.0).unwrap(),
            account(owner),
            actor(owner),
        )
        .unwrap()
    }
}
impl Drop for Database {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(self.0.parent().unwrap());
    }
}
fn account(value: &str) -> AccountId {
    AccountId::new(value).unwrap()
}
fn actor(value: &str) -> ActorId {
    ActorId::new(value).unwrap()
}
fn post_id() -> PostId {
    PostId::new("post-1").unwrap()
}
fn publish(state: &mut FeedState, owner: &str) -> Result<(), FeedError> {
    state.publish_post(
        post_id(),
        Author::new(actor(owner), "Nexus"),
        PostContent::text("  Сохраняем текст 👋\nбез потерь  "),
        1_000,
    )
}

#[test]
fn posts_reactions_and_bookmarks_survive_full_reopen() {
    let db = Database::new();
    let mut repository = db.open("a");
    repository
        .transaction(|state| {
            publish(state, "a")?;
            state.set_bookmark(&post_id(), true)?;
            state.set_reaction(&post_id(), Some(ReactionKind::Heart))
        })
        .unwrap();
    let before = repository.state().snapshot_json().unwrap();
    // Three domain changes are one committed storage version.
    assert_eq!(repository.persisted_version().unwrap().revision, 1);
    drop(repository);
    let reopened = db.open("a");
    assert_eq!(reopened.state().snapshot_json().unwrap(), before);
}

#[test]
fn publication_and_comment_drafts_poll_votes_and_media_references_survive_reopen() {
    let db = Database::new();
    let mut repository = db.open("a");
    let choice = PollOptionId::new("first").unwrap();
    let mut content = PostContent::text("Черновик опроса");
    content.kind = "poll".into();
    content.poll = Some(Poll::new(
        PollId::new("poll-1").unwrap(),
        "Какой вариант?",
        vec![
            PollOption::new(choice.clone(), "Первый"),
            PollOption::new(PollOptionId::new("second").unwrap(), "Второй"),
        ],
    ));
    let draft_revision = repository
        .transaction(|state| state.save_post_draft(0, Some(PostDraft::new(post_id(), content))))
        .unwrap();
    drop(repository);
    let mut repository = db.open("a");
    assert_eq!(repository.state().post_draft_revision(), draft_revision);
    repository
        .transaction(|state| {
            state.publish_draft(draft_revision, Author::new(actor("a"), "Nexus"), 1_000)?;
            state.set_poll_vote(&post_id(), Some(choice))?;
            let mut body = CommentBody::text("Комментарий с вложением");
            body.media.push(MediaRef::new(
                MediaId::new("owned-photo").unwrap(),
                account("a"),
                "photo",
            ));
            state.save_comment_draft(
                &post_id(),
                0,
                Some(CommentDraft::new(CommentId::new("comment-1")?, body)),
            )?;
            Ok(())
        })
        .unwrap();
    let before = repository.state().snapshot_json().unwrap();
    drop(repository);
    let mut reopened = db.open("a");
    assert_eq!(reopened.state().snapshot_json().unwrap(), before);
    assert!(reopened.state().post_draft_slot().draft.is_none());
    // A delayed editor callback must not resurrect the published draft, even
    // after the entire repository and database connection were recreated.
    assert!(matches!(
        reopened.transaction(|state| {
            state.save_post_draft(
                draft_revision,
                Some(PostDraft::new(post_id(), PostContent::text("stale"))),
            )
        }),
        Err(RepositoryError::Domain(FeedError::StaleDraft))
    ));
    assert_eq!(reopened.state().snapshot_json().unwrap(), before);
}

#[test]
fn failed_multi_step_mutation_changes_neither_memory_nor_disk() {
    let db = Database::new();
    let mut repository = db.open("a");
    repository.transaction(|state| publish(state, "a")).unwrap();
    let before = repository.state().snapshot_json().unwrap();
    let version = repository.persisted_version();
    let result: Result<(), RepositoryError> = repository.transaction(|state| {
        state.set_bookmark(&post_id(), true)?;
        Err(FeedError::NotFound)
    });
    assert!(matches!(
        result,
        Err(RepositoryError::Domain(FeedError::NotFound))
    ));
    assert_eq!(repository.state().snapshot_json().unwrap(), before);
    assert_eq!(repository.persisted_version(), version);
    assert!(!repository.requires_reload());
    drop(repository);
    assert_eq!(db.open("a").state().snapshot_json().unwrap(), before);
}

#[test]
fn a_closure_cannot_replace_the_current_account_or_actor() {
    let db = Database::new();
    let mut repository = db.open("a");
    repository.checkpoint().unwrap();
    let before = repository.state().snapshot_json().unwrap();
    let result = repository.transaction(|state| {
        *state = FeedState::new(account("b"), actor("b"));
        Ok(())
    });
    assert!(matches!(
        result,
        Err(RepositoryError::Domain(FeedError::AccountMismatch))
    ));
    let result = repository.transaction(|state| {
        *state = FeedState::new(account("a"), actor("b"));
        Ok(())
    });
    assert!(matches!(
        result,
        Err(RepositoryError::Domain(FeedError::ActorMismatch))
    ));
    assert_eq!(repository.state().snapshot_json().unwrap(), before);
}

#[test]
fn same_post_ids_in_two_accounts_keep_separate_snapshots() {
    let db = Database::new();
    let mut first = db.open("a");
    first.transaction(|state| publish(state, "a")).unwrap();
    let first_bytes = first.state().snapshot_json().unwrap();
    let mut second = FeedRepository::open(first.into_store(), account("b"), actor("b")).unwrap();
    assert!(second.state().post(&post_id()).is_none());
    second.transaction(|state| publish(state, "b")).unwrap();
    let second_bytes = second.state().snapshot_json().unwrap();
    let first_again = FeedRepository::open(second.into_store(), account("a"), actor("a")).unwrap();
    assert_eq!(first_again.state().snapshot_json().unwrap(), first_bytes);
    drop(first_again);
    assert_eq!(db.open("b").state().snapshot_json().unwrap(), second_bytes);
}

#[test]
fn storage_abort_does_not_publish_and_requires_explicit_reload() {
    let db = Database::new();
    let mut repository = db.open("a");
    repository.checkpoint().unwrap();
    let before = repository.state().snapshot_json().unwrap();
    // Deliberate fault injector bypasses the cooperative store lock in this
    // synthetic test. Production callers must use SqliteStore exclusively.
    let injector = rusqlite::Connection::open(&db.0).unwrap();
    injector
        .execute_batch(
            "CREATE TRIGGER fail_feed BEFORE UPDATE ON snapshots
             BEGIN SELECT RAISE(ABORT, 'injected write failure'); END;",
        )
        .unwrap();
    assert!(matches!(
        repository.transaction(|state| publish(state, "a")),
        Err(RepositoryError::Storage(_))
    ));
    assert_eq!(repository.state().snapshot_json().unwrap(), before);
    assert!(repository.requires_reload());
    assert!(matches!(
        repository.transaction(|state| publish(state, "a")),
        Err(RepositoryError::ReloadRequired)
    ));
    injector.execute_batch("DROP TRIGGER fail_feed;").unwrap();
    drop(injector);
    repository.reload().unwrap();
    repository.transaction(|state| publish(state, "a")).unwrap();
    drop(repository);
    assert!(db.open("a").state().post(&post_id()).is_some());
}

#[test]
fn malformed_snapshot_is_not_replaced_with_an_empty_feed() {
    let db = Database::new();
    let mut store = SqliteStore::open(&db.0).unwrap();
    let owner = outbox::AccountId::new("a").unwrap();
    let original = b"{this must remain recoverable";
    store
        .compare_and_swap_snapshot(&owner, SNAPSHOT_NAMESPACE, None, SNAPSHOT_VERSION, original)
        .unwrap();
    assert!(matches!(
        FeedRepository::open(store, account("a"), actor("a")),
        Err(RepositoryError::Domain(_))
    ));
    let store = SqliteStore::open(&db.0).unwrap();
    assert_eq!(
        store
            .snapshot(&owner, SNAPSHOT_NAMESPACE, SNAPSHOT_VERSION)
            .unwrap()
            .unwrap()
            .bytes,
        original
    );
}

#[test]
fn newer_snapshot_schema_is_refused_without_downgrade() {
    let db = Database::new();
    let mut store = SqliteStore::open(&db.0).unwrap();
    let owner = outbox::AccountId::new("a").unwrap();
    let original = b"future format";
    store
        .compare_and_swap_snapshot(
            &owner,
            SNAPSHOT_NAMESPACE,
            None,
            SNAPSHOT_VERSION + 1,
            original,
        )
        .unwrap();
    assert!(matches!(
        FeedRepository::open(store, account("a"), actor("a")),
        Err(RepositoryError::Storage(
            storage::Error::NewerSnapshotSchema { .. }
        ))
    ));
    let store = SqliteStore::open(&db.0).unwrap();
    assert_eq!(
        store
            .snapshot(&owner, SNAPSHOT_NAMESPACE, SNAPSHOT_VERSION + 1)
            .unwrap()
            .unwrap()
            .bytes,
        original
    );
}

#[test]
fn unknown_metadata_survives_a_domain_mutation_and_database_roundtrip() {
    let db = Database::new();
    let mut state = FeedState::new(account("a"), actor("a"));
    publish(&mut state, "a").unwrap();
    let mut json: serde_json::Value =
        serde_json::from_slice(&state.snapshot_json().unwrap()).unwrap();
    let future: serde_json::Value = serde_json::from_str(
        r#"{"large":1234567890123456789012345678901234567890,"flags":["keep"]}"#,
    )
    .unwrap();
    json["future_metadata"] = future.clone();
    let mut store = SqliteStore::open(&db.0).unwrap();
    store
        .compare_and_swap_snapshot(
            &outbox::AccountId::new("a").unwrap(),
            SNAPSHOT_NAMESPACE,
            None,
            SNAPSHOT_VERSION,
            &serde_json::to_vec(&json).unwrap(),
        )
        .unwrap();
    let mut repository = FeedRepository::open(store, account("a"), actor("a")).unwrap();
    repository
        .transaction(|state| state.set_bookmark(&post_id(), true))
        .unwrap();
    drop(repository);
    let reopened = db.open("a");
    let json: serde_json::Value =
        serde_json::from_slice(&reopened.state().snapshot_json().unwrap()).unwrap();
    assert_eq!(json["future_metadata"], future);
}

#[test]
fn no_op_does_not_create_an_extra_storage_revision() {
    let db = Database::new();
    let mut repository = db.open("a");
    repository.checkpoint().unwrap();
    let version = repository.persisted_version();
    repository.transaction(|_state| Ok(())).unwrap();
    repository.checkpoint().unwrap();
    assert_eq!(repository.persisted_version(), version);
}

#[test]
fn failed_reload_fences_writes_and_preserves_unreadable_payload() {
    let db = Database::new();
    let mut repository = db.open("a");
    repository.checkpoint().unwrap();
    let original = repository.state().snapshot_json().unwrap();
    let injector = rusqlite::Connection::open(&db.0).unwrap();
    let damaged = b"retain this damaged snapshot for recovery";
    injector
        .execute(
            "UPDATE snapshots SET payload=?1 WHERE account='a'",
            [damaged.as_slice()],
        )
        .unwrap();
    assert!(matches!(
        repository.reload(),
        Err(RepositoryError::Domain(_))
    ));
    assert!(repository.requires_reload());
    assert!(matches!(
        repository.transaction(|state| publish(state, "a")),
        Err(RepositoryError::ReloadRequired)
    ));
    assert_eq!(repository.state().snapshot_json().unwrap(), original);
    let retained: Vec<u8> = injector
        .query_row(
            "SELECT payload FROM snapshots WHERE account='a'",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(retained, damaged);
}
