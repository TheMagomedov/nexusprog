# Native Swift backend handoff delta — 2026-08-10

Status: `SUPERSEDED BY VERIFIED SOURCE HANDOFF 0061 — IMPLEMENTED_NOT_DEPLOYED — EXTERNAL BLOCKERS OPEN`

> Update 2026-08-15: the proposal below is retained as design history. The
> received source contract and actual integration status are recorded in
> [HANDOFF_0061_INTEGRATION.md](HANDOFF_0061_INTEGRATION.md) and the normalized
> [2026-08-12 snapshot](../../../backend-contract-20260812/normalized/README_RU.md).
> Handoff 0061 resolves parts of this proposal at source level, but contains no
> immutable staging/production deployment evidence.

Document contract ID: `nexus-native-backend-delta/1`

Scope: native Swift client, backend and release/security handoff only. This is
not evidence that a proposed server API is deployed.

## 1. Scope and sources of authority

This document is a delta, not a replacement for the delivered backend
contract. Existing authoritative material remains:

- [handoff 0035 integration audit](HANDOFF_0035_INTEGRATION.md);
- [normalized handoff 0035 README](../../../backend-contract-20260718/normalized/README_RU.md),
  [WebSocket protocol v2](../../../backend-contract-20260718/normalized/WEBSOCKET_PROTOCOL.md),
  [error catalog](../../../backend-contract-20260718/normalized/ERROR_CATALOG.md)
  and [OpenAPI snapshot](../../../backend-contract-20260718/normalized/openapi.json);
- [media upload](MEDIA_UPLOAD_PROTOCOL.md) and
  [media download](MEDIA_DOWNLOAD_PROTOCOL.md) summaries;
- [E2EE evidence status](../Security/E2EE_HANDOFF_EVIDENCE.md) and the
  [E2EE handoff](../Security/E2EEHandoff/HANDOFF_RU.md);
- [WebRTC provenance record](../../Vendor/WEBRTC_PROVENANCE.md) and
  [dependency inventory](../audit/DEPENDENCY_INVENTORY.md);
- [server handoff request](../Quality/SERVER_HANDOFF_REQUEST_RU.md).

Where this delta conflicts with the 2026-07-18 snapshot, the conflict MUST be
resolved by a new versioned backend artifact and explicit backend owner
sign-off. A prose statement or an observed client header is not proof of
server support.

### Status vocabulary

| Status | Exact meaning |
| --- | --- |
| `CLIENT-SIDE VERIFIED` | Behavior exists in native Swift and has local deterministic test evidence. It does not prove staging or production behavior. |
| `CLIENT IMPLEMENTATION IN PROGRESS` | Work is being implemented/reviewed; it MUST NOT be used as release evidence. |
| `SERVER-SIDE PROPOSED/UNVERIFIED` | Required contract is specified below, but the supplied OpenAPI/runtime evidence does not prove it. Backend MUST confirm, implement and stage-test it. |
| `EXTERNAL BLOCKER` | Closure requires an environment, credential, supply-chain, security or release owner outside the client repository. |

### Current status by slice

| Slice | Client | Server | External |
| --- | --- | --- | --- |
| Regular push ownership and silent/tap separation | `CLIENT-SIDE VERIFIED` for bounded parsing, exact active-account/credential ownership and REST-only background invalidation; signed-device delivery remains open | `SERVER-SIDE PROPOSED/UNVERIFIED` for canonical owner/event/entity fields and dispatch retention | APNs/FCM project authority and signed-device matrix are `EXTERNAL BLOCKER` |
| Ordinary attachments | `CLIENT-SIDE VERIFIED`: durable file/outbox, stable ID, file-backed retry and safe cleanup | `SERVER-SIDE PROPOSED/UNVERIFIED`: upload-key semantics, orphan lifecycle and resumable/background protocol | staging storage/antivirus/retention qualification is open |
| Calls | `CLIENT-SIDE VERIFIED`: immutable account binding, bounded delivery-ACK retry and terminal-only disconnect recovery | `SERVER-SIDE PROPOSED/UNVERIFIED`: start operation ID, lost-response lookup and explicit ACK/setup idempotency | signed Android/iPhone/Web and TURN matrix is open |
| Main realtime entity scopes and unknown events | `CLIENT-SIDE VERIFIED`: durable chat-scoped work, cursor+causal-revision CAS, bounded unknown-event quarantine and non-destructive broad reconciliation | `SERVER-SIDE PROPOSED/UNVERIFIED`: target schema, catalog, cursor-bound REST evidence and safe unknown fallback | signed reconnect/replay matrix is open |
| E2EE | `CLIENT-SIDE VERIFIED` only for fail-closed gating; `clientBuildReady` remains false | Existing routes are documented, but runtime/version/key-envelope conformance is `SERVER-SIDE PROPOSED/UNVERIFIED` | independent review and real Android/iPhone interop are `EXTERNAL BLOCKER` |
| WebRTC binary | checked-in bytes and full-tree hashes are locally pinned | no server API delta | upstream/build/SBOM/signature/reproducibility are `EXTERNAL BLOCKER` |
| APNs/Figma credentials | repository/tooling containment is locally verified where recorded | no secret material is requested from backend | provider-side revocation/rotation evidence is `EXTERNAL BLOCKER` |

## 2. Versioning, evidence and common errors

The next backend handoff MUST include:

1. immutable OpenAPI and event-catalog artifacts with SHA-256, UTC timestamp,
   server commit/image digest, migration head and `contract_id`;
2. `nexus-native-backend-delta/1` in the supported-contract list of staging;
3. sanitized fixtures for every success, duplicate, conflict, expiry,
   authorization and malformed-input case below;
4. explicit retention values in seconds/days, not “configurable” without the
   staging value;
5. a signed acceptance record using section 10.

Additive optional response fields MAY be introduced within delta version `1`.
Removing a field, making an optional field required, changing idempotency
identity, changing an enum meaning, weakening retention, or changing cursor
scope MUST increment the contract major version and be gated by minimum client
build. An unsupported mandatory version MUST fail with HTTP `426` and a safe
`update_required` code; it MUST NOT be interpreted as a transport retry.

For every new/changed REST operation, errors SHOULD use the existing bounded
error decoder and MUST expose these non-secret fields in JSON:

```json
{
  "error": {
    "code": "stable_machine_code",
    "retryable": false,
    "trace_id": "privacy-safe-correlation-id",
    "details": {}
  }
}
```

`message`, raw provider response, token, SDP, ICE credential, delivery secret,
signed URL, plaintext, key material and file bytes MUST NOT enter the error
body, logs or acceptance evidence. `Retry-After` MUST be present for `429` and
MAY be present for retryable `503`/`202` states.

## 3. Regular APNs/FCM payload contract

### 3.1 Client behavior already verified locally

The native client treats regular push as untrusted input:

- `account_id` is the recipient account owner. It must match both the current
  authenticated route and the exact active credential before a tap route or
  background REST read is accepted;
- `user_id` is deliberately not an owner alias because it is ambiguous in
  message/call payloads;
- `event_id`, `event`, `chat_id`, `message_id` and thread identifiers are
  bounded scalar hints only;
- a notification tap creates a navigation intent only after account checks;
  it does not apply message state;
- a silent/background delivery creates no navigation intent. It can only run
  an authoritative REST reconciliation for the same session generation;
- duplicate/in-flight background work is bounded locally and account/session
  replacement invalidates it;
- APNs completion maps to `newData`, `noData` or `failed` and has a bounded
  deadline. This is local behavior, not a guarantee that iOS will deliver every
  silent push.

Legacy `accountId`/`eventId` aliases remain accepted by the parser for shipped
payloads. New backend output MUST use snake_case.

### 3.2 Proposed canonical payload

Every regular notification that may navigate or reconcile MUST include:

| Field | Requirement |
| --- | --- |
| `schema_version` | MUST be integer `1`. |
| `account_id` | MUST be the canonical recipient account ID, not sender ID; 1...256 UTF-8 bytes, trimmed, no control characters. |
| `event_id` | MUST identify one logical server event; 1...256 bytes, stable across APNs/FCM retries and duplicate alert/silent delivery. A provider message ID is transport metadata, not the authoritative event ID. |
| `event` | MUST be one canonical allowlisted value in the table below; at most 64 bytes. |
| entity IDs | MUST satisfy the event-specific requirements below; each is 1...256 bytes, trimmed, no control characters. |
| `occurred_at` | SHOULD be RFC 3339 UTC and is diagnostic only. Client ordering MUST use REST/realtime server state, not device time. |

Canonical event/entity matrix:

| `event` | `chat_id` | `message_id` | Other fields | Delivery use |
| --- | --- | --- | --- | --- |
| `message` | required | required | optional `thread_root_message_id`, `reply_to_message_id`, allowlisted `notification_reason` | alert and/or silent |
| `message_sent` | required | required | none | silent invalidation |
| `message_edited` | required | required | none | silent invalidation |
| `message_deleted` | required | required | none | silent invalidation |
| `message_delivered` | required | required | none | silent invalidation |
| `reaction` | required | required | no reaction content is required in push | silent invalidation |
| `read` | required | optional | optional bounded server read marker, never plaintext | silent invalidation |
| `chat_mutation` | required | forbidden unless the mutation is message-specific | none | silent invalidation |

Allowed `notification_reason` values for `event=message` are
`direct_mention`, `reply_mention` and `thread_followed`. A new event or reason
MUST first enter the versioned event catalog and pass an old-client fallback
test. Unknown events MUST NOT be relabeled as `message` by the provider layer.

Example data payload (identifiers are synthetic):

```json
{
  "schema_version": 1,
  "account_id": "account-fixture",
  "event_id": "event-fixture",
  "event": "message",
  "chat_id": "chat-fixture",
  "message_id": "message-fixture",
  "notification_reason": "reply_mention",
  "occurred_at": "2026-08-10T10:00:00Z"
}
```

For FCM, the values above MUST be scalar strings in `data`; the APNs envelope
belongs under the provider-specific `apns.payload.aps` object.

### 3.3 Silent versus alert/tap semantics

- Silent delivery MUST set APNs `content-available: 1` and MUST NOT depend on an
  alert, sound or badge to execute reconciliation.
- Alert delivery MAY include localized `aps.alert`, badge and sound according
  to server notification settings. It MUST carry the same owner/event/entity
  fields as the corresponding data event.
- Push is an invalidation/wake hint. Backend MUST expose the authoritative
  object over authenticated REST even when APNs/FCM is dropped, delayed,
  coalesced or duplicated.
- Tap MUST NOT mark a chat read, ACK a message, mutate a call, or bypass mute/
  membership/authorization. Read state changes only after the normal visible
  client flow.
- Push MUST NOT contain message plaintext for protected/E2EE flows, signed
  media URLs, bearer/refresh tokens, E2EE keys/envelopes, delivery secrets
  (regular push), contact data or provider credentials.
- A token bound to account A MUST never receive a payload whose `account_id`
  is B. The backend MUST perform this owner check in the dispatch transaction.

### 3.4 Dispatch idempotency and retention

Backend dispatch state MUST retain, without raw token/content, at least:

`event_id`, `account_id`, canonical `event`, entity IDs, provider kind,
provider message ID, attempt number, status, safe error code, `created_at`,
`last_attempt_at` and `expires_at`.

The same `event_id` MUST NOT be reused for a different logical payload. Dispatch
dedupe evidence MUST be retained for at least the configured realtime replay
window plus 24 hours; the signed staging manifest MUST state the exact value.
Provider `Unregistered`/invalid-token outcomes MUST tombstone the exact token
binding without deleting another account/device binding. Transient provider
errors MAY retry with the same `event_id`; permanent errors MUST be terminal.

## 4. Ordinary attachment upload and send

### 4.1 Client behavior already verified locally

The native client now guarantees:

- source bytes and an opaque envelope are copied into an account/chat-owned
  SQLite outbox before the first network request;
- `ClientMessageID` and JSON `client_temp_id` remain identical across retry and
  process relaunch;
- `POST /files/upload` sends
  `Idempotency-Key: attachment-upload-<client_temp_id>`;
- the following `POST /messages/` sends both
  `Idempotency-Key: <client_temp_id>` and JSON `client_temp_id`;
- upload bodies are file-backed and reopened for authentication replay; they
  are not assembled as one large in-memory `Data` value;
- timeout, transport failure, ambiguous receipt decoding and reauthentication
  preserve the exact queued file and identity;
- accepted/permanently failed rows, explicit cancel, account purge and
  all-account purge remove only exact app-owned outbox paths; symlinks and
  foreign files are never followed.

Local evidence: `OrdinaryAttachmentOutboxTests` 10/10,
`NexusMessagingTests` 238/238 and `NexusPersistenceTests` 42/42. These tests do
not prove that the deployed backend reads either idempotency header.

### 4.2 Required idempotency semantics for current foreground routes

#### `POST /files/upload`

`SERVER-SIDE PROPOSED/UNVERIFIED`:

1. Backend MUST accept the current header format
   `attachment-upload-<client_temp_id>` (maximum requested key length: 160
   ASCII bytes) and bind it to authenticated account, operation kind and a
   canonical hash of received bytes plus normalized media metadata.
2. First accepted request MUST return `200` or `201` and an immutable upload
   receipt. Same account/key/same canonical request MUST return the same
   receipt with no second blob or scan job. Current clients require a `2xx`
   response; a duplicate MUST NOT be represented only by `409`.
3. Same account/key/different bytes or metadata MUST return
   `409 idempotency_key_reused_with_different_payload`, `retryable=false`.
4. The same key under another account MUST be an independent namespace and
   MUST NOT reveal whether the first account used it.
5. A committed response SHOULD add these fields without removing existing
   `url`: `upload_id`, `document_id`, `state`, `byte_count`, `sha256`,
   `created_at`, `expires_at`, `idempotency_expires_at`.
6. The signed URL remains opaque and MUST never be used as idempotency identity.

#### `POST /messages/`

1. JSON `client_temp_id` MUST be the authoritative message idempotency ID. The
   `Idempotency-Key` header is an equal alias; mismatch MUST return
   `400 idempotency_key_mismatch` without mutation.
2. Same account/chat/`client_temp_id`/canonical payload MUST return the exact
   existing message receipt, including stable `message_id`, `sequence` and
   attachment/document identity.
3. Same identity with different text, attachment, caption, chat or reply target
   MUST return `409 client_temp_id_reused_with_different_payload`, terminal.
4. The idempotency record MUST live as long as the message or deletion
   tombstone and never less than 30 days. The exact policy MUST be in the
   signed retention manifest.
5. `200` and `201` MAY represent accepted/duplicate success. The response
   SHOULD include `idempotency_status=accepted|duplicate` and a privacy-safe
   `trace_id`.

### 4.3 Orphan upload lifecycle

An upload remains `unclaimed` until a committed message references its
`upload_id`/`document_id`. Backend MUST atomically mark it `claimed` with
`message_id`; a failed message transaction MUST not create a partial claim.

Requested retention:

- unclaimed blob and upload idempotency receipt: at least 7 days;
- claimed blob: according to authoritative message/media retention;
- aborted/rejected/malware blob: delete bytes promptly, retain only a safe
  terminal tombstone until `idempotency_expires_at`;
- GC MUST never delete a claimed blob or a blob whose message transaction is in
  progress.

Backend SHOULD provide authorized
`GET /files/uploads/by-idempotency-key/{key}` or an equivalent status endpoint
returning `unclaimed|claimed|expired|rejected`, the stable receipt and no file
bytes. `404` means no record in the current account namespace; `410
upload_expired` means a retained tombstone. This closes the crash window after
upload success but before the client receives the response/message receipt.

### 4.4 Desired resumable/background upload contract

The current backend snapshot does not define this contract and the current
client remains foreground-only. A future version SHOULD use this minimal state
machine:

| Operation | Required request | Required response |
| --- | --- | --- |
| `POST /files/uploads` | Bearer owner; `Idempotency-Key`; JSON `file_name`, `mime_type`, `byte_count`, `sha256`, `client_temp_id` | `201`; `upload_id`, `state=created`, `part_size`, `uploaded_bytes=0`, `created_at`, `expires_at`, `idempotency_expires_at` |
| `GET /files/uploads/{upload_id}` | Bearer owner | current state, authoritative `uploaded_bytes`, `byte_count`, `sha256`, `ETag`, expiry fields |
| `PATCH /files/uploads/{upload_id}` | scoped upload authorization; `Upload-Offset`, `Upload-Checksum`; `application/offset+octet-stream` body | `204`; next `Upload-Offset`, new `ETag` |
| `POST /files/uploads/{upload_id}/complete` | stable completion idempotency key and final checksum | `200/201`; same immutable upload receipt as foreground upload |
| `DELETE /files/uploads/{upload_id}` | Bearer owner; idempotent abort | `204` for first/duplicate abort; claimed upload returns `409 upload_already_claimed` |

Rules:

- a chunk with the expected offset/checksum is applied once; exact duplicate is
  success; wrong offset returns `409 upload_offset_conflict` with only
  `expected_offset`; wrong checksum returns `422 upload_checksum_mismatch`;
- `413 upload_too_large` MUST include a bounded numeric `max_bytes` and create
  no durable bytes;
- an upload session SHOULD survive at least 24 hours of inactivity, and the
  exact `expires_at` MUST be returned on every status/part response;
- background authorization MUST be scoped to one account/upload, byte range
  and expiry. If a short-lived upload capability is used, it MUST be sent in a
  header, never query/URL, and MUST be redacted from logs;
- `401` during background transfer MUST not silently bind the task to a newly
  selected account. Reauthorization requires the original account and upload;
- complete/abort/status are idempotent and MUST be safe after a lost response;
- the response MUST remain compatible with the opaque signed-media rules in
  [MEDIA_DOWNLOAD_PROTOCOL.md](MEDIA_DOWNLOAD_PROTOCOL.md).

## 5. Call start, delivery ACK and setup recovery

### 5.1 Client behavior already verified locally

- Every authenticated call REST request is bound to an immutable `AccountID`;
  a stale owner fails before transport after account switching.
- Cold PushKit `native-delivered`/`native-reject` remain unauthenticated
  one-time delivery-secret routes and cannot borrow an active account.
- Delivery acknowledgement has one call-owned in-flight operation, retries only
  normalized transport failures, at most three attempts with 250/500 ms delay,
  and stops on session replacement, terminal call, permanent server error or
  exhaustion.
- A transient WebRTC `disconnected` state does not end a call. After a two
  second grace period, only authoritative `/calls/{call_id}/setup` terminal
  state may end it; nonterminal state or transport failure preserves the call.

Local evidence: `NexusCallsTests` 73/73 and a generic unsigned iOS Simulator
Debug build completed successfully. Physical Android/iPhone/backend semantics
remain open.

These local guarantees do not make `/calls/start` idempotent. The currently
verified legacy `CallStartRequest` has no operation ID, so a lost response is
still a server-contract gap.

### 5.2 Proposed `/calls/start` operation identity

Add required `client_operation_id` (1...128 ASCII bytes) to `CallStartRequest`
and require `Idempotency-Key` to equal it.

```json
{
  "client_operation_id": "call-operation-fixture",
  "to_user_id": "peer-fixture",
  "chat_id": "chat-fixture",
  "call_type": "video",
  "offer_sdp": "<redacted>",
  "offer_type": "offer"
}
```

Backend MUST:

1. bind the operation to caller account/device session and a canonical digest
   of peer/chat/type/offer; raw SDP MUST not be retained in the idempotency
   diagnostic record;
2. create at most one `call_id`, ringing transition and callee push for the same
   operation;
3. return the same `call_id`, status and state version for an exact duplicate;
4. return `409 operation_id_reused_with_different_payload` for changed input;
5. retain the operation result for at least 7 days and at least as long as the
   corresponding call tombstone/history record;
6. return `client_operation_id`, `call_id`, `status`, `terminal`,
   `state_version`, `created_at`, `expires_at`, `idempotency_status` and
   privacy-safe `trace_id`.

The future client MUST generate and durably save the operation ID before local
offer/start transmission. Until both sides implement this field, automatic
uncertain retry of `/calls/start` MUST remain disabled.

### 5.3 Lost-response reconciliation

Add authenticated:

`GET /calls/operations/{client_operation_id}`

Responses:

- `200`: same bounded start result described above;
- `202 operation_still_processing` with `Retry-After`: operation exists but has
  no terminal start result yet;
- `404 operation_not_found`: no operation in this caller account namespace;
- `409 operation_payload_conflict`: retained terminal mismatch;
- `410 operation_expired`: tombstone remains but result is outside retention.

Once `call_id` is known, existing `GET /calls/{call_id}/setup` remains the
authoritative state reconciliation route. Operation lookup MUST never expose a
call started by another account, even if IDs collide.

### 5.4 Delivery ACK idempotency

`POST /calls/{call_id}/delivered` and
`POST /calls/{call_id}/native-delivered` MUST be idempotent:

- exact duplicate ACK returns `200`, not a second state transition;
- ACK records may advance delivery metadata only; they MUST never regress
  `status` or reactivate a terminal call;
- response SHOULD include `call_id`, `delivery_status=accepted|duplicate|
  terminal_noop`, authoritative `status`, `terminal`, `state_version` and
  `acknowledged_at`;
- authenticated ACK identity is `(call_id, callee account, device session,
  surface)`. Native ACK identity is `(call_id, one-time delivery-secret
  identity)`; the secret itself MUST never be echoed/logged;
- replay of an already consumed native secret with the same call/body MUST be
  a safe duplicate. Different call/body, expired or invalid secret MUST be
  terminal `403/410` without revealing which field matched;
- the ACK tombstone MUST survive at least through call terminal retention.

### 5.5 `/calls/{call_id}/setup` terminal semantics

Every setup response MUST include:

`call_id`, canonical `status`, explicit `terminal`, monotonic `state_version`,
`updated_at`, `expires_at`, participants and only the SDP/ICE fields authorized
for the caller and current phase.

`terminal` MUST equal membership in
`missed|canceled|declined|completed`. A terminal `state_version=N` can never be
followed by nonterminal version `>N`. Stale caches/proxies MUST be disabled with
`Cache-Control: private, no-store`; an optional `ETag` SHOULD represent
`state_version`.

A removed call SHOULD return a terminal tombstone (`410` plus status/version)
for at least 7 days, not an ambiguous `404` immediately after termination.
Setup, ringing, main WS, signaling WS and push MUST converge on the same status
and version. Terminal server truth always wins.

## 6. Entity-scoped realtime reconciliation and unknown events

Status: `CLIENT-SIDE VERIFIED — SERVER-SIDE PROPOSED/UNVERIFIED`.
This means only the native invalidation/checkpoint boundary below is locally
verified. Do not mark the end-to-end slice complete until the signed matrix
passes.

The native client now durably stores exact `messages(chatID)` reconciliation
scopes and a causal revision next to the applied cursor. A clear operation is
accepted only when both cursor and causal revision still match; re-requiring
the same scope at the same cursor therefore cannot be erased by an older REST
request. Broad message invalidation is converted to exact cached-chat work
only when the complete bounded chat set is known; otherwise the broad marker
remains durable. Neither path deletes timeline, drafts or attachment outbox.

Structurally safe unknown durable event names are committed once with
conservative known REST invalidations and payload-free quarantine evidence.
Malformed known events, unsafe identifiers, oversized inputs and account
mismatch remain fail-closed. Realtime receipts are bounded to 4096/account,
quarantine evidence to 64/account and pending scopes to 64 before safe broad
compaction.

Local evidence: realtime persistence 21/21, all `NexusPersistenceTests` 42/42,
`MainRealtimeSessionPolicyTests` 20/20, `NexusAppFeatureTests` 92/92 and
`NexusCallsTests` 73/73; `swift build` and a generic unsigned iOS Simulator
build pass. This does not prove the server event catalog, REST high-water
semantics, retention window or reconnect behavior.

Handoff 0035 already defines protocol v2 event IDs, account cursor, ACK, replay,
14-day default retention and reset. This section only specifies the missing
entity/catalog delta.

### 6.1 Reconciliation targets

Every durable state-changing event MUST add nonempty
`reconciliation_targets`:

```json
{
  "event": "message_edited",
  "event_schema_version": 1,
  "event_id": "event-fixture",
  "account_id": "account-fixture",
  "cursor": 1201,
  "sequence": 1201,
  "reconciliation_targets": [
    {"scope": "messages", "chat_id": "chat-fixture"},
    {"scope": "chats", "chat_id": "chat-fixture"}
  ]
}
```

Rules:

- `account_id` MUST equal the authenticated socket owner;
- each target has allowlisted `scope` and either exact entity fields or
  `all=true`; exact entity and `all=true` are mutually exclusive;
- `messages` MUST carry `chat_id` for entity events. Account-wide message
  invalidation MUST be explicit as `{"scope":"messages","all":true}`;
- `chats` SHOULD carry `chat_id` when known; `profile`, `sessions`, `settings`,
  `stories`, `gifs` and `stickers` follow their catalog schemas;
- IDs are bounded to 256 bytes and targets to 32 items; malformed or empty
  targets MUST never be published to the durable journal;
- clearing chat B reconciliation MUST never clear pending chat A;
- duplicate `event_id` has exactly the same cursor, event name, schema version
  and targets. Any mismatch is a server integrity incident.

Reconciliation REST responses SHOULD expose an account cursor high-water mark
as `X-Nexus-As-Of-Cursor` or an equivalent typed JSON field. The client may
clear a target only when the response covers its triggering cursor and its
local compare-and-swap generation has not changed. Server MUST define the
high-water semantics per endpoint in OpenAPI.

### 6.2 Versioned event catalog

The backend handoff MUST contain a machine-readable, SHA-256-pinned catalog.
For every event it MUST state:

- canonical name and `event_schema_version`;
- durable versus ephemeral classification;
- producer and authorized recipient/actor;
- required/optional payload fields and maximum sizes;
- reconciliation targets and REST endpoint(s);
- ordering, duplicate, replay and retention behavior;
- minimum/maximum supported client build and fallback for older clients;
- privacy/logging classification;
- terminal/malformed behavior and sanitized fixtures.

`connected` MUST advertise `event_catalog_version` and supported protocol
version. A catalog change MUST be deployed before the first event that uses it.
The exact catalog artifact MUST be retained for the replay window plus at least
30 days so a captured cursor/evidence bundle remains interpretable.

### 6.3 Unknown-event poison recovery

A future durable event MUST be safe for an older client without understanding
its payload:

1. it MUST include valid known `reconciliation_targets` that fully cover its
   state effect, and catalog fallback `invalidate_only`; or
2. it MUST be build-gated and not delivered to that client. The backend MAY
   issue a known `sync_required`/`replay_reset_required` instead.

For `invalidate_only`, the client may durably record bounded event name,
schema version, event ID, cursor and targets, enqueue REST reconciliation,
commit the cursor, then ACK. It MUST ignore the unknown payload as domain
state. This prevents an otherwise valid future event from replaying forever.

Unknown events without a valid fallback, malformed IDs/cursors/targets and
oversized payloads MUST NOT be treated as successfully applied. Backend MUST
alert on repeated unacknowledged cursor delivery, quarantine the producer
event and provide a documented recovery/reset procedure; it MUST NOT tell the
client to skip an arbitrary cursor. The staging matrix must inject one safe
unknown event and one malformed event.

## 7. E2EE capability, versions and fail-closed release gate

### 7.1 Explicit current status

- `CLIENT-SIDE VERIFIED`: ordinary messaging rejects plaintext fallback for a
  secret/active-E2EE conversation and `E2EEProtocolPolicy.clientBuildReady`
  remains hardcoded `false`.
- `SERVER-SIDE PROPOSED/UNVERIFIED`: routes and handoff schemas exist, but no
  authenticated staging runtime conformance, current capability/version
  evidence or signed device interoperability matrix has been supplied.
- `EXTERNAL BLOCKER`: independent security review, source/binary provenance and
  real Android-to-iPhone qualification.

E2EE MUST remain disabled in marketing, client readiness and server capability
until every row in section 10 is signed. There is no plaintext fallback.

### 7.2 Capability document

`GET /public/capabilities` MUST publish a versioned, cache-bounded E2EE object:

```json
{
  "secret_chats": {
    "enabled": false,
    "rollout_epoch": 0,
    "protocol": "nexus-e2ee-v1",
    "protocol_version": 1,
    "native_abi": 2,
    "algorithm": "vodozemac_olm_v1",
    "key_bundle_schema_version": 1,
    "envelope_schema_version": 1,
    "interop_vector_set": "android-ios-v2",
    "min_ios_build": 0,
    "min_android_build": 0,
    "updated_at": "2026-08-10T10:00:00Z"
  }
}
```

Values shown are contract identifiers, not authority to enable the feature.
Backend MUST reject a mismatched protocol/ABI/algorithm/schema with
`426 e2ee_protocol_unsupported`; the client MUST fail closed.

### 7.3 Key and envelope contract evidence

The next handoff MUST pin exact OpenAPI schemas and sanitized fixtures for:

- device identity, registration ID, signed prekey ID/public key/signature,
  one-time key IDs/public keys/signatures, bundle revision and creation/expiry;
- atomic claim identity, recipient device, claimed key IDs, replay behavior and
  empty/exhausted response;
- envelope/message ID, stable `client_temp_id`, sender/recipient device IDs,
  `envelope_type`, `sealed_payload`, `content_commitment`, protocol/schema
  versions, server timestamps and cursor;
- device revoke/tombstone, identity change, stale signed prekey, already-claimed
  OTK and fanout mismatch errors;
- retention values for bundle, claimed-key tombstone, device tombstone,
  ciphertext envelope, message deletion tombstone and idempotency journal.

The existing contract rule remains mandatory: same `client_temp_id` and exact
ciphertext fanout are duplicate success; changed fanout/TTL/recipient set is
`409 e2ee_idempotency_conflict`. The journal MUST be retained as long as the
encrypted message/tombstone and never less than 30 days.

Required errors include bounded machine codes for `403 subscription_required`,
`409` replay/fanout/identity conflict, `410` revoked/expired key or device,
`422` malformed/signature/schema input, `426` unsupported protocol, `429` with
`Retry-After`, and retryable `5xx`. No error may echo ciphertext, key bytes,
signature, plaintext or recipient inventory.

### 7.4 Cross-platform vectors and device matrix

The backend/security handoff MUST provide:

- SHA-256 and detached signature/attestation for both vector sets referenced by
  [E2EE evidence](../Security/E2EE_HANDOFF_EVIDENCE.md);
- exact Android commit/build/artifact hashes and exact native Swift commit,
  Rust source/lock/XCFramework/app hashes;
- byte-for-byte Android→iPhone and iPhone→Android first message, reply, ratchet,
  multi-device fanout, offline retry and restart results;
- negative results for tamper, wrong device, invalid signed key/OTK, replay,
  identity change, metadata mismatch, rollback and crypto erasure;
- proof that APNs/FCM `e2ee_wake` contains no chat/message/sender/plaintext/key
  metadata and triggers authenticated fetch/verify only.

Host tests that instantiate both parties through one Rust core do not satisfy
the physical cross-platform requirement.

## 8. WebRTC binary provenance package

Status: `EXTERNAL BLOCKER`.

The checked-in XCFramework license and full-tree hash detect byte drift. They
do not establish origin. Before calls can be release-qualified, the supplier/
release owner MUST provide one immutable provenance package containing:

1. upstream repository URL, exact 40-character source commit, release branch
   and tag/M-number; tag alone is insufficient;
2. every downstream patch as ordered diff plus SHA-256 and approval reference;
3. exact `depot_tools`/CIPD/dependency revisions or equivalent lock, GN args,
   build script/container image digest, Xcode/clang/SDK/macOS versions,
   deployment targets, architectures, codec/field-trial flags and strip steps;
4. SPDX 2.3 or CycloneDX 1.5 SBOM with component versions/hashes/licenses and
   vulnerability scan database timestamp/result;
5. per-source-package, per-slice binary, dSYM/BCSymbolMap if applicable,
   privacy manifest and final XCFramework full-tree SHA-256;
6. a detached signature and signer identity, or Sigstore/in-toto/SLSA
   attestation binding source, recipe, builder and output hashes;
7. two clean builds, including one independent builder, with identical
   normalized output hashes. Any permitted nondeterminism MUST be enumerated,
   stripped/normalized by reviewed tooling and independently explained;
8. signed license/security review and Android↔iPhone physical call matrix tied
   to the exact output hash.

Signature/SBOM/hash mismatch, unknown patch, unpinned dependency, unreviewed
critical/high vulnerability or irreproducible unexplained output is a release
stop. The existing artifact MUST not be silently replaced.

## 9. APNs and Figma credential incident closure

Status: `EXTERNAL BLOCKER`. Do not place credentials in this handoff.

### 9.1 APNs/FCM

The local ignored `.p8` copy was removed without reading its contents and
tracked private-key scanning is active. Provider-side revocation/rotation is
still unverified. Closure MUST include a sanitized, signed incident record:

- incident/reference ID, credential class and affected environment;
- old credential revoked/disabled timestamp in UTC and provider audit evidence;
- replacement-created timestamp and approved secret-manager reference only;
- environment owner and security owner signatures;
- scoped scans of current tree, Git history, CI artifacts/logs, handoff copies,
  backups and release archives with zero private-key/service-account hits;
- signed-device regular APNs/FCM and PushKit register/deliver/tap/background/
  revoke evidence using the replacement configuration;
- Firebase project/app authority and restricted client API-key review;
- rollback/revocation drill for the replacement.

The record MUST NOT contain `.p8` bytes, Firebase service-account JSON, token,
secret-manager value, APNs/FCM device token, bearer token or delivery secret.
Even credential prefixes/suffixes SHOULD be omitted; use the provider incident
reference and a non-secret internal asset record.

### 9.2 Figma

Any Figma PAT/OAuth credential that was pasted into chat, a handoff, shell
history, log or uncontrolled environment MUST be revoked. If continuing access
is required, create a least-privilege, expiring replacement through the
approved secret channel; otherwise revoke without replacement.

Closure evidence MUST record only incident/reference ID, credential class,
scope review, revoked UTC time, optional replacement secret-manager reference,
owner/security signatures and a sanitized exporter smoke result. It MUST not
contain the token, hash/prefix/suffix derived from the token, Authorization
header, cookie or signed asset URL.

The local exporter is verified to send credentials only to exact
`https://api.figma.com[:443]/v1`, refuse API redirects, strip credentials for
allowlisted HTTPS asset delivery, bound redirects/bytes/MIME and redact signed
URLs. See [exporter instructions](../../Tools/FigmaHandoffExporter/README_RU.md).
This tooling hardening does not revoke an external credential.

## 10. Signed staging acceptance matrix

### 10.1 Evidence header required for every run

Each completed row MUST be attached to one immutable run record containing:

- matrix ID and UTC start/end;
- staging environment ID (never credentials or raw host access secrets);
- backend commit, image digest, migration head, OpenAPI hash and event-catalog
  hash;
- iOS commit/build/archive hash, device model/iOS, Android/Web equivalents when
  applicable;
- sanitized fixture/trace IDs and artifact SHA-256;
- result and deviation/incident links;
- signatures/approvals from backend owner and iOS owner; Security MUST sign
  security/E2EE/credential/supply-chain rows, Release MUST sign rollout rows.

An unchecked box, chat acknowledgement or unsigned screenshot is not a pass.

### 10.2 Matrix

| ID | Scenario and expected result | Required evidence/signers | Current status |
| --- | --- | --- | --- |
| `NSB-PUSH-001` | Alert and silent duplicates carry the same owner/event/entity identity; one logical reconciliation, tap routes only after owner match | provider dispatch record + iOS trace; Backend/iOS | `SERVER OPEN` |
| `NSB-PUSH-002` | Missing/wrong `account_id`, ambiguous `user_id`, malformed/oversized IDs and unknown event create no route and no REST work | negative fixture suite; Backend/iOS/Security | `CLIENT LOCAL PASS; SERVER OPEN` |
| `NSB-PUSH-003` | Silent push performs authoritative REST, creates no navigation, returns `newData`; duplicate returns `noData`; server/timeout returns `failed` without cross-account effects | signed iPhone run; Backend/iOS | `SERVER/DEVICE OPEN` |
| `NSB-PUSH-004` | Alert/tap honors mute/membership/privacy and does not mark read before visibility | two-account/device run; Backend/iOS/Product | `OPEN` |
| `NSB-PUSH-005` | Provider invalid-token result removes only exact account/device binding; transient retry reuses `event_id` | sanitized provider/backend rows; Backend/Security | `OPEN` |
| `NSB-ATT-001` | Kill before upload, during upload, after upload response loss and before message response; same file/IDs resume and exactly one message/blob is committed | fault injection + DB/storage counts; Backend/iOS | `CLIENT LOCAL PASS; SERVER OPEN` |
| `NSB-ATT-002` | Same upload key/payload returns same receipt; same key/different bytes returns terminal conflict; other account learns nothing | API integration fixtures; Backend/Security | `OPEN` |
| `NSB-ATT-003` | Same `client_temp_id`/payload returns same message; changed chat/caption/asset conflicts; header/body mismatch mutates nothing | API integration fixtures; Backend | `OPEN` |
| `NSB-ATT-004` | Orphan is unclaimed then claimed atomically; GC respects 7-day minimum, never deletes claimed/in-flight bytes and deletes rejected malware bytes | clock/storage/transaction tests; Backend/Security | `OPEN` |
| `NSB-ATT-005` | Resume exact chunk after disconnect; duplicate chunk success; wrong offset/checksum, expiry, 413, 401/account switch and abort are fail-safe | background transfer suite; Backend/iOS/Security | `CONTRACT MISSING` |
| `NSB-CALL-001` | Lost `/calls/start` response reconciles by stable operation ID to exactly one `call_id`, ringing transition and push | fault injection + call DB/provider counts; Backend/iOS | `CONTRACT MISSING` |
| `NSB-CALL-002` | Same start operation/different peer/type/offer conflicts; cross-account operation lookup reveals nothing | API negative/security suite; Backend/Security | `CONTRACT MISSING` |
| `NSB-CALL-003` | Authenticated/native delivery ACK duplicates are 200 duplicate/no-op, secret replay cannot mutate another call, terminal state never regresses | REST + PushKit fixture/device run; Backend/iOS/Security | `CLIENT LOCAL PASS; SERVER OPEN` |
| `NSB-CALL-004` | WebRTC disconnect/reconnect, setup nonterminal/error and terminal setup produce one converged Android/iPhone/Web terminal state/version | signed physical matrix + backend record; Backend/iOS/Android/Web | `CLIENT LOCAL PASS; EXTERNAL OPEN` |
| `NSB-RT-001` | Chat A inactive and chat B active: B reconciliation cannot clear A; restart reconstructs both exact targets | durable DB/REST integration test; Backend/iOS | `CLIENT LOCAL PASS; SERVER OPEN` |
| `NSB-RT-002` | Duplicate/out-of-order/paged replay preserves cursor, exact targets and one ACK after commit | WS fixture + DB transaction evidence; Backend/iOS | `CLIENT LOCAL PASS; SERVER OPEN` |
| `NSB-RT-003` | Safe future unknown event with `invalidate_only` target advances once after durable invalidation; payload is not projected | catalog/WS fixture + DB evidence; Backend/iOS/Security | `CLIENT LOCAL PASS; SERVER OPEN` |
| `NSB-RT-004` | Unknown without fallback is build-gated/reset; client does not commit/ACK/skip a malformed or oversized event, while server alerts, quarantines its producer and supplies the documented reset | poison-event drill; Backend/iOS/SRE/Security | `CLIENT FAIL-CLOSED PASS; SERVER OPEN` |
| `NSB-RT-005` | Cursor outside retention/ahead performs scoped REST rebuild, preserves outbox/drafts and commits a safe baseline | 14-day boundary/reset drill; Backend/iOS | `CLIENT RESET PASS; SERVER OPEN` |
| `NSB-E2EE-001` | Capability mismatch/disabled state blocks UI/send; no `/messages` plaintext fallback | release and network trace; Backend/iOS/Security | `CLIENT FAIL-CLOSED PASS; SERVER OPEN` |
| `NSB-E2EE-002` | Signed vectors pass byte-for-byte Android→iPhone and iPhone→Android on real apps/artifacts | hashes, device evidence, signatures; Security/Backend/iOS/Android | `EXTERNAL BLOCKER` |
| `NSB-E2EE-003` | Restart/offline repeats identical ciphertext fanout/`client_temp_id`; changed fanout conflicts | fault-injection/network trace without content; Backend/iOS/Android/Security | `OPEN` |
| `NSB-E2EE-004` | Tamper, wrong device/key/signature, replay, identity change, rollback and metadata mismatch expose no plaintext and do not advance cursor/ratchet | negative device/vector suite; Security | `EXTERNAL BLOCKER` |
| `NSB-E2EE-005` | Logout/delete/account revoke crypto-erases client state and server device/tombstone behavior matches signed retention policy | device/server storage evidence; Backend/iOS/Security | `EXTERNAL BLOCKER` |
| `NSB-SUPPLY-001` | Provenance package binds exact WebRTC source/patches/recipe/SBOM/signature/output; independent clean rebuild matches normalized hashes | attestation/SBOM/build artifacts; Security/Release/Supplier | `EXTERNAL BLOCKER` |
| `NSB-SUPPLY-002` | Signature/hash/SBOM/CVE negative cases fail the release verifier and cannot replace checked-in artifact | CI negative run; Security/Release | `EXTERNAL BLOCKER` |
| `NSB-CRED-001` | Old APNs key provider-revoked, scans clean, replacement stored only in secret manager, regular/VoIP signed-device delivery works | sanitized incident record; Environment/Security/Release | `EXTERNAL BLOCKER` |
| `NSB-CRED-002` | Figma credential revoked/rotated as applicable; exporter smoke succeeds without credential/URL leakage | sanitized incident record and smoke hash; Design/Security | `EXTERNAL BLOCKER` |

### 10.3 Rollback and stop criteria

| Slice | Immediate stop/rollback trigger | Required safe state |
| --- | --- | --- |
| Push | wrong-account delivery/route, plaintext/secret in payload, duplicate mutation, provider project mismatch | stop affected dispatch type; disable silent routing if needed; keep authenticated REST as truth; revoke compromised token/key |
| Attachments | duplicate message/blob for same identity, cross-account receipt, claimed-blob GC, checksum/offset corruption | disable resumable/background and automatic uncertain retry; retain durable local outbox; use verified foreground/manual retry only |
| Calls | duplicate call from one start operation, terminal regression/divergence, cross-account call operation, delivery-secret leak/replay mutation | prevent new calls via rollout gate; reconcile/end active calls from server truth; revoke leaked capability; preserve redacted evidence |
| Realtime | cursor skip/data loss, target A cleared by B, unknown-event infinite replay, malformed event projected into state | stop WS projection/operations; retain cursor/outbox; use authenticated REST reconciliation and server-side event quarantine/reset |
| E2EE | any plaintext fallback, vector/tamper failure, key/cursor rollback, version mismatch accepted | keep client readiness false and server capability disabled; do not migrate/delete recoverable encrypted state outside approved response plan |
| WebRTC | provenance/signature/hash/SBOM failure, unexplained nonreproducibility, unreviewed critical/high CVE | block archive/release; retain last reviewed artifact; do not silently replace binary |
| Credentials | provider cannot prove revoke, any secret appears in repo/log/evidence, replacement authority mismatch | revoke/disable immediately; remove affected integration from release; rotate through approved secret manager and rescan |

No slice moves from `OPEN/PROPOSED/BLOCKER` to verified merely because the app
builds or a happy-path request returned `2xx`. Closure requires the exact signed
matrix row, versioned contract artifacts and negative/security evidence above.
