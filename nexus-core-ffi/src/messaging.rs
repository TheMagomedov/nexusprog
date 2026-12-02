//! Isolated messaging-store qualification. No native writer or network worker
//! is attached. Rich JSON crosses as UTF-8 strings to retain unknown numbers.
use crate::engine::{ApiError, storage_error};
use nexus_core::messaging::draft::{DraftContext, DraftError, DraftScope, parse_command_json};
use nexus_core::messaging::history::{HistoryError, MessageScope, parse_record_json};
use nexus_core::storage::messaging::{Error, MessagingRepository, OperationWindowEvidence};
use nexus_core::storage::messaging_drafts;
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::path::Path;

#[derive(Deserialize)]
#[serde(tag = "op", deny_unknown_fields)]
pub(super) enum Command {
    #[serde(rename = "messaging_open")]
    Open { path: String, context: DraftContext },
    #[serde(rename = "messaging_close")]
    Close { session: u64 },
    #[serde(rename = "messaging_reload")]
    Reload { session: u64 },
    #[serde(rename = "messaging_import_package")]
    ImportPackage { session: u64, source_path: String },
    #[serde(rename = "messaging_draft_call")]
    DraftExecute {
        session: u64,
        scope: DraftScope,
        command_json: String,
    },
    #[serde(rename = "messaging_enqueue_from_draft")]
    Enqueue {
        session: u64,
        scope: MessageScope,
        operation_id: String,
        expected_draft_revision: u64,
        draft_id: String,
        at_milliseconds: i64,
        documents_json: String,
    },
    #[serde(rename = "messaging_history")]
    History {
        session: u64,
        scope: MessageScope,
        after_json: Option<String>,
        limit: usize,
    },
    #[serde(rename = "messaging_outbox_page")]
    OutboxPage {
        session: u64,
        after_json: Option<String>,
        limit: usize,
    },
    #[serde(rename = "messaging_read_operation_status")]
    ReadOperationStatus {
        session: u64,
        scope: MessageScope,
        message_key: String,
        request_account_id: String,
        operation_id: String,
        http_status: u16,
        body: String,
    },
    #[serde(rename = "messaging_recovery_page")]
    RecoveryPage {
        session: u64,
        after_key: Option<String>,
        limit: usize,
    },
    #[serde(rename = "messaging_recovery_operation")]
    RecoveryOperation {
        session: u64,
        scope: MessageScope,
        message_key: String,
    },
    #[serde(rename = "messaging_confirm_operation_window")]
    ConfirmOperationWindow {
        session: u64,
        scope: MessageScope,
        message_key: String,
        evidence: OperationWindowEvidence,
    },
    #[serde(rename = "messaging_outbox_execute")]
    OutboxExecute {
        session: u64,
        scope: MessageScope,
        message_key: String,
        operation_id: String,
        command_json: String,
    },
}
impl Command {
    pub(super) fn is_open(&self) -> bool {
        matches!(self, Self::Open { .. })
    }
}

pub(super) fn execute(
    command: Command,
    sessions: &mut BTreeMap<u64, MessagingRepository>,
    id: u64,
) -> Result<Value, ApiError> {
    let session = match &command {
        Command::Open { path, context } => {
            if !Path::new(path).is_absolute() {
                return Err(ApiError::new("invalid_path"));
            }
            let repository = MessagingRepository::open(path, context.clone()).map_err(error)?;
            sessions.insert(id, repository);
            return Ok(json!({"session":id,"qualification_only":true,"network_authorized":false}));
        }
        Command::Close { session } => {
            sessions
                .remove(session)
                .ok_or(ApiError::new("session_closed"))?;
            return Ok(json!({"closed":true}));
        }
        Command::Reload { session }
        | Command::ImportPackage { session, .. }
        | Command::DraftExecute { session, .. }
        | Command::Enqueue { session, .. }
        | Command::History { session, .. }
        | Command::OutboxPage { session, .. }
        | Command::RecoveryPage { session, .. }
        | Command::RecoveryOperation { session, .. }
        | Command::ConfirmOperationWindow { session, .. }
        | Command::ReadOperationStatus { session, .. }
        | Command::OutboxExecute { session, .. } => *session,
    };
    let repository = sessions
        .get_mut(&session)
        .ok_or(ApiError::new("session_closed"))?;
    if repository.requires_reload() && !matches!(command, Command::Reload { .. }) {
        return Err(ApiError {
            code: "reload_required",
            reload_required: true,
            message: None,
        });
    }
    let result =
        dispatch(repository, command).map(|value| json!({"result_json":value.to_string()}));
    result.map_err(|source| {
        let mut mapped = error(source);
        mapped.reload_required |= repository.requires_reload();
        mapped
    })
}

fn dispatch(repository: &mut MessagingRepository, command: Command) -> Result<Value, Error> {
    match command {
        Command::Reload { .. } => repository.reload().map(|()| json!({"reloaded":true})),
        Command::ImportPackage { source_path, .. } => {
            if !Path::new(&source_path).is_absolute() {
                return Err(Error::InvalidInput("absolute source path required"));
            }
            repository.import_package(source_path)
        }
        Command::DraftExecute {
            scope,
            command_json,
            ..
        } => {
            let command = parse_command_json(command_json.as_bytes())?;
            repository.draft_execute(&scope, command)
        }
        Command::Enqueue {
            scope,
            operation_id,
            expected_draft_revision,
            draft_id,
            at_milliseconds,
            documents_json,
            ..
        } => {
            let documents = parse_command_json(documents_json.as_bytes())?;
            let Value::Array(documents) = documents else {
                return Err(Error::InvalidInput("messages must be an array"));
            };
            repository.enqueue_from_draft(
                &scope,
                &operation_id,
                expected_draft_revision,
                &draft_id,
                at_milliseconds,
                documents,
            )
        }
        Command::History {
            scope,
            after_json,
            limit,
            ..
        } => {
            let after = cursor(after_json)?;
            bounded_page(repository.history(&scope, after.as_ref(), limit)?)
        }
        Command::OutboxPage {
            after_json, limit, ..
        } => {
            let after = cursor(after_json)?;
            bounded_page(repository.outbox_page(after.as_ref(), limit)?)
        }
        Command::ReadOperationStatus {
            scope,
            message_key,
            request_account_id,
            operation_id,
            http_status,
            body,
            ..
        } => {
            let decision = repository.read_operation_status(
                &scope,
                &message_key,
                &request_account_id,
                &operation_id,
                http_status,
                body.as_bytes(),
            )?;
            Ok(json!({"decision": decision, "networkAuthorized":false}))
        }
        Command::RecoveryPage {
            after_key, limit, ..
        } => repository.recovery_page(after_key.as_deref(), limit),
        Command::RecoveryOperation {
            scope, message_key, ..
        } => {
            let operation = repository.recovery_operation(&scope, &message_key)?;
            Ok(json!({"operationID": operation, "networkAuthorized":false}))
        }
        Command::ConfirmOperationWindow {
            scope,
            message_key,
            evidence,
            ..
        } => {
            let accepted = repository.confirm_operation_window(&scope, &message_key, &evidence)?;
            Ok(json!({"accepted":accepted,"networkAuthorized":false}))
        }
        Command::OutboxExecute {
            scope,
            message_key,
            operation_id,
            command_json,
            ..
        } => {
            let command = parse_record_json(command_json.as_bytes())?;
            repository.outbox_execute(&scope, &message_key, &operation_id, command)
        }
        Command::Open { .. } | Command::Close { .. } => unreachable!(),
    }
}
fn cursor(json: Option<String>) -> Result<Option<Value>, Error> {
    json.map(|json| parse_record_json(json.as_bytes()).map_err(Error::Domain))
        .transpose()
}
fn bounded_page(value: Value) -> Result<Value, Error> {
    // Reads can request up to 200 large records. Reject a too-large page before
    // encoding the string envelope; callers retry with a smaller page size.
    // Mutating operations return at most bounded draft/outbox records instead.
    if value.to_string().len() > 32 * 1024 * 1024 {
        return Err(Error::InvalidInput("page too large; reduce limit"));
    }
    Ok(value)
}
fn draft_error(source: DraftError) -> ApiError {
    match source {
        DraftError::InvalidInput(message) => ApiError {
            code: "invalid_input",
            reload_required: false,
            message: Some(message),
        },
        _ => ApiError::new(match source {
            DraftError::AccountMismatch | DraftError::ActorMismatch => "permission_denied",
            DraftError::Conflict => "conflict",
            DraftError::IdempotencyConflict => "idempotency_conflict",
            DraftError::StaleDraft => "stale_draft",
            DraftError::NotFound => "not_found",
            DraftError::CounterExhausted => "counter_exhausted",
            DraftError::LimitExceeded => "limit_exceeded",
            DraftError::InvalidSnapshot(_) => "invalid_document",
            DraftError::UnsupportedVersion(_) => "unsupported_schema",
            DraftError::InvalidInput(_) => unreachable!(),
        }),
    }
}
fn history_error(source: HistoryError) -> ApiError {
    match source {
        HistoryError::InvalidInput(message) => ApiError {
            code: "invalid_input",
            reload_required: false,
            message: Some(message),
        },
        _ => ApiError::new(match source {
            HistoryError::AccountMismatch
            | HistoryError::ActorMismatch
            | HistoryError::ScopeMismatch => "permission_denied",
            HistoryError::Conflict => "conflict",
            HistoryError::StaleAttempt => "stale_attempt",
            HistoryError::InvalidTransition => "invalid_transition",
            HistoryError::CounterExhausted => "counter_exhausted",
            HistoryError::LimitExceeded => "limit_exceeded",
            HistoryError::InvalidInput(_) => unreachable!(),
        }),
    }
}
fn error(source: Error) -> ApiError {
    match source {
        Error::Storage(source) => storage_error(source),
        Error::Draft(source) => draft_error(source),
        Error::Domain(source) => history_error(source),
        Error::DraftStorage(source) => match source {
            messaging_drafts::Error::Storage(source) => storage_error(source),
            messaging_drafts::Error::Domain(source) => draft_error(source),
            messaging_drafts::Error::WrongOwner => ApiError::new("permission_denied"),
            messaging_drafts::Error::InvalidDatabase => ApiError::new("invalid_database"),
            messaging_drafts::Error::UnsupportedVersion(_) => ApiError::new("unsupported_schema"),
            messaging_drafts::Error::ReloadRequired => ApiError {
                code: "reload_required",
                reload_required: true,
                message: None,
            },
            messaging_drafts::Error::Sqlite(_) | messaging_drafts::Error::Io(_) => {
                ApiError::new("storage_error")
            }
        },
        Error::WrongOwner => ApiError::new("permission_denied"),
        Error::Conflict => ApiError::new("conflict"),
        Error::ImportConflict => ApiError::new("import_conflict"),
        Error::SourceChanged => ApiError::new("source_changed"),
        Error::InvalidDatabase => ApiError::new("invalid_database"),
        Error::InvalidInput(message) => ApiError {
            code: "invalid_input",
            reload_required: false,
            message: Some(message),
        },
        Error::ReloadRequired => ApiError {
            code: "reload_required",
            reload_required: true,
            message: None,
        },
        Error::Sqlite(_) | Error::Io(_) => ApiError::new("storage_error"),
    }
}
