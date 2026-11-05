//! Exact-source native queue ledger; these requests never authorize networking.
use crate::engine::{ApiError, storage_error};
use nexus_core::messaging::draft::{DraftContext, parse_command_json};
use nexus_core::storage::native_history::{CommittedCursor, DraftCursor, NativeHistoryRepository};
use nexus_core::storage::native_outbox::{
    ControlRequest, DispatchAdmissionRequest, Error, NativeOutboxRepository, Receipt,
};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;
fn nullable<'de, D: serde::Deserializer<'de>, T: Deserialize<'de>>(
    d: D,
) -> Result<Option<T>, D::Error> {
    Option::<T>::deserialize(d)
}
#[derive(Deserialize)]
#[serde(tag = "op", deny_unknown_fields)]
pub(super) enum Command {
    #[serde(rename = "messaging_native_outbox_open")]
    Open {
        path: String,
        context: DraftContext,
        source_id: String,
        source_epoch: String,
        #[serde(deserialize_with = "nullable")]
        acknowledged_cursor: Option<Receipt>,
    },
    #[serde(rename = "messaging_native_outbox_close")]
    Close { session: u64 },
    #[serde(rename = "messaging_native_outbox_prepare")]
    Prepare {
        session: u64,
        history_session: u64,
        expected_cursor: CommittedCursor,
        #[serde(deserialize_with = "nullable")]
        expected_draft_cursor: Option<DraftCursor>,
    },
    #[serde(rename = "messaging_native_outbox_commit")]
    Commit { session: u64, receipt_json: String },
    #[serde(rename = "messaging_native_outbox_status")]
    Status { session: u64 },
    #[serde(rename = "messaging_native_outbox_reload")]
    Reload { session: u64 },
    #[serde(rename = "messaging_native_outbox_page")]
    Page {
        session: u64,
        expected_cursor: Receipt,
        #[serde(deserialize_with = "nullable")]
        after_queue_key: Option<String>,
        limit: usize,
    },
    #[serde(rename = "messaging_native_outbox_candidate")]
    Candidate { session: u64, candidate_id: String },
    #[serde(rename = "messaging_native_outbox_control")]
    Control { session: u64, command_json: String },
    #[serde(rename = "messaging_native_outbox_dispatch_admit")]
    DispatchAdmit { session: u64, command_json: String },
}
impl Command {
    pub(super) fn is_open(&self) -> bool {
        matches!(self, Self::Open { .. })
    }
}
pub(super) fn execute(
    command: Command,
    sessions: &mut BTreeMap<u64, NativeOutboxRepository>,
    histories: &mut BTreeMap<u64, NativeHistoryRepository>,
    id: u64,
) -> Result<Value, ApiError> {
    let session = match &command {
        Command::Open {
            path,
            context,
            source_id,
            source_epoch,
            acknowledged_cursor,
        } => {
            let mut r = NativeOutboxRepository::open(
                path,
                context.clone(),
                source_id.clone(),
                source_epoch.clone(),
                acknowledged_cursor.clone(),
            )
            .map_err(error)?;
            let value = r.status().map_err(error)?;
            sessions.insert(id, r);
            return Ok(json!({"session":id,"result_json":value.to_string()}));
        }
        Command::Close { session } => {
            sessions
                .remove(session)
                .ok_or(ApiError::new("session_closed"))?;
            return Ok(json!({"closed":true}));
        }
        Command::Prepare { session, .. }
        | Command::Commit { session, .. }
        | Command::Status { session }
        | Command::Reload { session }
        | Command::Page { session, .. }
        | Command::Candidate { session, .. }
        | Command::Control { session, .. }
        | Command::DispatchAdmit { session, .. } => *session,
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
        Command::Prepare {
            history_session,
            expected_cursor,
            expected_draft_cursor,
            ..
        } => {
            let history = histories
                .get_mut(&history_session)
                .ok_or(ApiError::new("session_closed"))?;
            repository.prepare(history, &expected_cursor, expected_draft_cursor.as_ref())
        }
        Command::Commit { receipt_json, .. } => {
            Receipt::parse(receipt_json.as_bytes()).and_then(|receipt| repository.commit(&receipt))
        }
        Command::Status { .. } => repository.status(),
        Command::Reload { .. } => repository.reload(),
        Command::Page {
            expected_cursor,
            after_queue_key,
            limit,
            ..
        } => repository.page(&expected_cursor, after_queue_key.as_deref(), limit),
        Command::Candidate { candidate_id, .. } => repository.candidate(&candidate_id),
        Command::Control { command_json, .. } => {
            let parsed: Result<ControlRequest, Error> = if command_json.len() > 65536 {
                Err(Error::InvalidInput)
            } else {
                parse_command_json(command_json.as_bytes())
                    .map_err(|_| Error::InvalidInput)
                    .and_then(|v| serde_json::from_value(v).map_err(|_| Error::InvalidInput))
            };
            parsed.and_then(|r| repository.control(&r))
        }
        Command::DispatchAdmit { command_json, .. } => {
            let parsed: Result<DispatchAdmissionRequest, Error> =
                if command_json.len() > 32 * 1024 * 1024 {
                    Err(Error::InvalidInput)
                } else {
                    parse_command_json(command_json.as_bytes())
                        .map_err(|_| Error::InvalidInput)
                        .and_then(|value| {
                            serde_json::from_value(value).map_err(|_| Error::InvalidInput)
                        })
                };
            parsed.and_then(|request| repository.dispatch_admit(&request))
        }
        Command::Open { .. } | Command::Close { .. } => unreachable!(),
    };
    result
        .map(|v| json!({"result_json":v.to_string()}))
        .map_err(|e| {
            let mut e = error(e);
            e.reload_required |= repository.requires_reload();
            e
        })
}
fn error(e: Error) -> ApiError {
    match e {
        Error::Storage(e) => storage_error(e),
        Error::Sqlite(_) | Error::Io(_) => ApiError::new("storage_error"),
        Error::History(e) => crate::native_history::error(e),
        Error::InvalidInput => ApiError::new("invalid_input"),
        Error::InvalidDatabase => ApiError::new("invalid_database"),
        Error::WrongOwner => ApiError::new("permission_denied"),
        Error::WrongSource => ApiError::new("source_mismatch"),
        Error::Conflict => ApiError::new("conflict"),
        Error::ProjectionPending => ApiError::new("projection_pending"),
        Error::NotFound => ApiError::new("not_found"),
        Error::StaleAttempt => ApiError::new("stale_attempt"),
        Error::InvalidTransition => ApiError::new("invalid_transition"),
        Error::SnapshotTooLarge => ApiError::new("snapshot_too_large"),
        Error::ReloadRequired => ApiError {
            code: "reload_required",
            reload_required: true,
            message: None,
        },
    }
}
