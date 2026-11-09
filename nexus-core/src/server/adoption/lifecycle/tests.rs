use super::super::tests::{ACCOUNT, OLD_ACCOUNT, SECOND_ACCOUNT, base_catalog, candidate};
use super::*;

fn begin() -> (Lifecycle, Outcome, Observation) {
    let (flow, ticket, actual) = candidate();
    let (owner, effect) = Lifecycle::begin(flow, ticket, [5; 16], actual.clone(), true).unwrap();
    (owner, effect, actual)
}
fn write(effect: Outcome) -> ScopedWrite {
    match effect {
        Outcome::Persist(w) => *w,
        _ => panic!("expected write"),
    }
}
fn apply(actual: &mut Observation, w: &ScopedWrite) {
    w.write.verify_before_store(actual).unwrap();
    *actual = actual.with(w.write.store, w.write.bytes.clone());
    w.write.verify_readback(actual).unwrap();
}
fn step(owner: &mut Lifecycle, effect: Outcome, actual: &mut Observation) -> Outcome {
    let w = write(effect);
    apply(actual, &w);
    owner.acknowledge(w.write.id(), actual.clone()).unwrap()
}
fn finish(owner: &mut Lifecycle, mut effect: Outcome, actual: &mut Observation) -> Outcome {
    for _ in 0..30 {
        if matches!(effect, Outcome::Persist(_)) {
            effect = step(owner, effect, actual)
        } else {
            return effect;
        }
    }
    panic!("unbounded persistence cycle")
}
fn at_boundary(boundary: usize) -> (Lifecycle, Outcome, Observation) {
    let (mut owner, mut effect, mut actual) = begin();
    for _ in 0..boundary {
        effect = step(&mut owner, effect, &mut actual);
    }
    (owner, effect, actual)
}
fn assert_error<T>(value: Result<T, Error>, expected: Error) {
    match value {
        Ok(_) => panic!("unexpected success"),
        Err(error) => assert_eq!(error, expected),
    }
}
fn cancelled_finish(owner: &mut Lifecycle, effect: Outcome, actual: &mut Observation) {
    assert!(matches!(
        finish(owner, effect, actual),
        Outcome::Cancelled | Outcome::CancelledNonactivating
    ));
    assert_error(
        owner.activation_witness(actual),
        Error::CancellationSettlementRequired,
    );
    let compact = Compact::decode(actual.journal.as_deref().unwrap(), [1; 16], [5; 16]).unwrap();
    assert_eq!(compact.completion, Completion::Cancelled);
    let terminal = String::from_utf8(actual.journal.clone().unwrap()).unwrap();
    for secret in [
        "synthetic-access",
        "synthetic-refresh",
        "fixture@example.invalid",
        "Private Fixture",
        "Local only",
        "001234",
    ] {
        assert!(!terminal.contains(secret));
    }
    let catalog = Catalog::decode(&actual.catalog).unwrap();
    assert!(!catalog.entries.iter().any(|e| e.account_id == ACCOUNT));
    assert!(catalog.reservation.is_none());
    if let Some(bytes) = &actual.account {
        let record =
            VaultRecord::decode_bound(bytes, &AccountId::parse(ACCOUNT).unwrap(), 2).unwrap();
        assert_eq!(record.state(), VaultState::Revoked);
    }
    assert!(matches!(
        read_pending(
            actual.pending.as_deref().unwrap(),
            [1; 16],
            compact.pending_revision
        )
        .unwrap(),
        PendingDisposition::Cancelled
    ));
}

#[test]
fn normal_path_requires_nonsecret_compaction_before_any_activation() {
    let (mut owner, mut effect, mut actual) = begin();
    for _ in 0..10 {
        assert!(owner.activation_witness(&actual).is_err());
        effect = step(&mut owner, effect, &mut actual);
    }
    let w = write(effect);
    assert_eq!(w.write.store, Store::Journal);
    assert_eq!(w.scope.service(), JOURNAL_NS);
    assert!(
        String::from_utf8(actual.journal.clone().unwrap())
            .unwrap()
            .contains("115,121,110,116,104,101,116,105,99")
    ); // prior secure source contains token bytes
    assert_error(owner.activation_witness(&actual), Error::Busy);
    owner.failed(w.write.id(), Failure::OutcomeUnknown).unwrap();
    owner
        .failed(w.write.id(), Failure::DefinitelyNotWritten)
        .unwrap();
    assert_error(
        owner.acknowledge(w.write.id(), actual.clone()),
        Error::StaleWitness,
    );
    apply(&mut actual, &w);
    assert!(matches!(
        owner.acknowledge(w.write.id(), actual.clone()).unwrap(),
        Outcome::CompletedNonactivating
    ));
    let compact = Compact::decode(actual.journal.as_deref().unwrap(), [1; 16], [5; 16]).unwrap();
    assert_eq!(compact.completion, Completion::Adopted);
    let bytes = actual.journal.as_deref().unwrap();
    for secret in ["synthetic-access", "synthetic-refresh", "001234"] {
        assert!(!String::from_utf8_lossy(bytes).contains(secret));
    }
    let value: serde_json::Value = serde_json::from_slice(bytes).unwrap();
    assert!(value.get("payload").is_none());
    assert!(value.get("source_pending").is_none());
    assert!(value.get("account_bytes").is_none());
    let witness = owner.activation_witness(&actual).unwrap();
    witness.verify_for_presentation(&actual).unwrap();
    assert_eq!(witness.account_id().as_str(), ACCOUNT);
    assert_error(owner.activation_witness(&actual), Error::AlreadyConsumed);
    assert_error(
        owner.acknowledge(w.write.id(), actual.clone()),
        Error::AlreadyConsumed,
    );
    let (mut recovered, outcome) =
        Lifecycle::restore(actual.clone(), [1; 16], [5; 16], [8; 32], 9).unwrap();
    assert!(matches!(outcome, Outcome::CompletedNonactivating));
    assert_error(
        recovered.activation_witness(&actual),
        Error::AlreadyConsumed,
    );
}

#[test]
fn cancellation_at_every_adoption_boundary_settles_old_write_and_revokes_only_if_installed() {
    for boundary in 0..11 {
        for old_committed in [false, true] {
            let (owner, old_effect, mut actual) = at_boundary(boundary);
            let old = write(old_effect);
            if old_committed {
                apply(&mut actual, &old);
            }
            let had_account = actual.account.is_some();
            let (mut cancelling, effect) = owner
                .begin_cancel(actual.clone(), [40; 16], 8, 100)
                .unwrap();
            let intent = write(effect);
            assert_eq!(intent.write.store, Store::Journal);
            // Missing without the guarded intent is not a cancellation receipt.
            assert!(cancelling.activation_witness(&actual).is_err());
            apply(&mut actual, &intent);
            assert_error(old.write.verify_before_store(&actual), Error::StaleWitness);
            assert_error(
                cancelling.acknowledge(old.write.id(), actual.clone()),
                Error::WrongBinding,
            );
            let next = cancelling
                .acknowledge(intent.write.id(), actual.clone())
                .unwrap();
            cancelled_finish(&mut cancelling, next, &mut actual);
            assert_eq!(actual.account.is_some(), had_account);
            let catalog = Catalog::decode(&actual.catalog).unwrap();
            assert_eq!(catalog.active_account.as_deref(), Some(OLD_ACCOUNT));
            assert_eq!(catalog.entries, base_catalog().entries);
        }
    }
}

#[test]
fn old_account_write_wins_unknown_intent_race_then_new_intent_revokes_exact_successor() {
    let (owner, old_effect, mut actual) = at_boundary(3);
    let old = write(old_effect);
    assert_eq!(old.write.store, Store::Account);
    let (mut cancelling, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    let losing_intent = write(effect);
    cancelling
        .failed(losing_intent.write.id(), Failure::OutcomeUnknown)
        .unwrap();
    apply(&mut actual, &old);
    assert_error(
        losing_intent.write.verify_before_store(&actual),
        Error::StaleWitness,
    );
    let (mut cancelling, effect) = cancelling.reconcile_cancel_start(actual.clone()).unwrap();
    let winning_intent = write(effect);
    assert_ne!(winning_intent.write.id(), losing_intent.write.id());
    apply(&mut actual, &winning_intent);
    assert_error(
        losing_intent.write.verify_before_store(&actual),
        Error::StaleWitness,
    );
    assert_error(
        cancelling.acknowledge(losing_intent.write.id(), actual.clone()),
        Error::WrongBinding,
    );
    let effect = cancelling
        .acknowledge(winning_intent.write.id(), actual.clone())
        .unwrap();
    assert_eq!(
        write(cancelling.retry().unwrap()).write.store,
        Store::Account
    );
    cancelled_finish(&mut cancelling, effect, &mut actual);
}

#[test]
fn initial_old_journal_wins_race_and_cancel_rebases_without_revision_reset() {
    let (owner, old_effect, mut actual) = begin();
    let old = write(old_effect);
    let (cancelling, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    let losing = write(effect);
    apply(&mut actual, &old);
    let (mut cancelling, effect) = cancelling.reconcile_cancel_start(actual.clone()).unwrap();
    let winner = write(effect);
    assert_eq!(losing.write.revision, 1);
    assert_eq!(winner.write.expected_revision, 1);
    assert_eq!(winner.write.revision, 2);
    apply(&mut actual, &winner);
    assert_error(
        losing.write.verify_before_store(&actual),
        Error::StaleWitness,
    );
    let next = cancelling
        .acknowledge(winner.write.id(), actual.clone())
        .unwrap();
    cancelled_finish(&mut cancelling, next, &mut actual);
}

#[test]
fn unknown_intent_readback_reconciles_exact_match_and_never_replays_old_adoption_write() {
    let (owner, old_effect, mut actual) = at_boundary(3);
    let old = write(old_effect);
    let (mut cancelling, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    let intent = write(effect);
    cancelling
        .failed(intent.write.id(), Failure::OutcomeUnknown)
        .unwrap();
    apply(&mut actual, &intent);
    let (mut cancelling, next) = cancelling.reconcile_cancel_start(actual.clone()).unwrap();
    assert_error(old.write.verify_before_store(&actual), Error::StaleWitness);
    // Account was still missing when the persisted intent fenced the old writer.
    cancelled_finish(&mut cancelling, next, &mut actual);
    assert!(actual.account.is_none());
}

#[test]
fn cancel_restore_at_every_committed_intent_boundary_preserves_exact_revoke_payload() {
    for has_account in [false, true] {
        let (owner, _, original) = at_boundary(if has_account { 4 } else { 3 });
        let (mut cancelling, mut effect, mut actual) = {
            let actual = original.clone();
            let (c, e) = owner
                .begin_cancel(actual.clone(), [40; 16], 8, 100)
                .unwrap();
            (c, e, actual)
        };
        effect = step(&mut cancelling, effect, &mut actual); // first intent is durable
        let mut snapshots = vec![];
        for _ in 0..15 {
            let Outcome::Persist(w) = effect else { break };
            snapshots.push(actual.clone());
            apply(&mut actual, &w);
            snapshots.push(actual.clone());
            effect = cancelling
                .acknowledge(w.write.id(), actual.clone())
                .unwrap();
        }
        assert!(matches!(effect, Outcome::Cancelled));
        for mut snapshot in snapshots {
            let (mut restored, effect) =
                Lifecycle::restore(snapshot.clone(), [1; 16], [5; 16], [80; 32], 9).unwrap();
            cancelled_finish(&mut restored, effect, &mut snapshot);
            assert_eq!(snapshot.account.is_some(), has_account);
        }
    }
}

#[test]
fn fresh_cancel_claim_invalidates_old_revocation_and_keeps_exact_vault_payload() {
    let (owner, _, mut actual) = at_boundary(4);
    let (mut cancelling, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    let effect = step(&mut cancelling, effect, &mut actual);
    let old = write(effect);
    assert_eq!(old.write.store, Store::Account);
    let (mut restored, claim) =
        Lifecycle::restore(actual.clone(), [1; 16], [5; 16], [80; 32], 9).unwrap();
    let new = write(step(&mut restored, claim, &mut actual));
    assert_eq!(new.write.store, Store::Account);
    assert_eq!(new.write.bytes, old.write.bytes);
    assert_ne!(new.write.id, old.write.id);
    assert_error(old.write.verify_before_store(&actual), Error::StaleWitness);
    apply(&mut actual, &new);
    let effect = restored
        .acknowledge(new.write.id(), actual.clone())
        .unwrap();
    cancelled_finish(&mut restored, effect, &mut actual);
}

#[test]
fn cancel_after_a_new_user_switch_preserves_pointer_generation_and_other_entries() {
    let (owner, _, mut actual) = at_boundary(8);
    let switched = Catalog::decode(&actual.catalog)
        .unwrap()
        .selecting(OLD_ACCOUNT)
        .unwrap();
    actual.catalog = switched.encode().unwrap();
    let expected_generation = switched.switch_generation;
    let (mut cancelling, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    cancelled_finish(&mut cancelling, effect, &mut actual);
    let catalog = Catalog::decode(&actual.catalog).unwrap();
    assert_eq!(catalog.active_account, switched.active_account);
    assert_eq!(catalog.switch_generation, expected_generation);
    assert_eq!(catalog.entries, base_catalog().entries);
}

#[test]
fn newer_explicit_selection_of_target_requires_session_settlement_and_stops_owner() {
    let (owner, old_effect, mut actual) = at_boundary(8);
    let old = write(old_effect);
    let catalog = Catalog::decode(&actual.catalog)
        .unwrap()
        .selecting(OLD_ACCOUNT)
        .unwrap()
        .selecting(ACCOUNT)
        .unwrap();
    actual.catalog = catalog.encode().unwrap();
    let (mut stopped, error) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap_err();
    assert_eq!(error, Error::CancellationSettlementRequired);
    assert_error(
        stopped.activation_witness(&actual),
        Error::CancellationSettlementRequired,
    );
    assert_error(stopped.retry(), Error::CancellationSettlementRequired);
    assert_error(
        stopped.acknowledge(old.write.id(), actual),
        Error::CancellationSettlementRequired,
    );
}

#[test]
fn missing_after_confirmed_account_write_is_not_revocation_or_cancellation_proof() {
    let (owner, _, mut actual) = at_boundary(4);
    actual.account = None;
    let (_, error) = owner.begin_cancel(actual, [40; 16], 8, 100).unwrap_err();
    assert_eq!(error, Error::ExistingAccountSettlementRequired);
}

#[test]
fn different_ready_rotation_or_foreign_revocation_is_preserved_without_overwrite() {
    let (owner, _, mut actual) = at_boundary(4);
    let mut session = DurableAuthSession::restore(
        AccountId::parse(ACCOUNT).unwrap(),
        1,
        8,
        [70; 16],
        actual.account.as_deref().unwrap(),
        10,
    )
    .unwrap();
    let DurableSessionEffect::Persist(rotation) = session.begin_refresh(11).unwrap() else {
        panic!()
    };
    actual.account = Some(rotation.record.encode_for_vault().unwrap());
    let (_, error) = owner.begin_cancel(actual, [40; 16], 8, 100).unwrap_err();
    assert_eq!(error, Error::ExistingAccountSettlementRequired);
}

#[test]
fn exact_four_scope_readback_rejects_same_revision_foreign_revocation() {
    let (owner, _, mut actual) = at_boundary(4);
    let original = actual.account.clone().unwrap();
    let (mut cancelling, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    let w = write(step(&mut cancelling, effect, &mut actual));
    assert_eq!(w.write.store, Store::Account);
    let mut foreign = DurableAuthSession::restore(
        AccountId::parse(ACCOUNT).unwrap(),
        1,
        8,
        [71; 16],
        &original,
        100,
    )
    .unwrap();
    let DurableSessionEffect::Persist(foreign) = foreign.begin_local_revoke(100).unwrap() else {
        panic!()
    };
    let wrong = actual.with(Store::Account, foreign.record.encode_for_vault().unwrap());
    assert_error(
        cancelling.acknowledge(w.write.id(), wrong),
        Error::StaleWitness,
    );
    apply(&mut actual, &w);
    let next = cancelling
        .acknowledge(w.write.id(), actual.clone())
        .unwrap();
    cancelled_finish(&mut cancelling, next, &mut actual);
}

#[test]
fn pending_dispatcher_keeps_v1_active_and_v2_terminal_out_of_auth_restore() {
    let (_, _, original) = begin();
    let header: serde_json::Value =
        serde_json::from_slice(original.pending.as_deref().unwrap()).unwrap();
    let revision = header["revision"].as_u64().unwrap();
    assert!(matches!(
        read_pending(original.pending.as_deref().unwrap(), [1; 16], revision).unwrap(),
        PendingDisposition::Active(_)
    ));
    let (mut owner, effect, mut actual) = begin();
    finish(&mut owner, effect, &mut actual);
    let compact = Compact::decode(actual.journal.as_deref().unwrap(), [1; 16], [5; 16]).unwrap();
    assert!(matches!(
        read_pending(
            actual.pending.as_deref().unwrap(),
            [1; 16],
            compact.pending_revision
        )
        .unwrap(),
        PendingDisposition::Adopted
    ));
    assert!(
        PendingRecord::decode_bound(
            actual.pending.as_deref().unwrap(),
            PendingFlowId::new([1; 16]).unwrap(),
            compact.pending_revision
        )
        .is_err()
    );
    assert_error(
        read_pending(
            actual.pending.as_deref().unwrap(),
            [2; 16],
            compact.pending_revision,
        ),
        Error::WrongBinding,
    );
    let mut unknown: serde_json::Value =
        serde_json::from_slice(actual.pending.as_deref().unwrap()).unwrap();
    unknown["version"] = serde_json::json!(3);
    assert_error(
        read_pending(
            &serde_json::to_vec(&unknown).unwrap(),
            [1; 16],
            compact.pending_revision,
        ),
        Error::MigrationRequired,
    );
    let duplicate = String::from_utf8(actual.pending.clone().unwrap())
        .unwrap()
        .replacen("{", "{\"version\":2,", 1);
    assert!(read_pending(duplicate.as_bytes(), [1; 16], compact.pending_revision).is_err());
}

#[test]
fn scoped_descriptors_and_redacted_diagnostics_bind_actual_store_identity() {
    let (mut owner, mut effect, mut actual) = begin();
    while let Outcome::Persist(ref w) = effect {
        assert_eq!(w.scope.account_id().as_str(), ACCOUNT);
        assert_eq!(w.scope.flow_id(), [1; 16]);
        assert_eq!(w.scope.adoption_id(), [5; 16]);
        assert_eq!(w.scope.server(), REST_BASE_URL);
        assert_eq!(w.scope.contract(), CONTRACT_ID);
        assert_eq!(w.scope.store(), w.write.store);
        let debug = format!("{owner:?} {effect:?}");
        for sensitive in [
            ACCOUNT,
            OLD_ACCOUNT,
            "synthetic-access",
            "synthetic-refresh",
            "Private Fixture",
        ] {
            assert!(!debug.contains(sensitive));
        }
        effect = step(&mut owner, effect, &mut actual);
    }
}

#[test]
fn unrelated_catalog_entry_is_retained_during_own_cancellation() {
    let (owner, _, mut actual) = at_boundary(4);
    let mut catalog = Catalog::decode(&actual.catalog).unwrap();
    catalog.entries.push(CatalogEntry {
        account_id: SECOND_ACCOUNT.into(),
        credential_revision: 11,
        credential_write_id: "d".repeat(64),
    });
    catalog.revision += 1;
    actual.catalog = catalog.encode().unwrap();
    let (mut cancelling, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    cancelled_finish(&mut cancelling, effect, &mut actual);
    assert_eq!(
        Catalog::decode(&actual.catalog).unwrap().entries,
        catalog.entries
    );
}

#[test]
fn repeated_cancel_does_not_change_identity_or_block_exact_completion() {
    let (owner, _, mut actual) = at_boundary(4);
    let (mut owner, mut effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    for _ in 0..20 {
        let Outcome::Persist(w) = effect else { break };
        let (again, retry) = owner
            .begin_cancel(actual.clone(), [41; 16], 99, 999)
            .unwrap();
        owner = again;
        let retried = write(retry);
        assert_eq!(retried.write.id, w.write.id);
        assert_eq!(retried.write.bytes, w.write.bytes);
        effect = step(&mut owner, Outcome::Persist(Box::new(retried)), &mut actual);
    }
    assert!(matches!(effect, Outcome::Cancelled));
    let (mut owner, outcome) = owner
        .begin_cancel(actual.clone(), [42; 16], 100, 1000)
        .unwrap();
    assert!(matches!(outcome, Outcome::CancelledNonactivating));
    assert_error(
        owner.activation_witness(&actual),
        Error::CancellationSettlementRequired,
    );
}

#[test]
fn user_switch_during_durable_cancel_rebases_catalog_only_at_every_stage() {
    for boundary in 1..9 {
        let (owner, _, mut actual) = at_boundary(8);
        let (mut owner, mut effect) = owner
            .begin_cancel(actual.clone(), [40; 16], 8, 100)
            .unwrap();
        for _ in 0..boundary {
            effect = step(&mut owner, effect, &mut actual);
        }
        let old = write(effect);
        let switched = Catalog::decode(&actual.catalog)
            .unwrap()
            .selecting(OLD_ACCOUNT)
            .unwrap();
        actual.catalog = switched.encode().unwrap();
        let original_account = actual.account.clone();
        let original_pending = actual.pending.clone();
        assert_error(old.write.verify_before_store(&actual), Error::StaleWitness);
        let (mut restored, next) =
            Lifecycle::restore(actual.clone(), [1; 16], [5; 16], [80; 32], 9).unwrap();
        let claim = write(next);
        apply(&mut actual, &claim);
        assert_error(old.write.verify_before_store(&actual), Error::StaleWitness);
        let next = restored
            .acknowledge(claim.write.id(), actual.clone())
            .unwrap();
        // Claim itself only changes journal metadata and its catalog continuation.
        assert_eq!(actual.account, original_account);
        assert_eq!(actual.pending, original_pending);
        cancelled_finish(&mut restored, next, &mut actual);
        let final_catalog = Catalog::decode(&actual.catalog).unwrap();
        assert_eq!(final_catalog.active_account, switched.active_account);
        assert_eq!(final_catalog.switch_generation, switched.switch_generation);
    }
}

#[test]
fn cancelled_terminal_restore_never_logs_out_a_newer_account_session() {
    let (owner, _, mut actual) = at_boundary(4);
    let (mut owner, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    cancelled_finish(&mut owner, effect, &mut actual);
    let mut catalog = Catalog::decode(&actual.catalog).unwrap();
    catalog.entries.push(CatalogEntry {
        account_id: SECOND_ACCOUNT.into(),
        credential_revision: 3,
        credential_write_id: "e".repeat(64),
    });
    catalog = catalog.selecting(SECOND_ACCOUNT).unwrap();
    actual.catalog = catalog.encode().unwrap();
    let before = actual.clone();
    let (mut restored, outcome) =
        Lifecycle::restore(actual.clone(), [1; 16], [5; 16], [80; 32], 9).unwrap();
    assert!(matches!(outcome, Outcome::CancelledNonactivating));
    assert_error(restored.retry(), Error::Busy);
    assert_error(
        restored.activation_witness(&actual),
        Error::CancellationSettlementRequired,
    );
    assert_eq!(actual, before);
}

#[test]
fn fixed_storage_keys_share_account_and_catalog_but_not_flows_or_services() {
    let (_, effect, _) = begin();
    let w = write(effect);
    let mut a = w.scope.clone();
    let mut b = a.clone();
    b.flow = [2; 16];
    b.adoption = [6; 16];
    for store in [
        Store::Account,
        Store::Catalog,
        Store::Pending,
        Store::Journal,
    ] {
        a.store = store;
        b.store = store;
        if matches!(store, Store::Account | Store::Catalog) {
            assert_eq!(a.storage_key(), b.storage_key());
        } else {
            assert_ne!(a.storage_key(), b.storage_key());
        }
    }
    b.flow = a.flow;
    b.adoption = [99; 16];
    a.store = Store::Journal;
    b.store = Store::Journal;
    assert_eq!(a.storage_key(), b.storage_key());
    a.store = Store::Account;
    assert_eq!(
        a.storage_key(),
        digest(format!("{}\0{}", REST_BASE_URL, ACCOUNT).as_bytes())
    );
    assert_eq!(a.service(), "chat.nexus.rust-auth.vault.v1");
    a.store = Store::Pending;
    let mut bytes = format!(
        "chat.nexus.pending-auth.v1\0{}\0{}\0",
        REST_BASE_URL, CONTRACT_ID
    )
    .into_bytes();
    bytes.extend_from_slice(&a.flow);
    assert_eq!(
        a.storage_key(),
        format!("pending-auth-v1:{}", digest(&bytes))
    );
}

#[test]
fn invalid_future_catalog_revision_or_switch_regression_cannot_start_or_restore_cancel() {
    let (owner, _, mut actual) = at_boundary(8);
    actual.catalog = base_catalog().encode().unwrap();
    assert_eq!(
        owner.begin_cancel(actual, [40; 16], 8, 100).unwrap_err().1,
        Error::ReconciliationRequired
    );
    let (owner, _, mut actual) = at_boundary(4);
    let (mut owner, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    let _next = step(&mut owner, effect, &mut actual);
    let mut forged = Catalog::decode(&actual.catalog).unwrap();
    forged.active_account = None;
    actual.catalog = forged.encode().unwrap();
    assert_error(
        Lifecycle::restore(actual, [1; 16], [5; 16], [80; 32], 9),
        Error::ReconciliationRequired,
    );
}

#[test]
fn corrupt_duplicate_cross_scope_and_oversized_cancel_journals_never_restore() {
    let (owner, _, mut actual) = at_boundary(4);
    let (mut owner, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    let _next = step(&mut owner, effect, &mut actual);
    let bytes = actual.journal.clone().unwrap();
    let duplicate = String::from_utf8(bytes.clone())
        .unwrap()
        .replacen("{", "{\"version\":2,", 1);
    let unknown = String::from_utf8(bytes.clone())
        .unwrap()
        .replacen("{", "{\"unknown\":true,", 1);
    for bad in [
        duplicate.into_bytes(),
        unknown.into_bytes(),
        b"{}".to_vec(),
        vec![b' '; MAX_BYTES + 1],
    ] {
        let mut snapshot = actual.clone();
        snapshot.journal = Some(bad);
        assert!(Lifecycle::restore(snapshot, [1; 16], [5; 16], [80; 32], 9).is_err());
    }
    assert_error(
        Lifecycle::restore(actual.clone(), [2; 16], [5; 16], [80; 32], 9),
        Error::WrongBinding,
    );
    assert_error(
        Lifecycle::restore(actual.clone(), [1; 16], [6; 16], [80; 32], 9),
        Error::WrongBinding,
    );
    let mut journal = CancelJournal::decode(&bytes).unwrap();
    journal.server = "https://other.invalid".into();
    actual.journal = Some(journal.seal().unwrap());
    assert_error(
        Lifecycle::restore(actual, [1; 16], [5; 16], [80; 32], 9),
        Error::WrongBinding,
    );
}

#[test]
fn late_cancel_receipt_or_newer_generation_cannot_reactivate_or_consume_next_write() {
    let (owner, _, mut actual) = at_boundary(4);
    let (mut owner, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    let old = write(effect);
    apply(&mut actual, &old);
    let next = owner.acknowledge(old.write.id(), actual.clone()).unwrap();
    assert_error(
        owner.acknowledge(old.write.id(), actual.clone()),
        Error::AlreadyConsumed,
    );
    let (mut restored, claim) =
        Lifecycle::restore(actual.clone(), [1; 16], [5; 16], [80; 32], 9).unwrap();
    let new = write(step(&mut restored, claim, &mut actual));
    assert_error(
        restored.acknowledge(old.write.id(), actual.clone()),
        Error::WrongBinding,
    );
    assert_error(
        write(next).write.verify_before_store(&actual),
        Error::StaleWitness,
    );
    apply(&mut actual, &new);
    let next = restored
        .acknowledge(new.write.id(), actual.clone())
        .unwrap();
    cancelled_finish(&mut restored, next, &mut actual);
}

#[test]
fn admitted_near_limit_profile_can_cancel_even_after_maximum_catalog_growth() {
    let (flow, ticket, pending) = crate::server::adoption::tests::candidate_custom(
        1,
        ACCOUNT,
        true,
        true,
        Some("z".repeat(125_700)),
    );
    let mut actual = Observation {
        journal: None,
        account: None,
        pending: Some(pending),
        catalog: base_catalog().encode().unwrap(),
    };
    let (owner, initial) = Lifecycle::begin(flow, ticket, [5; 16], actual.clone(), true).unwrap();
    assert!(write(initial).write.bytes.len() > 500_000);
    let mut grown = base_catalog();
    for index in 0..63 {
        grown.entries.push(CatalogEntry {
            account_id: format!("ffffffff-ffff-ffff-ffff-{:012x}", index),
            credential_revision: u64::MAX,
            credential_write_id: "f".repeat(64),
        });
    }
    grown.revision = 100;
    actual.catalog = grown.encode().unwrap();
    assert!(actual.catalog.len() < MAX_CATALOG_BYTES);
    assert_eq!(grown.entries.len(), 64);
    let (mut owner, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    let intent = write(effect);
    assert!(intent.write.bytes.len() < MAX_BYTES);
    let journal = CancelJournal::decode(&intent.write.bytes).unwrap();
    let serialized = serde_json::to_value(&journal.plan.source).unwrap();
    assert!(serialized.get("profile_bytes").is_none());
    assert!(serialized.get("before_catalog").is_none());
    cancelled_finish(&mut owner, Outcome::Persist(Box::new(intent)), &mut actual);
    assert_eq!(
        Catalog::decode(&actual.catalog).unwrap().entries,
        grown.entries
    );
}

#[test]
fn cancellation_capacity_is_reserved_before_any_adoption_effect_is_issued() {
    let (flow, ticket, pending) = crate::server::adoption::tests::candidate_with_token(
        1,
        ACCOUNT,
        true,
        true,
        None,
        Some("\"".repeat(16_384)),
    );
    let actual = Observation {
        journal: None,
        account: None,
        pending: Some(pending),
        catalog: base_catalog().encode().unwrap(),
    };
    let (returned, error) = Lifecycle::begin(flow, ticket, [5; 16], actual, true).unwrap_err();
    assert_eq!(error, Error::Oversized);
    assert_eq!(
        returned.stage(),
        crate::server::durable_flow::DurableFlowStage::AdoptionRequired
    );
}

#[test]
fn cancellation_restore_reserves_revision_capacity_and_never_issues_exhausting_claim() {
    let (owner, _, mut actual) = at_boundary(3);
    let (mut owner, effect) = owner
        .begin_cancel(actual.clone(), [40; 16], 8, 100)
        .unwrap();
    let _next = step(&mut owner, effect, &mut actual);
    let original = CancelJournal::decode(actual.journal.as_deref().unwrap()).unwrap();
    for revision in [u64::MAX, u64::MAX - 1, u64::MAX - 11] {
        let mut journal = original.clone();
        journal.revision = revision;
        let mut snapshot = actual.clone();
        snapshot.journal = Some(journal.seal().unwrap());
        assert_error(
            Lifecycle::restore(snapshot, [1; 16], [5; 16], [80; 32], 9),
            Error::Exhausted,
        );
    }
    let mut journal = original;
    journal.revision = u64::MAX - 12;
    actual.journal = Some(journal.seal().unwrap());
    let (mut owner, effect) =
        Lifecycle::restore(actual.clone(), [1; 16], [5; 16], [80; 32], 9).unwrap();
    cancelled_finish(&mut owner, effect, &mut actual);
}

#[test]
fn terminal_owner_keeps_only_fingerprint_and_no_observation_payload_after_completion() {
    let (mut owner, effect, mut actual) = begin();
    finish(&mut owner, effect, &mut actual);
    let Mode::Finished {
        observation_fingerprint: ref owned,
        ..
    } = owner.mode
    else {
        panic!()
    };
    assert_eq!(owned, &observation_fingerprint(&actual));
    owner.activation_witness(&actual).unwrap();
    let (restored, _) = Lifecycle::restore(actual.clone(), [1; 16], [5; 16], [80; 32], 9).unwrap();
    let Mode::Finished {
        observation_fingerprint: owned,
        ..
    } = restored.mode
    else {
        panic!()
    };
    assert_eq!(owned, observation_fingerprint(&actual));
}
