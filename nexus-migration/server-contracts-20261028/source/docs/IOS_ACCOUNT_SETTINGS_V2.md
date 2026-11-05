# B30 additive account settings contract

Source implementation only. No deployment or live database migration was run.
Uses existing `user_privacy_settings` / `user_notification_settings` revision
columns. The legacy `/users/me/privacy` and `/users/me/notification-settings`
wire and patch semantics remain unchanged.

## Rollout gate: disabled by default

`ACCOUNT_SETTINGS_V2_ENABLED=false` is the default. All four v2 routes return
HTTP 503 `{detail:{code:account_settings_v2_disabled}}` with private/no-store
headers before authentication/database dependencies or settings initialization.
Legacy routes remain available. Discovery must expose this disabled state.

This is a safety gate, **not a completed mixed-version compatibility solution**.
Current Android throws on unknown authoritative `account_settings_changed`
events before advancing its cursor; enabling v2 while such a client is supported
can repeatedly reconnect and stall its account's replay. Current Web ignores
that event, so it does not apply a settings invalidation either. Enable only
after every allowed client version implements this typed invalidation/refetch
and durable cursor/ACK handling, including older offline devices reconnecting,
or after real capability negotiation/session filtering is implemented. Updating
only iOS or currently online clients is insufficient. Mixed-version acceptance
evidence is required. No setting
was enabled or changed in the running service for this source change.

The existing `sync_required` control frame is not a substitute for this durable
event: the backend excludes it from the journal, and Android handles it without
cursor/ACK. Reusing unrelated business-event names would hide the contract
problem, so no such alias or unsafe acknowledgment bypass is introduced.

## Routes and ownership

- `GET /users/me/privacy-v2` and `GET /users/me/notification-settings-v2` return
  `{revision, settings}` from PostgreSQL for the authenticated account only.
- `PUT` at those paths requires `{operation_id, expected_revision, changes}`.
  `operation_id` is 1–128 ASCII letters/digits/`._:-`; revisions are positive
  decimal strings. A nonempty partial `changes` object is required.
- Absent fields preserve their values. `null`, unknown fields, empty/unknown
  audience strings and bool coercions (`0`, `1`, `"true"`) are rejected.
  Explicit defaults mean an ordinary update, not a reset. There is no reset or
  automatic per-key merge command. Privacy groups accepts everyone/contacts;
  reads can preserve a pre-existing legacy nobody choice.
- All nine existing privacy fields and all four notification booleans have
  account ownership. There is no `master`, device OS permission, quiet hours,
  timezone, allow/deny exception, per-chat override or profile revision DTO here.

## Revision, receipt and conflict semantics

A changed setting increments the resource revision once; a same-value update
does not. User `FOR NO KEY UPDATE` followed by settings row lock serializes
initialization, legacy last-committed writes and v2 compare-and-set. The parent
lock does not conflict with the operation/journal foreign key's KEY SHARE.

Success is HTTP 200 `{receipt, current}`. Stale expected revision is HTTP 409
with the same response shape: receipt status rejected, error_code
revision_conflict, and conflicting_keys containing **all submitted keys**.
Without per-key historical bases this is a conservative re-evaluation list,
not a claim that each listed key actually changed.

The durable receipt contains only operation identity, resource, result status,
applied revision or conflict key names. It never contains setting values or a
historical private snapshot. Exact retry returns the **same receipt**, while
`current` is a **fresh canonical snapshot**; the complete HTTP response is not
an immutable old snapshot. A later successful change must not be undone by UI
restoring the old operation's applied revision. Clients should keep rejected
edits locally and use a new operation ID after explicit re-evaluation.

The global account/operation namespace is shared with existing commands. Reuse
with a different resource or body returns 409 `{detail:{code:operation_id_conflict}}`;
an existing unfinished operation returns operation_pending. These alternatives
are included in the typed 409 OpenAPI union. Missing receipts after retention
remain unknown, not proof of nonacceptance.

New v2 receipts are capped at 60/account/minute across both resources. Exact
retries bypass the cap. A retryable 429 is not permanently recorded as rejected.

## Atomicity, migration and cache boundary

Mutation, receipt, own-account durable journal and linked outbox commit in the
same transaction. `account_settings_changed` contains resource/revision,
operation ID and refetch_required only. Other accounts receive nothing.

An unmigrated legacy record is imported only after a successful Redis read:
missing key permits defaults for a new row; unavailable Redis returns 503 and
does not create a row/receipt or mark import complete. Existing migrated state
does not need Redis to read/update. Cache is filled only after commit using the
existing revision-gated replacement, never delete-then-fill. An outbox failure
rolls back the mutation and receipt and does not publish a cache replacement.
Malformed known legacy audience/boolean values also return safe 503 without
marking migration complete. Recognized historical bool aliases are normalized;
unknown extra keys are ignored, never treated as supported account settings.

This is **not** full B30 immediate-revocation/push-policy acceptance: unrelated
legacy policy consumers may retain stale cache values if postcommit cache fill
fails; they still require an authoritative revision/recheck policy. Existing
cache Lua uses numeric revision comparison and is not qualified at revisions
above the exact Lua integer range. Quiet hours/DST, delivery-time push policy,
presence/read-receipt side channels and profile revisioning remain separate work.

## Evidence

`tests/test_account_settings_v2.py` validates strict input, lock SQL, Redis
absence/outage distinction, the disabled gate before database dependencies,
enabled route dispatch and additive typed routes. Existing privacy/settings
unit regression suites also pass.

`tests/test_account_settings_v2_postgres.py` uses an owned random-port disposable
PostgreSQL schema: concurrent stale revision conflict, exact retries, fresh
current state, operation/account binding, transactional outbox rollback,
legacy/v2 first-create race, cache outage, no-op revisions and rate cap.
No physical iOS or live service acceptance is implied.
