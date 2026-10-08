# Nexus Native iOS

The active chats/calls/settings migration now builds the actual Telegram iOS
source through [telegram-integration](../telegram-integration/README.md).
This Swift/SwiftUI project remains the source of the preserved Nexus Auth and Feed
modules and the previously qualified client. Its old chat/call/settings screens
are not linked into the new source fork. The development and release boundaries
are defined in the repository-level [project manifest](../PROJECT_MANIFEST.md).

The former Flutter client is frozen historical and migration evidence. It is not
a build input, release fallback, or second supported implementation. The tree is
preserved without deletion under the
[legacy freeze policy](Docs/LEGACY_FREEZE_POLICY.md).

## Current stage

The native app now boots through the real production composition and exposes
four primary tabs—Contacts, Calls, Chats and Settings—plus a detached global
search destination. It is no longer a single-screen migration demo.
User-facing modules below use legacy REST routes covered by native contract
tests and preserve offline/account boundaries.

The application and UI source boundary is now native Swift/SwiftUI with no
Flutter/Dart runtime or release fallback. The reviewed Rust E2EE core remains a
deliberate cryptographic implementation exception behind the Swift
`NexusE2EE` adapter; rewriting audited protocol code only to change language
would increase security and interoperability risk. This is still **not an App
Store readiness claim**: unknown destructive or cryptographic contracts remain
fail-closed, and the physical Android↔iPhone qualification matrix is still
required.

Implemented in the current native targets:

- Swift 6 modules with strict-concurrency boundaries, typed identifiers,
  networking, security, SQLite persistence, and SwiftUI composition.
- Application bootstrap opens and migrates SQLite off the main actor, while
  launch-time push/deep-link events remain bounded and are replayed after the
  native coordinator is installed.
- Native SwiftUI app shell and a system-first Liquid Glass design system with
  accessibility fallbacks.
- Shared bounded motion primitives now cover shell/auth transitions, tab and
  badge changes, chat-list updates, newly appended messages, composer/media
  state, calls, stories, communities and supported profile flows. Every effect
  honors Reduce Motion; initial hydration, pagination and native scroll/swipe
  physics are deliberately left unanimated.
- Registration, authentication, session refresh, logout, and provisional
  non-destructive legacy credential migration.
- Offline-first chat list with All/Unread/Personal/Groups/Channels filters,
  archive, pin, mute and read-state mutations. Debounced global discovery uses
  the audited `GET /search` and `GET /users/search` contracts for messages,
  groups, channels and users; navigation resolves the selected server ID
  through an authoritative account-scoped chat read instead of trusting the
  search row as membership evidence.
- Contract-tested hide/show, clear-history and delete/leave adapters use the
  audited legacy routes, account ownership, server-derived role guards,
  confirmation and optimistic rollback. The server-backed hidden-chat list
  requires device-owner authentication before any title is rendered. Exact
  invalidation semantics for an already-cached message timeline after
  `history/me` or `history/all` remain a backend handoff blocker.
- Cached message timeline, drafts, stable optimistic identity and retry, plus
  contract-tested photo, video, document and voice-message upload through
  `/files/upload` and `/messages/`. Native Photos, Files, AVFoundation recording,
  image, and AVPlayer video/audio rendering are integrated. Ordinary media can
  refresh an expiring signed URL through `/files/media-url/refresh`; canonical
  handoff-0035 media documents retain stable ID/revision/variants and refresh
  through `GET /media/documents/{document_id}`. Legacy documents
  use a bounded, foreground-only account-scoped download and native Quick Look/
  share presentation. Each live media-resource session retains at most eight
  prepared documents and 256 MiB, evicting the oldest files first; the per-file
  limit remains 128 MiB. Still-image requests are coalesced, decoded to
  display-size buckets for fixed-size avatars/thumbnails, retained in a shared
  64 MiB decoded LRU, and release both encoded and decoded memory on an iOS
  memory warning.
- Long conversations retain every cursor page instead of collapsing back to a
  bounded newest-message cache window. Timeline identity/server lookups are
  indexed, visibility/read work scales with materialized rows, and inactive
  conversation stores release presentation tasks through a 12-entry LRU while
  durable draft/outbox work remains owned by the store.
- Handoff-0035 GIF/sticker models and REST adapters cover capability status,
  search/trending, opaque pagination, library/hash sync, favorites/reselect,
  sticker catalog/install/order/recent, and stable-identity sends. Plain special
  media remains unavailable in secret/E2EE or unauthorized channel contexts.
  KLIPY is admitted only from exact HTTPS host `static.klipy.com` through a
  credential-free ephemeral/memory-only path; its full media is not persisted
  for sharing or copying, and official light/dark attribution assets are
  included for the picker.
- Native reply, edit, delete, reactions, read receipts and server search, with
  optimistic rollback, reply metadata and secret/channel fail-closed guards.
  Persisted messages can be pinned/unpinned, forwarded through server-returned
  target chats, copied and shared. Strict contact/location/poll/checklist
  documents are decoded and rendered receive-only; typed structured creation
  remains fail-closed because its server DTOs are not authoritative.
- The composer uses native selection/IME handling for cursor-aware emoji entry.
  Up to ten ordered media drafts persist in account-scoped SQLite storage;
  enqueue consumes the corresponding draft slot in the same transaction as the
  durable outbox insert. Inspection, camera capture, photo crop/quality, document
  Markup copies and video trim/quality operate on app-owned files. Selected media
  are sent as individual messages, with the caption on the first item.
- Forwarding supports a reviewed recipient and sequential batches with stable
  retry identities. Reactions serialize the latest selection, so rapid changes
  do not lose the user's final intent. Reply/search restoration can fetch the
  verified handoff-0061 message window without replacing retained timeline pages
  or marking unseen messages read. A return control restores the earlier reading
  position after an in-chat jump.
- Voice recording supports pause/resume and interruption recovery. Voice playback
  retains an account/chat-scoped queue across navigation and supports the next
  item; the receiver proximity route is limited to eligible built-in audio
  routes. Video notes support camera choice before recording and bounded live
  zoom. Live camera switching within one recording is not implemented because
  changing the AVCaptureMovieFileOutput device ends its file.
- Chat-list presentation includes local draft previews, read-only long-press
  previews, muted unread badges, archive undo and removable recent searches.
  Verified search filters cover messages, attachments, links and time periods;
  unsupported adapters do not advertise those controls. Story hiding is local
  and account-scoped. Storage settings support selected categories and report
  measured released bytes after each operation.
- Email authentication has a native welcome screen and distinct email, code and
  profile steps, with persistent drafts, keyboard-aware actions and contextual
  help. Existing challenges and session recovery bypass the welcome screen;
  the server remains authoritative for verification and account creation.
- Archive help explains the actual manual archive, restore and notification
  behavior. Settings retain their Nexus icons and routes with clearer groups;
  Nexus Premium displays verified account entitlements and actual billing
  availability. Calls have localized filters, status text and accessible
  controls. These presentations support both themes and large text without
  introducing simulated purchases or changing call/authentication protocols.
- Conservative text admission guards: non-empty trimmed input, at most 16,384
  Unicode scalars, a local rolling window of 120 submissions per 60 seconds,
  and no plaintext fallback for secret chats or restricted channel roles.
- The `NexusE2EE` Swift module, handoff-0035 Rust source/vector, the
  `NexusE2EECore.xcframework`, backend/wire adapters, ordered security gates,
  rollback protection, and a ThisDeviceOnly Keychain-backed local state store.
  There is no production client activation route, and the recorded server
  capability remains disabled.
- Native stories/statuses: active rail, text/image/video publication, viewer,
  viewed deduplication, reactions, replies and authorized deletion.
- Native Contacts, Groups and Channels with live search, creation, join/invite,
  details, editing, leave/delete, invite create/list/revoke, join-request
  approve/reject, member administration and server-derived role guards. Contact
  block/unblock and report mutations use the audited user routes with rollback.
  A contact opens the exact existing/created personal chat through the server
  contract and exposes audio/video call actions. Remote community documents and
  creation input now have explicit byte, depth, collection and identifier
  bounds; a mixed malformed list is rejected rather than partially trusted.
- Native Profile and Settings with `/users/me`, username/bio/avatar history,
  devices/session revocation, privacy, blocked users/reporting, appearance,
  language, and account-owned cache controls. Notification categories use the
  exact authenticated `GET`/`PUT /users/me/notification-settings` four-boolean
  contract, an account-scoped load-only fallback cache, and server-failure
  rollback; no undocumented sound DTO is fabricated.
- The `NexusSettings` secure deletion flow is connected to the authoritative
  2026-07-15 production contract: `POST /users/me/account/deletion/request`
  requests the email challenge and `POST /users/me/account/deletion/confirm`
  submits `DELETE`, `challenge_id`, and the six-digit code. A server-confirmed
  deletion uses key-first E2EE crypto-erasure, then account-scoped database and
  credential cleanup; signed end-to-end cleanup evidence is still required.
- The `NexusCalls` runtime: PushKit/CallKit ownership, one authenticated
  signaling socket, `/setup` recovery, incoming and outgoing WebRTC offer/
  answer paths, TURN and local/remote ICE buffering, terminal teardown and live
  call history. The native active-call surface renders real local/remote video,
  and its timer begins only after RTC reaches `connected`. Local and remote ICE
  deduplication use a bounded FIFO window of 256 candidates per call.
- Account-scoped FCM registration/deletion and notification/deep-link routing.
  The app target now links the exact Firebase Apple SDK 12.14.0
  `FirebaseCore`/`FirebaseMessaging` products and bundles the native client
  `GoogleService-Info.plist`, so the bridge is compiled into the production
  app. Environment ownership and real-device token delivery still require
  qualification; a raw APNs token is never sent as FCM.
- The ordinary application WebSocket implements bounded protocol-v2 control,
  cursor resume/replay, durable event deduplication and `event_ack` only after
  account-scoped SQLite checkpoint/reconciliation commit. Recognized events are
  REST invalidation hints; undocumented bodies are never projected as database
  truth. Operation acknowledgements and stable IDs are typed, while outbound
  mutation payloads remain gated on the missing per-operation schemas.
- Authenticated feature clients and caches carry an immutable expected account
  and fail closed across account switches. The known exception is the
  long-lived call REST boundary: it still needs a per-call owner field without
  incorrectly scoping unauthenticated delivery-secret routes.
- The app target owns `PrivacyInfo.xcprivacy`, including observed required-
  reason API declarations and conservative non-tracking app-functionality data
  categories. This is an implementation artifact, not legal approval of
  retention, processing purposes or the App Store privacy label.
- Debug preview data is available under the isolated simulator preview gates:
  the preview launch argument/environment, signed-out auth mode and a valid
  session UUID. Both XCUI tests and the local launcher provide these gates;
  normal Debug and Release launches
  use real authentication, persistence and network services. The production
  settings/search/community surfaces omit unsupported interactive rows instead
  of routing to generic “unavailable” alerts, and the final Release binary
  contains no preview identities or preview launch arguments.

Intentionally not claimed complete: E2EE interoperability/security approval,
signed physical-device account-deletion cleanup and call qualification, group
calls, typed structured-message sending, background or resumable media transfer,
every advanced Flutter composer/browser surface, complete realtime payload/
mutation-outbox parity, signed remote rollout controls, TestFlight/CI
qualification, measured performance/accessibility parity, or chat folders.
Handoff 0035 now describes folder REST routes, but the native product slice is
not declared complete until its models, migration and end-to-end behavior are
qualified.

## Verified handoff snapshot

Snapshot: 2026-07-23

- `NexusChat_iOS_Backend_Handoff_0035.zip` was received as a contract/evidence
  bundle, not a runnable backend. Its SHA-256 is
  `6efd12b26afcea19117cc7bd59ac99d1963d9a114da8e0f69e694471c5ef8597`;
  all 37 files in its checksum catalog pass verification.
- The delivered OpenAPI contains 231 paths, 280 operations and 147 schemas.
  Empty success schemas, absent operation-level errors/headers, missing native
  call bodies and incomplete WebSocket payload schemas remain documented
  contract blockers.
- The imported locked Rust suite passes its committed host tests. The generated
  XCFramework manifest passes 7/7 hashes and contains device `arm64` plus
  Simulator `arm64`/`x86_64` slices. This is build/package evidence, not real
  Android↔iPhone interoperability or cryptographic approval.
- The app marketing/build version is `1.0.249 (256)`.
- The dated final sequential package run completed with zero failures. The exact
  whole-suite total is intentionally not a release invariant; use the current
  `Native Swift CI` run and retained logs as authority. The auth regressions
  cover registration responses whose stable user ID arrives only from
  `/set-profile`, the bounded
  post-verification `/users/me` consistency retry, accepted-session recovery
  without replaying the OTP, and the three-send OTP burst with authoritative
  server `Retry-After`. Six bundled chat backgrounds are account-scoped, with
  theme-adaptive defaults and a bounded local gallery import. Debug Simulator,
  Release universal
  Simulator, unsigned iPhoneOS Debug and Xcode Analyze all exit successfully.
- On iPhone 17 Pro Simulator 26.5, the dated XCUI smoke suite completed with its
  explicitly unsupported physical-swipe assertion skipped and zero failures.
  The added coverage exercises the detached search close control,
  both empty call-history states and the message Liquid Glass context menu.
  The final process is a normal production-composition launch without preview
  arguments; its screenshot is preserved at
  `artifacts/runtime/motion-live-auth-2026-07-23.png`. A separate isolated
  Debug-only visual fixture is preserved at
  `artifacts/runtime/motion-preview-2026-07-23.png`; the final UI evidence is
  under `artifacts/runtime/` as `liquid-chat-list-2026-07-23.png`,
  `liquid-settings-2026-07-23.png`, `message-style-2026-07-23.png`,
  `message-group-style-2026-07-23.png`,
  `message-context-liquid-2026-07-23.png` and
  `calls-separator-2026-07-23.png`.

These are local client/build results. Signed-device, staging, TestFlight,
accessibility, independent E2EE interoperability and physical call lifecycle
qualification remain open.

See the [handoff 0035 integration audit](Docs/backend/HANDOFF_0035_INTEGRATION.md),
[E2EE evidence](Docs/Security/E2EE_HANDOFF_EVIDENCE.md), and
[native build report](Docs/Quality/NATIVE_BUILD_REPORT.md) for the evidence
boundaries and historical build results.

## Non-negotiable engineering rules

- Swift 6 strict concurrency for every new target.
- Stable domain identifiers and idempotent network/event processing.
- Account-scoped persistence and secrets.
- Business networking, database, Keychain, crypto, and file I/O stay in
  services/stores; isolated platform presentation adapters may own player or
  renderer lifecycle without owning business state.
- System controls first; Liquid Glass belongs primarily to the control layer.
- VoiceOver, Dynamic Type, Reduce Motion, and Reduce Transparency are product
  requirements, not polish.
- Every user-facing slice must have tested signed rollout, metrics, and rollback
  controls before a production cohort is enabled.
- A compiled binary or simulator pass never substitutes for backend authority,
  a physical-device security/lifecycle matrix, or explicit rollout approval.

## Local simulator preview

From `nexus-chat-swift`, run `./scripts/run_local_simulator.zsh`. The script
selects an available iPhone 17 Pro, builds Debug with ad hoc signing and the
frozen package versions, boots the device, installs the app, and launches the
Russian light-mode UI preview. Xcode and an installed iOS Simulator runtime are
required. Open Simulator yourself to view the running app.

```sh
./scripts/run_local_simulator.zsh
./scripts/run_local_simulator.zsh --skip-build
./scripts/run_local_simulator.zsh --udid YOUR_SIMULATOR_UDID --skip-build
./scripts/run_local_simulator.zsh --screen chat
./scripts/run_local_simulator.zsh --screen long-chat --skip-build
```

The default screen is `chats`. Use `--screen` to open `chat`, `long-chat`,
`settings`, `feed`, `status`, `calls`, or `search` directly. `long-chat` opens the
conversation with the large-history fixture.

The [local iOS review](Docs/audit/LOCAL_IOS_REVIEW_2026-09-30.md) records the
verified UI fixes, remaining local work, and backend integration checks.

Builds reuse `.build/ci-derived-data` and `.build/ci-source-packages`;
`--skip-build` installs the existing Debug artifact and does not incorporate
later source changes. By default each launch combines the preview gates with
the existing signed-out test gates and a fresh run UUID, isolating the startup
database and credential vault from the ordinary account. It does not erase
simulator data.

To test durable sending, opt into a persistent local messaging session and reuse
its UUID across launches:

```sh
./scripts/run_local_simulator.zsh --screen chat --local-session 7F168C25-A7BA-4CCD-A304-0896D56F040B --network offline
./scripts/run_local_simulator.zsh --screen chats --local-session 7F168C25-A7BA-4CCD-A304-0896D56F040B --network online --skip-build
```

The local messaging lab uses the real repository/SQLite outbox and a simulated
transport. Text, replies, files and client IDs survive process restarts. Network
modes: `online`, `offline`, `slow` (900 ms), `reconnect` (offline for 6 seconds),
and `lost-response` (accept durably, then report timeout for the first send of
each new client message ID).
The latter validates recovery against a deduplicating simulated server; actual
server idempotency still requires integration testing. This mode is compiled
only for Debug and composed only under the full isolated simulator gate.

Default chat/story visual fixtures remain memory-only; Feed uses the isolated
run's local files. These labs do not cover every product service or real iOS
background transfers. Other resources or services
may still attempt network requests; preview stubs are not a universal network
deny. Use unit/integration tests and an approved backend environment for those
checks. SQL benchmarks can be reproduced with
`NEXUS_HISTORY_BENCHMARK=1 swift test --filter MessageHistoryBenchmarkTests`.

### Chat and settings reference pass (2026-10-04)

The local Telegram checkout was used to inspect layout and interaction behavior.
The Nexus implementation retains its wallpaper, Feed tab, settings icons and
email identity. No Telegram source or assets were imported in this pass.

- Chat rows use 60 pt avatars, a 76 pt minimum row, two-line previews, a separate
  draft label and reversible native swipe actions. Delivery indicators require
  a unique, current, authorized cached outgoing message matching the summary;
  unloaded, ambiguous and protected records never imply a delivery state.
- Conversation chrome uses compact intrinsic title/status labels and 40 pt
  composer visuals within 44 pt controls. Message runs use 16/8 pt corners,
  compact spacing and a ten-minute boundary that also separates threads/days.
- Plain text can share its last line with time/status when measured glyphs fit.
  RTL, uncertain text metrics and interactive retry controls retain a separate
  footer. The native editor distinguishes explicit emoji selection commands
  from UIKit caret observations, avoiding replay during composer resizing.
- Settings use flat grouped surfaces and the reference section hierarchy.
  Appearance previews render the chosen Nexus wallpaper and message palette;
  devices expose actual session details, and notifications expose only the four
  categories supported by the existing contract, with Russian/English labels.
- `TelegramChatListParityUITests`, `TelegramConversationParityUITests` and
  `TelegramSettingsParityUITests` exercise compact/large-text layouts, draft
  preservation, explicit forward review and real settings routes. The suite
  names describe reference-based regression checks, not certification of full
  Telegram feature or pixel parity.

### Local Feed and Stories

```sh
./scripts/run_local_simulator.zsh --screen feed --local-session 7F168C25-A7BA-4CCD-A304-0896D56F040B
./scripts/run_local_simulator.zsh --screen status --local-session 7F168C25-A7BA-4CCD-A304-0896D56F040B --skip-build
```

Reuse the same UUID on the same simulator to inspect saved content after a
process restart. A fresh UUID starts a separate lab; deleting the app or its
sandbox removes these files. `--network` controls the messaging transport only.

Feed supports local drafts, text/photos/questions, comments and accepted answers,
likes, saved collections, independent author/community subscriptions, own edits
and deletion, plus scoped curation/moderation and an audit trail. Stories support
local text/photo/video publishing, expiry/archive, reactions and deletion;
local story replies are unavailable. Illustrative seed authors are demo data.

Comments retain a separate draft per post, including text/emoji and up to four
photos or one bundled Nexus sticker. Closing the editor saves the draft; a
successful submission atomically clears it and uses the draft UUID to prevent
duplicate comments on retry. Existing text-only comments remain readable.
Attachments use the same bounded image import and account-owned storage as
Feed publications. Removing a draft attachment releases a file only after its
last draft/publication/comment reference is gone.

Publication timestamps use minute-level labels instead of live seconds. Chat
scroll edges fade the messages themselves, while voice/video playback keeps
precise media durations. Reply and link cards use compact accent rails inspired
by the supplied Telegram UI kit; link labels use the actual URL and do not claim
to have fetched website metadata. Tab and story transitions preserve reading
positions and respect Reduce Motion.

File/media persistence is account-bound and uses atomic manifests. Writable labs
require DEBUG, Simulator and the complete isolated preview/signed-out gates.
Production Feed uses `FeedUnavailableRepository`; no Feed server is simulated
as a production service. `FeedRepository` is the future backend adapter contract,
without invented endpoints. A real server must enforce identity, author ownership,
category/community role scopes, moderation and audience permissions; local demo
administrator rights and UI checks do not establish remote authorization.

## Project map

- [Canonical repository manifest](../PROJECT_MANIFEST.md)
- [Legacy client freeze policy](Docs/LEGACY_FREEZE_POLICY.md)
- [Local Swift/Rust verifier](scripts/verify_native_release.sh)
- [Discovery packet](Docs/Discovery/DISCOVERY_PACKET.md)
- [Acceptance matrix](Docs/Discovery/ACCEPTANCE_MATRIX.md)
- [Prompt requirements traceability](Docs/Discovery/PROMPT_REQUIREMENTS_TRACEABILITY.md)
- [Architecture decisions](Docs/Architecture/ADR-0001-native-strangler.md)
- [Auth vertical-slice contract](Docs/Architecture/AUTH_VERTICAL_SLICE.md)
- [Master rewrite plan](Docs/Migration/MASTER_REWRITE_PLAN.md)
- [Phase gates](Docs/Migration/PHASE_GATES.md)
- [Feature flags](Docs/Migration/FEATURE_FLAG_CATALOG.md)
- [Rollback matrix](Docs/Migration/ROLLBACK_MATRIX.md)
- [Backend handoff 0035 integration audit](Docs/backend/HANDOFF_0035_INTEGRATION.md)
- [E2EE handoff evidence status](Docs/Security/E2EE_HANDOFF_EVIDENCE.md)
- [Legacy E2EE handoff contract](Docs/Security/E2EEHandoff/HANDOFF_RU.md)
- [Native build report](Docs/Quality/NATIVE_BUILD_REPORT.md)
- [Server handoff request (RU)](Docs/Quality/SERVER_HANDOFF_REQUEST_RU.md)
- [Legacy build report](Docs/Quality/LEGACY_BUILD_REPORT.md)

## Production blockers

- The ignored local APNs `.p8` copy was removed on 2026-07-26 and tracked-secret
  scanning is now release-blocking. The environment owner must still
  revoke/rotate the exposed key and complete handoff, backup, artifact and
  history scans through the approved incident process.
- Obtain the runnable pinned server source/image, complete migration chain
  through `0050`, referenced static sticker/GIF assets and reproducible backend
  tests. Handoff 0035 contains contracts and migrations `0046...0050`, not a
  deployable service.
- Correct the handoff-0035 OpenAPI empty success schemas, missing operation-level
  errors/response headers, `/gifs/sync` `304`, and native call request bodies;
  supply sanitized fixtures for every destructive/idempotent path.
- Qualify the connected account-deletion contract on a signed device, including
  expiry, resend cooldown, attempt exhaustion, rate limiting, race recovery and
  server evidence for session/device revocation, anonymization and retention.
- Keep E2EE flags off until the Rust/core provenance and independent security
  review are accepted and the signed Android↔real-iPhone matrix passes.
- Complete the signed physical-device Android↔iPhone audio/video/background/
  network-change call matrix and add the still-unverified group-call surface.
- Confirm that the bundled Firebase client identity is the authoritative
  production project, restrict its client API key, and verify an FCM token
  end to end on a signed device against the matching backend Admin SDK/APNs
  environment. No Firebase Admin, APNs private key or other server credential
  belongs in this repository.
- Supply versioned schemas/fixtures for every durable main-WebSocket event and
  every outbound operation payload, plus an authoritative atomic REST-rebuild
  cursor baseline for replay reset. Cursor/ACK transport is implemented, but
  undocumented payload projection remains disabled.
- Supply typed contact/location/poll/checklist send DTOs and mutation/error/
  idempotency fixtures before native structured composition is enabled.
- Supply signed-media renewal, version/ETag, Range and partial-file semantics
  before background or resumable transfer is enabled.
- Define the authoritative message-cache invalidation/tombstone result after
  `DELETE /chats/{id}/history/me` and `/history/all`; the mutation exists, but a
  previously cached timeline cannot yet be declared erased by contract.
- Extend the call runtime/REST protocol with immutable per-call account
  ownership and qualify account-switch races on signed devices; do not scope
  unauthenticated `native-delivered`/`native-reject` routes by bearer account.
- Have backend/legal validate `PrivacyInfo.xcprivacy`, retention and processing
  purposes against the App Store privacy label and all shipped dependencies.
- Implement and verify signed remote feature flags and kill switches.
- Qualify install-over migration from every supported legacy client version,
  then retire compatibility readers only after the approved rollback window.
- Complete current Release, physical-device, TestFlight, CI, install-over,
  performance, localization, and full accessibility/parity gates before any
  production cohort is enabled.
