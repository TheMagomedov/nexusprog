# Known limitations

Snapshot: 2026-07-19. Updated: 2026-08-31.

- Visual parity: 41 implemented and 8 partial frame states; 0 of 49 are PASS.
- The exact Figma variable collections/modes are absent from the export.
- Community images, avatars, backgrounds, GIFs, emoji/stickers and gifts are not cleared for shipping.
- Bot/Mini App and Gifts actions are production-unavailable by design until backend delivery.
- GIF/custom emoji and typed sticker send are not verified.
- Ordinary 2–4 item photo/GIF albums now have compact native rendering; mixed/protected/view-once albums remain deliberately fail-closed, while structured contact/location/poll/checklist sends and advanced media editing are incomplete.
- Upload/download are foreground-oriented; durable resumable transfer is absent.
- Main realtime now persists its client cursor, receipts and pending REST
  reconciliation scopes with cursor-CAS and replay-reset handling. The complete
  backend event/version/retention catalog and signed reconnect matrix remain
  unqualified; event bodies are still treated only as invalidation hints.
- General recurring scheduling is absent.
- Chat timeline uses SwiftUI `LazyVStack`; high-volume/120 Hz performance is unproven.
- The remaining partial frame set is the eight backend-gated Bot/Mini App states.
- QR/2FA, group calls, Saved Messages settings route, sticker catalog and some story/business features exist server-side but are not fully integrated.
- E2EE transport exists, but production release is disabled pending security/interoperability evidence.
- Call code exists, but physical Android↔iPhone and killed/background matrices are not complete.
- Protected account-scoped restoration now covers the last product tab, exact
  chat and a server/client message reading anchor with offline-first plus
  authoritative reconciliation. Search, sheets/overlays, composer state,
  general playback state and a full signed-device lifecycle matrix are not
  restored/qualified.
- Navigation codec/cache APIs enforce the shared 160-byte account-ID policy,
  but the SQLite v10 table's structural CHECK still allows up to 512 bytes.
  Raw/old 161...512-byte rows cannot activate through public APIs, yet may
  remain on disk until account purge or a dedicated schema migration.
- Auth has one complete 80-key RU/EN String Catalog and an exact guest/account
  locale session. Shell/chat/calls/settings/stories, plural/date formatting and
  a complete localization/RTL audit remain open.
- No final Instruments or complete accessibility acceptance report exists.
- Legacy baseline and downgrade path are not reproducible/qualified.
- Startup repair/migration stops after two complete ordered attempts. On
  repeated backing failure the state remains fail-closed/retryable and may
  require an explicit retry/relaunch; malformed or duplicate native account
  containers intentionally require recovery rather than broad deletion.
- OTP confirmation is locally generation-safe and accepted challenges are
  consumed, but a response lost after an unknown server commit remains
  ambiguous because the backend exposes no idempotency key or operation-status
  lookup for confirmation. Exact lost-ACK recovery requires that server
  contract.
- App-lock reads and mutations reject stale in-process responses, but the
  backend contract has no revision/ETag compare-and-swap. Truly concurrent
  changes from another device therefore cannot be serialized by this client.
- A signed remote feature kill switch is unavailable.
