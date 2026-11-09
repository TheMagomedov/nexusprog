# Nexus server-auth ABI

This is an additive effect adapter on the existing `nexus_bridge_call` API.
It performs no HTTP or Keychain operations and is not yet wired into the app's
authentication composition. The approved native producer build is separate
from these later server-auth additions.

## Handle ownership

`server_auth_flow_open` takes `generation` and a new cryptographically random
16-byte `nonce`. `server_auth_session_restore` additionally takes `account_id`,
`expected_revision`, `vault_bytes` and caller-supplied monotonic `now_ms`. The
expected account/revision must come from the secure store's key and metadata,
not be inferred from arbitrary response JSON. Restore validates the fixed Nexus
server/contract namespace, record state and durable write identity.

Every open/restore needs a fresh nonce, including after restart or account switch.
Do not derive it from an account ID or persist and reuse it. Handles are bounded,
process-local and monotonically allocated; they are not durable identities.
Close with `server_auth_flow_close` or `server_auth_session_close`.

Calls use `server_auth_flow_call` or `server_auth_session_call`, a `session`
handle and an `action` object. Action fields are defined by the strict enums in
[server_auth.rs](src/server_auth.rs). Unknown fields/actions fail parsing.
Tickets must return unchanged: owner bytes, generation, sequence and kind are all
significant. Keep integer fields exact through the platform JSON boundary.

## Responses and effects

The standard outer `ok` reports ABI dispatch. A dispatched auth operation also
returns `state`, `effect` and `failure`; **outer `ok: true` alone is not a successful
login**. A domain failure can change state, for example when a one-time code's
outcome is unknown. Always apply the returned public state and check `failure`.
Failed restore returns no session handle. Read actions never expose credentials.

`request` effects contain a method, path, ticket, optional bearer and raw body
bytes. Only the platform HTTP executor may consume these fields. It must enforce
the fixed Nexus origin and redirect policy and return response bytes and typed
Retry-After metadata without logging tokens, codes, request bodies or vault data.
The same applies to the explicit session `access_token` effect.

Login produces `credentials_ready` only after account binding. It contains no
token pair. The platform obtains an owned `persist_vault` effect with
`prepare_credentials_write(expected_revision)`. This freezes one revision and
one write identity; a failed write is retried unchanged, without repeating OTP
verification. `credentials_committed` requires its ticket, new revision and the
actual `committed_bytes` read back from secure storage. Rust verifies the exact
owned record before exposing an authenticated account.

Refresh similarly emits a durable rotation marker first. Only
`vault_committed(ticket, committed_bytes)` can release the HTTP request. Updated
credentials require another owned write and exact readback acknowledgement.
Restore of an unresolved rotation requires fresh authentication, not replay of
the previous refresh token. A 429 is not evidence that rotation did not happen.

`write_id` binds the account, server, revision, record contents and exact ticket.
For an uncertain CAS, the platform must read back and acknowledge that exact
write; equality of revision/state/token fields is insufficient. Rust rejects a
different instance's record even when it targets the same account and revision.

## Cancellation and local sign-out

`detach` invalidates the in-memory instance and preserves the stored account.
It is suitable for switching accounts and **is not logout**.
`begin_local_revocation` stops credential use and settles any in-flight CAS
before issuing the successor `revoked` write. Completion requires its durable
readback receipt. It does not call the server's logout endpoint. The platform
must journal the user's sign-out intent before dispatch if that intent must
survive interruption before the terminal tombstone commits.

Serialize secure writes across all app/extension writers for an account. Do not
erase drafts/history/outbox when credentials expire or are revoked. Do not drop
a returned effect merely because a Swift task became cancelled after the Rust
call started. A missing ABI response is an unknown outcome; inspect/reconcile
owned state instead of automatically replaying a mutation.

## Evidence and remaining work

Rust and FFI tests cover synthetic login, leading-zero OTP, frozen CAS revision,
exact receipts, single-flight refresh, crash restoration, stale instances and
local revocation. They do not prove OS Keychain persistence, cross-process
locking, server deployment, real HTTP responses or application UI integration.
Those are separate gates in the [server integration plan](../nexus-migration/server-contracts-20261028/INTEGRATION_PLAN_RU.md).

## Bound profile capture

The flow-only observational action `profile_capture` requires the exact
`credentials_ticket` previously returned by `credentials_ready`. It returns an
owned `profile_capture` effect with account ID, the original current-user ticket,
the credentials ticket and `availability`. An available profile retains every
known field; optional fields are explicitly `{presence: "missing"}`, `{presence:
"null"}`, or `{presence: "value", value: ...}`. No defaults, URL fetching, date
normalization or cache merge occur in the ABI. Compatibility fields are grouped
separately from the accepted server schema. Unknown response fields are omitted.

An unavailable profile returns only static `issue.field`/`issue.reason` codes,
with `profile: null`. This does not discard accepted credentials, restart OTP,
or clear cached profile fields. A minimal UUID-only identity response is not
reported as a full profile. The getter remains tied to the existing candidate
in pending-commit or authenticated state, survives the matching vault ACK and
rejects stale tickets after invalidation. It never creates a capture implicitly.

These results contain personal profile data and must not be logged. Token pairs
remain absent. Publishing a profile to UI still requires the driver's verified
credential commit, active owner and account/revocation fences; this action does
not supply a persistent profile cache or pending-flow recovery.
