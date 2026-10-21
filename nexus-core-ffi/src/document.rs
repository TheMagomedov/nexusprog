//! Full Feed wire boundary. Filesystem ownership and domain decisions remain in
//! the independent storage/domain modules, not the C interface.
use crate::engine::{ApiError, storage_error};
use nexus_core::feed::{FeedError, document::Context};
use nexus_core::storage::document::{DocumentRepository, Error};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::path::Path;

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
pub(super) enum Command {
    #[serde(rename = "document_open")]
    Open {
        path: String,
        legacy_directory: Option<String>,
        context: Context,
        seed: Option<String>,
    },
    #[serde(rename = "document_close")]
    Close { session: u64 },
    #[serde(rename = "document_call")]
    Call { session: u64, command: Value },
    #[serde(rename = "document_reload")]
    Reload { session: u64 },
    #[serde(rename = "document_import_media")]
    ImportMedia {
        session: u64,
        source: String,
        media: Value,
    },
    #[serde(rename = "document_media_path")]
    MediaPath { session: u64, media: Value },
    #[serde(rename = "document_discard_media")]
    DiscardMedia { session: u64, media: Value },
    #[serde(rename = "document_export")]
    Export { session: u64, path: String },
}

impl Command {
    pub(super) fn is_open(&self) -> bool {
        matches!(self, Self::Open { .. })
    }
}

pub(super) fn execute(
    command: Command,
    sessions: &mut BTreeMap<u64, DocumentRepository>,
    id: u64,
) -> Result<Value, ApiError> {
    let session = match &command {
        Command::Open {
            path,
            legacy_directory,
            context,
            seed,
        } => {
            let repository = DocumentRepository::open(
                Path::new(path),
                legacy_directory.as_deref().map(Path::new),
                context.clone(),
                seed.as_deref().map(str::as_bytes),
            )
            .map_err(error)?;
            let revision = repository.revision();
            sessions.insert(id, repository);
            return Ok(json!({"session": id, "revision": revision}));
        }
        Command::Close { session } => {
            sessions
                .remove(session)
                .ok_or(ApiError::new("session_closed"))?;
            return Ok(json!({"closed": true}));
        }
        Command::Call { session, .. }
        | Command::Reload { session }
        | Command::ImportMedia { session, .. }
        | Command::MediaPath { session, .. }
        | Command::DiscardMedia { session, .. }
        | Command::Export { session, .. } => *session,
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
        Command::Call { command, .. } => repository.execute(command),
        Command::Reload { .. } => repository
            .reload()
            .and_then(|()| repository.execute(json!({"op":"snapshot"}))),
        Command::ImportMedia { source, media, .. } => {
            repository.import_media(Path::new(&source), media)
        }
        Command::MediaPath { media, .. } => repository
            .media_path(&media)
            .map_err(|source| match source {
                Error::InvalidPath => Error::MediaMismatch,
                other => other,
            })
            .map(|path| json!({"path":path})),
        Command::DiscardMedia { media, .. } => {
            repository.discard_media(&media).map(|()| json!(true))
        }
        Command::Export { path, .. } => repository.export(Path::new(&path)).map(|()| json!(true)),
        Command::Open { .. } | Command::Close { .. } => unreachable!(),
    }
    .map_err(|source| {
        let mut result = error(source);
        result.reload_required |= repository.requires_reload();
        result
    })?;
    Ok(json!({"revision":repository.revision(),"value":result}))
}

fn error(source: Error) -> ApiError {
    match source {
        Error::Storage(source) => storage_error(source),
        Error::Domain(FeedError::InvalidInput(message)) => ApiError {
            code: "invalid_input",
            reload_required: false,
            message: Some(message),
        },
        Error::Domain(source) => ApiError::new(match source {
            FeedError::PermissionDenied => "permission_denied",
            FeedError::NotFound => "not_found",
            FeedError::Conflict => "conflict",
            FeedError::StaleDraft => "stale_draft",
            FeedError::StaleCursor => "stale_cursor",
            FeedError::InvalidSnapshot(_) => "invalid_document",
            FeedError::UnsupportedVersion(_) => "unsupported_schema",
            FeedError::AccountMismatch | FeedError::ActorMismatch => "permission_denied",
            FeedError::DeletedSource => "not_found",
            FeedError::InvalidIdentifier => "invalid_identifier",
            _ => "invalid_feed_operation",
        }),
        Error::ReloadRequired => ApiError {
            code: "reload_required",
            reload_required: true,
            message: None,
        },
        Error::InvalidPath => ApiError::new("invalid_path"),
        Error::InvalidSource(_) | Error::MissingSnapshot => ApiError::new("invalid_document"),
        Error::SourceChanged => ApiError::new("source_changed"),
        Error::MissingSource => ApiError::new("not_found"),
        Error::MediaMismatch | Error::ReferencedMedia => ApiError::new("permission_denied"),
        Error::DestinationExists => ApiError::new("destination_exists"),
        Error::Io(_) => ApiError::new("storage_error"),
    }
}
