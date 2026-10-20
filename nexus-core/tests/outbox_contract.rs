use nexus_core::outbox::*;

fn account(value: &str) -> AccountId {
    AccountId::new(value).unwrap()
}

fn id() -> ClientMessageId {
    ClientMessageId::new("client-1").unwrap()
}

fn server(value: &str) -> ServerMessageId {
    ServerMessageId::new(value).unwrap()
}

fn queue(outbox: &mut Outbox, owner: &str) {
    outbox
        .enqueue(
            account(owner),
            ConversationId::new("chat-1").unwrap(),
            id(),
            TextContent::new("  Привет 👋\nтекст  ").unwrap(),
        )
        .unwrap();
}

#[test]
fn repeated_submit_is_idempotent_and_preserves_user_text() {
    let mut outbox = Outbox::new();
    queue(&mut outbox, "a");
    queue(&mut outbox, "a");
    assert_eq!(outbox.len(), 1);
    let message = outbox.get(&account("a"), &id()).unwrap();
    assert_eq!(message.content().as_str(), "  Привет 👋\nтекст  ");
    assert_eq!(message.state(), &State::Queued);
}

#[test]
fn same_key_cannot_be_reused_for_different_text_or_destination() {
    let mut outbox = Outbox::new();
    queue(&mut outbox, "a");
    for (chat, text) in [("chat-2", "  Привет 👋\nтекст  "), ("chat-1", "changed")] {
        assert_eq!(
            outbox.enqueue(
                account("a"),
                ConversationId::new(chat).unwrap(),
                id(),
                TextContent::new(text).unwrap(),
            ),
            Err(Error::IdempotencyConflict)
        );
    }
    assert_eq!(outbox.len(), 1);
}

#[test]
fn matching_client_ids_remain_isolated_between_accounts() {
    let mut outbox = Outbox::new();
    queue(&mut outbox, "a");
    assert!(outbox.get(&account("b"), &id()).is_none());
    assert!(matches!(
        outbox.begin(&account("b"), &id()),
        Err(Error::NotFound)
    ));
    queue(&mut outbox, "b");
    let attempt = outbox.begin(&account("a"), &id()).unwrap();
    outbox.acknowledge(&attempt, server("remote-a")).unwrap();
    assert_eq!(
        outbox.get(&account("b"), &id()).unwrap().state(),
        &State::Queued
    );
}

#[test]
fn claim_is_exclusive_and_does_not_claim_delivery() {
    let mut outbox = Outbox::new();
    queue(&mut outbox, "a");
    let attempt = outbox.begin(&account("a"), &id()).unwrap();
    assert!(matches!(
        outbox.begin(&account("a"), &id()),
        Err(Error::InvalidTransition)
    ));
    assert_eq!(
        outbox.get(&account("a"), &id()).unwrap().state(),
        &State::Sending
    );
    outbox.acknowledge(&attempt, server("remote")).unwrap();
    assert_eq!(
        outbox.get(&account("a"), &id()).unwrap().state(),
        &State::Accepted {
            server_id: server("remote")
        }
    );
}

#[test]
fn retry_preserves_identity_and_rejects_old_callbacks() {
    let mut outbox = Outbox::new();
    queue(&mut outbox, "a");
    let first = outbox.begin(&account("a"), &id()).unwrap();
    outbox.fail(&first, Failure::DefinitelyNotAccepted).unwrap();
    outbox.retry(&account("a"), &id()).unwrap();
    let second = outbox.begin(&account("a"), &id()).unwrap();
    assert_eq!(
        outbox.acknowledge(&first, server("old")),
        Err(Error::StaleAttempt)
    );
    assert_eq!(
        outbox.fail(&first, Failure::OutcomeUnknown),
        Err(Error::StaleAttempt)
    );
    outbox.acknowledge(&second, server("new")).unwrap();
    assert_eq!(outbox.get(&account("a"), &id()).unwrap().client_id(), &id());
    assert_eq!(outbox.len(), 1);
}

#[test]
fn timeout_after_send_requires_reconciliation_and_cannot_be_cancelled_locally() {
    let mut outbox = Outbox::new();
    queue(&mut outbox, "a");
    let attempt = outbox.begin(&account("a"), &id()).unwrap();
    outbox.fail(&attempt, Failure::OutcomeUnknown).unwrap();
    assert_eq!(
        outbox.retry(&account("a"), &id()),
        Err(Error::InvalidTransition)
    );
    assert_eq!(
        outbox.cancel(&account("a"), &id()),
        Err(Error::InvalidTransition)
    );
    assert!(matches!(
        outbox.begin(&account("a"), &id()),
        Err(Error::InvalidTransition)
    ));
    // A delayed authoritative acknowledgement resolves the ambiguous outcome.
    outbox.acknowledge(&attempt, server("remote")).unwrap();
    assert!(matches!(
        outbox.get(&account("a"), &id()).unwrap().state(),
        State::Accepted { .. }
    ));
}

#[test]
fn authoritative_not_accepted_allows_a_new_attempt_without_new_id() {
    let mut outbox = Outbox::new();
    queue(&mut outbox, "a");
    let first = outbox.begin(&account("a"), &id()).unwrap();
    outbox.fail(&first, Failure::OutcomeUnknown).unwrap();
    outbox.confirm_not_accepted(&first).unwrap();
    outbox.retry(&account("a"), &id()).unwrap();
    let second = outbox.begin(&account("a"), &id()).unwrap();
    outbox.acknowledge(&second, server("remote")).unwrap();
    assert_eq!(outbox.len(), 1);
}

#[test]
fn duplicate_ack_is_safe_but_conflicting_ack_cannot_replace_server_identity() {
    let mut outbox = Outbox::new();
    queue(&mut outbox, "a");
    let attempt = outbox.begin(&account("a"), &id()).unwrap();
    outbox.acknowledge(&attempt, server("first")).unwrap();
    outbox.acknowledge(&attempt, server("first")).unwrap();
    assert_eq!(
        outbox.acknowledge(&attempt, server("second")),
        Err(Error::ConflictingAcknowledgement)
    );
    assert_eq!(
        outbox.fail(&attempt, Failure::OutcomeUnknown),
        Err(Error::InvalidTransition)
    );
}

#[test]
fn cancelled_ids_remain_reserved_and_do_not_revive_on_double_submit() {
    let mut outbox = Outbox::new();
    queue(&mut outbox, "a");
    outbox.cancel(&account("a"), &id()).unwrap();
    outbox.cancel(&account("a"), &id()).unwrap();
    queue(&mut outbox, "a");
    assert_eq!(
        outbox.get(&account("a"), &id()).unwrap().state(),
        &State::Cancelled
    );
    assert!(matches!(
        outbox.begin(&account("a"), &id()),
        Err(Error::InvalidTransition)
    ));
    assert_eq!(
        outbox.retry(&account("a"), &id()),
        Err(Error::InvalidTransition)
    );
}

#[test]
fn a_token_from_another_engine_cannot_match_identical_message_ids() {
    let mut old = Outbox::new();
    let mut new = Outbox::new();
    queue(&mut old, "a");
    queue(&mut new, "a");
    let stale = old.begin(&account("a"), &id()).unwrap();
    let current = new.begin(&account("a"), &id()).unwrap();
    assert_eq!(
        new.acknowledge(&stale, server("remote")),
        Err(Error::WrongEngine)
    );
    new.acknowledge(&current, server("remote")).unwrap();
}

#[test]
fn inflight_or_accepted_message_cannot_be_represented_as_unsent_cancellation() {
    let mut outbox = Outbox::new();
    queue(&mut outbox, "a");
    let attempt = outbox.begin(&account("a"), &id()).unwrap();
    assert_eq!(
        outbox.cancel(&account("a"), &id()),
        Err(Error::InvalidTransition)
    );
    outbox.acknowledge(&attempt, server("remote")).unwrap();
    assert_eq!(
        outbox.cancel(&account("a"), &id()),
        Err(Error::InvalidTransition)
    );
}

#[test]
fn invalid_input_is_rejected_without_normalizing_visible_text() {
    assert_eq!(AccountId::new(""), Err(Error::InvalidIdentifier));
    assert_eq!(ClientMessageId::new("../x"), Err(Error::InvalidIdentifier));
    assert_eq!(
        ClientMessageId::new("x".repeat(257)),
        Err(Error::InvalidIdentifier)
    );
    assert_eq!(TextContent::new(" \n\t"), Err(Error::EmptyText));
    assert_eq!(TextContent::new(" a ").unwrap().as_str(), " a ");
}
