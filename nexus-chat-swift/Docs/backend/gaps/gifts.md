# Backend gap: Nexus Gifts, ownership and crafting

Status: `MISSING` / no verified REST, WebSocket, database or economy contract.

This document is a proposed contract for the backend team. Endpoint names below
are not treated as existing by the iOS client. The production adapter must remain
disabled until an OpenAPI schema and staging responses confirm the final paths,
fields, status codes and events.

## 1. Feature and user stories

Users can view gifts on permitted profiles, inspect provenance and collectible
traits, send or buy a gift, manage an owned gift, and combine up to four owned
craftable gifts into a server-authoritative result.

## 2. Client already implemented

Seven Figma states, typed models, accessibility, interaction state machine,
idempotency inputs, deterministic Debug fixtures and an explicit production
unavailable state exist in `NexusProfile/NexusGifts.swift`.

## 3. Missing capabilities

- profile gift inventory with cursor pagination and visibility rules;
- authoritative gift details, ownership and provenance;
- gift catalogue/pricing and balance validation;
- send, buy, transfer, wear/unwear, sell/cancel-sale and profile visibility;
- craft quote, probability disclosure and atomic craft execution;
- asset metadata for licensed Nexus gift art;
- realtime inventory/economy updates and push notifications.

## 4. Authentication and authorization

Use the normal Nexus bearer access token. Every mutation must derive the actor
from the token, never from a client `owner_id`. The server must enforce ownership,
recipient eligibility, blocks/privacy, gift transferability, sale locks, craft
eligibility and account/economy restrictions inside one transaction.

## 5. Required operations (final paths to be confirmed by backend)

1. List visible gifts for a profile: owner/profile ID, filter, limit, cursor.
2. Fetch one gift by stable ID.
3. Fetch sendable catalogue offers and current server price.
4. Send/purchase gift for a recipient.
5. Transfer an owned gift.
6. Wear or unwear a collectible.
7. Create/cancel a sale listing.
8. Change profile visibility.
9. Quote a craft from one to four gift IDs.
10. Commit a previously quoted craft.

Suggested REST shape, pending confirmation:

| Method | Proposed path | Purpose |
|---|---|---|
| `GET` | `/api/gifts/profiles/{profile_id}` | paginated visible inventory |
| `GET` | `/api/gifts/{gift_id}` | details and current version |
| `GET` | `/api/gifts/catalog` | offers/prices/availability |
| `POST` | `/api/gifts/send` | atomic purchase/send |
| `POST` | `/api/gifts/{gift_id}/transfer` | ownership transfer |
| `POST` | `/api/gifts/{gift_id}/wear` | wear/unwear state |
| `POST` | `/api/gifts/{gift_id}/sale` | create/cancel listing |
| `PATCH` | `/api/gifts/{gift_id}/visibility` | profile visibility |
| `POST` | `/api/gifts/craft/quote` | signed, expiring craft plan |
| `POST` | `/api/gifts/craft/commit` | atomic destructive commit |

## 6. Required wire schemas

All identifiers are opaque strings. Dates are RFC 3339 UTC. Money is an integer
minor-unit amount plus ISO currency; stars/credits are integer ledger units.

`Gift` must include:

- `id`, `version`, `kind`, `title`, optional `subtitle`;
- `owner { id, display_name, avatar_url }`;
- optional `sender { id, display_name, avatar_url }` and `sent_at`;
- `visual { asset_id, thumbnail_url, detail_url, dominant_colors }`;
- `star_value`, optional `money_value { minor_units, currency }`;
- optional `serial_number`, `issued_count`, `total_supply`;
- `traits [{ id, title, value, rarity_basis_points }]`;
- `is_visible_on_profile`, `is_on_sale`;
- permissions `can_transfer`, `can_wear`, `can_sell`, `can_craft`;
- optional `note`, `created_at`, `updated_at`.

List response:

```json
{
  "owner": { "id": "opaque", "display_name": "Nexus user" },
  "ownership": "current_user",
  "items": [],
  "next_cursor": null,
  "server_time": "2026-07-19T00:00:00Z"
}
```

Mutation requests require `Idempotency-Key` and, for an existing gift,
`expected_version`. Successful responses return the updated `Gift`, a stable
`operation_id`, ledger result where applicable, and the new version.

Craft quote must include:

- `plan_id`, `expires_at`, ordered `selected_gift_ids`;
- `success_basis_points` in `0...10000`;
- possible outcomes with probability basis points;
- result title/model and optional next serial;
- fee/currency, irreversible-loss warning and a server signature.

Craft commit accepts only `plan_id`, `Idempotency-Key` and the expected inventory
version. It returns the result gift or a terminal failure result. Retrying the
same key must return the identical result and must never burn inputs twice.

## 7. Error schema

Use the Nexus standard error envelope with stable codes. Required codes:

- `gift_not_found`, `gift_not_visible`, `gift_not_owned`;
- `gift_transfer_forbidden`, `gift_recipient_forbidden`;
- `gift_locked`, `gift_already_sold`, `gift_version_conflict`;
- `insufficient_balance`, `offer_expired`;
- `craft_invalid_selection`, `craft_quote_expired`;
- `craft_inventory_changed`, `craft_already_committed`;
- `rate_limited` with `retry_after_seconds`.

HTTP mapping must be documented in OpenAPI (`400/401/403/404/409/410/422/429`).

## 8. Pagination and ordering

Opaque cursors only. Define stable ordering (recommended `received_at DESC, id`),
maximum page size, filter semantics and cursor lifetime. Mutations between pages
must not duplicate or permanently omit inventory entries.

## 9. Storage and transactions

Required logical records:

- immutable gift definition/model and licensed asset versions;
- gift instance with owner, version, visibility, state and serial;
- append-only ownership/provenance history;
- append-only economy ledger;
- sale/listing lock;
- craft quote with expiry and signature;
- idempotency result keyed by actor, operation and request key.

Indexes are required for owner+visibility+ordering, serial uniqueness,
definition/model, active listing, craft expiry and idempotency key. Send,
transfer, sale and craft operations must use transactional row/version locks.

## 10. Realtime and push (names to be confirmed)

The backend must document sequenced, replay-safe events for gift creation/update,
ownership transfer, profile visibility, sale state, wear state, inventory
replacement and craft result. Each event needs `event_id`, account/user target,
gift ID, version, sequence and timestamp. Push must contain only opaque IDs and a
safe localized category; no private note or financial detail on lock screen.

## 11. Media and licensing

Backend returns only Nexus-owned/licensed assets through HTTPS CDN URLs with
declared pixel size, MIME type, checksum and version. Community UI Kit gift art
must not be distributed. Signed URLs must be refreshable without changing the
gift ID; logs must redact signatures.

## 12. Privacy, security and abuse controls

- respect profile-gift visibility, blocks and recipient privacy;
- sanitize gift notes and cap Unicode scalar/byte length;
- never trust client prices, probabilities, ownership or serials;
- provide audit logs for every ownership/economy mutation;
- rate-limit reads by actor/IP and mutations by actor/recipient;
- protect against replay, double-spend, enumeration and timing leaks;
- define account deletion/export behavior and regulatory retention.

## 13. Observability

Metrics: operation count/latency/result code, idempotent replay count, conflicts,
ledger reconciliation failures, craft quote expiry, double-spend prevention and
realtime lag. Logs use operation/gift IDs, never bearer tokens, notes, signed URLs
or full personal data.

## 14. Migration and versioning

Expose a versioned contract and capability flag. If legacy gifts exist, provide
an idempotent backfill preserving owner, provenance and serial uniqueness. Rollout
order: schema → read endpoints → reconciliation → mutations → realtime → client
feature flag. Rollback disables new mutations without hiding already owned gifts.

## 15. Required tests and acceptance

- authorization/privacy matrix for every operation;
- concurrent send/transfer/sale/craft races;
- identical idempotency replay result;
- quote expiry and version conflict;
- failed craft consumes inputs exactly once only when specified by the signed plan;
- successful craft atomically removes inputs and inserts one result;
- cursor stability under concurrent inventory updates;
- ledger and inventory reconciliation;
- event duplicate/out-of-order recovery;
- deleted/blocked/invalid recipients;
- rate-limit response and retry metadata.

Acceptance is reached when backend supplies OpenAPI, example success/error
fixtures, WebSocket event catalogue, staging credentials/capability flag and the
above integration tests. Only then can `ProductionGiftService` replace its
current explicit unavailable implementation.
