# Data and Storage Map

Status: `IN_PROGRESS`  
Snapshot date: 2026-07-15  
Legacy source: `../../../nexus-chat-flutter`  
Related decisions: `../Architecture/ADR-0002-swift-modules-and-concurrency.md`,
`../Architecture/ADR-0003-persistence.md`

## 1. Authority and caveats

This map is derived from Flutter models, permissive JSON parsing, services,
SharedPreferences/Keychain usage, file stores, realtime reducers, and native iOS
bridges. No authoritative OpenAPI, JSON Schema, WebSocket schema, production
database, retention schedule, or real production data-size export is available.

- `VERIFIED_SOURCE`: names and behavior are visible in the dated source tree.
- `UNKNOWN`: backend, migration, security, or product authority is absent.
- `ASSUMPTION`: reversible target design only.

The current native types in `Sources/NexusDomain` are useful foundations, not a
complete parity schema. They deliberately omit many legacy fields and must not
cause silent data loss during DTO decoding or migration.

## 2. Data-classification baseline

| Class | Examples | Legacy locations | Native rule |
|---|---|---|---|
| Authentication secret | access/refresh tokens, temporary registration credential, OAuth token | `flutter_secure_storage`, native Keychain | Keychain only; never SQLite/UserDefaults/logs/backups |
| Cryptographic secret | content keys, wrapped keys, Secure Enclave identities, one-time lease material | native Keychain/Secure Enclave/protected files | separate `NexusSecurity` key hierarchy; non-exportable when possible |
| Sensitive personal data | email, profile, contacts, block state, device sessions, IP/user agent | Keychain account JSON, SharedPreferences, REST/cache | account-scoped protected database; minimal caches and redacted diagnostics |
| Communications content | message text, captions, drafts, quotes, story replies, files | SharedPreferences JSON/list, file caches, server | versioned SQLite/file store with File Protection and explicit retention |
| Protected communications | one-time/timed media and pending consumption | separate native protected files/journals/Keychain | physically and logically separate from normal cache; no sharing/PiP/backups |
| Preferences | theme, language, autoplay, swipe, reaction, notification UI preferences | SharedPreferences | account-scoped `UserDefaults` for small values; server policy remains authoritative where applicable |
| Operational metadata | outbox, cursors, transfer checkpoints, event dedupe, revisions | SharedPreferences/in-memory/native journals | SQLite WAL, actor-owned, crash-safe and idempotent |
| Cacheable public/remote media | avatars, thumbnails, ordinary downloaded media, Quick View | memory/file/cache plugins | bounded account-aware cache; signed URL is not stable asset identity |

## 3. Legacy storage inventory

### 3.1 Secure storage / iOS Keychain

`SecureStorageService` uses `flutter_secure_storage`. The installed iOS plugin
stores generic-password items without an explicit service value. A one-time
native migration is feasible, but lookup/delete behavior must be tested against
every supported installed Flutter version (`U-007`).

| Literal legacy key | Encoded value | Sensitivity | Native destination | Migration action |
|---|---|---|---|---|
| `access_token` | active access token string | secret | Keychain item scoped to active account/token kind | Import only after account identity is established; delete only after verified native commit |
| `refresh_token` | active refresh token string | secret | Keychain item scoped to active account/token kind | Same as above; never copy to SQLite |
| `accounts_v1` | JSON array of `userId`, access/refresh token, username, display name, avatar URL, email, bio, status, `addedAt` | mixed secret/PII | separate Keychain token pair per account plus non-secret account descriptor | Split atomically; preserve order; reject malformed/empty IDs without deleting source |
| `active_account_id_v1` | active user/account identifier | sensitive identifier | Keychain or protected app-state pointer | Validate against imported account set |
| `pending_auth_challenge_v1` | JSON: normalized email, `isLogin`, ISO expiry | authentication state/PII | Keychain `PendingAuthChallenge` | Preserve only if not expired; never migrate a verification code |

`VERIFIED_SOURCE`: a development-only in-memory fallback is used when iOS
Keychain returns missing-entitlement error `-34018`. That fallback is not
durable and must not exist in a production native client.

Additional native Keychain/Secure Enclave items are used by protected media,
one-time media, Twitch OAuth, and CallKit/VoIP support. Their literal access
groups/service names, migration eligibility, and installed-user population are
`UNKNOWN(DM-UNK-001)`.

### 3.2 SharedPreferences / UserDefaults

The legacy app uses SharedPreferences as both a preferences store and a small
database. Known logical groups include:

| Group | Verified legacy content | Native destination | Migration priority |
|---|---|---|---|
| Profile fallback | `user_id`, `email`, `username`, `display_name`, `avatar_url`, user-scoped avatar, bio/status in account snapshot | protected account/profile cache in SQLite; lightweight active display snapshot optional | Required for instant offline shell, but server remains authoritative |
| Explicit logout | `auth_explicit_logout_v1` and web-specific guard | protected session migration marker | Required to prevent accidental session resurrection |
| Appearance | `theme_dark`, `language`, `chat_theme_id`, custom theme JSON, wallpaper references | account-scoped preferences + files for wallpapers | Required for visual continuity after `U-002` |
| Notifications | messages/calls/channels/mentions/replies/followed-thread booleans, per-chat policy JSON, default swipe action | server policy repository plus local UI preferences | Required; server/local precedence is `UNKNOWN` |
| Composer | text drafts, attachment drafts, reply drafts, edit drafts, media-editor drafts, scheduled drafts | versioned SQLite draft tables/documents | Required; must survive crash/account switch |
| Chat cache | serialized chat list, legacy `cached_chats` | SQLite chat summaries | Optional import if server bootstrap is safe; required if offline migration is promised |
| Message cache | primary/backup string lists and metadata, up to 1,000 messages/chat | SQLite messages/attachments/reactions/references | High risk; import must stream and tolerate corrupt rows |
| One-time tombstones | primary/backup sets, up to 4,096/chat | protected tombstone/consumption table | Security-critical; must prevent resurrection |
| Pending sends | per-account/per-chat queued message JSON and retry metadata | SQLite outbox/send attempts | Critical; migration cannot duplicate accepted messages |
| WebSocket queue | per-account outbound envelopes, bounded to 200 | SQLite realtime outbox | Critical only if compatible with authoritative event version; otherwise quarantine |
| Read cursor outbox | per-account/chat cursor records and attempts | SQLite cursor outbox | Required for offline read reconciliation |
| Transfers | upload/download records, checkpoints, recovery journals | SQLite transfer database | Required for resumable in-flight work only after file existence/checksum validation |
| Scheduling | cached schedules, schedule drafts, recurrence state | SQLite scheduled message/draft tables | Capability-gated; server is authoritative |
| Browser workspace | tabs/session primary+backup, Quick View offline metadata | SQLite workspace tables + bounded file cache | Optional/feature-specific |
| Push installation | `push_install_id_v1`, `push_pending_token_v1` | Keychain/protected DB depending threat review | Must rebind after migration; APNs token itself is replaceable |
| Playback/settings | auto-download, auto-PiP and suppression date, double-tap emoji, update prompt state | account-scoped `UserDefaults` | Low risk |
| Entitlements | cached account entitlement JSON | SQLite cache with expiry/version | Never grants rights without server validation |
| App lock | lock metadata and lifecycle state | Keychain/LocalAuthentication policy store | Security review required before migration |

Large/durable JSON does not remain in `UserDefaults` in the native design.
`UserDefaults` is limited to small, non-secret, replaceable preferences.

### 3.3 File-system storage

| Legacy content | Verified behavior | Native destination/rule |
|---|---|---|
| Avatar fallback and ordinary media cache | cached URLs/files, signed URL refresh | `Library/Caches` with asset ID/revision metadata; evictable |
| Attachment/media temporary files | picker copies, compressed images/video, previews | `tmp` or operation-scoped staging directory; remove on cancellation/commit |
| Recorder segments/drafts | pause/resume segments, recovery, native composition | protected `Application Support/Accounts/<id>/DraftMedia`; journal in SQLite |
| Browser/document cache | downloaded versioned assets, Quick View offline content | bounded `Application Support` or `Caches` according to offline promise; checksum metadata in SQLite |
| Transfer staging | upload/download temp files and background session artifacts | stable operation directory keyed by transfer ID; atomic rename on verification |
| Protected/one-time encrypted assets | encrypted containers, wrapped keys, pending consumption/recovery | separate non-shareable protected root with strongest approved File Protection |

All filenames must be generated from internal IDs or digests, never raw user
filenames/URLs. Original display names belong in metadata. File migration must
validate containment, type, size and checksum before moving any legacy path.

## 4. Core identity and model map

### 4.1 Identifier rules

| Legacy concept | Observed representation | Native domain | Rule |
|---|---|---|---|
| User/account ID | mostly permissive string conversion | `UserID`, `AccountID` | distinct wrappers even if current raw values match; never use display username as identity |
| Chat ID | string/dynamic JSON | `ChatID` | account scope is always part of storage key |
| Server message ID | optional/string/dynamic | `MessageID?` | absent for optimistic message |
| Client message ID | client-generated string | `ClientMessageID` | stable across retry; reconciles once to server ID |
| Asset identity | URL in legacy paths plus newer asset ID/revision/checksum | `AssetID` + revision/checksum | signed URL is locator, not identity |
| Story/thread/schedule/transfer/call/session IDs | strings in feature-specific models | separate strong ID wrappers | do not collapse into one generic string in domain APIs |
| Event ID/version/sequence | mixed optional values and local dedupe keys | typed event identity, monotonic version/sequence | merge rules require `U-004` fixtures |

`ASSUMPTION(DM-ASM-001)`: strong IDs continue to encode opaque server strings
without changing their wire representation. If the backend publishes numeric or
UUID guarantees, DTO adapters change while domain call sites remain stable.

### 4.2 User/profile

| Flutter `User` field/concept | Native seed field | Target ownership/notes |
|---|---|---|
| `id` | `UserProfile.userID` | authoritative identity |
| `email` | `email` | sensitive; visibility policy required |
| `username` | `username` | mutable handle, not ID |
| `displayName` | `displayName` | localized/user-authored text |
| `localName` | `localName` | account-owner-specific contact alias |
| `avatarUrl` | `avatarURL` | signed URL may expire; store asset identity when supplied |
| `online`, `lastSeen` | `isOnline`, `lastSeenAt` | privacy-filtered ephemeral/server state |
| `bio`, `status` | `bio`, `status` | limits from entitlement/backend |
| block flags | `isBlocked`, `blockedMe` | server-authoritative capability impact |
| profile photo history/current | not yet represented in seed model | add profile-media entities with stable asset/revision IDs |
| QR payload | not yet represented | versioned transport value; never persist raw approval secret after use |

### 4.3 Chat/community summary

| Flutter `Chat` field/concept | Native seed field | Target ownership/notes |
|---|---|---|
| `id` | `chatID` | scoped by `accountID` |
| type/personal/group/channel/saved | `ChatKind` | `.unknown` preserves forward compatibility |
| name/title, avatar, description | `title`, `avatarURL`, `subtitle` seed | detail entity should not overload list subtitle |
| participant IDs/maps/member count | not yet in seed summary | normalized membership/participant tables or detail snapshot |
| last message/time | `subtitle`, `lastMessageAt` seed | target stores last-message ID/reference, not only rendered text |
| unread/mention counts | `unreadCount`, `mentionCount` | non-negative, server/reducer reconciled |
| role | `ChatRole` | server-derived; unknown roles deny privileged actions |
| mute/archive/pin | corresponding seed flags | mute policy needs expiry/mode, not only boolean |
| hide/lock/subscription/permissions | missing in seed | capability/policy snapshots; do not infer from plan or role alone |
| public/approval/invite | missing in seed | community detail/invite entities |
| read cursor/group receipt policy | missing in seed | cursor/capability entities and outbox |
| protected/one-time session flags | missing in seed | separate policy/security state, never a visual-only boolean |
| sequence/version | `version` seed | monotonic update/conflict rules blocked by `U-004` |

### 4.4 Message

| Flutter `Message` concept | Native seed | Required target extension/behavior |
|---|---|---|
| server/client/chat/account/sender identity | represented | composite uniqueness: account + server ID; account + client ID |
| text/system/deleted/media | `MessageContent` | preserve unsupported type and raw schema version for forward compatibility |
| created/edited time | represented | UTC `Date`; wire precision/time-zone fixtures required |
| delivery state | richer native enum seed | transport state and server receipt state must not regress each other |
| server/client sequence, revision/version | partially represented | deterministic merge and expected-revision conflict policy |
| reply target | `replyToMessageID` | add immutable reference snapshot, quote fragments/entities/hash |
| thread root/summary | `threadRootID` only | add root/reply counts, cursors, follow/mute/read state |
| attachments | `MediaAttachment` seed | add revision/checksum/encryption/lease/call/story/waveform/dimension metadata |
| reactions | missing in seed | normalized reaction aggregate and local optimistic mutation identity |
| forward metadata | missing | attribution/privacy/caption modes and immutable source snapshot |
| pin/silent/status/read receipts | partially or not represented | explicit policy/state types |
| TTL/views/view-once/one-time | attachment booleans seed only | separate ephemeral policy/lease/consumption state machine |
| story reply/call event/invite event | unsupported/system seed only | typed message payloads when authoritative schemas exist |
| composer document/entities | missing | versioned rich content document and UTF/grapheme adapter |
| deletion/tombstone | `.deleted` content seed | durable tombstone with version/reason/scope; never infer from absent row |

### 4.5 Attachment/media

| Flutter `MessageAttachment` concept | Native seed | Required extension |
|---|---|---|
| URL/thumbnail/local path | remote/thumbnail URL | local path belongs in persistence/cache metadata, not portable domain payload |
| immutable asset ID | `assetID` | mandatory target identity where server provides it |
| revision/checksum | missing | required for replacement, cache invalidation and download verification |
| MIME/name/size/duration | represented | validate rather than trust extension |
| dimensions | missing | pixel width/height/orientation/color-space metadata |
| encryption/protected/malware | only protected boolean | typed security classification and scan state |
| view-once/TTL/lease | only view-once boolean | separate server policy and lease state |
| video circle/waveform | media kind/duration only | typed video-note/audio waveform metadata |
| story/call data | missing | typed payload or explicit unsupported preservation |
| caption/caption placement | message media caption only | structured caption document and placement |

### 4.6 Other domain entities requiring native parity

| Domain | Verified legacy data | Native requirement |
|---|---|---|
| Membership | group member, role, admin title, permissions, join status | membership entity keyed by account/chat/user, versioned role/capabilities |
| Stories/status | legacy and new story models, audience, media, overlays, expiry, viewer/reaction/reply/upload state | choose canonical DTO/domain; stable story/media IDs; separate upload draft from published story |
| Entitlements | free/plus/business_creator, max file/bio limits, string capabilities | server-sourced `UserEntitlements` with expiry/version and unknown capability preservation |
| Notification policy | global categories, chat modes/custom/mute expiry, swipe action, thread follow/mute | distinguish server policy, device preference and transient undo |
| Schedule | later/reminder/recurring/online/silent, recurrence/time zone, occurrences and draft | schedule entity with IANA zone, next occurrence, server version and idempotency key |
| Transfers | asset/operation IDs, phase, progress, attempts, priority, checkpoints, checksum/encryption manifest | durable transfer and attempt records; progress is derived/ephemeral |
| Browser/document | tab/source/history, asset ID/revision/checksum, page/outline/search, offline metadata | account-scoped workspace and document-version entities |
| Calls/sessions | call IDs/type/state/participants/quality/signaling; device sessions/IP/user agent/push | separate call history, live call state and device session snapshots |

## 5. Network DTO and realtime normalization

The Flutter client frequently accepts multiple aliases and dynamic
`Map<String, dynamic>` shapes. The Swift rewrite must not replace this with
fragile one-shape `Codable` and call that parity.

1. Preserve raw transport DTOs inside `NexusNetworking`; domain models never
   decode wire JSON directly.
2. Use tolerant enum decoding with explicit unknown values and capture schema
   version/event type.
3. Record sanitized unknown-field/type diagnostics without message content,
   tokens, URLs with secrets, or cryptographic material.
4. Convert dates through one tested adapter supporting the actually observed
   wire formats; normalize to UTC internally.
5. Reject missing authoritative IDs for server-owned rows, while allowing a
   valid client message ID for optimistic rows.
6. Merge REST snapshot, local optimistic state and WebSocket events through one
   version/idempotency reducer. UI never independently mutates durable truth.

Known outbound realtime concepts include send, typing, read, edit/delete,
reaction, forward, pin/unpin and online-status request. Known inbound concepts
include message lifecycle, receipts, edits/deletes/pins/reactions, presence and
typing, chat/member/settings, stories, threads, schedules, group receipts,
one-time/protected-media events, calls, invites, sessions, users and sync/media
revision events. Envelope schema, version, ordering and replay remain `U-004`.

## 6. Target persistence ownership

ADR-0003 selects versioned SQLite in WAL mode behind repositories. Names below
are logical records, not a frozen SQL schema.

| Logical record group | Minimum keys/invariants | Owner |
|---|---|---|
| account/profile cache | account ID, user ID, version, fetched/updated time | account/profile repository actor |
| chat summary/detail | account + chat ID, server version, flags/counters; normalized last-message reference | chat repository actor |
| participant/membership | account + chat + user ID, role/capability version | community repository actor |
| message | account + chat + server ID and unique client ID, sequence/version/tombstone | message repository actor |
| message content/reference | versioned content document, reply/quote/forward/thread references | message repository actor |
| asset/version | asset ID + revision, checksum, MIME/size/security class; signed locator expiry | media repository actor |
| reaction/receipt | message + actor/reaction or receipt cursor/version | realtime/message repository actor |
| outbox operation | stable operation/idempotency key, payload version, dependency IDs, attempt/next retry | sync/send actor |
| draft | account + feature scope + stable draft ID, schema version, updated time | draft repository actor |
| transfer/checkpoint | account + transfer/asset ID, state, byte ranges/checksum/file identity | transfer actor |
| story/status | account + story ID/version/expiry/audience; separate draft/upload | story repository actor |
| schedule | account + schedule ID/client ID, recurrence zone/version/state | scheduling actor |
| notification policy | account + chat/thread/category, server version/mute expiry | notification repository actor |
| workspace/document | account + tab/source and asset revision/checksum; bounded offline index | workspace actor |
| tombstone/consumption | account + message/asset ID, authoritative version and lifecycle state | message actor; separate protected-media actor for one-time data |

Every durable table/record is account-scoped. Foreign keys and repository APIs
must make cross-account reads structurally difficult. SQLite contains no access
tokens, refresh tokens, OAuth tokens, private keys or unwrapped content keys.

## 7. Flutter-to-Swift store migration map

| Legacy source | Native importer | Commit condition | Rollback/source handling |
|---|---|---|---|
| Keychain active tokens and `accounts_v1` | `LegacyKeychainImporter` inside `NexusSecurity` | token/account split written, read back, account set consistent, optional refresh validation succeeds | Leave legacy items until staged migration is accepted; importer idempotent |
| Pending auth challenge | auth importer | parse succeeds and expiry is future | Invalid/expired item ignored then removed only after migration marker |
| SharedPreferences profile fallback | account/profile importer | account ID matches imported account and row validates | Keep source; server refresh may supersede |
| Theme/language/lightweight settings | preferences importer | value maps to supported enum/range | Unknown values use documented fallback and are logged without PII |
| Chat/message caches | streaming SQLite importer | each batch transaction validates IDs/account scope; integrity check passes | Checkpointed/resumable; source untouched until full verification |
| One-time tombstones/pending consumption | protected migration actor | security version understood and target record committed | Unknown version blocks protected feature; never drop tombstone |
| Pending messages/outbox | send migration actor | idempotency/client ID and payload version are accepted; server status reconciled before retry | Quarantine ambiguous records; never blindly resend |
| Draft stores | versioned draft importers | schema adapter exists and referenced local files are valid | Preserve incompatible source and show recovery/export path if product requires |
| Transfer records/files | transfer migration actor | file exists inside allowed root, size/checksum/operation identity match | Mark needs-user-retry rather than duplicate upload |
| Browser tabs/offline docs | workspace importer | URL/source passes navigation/security policy and cache checksum passes | Safe to omit only if product approves non-critical state loss |
| App-lock/protected-media native items | security-specific migration | threat-model-reviewed exact key/service/access-group mapping | No generic importer; failure must lock protected content, not downgrade security |

Migration is side-by-side and resumable. It records source version, target
schema, per-stage checksum/count, completion marker and last verified account.
It must be safe to crash between any two rows and safe to run again.

## 8. Lifecycle, retention, and deletion rules

| Event | Required native behavior | Unresolved authority |
|---|---|---|
| Account switch | cancel prior-account tasks, hide UI, flush/checkpoint writes, swap repository scope, rebind push/VoIP/realtime, then restore validated paths | exact timeout/error UX |
| Explicit logout | set guard first; stop media/calls/realtime; revoke if possible; remove secrets; purge or retain scoped caches per approved policy; prevent offline restore | legal retention and multi-account semantics (`U-015`) |
| Remote session revoke | immediately invalidate token/account runtime, cover content and follow same teardown | event/push ordering and offline behavior |
| Message delete | write versioned tombstone before removing visible payload; reconcile server scope | retention/legal/server version |
| One-time consume | durable pending-consumption record before plaintext starts; finish/delete idempotently on background/crash | atomic server lease (`U-008`) |
| Media revoke/revision | cancel playback/download, invalidate locator/cache by asset revision, keep safe message placeholder | authoritative event schema (`U-004`) |
| Cache clear | never delete drafts, outbox, transfer checkpoints, tokens, protected tombstones or active-call assets | product UI wording and exact categories |
| Memory pressure | release decoded/player/WebKit objects, not durable state | measurable resource budgets (`U-013`) |

## 9. Integrity and test obligations

- Migration fixtures for every supported Flutter storage version, including
  malformed JSON, missing fields, duplicate accounts, expired challenges,
  corrupt primary cache with valid backup, orphan files and interrupted writes.
- Repository tests for 100k messages, WAL checkpoints, account isolation, FTS,
  tombstones, optimistic/server ID reconciliation and concurrent readers.
- Realtime chaos tests for duplicate, delayed, missing and out-of-order snapshots
  and events, reconnect replay and account switch during a write.
- Security tests proving token/key absence from SQLite, UserDefaults, logs,
  analytics, crash reports and ordinary media cache.
- Upgrade, downgrade and rollback rehearsals on copies of real sanitized stores.
- Logout/revoke/cache-clear tests with active send, upload, playback, recording,
  call, Quick View, protected viewer and pending one-time consumption.

## 10. Local UNKNOWN and ASSUMPTION findings

| ID | Type | Question/statement | Required evidence/owner | Blocks |
|---|---|---|---|---|
| DM-UNK-001 | `UNKNOWN` | Exact Keychain service/access-group/accessibility and item names for all Flutter/native protected/Twitch/call data | installed-app dump from test build + security owner | Secret/protected migration |
| DM-UNK-002 | `UNKNOWN` | Full SharedPreferences key/version catalog across supported released builds | release artifacts and migration fixtures | Existing-user migration |
| DM-UNK-003 | `UNKNOWN` | Authoritative wire field types, nullable rules, date precision, enum values and error schema | OpenAPI/JSON fixtures (`U-003`) | Production DTOs |
| DM-UNK-004 | `UNKNOWN` | Event versions, ordering, sequence/cursor/replay and conflict authority | realtime schema (`U-004`) | Sync reducer |
| DM-UNK-005 | `UNKNOWN` | Production counts/sizes for accounts, chats, 100k+ messages, drafts, stories, browser tabs and media | analytics/sanitized export (`U-006`) | Schema/index/cache budgets |
| DM-UNK-006 | `UNKNOWN` | Legal retention, account deletion/export, backups and protected-media recovery | legal/product/security (`U-015`) | Purge/migration policy |
| DM-UNK-007 | `UNKNOWN` | Whether token/key migration is permitted and compatible across signing/access-group changes | security/release (`U-007`) | Silent session continuity |
| DM-ASM-001 | `ASSUMPTION` | Server identifiers remain opaque strings wrapped by strong Swift ID types | backend owner; expires with schema approval | DTO adapters only |
| DM-ASM-002 | `ASSUMPTION` | SQLite/GRDB-style repository schema is used for durable domain state and UserDefaults only for small preferences | ADR-0003; benchmark before schema freeze | Replaceable behind repositories |
| DM-ASM-003 | `ASSUMPTION` | Normal cached content can be rebuilt from server, while drafts/outbox/tombstones/checkpoints require lossless migration | product/backend owner | Migration tiering and UX |

## 11. Completion gate

This map becomes complete only after authoritative schemas and real fixtures
resolve field types and merge rules; every released legacy storage version has
an importer/rollback test; retention and account deletion are approved; all
stores have data classification, owner, schema version, protection class,
backup policy and purge behavior; and production-sized integrity/performance
tests pass on the accepted device matrix.
