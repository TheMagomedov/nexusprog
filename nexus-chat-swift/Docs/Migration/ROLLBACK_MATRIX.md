# Nexus Native Rewrite — Rollback Matrix

Status: PROVISIONAL — every canary requires a completed rehearsal record

## 1. Rollback principles

1. A remote flag may stop new native work; it does not erase state.
2. Accepted server mutations are reconciled before changing event ownership.
3. Legacy credentials/data remain readable through the approved rollback
   window.
4. Native migrations are copy-first, versioned, idempotent, integrity-checked,
   and resumable.
5. Native and legacy paths never concurrently own the same mutable local draft
   or outbox.
6. Protected/ephemeral rollback fails closed; it never routes to a less secure
   viewer.
7. Transfer source files/checkpoints remain until server reconciliation and
   reference-count cleanup finish.
8. A rollback is complete only after account, event, route, overlay, player,
   camera, audio, PiP, transfer, and background-task ownership is verified.
9. Destructive cleanup requires Gate G7 and is not part of ordinary rollback.

## 2. Severity and decision

| Level | Examples | Default action |
| --- | --- | --- |
| P0 | Secret exposure, data loss, auth/account leak, one-time replay, protected-content leak | Immediately disable affected native slice; fail closed; invoke Security/Release incident path |
| P1 | Chats fail to open, duplicate send, lost draft, rollback failure, crash/hang regression | Stop cohort expansion and roll back affected slice |
| P2 | Measurable performance/accessibility/localization regression without data/security impact | Freeze cohort; reduce quality or roll back slice after preserving evidence |
| P3 | Cosmetic non-critical defect within accepted fallback | Hold or patch under normal gate; no automatic ownership change |

## 3. Rollback matrix

| Key / slice | Trigger | Immediate action | State preserved/reconciled | Return path | Rehearsal evidence |
| --- | --- | --- | --- | --- | --- |
| RB-FOUNDATION Contract layer | DTO mismatch, auth-header or error-mapping regression | Disable native_contract_layer_v1; stop new requests | In-flight idempotent requests finish/cancel by operation policy; capture sanitized fixture | Approved legacy transport | Contract replay and cancellation tests |
| RB-PERSIST Native persistence/sync | Corruption, ordering gap, migration failure, wrong account scope | Stop native writes/realtime; snapshot native DB; fail affected writes | WAL/checkpoint, outbox, tombstones, sequence, integrity report | Legacy store/event owner or safe read-only mode | Kill-during-migration, integrity, account-isolation tests |
| RB-DESIGN Design system | OS-specific render/accessibility/GPU regression | Disable custom treatment or native design composition | No user data affected | Geometry-compatible material/legacy presentation | Snapshot, VoiceOver, Reduce Transparency, FPS tests |
| RB-AUTH Auth/registration | Login loop, token loss, PII leak, migration verification failure | Stop new native auth; clear only invalid temporary challenge; preserve evidence securely | Verified legacy credential remains; rotated server token recorded atomically | Approved legacy auth build/path; explicit re-auth only if security requires | Existing/new account, refresh, migration/rollback tests |
| RB-ACCOUNT Multi-account | Cross-account data/route/push leak or switch failure | Lock account switching; teardown affected account tasks | Per-account tokens, native DBs, drafts, route state remain isolated | Last verified account via legacy/native safe path | Rapid switch, logout, revoke, background tests |
| RB-LOCK App lock | Preview leak or unlock failure | Hide sensitive UI; require approved re-auth/unlock | Lock policy and account session preserved | Legacy lock or signed-out safe shell | Background snapshot and biometric fallback tests |
| RB-SHELL App shell/navigation | Route loop, deep-link bypass, lost state | Stop accepting new native routes; dismiss account-local overlays | Drafts, selected tab, safe restoration snapshot | Legacy route/deep-link handler | Cold/warm/deep-link/push/account-switch route suite |
| RB-CHATLIST Chat list | Tap blocked, wrong chat, swipe state leak, hang | Disable native_chat_list_v1 after current navigation settles | No read mutation from peek; scroll state optional | Legacy list with stable chat identity | Every-row tap, gesture, overlay, 500-row tests |
| RB-TEXT Basic messaging | Duplicate/lost send, wrong ordering/read, draft loss | Stop new sends; pause native event ingestion after checkpoint | Reconcile clientMessageId/server ID, outbox, draft, cursor | Legacy messaging reads/writes after ownership handoff | Lost ack, duplicate/out-of-order, offline/relaunch tests |
| RB-RENDERER Message renderer | Crash, memory/FPS/anchor/accessibility regression | Switch renderer at safe chat boundary; stop media leases | Message/domain state unchanged; preserve scroll anchor if compatible | Legacy renderer or accepted alternative native renderer | 1k/10k/100k, edit/delete/live insert tests |
| RB-COMPOSER Composer | Cursor/draft loss, keyboard loop, invalid structured entities | Disable send from affected editor; persist validated draft version | Text/entities/selection where compatible; attachment draft files | Legacy composer/import bridge | Relaunch, keyboard, selection, per-account/chat tests |
| RB-TRANSFER Unified transfer | Duplicate upload, corrupt file, resume/background failure | Pause scheduler; stop new tasks; retain checkpoints/source files | Upload session, ETag, checksum, accepted message/asset refs | Legacy transfer or manual retry after reconciliation | Kill/relaunch, signed URL expiry, range/resume, cancel tests |
| RB-DOWNLOADS Download UI | UI/history bug without task corruption | Disable native Downloads UI only | Transfer tasks/checkpoints continue under owner | Legacy downloads surface | Shared-task observation and clear-vs-delete tests |
| RB-ATTACH Attachments | Permission/privacy/capability/send defect | Stop new attachment preparation; preserve draft selection | Local draft files and permissions state; no orphan upload | Legacy attachment picker/send | Permission, cancel, relaunch, source cleanup tests |
| RB-VOICE Voice | Recording loss, audio-route leak, duplicate player | Pause/stop capture safely; checkpoint segments; release lease | Segment draft and source audio until user decision | Legacy voice for new recordings; native draft recovery if compatible | Interrupt, headphone, proximity, crash recovery tests |
| RB-VIDEO-NOTE Video note | Camera remains active, black frame, recording loss | Stop session, checkpoint segments, release camera/player lease | Draft segments/last frame/source file | Legacy video-note capture for new work | Pause/resume/orientation/background/camera-release tests |
| RB-MEDIA-EDIT Media edit | Revision conflict/data loss/old asset removed early | Abort commit; retain old server asset and local draft | Expected revision, new upload, original asset references | Legacy editor or unchanged message | Conflict, upload-before-delete, atomic rollback tests |
| RB-EPHEMERAL One-time media | Replay, lease ambiguity, capture/cache leak | Disable feature immediately; revoke/consume according to server truth; purge plaintext | Encrypted evidence and idempotent consumed/delete state only | Disabled placeholder; never insecure legacy viewer | Two-device lease, crash/background, cache/share/PiP tests |
| RB-REACTIONS Reactions | Duplicate/lost reaction or event loop | Stop new native mutations; checkpoint event sequence | Server-authoritative reaction state | Legacy reaction mutation after reconciliation | Duplicate/out-of-order/retry tests |
| RB-REFERENCES Replies/threads | Broken source link/range/read cursor | Stop new reference/thread mutations | Stable message IDs, immutable quote snapshots, thread cursor | Legacy feature/read-only native display | Unicode, deleted/edited source, context loading tests |
| RB-FORWARD Forwarding | Attribution/privacy leak, duplicate partial send | Stop new forwarding; reconcile per destination | Forward operation IDs, source snapshot, destination results | Legacy forward after capability check | Multi-target partial failure/idempotency/privacy tests |
| RB-STORIES Stories | Multiple players, expiry/privacy/upload corruption | Stop new native create/reaction; release player; invalidate unsafe cache | Server story IDs/privacy/expiry/upload checkpoint | Legacy viewer/creator where policy-compatible | Expiry, privacy edit, buffer/pause, upload resume tests |
| RB-PROFILE Profiles/status | Wrong primary/privacy/reorder state | Stop mutations; fetch server truth; preserve local draft | Stable media IDs and pending revision | Legacy profile/status | Optimistic rollback/reorder/privacy tests |
| RB-CONTACTS Contacts | Permission/privacy/sync defect | Stop sync and revoke in-memory access; do not delete server contacts | Permission state and server truth | Legacy contacts or disabled state | Denied/limited/revoked permission tests |
| RB-GROUPS Groups/channels | Incorrect role/moderation authorization | Disable mutation controls; refresh server roles | Server IDs/roles and pending idempotent operations | Legacy surfaces/read-only native | Role change/revoke/moderation contract tests |
| RB-SEARCH Search | Privacy leak, stale/wrong account results | Disable affected source; clear only derived index after snapshot | Authoritative records untouched | Legacy/server search | Account/privacy/index rebuild tests |
| RB-WORKSPACE Browser/documents/Twitch | Paywall bypass, script execution, memory/state failure | Close unsafe content; suspend tabs/renderers; stop protected playback | Sanitized tab/document state if safe | System browser/Quick Look or legacy workspace | Sanitization, macro denial, restoration/memory tests |
| RB-PLAYBACK Playback/PiP | Protected content enters PiP, wrong source/rate, player leak | Stop PiP/player; release lease; invalidate access | Non-sensitive preference only | Inline/system-safe playback | Revoke/background/source restoration tests |
| RB-PIP System PiP | Protected/revoked asset enters PiP, source restoration fails, controller leaks | Stop AVPictureInPictureController, release the player lease, clear unsafe restoration context | Non-sensitive playback preference only; no protected snapshot | Inline approved playback or disabled PiP | Protected/revoke/background/source restoration tests |
| RB-SCHEDULE Scheduling | Duplicate/missed occurrence, timezone error | Stop schedule mutations; do not emulate scheduler locally | Server schedule/occurrence IDs and attachments | Legacy schedule UI/server truth | DST, retry, pause/skip, duplicate occurrence tests |
| RB-NOTIFY Notifications/mute/read | Duplicate push reason, mute marks read, preview reads | Stop native policy mutations/read tracking; refresh server cursors | Server mute/read state and event sequence | Legacy policy/read owner | Multi-device, preview, exception, pagination tests |
| RB-READ Read receipts/details | Preview advances read, wrong participant/timestamp/privacy scope | Stop native visibility tracking and read mutations; fetch server cursor/details on demand | Server-authoritative read cursor/timestamp and thread cursor | Legacy read owner or read-only native display | Preview/peek, thread, group pagination, privacy, multi-device tests |
| RB-SETTINGS Settings/devices | Privacy not applied, revoke/logout cleanup failure | Disable mutation; refresh server truth; hide sensitive metadata | Server settings/session state; local appearance where safe | Legacy settings | Revoke, conflict, account deletion/logout cleanup tests |
| RB-SUBSCRIPTION Entitlements | Rights inferred locally, purchase policy violation | Remove gated access pending backend refresh; stop purchase route | Backend entitlement receipt/state | Legacy approved website/read-only plan view | Restore/expiry/offline/server-conflict tests |
| RB-CALLS Calls | Signaling/media/audio/CallKit/privacy regression | Prevent new calls; end or hand off active call using engine-safe policy | Server call log/signaling diagnostics, no media secret | Legacy call engine or disabled calls | Incoming/outgoing/reconnect/interruption/background tests |

## 4. Database and file rollback

Before any schema or file-layout mutation:

- record source version and account scope;
- create an approved backup or copy-on-write snapshot where feasible;
- verify available disk space;
- make each step idempotent and interruption-safe;
- write integrity metadata before marking completion;
- retain a reader for the previous compatible version;
- never move one-time/protected files into a normal rollback cache;
- never delete legacy values until Gate G7.

UNKNOWN RB-U-001: the supported downgrade/compatibility window is blocked by
U-007 and must be decided before TestFlight migration.

## 5. Rollback rehearsal acceptance

A rehearsal passes only when:

- the trigger is injected or reproduced;
- the remote/local flag transition occurs at a safe state-machine boundary;
- pending server operations are reconciled without duplicate/loss;
- account/resource/task ownership is released and reacquired correctly;
- legacy/native destination opens with expected data and navigation;
- integrity, security, accessibility, and diagnostics checks pass;
- the result is linked from the applicable phase-gate record.
