# Migration Dependencies and Compatibility Gates

Status: `DISCOVERY DRAFT`  
Snapshot: 2026-07-15  
Source app: `../../../nexus-chat-flutter`

## Migration principle

The native app must ship as an update that can read the installed Flutter
application's identity and state. This is a strangler migration with feature
flags, dual-run comparison, an idempotent migration journal, and a tested
rollback window. Deleting Flutter code or legacy state is the final step, not
the first.

The current Flutter worktree has 89 modified/staged entries and 102 untracked
entries, including native Swift files and generated configuration required by
the Xcode project. Create an immutable, secret-free source snapshot before
defining parity. A clean checkout of the current commit is not the current app.

## Dependency order

```text
security incident closure + immutable legacy snapshot
  -> authoritative backend/Firebase/environment contracts
  -> native app identity/signing continuity
  -> migration library + golden legacy fixtures
  -> account/auth vertical slice
  -> database/outbox/realtime reconciliation
  -> chat/message/media vertical slices
  -> push/calls/background restoration
  -> advanced protected features
  -> dual-run parity + staged rollout + rollback rehearsal
```

No downstream stage may compensate for an unresolved upstream identity,
credential, or server-contract dependency.

## Application identity and signing continuity

| Dependency | Legacy value/behavior | Native requirement | Gate |
|---|---|---|---|
| Bundle ID | `com.nexuscorp.chat` | Preserve for upgrade, Keychain, APNs, links | Archived entitlement diff |
| Signing team/application prefix | Existing production team/profile | Preserve application identifier and Keychain access | Install-over-TestFlight/device test |
| Keychain group | `$(AppIdentifierPrefix)com.nexuscorp.chat` | Preserve through migration and rollback | `codesign` entitlement inspection |
| APNs environment | Development in debug, production in release | Match profile/configuration | Real-device push in both environments |
| URL schemes | `nexus`, `nexuschat` | Typed compatibility router | Cold/warm URL corpus |
| Associated domains | `app.nexus-corp.ru`, `nexus-corp.ru`, `www.nexus-corp.ru` | Preserve and verify AASA ownership | Device universal-link test |
| Background modes | audio, fetch, remote notification, VoIP | Keep only justified modes; preserve required behavior | Background execution review |
| Orientations/device family | iPhone/iPad, current portrait/landscape support | Product-approved parity | UI/device matrix |

Deep-link compatibility is incomplete in the legacy native bridge. Generated
links include invite/join, profile/user, web-login, and architecture docs mention
chat/message routes, while the AppDelegate accepts only a subset. Define one
allowlisted route schema and test custom/universal links in cold, warm, logged
out, wrong-account, expired, malformed, and replayed states.

## Minimum iOS and UI compatibility

The Flutter target supports iOS 13, while native iOS 26 Liquid Glass APIs are
not available there. Product must choose one of these explicit strategies:

1. keep an approved lower minimum and provide geometry-compatible material
   fallbacks while using native Liquid Glass conditionally; or
2. raise the minimum using installed-base data and publish an eligibility and
   support plan.

This decision blocks target configuration, navigation architecture, API
availability wrappers, testing matrix, and rollout eligibility. It must not be
silently made by the rewrite.

## Keychain migration

The installed `flutter_secure_storage` iOS plugin stores generic-password items
with `kSecAttrAccount = legacy key`. No explicit service/access-group arguments
are passed by Dart. Relevant logical keys are:

- `access_token`
- `refresh_token`
- `accounts_v1`
- `active_account_id_v1`
- `pending_auth_challenge_v1`

`accounts_v1` can contain up to three account snapshots and their access and
refresh tokens. App-lock keys are account-suffixed:

- `app_lock_enabled_<userId>`
- `app_lock_pin_<userId>`
- `app_lock_pin_length_<userId>`
- `app_lock_server_migrated_<userId>`

Required native migration algorithm:

1. Run once under an actor before authenticated services start.
2. Query the legacy generic-password item by account name without assuming a
   service name. Preserve the existing access group/signing identity.
3. Decode and validate bounds, account IDs, token presence/shape, duplicate
   accounts, and active-account membership without logging values.
4. Write to a named, versioned native Keychain service with an explicit Data
   Protection/accessibility policy.
5. Read back and compare a non-secret digest/metadata, then record a migration
   journal entry.
6. Keep legacy items during the approved rollback window. Delete only after a
   later release proves migration and downgrade policy.
7. Make every step idempotent and crash-safe; conflicting copies fail closed and
   request recovery instead of guessing.

Do not perpetuate a plaintext app-lock PIN. Product/security must define the
server/local verifier migration, biometric behavior, retry limits, and recovery.

## UserDefaults and local-cache migration

Flutter `shared_preferences` values on iOS normally live in standard
UserDefaults under Flutter-prefixed keys. Inventory the installed app's real
domain and enumerate keys in a sanitized test device before implementation.

Known compatibility-critical logical keys/namespaces include:

- `push_install_id_v1`: preserve so backend device identity does not churn;
- `push_pending_token_v1`: migrate only as an opaque token and require server
  2xx before clearing;
- `ws_pending_queue_<accountId>`: may contain private message text; import once
  into encrypted, account-scoped outbox storage, validate every command, then
  remove after commit;
- theme, locale, notification, draft, cache, story, browser, scheduling,
  download, playback, and feature namespaces discovered during the full key
  inventory.

Never bulk-copy unknown UserDefaults values. Use an allowlisted, versioned
mapping with size limits. Non-authoritative caches may be discarded and
refetched; drafts/outbox/auth/device identity require explicit product policy.
Account logout/switch must not expose another account's imported state.

There is no single legacy relational database to migrate. The native target
should use a versioned, account-scoped database for durable domain state and
outbox/event receipts, with WAL/integrity tests and bounded cache policy.

## Native durable subsystem continuity

### CallKit and PushKit

The existing native service already owns a durable at-least-once bridge. Preserve
until all in-flight state expires:

- protocol version `2`;
- UserDefaults namespaces
  `com.nexus.nexus_chat.callkit.actions.v2`,
  `com.nexus.nexus_chat.callkit.calls.v2`, and
  `com.nexus.nexus_chat.callkit.voip_token`;
- server `call_id` as the domain identity; CallKit UUID remains internal;
- durable action identity `event_id` + `call_id` + `action` and pending-answer
  completion behavior.

Refactor the implementation out of the Flutter channel, but do not reset the
stored protocol during an app update. Golden payload and cold-start tests must
cover answer/end, duplicate delivery, killed app, backend timeout, handled on
another device, session revoke, and logout.

### Background message transfers

Preserve URLSession background identifier
`com.nexus.message-transfers.upload`. Changing it prevents the new process from
reconnecting to tasks created by the installed app. Preserve the taskDescription
metadata schema that contains only an opaque transfer ID. Never persist a signed
URL or bearer token there.

The native transfer owner must restore tasks before UI construction, reconcile
duplicates, bind each task to account/message/asset state, and handle completion
when no scene is active. Test install-over-update while an upload is running.

### Ephemeral/one-time native format

Compatibility constants currently include:

- encrypted file magic `NXEPH001`, format version 1;
- `nexus-chunked-aes-gcm`, 1 MiB chunks;
- key wrap `P256-HKDF-SHA256+A256GCM`;
- lease envelope `NXKW`, version 1;
- Keychain services `com.nexuscorp.chat.ephemeral-media` and
  `com.nexuscorp.chat.ephemeral-media.lease-agreement`;
- protected directory `NexusEphemeralMedia`, extension `.nxephemeral`.

Do not change or reimplement these formats without golden ciphertext vectors,
independent security review, and a version migration. Existing launch behavior
intentionally purges residual ephemeral keys/files; preserve fail-closed cleanup
or explicitly invalidate all legacy protected state. Never migrate protected
plaintext into the normal media database/cache.

## Firebase, APNs, and notification migration

Two incompatible Firebase project identities are documented: the shipped iOS
plist/local handoff names one project, while older handoff files say the backend
uses another. Values are intentionally omitted here.

Required dependency closure:

1. Name the authoritative development, staging, and production Firebase
   projects.
2. Prove the backend Firebase Admin SDK project and APNs configuration match the
   shipped iOS app and bundle.
3. Rotate the exposed APNs private key and move the replacement to secret
   management.
4. Decide whether existing FCM tokens can be reused. If the Firebase project
   changes, plan token refresh/re-registration and a safe server overlap window.
5. Preserve the distinction between APNs device token, FCM registration token,
   and PushKit VoIP token.
6. Require 2xx on token registration and redact all tokens from logs.
7. Test regular notification, silent/data update, tap routing, foreground
   behavior, denied permission, token refresh, logout, and killed-state VoIP on
   physical devices.

There is no Notification Service Extension in the legacy target. Protected or
sensitive preview redaction must occur server-side before APNs displays an
alert. Add an extension only with a documented need and failure-mode analysis.

## Backend and contract dependencies

The repository contains no backend implementation. Legacy unversioned routes,
`/v1` modules, and `/v2` design contracts coexist. Dependencies that block
native activation are:

- authoritative OpenAPI/JSON/error schemas and sanitized fixtures;
- authoritative WebSocket envelope, event version, ordering, replay, ack, and
  resume contract;
- staging/test accounts and seeded high-volume datasets;
- stable idempotency for send/upload/edit/read/schedule/lease operations;
- capability flags for every optional/versioned feature;
- server transactions for one-time lease/device claim, group read cursors,
  scheduling, versioned editing/assets, replies/threads, and revocation;
- push/Firebase ownership, call signaling/RTC ownership, AASA files, retention,
  moderation, entitlement, and payment policy.

Unsupported/capability-absent features remain off. A polished UI is not evidence
that the server contract exists.

## Dependency and project-system migration

The legacy iOS project mixes CocoaPods with a Flutter-generated SwiftPM package.
Its resolved packages and native plugin files are not all tracked, and one Dart
dependency is overridden from a Git branch. The native app should start with a
clean first-party project/package graph:

- Swift 6 strict concurrency for app-owned targets;
- exact reviewed SPM versions/commits and an intentional committed resolution
  policy;
- no Flutter engine/generated plugin package in the native target;
- audited choices for Firebase, WebRTC/LiveKit, Sentry, media codecs, and any
  database layer; “all Swift” does not mean rewriting audited protocols/codecs;
- SBOM, vulnerability/license checks, dependency update policy, and reproducible
  clean CI.

Extract reusable native services behind Swift protocols and tests before
removing Flutter imports/channels. The current AppDelegate is too large to
remain the application composition root.

## Privacy, entitlements, and release dependencies

- Add and audit the app-owned `PrivacyInfo.xcprivacy`; none exists in the legacy
  app target.
- Review required-reason APIs and privacy manifests for all dependencies and
  future extensions.
- Decide encryption export-compliance metadata with legal/release owners.
- Verify camera, microphone, photo-library, location, local-network/Bluetooth if
  later needed, background modes, associated domains, Keychain, APNs, CallKit,
  and PushKit capabilities against actual features.
- Verify website-only subscription behavior against current App Store policy
  and region/product rules; backend entitlements remain authoritative.
- Define retention, backup, account deletion/export, diagnostics consent, and
  protected-content support policy.
- Build automated signing/TestFlight/rollback CI; none is present in the legacy
  repository.

## Known channel/deep-link compatibility defects to cover

The rewrite must encode these as failing acceptance tests before replacement:

- Dart invokes `setSecureScreen`, while AppDelegate implements
  `setScreenSecurity`; one app-lock shielding path silently fails.
- Dart invokes `openFile`, but the iOS system channel has no corresponding
  handler; external attachment opening can silently fail.
- pending native notification-tap and web-login slots are consumed but not
  assigned in AppDelegate.
- native link parsing handles invite/join only, although profile/user,
  web-login, and chat/message links are generated or documented.

The native implementation should fix the behavior through typed APIs and route
tests, not preserve broken method-channel names.

## Rollout and rollback dependencies

Every migration carries a journal version, start/completion timestamps, source
version, non-secret counts/digests, and last safe rollback version. The process
is restartable at every write boundary.

Required release sequence:

1. Internal native build with networking disabled except controlled fixtures.
2. Auth/chat-list/text-message vertical slice behind remote kill switch.
3. Employee cohort with dual-read/parity telemetry.
4. Small TestFlight cohort; verify upgrade and downgrade on real prior builds.
5. Progressive production cohorts with crash/hang/data-loss/security monitors.
6. Rollback exercise while migrations and background tasks are active.
7. Remove legacy readers/data only after the supported rollback window and
   explicit sign-off.

Stop rollout on auth loss, account crossover, duplicate/lost messages,
unrecoverable migration, push/call regression, protected-data residue,
entitlement error, performance budget breach, or any secret/content telemetry
leak.

## Migration acceptance matrix

At minimum test:

- each supported installed Flutter release -> native update;
- native restart during every migration phase;
- native -> approved rollback version -> native again;
- zero, one, and three accounts; expired/rotated token; pending auth challenge;
- locked device before first unlock and after first unlock;
- pending text send, scheduled draft, upload, download, CallKit action, VoIP
  token, and protected-media residue;
- low disk, killed process, network loss, clock/time-zone change, duplicate
  events, and account switch during migration;
- iPhone/iPad and the oldest approved OS/device plus iOS 26/ProMotion;
- production signing/entitlements, regular APNs/FCM, PushKit/CallKit, universal
  links, background URLSession, file protection, and rollback.

All fixtures use synthetic data and non-secret tokens. Migration diagnostics
must report states/counts/codes only, never values.
