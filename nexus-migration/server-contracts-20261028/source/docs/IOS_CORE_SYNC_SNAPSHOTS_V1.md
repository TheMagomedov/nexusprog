# Core-only materialized snapshots v1 (not the full B28.4 contract)

Status: additive source implementation behind `SYNC_SNAPSHOTS_ENABLED=false`.
Migration `0070_sync_snapshots` follows `0069_feed_public`. Do not enable before
restored-copy migration rehearsal, compatible client implementation and rollout approval.
No live migration or deployment is implied by this document.

## API and exact coverage

`POST /sync/snapshots` accepts `{scope, chat_id?, page_size}`. Scopes are explicitly
`chat_history_core` (chat_id required) and `account_chats_core` (chat_id forbidden).
`page_size` is 1..100, default 50. Unknown fields/scopes are rejected.
`GET /sync/snapshots/{snapshot_id}?page_token=...` fetches a subsequent page.
Both routes require the existing authenticated, non-revoked session and account.
Responses use `Cache-Control: no-store`. Treat the opaque page token as private;
never log its query value in access logs or analytics.

The response always includes `covered_fields`, `excluded_fields`,
`causal_coverage=core_only_atomic_writers_required_legacy_coverage_not_complete`,
account/snapshot/query binding, schema version, expiration, limits and has_more.
Items form a typed OpenAPI discriminated union by `kind`:

- `message_core`: stable message/chat/sender/topic/reply IDs, text, timestamps,
  expiry, `revision`, `revision_scope=plaintext_edit_sequence`, and optional
  `media={state:requires_refetch,message_id}`. Revision is **zero initially**, then
  the maximum edit-history revision, matching HTTP/WS edit preconditions. It is
  not a global message version and does not version reactions/read state/media.
- `chat_core`: stable chat ID/type/title/creation, own participant role and
  own archived/pinned/hidden/locked/notification preferences.
  `source_fingerprint` is an opaque SHA-256 equality fingerprint, **not** a
  monotonic revision. Never numerically compare it.

`watermark` and message `revision` are canonical unsigned **decimal strings**
(maximum 19 digits); clients must not parse them through an IEEE-754 Double.
Swift can parse a watermark into Int64 with overflow checking. Legacy WS replay
still uses a JSON integer cursor: convert the decimal to an exact supported
integer when constructing that legacy request, or retain the string where the
WS parser explicitly accepts it. Never round a large cursor. Empty journal gives
`"0"`; expired journal rows do not advance a new snapshot watermark.

Media byte/URL retrieval, E2EE/view-once, avatars/profile policy, reply previews,
forward details, reactions/views/read receipts, unread counts, presence,
last-message previews, full community permissions and settings are **not** covered.
Protected messages or secret/closed chat scopes return a typed 409, rather than
being silently omitted. Attachment metadata/URLs are not persisted in snapshot
pages; only the opaque requires_refetch placeholder and a private source digest
are stored. Do not clear local drafts or outbox while applying any snapshot.

## Consistency and authorization boundary

One fresh PostgreSQL REPEATABLE READ transaction materializes all pages and pins
the user-journal watermark. The shared per-recipient journal lock prevents
standalone and transactional journal inserts committing out of cursor order.
Pages never re-run a changing query to decide pagination boundaries.
New messages after creation are for tail/reconciliation, not appended to old pages.

Every page starts a fresh database read transaction, revalidates account/session,
current active membership/chat, all captured source IDs/content fingerprints,
hidden-for-user and lifetime visibility, and membership guard. A captured source
edit/delete/expiry, role/permissions change or lost membership invalidates the
snapshot. Every source is rechecked even if not on the requested page. No previous
payload is returned after a revocation already visible at that invocation's
authorization/read snapshot. Like the existing REST authorization, a revocation
committing **after** that MVCC snapshot may race with an in-flight response: this
is not a linearizable promise to retract bytes already in flight. Expiration is
also checked immediately before returning. Ban checks are performed by the
existing HTTP auth dependency; direct service calls are not standalone auth APIs.

Concurrent page revalidation can invalidate the same snapshot from two
REPEATABLE READ transactions. The losing invalidation's SQLSTATE 40001 is
translated to `503 snapshot_retry_required`, without returning cached content.
The committed invalidation causes subsequent reads to return 409. Known
transient database errors are translated for page reads as well as builders;
unknown programming/database defects are not misclassified as retryable.

Current legacy history reads have no `history_visible_since`/join-time cutoff:
active members can read otherwise-visible prior history. Core snapshots preserve
that policy, not a newly invented pre-join restriction. `deleted_for_user_at`
membership, message `hidden_for`, deleted messages and TTL remain fail-closed.
If a future membership-history cutoff is added, it must enter both projections
and source guards before this capability is expanded. Closed/secret chats are
unsupported irrespective of member status.

This is **not a complete snapshot+tail of every legacy domain**. Only writers
that commit domain data and journal intent atomically have causal tail coverage.
Legacy post-commit publishing, mutable excluded fields and non-atomic writer
paths still require reconciliation. Journal retention can expire while paging;
clients must honor replay `reset_required`, discard the incomplete sync attempt
and recreate it, without discarding local drafts/outbox. Do not advertise the
full B28.4 completion capability based on this API.

## Bounds, failure and retention

Each snapshot: 2,000 items, 8 MiB scanned source rows, 2 MiB materialized payload,
128 KiB per page, TTL up to 120 seconds (shortened to earliest message expiry).
No partial/truncated success pretending the dataset ended: excess scope/item
returns 409 `snapshot_scope_too_large` / `snapshot_item_too_large`.
At most 2 retained active snapshots/account and 64 global. A PostgreSQL advisory
mutex allows one builder across workers; busy/quota returns 429. Build timeout
10 seconds, SQL statement/lock timeouts 3/2 seconds. Retryable build serialization,
deadlock, timeout or unavailable schema produces typed 503.

HMAC page tokens bind account, session, snapshot, exact query, page and expiry;
they are derived using the existing signing key with a separate domain separator.
They are not access tokens and do not bypass session auth. Invalid tokens return
400, other-account/session lookup 404, revoked session 401, changed/expired source
409. Restart sync after 409; do not repeatedly refetch a known-invalid page.
No public operation/account lookup is provided.

Expired headers and pages are removed by the flag-gated cleanup worker and by
subsequent builds (FK cascade). Purge is physical, not just an expiry filter.
Disabling the flag disables both reads and background purging; operationally
purge retained rows before permanent retirement if the feature was enabled.

Acceptance is isolated unit tests plus real disposable PostgreSQL create/paging,
tail, revision/source invalidation, account/session binding, protected content,
caps/builder mutex, natural expiry and physical cleanup. This does not replace a
restore/deploy rehearsal, HTTP client integration, or full writer coverage audit.
