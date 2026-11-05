# Journal lock-order repair: tested scope, 2026-10-23

This is a targeted concurrency repair, **not an all-domain deadlock-free claim**.
No live data/migration/deployment was used in its verification.

## Proven existing cycles

1. Two encrypted-chat peers concurrently revoke their own old sessions.
   `stage_session_revocation_events` used to acquire the owner's journal lock,
   then tombstone the devices and acquire the larger peer journal set. Each
   transaction retained its owner lock while requesting the other's. Sorting
   each individual call could not repair ordering across successive calls.
   Current callers include `/users/me/sessions/revoke-others` and E2EE recovery.
2. Recovery's `_locked_user` held `users FOR UPDATE` before staging the fanout.
   Even with the complete journal set first, a peer journal's implicit foreign
   key `KEY SHARE` could wait for the other recovery's user row while that
   recovery waited for the journal.
3. Legacy preference import (called from chat reads) held `users FOR UPDATE`,
   then requested its owner journal. A peer security fanout holding that journal
   could wait for the legacy import's user-row lock through its FK check.

Real disposable PostgreSQL tests reproduced SQLSTATE `40P01` before repairs:
both security/recovery cases in run `1649729638ac4f389d4d6b76d668cf50`, and the
actual legacy-import helper versus peer fanout in
run `81ba71172a68405bb1d5d44318259437`. These were synthetic users, sessions,
device-directory rows and a shared closed chat, not arbitrary invented lock pairs.

## Narrow repair

- Stage the complete E2EE peer fanout **before** owner-only revocation events.
  These public callers revoke sessions belonging to one account; the peer set
  includes that owner. All journal locks remain transaction-held until commit.
- Recovery's user-generation lock is `FOR NO KEY UPDATE`: generation changes
  serialize, while existing FK `KEY SHARE` remains compatible.
- Legacy import's user lock is also `FOR NO KEY UPDATE`: exactly-once preference
  import remains serialized; only its non-key migration timestamp changes.
- Keep the earlier standalone-journal user `KEY SHARE` before journal advisory
  and the shared sorted journal namespace unchanged. No blanket all-user locks,
  early journal unlock, separate precommit publication or schema weakening.

Regression tests: `test_security_fanout_lock_order_postgres.py` exercises the
real staging helper with session rows, recovery's actual user-lock helper, and
the actual legacy preference helper. Unit tests compile both changed user-lock
statements to exact PostgreSQL `FOR NO KEY UPDATE`. Existing session, recovery
and commit-order tests must also pass.

## Explicit remaining boundary

Other writers may acquire different domain locks or change user keys such as
`username`; PostgreSQL can acquire a key-changing row lock for those updates
regardless of an earlier explicit NO KEY UPDATE. This repair neither audits nor
reorders every such path and does not establish general deadlock retry semantics.
Future multi-recipient writers must plan the complete recipient lock set before
retaining partial journal locks and account for domain/FK order. Do not broadly
add user-row locks or weaken transaction boundaries based only on this fix.
