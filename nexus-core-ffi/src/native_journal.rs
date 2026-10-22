//! Safe compatibility journal operations. Successful replay acknowledges only
//! persistence in the mirror; it never grants editor or network authority.
use crate::engine::{ApiError, storage_error};
use nexus_core::messaging::draft::DraftContext;
use nexus_core::storage::native_journal::{Error, NativeJournalRepository, RecordScope};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;

#[derive(Deserialize)]
#[serde(tag = "op", deny_unknown_fields)]
pub(super) enum Command {
    #[serde(rename = "messaging_native_journal_open")]
    Open {
        path: String,
        context: DraftContext,
        source_id: String,
    },
    #[serde(rename = "messaging_native_journal_close")]
    Close { session: u64 },
    #[serde(rename = "messaging_native_journal_apply")]
    Apply { session: u64, batch_json: String },
    #[serde(rename = "messaging_native_journal_status")]
    Status { session: u64 },
    #[serde(rename = "messaging_native_journal_read")]
    Read {
        session: u64,
        kind: String,
        chat_id: String,
        thread_id: Option<String>,
    },
    #[serde(rename = "messaging_native_journal_reload")]
    Reload { session: u64 },
    #[serde(rename = "messaging_native_journal_snapshot")]
    Snapshot {
        session: u64,
        expected_sequence: i64,
        #[serde(deserialize_with = "present_nullable")]
        expected_event_id: Option<String>,
        #[serde(deserialize_with = "present_nullable")]
        expected_fingerprint: Option<String>,
    },
}

// Explicit null means the empty source cursor; an omitted witness is not a
// request to accept whichever state happens to be in the database now.
fn present_nullable<'de, D: serde::Deserializer<'de>>(
    deserializer: D,
) -> Result<Option<String>, D::Error> {
    Option::<String>::deserialize(deserializer)
}
impl Command {
    pub(super) fn is_open(&self) -> bool {
        matches!(self, Self::Open { .. })
    }
}

pub(super) fn execute(
    command: Command,
    sessions: &mut BTreeMap<u64, NativeJournalRepository>,
    id: u64,
) -> Result<Value, ApiError> {
    let session = match &command {
        Command::Open {
            path,
            context,
            source_id,
        } => {
            let mut repository =
                NativeJournalRepository::open(path, context.clone(), source_id.clone())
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
        Command::Apply { session, .. }
        | Command::Status { session }
        | Command::Read { session, .. }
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
        Command::Apply { batch_json, .. } => repository.apply_json(batch_json.as_bytes()),
        Command::Status { .. } => repository.status(),
        Command::Read {
            kind,
            chat_id,
            thread_id,
            ..
        } => repository.read(&RecordScope {
            kind,
            chat_id,
            thread_id,
        }),
        Command::Reload { .. } => repository.reload().and_then(|()| repository.status()),
        Command::Snapshot {
            expected_sequence,
            expected_event_id,
            expected_fingerprint,
            ..
        } => repository.snapshot(
            expected_sequence,
            expected_event_id.as_deref(),
            expected_fingerprint.as_deref(),
        ),
        Command::Open { .. } | Command::Close { .. } => unreachable!(),
    };
    result
        .map(|value| json!({"result_json":value.to_string()}))
        .map_err(|source| {
            let mut mapped = error(source);
            mapped.reload_required |= repository.requires_reload();
            mapped
        })
}
fn error(source: Error) -> ApiError {
    match source {
        Error::Storage(source) => storage_error(source),
        Error::Sqlite(_) | Error::Io(_) => ApiError::new("storage_error"),
        Error::InvalidInput => ApiError::new("invalid_input"),
        Error::InvalidDatabase => ApiError::new("invalid_database"),
        Error::WrongOwner => ApiError::new("permission_denied"),
        Error::WrongSource => ApiError::new("source_mismatch"),
        Error::SequenceGap => ApiError::new("sequence_gap"),
        Error::Conflict => ApiError::new("conflict"),
        Error::ReloadRequired => ApiError {
            code: "reload_required",
            reload_required: true,
            message: None,
        },
    }
}
