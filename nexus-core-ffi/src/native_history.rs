//! Account-scoped NXH1 transaction intake. Chunk receipts never authorize sends.
use crate::engine::{ApiError, storage_error};
use nexus_core::messaging::draft::DraftContext;
use nexus_core::storage::native_history::{
    CommittedCursor, DraftCursor, Error, MessagePageProjection, NativeHistoryRepository,
    NativeMediaId, NativeMessageId, NativeMessageView, ReadBound, ReadDirection, ReadQuery,
    ReadTable, RowKey,
};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;

fn present_nullable<'de, D: serde::Deserializer<'de>, T: Deserialize<'de>>(
    deserializer: D,
) -> Result<Option<T>, D::Error> {
    Option::<T>::deserialize(deserializer)
}

#[derive(Deserialize)]
#[serde(tag = "op", deny_unknown_fields)]
pub(super) enum Command {
    #[serde(rename = "messaging_native_history_open")]
    Open {
        path: String,
        context: DraftContext,
        source_id: String,
        source_epoch: String,
        tables: Vec<String>,
        #[serde(deserialize_with = "present_nullable")]
        acknowledged_cursor: Option<CommittedCursor>,
    },
    #[serde(rename = "messaging_native_history_close")]
    Close { session: u64 },
    #[serde(rename = "messaging_native_history_apply_chunk")]
    ApplyChunk { session: u64, chunk_json: String },
    #[serde(rename = "messaging_native_history_status")]
    Status { session: u64 },
    #[serde(rename = "messaging_native_history_page")]
    Page {
        session: u64,
        expected_cursor: CommittedCursor,
        #[serde(deserialize_with = "present_nullable")]
        after: Option<RowKey>,
        limit: usize,
    },
    #[serde(rename = "messaging_native_history_reload")]
    Reload { session: u64 },
    #[serde(rename = "messaging_native_history_read_begin")]
    ReadBegin {
        session: u64,
        expected_cursor: CommittedCursor,
        #[serde(deserialize_with = "present_nullable")]
        expected_draft_cursor: Option<DraftCursor>,
        tables: Vec<ReadTable>,
    },
    #[serde(rename = "messaging_native_history_read_message")]
    ReadMessage {
        session: u64,
        read_id: u64,
        id: NativeMessageId,
        #[serde(default)]
        view: NativeMessageView,
    },
    #[serde(rename = "messaging_native_history_read_media")]
    ReadMedia {
        session: u64,
        read_id: u64,
        id: NativeMediaId,
    },
    #[serde(rename = "messaging_native_history_read_get")]
    ReadGet {
        session: u64,
        read_id: u64,
        table: String,
        key_base64: String,
    },
    #[serde(rename = "messaging_native_history_read_exists")]
    ReadExists {
        session: u64,
        read_id: u64,
        table: String,
        key_base64: String,
    },
    #[serde(rename = "messaging_native_history_read_query")]
    ReadQuery {
        session: u64,
        read_id: u64,
        table: String,
        #[serde(deserialize_with = "present_nullable")]
        lower: Option<ReadBound>,
        #[serde(deserialize_with = "present_nullable")]
        upper: Option<ReadBound>,
        direction: ReadDirection,
        #[serde(deserialize_with = "present_nullable")]
        after_base64: Option<String>,
        limit: usize,
        include_values: bool,
        #[serde(default)]
        include_plain_messages: bool,
        #[serde(default)]
        include_message_layout: bool,
    },
    #[serde(rename = "messaging_native_history_read_count")]
    ReadCount {
        session: u64,
        read_id: u64,
        table: String,
        #[serde(deserialize_with = "present_nullable")]
        lower: Option<ReadBound>,
        #[serde(deserialize_with = "present_nullable")]
        upper: Option<ReadBound>,
    },
    #[serde(rename = "messaging_native_history_read_end")]
    ReadEnd { session: u64, read_id: u64 },
}
impl Command {
    pub(super) fn is_open(&self) -> bool {
        matches!(self, Self::Open { .. })
    }
}

pub(super) fn execute(
    command: Command,
    sessions: &mut BTreeMap<u64, NativeHistoryRepository>,
    id: u64,
) -> Result<Value, ApiError> {
    let session = match &command {
        Command::Open {
            path,
            context,
            source_id,
            source_epoch,
            tables,
            acknowledged_cursor,
        } => {
            let mut repository = NativeHistoryRepository::open(
                path,
                context.clone(),
                source_id.clone(),
                source_epoch.clone(),
                tables.clone(),
                acknowledged_cursor.clone(),
            )
            .map_err(error)?;
            let value = repository.status().map_err(error)?;
            sessions.insert(id, repository);
            return Ok(json!({"session":id,"result_json":value.to_string()}));
        }
        Command::Close { session } => {
            sessions
                .remove(session)
                .ok_or(ApiError::new("session_closed"))?;
            return Ok(json!({"closed":true}));
        }
        Command::ApplyChunk { session, .. }
        | Command::Status { session }
        | Command::Page { session, .. }
        | Command::ReadBegin { session, .. }
        | Command::ReadMessage { session, .. }
        | Command::ReadMedia { session, .. }
        | Command::ReadGet { session, .. }
        | Command::ReadExists { session, .. }
        | Command::ReadQuery { session, .. }
        | Command::ReadCount { session, .. }
        | Command::ReadEnd { session, .. }
        | Command::Reload { session } => *session,
    };
    let repository = sessions
        .get_mut(&session)
        .ok_or(ApiError::new("session_closed"))?;
    if repository.requires_reload()
        && !matches!(command, Command::Reload { .. } | Command::ReadEnd { .. })
    {
        return Err(ApiError {
            code: "reload_required",
            reload_required: true,
            message: None,
        });
    }
    let result = match command {
        Command::ApplyChunk { chunk_json, .. } => {
            repository.apply_chunk_json(chunk_json.as_bytes())
        }
        Command::Status { .. } => repository.status(),
        Command::Page {
            expected_cursor,
            after,
            limit,
            ..
        } => repository.page(&expected_cursor, after.as_ref(), limit),
        Command::Reload { .. } => repository.reload().and_then(|()| repository.status()),
        Command::ReadBegin {
            expected_cursor,
            expected_draft_cursor,
            tables,
            ..
        } => repository.read_begin(&expected_cursor, expected_draft_cursor.as_ref(), &tables),
        Command::ReadMessage {
            read_id, id, view, ..
        } => repository.read_message_view(read_id, id, view),
        Command::ReadMedia { read_id, id, .. } => repository.read_media(read_id, id),
        Command::ReadGet {
            read_id,
            table,
            key_base64,
            ..
        } => repository.read_get(read_id, &table, &key_base64),
        Command::ReadExists {
            read_id,
            table,
            key_base64,
            ..
        } => repository.read_exists(read_id, &table, &key_base64),
        Command::ReadQuery {
            read_id,
            table,
            lower,
            upper,
            direction,
            after_base64,
            limit,
            include_values,
            include_plain_messages,
            include_message_layout,
            ..
        } => repository.read_query_projected(
            read_id,
            &table,
            &ReadQuery {
                lower,
                upper,
                direction,
                after_base64,
                limit,
                include_values,
            },
            match (include_plain_messages, include_message_layout) {
                (false, false) => MessagePageProjection::Raw,
                (true, false) => MessagePageProjection::Plain,
                (false, true) => MessagePageProjection::Layout,
                (true, true) => return Err(error(Error::InvalidInput)),
            },
        ),
        Command::ReadCount {
            read_id,
            table,
            lower,
            upper,
            ..
        } => repository.read_count(read_id, &table, lower.as_ref(), upper.as_ref()),
        Command::ReadEnd { read_id, .. } => repository.read_end(read_id),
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
pub(super) fn error(source: Error) -> ApiError {
    match source {
        Error::Storage(source) => storage_error(source),
        Error::Sqlite(_) | Error::Io(_) => ApiError::new("storage_error"),
        Error::InvalidInput => ApiError::new("invalid_input"),
        Error::InvalidDatabase => ApiError::new("invalid_database"),
        Error::WrongOwner => ApiError::new("permission_denied"),
        Error::WrongSource => ApiError::new("source_mismatch"),
        Error::SequenceGap => ApiError::new("sequence_gap"),
        Error::Conflict => ApiError::new("conflict"),
        Error::SnapshotTooLarge => ApiError::new("snapshot_too_large"),
        Error::ReadBusy => ApiError::new("read_busy"),
        Error::ReadClosed => ApiError::new("read_closed"),
        Error::ReloadRequired => ApiError {
            code: "reload_required",
            reload_required: true,
            message: None,
        },
    }
}
