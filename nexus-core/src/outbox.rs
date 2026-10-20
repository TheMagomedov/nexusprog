//! A deterministic, in-memory queue for the first plain-text migration slice.
//!
//! Only an authoritative transport acknowledgement can produce `Accepted`.
//! `Accepted` never implies delivery to a recipient or that a message was read.
//! The transport must preserve the client ID as its idempotency key.
//! Ambiguous outcomes require reconciliation before another send attempt.

use std::collections::BTreeMap;
use std::sync::Arc;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Error {
    InvalidIdentifier,
    EmptyText,
    IdempotencyConflict,
    NotFound,
    WrongEngine,
    StaleAttempt,
    InvalidTransition,
    ConflictingAcknowledgement,
    AttemptCounterExhausted,
}

macro_rules! identifier {
    ($name:ident) => {
        #[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
        pub struct $name(String);

        impl $name {
            /// Internal identifiers, not user names or user-visible text.
            pub fn new(value: impl Into<String>) -> Result<Self, Error> {
                let value = value.into();
                if value.is_empty()
                    || value.len() > 256
                    || !value
                        .bytes()
                        .all(|b| b.is_ascii_alphanumeric() || b"-_.:".contains(&b))
                {
                    return Err(Error::InvalidIdentifier);
                }
                Ok(Self(value))
            }

            pub fn as_str(&self) -> &str {
                &self.0
            }
        }
    };
}

identifier!(AccountId);
identifier!(ConversationId);
identifier!(ClientMessageId);
identifier!(ServerMessageId);

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TextContent(String);

impl TextContent {
    pub fn new(text: impl Into<String>) -> Result<Self, Error> {
        let text = text.into();
        if text.trim().is_empty() {
            return Err(Error::EmptyText);
        }
        // Preserve the user's bytes. Formatting and product limits belong to
        // a separately reviewed composition contract, not silent normalization.
        Ok(Self(text))
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum State {
    Queued,
    Sending,
    Retryable,
    AwaitingReconciliation,
    Accepted { server_id: ServerMessageId },
    Cancelled,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Message {
    account: AccountId,
    conversation: ConversationId,
    client_id: ClientMessageId,
    content: TextContent,
    state: State,
    attempt: u64,
}

impl Message {
    pub fn account(&self) -> &AccountId {
        &self.account
    }

    pub fn conversation(&self) -> &ConversationId {
        &self.conversation
    }

    pub fn client_id(&self) -> &ClientMessageId {
        &self.client_id
    }

    pub fn content(&self) -> &TextContent {
        &self.content
    }

    pub fn state(&self) -> &State {
        &self.state
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EnqueueResult {
    Added,
    AlreadyPresent,
}

/// A caller cannot construct or mutate a token. Its private engine identity
/// prevents a callback from another engine instance from matching by accident.
#[derive(Clone, Debug)]
pub struct Attempt {
    engine: Arc<()>,
    account: AccountId,
    client_id: ClientMessageId,
    number: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Failure {
    /// Use only when the adapter knows the server did not accept this attempt.
    DefinitelyNotAccepted,
    /// Timeout/disconnect after sending bytes: acceptance may have happened.
    OutcomeUnknown,
}

type Key = (AccountId, ClientMessageId);

pub struct Outbox {
    engine: Arc<()>,
    messages: BTreeMap<Key, Message>,
    next_attempt: u64,
}

impl Default for Outbox {
    fn default() -> Self {
        Self::new()
    }
}

impl Outbox {
    pub fn new() -> Self {
        Self {
            engine: Arc::new(()),
            messages: BTreeMap::new(),
            next_attempt: 0,
        }
    }

    pub fn len(&self) -> usize {
        self.messages.len()
    }

    pub fn is_empty(&self) -> bool {
        self.messages.is_empty()
    }

    pub fn get(&self, account: &AccountId, id: &ClientMessageId) -> Option<&Message> {
        self.messages.get(&(account.clone(), id.clone()))
    }

    /// A repeated UI action cannot add another message with the same scoped ID.
    /// IDs remain reserved even after acceptance or cancellation.
    pub fn enqueue(
        &mut self,
        account: AccountId,
        conversation: ConversationId,
        id: ClientMessageId,
        content: TextContent,
    ) -> Result<EnqueueResult, Error> {
        let key = (account.clone(), id.clone());
        if let Some(existing) = self.messages.get(&key) {
            return if existing.conversation == conversation && existing.content == content {
                Ok(EnqueueResult::AlreadyPresent)
            } else {
                Err(Error::IdempotencyConflict)
            };
        }
        self.messages.insert(
            key,
            Message {
                account,
                conversation,
                client_id: id,
                content,
                state: State::Queued,
                attempt: 0,
            },
        );
        Ok(EnqueueResult::Added)
    }

    /// Claims one queued message. Scheduling, persistence and transport live
    /// outside this initial slice and must not infer network success from this.
    pub fn begin(&mut self, account: &AccountId, id: &ClientMessageId) -> Result<Attempt, Error> {
        let message = self
            .messages
            .get_mut(&(account.clone(), id.clone()))
            .ok_or(Error::NotFound)?;
        if message.state != State::Queued {
            return Err(Error::InvalidTransition);
        }
        let number = self
            .next_attempt
            .checked_add(1)
            .ok_or(Error::AttemptCounterExhausted)?;
        self.next_attempt = number;
        message.attempt = number;
        message.state = State::Sending;
        Ok(Attempt {
            engine: self.engine.clone(),
            account: account.clone(),
            client_id: id.clone(),
            number,
        })
    }

    fn attempted_message(&mut self, attempt: &Attempt) -> Result<&mut Message, Error> {
        if !Arc::ptr_eq(&self.engine, &attempt.engine) {
            return Err(Error::WrongEngine);
        }
        let message = self
            .messages
            .get_mut(&(attempt.account.clone(), attempt.client_id.clone()))
            .ok_or(Error::NotFound)?;
        if message.attempt != attempt.number {
            return Err(Error::StaleAttempt);
        }
        Ok(message)
    }

    /// Pass only a validated server acknowledgement for this attempt.
    pub fn acknowledge(
        &mut self,
        attempt: &Attempt,
        server_id: ServerMessageId,
    ) -> Result<(), Error> {
        let message = self.attempted_message(attempt)?;
        match &message.state {
            State::Sending | State::AwaitingReconciliation => {
                message.state = State::Accepted { server_id };
                Ok(())
            }
            State::Accepted {
                server_id: previous,
            } if previous == &server_id => Ok(()),
            State::Accepted { .. } => Err(Error::ConflictingAcknowledgement),
            _ => Err(Error::InvalidTransition),
        }
    }

    pub fn fail(&mut self, attempt: &Attempt, failure: Failure) -> Result<(), Error> {
        let message = self.attempted_message(attempt)?;
        if message.state != State::Sending {
            return Err(Error::InvalidTransition);
        }
        message.state = match failure {
            Failure::DefinitelyNotAccepted => State::Retryable,
            Failure::OutcomeUnknown => State::AwaitingReconciliation,
        };
        Ok(())
    }

    /// Reconciliation must be authoritative for the stable client ID: a plain
    /// timeout or an eventually consistent "not found" response is insufficient.
    pub fn confirm_not_accepted(&mut self, attempt: &Attempt) -> Result<(), Error> {
        let message = self.attempted_message(attempt)?;
        if message.state != State::AwaitingReconciliation {
            return Err(Error::InvalidTransition);
        }
        message.state = State::Retryable;
        Ok(())
    }

    pub fn retry(&mut self, account: &AccountId, id: &ClientMessageId) -> Result<(), Error> {
        let message = self
            .messages
            .get_mut(&(account.clone(), id.clone()))
            .ok_or(Error::NotFound)?;
        if message.state != State::Retryable {
            return Err(Error::InvalidTransition);
        }
        message.state = State::Queued;
        Ok(())
    }

    /// Cancels only a message known not to have been accepted by a server.
    /// Remote deletion and cancellation of in-flight delivery are separate work.
    pub fn cancel(&mut self, account: &AccountId, id: &ClientMessageId) -> Result<(), Error> {
        let message = self
            .messages
            .get_mut(&(account.clone(), id.clone()))
            .ok_or(Error::NotFound)?;
        match message.state {
            State::Queued | State::Retryable => {
                message.state = State::Cancelled;
                Ok(())
            }
            State::Cancelled => Ok(()),
            _ => Err(Error::InvalidTransition),
        }
    }
}

#[cfg(test)]
mod bounds {
    use super::*;

    #[test]
    fn counter_exhaustion_does_not_claim_or_mutate_message() {
        let mut outbox = Outbox::new();
        let account = AccountId::new("a").unwrap();
        let id = ClientMessageId::new("m").unwrap();
        outbox
            .enqueue(
                account.clone(),
                ConversationId::new("chat").unwrap(),
                id.clone(),
                TextContent::new("hello").unwrap(),
            )
            .unwrap();
        outbox.next_attempt = u64::MAX;
        assert!(matches!(
            outbox.begin(&account, &id),
            Err(Error::AttemptCounterExhausted)
        ));
        assert_eq!(outbox.get(&account, &id).unwrap().state(), &State::Queued);
    }
}
