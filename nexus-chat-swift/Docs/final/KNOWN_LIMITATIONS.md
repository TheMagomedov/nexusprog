# Known limitations

Snapshot: 2026-07-19. Updated: 2026-07-26.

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
- Comprehensive navigation/scroll/playback state restoration is unproven.
- Russian and English coverage exists in parts; a complete String Catalog/localization/RTL audit is not proven.
- No final Instruments or complete accessibility acceptance report exists.
- Legacy baseline and downgrade path are not reproducible/qualified.
- A signed remote feature kill switch is unavailable.
