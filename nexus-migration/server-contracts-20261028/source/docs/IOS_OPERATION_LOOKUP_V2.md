# Operation receipt lookup v2 (2026-10-23)

Additive read-only endpoint: `GET /api/operations/status?operation_id=...`.
Uses the authenticated account and existing `ws_operations` ledger, without
new tables, migration, provider calls or writes. Legacy `/ws/operation-status`
retains its old wire contract.

- `processing` maps to `pending`; retained `accepted` and `rejected` are terminal.
- Missing receipt returns HTTP 200 `unknown`, never `not_found` with a claim
  that the mutation did not commit. Foreign-account IDs have the same response.
- `authoritative_nonacceptance` is always false. The current schema does not
  store permanent negative proofs, nor enough evidence to distinguish expiry
  from never-seen IDs. Do not automatically create a new operation ID on unknown.
- Accepted results return only allowlisted canonical UUID references. No message
  text, raw rejection text, request hash, token, or nested receipt payload leaves
  this endpoint. Fetch canonical entities through their normal authorized APIs.
- `refetch_required` is true for accepted/pending/unknown; a retained rejection
  is terminal for that ID. The endpoint does not classify whether a different,
  newly authorized operation could succeed.
- An accepted receipt is historical evidence, not a current access grant. It
  does not claim the referenced entity still exists or remains accessible.
- Query IDs are opaque and not trimmed; this endpoint does not change the ID
  validators of any mutation. Normal legacy receipt retention still applies.

Not implemented by this read adapter: a new generic command journal, permanent
negative acceptance proof, `receipt_expired` versus `accepted_then_deleted`,
server Feed operations, or snapshot+tail watermarks. These require a separately
reviewed durable data contract; they are not advertised as supported.

Evidence: `tests/test_operation_receipts_v2.py` (synthetic database doubles).
No deployment or production DB access is implied by those tests.
