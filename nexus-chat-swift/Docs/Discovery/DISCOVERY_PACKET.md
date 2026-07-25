# Nexus Swift Rewrite — Discovery Packet

Status: `IN_PROGRESS`  
Snapshot date: 2026-07-15  
Canonical legacy client: `../../../nexus-chat-flutter`

## A. Input quality

The repository contains a large, actively modified Flutter client, native iOS
bridges, 200+ tests, detailed subsystem architecture notes, Firebase handoff
notes, and two rewrite prompt documents. This is enough to establish product
scope, infer many REST/WebSocket contracts, and build a non-production native
foundation. It is not enough to claim backend parity or authorize rollout.

The following are not present as authoritative inputs: OpenAPI/JSON Schema,
WebSocket schema/version registry, production database schema, real traffic
fixtures, Figma source, performance traces, crash/hang exports, test accounts,
staging credentials, retention policy, and a signed product priority matrix.

## B. Verified environment

- Xcode: 26.5 (build 17F42).
- Swift: 6.3.2.
- Current Flutter iOS deployment target: iOS 13.0.
- Current iOS bundle identifier: `com.nexuscorp.chat`.
- Current targets/scheme: Flutter `Runner` and `RunnerTests`; shared `Runner`
  scheme; iPhone and iPad families.
- Current Swift language setting in the Flutter target: Swift 5.
- Existing app uses CocoaPods and SwiftPM-generated Flutter plugin packages.
- Current Flutter package constraint: Flutter >= 3.44.0, Dart >= 3.12.0.
- Existing simulator build is currently not reproducible because the project
  references a removed Flutter SDK at `/private/tmp/flutter-sdk`.

## C. Verified product surface

The source contains email-code login and registration, profile setup,
multi-account switching, app lock, five-tab shell, chat list/search/archive,
personal/group/channel messaging, contacts, profiles/status/stories, calls and
group calls, notifications, active sessions, subscriptions/entitlements,
attachments, voice/video notes, one-time media, replies/quotes/threads,
forwarding, reactions, scheduling, downloads, browser Quick View, documents,
Twitch, playback speed, PiP, diagnostics, localization, and extensive partial
implementations for offline/cache/realtime behavior.

Feature maturity is not uniform. File presence or a widget test does not prove
that its backend contract exists or that the scenario works end-to-end.

## D. Verified backend base contracts

- REST base: `https://api.nexus-corp.ru/api`.
- Realtime: `wss://api.nexus-corp.ru/ws/`.
- Call signaling: `wss://api.nexus-corp.ru/api/calls/signal`.
- Authentication: `/send-code`, `/verify-code`, `/set-profile`,
  `/refresh-token`, `/users/me`, `/users/logout`.
- Primary resources: `/chats`, `/messages`, `/users`, `/contacts`, `/stories`,
  `/calls`, `/files`, `/reactions`, `/billing`, `/browser`,
  `/scheduled-messages`, `/ephemeral-media`, `/one-time-recorded-notes`.

These paths are client-derived. Request/response schemas, rate limits,
idempotency semantics, event versions, and error catalogs remain provisional
until matched to backend source or an authoritative specification.

## E. Verified data/storage reality

- Access token, refresh token, up to three account snapshots, active account,
  and pending auth challenge are stored through `flutter_secure_storage`.
- On iOS, the installed plugin stores generic-password Keychain items keyed by
  account name; no explicit service is configured. This makes an explicit,
  one-time native Keychain migration feasible.
- Profile fallbacks and multiple caches/drafts use SharedPreferences/UserDefaults
  and JSON/file stores.
- There is no single authoritative relational legacy schema to migrate.
- Secure one-time media uses separate native Keychain/Secure Enclave/file
  boundaries in the iOS bridge and must never be merged into normal media cache.

## F. Design direction

Target visual language: original Nexus Liquid Black with optional light mode.
Content remains flat, legible, and fast; system navigation, toolbars, tabs,
menus, sheets, search, composer, and primary actions form the Liquid Glass
control layer. Native iOS 26 Liquid Glass APIs are used when available, with
geometry-compatible material fallbacks on the approved minimum OS.

## G. Security stop-ship finding

`P0`: an APNs `.p8` private key file is present inside a repository handoff
directory. Its contents were intentionally not read or copied. Treat it as
exposed: revoke/rotate it in Apple Developer, remove it from every repository
and artifact, and keep the replacement only in the deployment secret store.
Adding a gitignore rule does not undo exposure.

## H. Delivery strategy

The rewrite is a strangler migration, not a big-bang replacement:

1. Discovery, instrumentation, security containment, and contract fixtures.
2. Swift packages, domain/network/security/persistence, design system, shell.
3. Auth + chat list + basic text-message vertical slice.
4. Transfer/media/composer vertical slices.
5. Advanced messaging, stories/social, workspace, calls/settings.
6. Dual-run parity, migration rehearsal, performance hardening, staged rollout.

## I. Exit criteria for Discovery

Discovery is complete only when all architecture-blocking entries in
`UNKNOWN_REGISTER.md` have an owner and answer, the APNs key is rotated, API
and realtime fixtures are versioned, the minimum iOS and theme policy are
approved, and baseline builds/tests/metrics are reproducible.

