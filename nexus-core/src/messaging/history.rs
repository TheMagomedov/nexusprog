//! Independent, lossless history records and local send-state transitions.
//!
//! This module defines a new storage contract. Opaque native attributes, rich
//! structural content, media and source bytes survive intact; retaining them is
//! not an implementation of their codecs or a replacement of the chat engine.
//! The storage owner provides transactions, operation receipts and revision
//! checks. In particular, enqueue and draft consumption must commit together.
//! No operation here performs I/O, sends a packet, or claims recipient delivery.

use super::draft::{DraftContext, DraftError, DraftScope, parse_command_json};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::fmt;

pub type HistoryContext = DraftContext;
pub const MAX_RECORD_BYTES: usize = 8 * 1024 * 1024;
const MAX_IDENTIFIER_BYTES: usize = 4096;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum HistoryError {
    InvalidInput(&'static str),
    AccountMismatch,
    ActorMismatch,
    ScopeMismatch,
    Conflict,
    StaleAttempt,
    InvalidTransition,
    CounterExhausted,
    LimitExceeded,
}
impl fmt::Display for HistoryError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidInput(reason) => write!(f, "invalid messaging record: {reason}"),
            _ => write!(f, "{self:?}"),
        }
    }
}
impl std::error::Error for HistoryError {}
type Result<T> = std::result::Result<T, HistoryError>;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(deny_unknown_fields)]
/// Exact record membership. The storage history query treats a missing thread
/// as the parent chat timeline (including its thread messages); a named thread
/// filters that timeline. Record validation still requires its actual thread.
pub struct MessageScope {
    #[serde(rename = "accountID")]
    pub account_id: String,
    #[serde(rename = "actorID")]
    pub actor_id: String,
    #[serde(rename = "chatID")]
    pub chat_id: String,
    #[serde(rename = "threadID", default)]
    pub thread_id: Option<String>,
    pub lane: String,
}
impl MessageScope {
    pub fn validate(&self) -> Result<()> {
        for value in [&self.account_id, &self.actor_id, &self.chat_id, &self.lane] {
            identifier(value)?;
        }
        if let Some(thread) = &self.thread_id {
            identifier(thread)?;
        }
        Ok(())
    }
    pub fn validate_owner(&self, context: &HistoryContext) -> Result<()> {
        self.validate()?;
        context.validate().map_err(draft_error)?;
        if self.account_id != context.account_id {
            return Err(HistoryError::AccountMismatch);
        }
        if self.actor_id != context.actor_id {
            return Err(HistoryError::ActorMismatch);
        }
        Ok(())
    }
    pub fn draft_scope(&self) -> DraftScope {
        DraftScope {
            account_id: self.account_id.clone(),
            actor_id: self.actor_id.clone(),
            chat_id: self.chat_id.clone(),
            thread_id: self.thread_id.clone(),
        }
    }
}

/// A total order independent of optional network sequences. Timestamps are
/// signed Unix milliseconds. Native second values remain in the raw source.
/// The stable key resolves equal timestamp/namespace/numeric-ID tuples.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct OrderKey {
    pub timestamp: i64,
    pub namespace: i32,
    pub id: i64,
    pub tie_breaker: String,
}
impl OrderKey {
    pub fn validate(&self) -> Result<()> {
        identifier(&self.tie_breaker)
    }
}

/// A cursor is valid only against the same scoped snapshot. Storage fixes the
/// page direction for a query, and must not return a mixture of revisions.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct HistoryCursor {
    pub scope: MessageScope,
    pub snapshot_revision: u64,
    pub last: OrderKey,
}
impl HistoryCursor {
    pub fn new(scope: MessageScope, snapshot_revision: u64, last: OrderKey) -> Result<Self> {
        scope.validate()?;
        last.validate()?;
        Ok(Self {
            scope,
            snapshot_revision,
            last,
        })
    }
    pub fn validate(&self, scope: &MessageScope, snapshot_revision: u64) -> Result<()> {
        self.scope.validate()?;
        scope.validate()?;
        self.last.validate()?;
        compare_scope(&self.scope, scope)?;
        if self.snapshot_revision != snapshot_revision {
            return Err(HistoryError::Conflict);
        }
        Ok(())
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MessageRecord {
    document: Value,
    scope: MessageScope,
    message_key: String,
    client_id: Option<String>,
    server_id: Option<String>,
    order: OrderKey,
}
impl MessageRecord {
    pub fn from_document(scope: &MessageScope, document: Value) -> Result<Self> {
        bounded(&document)?;
        validate_document_scope(scope, &document)?;
        let message_key = string(&document, "messageKey")?.to_owned();
        identifier(&message_key)?;
        let client_id = optional_identifier(&document, "clientID")?.map(str::to_owned);
        let server_id = optional_identifier(&document, "serverID")?.map(str::to_owned);
        let order = document
            .get("order")
            .ok_or(HistoryError::InvalidInput("missing order"))?;
        object(order)?;
        let timestamp = signed(order, "timestamp")?;
        let namespace = i32::try_from(signed(order, "namespace")?)
            .map_err(|_| HistoryError::InvalidInput("namespace outside signed 32-bit range"))?;
        let id = signed(order, "id")?;
        if order
            .get("tieBreaker")
            .is_some_and(|v| v.as_str() != Some(&message_key))
        {
            return Err(HistoryError::InvalidInput(
                "order tieBreaker differs from messageKey",
            ));
        }
        validate_rich_projection(scope, &document)?;
        Ok(Self {
            order: OrderKey {
                timestamp,
                namespace,
                id,
                tie_breaker: message_key.clone(),
            },
            document,
            scope: scope.clone(),
            message_key,
            client_id,
            server_id,
        })
    }
    pub fn validate(&self, scope: &MessageScope) -> Result<()> {
        compare_scope(&self.scope, scope)
    }
    pub fn scope(&self) -> &MessageScope {
        &self.scope
    }
    pub fn document(&self) -> &Value {
        &self.document
    }
    pub fn into_document(self) -> Value {
        self.document
    }
    pub fn message_key(&self) -> &str {
        &self.message_key
    }
    pub fn client_id(&self) -> Option<&str> {
        self.client_id.as_deref()
    }
    pub fn server_id(&self) -> Option<&str> {
        self.server_id.as_deref()
    }
    pub fn order(&self) -> &OrderKey {
        &self.order
    }
}

#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum OutboxState {
    Queued,
    InFlight,
    AwaitingReconciliation,
    Failed,
    /// Authoritative transport acceptance; never recipient delivery or read.
    Accepted,
    /// Cancellation before transport started, or after a proven rejection.
    Cancelled,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct Attempt {
    pub generation: u64,
    pub token: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OutboxRecord {
    document: Value,
    scope: MessageScope,
    state: OutboxState,
    revision: u64,
    attempt: Option<Attempt>,
}
impl OutboxRecord {
    pub fn queued(
        scope: &MessageScope,
        message: &MessageRecord,
        at_milliseconds: i64,
    ) -> Result<Self> {
        message.validate(scope)?;
        if message.client_id().is_none() || message.server_id().is_some() {
            return Err(HistoryError::InvalidInput(
                "new outgoing message needs clientID and no serverID",
            ));
        }
        Self::initial(scope, message, at_milliseconds, OutboxState::Queued, None)
    }

    /// Existing pending flags do not establish whether a send reached a server.
    /// Import keeps all source evidence and requires an explicit reconciliation.
    pub fn import_pending(
        scope: &MessageScope,
        message: &MessageRecord,
        source: Value,
        at_milliseconds: i64,
    ) -> Result<Self> {
        message.validate(scope)?;
        Self::initial(
            scope,
            message,
            at_milliseconds,
            OutboxState::AwaitingReconciliation,
            Some(source),
        )
    }

    fn initial(
        scope: &MessageScope,
        message: &MessageRecord,
        at: i64,
        state: OutboxState,
        source: Option<Value>,
    ) -> Result<Self> {
        let mut document =
            serde_json::to_value(scope).map_err(|_| HistoryError::InvalidInput("invalid scope"))?;
        document["messageKey"] = json!(message.message_key());
        if let Some(client_id) = message.client_id() {
            document["clientID"] = json!(client_id);
        }
        document["state"] = json!(state);
        document["revision"] = json!(0);
        document["attempt"] = Value::Null;
        document["updatedAtMilliseconds"] = json!(at);
        if let Some(source) = source {
            document["source"] = source;
        }
        Self::from_document(scope, document)
    }

    pub fn from_document(scope: &MessageScope, document: Value) -> Result<Self> {
        bounded(&document)?;
        validate_document_scope(scope, &document)?;
        identifier(string(&document, "messageKey")?)?;
        optional_identifier(&document, "clientID")?;
        signed(&document, "updatedAtMilliseconds")?;
        let revision = unsigned(&document, "revision")?;
        let state: OutboxState = serde_json::from_value(document["state"].clone())
            .map_err(|_| HistoryError::InvalidInput("unknown outbox state"))?;
        let attempt = match document.get("attempt") {
            Some(Value::Null) => None,
            Some(value) => {
                object(value)?;
                let generation = unsigned(value, "generation")?;
                if generation == 0 {
                    return Err(HistoryError::InvalidInput("zero attempt generation"));
                }
                let token = string(value, "token")?.to_owned();
                identifier(&token)?;
                Some(Attempt { generation, token })
            }
            None => return Err(HistoryError::InvalidInput("missing attempt")),
        };
        if let Some(prior) = present(&document, "priorAttempts") {
            let prior = prior
                .as_array()
                .ok_or(HistoryError::InvalidInput("invalid prior attempts"))?;
            let mut previous_generation = 0;
            for value in prior {
                object(value)?;
                let generation = unsigned(value, "generation")?;
                identifier(string(value, "token")?)?;
                if generation <= previous_generation
                    || attempt.as_ref().is_none_or(|a| generation >= a.generation)
                {
                    return Err(HistoryError::InvalidInput("invalid prior attempt order"));
                }
                previous_generation = generation;
            }
        }
        if state == OutboxState::Queued && attempt.is_some() {
            return Err(HistoryError::InvalidInput("queued record has an attempt"));
        }
        if matches!(state, OutboxState::Queued | OutboxState::InFlight)
            && optional_identifier(&document, "clientID")?.is_none()
        {
            return Err(HistoryError::InvalidInput("local send needs clientID"));
        }
        if state == OutboxState::InFlight && attempt.is_none() {
            return Err(HistoryError::InvalidInput(
                "in-flight record needs an attempt",
            ));
        }
        if state == OutboxState::Accepted {
            let acceptance = document
                .get("acceptance")
                .ok_or(HistoryError::InvalidInput("missing acceptance"))?;
            object(acceptance)?;
            identifier(string(acceptance, "serverID")?)?;
            evidence(acceptance)?;
            signed(acceptance, "acceptedAtMilliseconds")?;
        }
        Ok(Self {
            document,
            scope: scope.clone(),
            state,
            revision,
            attempt,
        })
    }
    pub fn validate(&self, scope: &MessageScope) -> Result<()> {
        compare_scope(&self.scope, scope)
    }
    pub fn scope(&self) -> &MessageScope {
        &self.scope
    }
    pub fn document(&self) -> &Value {
        &self.document
    }
    pub fn into_document(self) -> Value {
        self.document
    }
    pub fn message_key(&self) -> &str {
        self.document["messageKey"].as_str().expect("validated")
    }
    pub fn client_id(&self) -> Option<&str> {
        self.document.get("clientID").and_then(Value::as_str)
    }
    pub fn state(&self) -> OutboxState {
        self.state
    }
    pub fn revision(&self) -> u64 {
        self.revision
    }
    pub fn attempt(&self) -> Option<&Attempt> {
        self.attempt.as_ref()
    }

    /// Return a fully validated replacement, leaving `self` untouched on errors.
    /// A caller must persist command receipts atomically and look up a matching
    /// receipt before calling this method again. Retrying a command directly is
    /// intentionally a revision conflict, not a new transport attempt.
    pub fn transition(&self, command: Value) -> Result<Self> {
        bounded(&command)?;
        object(&command)?;
        if unsigned(&command, "expectedRevision")? != self.revision {
            return Err(HistoryError::Conflict);
        }
        // An optional identity in an asynchronous completion is a constraint,
        // not authority to change the record the callback happens to reach.
        for (field, expected) in [
            ("messageKey", Some(self.message_key())),
            ("clientID", self.client_id()),
        ] {
            if let Some(value) = command.get(field) {
                match (value, expected) {
                    (Value::Null, None) => {}
                    (Value::String(actual), Some(expected)) if actual == expected => {}
                    _ => return Err(HistoryError::ScopeMismatch),
                }
            }
        }
        for (field, expected) in [
            ("accountID", &self.scope.account_id),
            ("actorID", &self.scope.actor_id),
            ("chatID", &self.scope.chat_id),
            ("lane", &self.scope.lane),
        ] {
            if command
                .get(field)
                .is_some_and(|v| v.as_str() != Some(expected))
            {
                return Err(HistoryError::ScopeMismatch);
            }
        }
        validate_optional_thread(&self.scope, &command)?;
        let at = signed(&command, "atMilliseconds")?;
        let mut next = self.document.clone();
        let state = match string(&command, "op")? {
            "begin_attempt" => {
                if !matches!(self.state, OutboxState::Queued | OutboxState::Failed) {
                    return Err(HistoryError::InvalidTransition);
                }
                // An imported unknown without a client ID cannot be silently
                // converted into a new send after reconciliation.
                if self.client_id().is_none() {
                    return Err(HistoryError::InvalidTransition);
                }
                let token = string(&command, "token")?;
                identifier(token)?;
                if self.attempt.as_ref().is_some_and(|v| v.token == token) {
                    return Err(HistoryError::StaleAttempt);
                }
                let generation = self
                    .attempt
                    .as_ref()
                    .map_or(0, |v| v.generation)
                    .checked_add(1)
                    .ok_or(HistoryError::CounterExhausted)?;
                if self.attempt.is_some() {
                    let mut prior = next
                        .get("priorAttempts")
                        .and_then(Value::as_array)
                        .cloned()
                        .unwrap_or_default();
                    prior.push(next["attempt"].clone());
                    next["priorAttempts"] = Value::Array(prior);
                }
                next["attempt"] = json!({"generation":generation,"token":token});
                if let Some(id) = command.get("serverOperationID") {
                    let id = id
                        .as_str()
                        .filter(|v| super::operation_receipt::valid_operation_id(v))
                        .ok_or(HistoryError::InvalidInput("invalid server operation ID"))?;
                    next["attempt"]["serverOperationID"] = json!(id);
                }
                OutboxState::InFlight
            }
            "failure" => {
                if self.state != OutboxState::InFlight {
                    return Err(HistoryError::InvalidTransition);
                }
                self.require_attempt(&command)?;
                match string(&command, "outcome")? {
                    "not_accepted" => OutboxState::Failed,
                    "unknown" => OutboxState::AwaitingReconciliation,
                    _ => return Err(HistoryError::InvalidInput("unknown failure outcome")),
                }
            }
            "accepted" => {
                if !matches!(
                    self.state,
                    OutboxState::InFlight | OutboxState::AwaitingReconciliation
                ) || self.attempt.is_none()
                {
                    return Err(HistoryError::InvalidTransition);
                }
                self.require_attempt(&command)?;
                set_acceptance(&mut next, &command, at)?;
                OutboxState::Accepted
            }
            "reconcile" => {
                if self.state != OutboxState::AwaitingReconciliation {
                    return Err(HistoryError::InvalidTransition);
                }
                self.require_attempt(&command)?;
                evidence(&command)?;
                match string(&command, "outcome")? {
                    "accepted" => {
                        set_acceptance(&mut next, &command, at)?;
                        OutboxState::Accepted
                    }
                    "not_accepted" => OutboxState::Failed,
                    "unknown" => OutboxState::AwaitingReconciliation,
                    _ => return Err(HistoryError::InvalidInput("unknown reconciliation outcome")),
                }
            }
            "cancel" => match self.state {
                OutboxState::Queued | OutboxState::Failed => OutboxState::Cancelled,
                OutboxState::InFlight => {
                    self.require_attempt(&command)?;
                    OutboxState::AwaitingReconciliation
                }
                _ => return Err(HistoryError::InvalidTransition),
            },
            _ => return Err(HistoryError::InvalidInput("unknown outbox operation")),
        };
        next["revision"] = json!(
            self.revision
                .checked_add(1)
                .ok_or(HistoryError::CounterExhausted)?
        );
        next["updatedAtMilliseconds"] = json!(at);
        next["state"] = json!(state);
        next["lastTransition"] = command;
        Self::from_document(&self.scope, next)
    }

    fn require_attempt(&self, command: &Value) -> Result<()> {
        match &self.attempt {
            Some(attempt)
                if command.get("generation").and_then(Value::as_u64)
                    == Some(attempt.generation)
                    && command.get("token").and_then(Value::as_str) == Some(&attempt.token) =>
            {
                Ok(())
            }
            None if command.get("generation").is_none() && command.get("token").is_none() => Ok(()),
            _ => Err(HistoryError::StaleAttempt),
        }
    }
}

/// Reject duplicate keys and reserved parser metadata before a generic Value
/// can hide them. Numbers keep their original decimal/exponent lexemes.
pub fn parse_record_json(bytes: &[u8]) -> Result<Value> {
    if bytes.len() > MAX_RECORD_BYTES {
        return Err(HistoryError::LimitExceeded);
    }
    parse_command_json(bytes).map_err(draft_error)
}

fn draft_error(error: DraftError) -> HistoryError {
    match error {
        DraftError::AccountMismatch => HistoryError::AccountMismatch,
        DraftError::ActorMismatch => HistoryError::ActorMismatch,
        DraftError::LimitExceeded => HistoryError::LimitExceeded,
        DraftError::InvalidInput(reason) => HistoryError::InvalidInput(reason),
        _ => HistoryError::InvalidInput("invalid JSON record"),
    }
}
fn bounded(value: &Value) -> Result<()> {
    let bytes =
        serde_json::to_vec(value).map_err(|_| HistoryError::InvalidInput("invalid JSON record"))?;
    parse_record_json(&bytes)?;
    Ok(())
}
fn compare_scope(actual: &MessageScope, expected: &MessageScope) -> Result<()> {
    actual.validate()?;
    expected.validate()?;
    if actual.account_id != expected.account_id {
        return Err(HistoryError::AccountMismatch);
    }
    if actual.actor_id != expected.actor_id {
        return Err(HistoryError::ActorMismatch);
    }
    if actual != expected {
        return Err(HistoryError::ScopeMismatch);
    }
    Ok(())
}
fn validate_document_scope(scope: &MessageScope, document: &Value) -> Result<()> {
    scope.validate()?;
    object(document)?;
    if string(document, "accountID")? != scope.account_id {
        return Err(HistoryError::AccountMismatch);
    }
    if string(document, "actorID")? != scope.actor_id {
        return Err(HistoryError::ActorMismatch);
    }
    if string(document, "chatID")? != scope.chat_id || string(document, "lane")? != scope.lane {
        return Err(HistoryError::ScopeMismatch);
    }
    // An omitted thread represents the main conversation, never a wildcard.
    match (document.get("threadID"), scope.thread_id.as_deref()) {
        (None | Some(Value::Null), None) => Ok(()),
        (Some(Value::String(actual)), Some(expected)) if actual == expected => Ok(()),
        _ => Err(HistoryError::ScopeMismatch),
    }
}
fn validate_optional_thread(scope: &MessageScope, document: &Value) -> Result<()> {
    if let Some(thread) = document.get("threadID") {
        match (thread, scope.thread_id.as_deref()) {
            (Value::Null, None) => {}
            (Value::String(actual), Some(expected)) if actual == expected => {}
            _ => return Err(HistoryError::ScopeMismatch),
        }
    }
    Ok(())
}
fn validate_rich_projection(scope: &MessageScope, document: &Value) -> Result<()> {
    validate_text(document)?;
    if let Some(content) = present(document, "content") {
        object(content)?;
        validate_text(content)?;
    }
    for name in ["attributes", "media"] {
        if let Some(values) = present(document, name) {
            for value in values.as_array().ok_or(HistoryError::InvalidInput(
                "attribute/media list must be an array",
            ))? {
                object(value)?;
                if let Some(account) = value.get("accountID") {
                    if account.as_str() != Some(&scope.account_id) {
                        return Err(HistoryError::AccountMismatch);
                    }
                }
            }
        }
    }
    if let Some(reply) = present(document, "reply") {
        object(reply)?;
        if let Some(account) = reply.get("accountID") {
            if account.as_str() != Some(&scope.account_id) {
                return Err(HistoryError::AccountMismatch);
            }
        }
        optional_identifier(reply, "messageKey")?;
        optional_identifier(reply, "chatID")?;
        if let Some(quote) = present(reply, "quote") {
            object(quote)?;
            validate_text(quote)?;
        }
    }
    Ok(())
}
fn validate_text(value: &Value) -> Result<()> {
    let text = match value.get("text") {
        None | Some(Value::Null) => "",
        Some(Value::String(text)) => text.as_str(),
        _ => return Err(HistoryError::InvalidInput("text must be a string")),
    };
    if let Some(entities) = present(value, "entities") {
        let mut position = 0u64;
        let boundaries: Vec<u64> = std::iter::once(0)
            .chain(text.chars().map(|c| {
                position += c.len_utf16() as u64;
                position
            }))
            .collect();
        for entity in entities
            .as_array()
            .ok_or(HistoryError::InvalidInput("entities must be an array"))?
        {
            object(entity)?;
            identifier(string(entity, "type")?)?;
            let offset = unsigned(entity, "offset")?;
            let length = unsigned(entity, "length")?;
            let end = offset
                .checked_add(length)
                .ok_or(HistoryError::InvalidInput("entity range overflow"))?;
            if length == 0
                || boundaries.binary_search(&offset).is_err()
                || boundaries.binary_search(&end).is_err()
            {
                return Err(HistoryError::InvalidInput("invalid UTF-16 entity range"));
            }
        }
    }
    Ok(())
}
fn set_acceptance(next: &mut Value, command: &Value, at: i64) -> Result<()> {
    let server_id = string(command, "serverID")?;
    identifier(server_id)?;
    evidence(command)?;
    next["acceptance"] =
        json!({"serverID":server_id,"evidence":command["evidence"],"acceptedAtMilliseconds":at});
    Ok(())
}
fn evidence(value: &Value) -> Result<()> {
    if !value
        .get("evidence")
        .and_then(Value::as_object)
        .is_some_and(|v| !v.is_empty())
    {
        return Err(HistoryError::InvalidInput(
            "authoritative evidence is required",
        ));
    }
    Ok(())
}
fn identifier(value: &str) -> Result<()> {
    if value.is_empty() || value.len() > MAX_IDENTIFIER_BYTES || value.contains('\0') {
        Err(HistoryError::InvalidInput("invalid opaque identifier"))
    } else {
        Ok(())
    }
}
fn object(value: &Value) -> Result<()> {
    if value.is_object() {
        Ok(())
    } else {
        Err(HistoryError::InvalidInput("expected object"))
    }
}
fn present<'a>(value: &'a Value, field: &str) -> Option<&'a Value> {
    value.get(field).filter(|v| !v.is_null())
}
fn string<'a>(value: &'a Value, field: &str) -> Result<&'a str> {
    value
        .get(field)
        .and_then(Value::as_str)
        .ok_or(HistoryError::InvalidInput("missing or invalid string"))
}
fn optional_identifier<'a>(value: &'a Value, field: &str) -> Result<Option<&'a str>> {
    match present(value, field) {
        None => Ok(None),
        Some(value) => {
            let text = value
                .as_str()
                .ok_or(HistoryError::InvalidInput("invalid identifier type"))?;
            identifier(text)?;
            Ok(Some(text))
        }
    }
}
fn signed(value: &Value, field: &str) -> Result<i64> {
    value
        .get(field)
        .and_then(Value::as_i64)
        .ok_or(HistoryError::InvalidInput("expected signed 64-bit integer"))
}
fn unsigned(value: &Value, field: &str) -> Result<u64> {
    value
        .get(field)
        .and_then(Value::as_u64)
        .ok_or(HistoryError::InvalidInput(
            "expected unsigned 64-bit integer",
        ))
}
