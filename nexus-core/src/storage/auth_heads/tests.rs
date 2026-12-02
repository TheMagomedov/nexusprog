use super::*;
use crate::server::adoption::lifecycle::{Lifecycle, Outcome};
use crate::server::adoption::tests::{ACCOUNT, candidate};

mod account_selection_ui;

#[test]
fn object_descriptor_golden_vector() {
    let (flow, ticket, _) = candidate();
    let scope = Scope::for_candidate(&flow, ticket, [5; 16]).unwrap();
    let payload = br#"{"kind":"synthetic"}"#;
    let reference = object_ref([3; 32], [4; 16], &scope, &"5".repeat(64), payload);
    assert_eq!(reference.service(), "chat.nexus.auth-objects.v1");
    assert_eq!(
        reference.selector(),
        "authobj-v1:02c9ef1ce3232a2016b62b62ebd9d2234474c4ebedd3892f8f2f76810a5cbe48"
    );
    assert_eq!(
        reference.payload_hash(),
        "ea2b4eb4b3d19ee38a822bef3ec7d8a9c45781e794d78d281155ee1896bf4e05"
    );
    assert_eq!(reference.payload_length(), 20);
    assert_eq!(
        head_key(&scope),
        "b0f79b8894b66f91572594c505584f2c663ae86e5911ca18491f282858cd361d"
    );
    verify_object(&reference, payload).unwrap();
}

struct Fixture {
    directory: std::path::PathBuf,
    executor: Executor,
    scope: Scope,
    objects: BTreeMap<String, Vec<u8>>,
    counter: u128,
}
impl Fixture {
    fn new(name: &str) -> (Self, Lifecycle, Outcome) {
        let (flow, ticket, initial) = candidate();
        Self::with_candidate(name, flow, ticket, initial)
    }
    fn with_candidate(
        name: &str,
        flow: crate::server::durable_flow::DurableAuthFlow,
        ticket: crate::server::auth::RequestTicket,
        initial: Observation,
    ) -> (Self, Lifecycle, Outcome) {
        let directory = Path::new("target")
            .join("auth-heads-fixtures")
            .join(format!(
                "{name}-{}-{}",
                next_fixture_id(),
                std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .unwrap()
                    .as_nanos()
            ));
        std::fs::create_dir_all(directory.parent().unwrap()).unwrap();
        std::fs::create_dir(&directory).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&directory, std::fs::Permissions::from_mode(0o700)).unwrap();
        }
        let scope = Scope::for_candidate(&flow, ticket, [5; 16]).unwrap();
        let mut executor = Executor::create_new(&directory.join("auth.sqlite"), [3; 32]).unwrap();
        executor.register_scope(&scope).unwrap();
        let mut this = Self {
            directory,
            executor,
            scope,
            objects: BTreeMap::new(),
            counter: 100,
        };
        this.seed_fixture(&initial);
        let snapshot = this.snapshot();
        let (owner, effect) =
            Lifecycle::begin_from_executor(flow, ticket, [5; 16], &snapshot, true).unwrap();
        (this, owner, effect)
    }
    /// Test-only import of the already verified source fixture. Not an actual
    /// v1 migration or permission to import unknown credentials in production.
    fn seed_fixture(&mut self, initial: &Observation) {
        let values = [
            initial.journal.as_ref(),
            initial.account.as_ref(),
            initial.pending.as_ref(),
            Some(&initial.catalog),
        ];
        let tx = self
            .executor
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)
            .unwrap();
        for (index, scope) in four_scopes(&self.scope).iter().enumerate() {
            if let Some(bytes) = values[index] {
                let revision =
                    serde_json::from_slice::<serde_json::Value>(bytes).unwrap()["revision"]
                        .as_u64()
                        .unwrap();
                let reference = object_ref(
                    [3; 32],
                    [index as u8 + 1; 16],
                    scope,
                    &digest(b"explicit synthetic baseline"),
                    bytes,
                );
                self.objects
                    .insert(reference.selector.clone(), bytes.clone());
                let head = make_head([3; 32], scope, revision, Some(reference)).unwrap();
                tx.execute(
                    "UPDATE heads SET revision=?1,object_ref=?2,identity=?3 WHERE scope_key=?4",
                    params![
                        revision.to_be_bytes().as_slice(),
                        encode_refs(head.object.as_ref().unwrap()).unwrap(),
                        head.identity,
                        head.key
                    ],
                )
                .unwrap();
            }
        }
        tx.commit().unwrap();
    }
    fn snapshot(&mut self) -> SnapshotToken {
        let reads = self.executor.observe(&self.scope).unwrap();
        let objects = reads
            .objects()
            .into_iter()
            .map(|r| {
                (
                    r.selector.clone(),
                    self.objects
                        .get(&r.selector)
                        .expect("owned fixture object")
                        .clone(),
                )
            })
            .collect();
        self.executor.materialize(reads, &objects).unwrap()
    }
    fn nonce(&mut self) -> [u8; 16] {
        self.counter += 1;
        self.counter.to_be_bytes()
    }
    fn prepare(&mut self, effect: Outcome) -> ObjectPut {
        let Outcome::Persist(write) = effect else {
            panic!("expected persistence")
        };
        let snapshot = self.snapshot();
        let op = self.nonce();
        self.executor.prepare(&write, &snapshot, op).unwrap()
    }
    fn append(&mut self, put: &ObjectPut) -> Result<(), StoreError> {
        if let Some(old) = self.objects.get(put.reference.selector()) {
            if old != put.bytes_for_immutable_store() {
                return Err(StoreError::Conflict);
            }
            return Ok(());
        }
        self.objects.insert(
            put.reference.selector().into(),
            put.bytes_for_immutable_store().to_vec(),
        );
        Ok(())
    }
    fn publish(&mut self, put: &ObjectPut) -> Publication {
        let bytes = self.objects.get(put.reference.selector()).unwrap();
        self.executor
            .publish_put(put, put.reference.selector(), bytes)
            .unwrap()
    }
    fn step(&mut self, owner: &mut Lifecycle, effect: Outcome) -> Outcome {
        let put = self.prepare(effect);
        self.append(&put).unwrap();
        let Publication::Committed(receipt) = self.publish(&put) else {
            panic!("fresh commit")
        };
        let snapshot = self.snapshot();
        owner.acknowledge_committed(&receipt, &snapshot).unwrap()
    }
    fn finish(&mut self, owner: &mut Lifecycle, mut effect: Outcome) -> Outcome {
        for _ in 0..30 {
            if matches!(effect, Outcome::Persist(_)) {
                effect = self.step(owner, effect);
            } else {
                return effect;
            }
        }
        panic!("unbounded loop")
    }
    fn at(name: &str, boundary: usize) -> (Self, Lifecycle, Outcome) {
        let (mut fixture, mut owner, mut effect) = Self::new(name);
        for _ in 0..boundary {
            effect = fixture.step(&mut owner, effect);
        }
        (fixture, owner, effect)
    }
    fn operation_counts(&self) -> (i64, i64) {
        self.executor
            .connection
            .query_row(
                "SELECT count(*),coalesce(sum(state),0) FROM operations",
                [],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap()
    }
}
fn expect_error<T>(result: Result<T, StoreError>, expected: StoreError) {
    match result {
        Err(error) => assert_eq!(error, expected),
        Ok(_) => panic!("unexpected success"),
    }
}

#[test]
fn current_catalog_follows_adoption_and_rejects_a_superseded_head() {
    let (mut f, mut lifecycle, mut outcome) = Fixture::new("current-catalog");
    let (initial, prior_ref) = f.executor.current_catalog_reference().unwrap();
    let old = f.objects[prior_ref.selector()].clone();
    let mut saw_reservation = false;
    while matches!(outcome, Outcome::Persist(_)) {
        outcome = f.step(&mut lifecycle, outcome);
        let (head, current) = f.executor.current_catalog_reference().unwrap();
        let actual = &f.objects[current.selector()];
        let catalog = f
            .executor
            .current_catalog_readback(&head, current.selector(), actual)
            .unwrap();
        saw_reservation |= catalog.has_reservation();
    }
    assert!(saw_reservation);
    assert!(matches!(outcome, Outcome::CompletedNonactivating));
    expect_error(
        f.executor
            .current_catalog_readback(&initial, prior_ref.selector(), &old),
        StoreError::Stale,
    );
    let mut reopened = Executor::open_existing(&f.directory.join("auth.sqlite"), [3; 32]).unwrap();
    let (head, reference) = reopened.current_catalog_reference().unwrap();
    let bytes = &f.objects[reference.selector()];
    expect_error(
        reopened.current_catalog_readback(&head, prior_ref.selector(), bytes),
        StoreError::WrongStore,
    );
    expect_error(
        reopened.current_catalog_readback(&head, reference.selector(), &old),
        StoreError::Corrupt,
    );
    let catalog = reopened
        .current_catalog_readback(&head, reference.selector(), bytes)
        .unwrap();
    assert!(!catalog.has_reservation());
    let ids: std::collections::BTreeSet<_> = catalog
        .entries
        .iter()
        .map(|v| v.account_id.as_str())
        .collect();
    assert_eq!(
        ids,
        [ACCOUNT, crate::server::adoption::tests::OLD_ACCOUNT].into()
    );
    assert_eq!(catalog.active_account.as_deref(), Some(ACCOUNT));
}

#[test]
fn real_sqlite_commits_full_lifecycle_and_contains_no_credential_payload() {
    let (mut f, mut owner, effect) = Fixture::new("normal");
    assert!(matches!(
        f.finish(&mut owner, effect),
        Outcome::CompletedNonactivating
    ));
    assert_eq!(f.operation_counts(), (11, 11));
    let snapshot = f.snapshot();
    let witness = f
        .executor
        .activation_witness(&mut owner, &snapshot)
        .unwrap();
    assert_eq!(witness.account_id().as_str(), ACCOUNT);
    let db = std::fs::read(f.directory.join("auth.sqlite")).unwrap();
    for secret in [
        b"synthetic-access".as_slice(),
        b"synthetic-refresh",
        b"fixture@example.invalid",
        b"Private Fixture",
        b"115,121,110,116,104,101,116,105,99",
    ] {
        assert!(!db.windows(secret.len()).any(|v| v == secret));
    }
    let mut reopened = Executor::open_existing(&f.directory.join("auth.sqlite"), [3; 32]).unwrap();
    let refs = reopened.observe(&f.scope).unwrap();
    let objects = refs
        .objects()
        .into_iter()
        .map(|r| (r.selector.clone(), f.objects[&r.selector].clone()))
        .collect();
    let observed = reopened.materialize(refs, &objects).unwrap();
    let (mut restored, outcome) = Lifecycle::restore_from_executor(&observed, [8; 32], 8).unwrap();
    assert!(matches!(outcome, Outcome::CompletedNonactivating));
    expect_error(
        reopened.activation_witness(&mut restored, &observed),
        StoreError::Stale,
    );
}

#[test]
fn cancelled_head_wins_then_late_immutable_account_object_cannot_resurrect_account() {
    let (mut f, owner, effect) = Fixture::at("cancel-wins", 3);
    let old = f.prepare(effect);
    assert_eq!(f.operation_counts(), (4, 3));
    let snapshot = f.snapshot();
    let (mut cancel, effect) = owner
        .begin_cancel_from_executor(&snapshot, [40; 16], 8, 100)
        .unwrap();
    let intent = f.prepare(effect);
    f.append(&intent).unwrap();
    let Publication::Committed(receipt) = f.publish(&intent) else {
        panic!()
    };
    // Simulate late SecItemAdd completion in a different owner/connection. The
    // immutable object exists, but the old registered SQL guards are stale.
    f.append(&old).unwrap();
    let mut other = Executor::open_existing(&f.directory.join("auth.sqlite"), [3; 32]).unwrap();
    expect_error(
        other.publish(
            old.operation_id(),
            old.reference.selector(),
            &f.objects[old.reference.selector()],
        ),
        StoreError::Stale,
    );
    let snapshot = f.snapshot();
    assert!(snapshot.observation.account.is_none());
    let effect = cancel.acknowledge_committed(&receipt, &snapshot).unwrap();
    assert!(matches!(f.finish(&mut cancel, effect), Outcome::Cancelled));
    assert!(f.snapshot().observation.account.is_none());
    assert!(f.objects.contains_key(old.reference.selector()));
    let ref_count: i64 = f
        .executor
        .connection
        .query_row(
            "SELECT count(*) FROM heads WHERE object_ref=?1",
            params![encode_refs(old.reference()).unwrap()],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(ref_count, 0);
}

#[test]
fn old_account_head_wins_first_and_cancel_rebases_to_exact_revocation() {
    let (mut f, owner, effect) = Fixture::at("account-wins", 3);
    let old = f.prepare(effect);
    let before = f.snapshot();
    let (cancel, effect) = owner
        .begin_cancel_from_executor(&before, [40; 16], 8, 100)
        .unwrap();
    let losing = f.prepare(effect);
    f.append(&old).unwrap();
    assert!(matches!(f.publish(&old), Publication::Committed(_)));
    f.append(&losing).unwrap();
    expect_error(
        f.executor.publish(
            losing.operation_id(),
            losing.reference.selector(),
            &f.objects[losing.reference.selector()],
        ),
        StoreError::Stale,
    );
    let current = f.snapshot();
    assert!(current.observation.account.is_some());
    let (mut cancel, effect) = cancel
        .reconcile_cancel_start_from_executor(&current)
        .unwrap();
    assert!(matches!(f.finish(&mut cancel, effect), Outcome::Cancelled));
    let snapshot = f.snapshot();
    let value: serde_json::Value =
        serde_json::from_slice(snapshot.observation.account.as_deref().unwrap()).unwrap();
    assert_eq!(value["state"], "revoked");
    assert_eq!(value["revision"], 2);
    assert!(value["access_token"].is_null());
}

#[test]
fn duplicate_add_and_wrong_actual_bytes_do_not_publish_a_head() {
    let (mut f, _, effect) = Fixture::new("object-duplicate");
    let put = f.prepare(effect);
    f.append(&put).unwrap();
    f.append(&put).unwrap();
    let mut foreign = put.clone();
    foreign.bytes = b"foreign synthetic bytes".to_vec();
    expect_error(f.append(&foreign), StoreError::Conflict);
    let before = f.snapshot();
    expect_error(
        f.executor.publish(
            put.operation_id(),
            put.reference.selector(),
            b"foreign synthetic bytes",
        ),
        StoreError::Corrupt,
    );
    assert_eq!(f.snapshot().heads, before.heads);
    assert_eq!(f.operation_counts(), (1, 0));
    assert!(matches!(f.publish(&put), Publication::Committed(_)));
}

#[test]
fn exact_receipt_recovers_lost_commit_response_and_becomes_historical_after_next_head() {
    let (mut f, mut owner, effect) = Fixture::new("lost-receipt");
    let put = f.prepare(effect);
    f.append(&put).unwrap();
    let _lost = f.publish(&put);
    f.executor = Executor::open_existing(&f.directory.join("auth.sqlite"), [3; 32]).unwrap();
    let Publication::Committed(recovered) = f.publish(&put) else {
        panic!()
    };
    let snapshot = f.snapshot();
    let effect = owner.acknowledge_committed(&recovered, &snapshot).unwrap();
    assert_eq!(recovered.commit_sequence(), 1);
    let _next = f.step(&mut owner, effect);
    assert!(matches!(f.publish(&put), Publication::HistoricalCommit));
    assert!(
        owner
            .acknowledge_committed(&recovered, &f.snapshot())
            .is_err()
    );
}

#[test]
fn stale_object_reads_and_snapshot_tokens_cannot_prepare_new_mutations() {
    let (mut f, mut owner, effect) = Fixture::new("stale-snapshot");
    let reads = f.executor.observe(&f.scope).unwrap();
    let old_snapshot = f.snapshot();
    let object_bytes = reads
        .objects()
        .into_iter()
        .map(|r| (r.selector.clone(), f.objects[&r.selector].clone()))
        .collect();
    let effect = f.step(&mut owner, effect);
    expect_error(
        f.executor.materialize(reads, &object_bytes),
        StoreError::Stale,
    );
    let Outcome::Persist(next) = effect else {
        panic!()
    };
    let op = f.nonce();
    expect_error(
        f.executor.prepare(&next, &old_snapshot, op),
        StoreError::Stale,
    );
}

#[test]
fn missing_corrupt_or_unavailable_objects_never_become_empty_heads() {
    let (mut f, _, _) = Fixture::new("object-missing");
    let reads = f.executor.observe(&f.scope).unwrap();
    let before = reads.heads.clone();
    let mut map = BTreeMap::new();
    for r in reads.objects() {
        map.insert(r.selector, Vec::new());
    }
    expect_error(f.executor.materialize(reads, &map), StoreError::Corrupt);
    assert_eq!(f.executor.observe(&f.scope).unwrap().heads, before);
    let reads = f.executor.observe(&f.scope).unwrap();
    expect_error(
        f.executor.materialize(reads, &BTreeMap::new()),
        StoreError::InvalidInput,
    );
    assert_eq!(f.executor.observe(&f.scope).unwrap().heads, before);
}

#[test]
fn sqlite_busy_keeps_prepared_operations_and_all_heads_unchanged() {
    let (mut f, _, effect) = Fixture::new("busy");
    let put = f.prepare(effect);
    f.append(&put).unwrap();
    let before = f.snapshot();
    let other = Executor::open_existing(&f.directory.join("auth.sqlite"), [3; 32]).unwrap();
    other.connection.execute_batch("BEGIN IMMEDIATE").unwrap();
    expect_error(
        f.executor.publish(
            put.operation_id(),
            put.reference.selector(),
            &f.objects[put.reference.selector()],
        ),
        StoreError::Busy,
    );
    other.connection.execute_batch("ROLLBACK").unwrap();
    assert_eq!(f.snapshot().heads, before.heads);
    assert_eq!(f.operation_counts(), (1, 0));
    assert!(matches!(f.publish(&put), Publication::Committed(_)));
}

#[test]
fn open_reader_blocks_publication_before_any_commit_attempt() {
    let (mut f, _, effect) = Fixture::new("reader-during-publish");
    let put = f.prepare(effect);
    f.append(&put).unwrap();
    let before = f.snapshot();
    let mut reader = Executor::open_existing(&f.directory.join("auth.sqlite"), [3; 32]).unwrap();
    let read = reader.connection.transaction().unwrap();
    validate_database(&read, reader.instance).unwrap();

    let actual = &f.objects[put.reference.selector()];
    expect_error(
        f.executor
            .publish_put(&put, put.reference.selector(), actual),
        StoreError::Busy,
    );
    read.commit().unwrap();
    assert_eq!(f.snapshot().heads, before.heads);
    assert_eq!(f.operation_counts(), (1, 0));
    let Publication::Committed(receipt) = f.publish(&put) else {
        panic!("expected the prepared operation to commit")
    };
    assert_eq!(receipt.commit_sequence(), 1);
}

#[test]
fn foreign_db_instance_scope_and_corrupt_operation_metadata_fail_without_head_change() {
    let (mut f, _, effect) = Fixture::new("corrupt");
    let put = f.prepare(effect);
    f.append(&put).unwrap();
    let before = f.snapshot();
    expect_error(
        Executor::open_existing(&f.directory.join("auth.sqlite"), [9; 32]),
        StoreError::WrongStore,
    );
    f.executor
        .connection
        .execute(
            "UPDATE operations SET descriptor_id=?1 WHERE operation_id=?2",
            params!["0".repeat(64), put.operation_id().as_slice()],
        )
        .unwrap();
    expect_error(
        f.executor.publish(
            put.operation_id(),
            put.reference.selector(),
            &f.objects[put.reference.selector()],
        ),
        StoreError::Corrupt,
    );
    assert_eq!(f.snapshot().heads, before.heads);
}

#[test]
fn open_reader_blocks_catalog_publication_before_any_commit_attempt() {
    let mut f = PreauthFixture::fresh("reader-during-catalog-publish");
    let put = f.executor.prepare_initial_catalog([50; 16]).unwrap();
    f.add(&put);
    let mut reader = Executor::open_existing(&f.directory.join("auth.sqlite"), [3; 32]).unwrap();
    let read = reader.connection.transaction().unwrap();
    validate_database(&read, reader.instance).unwrap();
    expect_error(f.publish(&put), StoreError::Busy);
    read.commit().unwrap();
    assert_eq!(
        f.executor.inspect_admission(put.operation).unwrap(),
        OperationState::Prepared
    );
    let AdmissionPublication::Committed(receipt) = f.publish(&put).unwrap() else {
        panic!("expected the prepared catalog to commit")
    };
    assert_eq!(receipt.commit_sequence(), 1);
}

#[test]
fn u64_commit_sequence_exhaustion_rolls_back_head_and_operation_atomically() {
    let (mut f, _, effect) = Fixture::new("sequence-exhausted");
    let put = f.prepare(effect);
    f.append(&put).unwrap();
    let before = f.snapshot();
    f.executor
        .connection
        .execute(
            "UPDATE meta SET commit_seq=?1",
            params![u64::MAX.to_be_bytes().as_slice()],
        )
        .unwrap();
    expect_error(
        f.executor.publish(
            put.operation_id(),
            put.reference.selector(),
            &f.objects[put.reference.selector()],
        ),
        StoreError::Exhausted,
    );
    assert_eq!(f.snapshot().heads, before.heads);
    assert_eq!(f.operation_counts(), (1, 0));
}

#[test]
fn fresh_owner_claim_fences_a_late_old_account_head_publication() {
    let (mut f, _, effect) = Fixture::at("claim-wins", 3);
    let old = f.prepare(effect);
    let observed = f.snapshot();
    let (mut replacement, claim) = Lifecycle::restore_from_executor(&observed, [8; 32], 8).unwrap();
    let effect = f.step(&mut replacement, claim);
    f.append(&old).unwrap();
    let mut old_connection =
        Executor::open_existing(&f.directory.join("auth.sqlite"), [3; 32]).unwrap();
    expect_error(
        old_connection.publish(
            old.operation_id(),
            old.reference.selector(),
            &f.objects[old.reference.selector()],
        ),
        StoreError::Stale,
    );
    assert!(f.snapshot().observation.account.is_none());
    assert!(matches!(
        f.finish(&mut replacement, effect),
        Outcome::CompletedNonactivating
    ));
    let snapshot = f.snapshot();
    // An unfinished restored adoption must make a fresh durable owner claim;
    // after finishing it can issue a single witness. Terminal restore cannot.
    assert_eq!(
        f.executor
            .activation_witness(&mut replacement, &snapshot)
            .unwrap()
            .account_id()
            .as_str(),
        ACCOUNT
    );
    expect_error(
        f.executor.activation_witness(&mut replacement, &snapshot),
        StoreError::Stale,
    );
}

#[test]
fn schema_or_metadata_change_is_rejected_before_any_new_effect() {
    let (mut f, _, effect) = Fixture::new("schema-change");
    let snapshot = f.snapshot();
    let Outcome::Persist(write) = effect else {
        panic!()
    };
    f.executor
        .connection
        .execute_batch(
            "CREATE TRIGGER poison AFTER INSERT ON operations BEGIN DELETE FROM heads; END;",
        )
        .unwrap();
    expect_error(
        f.executor.prepare(&write, &snapshot, [70; 16]),
        StoreError::Corrupt,
    );
    assert_eq!(f.operation_counts(), (0, 0));
    assert_eq!(
        f.executor
            .connection
            .query_row("SELECT count(*) FROM heads", [], |r| r.get::<_, i64>(0))
            .unwrap(),
        4
    );
    f.executor
        .connection
        .execute_batch("DROP TRIGGER poison;")
        .unwrap();
    f.executor
        .connection
        .execute("UPDATE meta SET instance=?1", params![[9u8; 32].as_slice()])
        .unwrap();
    expect_error(
        f.executor.prepare(&write, &snapshot, [70; 16]),
        StoreError::WrongStore,
    );
    assert_eq!(f.operation_counts(), (0, 0));
}

#[test]
fn foreign_schema_open_does_not_reconfigure_or_recreate_the_database() {
    let (f, _, _) = Fixture::new("foreign-schema");
    let path = f.directory.join("foreign.sqlite");
    let foreign = Connection::open(&path).unwrap();
    foreign.execute_batch("PRAGMA journal_mode=WAL; CREATE TABLE foreign_data(value TEXT); INSERT INTO foreign_data VALUES('preserve');").unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
    }
    expect_error(Executor::open_existing(&path, [3; 32]), StoreError::Corrupt);
    assert_eq!(
        foreign
            .pragma_query_value::<String, _>(None, "journal_mode", |r| r.get(0))
            .unwrap(),
        "wal"
    );
    assert_eq!(
        foreign
            .query_row::<String, _, _>("SELECT value FROM foreign_data", [], |r| r.get(0))
            .unwrap(),
        "preserve"
    );
    expect_error(
        Executor::create_new(&path, [3; 32]),
        StoreError::AlreadyExists,
    );
    let missing = f.directory.join("missing.sqlite");
    expect_error(
        Executor::open_existing(&missing, [3; 32]),
        StoreError::Unavailable,
    );
    assert!(!missing.exists());
}

#[test]
fn prepared_operation_target_corruption_fails_reference_recovery_and_publication() {
    let (mut f, _, effect) = Fixture::new("target-corrupt");
    let put = f.prepare(effect);
    f.append(&put).unwrap();
    let before = f.snapshot();
    f.executor
        .connection
        .execute(
            "UPDATE operations SET target_key=?1 WHERE operation_id=?2",
            params![before.heads[1].key, put.operation_id().as_slice()],
        )
        .unwrap();
    expect_error(
        f.executor.prepared_object(put.operation_id()),
        StoreError::Corrupt,
    );
    expect_error(
        f.executor.publish_put(
            &put,
            put.reference.selector(),
            &f.objects[put.reference.selector()],
        ),
        StoreError::Corrupt,
    );
    assert_eq!(f.snapshot().heads, before.heads);
    assert_eq!(f.operation_counts(), (1, 0));
}

#[test]
fn repeated_scope_registration_never_resets_current_heads() {
    let (mut f, mut owner, effect) = Fixture::at("registration", 4);
    let before = f.snapshot();
    f.executor.register_scope(&f.scope).unwrap();
    assert_eq!(f.snapshot().heads, before.heads);
    assert!(matches!(
        f.finish(&mut owner, effect),
        Outcome::CompletedNonactivating
    ));
    let before = f.snapshot();
    f.executor.register_scope(&f.scope).unwrap();
    assert_eq!(f.snapshot().heads, before.heads);
}

#[test]
fn identical_bytes_from_another_actual_selector_never_publish_a_head() {
    let (mut f, _, effect) = Fixture::new("wrong-selector");
    let put = f.prepare(effect);
    f.append(&put).unwrap();
    let before = f.snapshot();
    let wrong = format!("authobj-v1:{}", "a".repeat(64));
    expect_error(
        f.executor
            .publish_put(&put, &wrong, &f.objects[put.reference.selector()]),
        StoreError::WrongStore,
    );
    assert_eq!(f.snapshot().heads, before.heads);
    assert_eq!(f.operation_counts(), (1, 0));
    assert!(matches!(f.publish(&put), Publication::Committed(_)));
}

struct PreauthFixture {
    directory: std::path::PathBuf,
    executor: Executor,
    objects: BTreeMap<String, Vec<u8>>,
    flow: crate::server::pending_flow::PendingFlowId,
}
impl PreauthFixture {
    fn fresh(name: &str) -> Self {
        let directory = Path::new("target")
            .join("auth-heads-fixtures")
            .join(format!(
                "preauth-{name}-{}-{}",
                next_fixture_id(),
                std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .unwrap()
                    .as_nanos()
            ));
        std::fs::create_dir_all(directory.parent().unwrap()).unwrap();
        std::fs::create_dir(&directory).unwrap();
        let executor = Executor::create_new(&directory.join("auth.sqlite"), [3; 32]).unwrap();
        Self {
            directory,
            executor,
            objects: BTreeMap::new(),
            flow: crate::server::pending_flow::PendingFlowId::new([1; 16]).unwrap(),
        }
    }
    fn add(&mut self, put: &ObjectPut) {
        let key = put.reference.selector().to_owned();
        let value = put.bytes_for_immutable_store().to_vec();
        if let Some(old) = self.objects.get(&key) {
            assert_eq!(old, &value);
        } else {
            self.objects.insert(key, value);
        }
    }
    fn publish(&mut self, p: &ObjectPut) -> Result<AdmissionPublication, StoreError> {
        self.executor.publish_admission(
            p.operation,
            p.reference.selector(),
            &self.objects[p.reference.selector()],
        )
    }
    fn initialized(name: &str) -> Self {
        let mut f = Self::fresh(name);
        let p = f.executor.prepare_initial_catalog([50; 16]).unwrap();
        f.add(&p);
        f.publish(&p).unwrap();
        f.executor.register_pending(f.flow).unwrap();
        f
    }
    fn snapshot(&mut self) -> PendingSnapshot {
        let reads = self.executor.observe_pending(self.flow).unwrap();
        let actual = reads
            .objects()
            .into_iter()
            .map(|r| (r.selector.clone(), self.objects[&r.selector].clone()))
            .collect();
        self.executor.materialize_pending(reads, &actual).unwrap()
    }
    fn owner(&self) -> crate::server::durable_flow::DurableAuthFlow {
        crate::server::durable_flow::DurableAuthFlow::new(
            self.flow,
            [2; 16],
            7,
            crate::server::pending_flow::TrustedBootClock {
                boot_id: [9; 16],
                now_ms: 0,
            },
        )
        .unwrap()
    }
    fn finish_pending(
        &mut self,
        flow: &mut crate::server::durable_flow::DurableAuthFlow,
        id: [u8; 16],
    ) -> crate::server::durable_flow::DurableFlowEffect {
        let snapshot = self.snapshot();
        let put = self.executor.prepare_pending(flow, &snapshot, id).unwrap();
        self.add(&put);
        let AdmissionPublication::Committed(receipt) = self.publish(&put).unwrap() else {
            panic!()
        };
        let snapshot = self.snapshot();
        self.executor
            .acknowledge_pending(flow, &receipt, &snapshot)
            .unwrap()
    }
}
#[test]
fn catalog_prepare_and_publish_unknown_commit_recover_without_original_operation_id() {
    let mut f = PreauthFixture::fresh("catalog-unknown");
    f.executor.lose_next_commit_reply = true;
    expect_error(
        f.executor.prepare_initial_catalog([50; 16]),
        StoreError::CommitOutcomeUnknown,
    );
    assert_eq!(
        f.executor.inspect_admission([50; 16]).unwrap(),
        OperationState::Prepared
    );
    f.executor = Executor::open_existing(&f.directory.join("auth.sqlite"), [3; 32]).unwrap();
    let p = f.executor.recover_initial_catalog().unwrap().unwrap();
    assert_eq!(p.operation, [50; 16]);
    f.add(&p);
    f.executor.lose_next_commit_reply = true;
    expect_error(f.publish(&p), StoreError::CommitOutcomeUnknown);
    assert_eq!(
        f.executor.inspect_admission(p.operation).unwrap(),
        OperationState::CommittedCurrent
    );
    f.executor = Executor::open_existing(&f.directory.join("auth.sqlite"), [3; 32]).unwrap();
    let p = f.executor.recover_initial_catalog().unwrap().unwrap();
    let AdmissionPublication::Committed(receipt) = f.publish(&p).unwrap() else {
        panic!()
    };
    assert_eq!(receipt.commit_sequence(), 1);
    f.executor.register_pending(f.flow).unwrap();
    f.snapshot();
}
#[test]
fn pending_unknown_prepare_and_publish_do_not_release_http_until_actual_receipt() {
    use crate::server::durable_flow::{DurableFlowEffect, DurableFlowStage, WriteFailure};
    let mut f = PreauthFixture::initialized("pending-unknown");
    let mut flow = f.owner();
    flow.send_code(
        "fixture@example.invalid",
        crate::server::auth::AuthMode::SignIn,
        1,
    )
    .unwrap();
    let snapshot = f.snapshot();
    f.executor.lose_next_commit_reply = true;
    expect_error(
        f.executor.prepare_pending(&flow, &snapshot, [51; 16]),
        StoreError::CommitOutcomeUnknown,
    );
    assert_eq!(flow.stage(), DurableFlowStage::AwaitingPendingWrite);
    assert_eq!(
        f.executor.inspect_admission([51; 16]).unwrap(),
        OperationState::Prepared
    );
    let p = f
        .executor
        .prepare_pending(&flow, &snapshot, [51; 16])
        .unwrap();
    f.add(&p);
    f.executor.lose_next_commit_reply = true;
    expect_error(f.publish(&p), StoreError::CommitOutcomeUnknown);
    let write = flow.pending_write().unwrap();
    let (writer, id) = (
        write.record().writer(),
        write.record().write_id().to_owned(),
    );
    flow.pending_write_failed(writer, &id, WriteFailure::OutcomeUnknown)
        .unwrap();
    assert_eq!(flow.stage(), DurableFlowStage::AwaitingPendingWrite);
    assert_eq!(
        f.executor.inspect_admission([51; 16]).unwrap(),
        OperationState::CommittedCurrent
    );
    let AdmissionPublication::Committed(receipt) = f.publish(&p).unwrap() else {
        panic!()
    };
    let snapshot = f.snapshot();
    assert!(matches!(
        f.executor
            .acknowledge_pending(&mut flow, &receipt, &snapshot)
            .unwrap(),
        DurableFlowEffect::Request(_)
    ));
    expect_error(
        f.executor
            .acknowledge_pending(&mut flow, &receipt, &snapshot),
        StoreError::Unavailable,
    );
}
#[test]
fn adoption_commit_unknown_inspection_requires_exact_readback_for_recovery() {
    let (mut f, mut owner, effect) = Fixture::new("adoption-unknown");
    let Outcome::Persist(write) = effect else {
        panic!()
    };
    let snapshot = f.snapshot();
    let op = f.nonce();
    f.executor.lose_next_commit_reply = true;
    expect_error(
        f.executor.prepare(&write, &snapshot, op),
        StoreError::CommitOutcomeUnknown,
    );
    assert_eq!(
        f.executor.inspect_operation(op).unwrap(),
        OperationState::Prepared
    );
    let p = f.executor.prepare(&write, &snapshot, op).unwrap();
    f.append(&p).unwrap();
    f.executor.lose_next_commit_reply = true;
    expect_error(
        f.executor.publish_put(
            &p,
            p.reference.selector(),
            &f.objects[p.reference.selector()],
        ),
        StoreError::CommitOutcomeUnknown,
    );
    assert_eq!(
        f.executor.inspect_operation(op).unwrap(),
        OperationState::CommittedCurrent
    );
    expect_error(
        f.executor
            .publish_put(&p, p.reference.selector(), b"wrong actual bytes"),
        StoreError::Corrupt,
    );
    let Publication::Committed(receipt) = f.publish(&p) else {
        panic!()
    };
    let snapshot = f.snapshot();
    assert!(matches!(
        owner.acknowledge_committed(&receipt, &snapshot).unwrap(),
        Outcome::Persist(_)
    ));
}
#[test]
fn catalog_object_staging_without_head_commit_cannot_start_pending_flow() {
    let mut f = PreauthFixture::fresh("staged-catalog");
    let p = f.executor.prepare_initial_catalog([50; 16]).unwrap();
    f.add(&p);
    expect_error(f.executor.register_pending(f.flow), StoreError::Unavailable);
    assert_eq!(
        f.executor.inspect_admission(p.operation).unwrap(),
        OperationState::Prepared
    );
    f.publish(&p).unwrap();
    f.executor.register_pending(f.flow).unwrap();
    f.snapshot();
}
#[test]
fn actual_sqlite_full_during_preauth_publication_preserves_heads_and_receipts() {
    let mut f = PreauthFixture::initialized("sqlite-full");
    f.executor
        .connection
        .execute_batch("PRAGMA page_size=512; VACUUM;")
        .unwrap();
    let mut flow = f.owner();
    flow.send_code(
        "fixture@example.invalid",
        crate::server::auth::AuthMode::SignIn,
        1,
    )
    .unwrap();
    let snapshot = f.snapshot();
    let p = f
        .executor
        .prepare_pending(&flow, &snapshot, [51; 16])
        .unwrap();
    f.add(&p);
    let before = f.executor.observe_pending(f.flow).unwrap();
    let seq: Vec<u8> = f
        .executor
        .connection
        .query_row("SELECT commit_seq FROM meta", [], |r| r.get(0))
        .unwrap();
    let pages: i64 = f
        .executor
        .connection
        .pragma_query_value(None, "page_count", |r| r.get(0))
        .unwrap();
    f.executor
        .connection
        .pragma_update(None, "max_page_count", pages)
        .unwrap();
    expect_error(f.publish(&p), StoreError::StorageFailure);
    let after = f.executor.observe_pending(f.flow).unwrap();
    assert_eq!(before.objects(), after.objects());
    assert_eq!(
        f.executor.inspect_admission(p.operation).unwrap(),
        OperationState::Prepared
    );
    assert_eq!(
        f.executor
            .connection
            .query_row::<Vec<u8>, _, _>("SELECT commit_seq FROM meta", [], |r| r.get(0))
            .unwrap(),
        seq
    );
    assert_eq!(
        f.executor
            .connection
            .query_row::<String, _, _>("PRAGMA quick_check", [], |r| r.get(0))
            .unwrap(),
        "ok"
    );
}
#[test]
fn new_pending_owner_claim_fences_old_prepared_request_marker() {
    use crate::server::auth::{AuthMode, ResponseMetadata};
    use crate::server::durable_flow::DurableFlowEffect;
    let mut f = PreauthFixture::initialized("pending-claim-race");
    let mut old = f.owner();
    old.send_code("fixture@example.invalid", AuthMode::SignIn, 1)
        .unwrap();
    let DurableFlowEffect::Request(request) = f.finish_pending(&mut old, [51; 16]) else {
        panic!()
    };
    old.receive(
        request.ticket,
        ResponseMetadata::without_retry_after(200).unwrap(),
        br#"{"ttl":300}"#,
        2,
    )
    .unwrap();
    f.finish_pending(&mut old, [52; 16]);
    let before = f.snapshot();
    old.verify_code("001234", None, None, 3).unwrap();
    let stale = f.executor.prepare_pending(&old, &before, [53; 16]).unwrap();
    let (mut replacement, effect) = f
        .executor
        .restore_pending(
            &before,
            [10; 16],
            8,
            crate::server::pending_flow::TrustedBootClock {
                boot_id: [9; 16],
                now_ms: 3,
            },
        )
        .unwrap();
    assert!(matches!(effect, DurableFlowEffect::PersistPending(_)));
    assert!(matches!(
        f.finish_pending(&mut replacement, [54; 16]),
        DurableFlowEffect::Restored(_)
    ));
    f.add(&stale);
    expect_error(f.publish(&stale), StoreError::Stale);
    assert_eq!(
        f.executor.inspect_admission(stale.operation).unwrap(),
        OperationState::Superseded
    );
}
#[test]
fn old_schema_header_is_preserved_and_rejected_without_automatic_migration() {
    let f = PreauthFixture::initialized("old-schema");
    f.executor
        .connection
        .execute_batch("PRAGMA user_version=1;")
        .unwrap();
    let before = std::fs::read(f.directory.join("auth.sqlite")).unwrap();
    expect_error(
        Executor::open_existing(&f.directory.join("auth.sqlite"), [3; 32]),
        StoreError::Corrupt,
    );
    assert_eq!(
        before,
        std::fs::read(f.directory.join("auth.sqlite")).unwrap()
    );
}

#[test]
fn unrelated_catalog_reservation_allows_repreparing_owned_pending_with_new_guards() {
    use crate::server::auth::{AuthMode, ResponseMetadata};
    use crate::server::durable_flow::DurableFlowEffect;
    let mut f = PreauthFixture::initialized("catalog-rebase");
    let original_flow = f.flow;
    let mut original = f.owner();
    original
        .send_code("first@example.invalid", AuthMode::SignIn, 1)
        .unwrap();
    let before = f.snapshot();
    let old = f
        .executor
        .prepare_pending(&original, &before, [51; 16])
        .unwrap();
    f.flow = crate::server::pending_flow::PendingFlowId::new([6; 16]).unwrap();
    f.executor.register_pending(f.flow).unwrap();
    let mut second = crate::server::durable_flow::DurableAuthFlow::new(
        f.flow,
        [7; 16],
        8,
        crate::server::pending_flow::TrustedBootClock {
            boot_id: [9; 16],
            now_ms: 0,
        },
    )
    .unwrap();
    second
        .send_code("second@example.invalid", AuthMode::SignIn, 1)
        .unwrap();
    let DurableFlowEffect::Request(r) = f.finish_pending(&mut second, [60; 16]) else {
        panic!()
    };
    second
        .receive(
            r.ticket,
            ResponseMetadata::without_retry_after(200).unwrap(),
            br#"{"ttl":300}"#,
            2,
        )
        .unwrap();
    f.finish_pending(&mut second, [61; 16]);
    second.verify_code("001234", None, None, 3).unwrap();
    let DurableFlowEffect::Request(r) = f.finish_pending(&mut second, [62; 16]) else {
        panic!()
    };
    second
        .receive(
            r.ticket,
            ResponseMetadata::without_retry_after(200).unwrap(),
            br#"{"is_new":false,"access_token":"other-access","refresh_token":"other-refresh"}"#,
            4,
        )
        .unwrap();
    let DurableFlowEffect::Request(r) = f.finish_pending(&mut second, [63; 16]) else {
        panic!()
    };
    let profile = format!("{{\"id\":\"{ACCOUNT}\",\"display_name\":\"Second\"}}");
    second
        .receive(
            r.ticket,
            ResponseMetadata::without_retry_after(200).unwrap(),
            profile.as_bytes(),
            5,
        )
        .unwrap();
    let DurableFlowEffect::AdoptionRequired {
        credentials_ticket, ..
    } = f.finish_pending(&mut second, [64; 16])
    else {
        panic!()
    };
    let scope = Scope::for_candidate(&second, credentials_ticket, [8; 16]).unwrap();
    f.executor.register_scope(&scope).unwrap();
    let adoption_snapshot = |f: &mut PreauthFixture| {
        let reads = f.executor.observe(&scope).unwrap();
        let actual = reads
            .objects()
            .into_iter()
            .map(|r| (r.selector.clone(), f.objects[&r.selector].clone()))
            .collect();
        f.executor.materialize(reads, &actual).unwrap()
    };
    let snapshot = adoption_snapshot(&mut f);
    let (mut adoption, mut effect) =
        Lifecycle::begin_from_executor(second, credentials_ticket, [8; 16], &snapshot, true)
            .unwrap();
    for id in [[65; 16], [66; 16]] {
        let Outcome::Persist(w) = effect else {
            panic!()
        };
        let snapshot = adoption_snapshot(&mut f);
        let p = f.executor.prepare(&w, &snapshot, id).unwrap();
        f.add(&p);
        let Publication::Committed(receipt) = f
            .executor
            .publish_put(
                &p,
                p.reference.selector(),
                &f.objects[p.reference.selector()],
            )
            .unwrap()
        else {
            panic!()
        };
        effect = adoption
            .acknowledge_committed(&receipt, &adoption_snapshot(&mut f))
            .unwrap();
    }
    f.flow = original_flow;
    assert_eq!(
        f.executor.inspect_admission(old.operation).unwrap(),
        OperationState::Superseded
    );
    let fresh = f.snapshot();
    let replacement = f
        .executor
        .prepare_pending(&original, &fresh, [67; 16])
        .unwrap();
    assert_eq!(
        old.bytes_for_immutable_store(),
        replacement.bytes_for_immutable_store()
    );
    f.add(&old);
    expect_error(f.publish(&old), StoreError::Stale);
    f.add(&replacement);
    let AdmissionPublication::Committed(receipt) = f.publish(&replacement).unwrap() else {
        panic!()
    };
    let snapshot = f.snapshot();
    assert!(matches!(
        f.executor
            .acknowledge_pending(&mut original, &receipt, &snapshot)
            .unwrap(),
        DurableFlowEffect::Request(_)
    ));
}

fn next_fixture_id() -> u64 {
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
}

// The external Python runner owns process creation, pipes and SIGKILL. This
// unit worker performs only synthetic filesystem setup, typed callbacks and
// readback verification; it cannot choose a production database path.
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct CrashRequest {
    schema_version: u8,
    mode: String,
    #[serde(rename = "case")]
    case_name: String,
    nonce: String,
    stage: String,
    #[serde(default)]
    operation_id: Option<String>,
}
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct CrashState {
    version: u8,
    case_name: String,
    nonce: String,
    db_path: std::path::PathBuf,
    operation: [u8; 16],
    objects: BTreeMap<String, Vec<u8>>,
}
const CRASH_REQUEST: &str = "auth-heads-request.json";
const CRASH_STATE: &str = "auth-heads-state.json";
const CRASH_OPERATION: [u8; 16] = [80; 16];
fn case_kind(name: &str) -> CheckpointKind {
    match name {
        "initialize" => CheckpointKind::Initialize,
        "adoption_prepare" => CheckpointKind::AdoptionPrepare,
        "adoption_publish" => CheckpointKind::AdoptionPublish,
        "catalog_prepare" => CheckpointKind::CatalogPrepare,
        "catalog_publish" => CheckpointKind::CatalogPublish,
        "pending_prepare" => CheckpointKind::PendingPrepare,
        "pending_publish" => CheckpointKind::PendingPublish,
        _ => panic!("invalid synthetic case"),
    }
}
fn request_phase(request: &CrashRequest) -> CommitPhase {
    match request.stage.as_str() {
        "before_commit" => CommitPhase::Before,
        "after_commit" => CommitPhase::After,
        _ => panic!("invalid synthetic phase"),
    }
}
fn crash_request() -> CrashRequest {
    let bytes = std::fs::read(CRASH_REQUEST).unwrap();
    assert!(bytes.len() < 4096);
    let r: CrashRequest = serde_json::from_slice(&bytes).unwrap();
    assert_eq!(r.schema_version, 1);
    assert!(matches!(r.mode.as_str(), "prepare" | "crash" | "verify"));
    assert_eq!(r.nonce.len(), 32);
    assert!(
        r.nonce
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
    );
    case_kind(&r.case_name);
    request_phase(&r);
    if r.case_name == "initialize" {
        assert!(r.operation_id.is_none());
    } else if r.mode != "prepare" {
        assert_eq!(
            r.operation_id.as_deref(),
            Some("50505050505050505050505050505050")
        );
    }
    r
}
fn emit_crash_event(request: &CrashRequest, event: &str, operation: Option<[u8; 16]>) {
    use std::io::Write;
    let operation = operation.map(|v| v.iter().map(|b| format!("{b:02x}")).collect::<String>());
    let value = serde_json::json!({"schemaVersion":1,"event":event,"case":request.case_name,"nonce":request.nonce,"stage":request.stage,"operationId":operation});
    let mut out = std::io::stdout().lock();
    out.write_all(b"\nNEXUS_AUTH_HEADS_EVENT ").unwrap();
    out.write_all(&serde_json::to_vec(&value).unwrap()).unwrap();
    out.write_all(b"\n").unwrap();
    out.flush().unwrap();
}
fn external_checkpoint(checkpoint: CommitCheckpoint) {
    let request = crash_request();
    assert_eq!(request.mode, "crash");
    if checkpoint.kind != case_kind(&request.case_name)
        || checkpoint.phase != request_phase(&request)
    {
        return;
    }
    let expected = if request.case_name == "initialize" {
        None
    } else {
        Some(CRASH_OPERATION)
    };
    assert_eq!(checkpoint.operation, expected);
    emit_crash_event(&request, "checkpoint", checkpoint.operation);
    // No success/error/EOF may release the transaction after its marker. Parent
    // sends no data, holds the pipe open, and kills exactly this owned child.
    use std::io::Read;
    let _ = std::io::stdin().lock().read_exact(&mut [0u8; 1]);
    panic!("checkpoint input returned; refusing to continue transaction");
}
fn write_crash_state(state: &CrashState) {
    use std::io::Write;
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(CRASH_STATE).unwrap();
    file.write_all(&serde_json::to_vec(state).unwrap()).unwrap();
    file.flush().unwrap();
    file.sync_all().unwrap();
}
fn read_crash_state(request: &CrashRequest) -> CrashState {
    let bytes = std::fs::read(CRASH_STATE).unwrap();
    assert!(bytes.len() < 2 * 1024 * 1024);
    let s: CrashState = serde_json::from_slice(&bytes).unwrap();
    assert_eq!(s.version, 1);
    assert_eq!(s.case_name, request.case_name);
    assert_eq!(s.nonce, request.nonce);
    assert_eq!(s.operation, CRASH_OPERATION);
    assert!(
        s.db_path
            .components()
            .all(|c| matches!(c, std::path::Component::Normal(_)))
    );
    assert!(s.db_path.starts_with("target/auth-heads-fixtures"));
    assert_eq!(s.db_path.file_name().unwrap(), "auth.sqlite");
    assert!(
        s.db_path
            .parent()
            .unwrap()
            .file_name()
            .unwrap()
            .to_string_lossy()
            .contains(&request.nonce)
    );
    let current = std::fs::canonicalize(".").unwrap();
    let directory = std::fs::canonicalize(s.db_path.parent().unwrap()).unwrap();
    assert!(directory.starts_with(current.join("target/auth-heads-fixtures")));
    s
}
fn synthetic_pending_owner() -> crate::server::durable_flow::DurableAuthFlow {
    let mut flow = crate::server::durable_flow::DurableAuthFlow::new(
        crate::server::pending_flow::PendingFlowId::new([1; 16]).unwrap(),
        [2; 16],
        7,
        crate::server::pending_flow::TrustedBootClock {
            boot_id: [9; 16],
            now_ms: 0,
        },
    )
    .unwrap();
    flow.send_code(
        "fixture@example.invalid",
        crate::server::auth::AuthMode::SignIn,
        1,
    )
    .unwrap();
    flow
}
fn prepare_crash_target(executor: &mut Executor, state: &CrashState) -> ObjectPut {
    match state.case_name.as_str() {
        "adoption_prepare" => {
            let (flow, ticket, _) = candidate();
            let scope = Scope::for_candidate(&flow, ticket, [5; 16]).unwrap();
            let reads = executor.observe(&scope).unwrap();
            let actual = reads
                .objects()
                .into_iter()
                .map(|r| (r.selector.clone(), state.objects[&r.selector].clone()))
                .collect();
            let snapshot = executor.materialize(reads, &actual).unwrap();
            let (_, effect) =
                Lifecycle::begin_from_executor(flow, ticket, [5; 16], &snapshot, true).unwrap();
            let Outcome::Persist(w) = effect else {
                panic!()
            };
            executor.prepare(&w, &snapshot, state.operation).unwrap()
        }
        "catalog_prepare" => executor.prepare_initial_catalog(state.operation).unwrap(),
        "pending_prepare" => {
            let flow = synthetic_pending_owner();
            let id = crate::server::pending_flow::PendingFlowId::new([1; 16]).unwrap();
            let reads = executor.observe_pending(id).unwrap();
            let actual = reads
                .objects()
                .into_iter()
                .map(|r| (r.selector.clone(), state.objects[&r.selector].clone()))
                .collect();
            let snapshot = executor.materialize_pending(reads, &actual).unwrap();
            executor
                .prepare_pending(&flow, &snapshot, state.operation)
                .unwrap()
        }
        _ => panic!("not a preparation case"),
    }
}
fn publish_crash_target(executor: &mut Executor, state: &CrashState) -> u64 {
    if state.case_name.starts_with("adoption_") {
        let reference = executor.prepared_object(state.operation).unwrap();
        let Publication::Committed(receipt) = executor
            .publish(
                state.operation,
                reference.selector(),
                &state.objects[reference.selector()],
            )
            .unwrap()
        else {
            panic!("historical synthetic receipt")
        };
        receipt.commit_sequence()
    } else {
        let reference = executor.admission_object(state.operation).unwrap();
        let AdmissionPublication::Committed(receipt) = executor
            .publish_admission(
                state.operation,
                reference.selector(),
                &state.objects[reference.selector()],
            )
            .unwrap()
        else {
            panic!("historical synthetic receipt")
        };
        receipt.commit_sequence()
    }
}
fn inspect_crash_target(executor: &mut Executor, state: &CrashState) -> OperationState {
    if state.case_name.starts_with("adoption_") {
        executor.inspect_operation(state.operation).unwrap()
    } else {
        executor.inspect_admission(state.operation).unwrap()
    }
}

#[test]
fn external_crash_worker() {
    if !Path::new(CRASH_REQUEST).exists() {
        return;
    }
    let request = crash_request();
    let operation = if request.case_name == "initialize" {
        None
    } else {
        Some(CRASH_OPERATION)
    };
    if request.mode == "prepare" {
        let name = format!("external-{}-{}", request.case_name, request.nonce);
        let state = match request.case_name.as_str() {
            "initialize" => {
                let directory = Path::new("target/auth-heads-fixtures").join(name);
                std::fs::create_dir_all(directory.parent().unwrap()).unwrap();
                std::fs::create_dir(&directory).unwrap();
                CrashState {
                    version: 1,
                    case_name: request.case_name.clone(),
                    nonce: request.nonce.clone(),
                    db_path: directory.join("auth.sqlite"),
                    operation: CRASH_OPERATION,
                    objects: BTreeMap::new(),
                }
            }
            "adoption_prepare" | "adoption_publish" => {
                let (mut f, _, effect) = Fixture::new(&name);
                if request.case_name.ends_with("publish") {
                    let Outcome::Persist(w) = effect else {
                        panic!()
                    };
                    let snapshot = f.snapshot();
                    let p = f.executor.prepare(&w, &snapshot, CRASH_OPERATION).unwrap();
                    f.append(&p).unwrap();
                }
                CrashState {
                    version: 1,
                    case_name: request.case_name.clone(),
                    nonce: request.nonce.clone(),
                    db_path: f.directory.join("auth.sqlite"),
                    operation: CRASH_OPERATION,
                    objects: f.objects,
                }
            }
            "catalog_prepare" | "catalog_publish" => {
                let mut f = PreauthFixture::fresh(&name);
                if request.case_name.ends_with("publish") {
                    let p = f.executor.prepare_initial_catalog(CRASH_OPERATION).unwrap();
                    f.add(&p);
                }
                CrashState {
                    version: 1,
                    case_name: request.case_name.clone(),
                    nonce: request.nonce.clone(),
                    db_path: f.directory.join("auth.sqlite"),
                    operation: CRASH_OPERATION,
                    objects: f.objects,
                }
            }
            "pending_prepare" | "pending_publish" => {
                let mut f = PreauthFixture::initialized(&name);
                if request.case_name.ends_with("publish") {
                    let flow = synthetic_pending_owner();
                    let snapshot = f.snapshot();
                    let p = f
                        .executor
                        .prepare_pending(&flow, &snapshot, CRASH_OPERATION)
                        .unwrap();
                    f.add(&p);
                }
                CrashState {
                    version: 1,
                    case_name: request.case_name.clone(),
                    nonce: request.nonce.clone(),
                    db_path: f.directory.join("auth.sqlite"),
                    operation: CRASH_OPERATION,
                    objects: f.objects,
                }
            }
            _ => panic!("unexpected synthetic case"),
        };
        write_crash_state(&state);
        emit_crash_event(&request, "prepared", operation);
        return;
    }
    let mut state = read_crash_state(&request);
    if request.mode == "crash" {
        if request.case_name == "initialize" {
            Executor::create_new_with_probe(&state.db_path, [3; 32], external_checkpoint).unwrap();
        } else {
            let mut executor = Executor::open_existing(&state.db_path, [3; 32]).unwrap();
            executor.test_probe = Some(external_checkpoint);
            if request.case_name.ends_with("prepare") {
                prepare_crash_target(&mut executor, &state);
            } else {
                publish_crash_target(&mut executor, &state);
            }
        }
        panic!("required checkpoint was not reached");
    }
    assert_eq!(request.mode, "verify");
    if request.case_name == "initialize" {
        assert!(state.db_path.exists());
        expect_error(
            Executor::create_new(&state.db_path, [3; 32]),
            StoreError::AlreadyExists,
        );
        if request.stage == "before_commit" {
            expect_error(
                Executor::open_existing(&state.db_path, [3; 32]),
                StoreError::Corrupt,
            );
            assert!(state.db_path.exists());
        } else {
            let mut executor = Executor::open_existing(&state.db_path, [3; 32]).unwrap();
            assert!(executor.recover_initial_catalog().unwrap().is_none());
            let p = executor.prepare_initial_catalog(CRASH_OPERATION).unwrap();
            state
                .objects
                .insert(p.reference.selector.clone(), p.bytes.clone());
            assert_eq!(publish_crash_target(&mut executor, &state), 1);
        }
    } else {
        let mut executor = Executor::open_existing(&state.db_path, [3; 32]).unwrap();
        let expected = match (
            request.case_name.ends_with("prepare"),
            request.stage.as_str(),
        ) {
            (true, "before_commit") => OperationState::Unregistered,
            (true, "after_commit") | (false, "before_commit") => OperationState::Prepared,
            (false, "after_commit") => OperationState::CommittedCurrent,
            _ => unreachable!(),
        };
        assert_eq!(inspect_crash_target(&mut executor, &state), expected);
        if request.case_name.ends_with("prepare") {
            let p = prepare_crash_target(&mut executor, &state);
            assert_eq!(p.operation, CRASH_OPERATION);
            assert!(
                state
                    .objects
                    .insert(p.reference.selector.clone(), p.bytes.clone())
                    .is_none()
            );
        }
        let sequence = publish_crash_target(&mut executor, &state);
        assert_eq!(
            sequence,
            if request.case_name.starts_with("pending_") {
                2
            } else {
                1
            }
        );
        assert_eq!(
            inspect_crash_target(&mut executor, &state),
            OperationState::CommittedCurrent
        );
        assert_eq!(publish_crash_target(&mut executor, &state), sequence);
    }
    emit_crash_event(&request, "verified", operation);
}

#[test]
fn selected_credential_reads_only_the_bound_current_account_and_displays_no_session() {
    use crate::storage::auth_session::{AuthStorageSession, SessionError};
    let (mut f, mut owner, mut step) = Fixture::new("credential-read");
    while matches!(step, Outcome::Persist(_)) {
        step = f.step(&mut owner, step);
        let (head, r) = f.executor.current_catalog_reference().unwrap();
        let data = &f.objects[r.selector()];
        let cat = f
            .executor
            .current_catalog_readback(&head, r.selector(), data)
            .unwrap();
        if cat.has_reservation() {
            expect_error(
                f.executor.selected_credential_reference(
                    &head,
                    r.selector(),
                    data,
                    cat.revision,
                    cat.switch_generation,
                    ACCOUNT,
                ),
                StoreError::Stale,
            );
        }
    }
    let (head, catalog_ref) = f.executor.current_catalog_reference().unwrap();
    let catalog_bytes = f.objects[catalog_ref.selector()].clone();
    let catalog = crate::server::adoption::Catalog::decode(&catalog_bytes).unwrap();
    let path = f.directory.join("auth.sqlite").canonicalize().unwrap();
    let mut session = AuthStorageSession::open_existing(&path, [3; 32]).unwrap();
    let get = |s: &mut AuthStorageSession, account: &str, generation: u64| {
        s.selected_credential_reference(
            &head,
            catalog_ref.selector(),
            &catalog_bytes,
            catalog.revision,
            generation,
            account,
        )
    };
    assert!(matches!(
        get(&mut session, ACCOUNT, catalog.switch_generation + 1),
        Err(SessionError::Store(StoreError::Stale))
    ));
    assert!(
        get(
            &mut session,
            crate::server::adoption::tests::OLD_ACCOUNT,
            catalog.switch_generation
        )
        .is_err()
    );
    let (old, _) = get(&mut session, ACCOUNT, catalog.switch_generation).unwrap();
    let (id, r) = get(&mut session, ACCOUNT, catalog.switch_generation).unwrap();
    let bytes = f.objects[r.selector()].clone();
    assert_eq!(
        session.selected_credential_readback(old, r.selector(), &bytes),
        Err(SessionError::StaleEffect)
    );
    assert_eq!(
        session.selected_credential_readback(id, r.selector(), &bytes),
        Ok(())
    );
    assert_eq!(
        session.selected_credential_readback(id, r.selector(), &bytes),
        Err(SessionError::StaleEffect)
    );
    for (selector, bad, error) in [
        (r.selector(), &bytes[..bytes.len() - 1], StoreError::Corrupt),
        (
            catalog_ref.selector(),
            bytes.as_slice(),
            StoreError::WrongStore,
        ),
    ] {
        let (id, _) = get(&mut session, ACCOUNT, catalog.switch_generation).unwrap();
        assert_eq!(
            session.selected_credential_readback(id, selector, bad),
            Err(SessionError::Store(error))
        );
    }
    // A racing writer changes the catalog after the immutable reference was read.
    let (id, _) = get(&mut session, ACCOUNT, catalog.switch_generation).unwrap();
    let mut observation = f.snapshot().observation().clone();
    observation.catalog = catalog
        .selecting(crate::server::adoption::tests::OLD_ACCOUNT)
        .unwrap()
        .encode()
        .unwrap();
    f.seed_fixture(&observation);
    assert_eq!(
        session.selected_credential_readback(id, r.selector(), &bytes),
        Err(SessionError::Store(StoreError::Stale))
    );
}

#[test]
fn selected_credential_rejects_replaced_revoked_and_rotation_pending_records() {
    use crate::server::adoption::Catalog;
    use crate::server::auth::{AccountId, DurableAuthSession, DurableSessionEffect};
    let (mut f, mut owner, effect) = Fixture::new("credential-state");
    f.finish(&mut owner, effect);
    let initial = f.snapshot().observation().clone();
    let original = Catalog::decode(&initial.catalog).unwrap();
    for state in ["revoked", "rotation", "wrong-write", "inactive-ready"] {
        let mut catalog = original.clone();
        let record = if state == "revoked" || state == "rotation" {
            let mut session = DurableAuthSession::restore(
                AccountId::parse(ACCOUNT).unwrap(),
                1,
                1,
                [71; 16],
                initial.account.as_ref().unwrap(),
                1,
            )
            .unwrap();
            let effect = if state == "revoked" {
                session.begin_local_revoke(2)
            } else {
                session.begin_refresh(2)
            }
            .unwrap();
            let DurableSessionEffect::Persist(w) = effect else {
                panic!("expected custody write")
            };
            let entry = catalog
                .entries
                .iter_mut()
                .find(|e| e.account_id == ACCOUNT)
                .unwrap();
            entry.credential_revision = w.record.revision();
            entry.credential_write_id = w.record.write_id().to_owned();
            w.record.encode_for_vault().unwrap()
        } else {
            if state == "wrong-write" {
                catalog
                    .entries
                    .iter_mut()
                    .find(|e| e.account_id == ACCOUNT)
                    .unwrap()
                    .credential_write_id = "1".repeat(64);
            } else {
                catalog = catalog
                    .selecting(crate::server::adoption::tests::OLD_ACCOUNT)
                    .unwrap();
            }
            initial.account.clone().unwrap()
        };
        let mut observation = initial.clone();
        observation.account = Some(record.clone());
        observation.catalog = catalog.encode().unwrap();
        f.seed_fixture(&observation);
        let (head, r) = f.executor.current_catalog_reference().unwrap();
        let selection = f
            .executor
            .selected_credential_reference(
                &head,
                r.selector(),
                &observation.catalog,
                catalog.revision,
                catalog.switch_generation,
                ACCOUNT,
            )
            .unwrap();
        let result = f.executor.selected_credential_readback(
            &selection,
            selection.reference().selector(),
            &record,
        );
        assert_eq!(
            result,
            if state == "inactive-ready" {
                Ok(())
            } else {
                Err(StoreError::TerminalState)
            }
        );
    }
}
