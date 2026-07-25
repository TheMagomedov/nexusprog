# WebSocket event catalog

## Main realtime socket

- URL: `wss://api.nexus-corp.ru/ws/?build=<build>&version=<version>&platform=ios`.
- Auth subprotocols: `nexus.auth`, then access token. Token must not be logged.
- Server can emit durable events before `connected`.
- `event_id` receives `client_ack`; ACK is not a persistent replay cursor.
- `sync_required.scope` triggers REST reconciliation for `profile`, `chats`, `unread`, `sessions`, `settings`.
- Application ping/pong and reconnect backoff are implemented.

| Direction/events | Swift behavior | Статус |
|---|---|---|
| S→C `connected`, `sync_required`, `ping`, `pong` | connection/reconciliation/heartbeat | EXISTS_AND_VERIFIED |
| S→C `message`, `message_sent`, delivered/edit/delete/reaction/read | bounded invalidation hints; authoritative data reloaded over REST | EXISTS_AND_VERIFIED |
| S→C chat/member mutation events | mapped to chat invalidation | EXISTS_AND_VERIFIED |
| S→C `session_revoked`, close 4001 | terminates/reconciles session | EXISTS_AND_VERIFIED |
| S→C user/story mutations | mapped to scoped invalidation | EXISTS_AND_VERIFIED |
| C→S `client_ack`, `ping`, `pong` | implemented | EXISTS_AND_VERIFIED |
| C→S message/edit/delete/typing/read/reaction/forward/pin | server contract exists; current messaging adapter primarily uses REST | EXISTS_BUT_INCOMPLETE |
| S→C `typing`, `e2ee_envelope_available`, `error` rich handling | contract exists; end-to-end UI/state handling not confirmed | EXISTS_BUT_INCOMPLETE |
| close 4006 `update_required` | reconnect stop is defined; complete update UI not confirmed | EXISTS_BUT_INCOMPLETE |

Unknown event names are ignored safely; payload content is not applied as authoritative domain state.

## Call signaling socket

- URL: `wss://api.nexus-corp.ru/api/calls/signal?build=<build>&version=<version>&platform=ios`.
- Same auth subprotocols; one socket per user session.
- No `event_id/client_ack`; recovery uses `/calls/ringing` and `/calls/{id}/setup`.

| Direction/events | Swift behavior | Статус |
|---|---|---|
| C↔S `offer`, `answer`, `ice` | typed payloads; SDP/ICE limits; redacted diagnostics | EXISTS_AND_VERIFIED |
| C↔S `reject`, `hangup`, `ping`, `pong` | typed terminal/heartbeat handling | EXISTS_AND_VERIFIED |
| S→C `incoming_call`, `call_handled_elsewhere` | dedupe by `call_id`, CallKit/reducer flow | EXISTS_AND_VERIFIED |
| Terminal status/mirrored call events on main WS | unified call reducer | EXISTS_AND_VERIFIED |
| `camera_state`, `user_unavailable`, `group_call_started` | server events exist; complete native handling not confirmed | EXISTS_BUT_INCOMPLETE |

Ordering rule: server terminal state wins; WS events can duplicate and arrive out of order across sockets.
