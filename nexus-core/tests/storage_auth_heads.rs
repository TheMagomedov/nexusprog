//! Integration tests intentionally cannot access Executor internals or seed SQL.
use nexus_core::server::{
    adoption::lifecycle::{Lifecycle, Outcome, Scope},
    auth::{AuthMode, AuthRequest, ResponseMetadata},
    durable_flow::{DurableAuthFlow, DurableFlowEffect},
    pending_flow::{PendingFlowId, TrustedBootClock},
};
use nexus_core::storage::auth_heads::{
    AdmissionPublication, Executor, ObjectPut, OperationState, PendingSnapshot, Publication,
    SnapshotToken, StoreError,
};
use std::{collections::BTreeMap, path::PathBuf};
const ACCOUNT: &str = "7ffb69b0-5f36-4a13-b71f-3ab1247890ef";
struct Driver {
    directory: PathBuf,
    executor: Executor,
    objects: BTreeMap<String, Vec<u8>>,
    next: u128,
    flow_id: PendingFlowId,
}
impl Driver {
    fn new(name: &str) -> Self {
        let directory = std::env::temp_dir().join(format!(
            "public-{name}-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir(&directory).unwrap();
        let executor = Executor::create_new(&directory.join("auth.sqlite"), [3; 32]).unwrap();
        Self {
            directory,
            executor,
            objects: BTreeMap::new(),
            next: 100,
            flow_id: PendingFlowId::new([1; 16]).unwrap(),
        }
    }
    fn id(&mut self) -> [u8; 16] {
        self.next += 1;
        self.next.to_be_bytes()
    }
    fn reopen(&mut self) {
        self.executor =
            Executor::open_existing(&self.directory.join("auth.sqlite"), [3; 32]).unwrap();
    }
    fn add(&mut self, p: &ObjectPut) {
        let key = p.reference().selector().to_owned();
        let value = p.bytes_for_immutable_store().to_vec();
        if let Some(old) = self.objects.get(&key) {
            assert_eq!(*old, value);
        } else {
            self.objects.insert(key, value);
        }
    }
    fn bootstrap(&mut self) -> ObjectPut {
        let id = self.id();
        let p = self.executor.prepare_initial_catalog(id).unwrap();
        self.add(&p);
        let r = self
            .executor
            .publish_admission(
                id,
                p.reference().selector(),
                &self.objects[p.reference().selector()],
            )
            .unwrap();
        assert!(matches!(r, AdmissionPublication::Committed(_)));
        self.executor.register_pending(self.flow_id).unwrap();
        p
    }
    fn snapshot(&mut self) -> PendingSnapshot {
        let reads = self.executor.observe_pending(self.flow_id).unwrap();
        let actual = reads
            .objects()
            .into_iter()
            .map(|r| (r.selector().to_owned(), self.objects[r.selector()].clone()))
            .collect();
        self.executor.materialize_pending(reads, &actual).unwrap()
    }
    fn fresh_flow(&self) -> DurableAuthFlow {
        DurableAuthFlow::new(
            self.flow_id,
            [2; 16],
            7,
            TrustedBootClock {
                boot_id: [9; 16],
                now_ms: 0,
            },
        )
        .unwrap()
    }
    fn persist(
        &mut self,
        flow: &mut DurableAuthFlow,
        effect: DurableFlowEffect,
    ) -> DurableFlowEffect {
        assert!(matches!(effect, DurableFlowEffect::PersistPending(_)));
        let snapshot = self.snapshot();
        let id = self.id();
        let p = self.executor.prepare_pending(flow, &snapshot, id).unwrap();
        self.add(&p);
        self.reopen();
        let AdmissionPublication::Committed(receipt) = self
            .executor
            .publish_admission(
                id,
                p.reference().selector(),
                &self.objects[p.reference().selector()],
            )
            .unwrap()
        else {
            panic!()
        };
        self.reopen();
        let snapshot = self.snapshot();
        self.executor
            .acknowledge_pending(flow, &receipt, &snapshot)
            .unwrap()
    }
    fn candidate(&mut self) -> (DurableAuthFlow, nexus_core::server::auth::RequestTicket) {
        let mut flow = self.fresh_flow();
        let e = flow
            .send_code("fixture@example.invalid", AuthMode::SignIn, 1)
            .unwrap();
        let r = request(self.persist(&mut flow, e));
        let e = flow.receive(r.ticket, ok(), br#"{"ttl":300}"#, 2).unwrap();
        assert!(matches!(
            self.persist(&mut flow, e),
            DurableFlowEffect::AwaitingCode { .. }
        ));
        let e = flow.verify_code("001234", None, None, 3).unwrap();
        let r = request(self.persist(&mut flow, e));
        let e=flow.receive(r.ticket,ok(),br#"{"is_new":false,"access_token":"synthetic-access","refresh_token":"synthetic-refresh"}"#,4).unwrap();
        let r = request(self.persist(&mut flow, e));
        let body = format!("{{\"id\":\"{ACCOUNT}\",\"display_name\":\"Private Fixture\"}}");
        let e = flow.receive(r.ticket, ok(), body.as_bytes(), 5).unwrap();
        let DurableFlowEffect::AdoptionRequired {
            credentials_ticket, ..
        } = self.persist(&mut flow, e)
        else {
            panic!()
        };
        (flow, credentials_ticket)
    }
    fn adoption_snapshot(&mut self, scope: &Scope) -> SnapshotToken {
        let reads = self.executor.observe(scope).unwrap();
        let actual = reads
            .objects()
            .into_iter()
            .map(|r| (r.selector().to_owned(), self.objects[r.selector()].clone()))
            .collect();
        self.executor.materialize(reads, &actual).unwrap()
    }
}
fn request(e: DurableFlowEffect) -> AuthRequest {
    match e {
        DurableFlowEffect::Request(r) => r,
        _ => panic!("expected request"),
    }
}
fn ok() -> ResponseMetadata {
    ResponseMetadata::without_retry_after(200).unwrap()
}
fn error<T>(r: Result<T, StoreError>, want: StoreError) {
    match r {
        Err(e) => assert_eq!(e, want),
        Ok(_) => panic!("unexpected success"),
    }
}

#[test]
fn fresh_database_through_public_pending_and_adoption_apis_without_seed_sql() {
    let mut d = Driver::new("complete");
    let catalog = d.bootstrap();
    let (flow, ticket) = d.candidate();
    let scope = Scope::for_candidate(&flow, ticket, [5; 16]).unwrap();
    d.executor.register_scope(&scope).unwrap();
    let snapshot = d.adoption_snapshot(&scope);
    let (mut owner, mut effect) =
        Lifecycle::begin_from_executor(flow, ticket, [5; 16], &snapshot, true).unwrap();
    let mut count = 0;
    while let Outcome::Persist(write) = effect {
        let snapshot = d.adoption_snapshot(&scope);
        let id = d.id();
        let p = d.executor.prepare(&write, &snapshot, id).unwrap();
        d.add(&p);
        d.reopen();
        let Publication::Committed(receipt) = d
            .executor
            .publish_put(
                &p,
                p.reference().selector(),
                &d.objects[p.reference().selector()],
            )
            .unwrap()
        else {
            panic!()
        };
        let snapshot = d.adoption_snapshot(&scope);
        effect = owner.acknowledge_committed(&receipt, &snapshot).unwrap();
        count += 1;
    }
    assert_eq!(count, 11);
    assert!(matches!(effect, Outcome::CompletedNonactivating));
    let snapshot = d.adoption_snapshot(&scope);
    assert_eq!(
        d.executor
            .activation_witness(&mut owner, &snapshot)
            .unwrap()
            .account_id()
            .as_str(),
        ACCOUNT
    );
    assert_eq!(
        d.executor
            .inspect_admission(catalog.operation_id())
            .unwrap(),
        OperationState::HistoricalCommit
    );
    let replay = d
        .executor
        .prepare_initial_catalog(catalog.operation_id())
        .unwrap();
    assert!(matches!(
        d.executor
            .publish_admission(
                replay.operation_id(),
                replay.reference().selector(),
                &d.objects[replay.reference().selector()]
            )
            .unwrap(),
        AdmissionPublication::HistoricalCommit
    ));
    let reads = d.executor.observe_pending(d.flow_id).unwrap();
    let actual = reads
        .objects()
        .into_iter()
        .map(|r| (r.selector().into(), d.objects[r.selector()].clone()))
        .collect();
    error(
        d.executor.materialize_pending(reads, &actual),
        StoreError::TerminalState,
    );
}

#[test]
fn bootstrap_retry_is_idempotent_and_never_resets_initialized_catalog() {
    let mut d = Driver::new("bootstrap");
    let p = d.bootstrap();
    d.reopen();
    let retry = d
        .executor
        .prepare_initial_catalog(p.operation_id())
        .unwrap();
    assert_eq!(retry.reference(), p.reference());
    assert_eq!(
        retry.bytes_for_immutable_store(),
        p.bytes_for_immutable_store()
    );
    assert!(matches!(
        d.executor
            .publish_admission(
                p.operation_id(),
                p.reference().selector(),
                &d.objects[p.reference().selector()]
            )
            .unwrap(),
        AdmissionPublication::Committed(_)
    ));
    let id = d.id();
    error(
        d.executor.prepare_initial_catalog(id),
        StoreError::AlreadyExists,
    );
    let mut flow = d.fresh_flow();
    let e = flow
        .send_code("fixture@example.invalid", AuthMode::SignIn, 1)
        .unwrap();
    assert!(matches!(
        d.persist(&mut flow, e),
        DurableFlowEffect::Request(_)
    ));
}

#[test]
fn safe_pending_restore_claim_is_committed_before_continuation() {
    let mut d = Driver::new("restore");
    d.bootstrap();
    let mut flow = d.fresh_flow();
    let e = flow
        .send_code("fixture@example.invalid", AuthMode::SignIn, 1)
        .unwrap();
    let r = request(d.persist(&mut flow, e));
    let e = flow.receive(r.ticket, ok(), br#"{"ttl":300}"#, 2).unwrap();
    d.persist(&mut flow, e);
    drop(flow);
    d.reopen();
    let snapshot = d.snapshot();
    let (mut flow, e) = d
        .executor
        .restore_pending(
            &snapshot,
            [10; 16],
            8,
            TrustedBootClock {
                boot_id: [9; 16],
                now_ms: 3,
            },
        )
        .unwrap();
    assert!(matches!(e, DurableFlowEffect::PersistPending(_)));
    assert!(matches!(
        d.persist(&mut flow, e),
        DurableFlowEffect::Restored(_)
    ));
    let e = flow.verify_code("001234", None, None, 4).unwrap();
    assert!(matches!(
        d.persist(&mut flow, e),
        DurableFlowEffect::Request(_)
    ));
}

#[test]
fn interrupted_mutation_never_replays_request_after_process_restore() {
    let mut d = Driver::new("unknown-http");
    d.bootstrap();
    let mut flow = d.fresh_flow();
    let e = flow
        .send_code("fixture@example.invalid", AuthMode::SignIn, 1)
        .unwrap();
    let _lost_request = request(d.persist(&mut flow, e));
    drop(flow);
    d.reopen();
    let snapshot = d.snapshot();
    let (_, effect) = d
        .executor
        .restore_pending(
            &snapshot,
            [10; 16],
            8,
            TrustedBootClock {
                boot_id: [9; 16],
                now_ms: 3,
            },
        )
        .unwrap();
    assert!(matches!(effect, DurableFlowEffect::RecoveryOnly(_)));
}

#[test]
fn adoption_first_journal_claim_fences_previously_prepared_preauth_claim() {
    let mut d = Driver::new("handoff-race");
    d.bootstrap();
    let (flow, ticket) = d.candidate();
    let before = d.snapshot();
    let (restored, claim) = d
        .executor
        .restore_pending(
            &before,
            [10; 16],
            8,
            TrustedBootClock {
                boot_id: [9; 16],
                now_ms: 6,
            },
        )
        .unwrap();
    assert!(matches!(claim, DurableFlowEffect::PersistPending(_)));
    let id = d.id();
    let old = d.executor.prepare_pending(&restored, &before, id).unwrap();
    let scope = Scope::for_candidate(&flow, ticket, [5; 16]).unwrap();
    d.executor.register_scope(&scope).unwrap();
    let snapshot = d.adoption_snapshot(&scope);
    let (_, effect) =
        Lifecycle::begin_from_executor(flow, ticket, [5; 16], &snapshot, true).unwrap();
    let Outcome::Persist(w) = effect else {
        panic!()
    };
    let id = d.id();
    let p = d.executor.prepare(&w, &snapshot, id).unwrap();
    d.add(&p);
    d.executor
        .publish_put(
            &p,
            p.reference().selector(),
            &d.objects[p.reference().selector()],
        )
        .unwrap();
    d.add(&old);
    error(
        d.executor.publish_admission(
            old.operation_id(),
            old.reference().selector(),
            &d.objects[old.reference().selector()],
        ),
        StoreError::Stale,
    );
}

#[test]
fn catalog_object_missing_or_corrupt_does_not_bootstrap_a_replacement() {
    let mut d = Driver::new("missing");
    let p = d.bootstrap();
    let reads = d.executor.observe_pending(d.flow_id).unwrap();
    let mut actual: BTreeMap<_, _> = reads
        .objects()
        .into_iter()
        .map(|r| (r.selector().into(), d.objects[r.selector()].clone()))
        .collect();
    actual.insert(p.reference().selector().into(), b"damaged".to_vec());
    error(
        d.executor.materialize_pending(reads, &actual),
        StoreError::Corrupt,
    );
    let id = d.id();
    error(
        d.executor.prepare_initial_catalog(id),
        StoreError::AlreadyExists,
    );
}

#[test]
fn two_independent_sqlite_connections_have_exactly_one_head_winner() {
    let mut d = Driver::new("concurrent-heads");
    d.bootstrap();
    let (flow, ticket) = d.candidate();
    let scope = Scope::for_candidate(&flow, ticket, [5; 16]).unwrap();
    d.executor.register_scope(&scope).unwrap();
    let snapshot = d.adoption_snapshot(&scope);
    let (mut owner, mut effect) =
        Lifecycle::begin_from_executor(flow, ticket, [5; 16], &snapshot, true).unwrap();
    for _ in 0..3 {
        let Outcome::Persist(w) = effect else {
            panic!()
        };
        let snapshot = d.adoption_snapshot(&scope);
        let id = d.id();
        let p = d.executor.prepare(&w, &snapshot, id).unwrap();
        d.add(&p);
        let Publication::Committed(receipt) = d
            .executor
            .publish_put(
                &p,
                p.reference().selector(),
                &d.objects[p.reference().selector()],
            )
            .unwrap()
        else {
            panic!()
        };
        effect = owner
            .acknowledge_committed(&receipt, &d.adoption_snapshot(&scope))
            .unwrap();
    }
    let Outcome::Persist(w) = effect else {
        panic!()
    };
    let before = d.adoption_snapshot(&scope);
    let id = d.id();
    let account = d.executor.prepare(&w, &before, id).unwrap();
    let (_, cancel) = owner
        .begin_cancel_from_executor(&before, [40; 16], 8, 100)
        .unwrap();
    let Outcome::Persist(w) = cancel else {
        panic!()
    };
    let id = d.id();
    let cancel = d.executor.prepare(&w, &before, id).unwrap();
    d.add(&account);
    d.add(&cancel);
    let gate = std::sync::Arc::new(std::sync::Barrier::new(3));
    let mut threads = Vec::new();
    for p in [&account, &cancel] {
        let mut executor =
            Executor::open_existing(&d.directory.join("auth.sqlite"), [3; 32]).unwrap();
        let operation = p.operation_id();
        let selector = p.reference().selector().to_owned();
        let actual = d.objects[&selector].clone();
        let gate = gate.clone();
        threads.push(std::thread::spawn(move || {
            gate.wait();
            executor.publish(operation, &selector, &actual)
        }));
    }
    gate.wait();
    let results = threads
        .into_iter()
        .map(|t| t.join().unwrap())
        .collect::<Vec<_>>();
    assert_eq!(
        results
            .iter()
            .filter(|r| matches!(r, Ok(Publication::Committed(_))))
            .count(),
        1,
        "competing publications returned {results:?}"
    );
    assert_eq!(
        results
            .iter()
            .filter(|r| matches!(r, Err(StoreError::Busy | StoreError::Stale)))
            .count(),
        1
    );
    let outcomes = [&account, &cancel].map(|p| {
        d.executor.publish(
            p.operation_id(),
            p.reference().selector(),
            &d.objects[p.reference().selector()],
        )
    });
    assert_eq!(
        outcomes
            .iter()
            .filter(|r| matches!(r, Ok(Publication::Committed(_))))
            .count(),
        1
    );
    assert_eq!(
        outcomes
            .iter()
            .filter(|r| matches!(r, Err(StoreError::Stale)))
            .count(),
        1
    );
}

#[test]
fn concurrent_catalog_preparations_recover_the_single_canonical_operation() {
    let mut d = Driver::new("concurrent-bootstrap");
    let gate = std::sync::Arc::new(std::sync::Barrier::new(3));
    let mut threads = Vec::new();
    for id in [[50; 16], [51; 16]] {
        let mut executor =
            Executor::open_existing(&d.directory.join("auth.sqlite"), [3; 32]).unwrap();
        let gate = gate.clone();
        threads.push(std::thread::spawn(move || {
            gate.wait();
            executor.prepare_initial_catalog(id)
        }));
    }
    gate.wait();
    let results = threads
        .into_iter()
        .map(|t| t.join().unwrap())
        .collect::<Vec<_>>();
    assert_eq!(results.iter().filter(|r| r.is_ok()).count(), 1);
    assert_eq!(
        results
            .iter()
            .filter(|r| matches!(r, Err(StoreError::Busy | StoreError::Conflict)))
            .count(),
        1
    );
    let p = d.executor.recover_initial_catalog().unwrap().unwrap();
    d.add(&p);
    let AdmissionPublication::Committed(receipt) = d
        .executor
        .publish_admission(
            p.operation_id(),
            p.reference().selector(),
            &d.objects[p.reference().selector()],
        )
        .unwrap()
    else {
        panic!()
    };
    assert_eq!(receipt.commit_sequence(), 1);
    d.executor.register_pending(d.flow_id).unwrap();
    d.snapshot();
}
