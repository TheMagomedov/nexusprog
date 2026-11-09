use super::*;
use crate::server::auth::{AuthMode, AuthRequest, ResponseMetadata};
use crate::server::durable_flow::{DurableFlowEffect, DurableFlowStage};
use crate::server::pending_flow::{PendingWrite, TrustedBootClock};
use serde_json::json;

pub(crate) const ACCOUNT: &str = "7ffb69b0-5f36-4a13-b71f-3ab1247890ef";
pub(crate) const OLD_ACCOUNT: &str = "6a486fcb-4ddd-4d70-b7c8-3ab1247890ef";
pub(crate) const SECOND_ACCOUNT: &str = "b0f9b515-195c-4255-bdb3-6e588536d5ff";

fn pending(effect: DurableFlowEffect) -> PendingWrite {
    match effect {
        DurableFlowEffect::PersistPending(w) => w,
        _ => panic!("expected pending write"),
    }
}
fn request(effect: DurableFlowEffect) -> AuthRequest {
    match effect {
        DurableFlowEffect::Request(r) => r,
        _ => panic!("expected request"),
    }
}
fn ack_pending(flow: &mut DurableAuthFlow, w: &PendingWrite) -> DurableFlowEffect {
    flow.pending_readback_committed(
        w.record().writer(),
        w.record().write_id(),
        &w.record().encode_for_vault().unwrap(),
    )
    .unwrap()
}
pub(crate) fn base_catalog() -> Catalog {
    let mut catalog = Catalog::explicit_empty();
    catalog.revision = 17;
    catalog.switch_generation = 4;
    catalog.entries.push(CatalogEntry {
        account_id: OLD_ACCOUNT.into(),
        credential_revision: 8,
        credential_write_id: "b".repeat(64),
    });
    catalog.active_account = Some(OLD_ACCOUNT.into());
    catalog
}
fn candidate_for(
    nonce: u8,
    account: &str,
    profile: bool,
) -> (DurableAuthFlow, RequestTicket, Vec<u8>) {
    candidate_custom(nonce, account, profile, true, None)
}
pub(crate) fn candidate_custom(
    nonce: u8,
    account: &str,
    profile: bool,
    ack_final: bool,
    bio: Option<String>,
) -> (DurableAuthFlow, RequestTicket, Vec<u8>) {
    candidate_with_token(nonce, account, profile, ack_final, bio, None)
}
pub(crate) fn candidate_with_token(
    nonce: u8,
    account: &str,
    profile: bool,
    ack_final: bool,
    bio: Option<String>,
    token: Option<String>,
) -> (DurableAuthFlow, RequestTicket, Vec<u8>) {
    let mut flow = DurableAuthFlow::new(
        PendingFlowId::new([nonce; 16]).unwrap(),
        [nonce + 1; 16],
        7,
        TrustedBootClock {
            boot_id: [9; 16],
            now_ms: 0,
        },
    )
    .unwrap();
    let w = pending(
        flow.send_code("fixture@example.invalid", AuthMode::SignIn, 1)
            .unwrap(),
    );
    let r = request(ack_pending(&mut flow, &w));
    let w = pending(
        flow.receive(
            r.ticket,
            ResponseMetadata::without_retry_after(200).unwrap(),
            br#"{"ttl":300}"#,
            2,
        )
        .unwrap(),
    );
    ack_pending(&mut flow, &w);
    let w = pending(flow.verify_code("001234", None, None, 3).unwrap());
    let r = request(ack_pending(&mut flow, &w));
    let token_response = if let Some(token) = token {
        serde_json::to_vec(&json!({"is_new":false,"access_token":token,"refresh_token":token}))
            .unwrap()
    } else {
        br#"{"is_new":false,"access_token":"synthetic-access","refresh_token":"synthetic-refresh"}"#
            .to_vec()
    };
    let w = pending(
        flow.receive(
            r.ticket,
            ResponseMetadata::without_retry_after(200).unwrap(),
            &token_response,
            4,
        )
        .unwrap(),
    );
    let r = request(ack_pending(&mut flow, &w));
    let mut body = json!({"id":account});
    if profile {
        body["display_name"] = json!("Private Fixture");
        body["avatar_url"] = json!("opaque-avatar");
        body["username"] = serde_json::Value::Null;
        body["is_online"] = json!(false);
        body["created_at"] = json!("2026-11-06T07:00:00-00:00");
        body["local_name"] = json!("Local only");
    }
    if let Some(bio) = bio {
        body["bio"] = json!(bio);
    }
    let w = pending(
        flow.receive(
            r.ticket,
            ResponseMetadata::without_retry_after(200).unwrap(),
            &serde_json::to_vec(&body).unwrap(),
            5,
        )
        .unwrap(),
    );
    let bytes = w.record().encode_for_vault().unwrap();
    if !ack_final {
        return (
            flow,
            RequestTicket {
                kind: RequestKind::PersistLogin,
                ..r.ticket
            },
            bytes,
        );
    }
    match ack_pending(&mut flow, &w) {
        DurableFlowEffect::AdoptionRequired {
            credentials_ticket, ..
        } => (flow, credentials_ticket, bytes),
        _ => panic!("expected owned adoption candidate"),
    }
}
pub(crate) fn candidate() -> (DurableAuthFlow, RequestTicket, Observation) {
    let (flow, ticket, bytes) = candidate_for(1, ACCOUNT, true);
    (
        flow,
        ticket,
        Observation {
            journal: None,
            account: None,
            pending: Some(bytes),
            catalog: base_catalog().encode().unwrap(),
        },
    )
}
fn begin() -> (Authority, Effect, Observation) {
    let (flow, ticket, actual) = candidate();
    let (authority, effect) =
        Authority::begin(flow, ticket, [5; 16], actual.clone(), true).unwrap();
    (authority, effect, actual)
}
fn write(effect: Effect) -> Write {
    match effect {
        Effect::Persist(w) => w,
        _ => panic!("expected write"),
    }
}
fn apply(actual: &mut Observation, w: &Write) {
    w.verify_before_store(actual).unwrap();
    *actual = actual.with(w.store, w.bytes.clone());
    w.verify_readback(actual).unwrap();
}
fn step(authority: &mut Authority, effect: Effect, actual: &mut Observation) -> Effect {
    let w = write(effect);
    apply(actual, &w);
    authority.acknowledge(w.id(), actual.clone()).unwrap()
}
fn finish(authority: &mut Authority, mut effect: Effect, actual: &mut Observation) -> usize {
    let mut count = 0;
    while let Effect::Persist(_) = effect {
        assert!(count < 30);
        effect = step(authority, effect, actual);
        count += 1;
    }
    assert!(matches!(effect, Effect::CompletedNonactivating));
    count
}
fn assert_error<T>(result: Result<T, Error>, expected: Error) {
    match result {
        Err(error) => assert_eq!(error, expected),
        Ok(_) => panic!("unexpected success"),
    }
}

#[test]
fn successful_adoption_waits_for_all_ten_writes_preserves_old_entry_and_activates_once() {
    let (mut authority, mut effect, mut actual) = begin();
    let old = base_catalog();
    let mut stores = vec![];
    while let Effect::Persist(ref w) = effect {
        stores.push(w.store);
        assert_error(authority.activation_witness(&actual), Error::Busy);
        let catalog = Catalog::decode(&actual.catalog).unwrap();
        assert_eq!(catalog.entries[0], old.entries[0]);
        if stores.len() <= 8 {
            assert_eq!(catalog.active_account, old.active_account);
        }
        effect = step(&mut authority, effect, &mut actual);
    }
    assert_eq!(
        stores,
        vec![
            Store::Journal,
            Store::Catalog,
            Store::Journal,
            Store::Account,
            Store::Journal,
            Store::Pending,
            Store::Journal,
            Store::Catalog,
            Store::Journal,
            Store::Journal
        ]
    );
    assert_eq!(authority.stage(), Stage::Complete);
    let catalog = Catalog::decode(&actual.catalog).unwrap();
    assert_eq!(catalog.entries.len(), 2);
    assert_eq!(catalog.entries[0], old.entries[0]);
    assert_eq!(catalog.active_account.as_deref(), Some(ACCOUNT));
    assert_eq!(catalog.revision, 19);
    assert_eq!(catalog.switch_generation, 5);
    let witness = authority.activation_witness(&actual).unwrap();
    assert_eq!(witness.catalog_revision, 19);
    assert_eq!(witness.switch_generation, 5);
    assert_error(authority.activation_witness(&actual), Error::Busy);
    let terminal = String::from_utf8(actual.pending.clone().unwrap()).unwrap();
    for value in [
        "synthetic-access",
        "synthetic-refresh",
        "fixture@example.invalid",
        "001234",
    ] {
        assert!(!terminal.contains(value));
    }
    assert!(
        PendingRecord::decode_bound(
            terminal.as_bytes(),
            PendingFlowId::new([1; 16]).unwrap(),
            authority.journal.payload.source_revision + 1
        )
        .is_err()
    );
}

#[test]
fn actual_durable_authority_rejects_idle_wrong_ticket_unacked_and_missing_profile() {
    let flow = DurableAuthFlow::new(
        PendingFlowId::new([1; 16]).unwrap(),
        [2; 16],
        7,
        TrustedBootClock {
            boot_id: [9; 16],
            now_ms: 0,
        },
    )
    .unwrap();
    let (_, ticket, actual) = candidate();
    let (returned, error) =
        Authority::begin(flow, ticket, [5; 16], actual.clone(), true).unwrap_err();
    assert_eq!(error, Error::WrongBinding);
    assert_eq!(
        returned.stage(),
        DurableFlowStage::Active(crate::server::auth::AuthStage::Idle)
    );
    let (flow, ticket, actual) = candidate();
    let (returned, error) = Authority::begin(
        flow,
        RequestTicket {
            sequence: ticket.sequence + 1,
            ..ticket
        },
        [5; 16],
        actual,
        true,
    )
    .unwrap_err();
    assert_eq!(error, Error::WrongBinding);
    assert_eq!(returned.stage(), DurableFlowStage::AdoptionRequired);
    let (flow, ticket, source) = candidate_custom(1, ACCOUNT, true, false, None);
    let actual = Observation {
        journal: None,
        account: None,
        pending: Some(source),
        catalog: base_catalog().encode().unwrap(),
    };
    let (returned, error) = Authority::begin(flow, ticket, [5; 16], actual, true).unwrap_err();
    assert_eq!(error, Error::WrongBinding);
    assert_eq!(returned.stage(), DurableFlowStage::AwaitingPendingWrite);
    let (flow, ticket, source) = candidate_for(1, ACCOUNT, false);
    let actual = Observation {
        journal: None,
        account: None,
        pending: Some(source),
        catalog: base_catalog().encode().unwrap(),
    };
    assert_eq!(
        Authority::begin(flow, ticket, [5; 16], actual, true)
            .unwrap_err()
            .1,
        Error::Corrupt
    );
}

#[test]
fn existing_credentials_corrupt_bytes_migration_or_catalog_entry_cannot_be_missing() {
    for kind in 0..5 {
        let (flow, ticket, mut actual) = candidate();
        let expected = match kind {
            0 => {
                actual.account = Some(b"existing-ready-or-corrupt-is-present".to_vec());
                Error::ExistingAccountSettlementRequired
            }
            1 => Error::MigrationRequired,
            2 => {
                actual.pending = None;
                Error::StaleWitness
            }
            3 => {
                actual.catalog = b"{}".to_vec();
                Error::Corrupt
            }
            4 => {
                let mut catalog = base_catalog();
                catalog.entries.push(CatalogEntry {
                    account_id: ACCOUNT.into(),
                    credential_revision: 1,
                    credential_write_id: "c".repeat(64),
                });
                actual.catalog = catalog.encode().unwrap();
                Error::ExistingAccountSettlementRequired
            }
            _ => unreachable!(),
        };
        let (returned, error) =
            Authority::begin(flow, ticket, [5; 16], actual, kind != 1).unwrap_err();
        assert_eq!(error, expected);
        assert_eq!(returned.stage(), DurableFlowStage::AdoptionRequired);
    }
}

#[test]
fn every_pre_and_post_store_crash_reconciles_without_http_or_duplicate_activation() {
    for boundary in 0..10 {
        for committed in [false, true] {
            let (mut authority, mut effect, mut actual) = begin();
            for _ in 0..boundary {
                effect = step(&mut authority, effect, &mut actual);
            }
            let w = write(effect);
            if committed {
                apply(&mut actual, &w);
            }
            if actual.journal.is_none() {
                assert_error(
                    Authority::restore(actual, [1; 16], [5; 16], [8; 32], 8),
                    Error::Unavailable,
                );
                continue;
            }
            let (mut recovered, next) =
                Authority::restore(actual.clone(), [1; 16], [5; 16], [8; 32], 8).unwrap();
            if matches!(next, Effect::CompletedNonactivating) {
                assert_error(recovered.activation_witness(&actual), Error::Busy);
            } else {
                finish(&mut recovered, next, &mut actual);
                recovered.activation_witness(&actual).unwrap();
                assert_error(recovered.activation_witness(&actual), Error::Busy);
            }
            let catalog = Catalog::decode(&actual.catalog).unwrap();
            assert_eq!(catalog.entries.len(), 2);
            assert_eq!(catalog.entries[0], base_catalog().entries[0]);
        }
    }
}

#[test]
fn wrong_receipt_and_any_changed_scope_never_advance() {
    let (mut authority, effect, actual) = begin();
    let w = write(effect);
    assert_error(
        authority.acknowledge("wrong", actual.clone()),
        Error::WrongBinding,
    );
    for store in [
        Store::Journal,
        Store::Account,
        Store::Pending,
        Store::Catalog,
    ] {
        let changed = actual.with(store, b"foreign".to_vec());
        assert_error(w.verify_before_store(&changed), Error::StaleWitness);
        let changed = actual
            .with(Store::Journal, w.bytes.clone())
            .with(store, b"foreign".to_vec());
        assert_error(authority.acknowledge(w.id(), changed), Error::StaleWitness);
        assert_eq!(authority.pending_write().unwrap().id(), w.id());
    }
}

#[test]
fn duplicate_or_late_ack_is_one_shot() {
    let (mut authority, effect, mut actual) = begin();
    let w = write(effect);
    apply(&mut actual, &w);
    let next = authority.acknowledge(w.id(), actual.clone()).unwrap();
    assert_error(
        authority.acknowledge(w.id(), actual.clone()),
        Error::AlreadyConsumed,
    );
    let next = step(&mut authority, next, &mut actual);
    assert_error(authority.acknowledge(w.id(), actual), Error::WrongBinding);
    assert_eq!(write(next).store, Store::Journal);
}

#[test]
fn unknown_cannot_be_downgraded_and_exact_retry_keeps_identity() {
    let (mut authority, effect, mut actual) = begin();
    let w = write(effect);
    authority.failed(w.id(), Failure::OutcomeUnknown).unwrap();
    authority
        .failed(w.id(), Failure::DefinitelyNotWritten)
        .unwrap();
    assert_eq!(authority.failure, Some(Failure::OutcomeUnknown));
    let retry = write(authority.retry().unwrap());
    assert_eq!(retry.id, w.id);
    assert_eq!(retry.bytes, w.bytes);
    assert_eq!(retry.before, w.before);
    assert_error(
        authority.acknowledge(w.id(), actual.clone()),
        Error::StaleWitness,
    );
    apply(&mut actual, &w);
    authority.acknowledge(w.id(), actual).unwrap();
    assert_eq!(authority.failure, None);
}

#[test]
fn restored_claim_invalidates_old_guard_without_rebasing_account_payload() {
    let (mut authority, mut effect, mut actual) = begin();
    for _ in 0..3 {
        effect = step(&mut authority, effect, &mut actual);
    }
    let old = write(effect);
    assert_eq!(old.store, Store::Account);
    let (mut restored, claim) =
        Authority::restore(actual.clone(), [1; 16], [5; 16], [8; 32], 8).unwrap();
    let new = write(step(&mut restored, claim, &mut actual));
    assert_eq!(new.store, Store::Account);
    assert_eq!(new.bytes, old.bytes);
    assert_ne!(new.id, old.id);
    assert_error(old.verify_before_store(&actual), Error::StaleWitness);
    assert_error(
        restored.acknowledge(old.id(), old.before.with(Store::Account, old.bytes.clone())),
        Error::WrongBinding,
    );
    apply(&mut actual, &new);
    let effect = restored.acknowledge(new.id(), actual.clone()).unwrap();
    finish(&mut restored, effect, &mut actual);
}

#[test]
fn account_switch_or_other_catalog_change_is_never_overwritten() {
    for boundary in [1, 3, 5, 7, 8, 9, 10] {
        let (mut authority, mut effect, mut actual) = begin();
        for _ in 0..boundary {
            effect = step(&mut authority, effect, &mut actual);
        }
        let switched = Catalog::decode(&actual.catalog)
            .unwrap()
            .selecting(OLD_ACCOUNT)
            .unwrap();
        actual.catalog = switched.encode().unwrap();
        if let Effect::Persist(w) = effect {
            assert_error(w.verify_before_store(&actual), Error::StaleWitness);
            assert_error(
                authority.acknowledge(w.id(), actual.clone()),
                Error::StaleWitness,
            );
        }
        assert!(authority.activation_witness(&actual).is_err());
        let recovered = Authority::restore(actual, [1; 16], [5; 16], [8; 32], 8);
        if boundary == 10 {
            let (mut restored, e) = recovered.unwrap();
            assert!(matches!(e, Effect::CompletedNonactivating));
            assert_error(
                restored.activation_witness(&restored.actual.clone()),
                Error::Busy,
            );
        } else {
            assert_error(recovered, Error::ReconciliationRequired);
        }
    }
}

#[test]
fn two_flows_share_one_catalog_reservation_and_loser_cannot_publish_credentials() {
    for second in [ACCOUNT, SECOND_ACCOUNT] {
        let (mut a, ae, mut av) = begin();
        let ae = step(&mut a, ae, &mut av);
        let (flow, ticket, pending) = candidate_for(20, second, true);
        let mut bv = Observation {
            journal: None,
            account: None,
            pending: Some(pending),
            catalog: base_catalog().encode().unwrap(),
        };
        let (mut b, be) = Authority::begin(flow, ticket, [6; 16], bv.clone(), true).unwrap();
        let be = step(&mut b, be, &mut bv);
        let _a_next = step(&mut a, ae, &mut av);
        bv.catalog = av.catalog.clone();
        let bw = write(be);
        assert_error(bw.verify_before_store(&bv), Error::StaleWitness);
        assert_error(b.acknowledge(bw.id(), bv.clone()), Error::StaleWitness);
        assert!(bv.account.is_none());
        assert_eq!(
            Catalog::decode(&bv.catalog).unwrap().entries,
            base_catalog().entries
        );
        assert_error(
            Authority::restore(bv, [20; 16], [6; 16], [30; 32], 8),
            Error::ReconciliationRequired,
        );
    }
}

#[test]
fn reverse_or_skipped_prefix_and_identity_mismatch_fail_restore() {
    let (mut authority, mut effect, mut actual) = begin();
    for _ in 0..5 {
        effect = step(&mut authority, effect, &mut actual);
    }
    assert_eq!(authority.journal.phase, Phase::AccountInstalled);
    let mut reverse = actual.clone();
    reverse.account = None;
    assert_error(
        Authority::restore(reverse, [1; 16], [5; 16], [8; 32], 8),
        Error::ReconciliationRequired,
    );
    let mut skipped = actual.clone();
    skipped.catalog = authority.journal.payload.active_catalog.clone();
    skipped.pending = Some(authority.journal.payload.terminal_pending.clone());
    assert_error(
        Authority::restore(skipped, [1; 16], [5; 16], [8; 32], 8),
        Error::ReconciliationRequired,
    );
    for (flow, adoption, owner, generation) in [
        ([2; 16], [5; 16], [8; 32], 8),
        ([1; 16], [6; 16], [8; 32], 8),
        ([1; 16], [5; 16], [0; 32], 8),
        ([1; 16], [5; 16], [8; 32], 7),
        ([1; 16], [5; 16], authority.journal.owner, 8),
    ] {
        assert_error(
            Authority::restore(actual.clone(), flow, adoption, owner, generation),
            Error::WrongBinding,
        );
    }
}

#[test]
fn source_tokens_owner_identity_and_profile_are_bound_even_after_resealing() {
    let (_, effect, _) = begin();
    let bytes = write(effect).bytes;
    for mutation in 0..6 {
        let mut journal = Journal::decode(&bytes).unwrap();
        match mutation {
            0 => {
                journal.payload.ticket.owner = [99; 32];
            }
            1 => {
                journal.payload.profile_ticket.sequence += 1;
            }
            2 => {
                journal.payload.profile_bytes = serde_json::to_vec(
                    &json!({"id":SECOND_ACCOUNT,"display_name":"Wrong account"}),
                )
                .unwrap();
            }
            3 => {
                journal.payload.source_revision += 1;
            }
            4 => {
                journal.payload.account_id = SECOND_ACCOUNT.into();
            }
            5 => {
                let (_, _, source) = candidate_for(20, ACCOUNT, true);
                journal.payload.source_pending = source;
            }
            _ => unreachable!(),
        }
        let mutated = journal.seal().unwrap();
        assert!(Journal::decode(&mutated).is_err());
    }
}

#[test]
fn canonical_bounded_journal_rejects_duplicate_unknown_server_and_corruption() {
    let (_, effect, _) = begin();
    let bytes = write(effect).bytes;
    let duplicate = String::from_utf8(bytes.clone())
        .unwrap()
        .replacen("{", "{\"version\":1,", 1);
    let unknown = String::from_utf8(bytes.clone())
        .unwrap()
        .replacen("{", "{\"unknown\":0,", 1);
    let whitespace = [b" ".as_slice(), &bytes].concat();
    for invalid in [
        duplicate.into_bytes(),
        unknown.into_bytes(),
        whitespace,
        b"{}".to_vec(),
        vec![b' '; MAX_BYTES + 1],
    ] {
        assert!(Journal::decode(&invalid).is_err());
    }
    let mut journal = Journal::decode(&bytes).unwrap();
    journal.server = "https://untrusted.invalid".into();
    let invalid = journal.seal().unwrap();
    assert_error(Journal::decode(&invalid), Error::Corrupt);
    let mut journal = Journal::decode(&bytes).unwrap();
    journal.generation += 1;
    let invalid = encode(&journal).unwrap();
    assert_error(Journal::decode(&invalid), Error::WrongBinding);
}

#[test]
fn bounded_catalog_overflow_returns_source_flow_without_panic_or_mutation() {
    for max in [u64::MAX, u64::MAX - 1] {
        let (flow, ticket, mut actual) = candidate();
        let mut catalog = base_catalog();
        catalog.revision = max;
        actual.catalog = catalog.encode().unwrap();
        let (returned, error) = Authority::begin(flow, ticket, [5; 16], actual, true).unwrap_err();
        assert_eq!(error, Error::Exhausted);
        assert_eq!(returned.stage(), DurableFlowStage::AdoptionRequired);
    }
}

#[test]
fn profile_known_fields_and_null_missing_survive_journal_restore() {
    let (authority, effect, _) = begin();
    let w = write(effect);
    let journal = Journal::decode(&w.bytes).unwrap();
    let profile = ProfileSnapshot::decode(
        &journal.payload.profile_bytes,
        &AccountId::parse(ACCOUNT).unwrap(),
    )
    .unwrap();
    let capture = authority
        ._source
        .as_ref()
        .unwrap()
        .profile_capture(journal.payload.ticket)
        .unwrap();
    assert_eq!(
        capture.result(),
        &ProfileCapture::Available(Box::new(profile))
    );
}

#[test]
fn cancel_at_every_boundary_blocks_all_release_and_unknown_missing_is_not_cancelled() {
    for boundary in 0..10 {
        let (mut authority, mut effect, mut actual) = begin();
        for _ in 0..boundary {
            effect = step(&mut authority, effect, &mut actual);
        }
        let w = write(effect);
        authority.failed(w.id(), Failure::OutcomeUnknown).unwrap();
        assert!(matches!(
            authority.request_cancel(),
            Effect::CancellationSettlementRequired
        ));
        assert_eq!(authority.stage(), Stage::CancellationSettlement);
        assert_error(
            authority.activation_witness(&actual),
            Error::CancellationSettlementRequired,
        );
        // An observed missing account cannot settle an old write which may still execute.
        if w.store == Store::Account {
            assert!(actual.account.is_none());
            assert_error(
                authority.acknowledge(w.id(), actual.clone()),
                Error::StaleWitness,
            );
        }
        apply(&mut actual, &w);
        assert!(matches!(
            authority.acknowledge(w.id(), actual).unwrap(),
            Effect::CancellationSettlementRequired
        ));
        assert!(authority.pending_write().is_none());
        assert_error(authority.retry(), Error::Busy);
    }
}

#[test]
fn diagnostic_debug_never_contains_credentials_profile_email_or_account() {
    let (authority, effect, actual) = begin();
    let values = format!(
        "{authority:?} {effect:?} {actual:?} {:?}",
        Catalog::decode(&actual.catalog).unwrap()
    );
    for private in [
        ACCOUNT,
        OLD_ACCOUNT,
        "synthetic-access",
        "synthetic-refresh",
        "fixture@example.invalid",
        "Private Fixture",
        "Local only",
        "001234",
    ] {
        assert!(!values.contains(private));
    }
}

#[test]
fn self_consistent_vault_with_different_tokens_cannot_replace_source_candidate() {
    use crate::server::auth::{Secret, TokenPair};
    let (_, effect, _) = begin();
    let mut journal = Journal::decode(&write(effect).bytes).unwrap();
    let candidate = SessionCandidate {
        ticket: journal.payload.ticket,
        account_id: AccountId::parse(ACCOUNT).unwrap(),
        tokens: TokenPair {
            access: Secret::new("other-access".into()).unwrap(),
            refresh: Secret::new("other-refresh".into()).unwrap(),
        },
    };
    let vault = VaultRecord::from_candidate(&candidate, 1).unwrap();
    journal.payload.account_bytes = vault.encode_for_vault().unwrap();
    journal.payload.account_write_id = vault.write_id().into();
    let reserved = Catalog::decode(&journal.payload.reserved_catalog).unwrap();
    journal.payload.active_catalog = active_catalog(&reserved, &journal.payload)
        .unwrap()
        .encode()
        .unwrap();
    let mut terminal: Terminal = decode(&journal.payload.terminal_pending).unwrap();
    terminal.account_write_id = vault.write_id().into();
    journal.payload.terminal_pending = encode(&terminal).unwrap();
    assert_error(
        Journal::decode(&journal.seal().unwrap()),
        Error::WrongBinding,
    );
}

#[test]
fn oversized_full_envelope_returns_owned_source_instead_of_panicking() {
    let (flow, ticket, source) =
        candidate_custom(1, ACCOUNT, true, true, Some("z".repeat(130_000)));
    let actual = Observation {
        journal: None,
        account: None,
        pending: Some(source),
        catalog: base_catalog().encode().unwrap(),
    };
    let (returned, error) = Authority::begin(flow, ticket, [5; 16], actual, true).unwrap_err();
    assert_eq!(error, Error::Oversized);
    assert_eq!(returned.stage(), DurableFlowStage::AdoptionRequired);
}

#[test]
fn emitted_activation_is_bound_to_exact_account_and_fresh_catalog_before_routing() {
    let (mut authority, effect, mut actual) = begin();
    finish(&mut authority, effect, &mut actual);
    let witness = authority.activation_witness(&actual).unwrap();
    assert_eq!(witness.account_id().as_str(), ACCOUNT);
    assert_eq!(
        witness.credential_write_id(),
        authority.journal.payload.account_write_id
    );
    witness.verify_for_presentation(&actual).unwrap();
    actual.catalog = Catalog::decode(&actual.catalog)
        .unwrap()
        .selecting(OLD_ACCOUNT)
        .unwrap()
        .encode()
        .unwrap();
    assert_error(
        witness.verify_for_presentation(&actual),
        Error::StaleWitness,
    );
    assert!(!format!("{witness:?}").contains(ACCOUNT));
}
