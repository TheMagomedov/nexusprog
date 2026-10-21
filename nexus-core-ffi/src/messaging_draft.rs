//! Isolated rich composer draft foundation. No native UI or old storage is
//! connected here. Raw JSON replies avoid narrowing unknown metadata in Swift.
use crate::engine::{ApiError, storage_error};
use nexus_core::messaging::draft::{DraftContext, DraftError, DraftScope, parse_command_json};
use nexus_core::storage::messaging_drafts::{DraftRepository, Error};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::path::Path;

#[derive(Deserialize)]
#[serde(tag = "op", deny_unknown_fields)]
pub(super) enum Command {
    #[serde(rename = "messaging_draft_open")]
    Open { path: String, context: DraftContext },
    #[serde(rename = "messaging_draft_close")]
    Close { session: u64 },
    #[serde(rename = "messaging_draft_execute")]
    Execute {
        session: u64,
        scope: DraftScope,
        command_json: String,
    },
    #[serde(rename = "messaging_draft_reload")]
    Reload { session: u64 },
    #[serde(rename = "messaging_draft_snapshot")]
    Snapshot { session: u64, scope: DraftScope },
}

impl Command {
    pub(super) fn is_open(&self) -> bool {
        matches!(self, Self::Open { .. })
    }
}

pub(super) fn execute(
    command: Command,
    sessions: &mut BTreeMap<u64, DraftRepository>,
    id: u64,
) -> Result<Value, ApiError> {
    let session = match &command {
        Command::Open { path, context } => {
            if !Path::new(path).is_absolute() {
                return Err(ApiError::new("invalid_path"));
            }
            let repository = DraftRepository::open(path, context.clone()).map_err(error)?;
            sessions.insert(id, repository);
            return Ok(json!({"session":id}));
        }
        Command::Close { session } => {
            sessions
                .remove(session)
                .ok_or(ApiError::new("session_closed"))?;
            return Ok(json!({"closed":true}));
        }
        Command::Execute { session, .. }
        | Command::Reload { session }
        | Command::Snapshot { session, .. } => *session,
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
    let result = match command {
        Command::Execute {
            scope,
            command_json,
            ..
        } => parse_command_json(command_json.as_bytes())
            .map_err(Error::Domain)
            .and_then(|command| repository.execute(&scope, command))
            .map(|value| json!({"result_json":value.to_string()})),
        Command::Snapshot { scope, .. } => repository
            .snapshot(&scope)
            .map(|bytes| {
                // The storage API returns validated UTF-8 domain JSON. Lossy string
                // conversion would violate the contract, so never repair bytes.
                String::from_utf8(bytes).map(|value| json!({"snapshot_json":value}))
            })
            .and_then(|value| value.map_err(|_| Error::InvalidDatabase)),
        Command::Reload { .. } => repository.reload().map(|()| json!({"reloaded":true})),
        Command::Open { .. } | Command::Close { .. } => unreachable!(),
    };
    result.map_err(|source| {
        let mut mapped = error(source);
        mapped.reload_required |= repository.requires_reload();
        mapped
    })
}

fn error(source: Error) -> ApiError {
    match source {
        Error::Storage(source) => storage_error(source),
        Error::Domain(DraftError::InvalidInput(message)) => ApiError {
            code: "invalid_input",
            reload_required: false,
            message: Some(message),
        },
        Error::Domain(source) => ApiError::new(match source {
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
        Error::WrongOwner => ApiError::new("permission_denied"),
        Error::InvalidDatabase => ApiError::new("invalid_database"),
        Error::UnsupportedVersion(_) => ApiError::new("unsupported_schema"),
        Error::ReloadRequired => ApiError {
            code: "reload_required",
            reload_required: true,
            message: None,
        },
        Error::Sqlite(_) | Error::Io(_) => ApiError::new("storage_error"),
    }
}
