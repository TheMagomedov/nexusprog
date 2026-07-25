# Backend implementation plan

Snapshot: 2026-07-19.

## Delivery rule

The iOS team needs versioned contracts and sanitized fixtures, not backend source code, production dumps, private keys or bearer tokens. New client adapters must be generated or implemented only from an accepted contract revision.

## Phase 0 — contract baseline

Deliver as one immutable, checksummed handoff:

1. Versioned OpenAPI document with exact nullable/required fields, enums, auth scopes, response schemas and error bodies.
2. Versioned WebSocket/AsyncAPI-style catalog for main realtime, calls and new feature events, including sequence/version, deduplication, reconnect and reconciliation rules.
3. A common error envelope and status-code matrix covering validation, auth, authorization, conflict, expiry, idempotency replay, rate limit and unavailable states.
4. Pagination/cursor/version conventions and stable-ID guarantees.
5. Sanitized deterministic fixtures for success, empty, pagination, conflict, expired, forbidden, rate-limited, duplicate and out-of-order cases.
6. Redacted environment manifest containing public staging origins and build/version requirements only.

Acceptance: the artifact validates in CI, contains no secrets or personal data, and every schema referenced by a path/event resolves.

## Phase 1 — highest Figma impact

### Bots and Mini Apps — eight frames

Implement the contract in [bot_conversations.md](../backend/gaps/bot_conversations.md): authoritative bot discriminator and verification, activation state, idempotent Start, typed commands/actions/reply keyboard, origin-bound short-lived Mini App session, host allowlist, permissions, revocation, reconciliation and audit-safe errors.

Acceptance: no username/avatar/URL heuristic is required; a replayed Start is idempotent; launch credentials are scoped, short lived and absent from URL/logs; terminal/revocation events reconcile on multiple devices.

### Gifts, Wallet and Stars — seven gift frames plus Settings/Composer dependencies

Implement the catalog/inventory/send/manage/crafting contract in [gifts.md](../backend/gaps/gifts.md), plus a server-authoritative balance/ledger. Crafting must use quote then atomic idempotent commit, preserve ownership/provenance and handle partial/stale inventory conflicts without partial mutation.

Acceptance: inventory, supply, prices, entitlement and balance are server-owned; duplicate commit returns the original receipt; concurrent ownership change fails deterministically.

## Phase 2 — messaging completeness

1. Custom chat-folder CRUD/order/membership and multi-device events.
2. Typed contact, location/live-location, poll and checklist message schemas.
3. Typed sticker attachment and receipt using the existing catalog.
4. GIF/custom emoji discovery, licensed asset references, entitlement/status/expiry and typed send references.
5. Channel comments/thread semantics where a frame exposes them.

Acceptance: stable client idempotency keys, version conflict semantics, pagination, authorization, moderation/protected-content rules and sanitized round-trip fixtures exist for every type.

## Phase 3 — reliability infrastructure

1. Universal upload idempotency.
2. Resumable upload init/chunk/commit/abort and signed-URL renewal.
3. Durable download Range/ETag/version rules.
4. Persistent realtime replay cursor or a formally specified REST reconciliation boundary.
5. General scheduled/recurring message worker with time-zone/DST and exact-once receipt semantics.

Acceptance: crash/reconnect/network-switch tests cannot duplicate a send, lose a committed operation or attach a transfer to the wrong account/message.

## Integration sequence

For each accepted capability: update the contract snapshot, add decoder/encoder and malformed-fixture tests, implement the production adapter, keep Debug mock isolated, run staging contract tests, enable a local feature flag, perform multi-device reconciliation tests, then remove the production unavailable state only after the acceptance matrix passes.

## Explicit exclusions

Do not send or request backend source archives, `.env`, production database dumps, APNs keys, service-account JSON, signing material, user content, access/refresh tokens or Mini App secrets. Test credentials must be provisioned through an approved secret manager or operator workflow outside chat and source control.
