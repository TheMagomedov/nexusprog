# Nexus Native Feature Flag Catalog

Status: PROVISIONAL — remote provider, cohorts, and release ownership are
UNKNOWN under U-014

## 1. Flag semantics

User-visible migration flags use one typed mode:

| Mode | Meaning |
| --- | --- |
| legacy | Legacy client/path is authoritative. |
| shadow | Native path may read/compute/compare but MUST NOT create user-visible or irreversible side effects. |
| canary | Native path is authoritative only for an explicitly eligible cohort; rollback compatibility remains. |
| native | Native path is authoritative for the eligible release scope. |
| disabled | Feature is unavailable because no safe legacy/native path is permitted. |

Boolean flags are allowed only for diagnostics that have no data/event
ownership. Persisted migration state MUST NOT be inferred from the current
remote flag value.

## 2. Evaluation and safety rules

Evaluation order:

1. Signed build/environment allowlist.
2. OS/device/capability eligibility.
3. Local migration/schema compatibility.
4. Security and entitlement eligibility.
5. Dependency flags.
6. Remote emergency disable.
7. Account/cohort assignment.
8. Stable per-flow mode snapshot.

Rules:

- A remote service may disable a feature immediately but may not override local
  security, schema, OS, entitlement, or migration ineligibility to enable it.
- Flag evaluation is account-scoped where account data or entitlement is
  involved.
- A flow captures its mode at a safe boundary. Mid-auth, mid-send, mid-transfer,
  mid-recording, mid-edit, mid-call, and mid-one-time-view changes defer until
  the state machine reaches a safe transition.
- Flags never delete data.
- Shadow mode never sends messages, uploads, advances read state, claims
  one-time leases, registers push, creates schedules, purchases, or revokes a
  session.
- Security-sensitive capability uncertainty fails closed.
- Flag exposure logs contain flag/version/cohort only; no email, token, chat ID,
  message content, signed URL, or other sensitive data.
- Every canary/native flag has a mapped rollback in ROLLBACK_MATRIX.md.
- Default for a missing/invalid remote configuration is legacy when a verified
  safe legacy path exists, otherwise disabled.

## 3. Foundation and ownership flags

| Flag | Default | Purpose | Dependencies | Kill-switch effect |
| --- | --- | --- | --- | --- |
| native_diagnostics_v1 | off in production until reviewed | Redacted signposts/debug metrics | Logging redaction | Stops optional diagnostics, preserves core logs |
| native_contract_layer_v1 | legacy | Typed native REST/DTO path | Verified fixtures U-003 | Returns routing to approved transport |
| native_realtime_v1 | legacy | Native account-scoped realtime ingestion | U-004, persistence reducer | Disconnects native stream after checkpoint; legacy resumes |
| native_persistence_v1 | shadow | Native repositories and sync store | ADR-0003, U-006/U-009 | Stops native writes; preserves DB for reconciliation |
| native_media_resources_v1 | legacy | App-wide player/camera/audio/PiP lease arbiter | Resource tests | Stops new native leases after active flow cleanup |
| native_design_system_v1 | canary in internal builds only | Native tokens/components/glass fallback | U-001/U-002, snapshots | Restores approved legacy/native fallback styling |

Foundation flags are composition controls, not permission to create incompatible
runtime combinations. Dependency validation rejects an invalid combination.

## 4. Identity and shell flags

| Flag | Default | Scope | Dependencies | Data/event ownership | Rollback key |
| --- | --- | --- | --- | --- | --- |
| native_auth_v1 | legacy | Login, registration, profile setup, refresh, logout, Keychain migration | contract layer, Security, U-003/U-007/U-012 | Auth session only in canary/native | RB-AUTH |
| native_multi_account_v1 | legacy | Add/switch/remove account | native_auth_v1, account-scoped stores | Active-account pointer and teardown | RB-ACCOUNT |
| native_app_lock_v1 | legacy | App lock, private snapshots | Security, AppShell | Local lock state | RB-LOCK |
| native_app_shell_v1 | legacy | Tabs, routes, restoration, deep links | Auth/Accounts, DesignSystem | Native route state | RB-SHELL |

## 5. Chat and messaging flags

| Flag | Default | Scope | Dependencies | Ownership boundary | Rollback key |
| --- | --- | --- | --- | --- | --- |
| native_chat_list_v1 | legacy | Chat list, pagination, safe swipe, basic archive/search | persistence/realtime or verified REST fallback, AppShell | Chat-list read model | RB-CHATLIST |
| native_basic_messaging_v1 | legacy | Basic text pagination/send/draft/read visibility | ChatList, persistence, U-004/U-005 | Message outbox/event owner | RB-TEXT |
| native_message_renderer_v1 | legacy | Full message-type renderer | Basic Messaging, Transfer state protocol | Presentation only | RB-RENDERER |
| native_composer_v1 | legacy | Rich composer and versioned drafts | Basic Messaging, Persistence | Per-account/chat native draft when enabled | RB-COMPOSER |
| native_reactions_v1 | disabled | Reactions | Messaging, verified event contract | Reaction mutation/event owner | RB-REACTIONS |
| native_replies_threads_v1 | disabled | Replies, exact quotes, threads, source navigation | Messaging, Composer, thread contract | Reference/thread cursor state | RB-REFERENCES |
| native_forwarding_v1 | disabled | Full and quick forwarding | Messaging, Transfer, privacy capability | Forward operation owner | RB-FORWARD |

## 6. Transfer and media flags

| Flag | Default | Scope | Dependencies | Ownership boundary | Rollback key |
| --- | --- | --- | --- | --- | --- |
| native_transfer_v1 | legacy | Upload/download/checkpoints/scheduler | Persistence, Networking, FileStore, U-005 | Transfer task owner | RB-TRANSFER |
| native_downloads_v1 | legacy | Download Manager and indicator | native_transfer_v1 | Shared transfer observations | RB-DOWNLOADS |
| native_attachments_v1 | legacy | Gallery/file/location/contact/poll/checklist modules | Composer, Transfer, capabilities | Attachment draft/send bridge | RB-ATTACH |
| native_voice_v1 | legacy | Voice recording/playback/drafts | Transfer, MediaResources | Recorder/player leases | RB-VOICE |
| native_video_notes_v1 | legacy | Video-note capture/playback/drafts | Transfer, MediaResources | Camera/player leases | RB-VIDEO-NOTE |
| native_media_editor_v1 | disabled | Editor, captions, albums, sent edit | Transfer, revision contract | Media draft/revision operation | RB-MEDIA-EDIT |
| native_ephemeral_media_v1 | disabled | One-time/disappearing viewers and send policy | Security, atomic lease U-008/U-009 | Secure cache/lease/consume owner | RB-EPHEMERAL |

native_ephemeral_media_v1 cannot enter shadow playback because lease or view
state is irreversible. It remains disabled until canary eligibility passes all
security and multi-device gates.

## 7. Social flags

| Flag | Default | Scope | Dependencies | Ownership boundary | Rollback key |
| --- | --- | --- | --- | --- | --- |
| native_stories_v1 | legacy | Rail, viewer, create/edit/privacy/archive | Transfer, MediaEditor, MediaResources | Story read/upload/playback owner | RB-STORIES |
| native_profiles_status_v1 | legacy | Profile media, bio, status | Transfer, MediaResources | Profile/status mutations | RB-PROFILE |
| native_contacts_v1 | legacy | Contacts, permissions, QR, invite | Accounts, privacy policy | Contact sync owner | RB-CONTACTS |
| native_groups_channels_v1 | legacy | Lists/create/roles/moderation surfaces | Messaging, authoritative roles | Group/channel mutation owner | RB-GROUPS |

## 8. Workspace, operations, settings, and calls flags

| Flag | Default | Scope | Dependencies | Ownership boundary | Rollback key |
| --- | --- | --- | --- | --- | --- |
| native_search_v1 | legacy | Local/global search and filters | Persistence FTS, server search | Search index/query owner | RB-SEARCH |
| native_workspace_v1 | legacy | Browser, Quick View, documents, Twitch | Transfer, Security, MediaResources | Tab/document state | RB-WORKSPACE |
| native_playback_v1 | legacy | Playback-rate profiles | MediaResources | Playback preference/lease | RB-PLAYBACK |
| native_pip_v1 | disabled | System PiP/source restoration | Playback, security capability | PiP controller lease | RB-PIP |
| native_scheduling_v1 | disabled | Scheduled/recurring messages | Messaging, Transfer, U-005 | Schedule mutation owner | RB-SCHEDULE |
| native_notifications_v1 | legacy | Mute, push reason, exceptions | Push, Accounts, backend policy | Notification policy owner | RB-NOTIFY |
| native_read_receipts_v1 | legacy | Read cursor/details | Messaging, privacy contract | Read mutation owner | RB-READ |
| native_settings_v1 | legacy | Privacy, devices, appearance, data, help | Accounts, Security, Notifications | Per-setting explicit authority | RB-SETTINGS |
| native_subscriptions_v1 | legacy | Entitlements and approved purchase path | Accounts, backend/legal policy | Backend entitlement observation | RB-SUBSCRIPTION |
| native_calls_v1 | disabled | Call log, voice/video/group calls | U-010, RTC/signaling, MediaResources | Call/signaling owner | RB-CALLS |

## 9. Flag dependency constraints

- native_app_shell_v1 requires an eligible Auth/Accounts path but may display a
  signed-out shell when native_auth_v1 is legacy.
- native_basic_messaging_v1 requires native_chat_list_v1 route compatibility,
  stable IDs, and one authoritative message event owner.
- native_composer_v1 cannot submit through an unverified messaging/transfer
  combination.
- Media flags require native_media_resources_v1 or a proven equivalent arbiter.
- native_ephemeral_media_v1 requires accepted Security Architecture, U-008 and
  U-009 resolution, protected store, and no fallback to an insecure viewer.
- native_replies_threads_v1 and native_forwarding_v1 require stable message IDs
  and capability/privacy contracts.
- native_pip_v1 requires native_playback_v1 and explicit non-protected access.
- native_calls_v1 stays disabled until U-010 is resolved and Gate G5 passes.
- native_subscriptions_v1 grants no rights locally; it only renders backend
  entitlements.

## 10. Flag lifecycle and deletion

For every flag:

1. Define owner, dependencies, eligibility, metrics, and rollback before canary.
2. Validate legacy → shadow → canary → native transitions where shadow is safe.
3. Freeze mode during irreversible operations.
4. Preserve migration-version state independently from the flag.
5. Remove the flag only after Gate G7 and an ADR confirming that fallback code
   and legacy data are no longer required.

Owner names and the remote provider remain UNKNOWN and must be resolved in
OWNERSHIP_MAP.md and U-014 before any external cohort.

