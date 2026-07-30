# Backend integration report

Snapshot: 2026-07-19. Client status updated: 2026-07-26. This is a
contract/code audit, not a live production smoke test.

## Coverage result

The supplied OpenAPI snapshot contains 147 paths. For the 49 Figma frames, the conservative whole-screen backend classification is:

| Backend readiness of complete frame | Count |
|---|---:|
| `VERIFIED` | 7 |
| `INCOMPLETE` | 3 |
| `UNKNOWN` | 3 |
| `MISSING` | 36 |

A screen becomes `MISSING` if even one visible server-owned action lacks a contract. This does not mean that its core chat/profile functionality is missing. See the exact [49-screen backend matrix](../backend/FIGMA_SCREEN_BACKEND_GAP_MATRIX.md).

## Verified production integrations

- Email send-code, verify-code, profile completion, refresh and logout.
- Push and VoIP token registration/removal.
- Sessions/devices, profile, QR, avatar history, privacy, blocked/report, app lock, notification settings and two-step account deletion.
- Chat list, personal chat resolution, archive/pin/mute/read/unread, core groups/channels/members/invites/join requests.
- Ordinary message history/send/edit/delete/forward/pin/reactions/search.
- Generic foreground upload, signed media URL refresh/download and Range/206 primitive.
- Basic stories lifecycle.
- 1:1 audio/video call REST, signaling WS, main-WS terminal reconciliation, CallKit/WebRTC adapters and history.
- Entitlement/catalog observation and E2EE transport primitives.

## Existing backend, incomplete client or policy integration

- QR login and 2FA.
- Contact device sync.
- Business tools, broadcasts, analytics and message requests.
- Story archive/viewers/reactions/news surfaces.
- Store verification/restore and checkout policy.
- Saved Messages settings route.
- Sticker pack catalog.
- Group-call room token.
- Several message-view/report, call recovery and realtime rich-event paths.

These are client integration gaps and are not duplicated in `BACKEND_GAPS_FINAL.md` as missing server work.

## Realtime

The main WebSocket uses `nexus.auth` plus the access token. The client persists
its replay cursor, event receipts and pending REST reconciliation scopes in
SQLite, applies cursor compare-and-swap, and ACKs an allowlisted event only
after durable commit. Replay reset rebuilds server-owned projections while
preserving drafts/outbox. Call signaling is a separate session socket with
`/calls/{id}/setup` recovery. Unknown events/scopes remain pending or fail
closed, and event payloads are not treated as authoritative domain state
without REST reconciliation. The complete backend event/version/retention
catalog is still unqualified.

## Mock policy

Production adapters use only verified contracts and return explicit unavailable/error states for missing capabilities. Bot and Gift fixtures are compiled for Debug/demo/test only; Release cannot silently return fixture success.

## Evidence

- [API_ENDPOINT_MATRIX.md](../backend/API_ENDPOINT_MATRIX.md)
- [BACKEND_CAPABILITY_MATRIX.md](../backend/BACKEND_CAPABILITY_MATRIX.md)
- [WEBSOCKET_EVENT_CATALOG.md](../backend/WEBSOCKET_EVENT_CATALOG.md)
- [BACKEND_GAPS_FINAL.md](BACKEND_GAPS_FINAL.md)
