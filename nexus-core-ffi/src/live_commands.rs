//! The live producer uses the existing C response ownership boundary. Request
//! JSON is duplicate-key checked and every native projection has a durable op ID.
use crate::engine::{ApiError, storage_error};
use nexus_core::messaging::draft::DraftContext;
use nexus_core::storage::live_commands::{Error, LiveCommandRepository, Scope, parse};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;

#[derive(Deserialize)]
#[serde(tag = "op", deny_unknown_fields)]
pub(super) enum Command {
    #[serde(rename = "messaging_live_command_open")]
    Open {
        path: String,
        context: DraftContext,
        source_id: String,
        source_epoch: String,
        #[serde(default)]
        require_existing: bool,
    },
    #[serde(rename = "messaging_live_command_close")]
    Close { session: u64 },
    #[serde(rename = "messaging_live_command_reload")]
    Reload { session: u64 },
    #[serde(rename = "messaging_live_command_status")]
    Status { session: u64 },
    #[serde(rename = "messaging_live_command_draft_current")]
    DraftCurrent { session: u64, scope: Scope },
    #[serde(rename = "messaging_live_command_draft_save")]
    DraftSave { session: u64, request_json: String },
    #[serde(rename = "messaging_live_command_admit")]
    Admit {
        session: u64,
        request_json: String,
        #[serde(default)]
        outbox_session: Option<u64>,
    },
    #[serde(rename = "messaging_live_command_prepare")]
    Prepare { session: u64, request_json: String },
    #[serde(rename = "messaging_live_command_preparation")]
    Preparation { session: u64, operation_id: String },
    #[serde(rename = "messaging_live_command_preparations")]
    Preparations {
        session: u64,
        #[serde(default)]
        after_operation_id: Option<String>,
    },
    #[serde(rename = "messaging_live_command_pending")]
    Pending { session: u64 },
    #[serde(rename = "messaging_live_command_projected")]
    Projected { session: u64, receipt_json: String },
    #[serde(rename = "messaging_live_command_command")]
    Get { session: u64, operation_id: String },
    #[serde(rename = "messaging_live_command_dispatch_check")]
    DispatchCheck {
        session: u64,
        native_id: String,
        #[serde(default)]
        history_record: Option<nexus_core::storage::native_history::DispatchHistoryRecord>,
    },
}
impl Command {
    pub(super) fn is_open(&self) -> bool {
        matches!(self, Self::Open { .. })
    }
}
pub(super) fn execute(
    command: Command,
    sessions: &mut BTreeMap<u64, LiveCommandRepository>,
    outboxes: &mut BTreeMap<u64, nexus_core::storage::native_outbox::NativeOutboxRepository>,
    id: u64,
) -> Result<Value, ApiError> {
    let session = match &command {
        Command::Open {
            path,
            context,
            source_id,
            source_epoch,
            require_existing,
        } => {
            let repository = LiveCommandRepository::open_checked(
                path,
                context.clone(),
                source_id.clone(),
                source_epoch.clone(),
                *require_existing,
            )
            .map_err(error)?;
            let status = repository.status().map_err(error)?;
            sessions.insert(id, repository);
            return Ok(json!({"session":id,"result_json":status.to_string()}));
        }
        Command::Close { session } => {
            sessions
                .remove(session)
                .ok_or(ApiError::new("session_closed"))?;
            return Ok(json!({"closed":true}));
        }
        Command::Reload { session }
        | Command::Status { session }
        | Command::DraftCurrent { session, .. }
        | Command::DraftSave { session, .. }
        | Command::Admit { session, .. }
        | Command::Prepare { session, .. }
        | Command::Preparation { session, .. }
        | Command::Preparations { session, .. }
        | Command::Pending { session }
        | Command::Projected { session, .. }
        | Command::Get { session, .. }
        | Command::DispatchCheck { session, .. } => *session,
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
        Command::Reload { .. } => repository.reload(),
        Command::Status { .. } => repository.status(),
        Command::DraftCurrent { scope, .. } => repository.draft_current(&scope),
        Command::DraftSave { request_json, .. } => {
            parse(request_json.as_bytes()).and_then(|r| repository.draft_save(&r))
        }
        Command::Admit {
            request_json,
            outbox_session,
            ..
        } => match outbox_session {
            Some(id) => {
                let outbox = outboxes
                    .get_mut(&id)
                    .ok_or(ApiError::new("session_closed"))?;
                parse(request_json.as_bytes()).and_then(|r| repository.admit_resend(&r, outbox))
            }
            None => parse(request_json.as_bytes()).and_then(|r| repository.admit(&r)),
        },
        Command::Prepare { request_json, .. } => {
            parse(request_json.as_bytes()).and_then(|r| repository.prepare(&r))
        }
        Command::Preparation { operation_id, .. } => repository.preparation(&operation_id),
        Command::Preparations {
            after_operation_id, ..
        } => repository.preparations(after_operation_id.as_deref()),
        Command::Pending { .. } => repository.pending(),
        Command::Projected { receipt_json, .. } => {
            parse(receipt_json.as_bytes()).and_then(|r| repository.projected(&r))
        }
        Command::Get { operation_id, .. } => repository.command(&operation_id),
        Command::DispatchCheck {
            native_id,
            history_record,
            ..
        } => repository.dispatch_check_with_record(&native_id, history_record.as_ref()),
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
        Error::InvalidInput => ApiError::new("invalid_input"),
        Error::InvalidDatabase => ApiError::new("invalid_database"),
        Error::WrongOwner => ApiError::new("permission_denied"),
        Error::WrongSource => ApiError::new("source_mismatch"),
        Error::Conflict => ApiError::new("conflict"),
        Error::StaleDraft => ApiError::new("stale_draft"),
        Error::AlreadyConsumed => ApiError::new("already_consumed"),
        Error::NotFound => ApiError::new("not_found"),
        Error::InvalidTransition => ApiError::new("invalid_transition"),
        Error::MissingMedia => ApiError::new("missing_media"),
        Error::ReloadRequired => ApiError {
            code: "reload_required",
            reload_required: true,
            message: None,
        },
    }
}
