# Backend handoff 0035 integration audit

Status: `CLIENT CONTRACT INTEGRATED — SERVER RUNTIME NOT DELIVERED — LIVE ACCEPTANCE OPEN`  
Snapshot: `2026-07-23`  
Contract snapshot: `2026-07-18`  
Package: `backend-0050-20260718-klipy-direct`  
Declared Alembic head: `0050_media_documents`

## Scope boundary

`NexusChat_iOS_Backend_Handoff_0035.zip` is a contract and evidence bundle. It
is not a runnable backend. The archive contains an OpenAPI export, prose
contracts, seven JSON fixtures, five tail-end Alembic revisions, KLIPY branding
assets, and a source-only Rust E2EE package. It contains no FastAPI application
source, backend dependency lock/requirements, container or deployment definition,
Alembic environment, migrations `0001...0045`, database snapshot, server test
suite, test account, credentials, or runtime secrets.

Consequently, “integration” in this repository means that the native iOS
client implements the portions of the delivered contract that can be made
safe and testable locally. No backend was installed, changed, launched, or
deployed from this archive, and the supplier's production/test assertions were
not independently reproduced.

## Archive identity and integrity

| Evidence | Observed value |
| --- | --- |
| Source archive | `/Users/amirmagomedov/Downloads/NexusChat_iOS_Backend_Handoff_0035.zip` |
| Archive SHA-256 | `6efd12b26afcea19117cc7bd59ac99d1963d9a114da8e0f69e694471c5ef8597` |
| Normalized review copy | `../backend-contract-20260718/normalized/` |
| ZIP inventory | 39 entries: 38 files and one directory entry |
| Manifest payload inventory | 36 files |
| Checksum catalog | 37 records: the 36 payload files plus `PACKAGE_MANIFEST.json`; the catalog excludes itself by design |
| Checksum result | `shasum -a 256 -c PACKAGE_SHA256SUMS.txt`: 37/37 `OK` |
| Manifest SHA-256 | `e8275c841fc4c3c745bd65d9db560cb1d1904436b6a020144e4b6df13e1754e1` |
| OpenAPI SHA-256 | `eb360874bb4ad4ec11500399508ab2f839c9f1d79029013e7f1e8d53f3261347` |

The raw ZIP uses Windows backslashes in entry names. The review copy maps
those entries to POSIX paths; its covered file bytes still match the supplier's
checksum catalog.

### Delivered inventory

| Area | Files | What is present |
| --- | ---: | --- |
| Root contracts and metadata | 13 | OpenAPI, REST/media/GIF/WS prose, acceptance matrix, changelog, environment example, sources, manifest and checksums |
| Backend migrations | 6 | Revisions `0046...0050` and a README |
| Fixtures | 7 | GIF search/sync, sticker sync, media document, event ACK, operation ACK, library events |
| E2EE | 9 | Two vector documents plus Rust source, lockfile, C header and upstream iOS build instructions |
| KLIPY branding | 3 | Light/dark official PNGs and rendering instructions |

The manifest reports `580 passed, 12 skipped` for a pre-compliance backend
snapshot, `66 passed` for a KLIPY compliance suite, and `35/35` targeted Flutter
tests. Those are supplier statements only: the corresponding application
sources, test files, runner configuration and raw result artifacts are absent.

## Contract analysis

### OpenAPI

The checked-in `openapi.json` contains 231 paths, 280 HTTP operations and 147
component schemas, matching its manifest. It is useful for route names,
parameters and the typed schemas that are present, but it is not sufficient as
a complete generated client contract:

- 176 `2xx` `application/json` response entries use an empty schema `{}`;
- all 239 modeled error responses are `422` with
  `HTTPValidationError`; no `400`, `401`, `403`, `404`, `408`, `409`, `410`,
  `413`, `426`, `429`, or `5xx` response is declared on an operation;
- no OpenAPI response declares headers, so `X-Nexus-Trace-Id`, `Retry-After`,
  ETag and related response metadata cannot be generated from the document;
- `GET /gifs/sync` says it can return a Telegram-style `304`, but its OpenAPI
  response map contains only `200` and `422`. Three sticker routes do model
  `304`, making this an internal contract inconsistency;
- `POST /calls/{call_id}/native-delivered` and
  `POST /calls/{call_id}/native-reject` have no request body in OpenAPI, while
  `README_RU.md` requires a one-time `delivery_secret` and native metadata.

The iOS networking boundary therefore uses bounded manual adapters, normalizes
FastAPI's string/object/validation-array error envelopes, and fails closed for
unknown or malformed payloads. The prose `ERROR_CATALOG.md` informs recovery
behavior but is not a machine-verifiable replacement for operation-level
OpenAPI responses.

### WebSocket v2

`WEBSOCKET_PROTOCOL.md` defines the durable envelope (`event_id`, cursor/
sequence, replay), control frames, cumulative `event_ack`, `operation_ack`, and
the eight operation names. It does not provide authoritative field schemas for
the event-specific payload of every durable server event or for the outbound
payload of each client operation. The fixture set covers acknowledgements and
GIF/sticker invalidations, not the complete message/read/reaction/call event
catalog.

The native client consequently persists cursor and dedup/reconciliation state,
ACKs only after a local commit, and treats recognized events as REST
invalidation hints. It does not project undocumented WS message bodies into the
database or fabricate mutation payloads. A replay reset is kept pending until
an authoritative REST rebuild and cursor baseline can be committed atomically;
the client must not jump directly to the server's `latest_cursor`.

### Migrations and static data

Revisions `0046...0050` form a contiguous tail that explicitly depends on
missing revision `0045_chat_join_requests`. The archive also omits the Alembic
environment, server models and database fixture needed to exercise that chain.
These files are backend review material and must never be run by the iOS app.

There is also a portability discrepancy: `backend-migrations/README.md` says
SQLite contract tests use portable equivalents, while revision `0046` directly
uses PostgreSQL `UUID`/`JSONB`, `::jsonb`, `now()`, `GREATEST`, and
`postgresql_using`. The claimed SQLite path cannot be reproduced from the
delivered files.

Seed revisions describe 12 Nexus Essentials sticker rows and six Nexus GIF
rows, plus a pack cover, using `/static/stickers/...` and `/static/gifs/...`
URLs. None of those media assets is included; the only delivered PNGs are the
two KLIPY attribution marks. Migration upgrade/downgrade safety, actual row
counts, MIME behavior and static-file serving therefore require the complete
server repository and a disposable PostgreSQL database.

### E2EE evidence

The E2EE portion is source-only. It contains no prebuilt XCFramework, Android
application result, iOS application result, device logs, signatures, or
security-review report. The imported Rust test named as Android/iOS interop
instantiates both labeled actors through the same Rust core in one host test.
That is useful deterministic protocol coverage, but it is not independent
Android-to-iPhone interoperability evidence. See
[E2EE_HANDOFF_EVIDENCE.md](../Security/E2EE_HANDOFF_EVIDENCE.md).

## Implemented native-client surface

The following client-side work is present for handoff 0035:

- stable, validated `X-Nexus-Trace-Id` propagation across an authenticated
  request replay, a separate trace for token refresh, redacted response traces,
  bounded FastAPI error decoding, status recovery semantics, and all three
  HTTP-date forms for `Retry-After`;
- forward-compatible GIF/provider and sticker models, bounded request/response
  decoding, status/search/trending, library/hash sync, favorites/reselect,
  catalog/install/order/recent/search operations, and special-media message
  requests with stable `client_temp_id`;
- a conversation-scoped special-media store with cancellation, debounce,
  pagination, duplicate suppression and fail-closed E2EE/channel policy;
- durable GIF/sticker snapshots with exact retained-conversation ownership,
  cancellation-aware SQLite transactions, conditional corrupt-record removal,
  same-revision/hash CAS protection for rotated signed URLs, and ETag-only
  equal-state synchronization;
- exact-host KLIPY admission for `https://static.klipy.com` only, with no
  credentials, cookies or Nexus bearer token, ephemeral/memory-only full-media
  handling, no persistent share/copy path, and official light/dark attribution
  assets;
- canonical bounded media-document decoding, attachment revision/document
  metadata, playback/poster selection and coalesced account-scoped refresh via
  `GET /media/documents/{document_id}`, while preserving legacy cache decode;
- share/export paths that require a fresh verified capability and never fall
  back to a legacy URL after transport, server, decoding or allowlist failure;
- durable GIF/sticker outbox recovery, writable-target and verified-source
  forwarding policy, and stable forwarding idempotency headers;
- typed realtime v2 envelopes and controls, cursor resume, durable ACK after
  commit, mandatory handshake/replay completion, operation-ack state,
  lifecycle/attempt identity, terminal close policy, and account-scoped SQLite
  checkpoint/dedup/pending-reconciliation persistence;
- call-signaling and main-realtime generation gates, immediate close-4006
  mandatory-update latching, and a durable build-scoped update marker shared by
  HTTP, call and realtime entry points;
- irreversible store revocation, fail-closed role/kind replacement, visible and
  unlocked read-receipt gating, bounded/ref-counted remote-image work, and
  account purge tombstones preventing late task resurrection;
- logout completion on success/failure/cancellation, per-account serialization
  of every issued push POST/DELETE, and emergency all-account cleanup that
  remains blocked until a fresh process opens the database;
- handoff 0035 Rust source/vector import, a native-Swift XCFramework build
  pipeline with staged replacement and per-file release hashes, while keeping
  `E2EEProtocolPolicy.clientBuildReady = false`;
- app marketing/build version aligned to `1.0.249 (256)`.

### Native motion and production-only UI

The client now uses a shared, bounded SwiftUI motion policy instead of
screen-wide or unbounded animation. Shell/auth transitions, tab and unread
state, chat-list rows and filters, appended messages, composer/media state,
calls, stories and supported community/profile flows use local semantic
transitions and press feedback. Initial message hydration, pagination and
large collection replacement are deliberately not animated; native
scrolling, swipe actions and list physics remain under the system's control.
Every added effect has a `Reduce Motion` path, and privacy-critical replacement
states such as mandatory update, session termination and app locking replace
private content immediately rather than cross-fading it.

Production-visible rows and search scopes that only opened a generic
“unavailable” alert were removed. Unsupported server features are now omitted
or remain behind explicit disabled feature gates instead of presenting a fake
success path. Read-only and E2EE-blocked conversations show a noninteractive
status instead of a disabled composer. One-character message queries stay in
the local index because the handoff `/messages/search` contract requires
`q.minLength = 2`; the live adapter enforces the same bound before network.
Development preview data and every preview launch argument remain
compile-guarded by `DEBUG`; the Release composition resolves live
authentication, chat, messaging, media, profile, calls, stories, communities,
notifications and account-deletion adapters. A final Release-binary string
scan found no preview IDs, sample identities or preview launch arguments.

These implementation artifacts do not prove that the live server matches the
archive, that a production KLIPY key is configured, or that every acceptance
matrix row passes end to end.

## Read-only live reachability check

On `2026-07-23`, the deployed endpoints configured by the production client
were probed without credentials and without issuing mutations:

| Probe | Observed result | What it establishes |
| --- | --- | --- |
| `GET https://api.nexus-corp.ru/api/health` | `200` | The public REST health route was reachable over TLS |
| `GET https://api.nexus-corp.ru/api/health/ready` | `200` | The public readiness route was reachable |
| `GET https://api.nexus-corp.ru/api/public/capabilities` | `200` | The public capability document was reachable and decodable |
| Protected REST routes without a bearer token | `401` | Requests reached the deployed authentication boundary; no protected data was read |
| `GET /api/calls/ice-servers` with `X-Nexus-App-Version: 1.0.249`, `X-Nexus-App-Build: 256` and platform headers | `401` | The version-aligned request passed the app-version gate and reached authentication |
| Main realtime `wss://api.nexus-corp.ru/ws/` HTTP upgrade | `101` | The WebSocket transport accepted an upgrade |
| Call signaling `wss://api.nexus-corp.ru/api/calls/signal` HTTP upgrade | `101` | The call-signaling transport accepted an upgrade |

The health responses reported `redis`, `postgres`, `antivirus` and
`message_ai` as `ok`, while the public capability response advertised closed
chats enabled and secret chats disabled at the time of the probe. These are
point-in-time observations, not a compatibility or availability guarantee.
No authenticated REST operation, WebSocket handshake frame, replay, message
mutation, media operation or call flow was exercised because the handoff
contains no staging/test account or credentials.

The ZIP still contains no runnable backend, so this reachability check cannot
reproduce the supplier's server tests, migrations or deployment. Authenticated
end-to-end acceptance remains an external closure item.

## Reproduced local verification

| Check | Result |
| --- | --- |
| Archive checksum | SHA-256 recorded above |
| Package checksum catalog | 37/37 files `OK` |
| OpenAPI structural count | 231 paths / 280 operations / 147 schemas |
| Rust host suite | 10 passed / 0 failed / 0 ignored |
| XCFramework release manifest | 7/7 files `OK` |
| XCFramework architectures | device `arm64`; Simulator `x86_64 arm64` |
| E2EE device archive SHA-256 | `46ce25b61cb01ca0afbb867f997bde078085836ca52b10a5ad820f2c5f54e456` |
| E2EE Simulator archive SHA-256 | `e9457799f4df0fd5e94e6f67da15341f6c6fe05330ddc5a5da1a7a73d2a49192` |
| Sequential Swift package suite | 62 XCTest + 563 Swift Testing = 625 passed; 0 failed |
| Debug iPhone 17 Pro Simulator build | `xcodebuild` exit 0 |
| Release generic Simulator build | `xcodebuild` exit 0; `arm64` + `x86_64` executable |
| Unsigned Debug iPhoneOS build | `xcodebuild` exit 0 |
| Xcode Analyze | `xcodebuild` exit 0 |
| iPhone 17 Pro / iOS 26.5 XCUI smoke | 7 passed / 1 documented skip / 0 failed |
| Normal Simulator launch | `com.nexuscorp.chat`, production composition without preview arguments, confirmed active |
| Production-route screenshot | `artifacts/runtime/motion-live-auth-2026-07-23.png`; SHA-256 `126fae57077cf75cb064fa224d6a0ee58605425959ea3c2fdd6c35ce76edc1a2` |
| Isolated motion-preview screenshot | `artifacts/runtime/motion-preview-2026-07-23.png`; SHA-256 `14a6ddd768d4e83e97e3a901e6a073ea7ab2d2273fe6160de61d61c05b63f0b3` |
| Liquid Glass message context screenshot | `artifacts/runtime/message-context-liquid-2026-07-23.png`; SHA-256 `cb2c90991e2632d31ff38dc7b0be3d4eec851de1e747f2fc0d077a849a68ba6b` |
| Full-width calls separator screenshot | `artifacts/runtime/calls-separator-2026-07-23.png`; SHA-256 `ef51fea98f8cc6bed0429937fe7c1978e5f5dceb4fcc3650e9c0cf38ace54d5c` |

The final Simulator process uses the normal production composition. A separate
explicit Debug-only fixture launch was used for deterministic UI/XCUI coverage
without production mutations, then replaced by the normal launch. These prove
build/install/startup and the covered interactions, not authenticated live
backend compatibility. A compile or Simulator pass still does not substitute
for staging, signed-device or real cross-platform qualification.

## Required external closure

Before this handoff can support a production-readiness claim, the backend owner
must provide or make available:

1. the runnable, pinned server source/image and dependency graph;
2. the complete migration chain through `0050`, Alembic environment, referenced
   static sticker/GIF assets, and tested backup/upgrade/downgrade procedure;
3. corrected OpenAPI operation responses/headers and native-call bodies plus
   complete, versioned WebSocket inbound/outbound payload schemas and fixtures;
4. a staging environment, non-production accounts and observable acceptance
   evidence for auth replay, errors, media refresh, GIF/sticker send/sync,
   reconnect/replay/reset and call recovery;
5. independent Android and signed physical-iPhone E2EE interoperability,
   restart/replay/tamper/identity-change/crypto-erasure evidence and security
   approval;
6. production configuration ownership for KLIPY, APNs/FCM, rollout controls,
   retention/privacy policy and incident-safe diagnostics.

Until those items close, special-media, realtime mutation projection and E2EE
rollout must remain bounded by client fail-closed behavior and explicit feature
gates.
