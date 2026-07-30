# Backend gaps — final client snapshot

Snapshot: 2026-07-19. Client status updated: 2026-07-26.

This document contains only missing or unconfirmed **server capabilities**. A missing Swift screen or an existing endpoint that is not yet wired is not a backend gap.

| Priority | Capability | Status | Production client policy |
|---:|---|---|---|
| P0 | Bot identity/verification, activation/Start, command and action schemas, reply keyboard, secure web/Mini App launch session | `MISSING` | eight Figma states remain backend-gated; do not infer bot identity or send `/start` as text |
| P0 | Gift catalog, recipient/self inventories, ownership/provenance, send/manage and atomic crafting quote/commit | `MISSING` | seven native states show explicit unavailable; no fake price/inventory/success |
| P0 | Wallet/Stars balance, ledger and authorized operations | `MISSING` | do not treat billing entitlements as currency |
| P1 | Configurable chat-folder CRUD, ordering, include/exclude/membership rules and multi-device sync | `MISSING` | fixed client filters only; Add to Folder fails closed |
| P1 | Typed contact/location/live-location/poll/checklist send and receive schemas | `UNKNOWN` | bounded receive rendering may exist; typed creation stays unavailable |
| P1 | Channel comments/thread identity, access, pagination and realtime semantics | `UNKNOWN` | channel preview works; comments remain explicitly unavailable |
| P1 | GIF discovery/send and custom/animated emoji catalog/status/expiry | `MISSING` | Unicode emoji stays client-only; GIF/custom emoji actions disabled |
| P1 | Typed sticker message attachment/send receipt | `UNKNOWN` | existing sticker catalog does not prove message fields; do not guess IDs |
| P1 | Universal upload idempotency and resumable init/chunk/commit/abort protocol | `MISSING` | uncertain retry is not declared safe; foreground upload only |
| P1 | Durable download resume semantics: ETag/version, Range renewal and partial-file ownership | `UNKNOWN` | no durable partial resume guarantee |
| P1 | Complete main-WebSocket event/version/retention/session-revocation catalog | `UNKNOWN` | client cursor/receipts/pending-scope CAS and replay reset are durable; payload stays REST invalidation-only until the full server catalog and signed reconnect matrix are authoritative |
| P2 | General future/recurring personal-message scheduler with exact-once execution | `MISSING` | channel scheduled-post routes are not a general scheduler |
| P2 | Dedicated staging environment contract and sanitized seeded test matrix | `UNKNOWN` | do not substitute a raw production IP or production credentials |

## Not backend gaps

The server already exposes QR login, 2FA, Saved Messages, sticker packs, group-call room tokens, story archive/viewers, billing verification and E2EE transport. Their remaining work is client integration, product policy, security qualification or release gating.

Local drafts/cache, Unicode emoji picker, media playback, share sheet, visual composer state and standard iOS controls are client-owned.

## Detailed specifications already available

- [bot_conversations.md](../backend/gaps/bot_conversations.md)
- [gifts.md](../backend/gaps/gifts.md)
- [FIGMA_SCREEN_BACKEND_GAP_MATRIX.md](../backend/FIGMA_SCREEN_BACKEND_GAP_MATRIX.md)

The remaining gaps need the same level of versioned request/response/error/event/idempotency detail before their Release adapters are enabled.
