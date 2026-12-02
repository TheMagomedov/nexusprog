use super::*;
use crate::server::adoption::Catalog;
use crate::server::adoption::tests::{SECOND_ACCOUNT, candidate_with_token};
use crate::server::auth::{AccountId, DurableAuthSession, DurableSessionEffect};

/// Per-run snapshots and add-only Keychain objects stay inside Fixture’s private
/// test directory. The ordinary-app simulator tests consume the same verified data.
#[test]
fn two_saved_accounts_and_one_local_revocation() {
    let (flow, ticket, mut initial) = candidate();
    initial.catalog = Catalog::explicit_empty().encode().unwrap();
    let (mut f, mut owner, effect) = Fixture::with_candidate("selection-ui", flow, ticket, initial);
    assert!(matches!(
        f.finish(&mut owner, effect),
        Outcome::CompletedNonactivating
    ));
    let first_catalog = f.snapshot().observation().catalog.clone();

    let (flow, ticket, pending) = candidate_with_token(
        20,
        SECOND_ACCOUNT,
        true,
        true,
        None,
        Some("second-synthetic-token".into()),
    );
    f.scope = Scope::for_candidate(&flow, ticket, [25; 16]).unwrap();
    f.executor.register_scope(&f.scope).unwrap();
    f.seed_fixture(&Observation {
        journal: None,
        pending: Some(pending),
        account: None,
        catalog: first_catalog,
    });
    let (mut owner, effect) =
        Lifecycle::begin_from_executor(flow, ticket, [25; 16], &f.snapshot(), true).unwrap();
    assert!(matches!(
        f.finish(&mut owner, effect),
        Outcome::CompletedNonactivating
    ));
    assert_eq!(f.operation_counts(), (22, 22));

    let mut items = BTreeMap::new();
    for phase in ["ready", "revoked"] {
        let (head, r) = f.executor.current_catalog_reference().unwrap();
        let data = &f.objects[r.selector()];
        let catalog = Catalog::decode(data).unwrap();
        let accounts: Vec<_> = catalog
            .entries
            .iter()
            .map(|e| e.account_id.as_str())
            .collect();
        assert_eq!(accounts, [ACCOUNT, SECOND_ACCOUNT]);
        assert_eq!(catalog.active_account.as_deref(), Some(SECOND_ACCOUNT));
        items.insert(r.selector().to_owned(), data.clone());
        for selected in accounts {
            let witness = f
                .executor
                .selected_credential_reference(
                    &head,
                    r.selector(),
                    data,
                    catalog.revision,
                    catalog.switch_generation,
                    selected,
                )
                .unwrap();
            let credential = witness.reference();
            let bytes = &f.objects[credential.selector()];
            let verification =
                f.executor
                    .selected_credential_readback(&witness, credential.selector(), bytes);
            if selected == SECOND_ACCOUNT && phase == "revoked" {
                assert_eq!(verification, Err(StoreError::TerminalState));
            } else {
                verification.unwrap();
            }
            items.insert(credential.selector().to_owned(), bytes.clone());
        }
        std::fs::copy(
            f.directory.join("auth.sqlite"),
            f.directory.join(format!("{phase}.sqlite")),
        )
        .unwrap();
        if phase == "ready" {
            let mut observed = f.snapshot().observation().clone();
            let mut session = DurableAuthSession::restore(
                AccountId::parse(SECOND_ACCOUNT).unwrap(),
                1,
                1,
                [71; 16],
                observed.account.as_ref().unwrap(),
                1,
            )
            .unwrap();
            let DurableSessionEffect::Persist(write) = session.begin_local_revoke(2).unwrap()
            else {
                panic!("expected revocation")
            };
            let mut catalog = catalog;
            catalog.revision += 1;
            let entry = catalog
                .entries
                .iter_mut()
                .find(|e| e.account_id == SECOND_ACCOUNT)
                .unwrap();
            entry.credential_revision = write.record.revision();
            entry.credential_write_id = write.record.write_id().to_owned();
            observed.account = Some(write.record.encode_for_vault().unwrap());
            observed.catalog = catalog.encode().unwrap();
            f.seed_fixture(&observed);
        }
    }
    std::fs::write(
        f.directory.join("synthetic-items.json"),
        serde_json::to_vec(&items).unwrap(),
    )
    .unwrap();
}
