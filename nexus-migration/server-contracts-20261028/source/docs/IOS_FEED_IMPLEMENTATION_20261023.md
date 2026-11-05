# Authenticated Nexus Feed — source implementation, 23 October 2026

This is an additive implementation of B28.5, not an iOS/production acceptance
certificate. `FEED_ENABLED` defaults to false. Migration `0069_feed_public`
creates eleven new `feed_*` tables and one FK between new tables only; it does
not alter existing users or message data. No live migration or deployment was
performed. Enabling it requires the normal backup/rehearsal/deployment gates.

## Contract and trust boundaries

- Every Feed content route requires the existing authenticated Nexus account.
  Visibility is public **inside Nexus**, never anonymous. Community content is
  allowed only for public, non-deleted group/channel records. Publication under
  community identity currently requires that community's authoritative owner.
- `POST /feed/commands` accepts a strict discriminated union: post/comment
  publish/edit/delete, target-state reactions/votes/answer selection,
  bookmarks/follows/hide/not-interested/Feed-only author blocking/interests,
  owned collections, curator selection, reports/decisions/appeals and scoped
  role assignment. Extra authors, counters, roles, whole snapshots, arbitrary
  media URLs and unknown enum commands are rejected.
- IDs are server UUIDs. Revisions and counts are canonical decimal strings.
  Rich-text offsets are **Unicode code points**, not Swift UTF-16 offsets.
  iOS must explicitly convert offsets. `heart` is the only heart/like reaction;
  there is no independent second like counter.
- Each command commits its mutation, `WsOperation` receipt, account journal and
  linked outbox atomically. Exact same-account operation retries return the same
  minimal receipt. Reusing an operation ID with different input conflicts.
  Validation/business rejection is a durable `status: rejected` receipt; clients
  must inspect `status`, not assume HTTP 200 means an accepted command.
  Cross-domain collisions in the shared operation namespace use a savepoint and
  return a typed conflict/pending result, without applying a duplicate mutation.
  A database-enforced per-account window allows 120 new Feed receipts/minute;
  exact retries bypass it. Throttling returns retryable 429, not a durable rejection.
- Receipts contain IDs/revisions only, never content snapshots. Clients refetch
  canonical data under current ACL; retrying an old receipt cannot retrieve
  subsequently deleted text. Retention follows the existing operations ledger;
  after retention, an absent receipt is unknown, not proof of nonacceptance.
- Post row locks serialize aggregate mutation; shared/exclusive Feed role fences
  prevent role revocation racing a moderation commit. Author/collection/role
  checks use server data. Role commands can assign only moderator/curator, never
  administrator/owner. Existing configured administrators and real community
  owners define the scope; a Feed role does not grant chat membership/ownership.

## Reads, pagination and privacy

- `POST /feed/page`, exact post/comment GETs, paged comments and account-scoped
  preferences are separate contracts. Full live comment totals are separate
  from the loaded comment array; deleted comment anchors return empty tombstones.
- Signed cursors bind account, all query fields, random browsing session, offset
  and expiry. A snapshot holds at most 5,000 ordered IDs for 20 minutes; at most
  16 windows per account are retained. `window_limit_reached` is explicit. A
  fresh request creates a fresh window; new posts do not reshuffle an old one.
  Current hidden/blocked/private/deleted sources are still rechecked per read.
- `forYou` ranks not-interested items lower, preferred categories first, then
  creation time/UUID. Subscriptions use Feed follows, not chat membership.
  Search is literal case-insensitive substring under PostgreSQL collation,
  without stemming/diacritic folding; highlights use code-point positions.
  Raw search terms are not stored in browsing sessions or synced as recents.
- A browsing `snapshot_watermark` is a timestamp/window marker, explicitly
  **not** a causal WebSocket cursor. Changed counts during a multi-query read
  trigger `source_changed_retry` instead of attaching old revisions to new counts.
- Account preference/receipt invalidations go only to the actor's account.
  There is no all-user fanout on each post. Public realtime subscriptions are
  not implemented; other readers must refresh. Do not claim snapshot+tail parity.
- Reports are reporter-only; a separate moderation queue requires the exact
  scope's current permission. Notes/appeals are excluded from receipts/events.
  Decisions are revision-checked and audited. Restore after appeal refuses to
  override another active removal or an author's deletion.

## Media and forwarding

`MediaRef` contains a canonical registry ID/revision and authenticated Feed
download path, not a reusable signed URL or client-supplied author snapshot.
Prepare/attach verifies owner, scan, content metadata, plain reusable source and
registry/reference retention. Every new GET/HEAD rechecks a live accessible
Feed reference as the viewer. Media preparation alone is not publication.
Cross-owner global dedup is deliberately fail-closed until explicit alias grants
are designed. See the media/forward tests and that implementation's own evidence
for transport/forwarding acceptance; this document does not imply a device test.

The independent `/feed/forward` path creates a canonical ordinary-chat message;
batch forwarding with per-target durable outcomes remains pending. No client
`nexus-feed://` demo link is asserted to be a working public share URL.

## Explicit remaining limits

1. Physical iOS integration, adapters, UI race/restore scenarios and production
   credentials/runtime have not been qualified by backend tests.
2. Public Feed realtime subscriptions/causal snapshot-tail and batch forwarding
   are not implemented here. Device drafts, caret/player state, scroll anchors
   and search recents intentionally stay local; no fixture/demo import exists.
3. `permissions_revision` is null with `live_rechecked_unversioned`: a preference
   revision is **not** falsely presented as a version of community/role rights.
   `allowed_actions` is a current hint; every mutation rechecks authority.
4. Actor avatars are explicitly null pending an authorized avatar registry
   mapping. Community actors are server-resolved; no raw private avatar URL is
   exposed. Voice duration exists, but trusted waveform generation remains open.
5. Browsing also cleans up expired account windows opportunistically. The core
   periodic cleanup path removes expired windows in bounded batches. Search and
   ranking remain bounded and deterministic, not a scalable recommendation
   service. No load/performance acceptance is claimed.
6. Moderator audit is persisted, but a full operator audit browser/retention
   policy is not supplied. Collection and report lists are bounded; long-lived
   preference/history retention needs product operational policy.

## Evidence

- `tests/test_feed_contract.py`: strict command/revision/content types, cursor
  binding/expiry/tampering, unsupported privilege escalation, feature flag and
  minimal receipt privacy.
- `tests/test_feed_postgres.py`: real simultaneous publish retries, same-revision
  edit races, target-state reactions/votes, own preferences/collections,
  comments/quotes/tombstones/answer cleanup, fixed windows, scoped moderation,
  outbox failure rollback and additive migration downgrade/upgrade rehearsal
  preserving existing synthetic users; cross-domain ledger collisions and
  concurrent rate-limit enforcement with safe exact retry.
- `tests/test_feed_media.py`, `tests/test_feed_media_postgres.py`: separate
  registry/media tests owned by the media implementation.

Run only through `tools/run_isolated_tests.py` or the explicitly configured
`tools/run_disposable_postgres_tests.py`. The latter creates a fresh local
random-port synthetic cluster, never the service database, and stops it after
the suite. Source/unit/isolated-PostgreSQL proof is not deployment readiness.
