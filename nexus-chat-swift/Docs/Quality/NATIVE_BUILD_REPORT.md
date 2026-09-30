# Native Build and Verification Report

Status: `INTEGRATED NATIVE SWIFT MILESTONE — BUILDS AND TESTS PASS — PHYSICAL INTEROP AND FULL PARITY NOT CLAIMED`  
Historical evidence snapshot: 2026-08-11
Project: `Nexus.xcodeproj`, scheme `Nexus`

## Dated native release gate — 2026-08-11

The complete native release verifier passed against that dated integration
tree:

```sh
bash scripts/verify_native_release.sh --scope all --allow-untracked-inputs
```

The table also records separately executed focused and XCUI evidence; those
rows are labelled and are not implied to be steps inside the verifier script.

| Gate | Result |
| --- | --- |
| Canonical native boundary and tracked-secret scan | PASS |
| E2EE fail-closed boundary and pinned native artifact hashes | PASS |
| Swift package suite | PASS — 1,004 tests / 102 suites / 0 failures (10.269 s test run) |
| Release, generic iOS Simulator | PASS — universal arm64/x86_64 Nexus executable |
| Legacy migration/retirement boundary | PASS — canonical legacy mutation gate; Flutter source remains frozen for Gate G7 rather than being deleted |
| Release artifact Flutter exclusion | PASS — no Flutter framework, app framework, assets, or runtime link |
| Remote rollout Phase A isolation | PASS — 42/42 focused tests; mutation gate 2 positive / 41 negative; no rollout module, schema, authority/storage or fixture markers in the Release app |
| Privacy required-reason and bundled-manifest validation | PASS — 16 bundled `PrivacyInfo.xcprivacy` files linted, including app, Firebase Messaging and WebRTC |
| RU/EN localization artifact | PASS — compiled catalogs contain exactly 80 English and 80 Russian entries |
| Focused Auth/localization regressions (separate targeted runs) | PASS — Auth 58/58; Localization 12/12; locale-session integration 2/2 |
| Release debug UI-marker exclusion | PASS — no UI-test/preview language hook markers in the Release executable/app |
| Targeted native XCUI evidence (separate retained runs) | PASS — six post-bootstrap-fix product smokes; separate signed-out Auth RU and EN checks each passed 1/1 with 0 failed/skipped |
| Rust formatting and Clippy | PASS |
| Rust locked test suite | PASS — 10/10 |
| Rust dependency advisory scan | PASS — 83 locked dependencies checked after loading 1,207 advisories; no vulnerability failure |

This run includes account-scoped call admission/transport, durable logout and
session-revocation cleanup, push, realtime, durable attachment, timeline
performance, SQLite privacy, E2EE release-gate, Bot/Mini App, Stories,
off-screen video lifecycle, accessibility and Reduce Motion regressions. Wave
8 additionally covers protected SQLite v10 tab/chat/message-anchor restoration,
fresh-geometry receipt gating, exact guest/account locale generations, the
80-key RU/EN Auth catalog, shared account-ID admission and targeted repair of
structurally readable invalid pre-policy native Keychain rows. The final P1
regressions enforce shared 160-byte navigation persistence admission and an
ordered, cancellation-aware, at-most-two-attempt startup `repair → migration`
sequence. The Figma handoff exporter security suite separately passes 7/7.

The release-inactive `NexusRollout` target additionally compiles in Release for
macOS, arm64 iOS Simulator and the arm64 iPhoneOS SDK. The latter two are
compile evidence only, not signed-device runtime evidence. Production authority,
network fetch, key material and app wiring remain absent; `CB-003` stays open.

The SQLite bootstrap fix was exercised by six targeted XCUI smokes: clean and
install-over chat list, conversation, stories, calls and appearance/settings.
Signed-out Auth localization was retained as two separate targeted bundles:

- English `NexusChatListSmokeUITests/testSignedOutEnglishAuthSurfaceValidatesLocallyWithoutAdvancing()`:
  1 passed, 0 failed, 0 skipped at
  `/private/tmp/nexus-wave8a-auth-en-lproj.xcresult`;
- Russian `NexusChatListSmokeUITests/testSignedOutAuthSurfaceValidatesLocallyWithoutAdvancing()`:
  1 passed, 0 failed, 0 skipped at
  `/private/tmp/nexus-wave8a-auth-ru-post-policy.xcresult`.

Both methods validate the local signed-out surface without advancing the flow
or issuing an auth request. The English bundle predates the final P1 source
freeze; a later post-freeze English attempt did not complete and produced no
result bundle, so it is not counted. These are targeted runs, not a claim that
every historical XCUI method was rerun as one current-tree matrix.

The legacy boundary gate preserves the frozen Flutter source/hash evidence
while proving that it is not a Release input. Native Keychain regressions cover
bounded allowlisted import, exact persistent-reference handling for nil-service
rows, targeted/idempotent repair of structurally readable invalid pre-policy
owners, valid-account isolation and fail-closed malformed containers. This is
client/mutation evidence, not the still-open signed-device install-over and
rollback matrix, and it does not authorize Gate G7 source deletion.

The localization artifact gate inspects the built Release resources rather
than trusting only source presence: both `ru.lproj` and `en.lproj`
`Localizable.strings` outputs must exist, be non-empty, contain exactly 80
entries and pass `plutil -lint`.
The Release artifact scan also rejects the Debug-only UI-test/preview language
hook markers. Product-wide localization remains incomplete outside the current
80-key Auth catalog.

`--allow-untracked-inputs` was required only because the reviewed changes are
still an intentionally uncommitted working tree. It is acceptable for local
integration evidence, but it is not an acceptable release or CI mode. A release
candidate must commit or otherwise provenance-pin every canonical input and run
the verifier again without that flag.

This gate proves the source/build/test boundary and Simulator artifact shape. It
does not prove signed physical-device operation, provider-side APNs/Figma
credential rotation, authenticated staging acceptance, WebRTC upstream
provenance/reproducibility, Android-to-iPhone interoperability, or production
E2EE readiness. Those remain explicit external release gates.

## Latest handoff 0035 verification — 2026-07-23

> This section is retained as dated build evidence. Current suite membership and
> totals are reported by `Native Swift CI`, not by a mutable number in this file.

The complete post-integration sequential package run completed with zero
failures. This includes deterministic
regressions for realtime/call lifecycle generations, replay and mandatory
update gates, durable special-media CAS/context isolation, strict share/export
capability refresh, account purge tombstones, logout completion and serialized
push registration teardown. It also covers shared Reduce Motion policy,
bounded chat-list collection animation, real community notification mutation,
the handoff `q.minLength = 2` message-search boundary, registration without an
early `user_id`, the bounded post-verification identity retry, and the
three-send OTP burst with authoritative server `Retry-After`. It also covers
the accepted-session recovery route, account-isolated chat-background choices,
theme-adaptive defaults, validated local-image storage and cleanup.

The final Xcode matrix is clean:

| Gate | Result |
| --- | --- |
| Debug, iPhone 17 Pro Simulator 26.5 | PASS — exit 0 |
| Release, generic iOS Simulator | PASS — exit 0; universal `arm64`/`x86_64` executable |
| Debug, generic iPhoneOS | PASS — unsigned compile/link, exit 0 |
| Xcode Analyze, Debug Simulator | PASS — exit 0 |
| Rust E2EE host suite | PASS — 10/10 |
| E2EE XCFramework release manifest | PASS — 7/7 hashes |
| XCUI native interaction smoke | PASS — 7 passed, 1 documented skip, 0 failed |

The Debug app was installed and finally relaunched on the named Simulator
without preview arguments. The production composition remained active at the
end of verification; the rendered result is preserved at
`artifacts/runtime/motion-live-auth-2026-07-23.png` (SHA-256
`126fae57077cf75cb064fa224d6a0ee58605425959ea3c2fdd6c35ce76edc1a2`).
An isolated Debug-only visual run is preserved separately at
`artifacts/runtime/motion-preview-2026-07-23.png` (SHA-256
`14a6ddd768d4e83e97e3a901e6a073ea7ab2d2273fe6160de61d61c05b63f0b3`).
The updated native UI is preserved at
`artifacts/runtime/liquid-chat-list-2026-07-23.png`,
`artifacts/runtime/liquid-settings-2026-07-23.png`,
`artifacts/runtime/message-style-2026-07-23.png`,
`artifacts/runtime/message-group-style-2026-07-23.png`,
`artifacts/runtime/message-context-liquid-2026-07-23.png` and
`artifacts/runtime/calls-separator-2026-07-23.png`.
The Release executable is universal `arm64`/`x86_64`, reports `1.0.249 (256)`,
and contains none of the audited preview IDs, identities or launch arguments.

Read-only live probes reached REST health/readiness/capabilities with `200`,
protected REST authentication with `401`, and both configured WebSocket
upgrade routes with `101`. These runs prove build/install/startup, production
composition selection and public transport reachability. They do not claim
authenticated end-to-end acceptance: the handoff archive still supplies
neither a runnable backend nor a staging/test account. The dated historical
baselines below remain unchanged.

## Regression addendum — 2026-07-19

At that snapshot, after the Figma chat-list/conversation/profile slices and
group-author data projection were integrated, the complete package suite passed **393/393**
tests: **49 XCTest + 344 Swift Testing**, with zero failures. The package build
also passes. This latest run covers the chat-scoped bulk member directory,
coalescing/cache invalidation, current-directory-over-snapshot resolution,
fail-soft member lookup, bounded sender alias decoding and SQLite payload
round-trip, stable chat-list routing/archive/swipe capability invariants and
structured Figma metrics. The integrated Debug iPhone 17 Pro Simulator build
passes. A real `NexusUITests` bundle also ran successfully: one chat-list smoke
test passed, one physical native-swipe disclosure assertion was honestly
skipped, and none failed. The historical 260-test baseline below is retained as
dated build evidence rather than rewritten retroactively.

## Executive result

The current native Swift application graph compiles for Debug and Release on
the iOS Simulator and for an unsigned arm64 iPhoneOS Debug target. The complete
sequential Swift test run passes: **30 XCTest tests plus 230 Swift Testing
tests, 260 total, with 0 failures**.

The final Release application artifact was installed over the existing iOS
Simulator installation and launched without preview arguments. The final launch
returned PID `9901`. Its preserved legacy credential was no longer valid, so
the app rejected migration safely and rendered the real authentication surface.
It did not use preview or mock authenticated state. This final smoke therefore
does not claim an authenticated chat-list refresh.

The integrated graph now includes native Auth, Chat List, Messaging, Profile,
Communities, Stories, Settings, Calls, E2EE boundaries, persistence,
networking, security, and the shared design system. Messaging includes the
native photo, video, document, and voice-attachment paths, message actions,
structured receive-only rendering, media URL refresh and Quick Look. The graph
also contains global/user search, destructive chat management, community admin,
notification settings, account ownership gates and an app-owned privacy
manifest. Calls include concrete incoming and outgoing PushKit/CallKit,
signaling, WebRTC, TURN/ICE, terminal-event, native video-rendering, controls,
and history paths rather than a readiness-only surface.

This evidence establishes compilation, automated state/contract verification,
and a production-route Simulator startup. It does **not** establish signed
device operation, Android-to-iPhone WebRTC interoperability, enabled E2EE,
signed-device account-deletion cleanup, TestFlight readiness, or complete Flutter
feature parity.

## Verified environment and results

| Gate | Result |
| --- | --- |
| Swift package tests | PASS — 30 XCTest + 230 Swift Testing = 260, 0 failures |
| Debug iOS Simulator build | PASS — `xcodebuild` exit 0 |
| Release iOS Simulator build | PASS — `xcodebuild` exit 0 |
| Debug arm64 iPhoneOS build | PASS — unsigned compile/link, `xcodebuild` exit 0 |
| Production-route Simulator launch | PASS — Release 1.0.249 (256), PID 9901; real auth rendered with Happ enabled |
| Signed physical-device build/install | NOT VERIFIED |
| TestFlight/archive qualification | NOT VERIFIED |
| Android ↔ physical iPhone call matrix | NOT VERIFIED |

The unsigned iPhoneOS result proves the current sources and binary dependencies
compile and link for the device architecture. It is not evidence of signing,
entitlements, APNs delivery, microphone/camera behavior, CallKit lifecycle, or
WebRTC behavior on physical hardware.

## Automated verification

### Swift package tests

Command:

```sh
swift test --no-parallel
```

Result: **PASS — 260 tests, 0 failures**.

The run consists of:

| Runner | Passing |
| --- | ---: |
| XCTest | 30 |
| Swift Testing | 230 |
| **Total** | **260** |

The integrated suites cover the currently declared native modules, including
authentication state, networking contracts, account-scoped persistence and
cleanup, chat-list mutations, messaging admission/retry and attachments,
global/user search, destructive chat actions, messaging actions and ordinary
media refresh, profile/notification behavior, contacts/groups/channels and
community administration, stories, call signaling and lifecycle races,
security guards, and domain invariants.

Automated tests use controlled dependencies where required. They do not replace
sanitized backend fixtures, signed-device push delivery, real media hardware,
or cross-platform call and E2EE matrices.

### Xcode build gates

The following three integrated build variants completed with exit code 0:

1. Debug, generic iOS Simulator destination;
2. Release, generic iOS Simulator destination;
3. Debug, generic iOS device destination, arm64, with code signing disabled.

Representative command shape:

```sh
./scripts/build_run_signed_simulator.zsh <simulator-udid>
```

Runtime Simulator builds must keep code signing enabled. Installing an artifact
built with `CODE_SIGNING_ALLOWED=NO` removes the simulated
`application-identifier` and Keychain access group; the backend can then accept
and consume an OTP while local credential persistence fails with OSStatus
`-34018`. The script validates the generated entitlements before installation.
Unsigned iPhoneOS builds remain compile-only gates and must never be installed
as runtime evidence.

### Production-route Simulator smoke

The final Release app from the isolated Release DerivedData directory was
installed into the iPhone 17 Pro Simulator and launched through the normal
application composition. The final `simctl launch` returned PID `9901`. The
previous Flutter credential could no longer be imported, so the security gate
discarded it and displayed the real sign-in surface. The production API host
was independently healthy over HTTPS through the still-enabled Happ tunnel. A
read-only `/users/me` request with the final client headers returned the expected
`401 Not authenticated`; build `1` was separately proven to receive `426` with
server minimum `71`, so the native version now continues the legacy version line
as `1.0.249 (256)`. Repeated user-triggered code requests reached the backend and
received its `429` rate limit, which the final UI now presents as a bounded local
resend cooldown. No authenticated chat endpoint was exercised.

This smoke proves that the production dependency graph can start without
falling into the explicit preview composition and that stale session migration
fails closed. It does not prove authenticated REST/WebSocket behavior, push
lifecycle, media paths, background modes, or feature parity against live data.

## Integrated native scope

### Product shell, profile, and communities

The native shell follows the product's main information architecture rather
than exposing internal readiness panels: Calls, Chats, Contacts, Groups and
Channels, and Profile. Profile includes live account data, username and bio,
avatar management, devices, privacy, blocked/report flows, appearance,
language, and data/cache controls. Notification settings use the exact
authenticated `GET`/`PUT /users/me/notification-settings` contract for
messages, calls, channels and mentions. Their local
fallback is account-scoped and load-only; a failed PUT restores the previous UI
value and does not report success.

Contacts, groups, and channels use route adapters derived from the audited
legacy client. The integrated surface includes contact block/unblock/report,
community edit and leave/delete, invite list/create/revoke, join-request
approve/reject, member add/remove/role changes, and server-derived permission
guards. This is contract and state-machine evidence, not a claim that every
role/error branch has run against production fixtures.

Display-name mutation uses the authoritative `UserUpdate` schema and remains
server-backed; the client does not substitute a local-only production value.

### Discovery and chat management

Debounced, bounded global discovery calls the audited `GET /search` contract
for message/group/channel results and `GET /users/search` for people. Search
rows remain discovery data: the app resolves their exact server IDs through an
authenticated account-scoped chat read before opening Messaging.

Hide/show, clear-for-me/all and delete/leave-for-me/all use the audited legacy
PATCH/DELETE routes, server-derived role guards, explicit confirmation,
optimistic suppression and rollback. Hidden chats are fetched from the server
with `include_hidden=true`, but their titles are not rendered until device-owner
authentication succeeds. Hide/delete success evicts the exact cached chat row,
with account-snapshot purge as a privacy fallback.

The server contract still does not define how a successful `history/me` or
`history/all` mutation invalidates already-cached message rows, tombstones or
realtime cursors. The native mutation exists, but local timeline-erasure
finality is therefore not claimed. Chat folders are also absent because no
folder routes/DTOs exist in the audited legacy client.

### Messaging and stories

Messaging includes cached timelines, drafts, optimistic text sends, durable
admission/retry state, duplicate reconciliation, server message limits,
secret-chat plaintext guards, and channel role checks. Native attachment paths
cover photos, videos, documents, and recorded voice messages, including upload
and message creation contracts and incoming media decoding. Persisted messages
support pin/unpin, forward target discovery and forwarding, copy and native
share in addition to reply/edit/delete/reactions/read-state behavior.

Strict bounded contact, location/live-location, poll and checklist documents
are decoded and rendered receive-only. Typed creation remains unavailable until
the exact server DTO, access rules, idempotency and error fixtures are supplied;
the text/media send path does not guess a structured payload.

Ordinary, non-protected media can refresh signed URLs through
`POST /files/media-url/refresh`. Documents are downloaded on explicit user
action into an account-owned protected temporary area, bounded by size, and
opened through native Quick Look/share. A live resource-service session keeps
at most eight prepared documents and 256 MiB in aggregate, with deterministic
oldest-first eviction; each document remains capped at 128 MiB. Transfers are
foreground-only; no background `URLSession`, Range resume or durable partial-
file outbox is claimed. Protected/view-once media deliberately bypass this
ordinary-media path.

Stories are now a native module in the integrated graph rather than a static
visual placeholder. Build and unit evidence does not by itself prove every
advanced Flutter interaction, media codec, background transfer, or backend
edge case.

### Calls

The native call graph now contains concrete incoming and outgoing composition:

- PushKit ingestion and session gating;
- CallKit reporting, answer/fail/end ordering, and UUID-to-call mapping;
- one session signaling WebSocket with reconnect handling;
- WebRTC peer-connection creation, remote offer, local answer, and ICE flow;
- required REST answer path and terminal-event cleanup;
- duplicate, late-answer, timeout, and teardown race guards;
- call history loading and deletion;
- outgoing TURN → local offer → `/calls/start` → signaling → buffered ICE;
- local and remote `RTCVideoTrack` rendering, camera/mute/speaker controls;
- an active-call timer sourced exclusively from RTC `connected`.

Local and remote ICE candidate memory and pre-description buffers are both
bounded to a 256-candidate FIFO window per call. This prevents an unbounded
signaling stream from growing call state while still allowing a candidate that
has fallen out of the current deduplication window to be processed again.

Sensitive call values such as access tokens, delivery secrets, SDP, ICE, and
complete push payloads are not intended for logs. A Simulator build and unit
suite cannot validate VoIP push delivery or audio/video transport. The required
signed Android ↔ physical-iPhone audio/video, lock-screen, timeout, reject,
network-switch, and reconnect matrix has not yet been executed.

Outgoing peer resolution and VoIP-token registration now carry an immutable
account owner. The runtime checks it both when requesting CallKit and again in
the delayed `CXStartCallAction` callback before reserving/starting WebRTC; a
different current credential or authenticated-session owner fails the pending
call locally. The long-lived
`CallCoordinator` REST dependency still has no immutable per-call account field;
wrapping it globally would also incorrectly scope the intentionally
unauthenticated `native-delivered`/`native-reject` delivery-secret routes. Until
that protocol boundary is extended with per-call ownership, the signed
account-switch-during-call race matrix remains a release blocker; those native
delivery-secret paths were deliberately left unchanged.

### E2EE

The native project contains the E2EE integration boundaries and imported core
artifact, but the recorded server capability remains disabled. The client must
therefore continue to fail closed and must not present secret-chat readiness.

No claim is made here for signed Android ↔ iPhone cryptographic
interoperability, multi-device fanout, identity changes, tamper resistance, or
device-level crypto-erasure verification.

### Secure account deletion

The native deletion state machine and cleanup journal exist, including startup
recovery and fail-closed cleanup behavior. The authoritative handoff contract
is now integrated: `POST /users/me/account/deletion/request` obtains the
bounded email challenge and
`POST /users/me/account/deletion/confirm` submits the exact `DELETE` phrase,
`challenge_id` and six ASCII digits. Response/status/error handling is covered
by deterministic contract tests and the production composition supplies the
live adapter.

Once an authoritative deletion receipt exists, local cleanup includes E2EE
crypto-erasure, account database rows, credentials and exact account-owned
native appearance/language/notification preferences. Emergency cleanup removes
only allowlisted account-scoped preference prefixes and preserves the device-
wide push install identity.

The irreversible production action is therefore connected rather than hidden.
It still fails closed unless the server confirms deletion. End-to-end deletion
of a disposable account, email delivery, ambiguous-timeout reconciliation,
server-side anonymization/session revocation and final crypto-erasure remain
open for staging and a signed physical device; a Simulator test must not
destroy a real account merely to manufacture acceptance evidence.

### Account ownership and privacy declarations

Production feature composition wraps authenticated repositories in
`AccountScopedHTTPClient`; each request receives the immutable account expected
by the store and fails closed if a credential switch races transport. Chat,
message, media, profile, notification, community and authenticated call REST
state is partitioned by account. Logout/session-revocation installs a durable
intent plus process-wide write quarantine, joins account producers, tears down
push/realtime/calls, purges exact-account state and releases the gate only after
credential transition and journal finalization. Delivery-secret call routes
remain deliberately unauthenticated and do not inherit bearer ownership.

The app target includes `PrivacyInfo.xcprivacy` with observed required-reason
API entries, including `35F9.1` for local `systemUptime`-based animation timers,
tracking disabled and conservative linked app-functionality data categories.
The release gate requires the app-owned, Firebase Messaging and WebRTC
manifests and lint-validates every bundled manifest. Inclusion, declared API
reasons and plist validity are engineering evidence only. Retention purposes,
actual backend/SDK collection and the App Store privacy label still require
backend/legal review against the shipped binary and operations.

## Remaining blockers and mandatory evidence

1. **APNs credential incident:** the ignored local `.p8` copy was removed on
   2026-07-26 and native release verification now blocks tracked private-key
   material. The exposed key still must be revoked/rotated by the environment
   owner, with backup/artifact/history scans retained as evidence. A successful
   build does not neutralize an exposed credential.
2. **Account deletion qualification:** run the integrated challenge/confirm
   contract against a disposable staging account on a signed device and retain
   evidence for email delivery, retry/expiry/attempt limits, ambiguous timeout
   reconciliation, server revocation/anonymization and local crypto-erasure.
3. **E2EE server capability:** the server currently reports E2EE disabled.
   Activation requires an authoritative capability change plus independent
   review and signed cross-platform interoperability evidence.
4. **Physical call matrix:** run the supplied Android ↔ iPhone audio/video,
   reject, cancel/timeout, locked/background, duplicate-push, expiry, and
   Wi-Fi/mobile recovery scenarios on signed physical devices. Verify backend
   records contain `status=active`, `accepted_at`, the iOS answer owner, and
   answer SDP after acceptance.
5. **Signing and distribution:** complete signed device install, entitlements,
   PushKit/APNs, archive, TestFlight, install-over, and rollback tests.
6. **Firebase production identity:** the exact Firebase Apple SDK 12.14.0
   Messaging products and native client plist are now linked. The environment
   owner must confirm that this is the authoritative production project,
   restrict the client key, prove backend Admin SDK/APNs identity matches, and
   retain a signed-device end-to-end FCM token/delivery trace.
7. **Realtime backend qualification:** the client now persists the
   main-WebSocket cursor, causal revision, event receipts and exact chat REST
   scopes, uses cursor+revision CAS, bounds payload-free unknown-event
   quarantine, completes replay reset atomically and ACKs only after durable
   commit. Local regressions cover chat A/B isolation and same-cursor ABA.
   Supply the complete versioned event/retention/session-revocation catalog and
   signed offline/duplicate/out-of-order/reconnect evidence. Event bodies remain
   bounded REST invalidation hints rather than direct UI state.
8. **Structured sends and folders:** supply exact typed contact/location/poll/
   checklist send DTOs, mutation/error/idempotency fixtures, and an authoritative
   folder API. Receive-only cards are not evidence of typed-send support, and
   the app does not create local-only folders.
9. **Media transfer durability:** supply signed-URL renewal, ETag/version,
   Range/partial-file and background-resume semantics. Current document
   downloads are bounded, foreground-only and user initiated.
10. **Clear-history finality:** define the local cache, tombstone and cursor
    invalidation result after `history/me` and `history/all`. A 2xx mutation
    alone does not prove that an older cached message timeline is erased.
11. **Call transport/account qualification:** the client now binds every
    authenticated call REST route to an immutable expected account, keeps
    delivery-secret routes unauthenticated, denies every WebSocket HTTP
    redirect before bearer-subprotocol replay and gates all outgoing call
    entrypoints during termination/privacy/update transitions. Supply backend
    authorization/audit evidence plus the signed multi-account/device race
    matrix; local tests and a Simulator build are not end-to-end proof.
12. **Backend qualification:** run authenticated REST and WebSocket integration
   against approved sanitized fixtures for profile, communities, stories,
   messaging/media, call history, and lifecycle error cases.
13. **Privacy/legal and release quality:** validate the app and dependency
   privacy manifests, retention/processing purposes and App Store privacy label;
   complete accessibility, localization, binary provenance/SBOM, performance,
   energy, observability, and failure-mode matrices.
14. **Parity accounting:** advanced full Flutter parity is not claimed. Remaining
   product interactions must be tracked feature by feature against an approved,
   secret-free Flutter baseline instead of inferred from visual similarity.

## Interpretation

The defensible conclusion for the 2026-07-15 snapshot is:

- the expanded native Swift graph passes all 235 declared tests;
- Debug and Release Simulator builds pass;
- the unsigned arm64 iPhoneOS Debug build passes;
- the real Release production route launches in the Simulator, rejects the
  obsolete migrated credential safely, and renders real authentication;
- global/user search, chat management, message actions, receive-only structured
  cards, ordinary-media refresh/Quick Look, community administration,
  notification settings, Profile, Stories, call history, and the concrete
  incoming/outgoing CallKit/PushKit/WebRTC runtime are integrated.

The evidence is materially beyond a static UI prototype, but it is not a
production-release certificate. Account deletion is contract-connected but
still needs disposable-account signed-device qualification; E2EE remains
disabled by server capability, the APNs key incident remains actionable, and
signed physical-device and Android ↔ iPhone qualification are still required
before release or a claim of complete parity.

## 2026-07-18 incremental Figma conversation verification

The structured conversation and chat-list slices were rebuilt with extracted
toolbar, write-bar, message, background, row, folder and story metrics. That
dated Debug Simulator build passed, and its recorded complete package suite
passed `393/393` tests (`49` XCTest plus `344` Swift Testing). Normalized
reference/actual/diff/overlay sets now exist under
`artifacts/visual/conversation-personal/6802-19987/light` and
`artifacts/visual/conversation-group/6965-20347/light`.

The measured status is deliberately `VISUAL_REVIEW_REQUIRED`, not `PASS`: the
both references and app fixtures differ, and the offline handoff omits geometry
and binary export for the `Toys` vector component `1917:9813`. See
`docs/Quality/FIGMA_PARITY_WORKLOG.md` for exact metrics and remaining evidence.

The same verification cycle now includes the server-backed group profile frame
`6965:20376`: its Debug-only deterministic data adapter is read-only and every
mutation fails explicitly, while Release continues to use
`LiveNexusCommunitiesAPI`. The measured profile result is
`VISUAL_REVIEW_REQUIRED` with zero masked regions.
