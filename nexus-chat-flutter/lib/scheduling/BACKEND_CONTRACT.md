# Nexus scheduled actions: production contract

The iOS/Flutter client is a schedule editor and projection cache only. It must
never send a future occurrence itself. Workers execute schedules even when all
clients are offline or uninstalled.

## Persistence and exactly-once boundary

The minimum relational records are:

```sql
create table scheduled_messages (
  id uuid primary key,
  owner_id uuid not null,
  chat_id uuid null,
  action_type text not null,
  content jsonb not null,
  schedule jsonb not null,
  timezone_id text not null,
  status text not null,
  next_occurrence_at timestamptz null,
  occurrence_count bigint not null default 0,
  failure_count int not null default 0,
  version int not null,
  locked_until timestamptz null,
  created_at timestamptz not null,
  updated_at timestamptz not null
);

create table schedule_occurrences (
  schedule_id uuid not null references scheduled_messages(id),
  sequence bigint not null,
  scheduled_at timestamptz not null,
  idempotency_key text not null,
  state text not null,
  message_id uuid null,
  attempt_count int not null default 0,
  claimed_at timestamptz null,
  finished_at timestamptz null,
  primary key (schedule_id, sequence),
  unique (idempotency_key)
);
```

`UNIQUE(schedule_id, sequence)` is the durable duplicate-send boundary. A queue
delivery is only a hint; every worker transaction first inserts or atomically
claims that occurrence. Message creation consumes the same idempotency key and
has its own unique constraint. A retry therefore observes the existing message
instead of creating another one.

Pseudo-worker:

```text
begin transaction
  schedule = select ... for update skip locked where next_occurrence_at <= now
  verify schedule active and occurrence is still inside end condition
  occurrence = insert(schedule_id, sequence, key, pending)
               on conflict(schedule_id, sequence) do update ...
  claim occurrence only when state in (pending, retryable_failed)
  re-check membership, permissions, chat existence, durable assets and limits
  create_message(idempotency_key = occurrence.key) OR create_reminder_event(...)
  mark occurrence sent(message_id)
  compute next wall-clock value with pinned IANA tz database policy
  update schedule occurrence_count, last/next occurrence and version
commit
publish scheduled_occurrence_sent with event_id
```

The spring-forward default shifts to the next valid local time. A fall-back
duplicate uses the documented first occurrence unless the explicit policy is
`secondOccurrence`; only one occurrence sequence is allocated.

## Atomic delete versus an in-flight claim

Delete/cancel obtains the same schedule row lock used by the worker.

- If cancellation commits before a worker claim, no occurrence may be sent.
- If the worker already committed its atomic claim, that claimed occurrence is
  allowed to finish and the schedule is then cancelled with no future rows.
- The API response contains `claim_in_flight` and the claimed sequence so the
  UI can state the actual result instead of promising cancellation.

Pause blocks new claims but does not delete content. Resume recomputes the next
future wall-clock interval; sending missed work requires an explicit `sendNow`.

## Durable attachments

`ScheduledAttachment.assetId` is a durable encrypted media reference, never an
iPhone temporary path or signed download URL. Creation is permitted only after
upload, checksum verification and durable retention. Replacing template media
uses upload-first/commit-second reference swapping:

1. upload and validate the new encrypted asset;
2. transactionally update schedule content and increment its reference count;
3. commit the schedule revision using `If-Match: expectedVersion`;
4. decrement the old reference only after commit;
5. garbage collect only when no schedule/message/revision references remain.

Permanent permission or asset failures pause the schedule and notify the owner.
Temporary failures use capped exponential backoff with jitter and do not
advance the occurrence sequence until the terminal outcome is persisted.

## HTTP and realtime contracts

The implementation expects `/v1/scheduled-messages`, capability discovery,
`preview-occurrences`, optimistic concurrency via `If-Match`, and an
`Idempotency-Key` on create. A server that has not deployed these endpoints
must return unavailable capabilities; the client then keeps the draft and does
not fake success.

WebSocket events carry a globally unique `event_id`, schedule `version`, and
account scope:

- `scheduled_message_created`
- `scheduled_message_updated`
- `scheduled_message_paused`
- `scheduled_message_deleted`
- `scheduled_occurrence_sent`
- `scheduled_occurrence_failed`

Clients persist processed event IDs and apply schedule projections only when
the incoming version is newer. Events and logs must not contain message text,
private media URLs, authentication headers, or sensitive URL query values.
