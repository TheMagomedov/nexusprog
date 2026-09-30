# Realtime and System Event Catalog

Status: `CLIENT-DERIVED / SERVER SEMANTICS UNVERIFIED`  
Snapshot: 2026-07-15  
Legacy source: `../../../nexus-chat-flutter`

## Scope and confidence

This catalog covers the ordinary Nexus WebSocket, the separate call-signaling
socket, remote notifications, and durable iOS-originated events. The backend is
not in the repository and no authoritative event schema or replay fixture set
was supplied.

- `WIRED`: consumed or emitted by the integrated legacy application.
- `MODULE`: reducer/module exists, but server deployment is unproven.
- `DESIGN`: named only in architecture/backend handoff documentation.

## Ordinary WebSocket connection contract

- URL: `wss://api.nexus-corp.ru/ws/`, with `build`, `version`, and `platform`
  query parameters.
- Authentication: `Sec-WebSocket-Protocol` values are currently
  `nexus.auth` followed by the access token. Changing this requires coordinated
  backend rollout; never log the negotiated protocol list.
- Connect timeout: 10 seconds. The client refreshes a JWT near expiry and
  attempts auth recovery once.
- Transport ping interval: 20 seconds. JSON ping interval: 25 seconds. Pong
  timeout: 55 seconds.
- Reconnect: at most 20 attempts, with capped delay of 60 seconds.
- Accepted frames: UTF-8 JSON object, array of objects, or JSON string
  `ping`/`pong`.
- Event discriminator aliases: `event`, then `type`, then `action`.
- Server events carrying `event_id` receive a `client_ack`, except
  `client_ack` and `pong`.
- The current client persists up to 200 eligible outgoing events in an
  account-scoped SharedPreferences queue. That implementation can expose message
  content in plaintext and must not be copied as-is.

The server delivery model appears at-least-once, but replay window, ordering,
ack retention, and resume cursor are `UNKNOWN`. Swift must use a durable,
account-scoped reducer keyed by stable `event_id` plus entity version/sequence;
an in-memory set is insufficient.

## Canonicalization aliases retained for compatibility

| Canonical event | Accepted legacy aliases |
|---|---|
| `message` | `new_message`, `msg`, `chat_message`, `message_new`, `incoming_message`, `receive_message` |
| `message_sent` | `message_confirmed`, `msg_sent`, `send_ack`, `ack` |
| `read` | `message_read`, `msg_read`, `read_receipt`, `seen` |
| `message_edited` | `message_updated`, `msg_edited`, `edit_message` |
| `message_deleted` | `message_removed`, `msg_deleted`, `delete_message`, `remove_message` |
| `message_delivered` | `msg_delivered`, `delivery_receipt` |
| `typing` | `user_typing`, `is_typing`, `typing_indicator`, `start_typing` |
| `online_status` | `status`, `user_status`, `presence`, `online`, `user_online` |
| `reaction` | `add_reaction`, `remove_reaction`, `emoji_reaction` |
| `incoming_call` | `incomingcall`, `incoming_call_event`, `call_incoming`, `call_invite`, `call_invitation`, `call_request`, `call_started`, `call_ringing`, `call_offer`, `offer`, `sdp_offer`, `session_offer`, `offer_sdp`, `webrtc_offer` |
| `answer` | `call_answer`, `answer_sdp`, `webrtc_answer` |
| `ice` | `candidate`, `icecandidate`, `ice_candidate`, `webrtc_ice` |
| `reject` | `call_reject`, `call_declined`, `call_rejected`, `rejected`, `decline`, `declined` |
| `hangup` | `call_hangup`, `call_end`, `call_ended`, `ended`, `leave` |
| `pong` | `heartbeat`, `keep_alive`, `ping_ack`, `pong` |

`message_delivered` intentionally remains canonical; the legacy UI listens for
that exact name. Alias support belongs in one decoder with fixture tests and
telemetry, not throughout reducers.

## Client-to-server ordinary events

| Event | Required/observed fields | Queue policy | Status |
|---|---|---|---|
| `ping` | `ts` | never durable | `WIRED` |
| `pong` | echoed/new `ts` | never durable | `WIRED` |
| `client_ack` | `event_id`, `source_event` | never durable | `WIRED` |
| `message` | `chat_id`, `text`; optional `reply_to`, `temp_id`, `client_temp_id` | durable; dedupe by chat/temp ID | `WIRED` |
| `typing` | `chat_id`, `is_typing` | ephemeral/coalesced | `WIRED` |
| `read` | `chat_id`, `message_id` | durable/coalesced by message | `WIRED` |
| `message_edit` | `message_id`, `text` | durable/coalesced | `WIRED` |
| `message_delete` | `chat_id`, `message_id`, `for` (`me`/`all`) | durable/coalesced | `WIRED` |
| `reaction` | `chat_id`, `message_id`, `emoji`, `remove`, `action` | durable/coalesced | `WIRED` |
| `forward` | `message_id`, `to_chat_id` | durable/idempotent | `WIRED` |
| `message_pin`, `message_unpin` | `chat_id`, `message_id` | durable/coalesced | `WIRED` |
| `get_online_status` | `user_id` | request-only | `WIRED` |

The native rewrite should prefer REST or a versioned command envelope for
durable mutations unless the backend confirms WebSocket idempotency. Every
durable command needs a stable operation ID; text must be encrypted at rest if
queued and excluded from logs/crash payloads.

## Integrated incoming chat and presence events

| Event | Consumer intent | Minimum identity/version requirement | Status |
|---|---|---|---|
| `sync_required` | Force bounded reconciliation | account + cursor/reason | `WIRED` |
| `message` | Insert/update message | chat ID, message ID or stable client ID | `WIRED` |
| `message_sent` | Resolve optimistic send | stable client ID and server message ID | `WIRED` |
| `message_delivered` | Delivery state | chat/message identity | `WIRED` |
| `read`, `chat_read` | Read state/cursor | chat, actor, monotonic sequence/time | `WIRED` |
| `message_read_summary_updated` | Aggregate read state | chat/message + version | `MODULE` |
| `group_read_receipt_added` | Participant receipt | chat/message/user + sequence/time | `MODULE` |
| `message_edited` | Replace revision | chat/message + monotonic revision | `WIRED` |
| `message_deleted` | Tombstone/remove | chat/message + monotonic revision | `WIRED` |
| `message_pinned`, `message_unpinned` | Pin state | chat/message + version | `WIRED` |
| `reaction`, `reaction_update` | Reaction aggregate/user state | chat/message + version | `WIRED` |
| `typing` | Ephemeral presence | chat/user + expiry | `WIRED` |
| `online_status` | Presence | user + server time/expiry | `WIRED` |
| `kicked` | Session replaced/revoked | session/account reason | `WIRED` |
| `error` | Command/stream failure | stable code + correlated operation ID | `WIRED` |

The legacy global dedupe currently covers only `message` and `message_sent` and
uses `id`, while ack uses `event_id`. Swift must not repeat that split: dedupe
all durable server events by `event_id`, then reject stale entity revisions.

## Replies and thread events

| Event | Status |
|---|---|
| `thread_reply_added`, `thread_reply_edited`, `thread_reply_deleted` | `MODULE/DESIGN` |
| `thread_summary_updated` | `MODULE/DESIGN` |
| `thread_read_updated` | `MODULE/DESIGN` |
| `thread_following_updated` | `MODULE/DESIGN` |
| `thread_notification_updated` | `MODULE/DESIGN` |

Required fields should include `event_id`, `account_id`, `chat_id`, thread root,
affected message ID, monotonic version/sequence, and server timestamp. Exact
envelopes are `UNKNOWN` and block activation.

## Scheduled-message events

The scheduling reducer recognizes:

- `scheduled_message_created`
- `scheduled_message_updated`
- `scheduled_message_paused`
- `scheduled_message_resumed`
- `scheduled_message_completed`
- `scheduled_message_failed`
- `scheduled_message_deleted`
- `scheduled_message_cancelled`
- `scheduled_occurrence_sent`
- `scheduled_occurrence_failed`

Status: `MODULE`. Each schedule event must carry account ownership, schedule ID,
monotonic version, server timestamp, and a stable event ID. Occurrence events
also need occurrence ID and resulting message ID/error. Late events must not
resurrect a deleted or newer schedule.

## Notification-policy events

| Event | Purpose | Status |
|---|---|---|
| `notification_policy_updated` | Update per-chat mute/notification policy | `MODULE` |
| `notification_policy_expired` | Expire temporary policy | `MODULE` |
| `global_notification_policy_updated` | Invalidate/refetch global policy | `MODULE` |

Notification settings are security/privacy state: apply by account and version,
never infer an unmute from local wall-clock time alone, and reconcile after
resume.

## One-time, ephemeral, media, and document events

| Event | Intended effect | Status |
|---|---|---|
| `one_time_note_available` | Make protected note claimable | `MODULE` |
| `one_time_note_claimed` | Lock to authorized device/session | `MODULE` |
| `one_time_note_playback_started` | Start authoritative lease deadline | `MODULE` |
| `one_time_note_consumed` | Purge key/plaintext and close playback/PiP | `MODULE` |
| `one_time_note_deleted` | Purge/tombstone | `MODULE` |
| `ephemeral_media_available` | Safe protected placeholder/claim state | `DESIGN` |
| `ephemeral_media_lease_conflict` | Deny second viewer/device | `DESIGN` |
| `ephemeral_media_view_started` | Start server lease | `DESIGN` |
| `ephemeral_media_consumed`, `ephemeral_media_expired`, `ephemeral_media_revoked` | Immediate purge/tombstone | `DESIGN` |
| `ephemeral_media_security_event` | Account-scoped security signal | `DESIGN` |
| `message_asset_replaced` | Switch to newer authorized immutable asset revision | `MODULE` |
| `media_access_revoked` | Stop playback/PiP/download and purge | `MODULE` |
| `document_asset_revoked` | Purge document cache and deny refresh | `MODULE/DESIGN` |
| `browser_bookmark_updated` | Versioned bookmark state without sensitive URL query | `DESIGN` |

Protected events require fail-closed handling. An unknown/newer protected-media
version renders a generic unavailable placeholder; it must never expose a URL,
caption, key, thumbnail, quote text, notification preview, or cached frame.

## Call signaling socket

Call signaling uses a separate URL and lifecycle from the ordinary socket.
Observed events are:

| Direction | Events | Status |
|---|---|---|
| both | `ping`, `pong`, `offer`, `answer`, `ice` | `WIRED` |
| incoming | `incoming_call`, `call_handled_elsewhere`, `session_revoked`, `user_unavailable`, `error` | `WIRED` |
| outgoing | `reject`, `hangup` | `WIRED` |

The code accepts many call aliases listed above and mixes REST fallbacks with
socket signaling. Backend ownership of WebRTC versus LiveKit/group-room flows,
SDP/ICE envelope schemas, glare policy, reconnection, and multi-device call
arbitration remains `UNKNOWN`.

## Remote notification and native iOS event sources

These are not ordinary WebSocket events but must enter the same typed routing
and idempotency boundary:

- regular FCM notification/data payload and notification tap;
- PushKit VoIP payload, transformed to canonical `incoming_call` data;
- CallKit answer/end actions using durable protocol version 2 and stable
  `event_id`/`call_id`/`action`;
- background upload events: `progress`, `stage`, `completed`, `failed`,
  `cancelled`;
- capture events: `screenshot`, `capture_changed`, `mirroring_started`;
- one-time native playback events: `remaining`, `completed`, `interrupted`,
  `backgrounded`.

Push payloads are untrusted input. Validate type, account, IDs, URL/deep-link
allowlist, and version before navigation or network mutation. Never render
protected text or signed URLs in the system notification. A Notification
Service Extension does not currently exist, so redaction must be correct before
the backend sends the alert.

The native regular-push ownership contract is now fail closed: canonical
backend payloads carry recipient `account_id`, stable `event_id`, allowlisted
`event`, and the relevant bounded entity identifiers. The parser retains the
shipped `accountId`/`eventId` camelCase aliases, but does not treat ambiguous
`user_id` as the recipient. A silent delivery can reconcile only when the
claimed owner equals both the immutable authenticated-session generation and
the exact active credential generation before and after the REST read.

## Swift event-envelope requirement

The server schema is still required, but the native domain should converge on a
single envelope similar to:

```text
eventID, accountID, name, entityID, entityVersion/sequence,
serverTimestamp, correlationID, payloadVersion, payload
```

Processing order:

1. Decode and size-limit without logging raw payload.
2. Authenticate account/session context and validate required identifiers.
3. Canonicalize a documented legacy alias.
4. Persist `event_id` and envelope transactionally with the affected entity.
5. Reject duplicates and stale versions; detect gaps.
6. Apply reducer state and enqueue bounded reconciliation if a gap exists.
7. Ack only according to the backend's agreed durability semantics.
8. Publish a typed UI delta on the correct account scope.

## Missing backend decisions and acceptance fixtures

Production realtime is blocked until backend supplies:

- canonical event names, payload schemas, and payload-version policy;
- delivery guarantee, ordering scope, replay window, resume cursor, and ack
  retention semantics;
- entity revision/sequence rules and deletion tombstones;
- maximum frame/batch size, compression, rate limits, and heartbeat ownership;
- idempotency/correlation rules for client commands;
- account switching, session revocation, and multi-device conflict behavior;
- sanitized golden frames for every canonical event, accepted alias, malformed
  event, duplicate, out-of-order event, gap, and reconnect replay.

Required tests include decoder fixtures, reducer property tests, duplicate and
out-of-order replay, crash between persistence and ack, account switch during
reconnect, push-plus-WebSocket duplication, CallKit cold start, and protected
media revocation while visible or in PiP.
