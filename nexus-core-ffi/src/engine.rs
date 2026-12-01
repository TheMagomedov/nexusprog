//! Safe request parsing, integer handle ownership and serialized dispatch.
use nexus_core::feed::{
    AccountId, ActorId, Author, FeedError, PostContent, PostDraft, PostId, ReactionKind,
};
use nexus_core::feed_repository::{self, FeedRepository};
use nexus_core::storage::{self, SqliteStore};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::path::Path;
use std::sync::{Mutex, OnceLock};

// Full document import is bounded independently from the 64 MiB product manifest.
// Media bytes cross via owned staging files, never base64 JSON payloads.
pub(super) const MAX_REQUEST_BYTES: usize = 128 * 1024 * 1024;
const MAX_RESPONSE_BYTES: usize = 128 * 1024 * 1024;
const MAX_RETAINED_BYTES: usize = 256 * 1024 * 1024;
const MAX_RESPONSES: usize = 16;
const MAX_SESSIONS: usize = 8;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    version: u32,
    command: RequestCommand,
}

#[derive(Deserialize)]
#[serde(untagged)]
enum RequestCommand {
    RestDispatch(RestDispatchCommand),
    FeedRead(nexus_core::server::feed::Command),
    #[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
    AuthStorage(crate::server_auth_storage::Command),
    ServerDurableAuth(crate::server_durable_auth::Command),
    ServerAuth(crate::server_auth::Command),
    LiveCommands(crate::live_commands::Command),
    NativeOutbox(crate::native_outbox::Command),
    NativeHistory(crate::native_history::Command),
    NativeJournal(crate::native_journal::Command),
    Messaging(crate::messaging::Command),
    MessagingDraft(crate::messaging_draft::Command),
    Document(crate::document::Command),
    Probe(Command),
}

#[derive(Deserialize)]
#[serde(tag = "op", deny_unknown_fields)]
enum RestDispatchCommand {
    #[serde(rename = "feed_forward_journal")]
    ForwardJournal {
        path: String,
        account: String,
        action: nexus_core::storage::feed_forward_journal::Command,
    },
    #[serde(rename = "feed_post_journal")]
    PostJournal {
        path: String,
        account: String,
        action: nexus_core::storage::feed_post_journal::Command,
    },
    #[serde(rename = "feed_server_interaction")]
    FeedInteraction {
        intent: nexus_core::server::feed::interaction::Intent,
        previous: Option<String>,
        activity: nexus_core::server::feed::interaction::Activity,
    },
    #[serde(rename = "rest_attachment_dispatch")]
    Attachment {
        intent: nexus_core::messaging::rest_attachment::Intent,
        previous: Option<String>,
        token: String,
        action: nexus_core::messaging::rest_attachment::Action,
    },
    #[serde(rename = "app_chat_history_page")]
    ChatHistory(nexus_core::messaging::app_history_page::Request),
    #[serde(rename = "rest_text_dispatch")]
    Dispatch {
        intent: nexus_core::messaging::rest_text::Intent,
        previous: Option<String>,
        action: nexus_core::messaging::rest_text::Action,
    },
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
enum Command {
    Open {
        path: String,
        account: AccountId,
        actor: ActorId,
    },
    Close {
        session: u64,
    },
    Read {
        session: u64,
    },
    Reload {
        session: u64,
    },
    Checkpoint {
        session: u64,
    },
    PublishText {
        session: u64,
        expected_revision: u64,
        id: PostId,
        display_name: String,
        text: String,
        at_ms: i64,
    },
    SaveTextDraft {
        session: u64,
        expected_revision: u64,
        expected_draft_revision: u64,
        id: PostId,
        text: String,
    },
    PublishDraft {
        session: u64,
        expected_revision: u64,
        expected_draft_revision: u64,
        display_name: String,
        at_ms: i64,
    },
    SetReaction {
        session: u64,
        expected_revision: u64,
        post: PostId,
        reaction: Option<ReactionKind>,
    },
}

#[derive(Default)]
struct Registry {
    next_id: u64,
    sessions: BTreeMap<u64, FeedRepository>,
    documents: BTreeMap<u64, nexus_core::storage::document::DocumentRepository>,
    messaging_drafts: BTreeMap<u64, nexus_core::storage::messaging_drafts::DraftRepository>,
    messaging: BTreeMap<u64, nexus_core::storage::messaging::MessagingRepository>,
    native_journals: BTreeMap<u64, nexus_core::storage::native_journal::NativeJournalRepository>,
    native_histories: BTreeMap<u64, nexus_core::storage::native_history::NativeHistoryRepository>,
    native_outboxes: BTreeMap<u64, nexus_core::storage::native_outbox::NativeOutboxRepository>,
    live_commands: BTreeMap<u64, nexus_core::storage::live_commands::LiveCommandRepository>,
    auth_flows: BTreeMap<u64, nexus_core::server::auth::AuthFlow>,
    auth_sessions: BTreeMap<u64, nexus_core::server::auth::DurableAuthSession>,
    durable_auth_flows: BTreeMap<u64, nexus_core::server::durable_flow::DurableAuthFlow>,
    #[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
    auth_storages: crate::server_auth_storage::StorageRegistry,
    responses: BTreeMap<u64, Vec<u8>>,
    response_bytes: usize,
}

impl Registry {
    fn auth_storage_count(&self) -> usize {
        #[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
        {
            self.auth_storages.live_count()
        }
        #[cfg(not(any(target_os = "macos", target_os = "ios", target_os = "linux")))]
        {
            0
        }
    }
    fn session_count(&self) -> usize {
        self.sessions.len()
            + self.documents.len()
            + self.messaging_drafts.len()
            + self.messaging.len()
            + self.native_journals.len()
            + self.native_histories.len()
            + self.native_outboxes.len()
            + self.live_commands.len()
            + self.auth_flows.len()
            + self.auth_sessions.len()
            + self.durable_auth_flows.len()
            + self.auth_storage_count()
    }

    fn id(&mut self) -> Option<u64> {
        self.next_id = self.next_id.checked_add(1)?;
        Some(self.next_id)
    }

    fn dispatch(&mut self, request: Request) -> Value {
        if request.version != 1 {
            return failure("unsupported_version", false);
        }
        let result = match request.command {
            RequestCommand::FeedRead(command) => command
                .validate()
                .map_err(|error| ApiError::new(error.code())),
            RequestCommand::RestDispatch(RestDispatchCommand::ForwardJournal {
                path,
                account,
                action,
            }) => {
                use nexus_core::storage::feed_forward_journal::{self, Error};
                feed_forward_journal::execute(Path::new(&path), &account, action).map_err(|error| {
                    match error {
                        Error::Storage(error) => storage_error(error),
                        Error::Invalid => ApiError::new("invalid_input"),
                        Error::Conflict => ApiError::new("stale_feed_forward"),
                        Error::WrongAccount => ApiError::new("permission_denied"),
                        Error::Corrupt => ApiError::new("invalid_database"),
                    }
                })
            }
            RequestCommand::RestDispatch(RestDispatchCommand::PostJournal {
                path,
                account,
                action,
            }) => {
                use nexus_core::storage::feed_post_journal::{self, Error};
                feed_post_journal::execute(Path::new(&path), &account, action).map_err(|error| {
                    match error {
                        Error::Storage(error) => storage_error(error),
                        Error::Invalid => ApiError::new("invalid_input"),
                        Error::Conflict => ApiError::new("stale_post_draft"),
                        Error::WrongAccount => ApiError::new("permission_denied"),
                        Error::Corrupt => ApiError::new("invalid_database"),
                    }
                })
            }
            RequestCommand::RestDispatch(RestDispatchCommand::FeedInteraction {
                intent,
                previous,
                activity,
            }) => {
                nexus_core::server::feed::interaction::apply(&intent, previous.as_deref(), activity)
                    .map(|decision| json!(decision))
                    .ok_or_else(|| ApiError::new("invalid_feed_interaction"))
            }
            RequestCommand::RestDispatch(RestDispatchCommand::Attachment {
                intent,
                previous,
                token,
                action,
            }) => nexus_core::messaging::rest_attachment::apply(
                &intent,
                previous.as_deref(),
                &token,
                action,
            )
            .map(|decision| json!(decision))
            .ok_or_else(|| ApiError::new("invalid_rest_attachment_transition")),
            RequestCommand::RestDispatch(RestDispatchCommand::ChatHistory(request)) => {
                nexus_core::messaging::app_history_page::page(request)
                    .map(|page| json!(page))
                    .ok_or_else(|| ApiError::new("invalid_history_page"))
            }
            RequestCommand::RestDispatch(RestDispatchCommand::Dispatch {
                intent,
                previous,
                action,
            }) => nexus_core::messaging::rest_text::apply(&intent, previous.as_deref(), action)
                .map(|decision| json!(decision))
                .ok_or_else(|| ApiError::new("invalid_rest_text_transition")),
            #[cfg(any(target_os = "macos", target_os = "ios", target_os = "linux"))]
            RequestCommand::AuthStorage(command) => {
                if command.needs_slot(&self.auth_storages) && self.session_count() >= MAX_SESSIONS {
                    Err(ApiError::new("session_limit"))
                } else if let Some(id) = self.id() {
                    crate::server_auth_storage::execute(command, &mut self.auth_storages, id)
                } else {
                    Err(ApiError::new("handle_exhausted"))
                }
            }
            RequestCommand::ServerDurableAuth(command) => {
                if command.is_open() && self.session_count() >= MAX_SESSIONS {
                    Err(ApiError::new("session_limit"))
                } else if let Some(id) = self.id() {
                    crate::server_durable_auth::execute(command, &mut self.durable_auth_flows, id)
                } else {
                    Err(ApiError::new("handle_exhausted"))
                }
            }
            RequestCommand::ServerAuth(command) => {
                if command.is_open() && self.session_count() >= MAX_SESSIONS {
                    Err(ApiError::new("session_limit"))
                } else if let Some(id) = self.id() {
                    crate::server_auth::execute(
                        command,
                        &mut self.auth_flows,
                        &mut self.auth_sessions,
                        id,
                    )
                } else {
                    Err(ApiError::new("handle_exhausted"))
                }
            }
            RequestCommand::LiveCommands(command) => {
                if command.is_open() && self.session_count() >= MAX_SESSIONS {
                    Err(ApiError::new("session_limit"))
                } else if let Some(id) = self.id() {
                    crate::live_commands::execute(
                        command,
                        &mut self.live_commands,
                        &mut self.native_outboxes,
                        id,
                    )
                } else {
                    Err(ApiError::new("handle_exhausted"))
                }
            }
            RequestCommand::NativeOutbox(command) => {
                if command.is_open() && self.session_count() >= MAX_SESSIONS {
                    Err(ApiError::new("session_limit"))
                } else if let Some(id) = self.id() {
                    crate::native_outbox::execute(
                        command,
                        &mut self.native_outboxes,
                        &mut self.native_histories,
                        id,
                    )
                } else {
                    Err(ApiError::new("handle_exhausted"))
                }
            }

            RequestCommand::NativeHistory(command) => {
                if command.is_open() && self.session_count() >= MAX_SESSIONS {
                    Err(ApiError::new("session_limit"))
                } else if let Some(id) = self.id() {
                    crate::native_history::execute(command, &mut self.native_histories, id)
                } else {
                    Err(ApiError::new("handle_exhausted"))
                }
            }
            RequestCommand::NativeJournal(command) => {
                if command.is_open() && self.session_count() >= MAX_SESSIONS {
                    Err(ApiError::new("session_limit"))
                } else if let Some(id) = self.id() {
                    crate::native_journal::execute(command, &mut self.native_journals, id)
                } else {
                    Err(ApiError::new("handle_exhausted"))
                }
            }
            RequestCommand::Messaging(command) => {
                if command.is_open() && self.session_count() >= MAX_SESSIONS {
                    Err(ApiError::new("session_limit"))
                } else if let Some(id) = self.id() {
                    crate::messaging::execute(command, &mut self.messaging, id)
                } else {
                    Err(ApiError::new("handle_exhausted"))
                }
            }
            RequestCommand::MessagingDraft(command) => {
                if command.is_open() && self.session_count() >= MAX_SESSIONS {
                    Err(ApiError::new("session_limit"))
                } else if let Some(id) = self.id() {
                    crate::messaging_draft::execute(command, &mut self.messaging_drafts, id)
                } else {
                    Err(ApiError::new("handle_exhausted"))
                }
            }
            RequestCommand::Probe(command) => self.execute(command),
            RequestCommand::Document(command) => {
                if command.is_open() && self.session_count() >= MAX_SESSIONS {
                    Err(ApiError::new("session_limit"))
                } else if let Some(id) = self.id() {
                    crate::document::execute(command, &mut self.documents, id)
                } else {
                    Err(ApiError::new("handle_exhausted"))
                }
            }
        };
        match result {
            Ok(value) => json!({"version": 1, "ok": true, "result": value}),
            Err(error) => {
                let mut value = failure(error.code, error.reload_required);
                if let Some(message) = error.message {
                    value["error"]["message"] = json!(message);
                }
                value
            }
        }
    }

    fn execute(&mut self, command: Command) -> Result<Value, ApiError> {
        let session = match command {
            Command::Open {
                path,
                account,
                actor,
            } => {
                if self.session_count() >= MAX_SESSIONS {
                    return Err(ApiError::new("session_limit"));
                }
                if !Path::new(&path).is_absolute() {
                    return Err(ApiError::new("invalid_path"));
                }
                nexus_core::outbox::AccountId::new(account.as_str())
                    .map_err(|_| ApiError::new("invalid_storage_account"))?;
                // Reserve the ID before any durable operation. The caller owns
                // a private new directory and chooses the explicit account.
                let id = self.id().ok_or(ApiError::new("handle_exhausted"))?;
                let store = SqliteStore::open(path).map_err(storage_error)?;
                let repository =
                    FeedRepository::open(store, account, actor).map_err(repository_error)?;
                let revision = repository.state().snapshot().revision;
                self.sessions.insert(id, repository);
                return Ok(json!({"session": id, "revision": revision}));
            }
            Command::Close { session } => {
                self.sessions
                    .remove(&session)
                    .ok_or(ApiError::new("session_closed"))?;
                return Ok(json!({"closed": true}));
            }
            Command::Read { session }
            | Command::Reload { session }
            | Command::Checkpoint { session }
            | Command::PublishText { session, .. }
            | Command::SaveTextDraft { session, .. }
            | Command::PublishDraft { session, .. }
            | Command::SetReaction { session, .. } => session,
        };
        let repository = self
            .sessions
            .get_mut(&session)
            .ok_or(ApiError::new("session_closed"))?;
        if repository.requires_reload() && !matches!(command, Command::Reload { .. }) {
            return Err(ApiError {
                code: "reload_required",
                reload_required: true,
                message: None,
            });
        }
        let mutation = match command {
            Command::Read { .. } => {
                return Ok(
                    json!({"session": session, "revision": repository.state().snapshot().revision,
                    "snapshot": repository.state().snapshot()}),
                );
            }
            Command::Reload { .. } => repository.reload(),
            Command::Checkpoint { .. } => repository.checkpoint(),
            Command::PublishText {
                expected_revision,
                id,
                display_name,
                text,
                at_ms,
                ..
            } => {
                revision(repository, expected_revision)?;
                let author = Author::new(repository.state().actor_id().clone(), display_name);
                repository.transaction(|state| {
                    state.publish_post(id, author, PostContent::text(text), at_ms)
                })
            }
            Command::SaveTextDraft {
                expected_revision,
                expected_draft_revision,
                id,
                text,
                ..
            } => {
                revision(repository, expected_revision)?;
                // Text-only adapter cannot silently discard media/poll/title
                // from a draft produced by a more complete adapter.
                if let Some(draft) = &repository.state().post_draft_slot().draft {
                    if draft.id != id
                        || !draft.content.media.is_empty()
                        || draft.content.poll.is_some()
                        || !draft.content.title.is_empty()
                        || !draft.content.tags.is_empty()
                        || draft.content.category.is_some()
                        || draft.content.community_id.is_some()
                        || draft.content.kind != "text"
                    {
                        return Err(ApiError::new("unsupported_draft_content"));
                    }
                }
                let mut draft = repository
                    .state()
                    .post_draft_slot()
                    .draft
                    .clone()
                    .unwrap_or_else(|| PostDraft::new(id, PostContent::text("")));
                draft.content.text = text;
                repository.transaction(|state| {
                    state.save_post_draft(expected_draft_revision, Some(draft))?;
                    Ok(())
                })
            }
            Command::PublishDraft {
                expected_revision,
                expected_draft_revision,
                display_name,
                at_ms,
                ..
            } => {
                revision(repository, expected_revision)?;
                let author = Author::new(repository.state().actor_id().clone(), display_name);
                repository.transaction(|state| {
                    state.publish_draft(expected_draft_revision, author, at_ms)?;
                    Ok(())
                })
            }
            Command::SetReaction {
                expected_revision,
                post,
                reaction,
                ..
            } => {
                revision(repository, expected_revision)?;
                repository.transaction(|state| state.set_reaction(&post, reaction))
            }
            Command::Open { .. } | Command::Close { .. } => unreachable!(),
        };
        mutation.map_err(|error| {
            let mut error = repository_error(error);
            error.reload_required = repository.requires_reload();
            error
        })?;
        Ok(
            json!({"session": session, "revision": repository.state().snapshot().revision,
            "draft_revision": repository.state().post_draft_revision()}),
        )
    }
}

fn revision(repository: &FeedRepository, expected: u64) -> Result<(), ApiError> {
    if repository.state().snapshot().revision != expected {
        return Err(ApiError::new("conflict"));
    }
    Ok(())
}

pub(super) struct ApiError {
    pub(super) code: &'static str,
    pub(super) reload_required: bool,
    pub(super) message: Option<&'static str>,
}
impl ApiError {
    pub(super) fn new(code: &'static str) -> Self {
        Self {
            code,
            reload_required: false,
            message: None,
        }
    }
}
pub(super) fn storage_error(error: storage::Error) -> ApiError {
    let code = match error {
        storage::Error::Busy => "storage_busy",
        storage::Error::InvalidPath => "invalid_path",
        storage::Error::ForeignDatabase | storage::Error::InvalidDatabase => "invalid_database",
        storage::Error::NewerSchema { .. } | storage::Error::NewerSnapshotSchema { .. } => {
            "unsupported_schema"
        }
        storage::Error::SnapshotConflict => "conflict",
        storage::Error::SnapshotTooLarge => "snapshot_too_large",
        _ => "storage_error",
    };
    ApiError::new(code)
}
fn repository_error(error: feed_repository::Error) -> ApiError {
    match error {
        feed_repository::Error::Storage(error) => storage_error(error),
        feed_repository::Error::ReloadRequired => ApiError {
            code: "reload_required",
            reload_required: true,
            message: None,
        },
        feed_repository::Error::Domain(error) => ApiError::new(match error {
            FeedError::Conflict => "conflict",
            FeedError::StaleDraft => "stale_draft",
            FeedError::PermissionDenied => "permission_denied",
            FeedError::NotFound => "not_found",
            FeedError::InvalidIdentifier => "invalid_identifier",
            _ => "invalid_feed_operation",
        }),
        _ => ApiError::new("invalid_feed_state"),
    }
}
fn failure(code: &str, reload_required: bool) -> Value {
    json!({"version": 1, "ok": false, "error": {"code": code, "reload_required": reload_required}})
}
fn registry() -> &'static Mutex<Registry> {
    static REGISTRY: OnceLock<Mutex<Registry>> = OnceLock::new();
    REGISTRY.get_or_init(|| Mutex::new(Registry::default()))
}

pub(super) fn call(bytes: &[u8]) -> u64 {
    let Ok(mut registry) = registry().lock() else {
        return 0;
    };
    // Capacity is checked BEFORE executing an operation. Forgetting to release
    // responses cannot cause silent writes whose result cannot be retained.
    if registry.responses.len() >= MAX_RESPONSES
        || registry.response_bytes > MAX_RETAINED_BYTES - MAX_RESPONSE_BYTES
    {
        return 0;
    }
    let Some(id) = registry.id() else {
        return 0;
    };
    let value = match serde_json::from_slice::<Request>(bytes) {
        Ok(request) => registry.dispatch(request),
        Err(_) => failure("invalid_request", false),
    };
    let Ok(response) = serde_json::to_vec(&value) else {
        return 0;
    };
    if response.len() > MAX_RESPONSE_BYTES {
        return 0;
    }
    registry.response_bytes += response.len();
    registry.responses.insert(id, response);
    id
}
pub(super) fn response_size(id: u64) -> usize {
    registry()
        .lock()
        .ok()
        .and_then(|r| r.responses.get(&id).map(Vec::len))
        .unwrap_or(0)
}
pub(super) fn with_response(id: u64, callback: impl FnOnce(&[u8]) -> u32) -> u32 {
    let Ok(registry) = registry().lock() else {
        return 4;
    };
    registry
        .responses
        .get(&id)
        .map_or(2, |bytes| callback(bytes))
}
pub(super) fn release(id: u64) -> u32 {
    let Ok(mut registry) = registry().lock() else {
        return 4;
    };
    let Some(bytes) = registry.responses.remove(&id) else {
        return 2;
    };
    registry.response_bytes -= bytes.len();
    0
}
