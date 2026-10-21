//! Lossless, scoped composer drafts. This is a new contract, not an importer
//! for an existing chat database. Structural rich content and native-only
//! fields are preserved without pretending to implement their editor behavior.
//!
//! `save` replaces the supplied document verbatim; callers must carry the raw
//! document through edits rather than reconstructing a narrower DTO. Known
//! UTF-16 projections are validated. Clear/consume retain generation fences,
//! and durable operation receipts make retries independent of later edits.
//! No command sends a message or acknowledges server delivery.

use serde::{Deserialize, Deserializer, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet};
use std::fmt;

pub const MAX_DOCUMENT_BYTES: usize = 8 * 1024 * 1024;
pub const MAX_STATE_BYTES: usize = crate::limits::MAX_SNAPSHOT_BYTES;
const MAX_IDENTIFIER_BYTES: usize = 4096;
const MAX_SLOTS: usize = 4096;
const MAX_RECEIPTS_PER_SLOT: usize = 65_536;
const MAX_RETIRED_PER_SLOT: usize = 65_536;
const RESERVED_JSON_KEY: &str = "$serde_json::private::Number";

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum DraftError {
    InvalidInput(&'static str),
    InvalidSnapshot(String),
    UnsupportedVersion(u32),
    AccountMismatch,
    ActorMismatch,
    Conflict,
    IdempotencyConflict,
    StaleDraft,
    NotFound,
    CounterExhausted,
    LimitExceeded,
}
impl fmt::Display for DraftError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidInput(reason) => write!(f, "invalid draft: {reason}"),
            Self::InvalidSnapshot(reason) => write!(f, "invalid draft snapshot: {reason}"),
            _ => write!(f, "{self:?}"),
        }
    }
}
impl std::error::Error for DraftError {}
type Result<T> = std::result::Result<T, DraftError>;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct DraftContext {
    #[serde(rename = "accountID")]
    pub account_id: String,
    #[serde(rename = "actorID")]
    pub actor_id: String,
}
impl DraftContext {
    pub fn validate(&self) -> Result<()> {
        identifier(&self.account_id)?;
        identifier(&self.actor_id)
    }
}

/// Identifiers are byte-exact UTF-8. In particular, absent thread and a named
/// thread are distinct, and composed/decomposed Unicode is not normalized.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(deny_unknown_fields)]
pub struct DraftScope {
    #[serde(rename = "accountID")]
    pub account_id: String,
    #[serde(rename = "actorID")]
    pub actor_id: String,
    #[serde(rename = "chatID")]
    pub chat_id: String,
    #[serde(rename = "threadID", default)]
    pub thread_id: Option<String>,
}
impl DraftScope {
    pub fn validate(&self) -> Result<()> {
        identifier(&self.account_id)?;
        identifier(&self.actor_id)?;
        identifier(&self.chat_id)?;
        if let Some(thread) = &self.thread_id {
            identifier(thread)?;
        }
        Ok(())
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Receipt {
    fingerprint: String,
    result: Value,
    #[serde(rename = "retiredDraftIDs")]
    retired_draft_ids: BTreeSet<String>,
    #[serde(flatten)]
    extensions: BTreeMap<String, Value>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Slot {
    scope: DraftScope,
    revision: u64,
    draft: Option<Value>,
    at_milliseconds: Value,
    #[serde(rename = "retiredDraftIDs")]
    retired_draft_ids: BTreeSet<String>,
    receipts: BTreeMap<String, Receipt>,
    #[serde(flatten)]
    extensions: BTreeMap<String, Value>,
}
#[derive(Serialize, Deserialize)]
struct Envelope {
    format: String,
    version: u32,
    context: DraftContext,
    revision: u64,
    slots: Vec<Slot>,
    #[serde(flatten)]
    extensions: BTreeMap<String, Value>,
}

#[derive(Clone, Debug)]
pub struct DraftState {
    context: DraftContext,
    revision: u64,
    slots: BTreeMap<DraftScope, Slot>,
    extensions: BTreeMap<String, Value>,
}
impl DraftState {
    pub fn new(context: DraftContext) -> Result<Self> {
        context.validate()?;
        Ok(Self {
            context,
            revision: 0,
            slots: BTreeMap::new(),
            extensions: BTreeMap::new(),
        })
    }

    pub fn from_json(context: DraftContext, bytes: &[u8]) -> Result<Self> {
        context.validate()?;
        if bytes.len() > MAX_STATE_BYTES {
            return Err(DraftError::LimitExceeded);
        }
        validate_raw_json(bytes)?;
        let envelope: Envelope = serde_json::from_slice(bytes).map_err(json_error)?;
        if envelope.format != "nexus.messaging.drafts" {
            return Err(DraftError::InvalidSnapshot("incorrect format".into()));
        }
        if envelope.version != 1 {
            return Err(DraftError::UnsupportedVersion(envelope.version));
        }
        if envelope.context.account_id != context.account_id {
            return Err(DraftError::AccountMismatch);
        }
        if envelope.context.actor_id != context.actor_id {
            return Err(DraftError::ActorMismatch);
        }
        let mut state = Self::new(context)?;
        state.revision = envelope.revision;
        state.extensions = envelope.extensions;
        for slot in envelope.slots {
            if state.slots.insert(slot.scope.clone(), slot).is_some() {
                return Err(DraftError::InvalidSnapshot("duplicate scope".into()));
            }
        }
        state.validate()?;
        Ok(state)
    }

    pub fn snapshot_json(&self) -> Result<Vec<u8>> {
        self.validate()?;
        let bytes = serde_json::to_vec(&Envelope {
            format: "nexus.messaging.drafts".into(),
            version: 1,
            context: self.context.clone(),
            revision: self.revision,
            slots: self.slots.values().cloned().collect(),
            extensions: self.extensions.clone(),
        })
        .map_err(json_error)?;
        if bytes.len() > MAX_STATE_BYTES {
            return Err(DraftError::LimitExceeded);
        }
        Ok(bytes)
    }

    pub fn context(&self) -> &DraftContext {
        &self.context
    }
    pub fn revision(&self) -> u64 {
        self.revision
    }
    pub fn scopes(&self) -> Vec<DraftScope> {
        self.slots.keys().cloned().collect()
    }

    /// Commands: read; save(operationID, expectedRevision, atMilliseconds,
    /// document); clear/consume(operationID, expectedRevision, atMilliseconds,
    /// draftID). Mutation results are exact, durable retry receipts. Receipt
    /// limits reject further writes instead of evicting identity fences.
    pub fn execute(&mut self, scope: &DraftScope, command: Value) -> Result<Value> {
        self.require_scope(scope)?;
        bounded_value(&command, MAX_STATE_BYTES)?;
        let object = command
            .as_object()
            .ok_or(DraftError::InvalidInput("command must be an object"))?;
        let op = string(&command, "op")?;
        if op == "read" {
            if object.len() != 1 {
                return Err(DraftError::InvalidInput("unexpected read fields"));
            }
            return Ok(self.read(scope));
        }
        let allowed = match op {
            "save" => [
                "op",
                "operationID",
                "expectedRevision",
                "atMilliseconds",
                "document",
            ],
            "clear" | "consume" => [
                "op",
                "operationID",
                "expectedRevision",
                "atMilliseconds",
                "draftID",
            ],
            _ => return Err(DraftError::InvalidInput("unknown command")),
        };
        if object.len() != allowed.len()
            || object.keys().any(|key| !allowed.contains(&key.as_str()))
        {
            return Err(DraftError::InvalidInput("unexpected command fields"));
        }
        let operation = string(&command, "operationID")?;
        identifier(operation)?;
        let fingerprint = fingerprint(&command)?;
        if let Some(receipt) = self
            .slots
            .get(scope)
            .and_then(|s| s.receipts.get(operation))
        {
            return if receipt.fingerprint == fingerprint {
                Ok(receipt.result.clone())
            } else {
                Err(DraftError::IdempotencyConflict)
            };
        }
        let expected = command["expectedRevision"]
            .as_u64()
            .ok_or(DraftError::InvalidInput("invalid expected revision"))?;
        let current = self.slots.get(scope);
        if expected != current.map_or(0, |slot| slot.revision) {
            return Err(DraftError::Conflict);
        }
        timestamp(&command["atMilliseconds"])?;
        let mut next = self.clone();
        let slot = next.slots.entry(scope.clone()).or_insert_with(|| Slot {
            scope: scope.clone(),
            revision: 0,
            draft: None,
            at_milliseconds: Value::Null,
            retired_draft_ids: BTreeSet::new(),
            receipts: BTreeMap::new(),
            extensions: BTreeMap::new(),
        });
        let prior_retired = slot.retired_draft_ids.clone();
        let consumed = match op {
            "save" => {
                let document = &command["document"];
                validate_document(scope, document)?;
                let id = draft_id(document)?;
                if slot.retired_draft_ids.contains(&id) {
                    return Err(DraftError::StaleDraft);
                }
                if let Some(old) = &slot.draft {
                    let old_id = draft_id(old)?;
                    if old_id != id {
                        slot.retired_draft_ids.insert(old_id);
                    }
                }
                slot.draft = Some(document.clone());
                None
            }
            "clear" | "consume" => {
                let id = uuid(string(&command, "draftID")?)?;
                if let Some(current) = &slot.draft {
                    if draft_id(current)? != id {
                        return Err(DraftError::StaleDraft);
                    }
                } else if op == "consume" {
                    return Err(DraftError::NotFound);
                }
                let previous = slot.draft.take();
                slot.retired_draft_ids.insert(id);
                if op == "consume" { previous } else { None }
            }
            _ => unreachable!(),
        };
        slot.revision = slot
            .revision
            .checked_add(1)
            .ok_or(DraftError::CounterExhausted)?;
        slot.at_milliseconds = command["atMilliseconds"].clone();
        let mut result = json!({"revision":slot.revision,"draft":slot.draft});
        if let Some(consumed) = consumed {
            result["consumed"] = consumed;
        }
        slot.receipts.insert(
            operation.into(),
            Receipt {
                fingerprint,
                result: result.clone(),
                retired_draft_ids: slot
                    .retired_draft_ids
                    .difference(&prior_retired)
                    .cloned()
                    .collect(),
                extensions: BTreeMap::new(),
            },
        );
        next.revision = next
            .revision
            .checked_add(1)
            .ok_or(DraftError::CounterExhausted)?;
        next.snapshot_json()?;
        *self = next;
        Ok(result)
    }

    fn read(&self, scope: &DraftScope) -> Value {
        match self.slots.get(scope) {
            Some(slot) => json!({"revision":slot.revision,"draft":slot.draft}),
            None => json!({"revision":0,"draft":null}),
        }
    }
    fn require_scope(&self, scope: &DraftScope) -> Result<()> {
        scope.validate()?;
        if scope.account_id != self.context.account_id {
            return Err(DraftError::AccountMismatch);
        }
        if scope.actor_id != self.context.actor_id {
            return Err(DraftError::ActorMismatch);
        }
        Ok(())
    }
    fn validate(&self) -> Result<()> {
        self.context.validate()?;
        if self.slots.len() > MAX_SLOTS {
            return Err(DraftError::LimitExceeded);
        }
        let mut revisions = 0u64;
        for slot in self.slots.values() {
            self.require_scope(&slot.scope)?;
            if slot.revision == 0 || slot.revision != slot.receipts.len() as u64 {
                return Err(DraftError::InvalidSnapshot("invalid slot revision".into()));
            }
            revisions = revisions
                .checked_add(slot.revision)
                .ok_or(DraftError::CounterExhausted)?;
            timestamp(&slot.at_milliseconds)?;
            if slot.receipts.len() > MAX_RECEIPTS_PER_SLOT
                || slot.retired_draft_ids.len() > MAX_RETIRED_PER_SLOT
            {
                return Err(DraftError::LimitExceeded);
            }
            for id in &slot.retired_draft_ids {
                if uuid(id)? != *id {
                    return Err(DraftError::InvalidSnapshot(
                        "noncanonical retired identity".into(),
                    ));
                }
            }
            if let Some(document) = &slot.draft {
                validate_document(&slot.scope, document)?;
                if slot.retired_draft_ids.contains(&draft_id(document)?) {
                    return Err(DraftError::InvalidSnapshot("retired active draft".into()));
                }
            }
            let mut seen = BTreeSet::new();
            let mut retired = BTreeSet::new();
            for (id, receipt) in &slot.receipts {
                identifier(id)?;
                if receipt.fingerprint.len() != 64
                    || !receipt.fingerprint.bytes().all(|b| b.is_ascii_hexdigit())
                {
                    return Err(DraftError::InvalidSnapshot(
                        "invalid operation fingerprint".into(),
                    ));
                }
                let revision = receipt
                    .result
                    .get("revision")
                    .and_then(Value::as_u64)
                    .ok_or_else(|| {
                        DraftError::InvalidSnapshot("invalid receipt revision".into())
                    })?;
                if revision == 0 || revision > slot.revision || !seen.insert(revision) {
                    return Err(DraftError::InvalidSnapshot(
                        "duplicate receipt revision".into(),
                    ));
                }
                if revision == slot.revision
                    && receipt.result.get("draft") != Some(&json!(slot.draft))
                {
                    return Err(DraftError::InvalidSnapshot(
                        "latest receipt differs from draft".into(),
                    ));
                }
                retired.extend(receipt.retired_draft_ids.iter().cloned());
                if !receipt
                    .result
                    .get("draft")
                    .is_some_and(|v| v.is_null() || v.is_object())
                {
                    return Err(DraftError::InvalidSnapshot("invalid receipt draft".into()));
                }
                for name in ["draft", "consumed"] {
                    if let Some(document) = receipt.result.get(name).filter(|v| !v.is_null()) {
                        validate_document(&slot.scope, document)?;
                    }
                }
            }
            if retired != slot.retired_draft_ids {
                return Err(DraftError::InvalidSnapshot(
                    "retired identities differ from receipts".into(),
                ));
            }
        }
        if revisions != self.revision {
            return Err(DraftError::InvalidSnapshot("invalid state revision".into()));
        }
        Ok(())
    }
}

/// Validate interpreted fields while retaining every other field verbatim.
/// Structural content/selection and native state are deliberately opaque: this
/// contract stores them, but does not yet edit tables, formulae or code blocks.
pub fn validate_document(scope: &DraftScope, document: &Value) -> Result<()> {
    scope.validate()?;
    if !document.is_object() {
        return Err(DraftError::InvalidInput("document must be an object"));
    }
    bounded_value(document, MAX_DOCUMENT_BYTES)?;
    draft_id(document)?;
    for (field, expected) in [
        ("accountID", scope.account_id.as_str()),
        ("actorID", scope.actor_id.as_str()),
        ("chatID", scope.chat_id.as_str()),
    ] {
        if document
            .get(field)
            .is_some_and(|value| value.as_str() != Some(expected))
        {
            return Err(DraftError::InvalidInput("document scope mismatch"));
        }
    }
    if let Some(thread) = document.get("threadID") {
        let matches = match (&scope.thread_id, thread) {
            (None, Value::Null) => true,
            (Some(expected), Value::String(actual)) => expected == actual,
            _ => false,
        };
        if !matches {
            return Err(DraftError::InvalidInput("document thread mismatch"));
        }
    }
    let text = match document.get("text") {
        None | Some(Value::Null) => "",
        Some(Value::String(text)) => text,
        _ => return Err(DraftError::InvalidInput("text must be a string")),
    };
    rich_text(text, document.get("entities"))?;
    if let Some(selection) = present(document, "selection") {
        range(text, selection)?;
    }
    for key in ["reply", "forwarding", "editing", "scrollAnchor"] {
        if let Some(value) = present(document, key) {
            object(value)?;
            if value
                .get("accountID")
                .is_some_and(|v| v.as_str() != Some(&scope.account_id))
            {
                return Err(DraftError::AccountMismatch);
            }
        }
    }
    if let Some(reply) = present(document, "reply") {
        optional_identifier(reply, "messageID")?;
        optional_identifier(reply, "chatID")?;
        optional_identifier(reply, "threadID")?;
        if let Some(quote) = present(reply, "quote") {
            object(quote)?;
            rich_text(string(quote, "text")?, quote.get("entities"))?;
            if let Some(offset) = present(quote, "offset") {
                unsigned(offset)?;
            }
        }
    }
    if let Some(edit) = present(document, "editing") {
        optional_identifier(edit, "messageID")?;
    }
    if let Some(forwarding) = present(document, "forwarding") {
        optional_identifier(forwarding, "sourceChatID")?;
        if let Some(ids) = present(forwarding, "messageIDs") {
            for id in array(ids)? {
                identifier(
                    id.as_str()
                        .ok_or(DraftError::InvalidInput("invalid forward ID"))?,
                )?;
            }
        }
    }
    if let Some(media) = present(document, "media") {
        let mut ids = BTreeSet::new();
        for descriptor in array(media)? {
            object(descriptor)?;
            let id = string(descriptor, "id")?;
            identifier(id)?;
            if !ids.insert(id) {
                return Err(DraftError::InvalidInput("duplicate media ID"));
            }
            if descriptor
                .get("accountID")
                .is_some_and(|v| v.as_str() != Some(&scope.account_id))
            {
                return Err(DraftError::AccountMismatch);
            }
            for key in ["byteCount", "width", "height"] {
                if let Some(number) = present(descriptor, key) {
                    unsigned(number)?;
                }
            }
            if let Some(duration) = present(descriptor, "durationMilliseconds") {
                timestamp(duration)?;
                if duration.as_f64().is_some_and(|value| value < 0.0) {
                    return Err(DraftError::InvalidInput("negative media duration"));
                }
            }
        }
    }
    if let Some(anchor) = present(document, "scrollAnchor") {
        optional_identifier(anchor, "messageID")?;
        if let Some(offset) = present(anchor, "offset") {
            timestamp(offset)?;
        }
    }
    for flag in ["silent", "silentPosting"] {
        if present(document, flag).is_some_and(|value| !value.is_boolean()) {
            return Err(DraftError::InvalidInput("silent flag must be Boolean"));
        }
    }
    for language in ["language", "inputLanguage"] {
        if present(document, language).is_some_and(|value| !value.is_string()) {
            return Err(DraftError::InvalidInput("language must be a string"));
        }
    }
    Ok(())
}

fn rich_text(text: &str, entities: Option<&Value>) -> Result<()> {
    if let Some(entities) = entities.filter(|v| !v.is_null()) {
        let boundaries = utf16_boundaries(text);
        for entity in array(entities)? {
            object(entity)?;
            identifier(string(entity, "type")?)?;
            if unsigned(&entity["length"])? == 0 {
                return Err(DraftError::InvalidInput("empty entity range"));
            }
            range_with_boundaries(&boundaries, entity)?;
        }
    }
    Ok(())
}

fn range(text: &str, value: &Value) -> Result<()> {
    range_with_boundaries(&utf16_boundaries(text), value)
}
fn utf16_boundaries(text: &str) -> Vec<u64> {
    let mut position = 0u64;
    std::iter::once(0)
        .chain(text.chars().map(|character| {
            position += character.len_utf16() as u64;
            position
        }))
        .collect()
}
fn range_with_boundaries(boundaries: &[u64], value: &Value) -> Result<()> {
    object(value)?;
    let offset = unsigned(&value["offset"])?;
    let length = unsigned(&value["length"])?;
    let end = offset
        .checked_add(length)
        .ok_or(DraftError::InvalidInput("range overflow"))?;
    if boundaries.binary_search(&offset).is_err() || boundaries.binary_search(&end).is_err() {
        return Err(DraftError::InvalidInput(
            "UTF-16 range splits a scalar or exceeds text",
        ));
    }
    Ok(())
}

fn identifier(value: &str) -> Result<()> {
    if value.is_empty() || value.len() > MAX_IDENTIFIER_BYTES || value.contains('\0') {
        Err(DraftError::InvalidInput("invalid opaque identifier"))
    } else {
        Ok(())
    }
}
fn uuid(value: &str) -> Result<String> {
    if value.len() != 36
        || !value.bytes().enumerate().all(|(i, b)| {
            if [8, 13, 18, 23].contains(&i) {
                b == b'-'
            } else {
                b.is_ascii_hexdigit()
            }
        })
    {
        return Err(DraftError::InvalidInput("invalid draft identity"));
    }
    Ok(value.to_ascii_lowercase())
}
fn draft_id(document: &Value) -> Result<String> {
    uuid(string(document, "id")?)
}
fn string<'a>(value: &'a Value, key: &str) -> Result<&'a str> {
    value
        .get(key)
        .and_then(Value::as_str)
        .ok_or(DraftError::InvalidInput("missing string"))
}
fn object(value: &Value) -> Result<()> {
    if value.is_object() {
        Ok(())
    } else {
        Err(DraftError::InvalidInput("expected object"))
    }
}
fn array(value: &Value) -> Result<&Vec<Value>> {
    value
        .as_array()
        .ok_or(DraftError::InvalidInput("expected array"))
}
fn unsigned(value: &Value) -> Result<u64> {
    value
        .as_u64()
        .ok_or(DraftError::InvalidInput("expected unsigned integer"))
}
fn present<'a>(value: &'a Value, key: &str) -> Option<&'a Value> {
    value.get(key).filter(|value| !value.is_null())
}
fn optional_identifier(value: &Value, key: &str) -> Result<()> {
    if let Some(value) = present(value, key) {
        identifier(
            value
                .as_str()
                .ok_or(DraftError::InvalidInput("invalid identifier field"))?,
        )?;
    }
    Ok(())
}
fn timestamp(value: &Value) -> Result<()> {
    if value.as_f64().is_some_and(f64::is_finite) {
        Ok(())
    } else {
        Err(DraftError::InvalidInput(
            "expected finite numeric timestamp",
        ))
    }
}
fn fingerprint(value: &Value) -> Result<String> {
    let bytes = serde_json::to_vec(value).map_err(json_error)?;
    Ok(Sha256::digest(bytes)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect())
}
fn bounded_value(value: &Value, limit: usize) -> Result<()> {
    let mut stack = vec![(value, 0usize)];
    while let Some((value, depth)) = stack.pop() {
        if depth > 64 {
            return Err(DraftError::LimitExceeded);
        }
        match value {
            Value::Array(values) => stack.extend(values.iter().map(|v| (v, depth + 1))),
            Value::Object(values) => {
                if values.contains_key(RESERVED_JSON_KEY) {
                    return Err(DraftError::InvalidInput("reserved JSON object key"));
                }
                stack.extend(values.values().map(|v| (v, depth + 1)));
            }
            _ => {}
        }
    }
    if serde_json::to_vec(value).map_err(json_error)?.len() > limit {
        return Err(DraftError::LimitExceeded);
    }
    Ok(())
}
fn json_error(error: serde_json::Error) -> DraftError {
    DraftError::InvalidSnapshot(error.to_string())
}

/// Parse raw FFI command bytes before any generic map can discard duplicate
/// fields. Unknown document fields and arbitrary-precision numbers survive.
/// The serde_json internal number-marker object key is rejected explicitly,
/// because its generic Value decoder would otherwise change object shape.
pub fn parse_command_json(bytes: &[u8]) -> Result<Value> {
    if bytes.len() > MAX_STATE_BYTES {
        return Err(DraftError::LimitExceeded);
    }
    validate_raw_json(bytes)?;
    let value: Value = serde_json::from_slice(bytes).map_err(json_error)?;
    bounded_value(&value, MAX_STATE_BYTES)?;
    Ok(value)
}

fn validate_raw_json(bytes: &[u8]) -> Result<()> {
    serde_json::from_slice::<UniqueJson>(bytes).map_err(json_error)?;
    // Check actual string keys in the source. The validation visitor also sees
    // synthetic number-marker maps for large numbers, which must stay allowed.
    let mut index = 0;
    while index < bytes.len() {
        if bytes[index] != b'"' {
            index += 1;
            continue;
        }
        let start = index;
        index += 1;
        while index < bytes.len() {
            if bytes[index] == b'\\' {
                index += 2;
            } else if bytes[index] == b'"' {
                index += 1;
                break;
            } else {
                index += 1;
            }
        }
        let mut after = index;
        while after < bytes.len() && bytes[after].is_ascii_whitespace() {
            after += 1;
        }
        if after < bytes.len() && bytes[after] == b':' {
            let key: String = serde_json::from_slice(&bytes[start..index]).map_err(json_error)?;
            if key == RESERVED_JSON_KEY {
                return Err(DraftError::InvalidInput("reserved JSON object key"));
            }
        }
    }
    Ok(())
}

/// A validation pass rejects duplicate keys before any map can overwrite one.
struct UniqueJson;
impl<'de> Deserialize<'de> for UniqueJson {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> std::result::Result<Self, D::Error> {
        use serde::de::{MapAccess, SeqAccess, Visitor};
        struct UniqueVisitor;
        impl<'de> Visitor<'de> for UniqueVisitor {
            type Value = UniqueJson;
            fn expecting(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
                f.write_str("JSON with unique keys")
            }
            fn visit_bool<E>(self, _: bool) -> std::result::Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_i64<E>(self, _: i64) -> std::result::Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_u64<E>(self, _: u64) -> std::result::Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_f64<E>(self, _: f64) -> std::result::Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_str<E>(self, _: &str) -> std::result::Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_string<E>(self, _: String) -> std::result::Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_unit<E>(self) -> std::result::Result<UniqueJson, E> {
                Ok(UniqueJson)
            }
            fn visit_seq<A: SeqAccess<'de>>(
                self,
                mut values: A,
            ) -> std::result::Result<UniqueJson, A::Error> {
                while values.next_element::<UniqueJson>()?.is_some() {}
                Ok(UniqueJson)
            }
            fn visit_map<A: MapAccess<'de>>(
                self,
                mut values: A,
            ) -> std::result::Result<UniqueJson, A::Error> {
                let mut keys = BTreeSet::new();
                while let Some(key) = values.next_key::<String>()? {
                    if !keys.insert(key) {
                        return Err(serde::de::Error::custom("duplicate JSON key"));
                    }
                    values.next_value::<UniqueJson>()?;
                }
                Ok(UniqueJson)
            }
        }
        deserializer.deserialize_any(UniqueVisitor)
    }
}
