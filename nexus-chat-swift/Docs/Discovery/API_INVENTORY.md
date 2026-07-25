# API Inventory

Status: `CLIENT-DERIVED / NOT AN AUTHORITATIVE SERVER SPECIFICATION`  
Snapshot: 2026-07-15  
Legacy source: `../../../nexus-chat-flutter`

## Evidence and status legend

The repository contains no backend executable, OpenAPI document, JSON Schema,
or captured production fixture set. Every route below was inferred from the
legacy client or from its backend-handoff documents.

- `WIRED`: called by a production-path Flutter service.
- `MODULE`: implemented in a client module, but deployment and end-to-end use
  are unproven.
- `DESIGN`: specified only in architecture/backend handoff documentation.
- `UNKNOWN`: method, shape, or deployment status still requires backend proof.

No native implementation may promote `MODULE` or `DESIGN` to a production
feature merely because a Dart class or document exists. Obtain an authoritative
schema plus sanitized request/response fixtures first.

## Transport roots and shared behavior

| Purpose | Client-derived value | Status |
|---|---|---|
| REST | `https://api.nexus-corp.ru/api` | `WIRED` |
| Realtime | `wss://api.nexus-corp.ru/ws/` | `WIRED` |
| Call signaling | `wss://api.nexus-corp.ru/api/calls/signal` | `WIRED` |

The Flutter build can override these roots with `API_BASE_URL`, `WS_URL`, and
`CALL_SIGNAL_URL`. The Swift app needs an equivalent typed environment
configuration. A relative REST path is resolved against a base URL that already
contains `/api`; adding another `/api` produces the wrong route.

Shared HTTP behavior that compatibility tests must preserve:

- connect timeout 15 seconds; send/receive timeout 60 seconds for ordinary
  requests;
- `Authorization: Bearer <access token>` except explicitly unauthenticated
  calls;
- `X-Nexus-App-Version`, `X-Nexus-App-Build`, `X-Nexus-Client-Platform`, and
  `X-Nexus-Platform` headers;
- the legacy transport returns every HTTP status below 600 as a response.
  Therefore each operation, including push-token registration, must explicitly
  require the expected 2xx status;
- one retry after a successful single-flight token refresh, never an unbounded
  retry loop;
- signed object-storage uploads use an isolated client with no bearer token,
  cookies, or unrelated application headers;
- mutating message/media/schedule operations use stable idempotency keys where
  the contract exposes them.

`ApiConfig.absoluteUrl` currently prepends the REST base, including `/api`, to
server-relative media paths. Backend fixtures must establish whether
`/static/...` and `/files/...` are intentionally served below `/api` before this
behavior is copied.

## Authentication and account lifecycle

| Method | Path | Purpose | Status |
|---|---|---|---|
| POST | `/send-code` | Send email verification/login code | `WIRED` |
| POST | `/verify-code` | Verify code and return existing-account tokens or new-account temporary token | `WIRED` |
| POST | `/set-profile` | Complete new account using temporary token | `WIRED` |
| POST | `/refresh-token` | Rotate access token and optionally refresh token | `WIRED` |
| GET | `/users/me` | Load current profile after authentication | `WIRED` |
| PATCH | `/users/me` | Update current profile/settings fields | `WIRED` |
| POST | `/users/logout` | Revoke current server session | `WIRED` |
| POST | `/files/avatar` | Upload avatar | `WIRED` |
| POST | `/qr-login/start` | Start QR/web-login session | `WIRED` |
| POST | `/qr-login/poll` | Poll QR login state | `WIRED` |
| POST | `/qr-login/approve` | Approve QR login from signed-in device | `WIRED` |

Observed auth bodies include `email`, `is_login`, `code`, `device_name`, and
`device_type`. Verification responses are permissively decoded from
`is_new`, `temp_token`, `access_token`, `refresh_token`, and `user_id`. Profile
completion currently sends the temporary token in both authorization context
and JSON. The legacy client retries `/users/me` after a fixed delay to mask a
reported backend/Redis race. The rewrite must replace that guess with an agreed
read-after-write contract or a bounded server-directed retry.

Refresh is a concurrency invariant, not just an endpoint: all simultaneous 401
responses await one refresh task; the result is discarded if the active auth
state changed while it was in flight; the original request is retried once.

## Users, contacts, sessions, privacy, and entitlements

| Methods | Path template | Purpose | Status |
|---|---|---|---|
| GET | `/users/find`, `/users/search`, `/users/{userId}` | Discovery and profiles | `WIRED` |
| GET/POST | `/contacts/` | List/add contacts | `WIRED` |
| PATCH/DELETE | `/contacts/{userId}` | Update/remove contact | `WIRED` |
| GET | `/users/me/qr` | Current profile QR data | `WIRED` |
| GET | `/users/me/profile-photos`, `/users/{userId}/profile-photos` | Photo history | `WIRED` |
| POST/DELETE | `/users/me/profile-photos/{photoId}/current`, `/users/me/profile-photos/{photoId}` | Select/delete profile photo | `WIRED` |
| GET | `/users/me/sessions` | Active sessions | `WIRED` |
| DELETE | `/users/me/sessions/{sessionId}` | Revoke one session | `WIRED` |
| POST | `/users/me/sessions/revoke-others` | Revoke other sessions | `WIRED` |
| GET/PUT | `/users/me/privacy` | Read/update privacy policy | `WIRED` |
| GET | `/users/me/blocked` | List blocked users | `WIRED` |
| POST/DELETE | `/users/{userId}/block` | Block/unblock | `WIRED` |
| POST | `/users/{userId}/report` | Report user | `WIRED` |
| GET/PUT | `/users/me/notification-settings` | Global notification settings | `WIRED` |
| GET | `/users/me/entitlements` | Authoritative Plus/Business feature rights | `WIRED` |
| GET/PUT | `/users/me/app-lock` | App-lock state/configuration | `WIRED` |
| POST | `/users/me/app-lock/disable`, `/users/me/app-lock/verify` | Disable/verify app lock | `WIRED` |

The backend entitlements response, not local purchase state, is the current
rights authority. Store/payment policy is a separate product and legal gate.

## Chats, membership, invitations, and message requests

| Methods | Path template | Purpose | Status |
|---|---|---|---|
| GET/POST | `/chats/` | List and create personal/secret/group/channel chats; `include_hidden=true` includes hidden rows | `WIRED` |
| GET/PATCH/DELETE | `/chats/{chatId}` | Read/update/delete or leave chat; visibility uses `{"is_hidden": bool}`, deletion uses `for_everyone=bool` | `WIRED` |
| GET | `/chats/saved`, `/chats/by-user/{userId}` | Saved messages and direct-chat lookup | `WIRED` |
| GET | `/search` | Global search | `WIRED` |
| GET/POST | `/chats/message-requests` | List/create message requests | `WIRED` |
| PATCH | `/chats/message-requests/{requestId}` | Accept/reject request | `WIRED` |
| POST/GET | `/chats/{chatId}/invites` | Create/list invite links | `WIRED` |
| DELETE | `/chats/{chatId}/invites/{code}` | Revoke invite | `WIRED` |
| GET | `/chats/invite-preview/{code}` | Preview invite | `WIRED` |
| POST | `/chats/join-by-code`, `/chats/{chatId}/join` | Join by invite/directly | `WIRED` |
| GET | `/chats/search/groups`, `/chats/search/channels` | Public discovery | `WIRED` |
| GET | `/chats/{chatId}/join-requests` | Pending join requests | `WIRED` |
| PATCH | `/chats/{chatId}/join-requests/{userId}` | Approve/reject join request | `WIRED` |
| GET/POST | `/chats/{chatId}/members` | List/add members | `WIRED` |
| PATCH/DELETE | `/chats/{chatId}/members/{userId}` | Role/update/remove member | `WIRED` |
| PATCH | `/chats/{chatId}/notifications` | Per-chat notification settings | `WIRED` |
| POST | `/chats/{chatId}/read`, `/chats/{chatId}/unread` | Mark read/unread | `WIRED` |
| GET | `/chats/{chatId}/unread` | Unread state/count | `WIRED` |
| DELETE | `/chats/{chatId}/history/me`, `/chats/{chatId}/history/all` | Clear history | `WIRED` |

Several unrelated state changes reuse `PATCH /chats/{chatId}` with different
body fields. Captured fixtures must identify field-level authorization,
revision/conflict behavior, and response envelopes.

No chat-folder contract was found in the production-path Flutter service or in
this client-derived inventory: there is no verified list/create/edit/delete,
reorder, or add/remove-chat route or DTO. Native chat folders therefore remain
fail-closed until the backend owner supplies an authoritative schema and
sanitized fixtures; a local-only folder UI would create state that cannot
synchronize with the existing clients.

## Messages, reactions, replies, and threads

| Methods | Path template | Purpose | Status |
|---|---|---|---|
| GET | `/messages/{chatId}` | Paginated chat history | `WIRED` |
| POST | `/messages/` | Send ordinary message | `WIRED` |
| GET | `/messages/search` | Search messages | `WIRED` |
| PATCH/DELETE | `/messages/{messageId}` | Legacy edit/delete | `WIRED` |
| POST | `/messages/{messageId}/forward` | Legacy forwarding | `WIRED` |
| POST/DELETE | `/messages/{messageId}/pin` | Pin/unpin | `WIRED` |
| POST | `/messages/{messageId}/view` | View acknowledgement | `WIRED` |
| POST/DELETE | `/reactions/{messageId}` | Add/remove reaction | `WIRED` |
| POST | `/messages/quick-forward` | Multi-target quick forward | `MODULE` |
| POST | `/chats/{chatId}/replies` | Structured in-chat reply | `MODULE` |
| POST | `/chats/{targetChatId}/cross-chat-replies` | Structured cross-chat quote/reference | `MODULE` |
| POST | `/message-references/validate` | Validate source reference | `MODULE` |
| GET | `/chats/{chatId}/messages/context` | Context around target message | `MODULE` |
| POST | `/v2/chats/{chatId}/messages` | Unified message document | `DESIGN` |
| GET | `/v2/chats/{chatId}/threads/{rootMessageId}` | Thread page | `DESIGN` |
| POST | `/v2/chats/{chatId}/threads/{rootMessageId}/read` | Thread read cursor | `DESIGN` |
| PUT | `/v2/chats/{chatId}/threads/{rootMessageId}/following` | Follow/unfollow thread | `DESIGN` |
| GET | `/v2/chats/{chatId}/messages/{messageId}/context` | Versioned context window | `DESIGN` |

Legacy sends use `client_message_id`/`client_temp_id` and, where wired,
`Idempotency-Key`. DTOs accept multiple wrappers and both snake_case and
camelCase spellings. Swift should decode aliases in a dedicated compatibility
layer while exposing one canonical domain model; do not spread permissive
parsing through feature code.

## Read receipts

The group-read-receipt service is wired with an empty API prefix because the
shared REST base already ends in `/api`.

| Method | Path template | Purpose | Status |
|---|---|---|---|
| POST | `/chats/{chatId}/read-cursor` | Monotonic, idempotent cursor advance | `MODULE` |
| GET | `/chats/{chatId}/messages/{messageId}/read-receipts/summary` | Aggregate receipt state | `MODULE` |
| GET | `/chats/{chatId}/messages/{messageId}/read-receipts/readers` | Cursor-paged readers | `MODULE` |
| GET | `/chats/{chatId}/messages/{messageId}/read-receipts/unread` | Cursor-paged unread members | `MODULE` |

The backend transaction, authoritative server timestamp, privacy filtering,
group-size limit, and monotonically increasing sequence are stop-ship
dependencies. Do not synthesize participant receipts on-device.

## Files, media, and versioned message editing

| Methods | Path template | Purpose | Status |
|---|---|---|---|
| POST | `/files/upload` | Ordinary file/media upload | `WIRED` |
| POST | `/files/media-url/refresh` | Refresh expiring media reference | `WIRED` |
| GET | `/v1/chats/{chatId}/messages/{messageId}/edit-capabilities` | Current editing rights/limits | `MODULE` |
| POST | `/v1/chats/{chatId}/messages/{messageId}/edit-uploads` | Create edit upload session | `MODULE` |
| POST | `/v1/message-edit-uploads/{sessionId}/complete` | Verify upload and create durable asset | `MODULE` |
| DELETE | `/v1/message-edit-uploads/{sessionId}` | Cancel upload session | `MODULE` |
| PATCH | `/v1/chats/{chatId}/messages/{messageId}/revision` | Atomic revision commit | `MODULE` |
| DELETE | `/v1/message-assets/{assetId}/uncommitted` | Release orphan asset | `MODULE` |

Versioned editing uses optimistic revision preconditions, idempotency, immutable
asset versions, and an isolated signed-URL upload. The native rewrite must not
fall back to a destructive legacy edit when the server advertises the versioned
contract but a step fails.

## Stories

| Methods | Path template | Purpose | Status |
|---|---|---|---|
| GET/POST | `/stories/` | Feed/create story | `WIRED` |
| GET | `/stories/news-channel`, `/stories/users/{userId}`, `/stories/me/archive` | Specialized feeds | `WIRED` |
| GET/DELETE | `/stories/{storyId}` | Fetch/delete | `WIRED` |
| PATCH | `/stories/{storyId}/privacy` | Update audience | `MODULE` |
| POST | `/stories/{storyId}/view`, `/stories/{storyId}/reply`, `/stories/{storyId}/share`, `/stories/{storyId}/pin` | Interaction actions | `WIRED/MODULE` |
| GET | `/stories/{storyId}/views`, `/stories/{storyId}/reactions` | Viewer/reaction lists | `WIRED` |
| POST/DELETE | `/stories/{storyId}/reaction` | Add/remove own reaction | `WIRED` |

Two story repositories overlap and accept alternate envelopes. Consolidation
requires fixture parity, especially privacy, pin, share, and archive behavior.

## Push notifications and calls

| Methods | Path template | Purpose | Status |
|---|---|---|---|
| POST/DELETE | `/users/me/push-token` | Register/remove FCM token | `WIRED` |
| POST/DELETE | `/users/me/voip-token` | Register/remove native VoIP token | `WIRED` |
| GET | `/calls/ice-servers` | ICE configuration | `WIRED` |
| POST | `/calls/start` | Start direct call | `WIRED` |
| GET | `/calls/{callId}/setup` | Fetch signaling/setup state | `WIRED` |
| POST | `/calls/{callId}/ice` | Exchange ICE candidate through REST fallback | `WIRED` |
| POST | `/calls/{callId}/answer`, `/calls/{callId}/delivered` | Call lifecycle acknowledgement | `WIRED` |
| POST | `/calls/group-room-token` | Group-room token | `WIRED` |
| GET/DELETE | `/calls/history` | Fetch/clear call history | `WIRED` |

Regular push uses FCM; killed-state incoming calls use PushKit/VoIP plus
CallKit. APNs device tokens and FCM registration tokens are not interchangeable.
The repository contains conflicting Firebase project handoffs, so backend Admin
SDK, Firebase iOS configuration, APNs key, bundle ID, and token population must
be proven to belong to one authoritative environment before push parity.

## Scheduled messages

The client treats the backend as the only sender; local timers only render and
refresh state.

| Method | Path template | Purpose | Status |
|---|---|---|---|
| GET | `/v1/scheduled-messages/capabilities` | Capability discovery | `MODULE` |
| GET/POST | `/v1/scheduled-messages` | List/create | `MODULE` |
| PATCH/DELETE | `/v1/scheduled-messages/{scheduleId}` | Versioned update/delete with `If-Match` | `MODULE` |
| POST | `/v1/scheduled-messages/{scheduleId}/pause`, `/resume`, `/skip-next`, `/send-now`, `/snooze` | Lifecycle actions | `MODULE` |
| POST | `/v1/scheduled-messages/preview-occurrences` | Server recurrence preview | `MODULE` |

`404`/`501` on capabilities means unavailable. Conflicts use `409`/`412`; rate
limits may include `Retry-After`. No scheduled feature is enabled until server
time-zone, recurrence, idempotency, and exactly-once occurrence behavior pass
contract and chaos tests.

## Protected and one-time media

| Methods | Path template | Purpose | Status |
|---|---|---|---|
| POST | `/one-time-recorded-notes/uploads` | Create protected upload | `MODULE` |
| POST | `/one-time-recorded-notes/uploads/{uploadId}/complete` | Complete protected upload | `MODULE` |
| POST/actions | `/one-time-recorded-notes/{messageId}/...` | Lease/playback/consumption lifecycle | `MODULE/UNKNOWN` |
| GET | `/v2/chats/{chatId}/ephemeral-media/config` | Capability/policy | `DESIGN` |
| POST | `/v2/ephemeral-media` | Create encrypted media record | `DESIGN` |
| POST | `/v2/ephemeral-media/{id}/complete-upload` | Commit ciphertext | `DESIGN` |
| POST | `/v2/ephemeral-media/{id}/open-lease`, `/view-started`, `/consumed`, `/security-event` | Atomic lease lifecycle | `DESIGN` |
| DELETE | `/v2/ephemeral-media/{id}` | Revoke/delete | `DESIGN` |

The secure architecture documents explicitly require backend transactions that
are not present in this repository. Feature flags must remain off until atomic
lease/device-claim behavior, replay prevention, revocation, notification
redaction, and multi-device tests are verified.

## Browser, documents, integrations, and billing

| Methods | Path template | Purpose | Status |
|---|---|---|---|
| GET | `/browser/quick-view/eligibility` | Public-URL Quick View capability | `MODULE` |
| GET | `/browser/quick-view/article` | Sanitized article, ETag/304 aware | `MODULE` |
| POST | `/browser/quick-view/report` | Parser issue without HTML/cookies | `MODULE` |
| GET | `/browser/document-assets/{assetId}/revisions/{revision}/download` | Authorized document revision | `DESIGN` |
| POST | `/integrations/twitch/resolve` | Resolve official Twitch resource | `MODULE` |
| GET | `/integrations/twitch/channels/{channel}/status` | Channel live state | `MODULE` |
| GET | `/billing/products` | Product catalog | `WIRED` |
| POST | `/billing/web/checkout` | Website checkout handoff | `WIRED` |

Quick View must accept public HTTP(S) URLs only and reject loopback, private,
link-local, metadata, non-web, and redirect-to-private targets. Cookies,
authorization headers, raw HTML, and sensitive URL query values must not enter
logs or reports. Website payment behavior requires current App Store policy and
legal review before native release.

## Contract blockers and required artifacts

Before production networking work, obtain and version:

1. OpenAPI or equivalent schemas for every wired route, including error bodies,
   pagination, rate limits, content types, maximum sizes, and status codes.
2. A WebSocket schema/version catalog with ordering, replay, ack, and retention
   rules; see `EVENT_CATALOG.md`.
3. Sanitized golden fixtures for every request/response alias currently accepted
   by Flutter, plus a decision on when each alias can be removed.
4. Staging roots, test accounts, seeded chat/call/story/media data, and a backend
   capability matrix for legacy, `/v1`, and `/v2` contracts.
5. Stable idempotency rules for sends, uploads, edits, forwarding, read cursors,
   schedules, and one-time-media lifecycle operations.
6. An authoritative Firebase/APNs environment mapping and server-side proof of
   push delivery.
7. Retention, deletion, moderation, privacy, entitlement, and payment policy
   decisions.

Production activation is gated on generated/typed Swift DTO tests, malformed
payload tests, auth-race tests, idempotency replay tests, contract tests against
staging, and redacted observability. Unknown server fields may be ignored for
forward compatibility; missing required identity/version/security fields must
fail closed.
