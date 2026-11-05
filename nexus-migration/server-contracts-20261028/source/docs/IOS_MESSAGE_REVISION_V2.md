# HTTP and WebSocket message edit preconditions

Source implementation added 2026-10-23 for B28.3.3 of the iOS handoff. This is
not a deployment or real-device acceptance record.

## Scope and compatibility

`PATCH /messages/{message_id}` and WS `message_edit` accept optional
`expected_revision`, a JSON integer >= 0. Omission preserves the existing
unguarded edit behavior and its idempotency fingerprint. Explicit null,
booleans, strings and floats are rejected without coercion: HTTP returns schema
validation 422; WS returns `invalid_expected_revision`. The optional HTTP field
is declared in OpenAPI as a non-null integer with minimum 0. Existing extra
request fields remain accepted and excluded from the HTTP semantic fingerprint.

This value is the **plaintext edit revision**, not a global message mutation
version. An unedited message has edit revision 0. Every actual plaintext edit
adds one existing `MessageEditHistory` entry and advances this sequence.
Read receipts, reactions, metadata and deletion are not covered by this
precondition. No database column or migration is needed.

## Reading and editing

Authenticated `GET /messages/{id}/edit-history` now includes `current_revision`
beside `current_text`. A shared message-row lock makes these fields a coherent
version while existing HTTP/WS writers take an exclusive lock. The revision is
not the revision of the oldest item in a paginated history page.

Send the observed value with a fresh `Idempotency-Key`:

```json
{"text":"Updated text","expected_revision":3}
```

The handlers claim/replay the idempotency operation **before** checking the
current revision. Under an exclusive message-row lock, with refreshed ORM
state, they compare the expected value with the existing history sequence. A
match permits an edit; a mismatch returns HTTP 409 with operation error
`message_revision_conflict`. FastAPI's response body contains the operation ACK
under `detail`; its `detail.result.detail` contains
`message_id`, `expected_revision` and `current_revision`.

The conflict receipt deliberately does not persist message text or attachment
metadata. Fetch the canonical current text/revision through the authenticated
history endpoint again, resolve the conflict in the client, and use a new
operation key for the revised intent. An old rejection does not authorize
reading content after membership or privacy changes.

For WebSocket, use the same stable operation ID as the HTTP `Idempotency-Key`
when retrying the same guarded command over a different transport:

```json
{"event":"message_edit","message_id":"<UUID>","text":"Updated text","expected_revision":3,"operation_id":"<stable-operation-id>"}
```

A guarded WS edit without an operation ID is rejected. Legacy WS edits without
`expected_revision` retain their previous optional-ID behavior. A WS conflict
returns `operation_ack` with `status: "rejected"`,
`error: "message_revision_conflict"`, `retryable: false` and the same scalar-only
conflict detail under `result.detail` (`result.status_code` is 409). This is an
application ACK, not an HTTP status on the established WebSocket.

## Retry and response semantics

The optional precondition is part of the immutable payload fingerprint. Changing
the text or expected revision while reusing a key is a different-payload
conflict. Adding the field to a retry of a legacy request also changes intent.
New guarded HTTP and WS edits share the canonical fingerprint: event, canonical
message UUID, trimmed text and expected revision. Transport metadata and extra
fields do not change this intent. Existing unguarded WS hashes are not rewritten;
do not assume that arbitrary legacy WS commands can switch transports unchanged.

An exact retry after commit returns the original immutable
`operation_ack.result`, even if another edit has since advanced the revision.
The separate HTTP `message` field remains a currently accessible message snapshot;
its new `edit_revision` can therefore be newer than the accepted receipt.
Do not treat that snapshot as the historical payload of the retried operation.
If the message is no longer available, the existing minimal receipt behavior
is preserved and no content is resurrected.

Accepted results add `edit_revision`. The existing `revision` field is unchanged:
it is the new history revision for a real edit, and null for an HTTP no-op
(omitted for a WS no-op). A guarded no-op still checks the precondition and does
not create history or events. Cross-transport retries reuse the stored result
exactly; clients must allow these original transport-specific optional fields.

## Security and rollout limits

- These edit paths remain plaintext-only. E2EE edits are rejected; no decryption,
  plaintext fallback, key change or encrypted-metadata mutation is introduced.
- View-once editing remains rejected. Sender, active message, membership and
  mutation-policy checks precede any conflict content/version disclosure.
- Attachments and their metadata are not rewritten by this text-edit feature.
- Both transports use the same history allocator and message-row lock. This is
  a source contract for the updated server, not a claim that an older deployed
  WS handler already enforces the supplied field.
- Row-lock SQL and isolated handler scenarios are covered by
  `tests/test_message_revision_preconditions.py`; actual WS dispatch with mocked
  persistence and OpenAPI validation are covered by
  `tests/test_message_revision_websocket.py`.
- `tests/test_message_revision_postgres.py` uses a fresh runner-owned PostgreSQL
  cluster and unique per-test schema. Both competing SQL row locks are queued
  behind a held real row before release: HTTP/HTTP, HTTP/WS and WS/WS races
  produce one accepted edit and one conflict. It verifies the real history,
  journal, outbox and immutable operation receipt, cross-transport replay after
  a later edit, changed-intent rejection and precommit rollback. Authentication
  issuance, sanctions and network delivery are stubbed; membership and domain
  persistence remain real. It is not a production migration/deployment test.
- Live ACL revocation races, real authenticated network transports and physical
  device conflict UX remain acceptance gates. No production data was used.
- Generic message mutation revisions, full-feed snapshots and E2EE edit
  envelopes are separate work; this change does not implement them.
