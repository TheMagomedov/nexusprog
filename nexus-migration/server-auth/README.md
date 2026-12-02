# Isolated own Swift auth bridge

`NexusServerAuth.swift` adapts the own Rust auth state machine through the existing
`NexusRustC` caller-buffer ABI. It is independent of the app/native source tree.
This directory does **not** connect the current application to a live server.
The ABI probe uses synthetic credentials, account IDs, HTTP replies and secure
vault readback bytes. It performs no HTTP and writes no Keychain credentials.

Typecheck both the reusable adapter and probe:

```sh
python3 nexus-migration/server-auth/run.py
```

Compile and execute the actual Swift → C → Rust probe using an explicitly supplied
fresh host archive:

```sh
python3 nexus-migration/server-auth/run.py \
  --library /absolute/path/to/host/libnexus_core_ffi.a
```

The runner never invokes Cargo or an app build script. It links the supplied
archive, verifies its hash stayed unchanged while linking, runs a temporary
executable and prints the archive SHA-256. Swift 6 complete concurrency checking
and warnings-as-errors are mandatory. The host target is macOS 14 or later.
This does not qualify an iOS device/simulator build, a live HTTP executor, or
actual Keychain persistence.

The next own Rust slice implements account adoption and transactional auth-head
storage, including public bootstrap, cancellation and process-crash recovery.
It is not yet wired to this Swift bridge or the running app. See
[ACCOUNT_ADOPTION_STORAGE_RU.md](ACCOUNT_ADOPTION_STORAGE_RU.md) for its exact
authority boundary, checks and remaining platform integration requirements.

The separate immutable-object adapter provides add/read storage for the Rust
transactional auth-head executor. It is not connected to the app, auth FFI or HTTP
routing. Run its injected synthetic backing checks (no actual Keychain calls):

```sh
python3 nexus-migration/server-auth/run.py --immutable-object-checks --ios-typecheck
```

[IMMUTABLE_OBJECTS_RU.md](IMMUTABLE_OBJECTS_RU.md) records the exact contract,
15 synthetic groups, the separate v1 OS evidence (including its retained
external-validator failure), v3 metadata verification and its bounded Simulator qualification and remaining runtime gates.
The mandatory Swift bridge validation runner also executes these injected checks
after pending-vault checks; they perform no actual Keychain I/O.

An additional **synthetic** ABI exercises failures that the real Rust library
must not be deliberately corrupted to produce:

```sh
python3 nexus-migration/server-auth/run.py --transport-faults
```

It verifies missing handles, copy failure, invalid JSON, unsupported envelopes,
empty/oversized responses, release on every allocated-response error path,
request bounds, the persistent uncertainty latch after observational reads, and
automatic handle cleanup on actor destruction. This C fixture never links into
the real ABI probe or the application; it is not evidence of Rust auth behavior.

Run the separate own vault executor checks with an in-memory synthetic backing:

```sh
python3 nexus-migration/server-auth/run.py --vault-checks
```

These compile `NexusAuthVault.swift` and `VaultChecks.swift` as a separate program;
they do not construct the production Keychain backing or file exclusion. Their
scope and the remaining device-level work are detailed in `VAULT_EXECUTOR_RU.md`.

The separate host lock qualification uses real `flock` and child processes, but
only inside a newly created temporary directory:

```sh
python3 nexus-migration/server-auth/run.py --vault-locks
```

It does not access Keychain, an app group container or application data.

The separate pending-flow vault reuses the same backing and exclusion interfaces,
with a distinct persistent flow-ID namespace and a new fixed Keychain service.
It stores opaque Rust records, exact revision/write identity and a durable
cancellation journal. It does not reinterpret a flow ID as an account, decide
authentication, release HTTP or activate the current UI. The own Rust authority
must acknowledge the actual stored bytes before releasing a held transition.

```sh
python3 nexus-migration/server-auth/run.py --pending-vault-checks --ios-typecheck
```

The nine synthetic suites cover CAS, stale writers, exact retries, unknown write
outcomes, cancellation settlement, atomic cancellation of an empty flow, restart,
corrupt records, bounded envelopes and redacted diagnostics. The optional
`--ios-typecheck` checks all reusable foundation sources for both iOS 17 device
and simulator using Swift 6 complete concurrency and warnings-as-errors. It
does not build the application or exercise a device's secure store. See
[PENDING_VAULT_EXECUTOR_RU.md](PENDING_VAULT_EXECUTOR_RU.md) for the precise ordering
contract and remaining integration work.

## Durable pending-flow ABI

`NexusServerAuth.openDurableFlow` and `restoreDurableFlow` use a separate Rust
handle kind. They reuse the same serial worker, bounded caller-buffer transport,
response release and uncertainty latch as the existing flow/session adapters.
Every opening generates a fresh CSPRNG instance nonce. The caller separately
supplies the persistent 16-byte flow ID, trusted boot identity and monotonic time;
a flow ID is never an account ID, and a new instance nonce is not boot evidence.
Restore requires the exact secure revision and opaque bytes, plus a newer writer
generation. UI views must not invent this storage or clock metadata.

The immutable `.durableFlow` owner uses flow HTTP callbacks and cannot call the
legacy credentials-commit or session-refresh API. Its observational `read`,
`pending_write` and `profile_capture` do not clear an unknown transport outcome.
After such an outcome, reconcile the secure record and cancellation journal,
close the handle and restore; a lost response never permits blind HTTP replay.

`NexusPendingAuthWire.swift` decodes only the own persistence-effect schema. It
checks the expected flow/generation/context, exact server/contract/namespace,
revision relationship, effect/state kind, duplicate keys and structural bounds.
UInt64 values never pass through NSNumber or Double. The secure payload remains
opaque, and descriptor decoding is not authorization or a successful commit.
Only the Rust one-shot acknowledgement of the actual stored bytes releases the
held request or next UI state. Cancellation receipts retain their intent until
the exact Rust tombstone ACK completes the cancellation.

```sh
python3 nexus-migration/server-auth/run.py --durable-probe --ios-typecheck
python3 nexus-migration/server-auth/run.py --durable-probe \
  --library /absolute/path/to/fresh/host/libnexus_core_ffi.a
```

The first command only typechecks. The second links the supplied actual Rust
archive and exercises Swift → C → Rust with an in-memory backing: leading-zero
OTP, write-ahead/readback gating, exact-once release, accepted-token restart,
new owner claims, stale callbacks, unknown mutation-marker recovery, competing
CAS, unknown storage outcomes, cancellation settlement and empty-flow tombstone,
and the still-blocked account-adoption boundary. It also rejects malformed own
wire and cross-kind actions. The existing `--library` probe continues to cover
the original flow/session/profile APIs; both are invoked by the shared bridge
qualification runner. These are synthetic backing/response checks, not real
Keychain, server, app-group or application activation.

The combined durable probe passed on 2026-11-06 with host archive SHA-256
`18bc45b4e01c4737dd8554a9c70d86c43612fed2317963a64b524bb6b145b4c1`.
It additionally sends an intercepted HTTP network-loss result through the actual
durable ABI. That callback requires `now_ms`; the original flow/session unknown
callbacks keep their previous shape. Descriptor binding checks the flow,
generation and owner kind. The exact instance owner is ultimately fenced by the
Rust write/readback acknowledgement, not by the Swift enum alone.

## Auth HTTP executor

`NexusAuthHTTP.swift` is a separate own platform executor for the five Rust auth
request effects. It is not wired to the UI. Production callers cannot change the
origin or inject a URL protocol. Request effects are decoded with strict field,
ticket, method and path checks; duplicate JSON keys (including escaped aliases)
are rejected without converting UInt64 values through `NSNumber`.

Every request requires the owning bridge's immutable `ownerContext`; obtain it
from `NexusServerAuth.ownerContext`, never from the request's kind or URL. Both a
login flow and a durable session can issue `refresh`. A flow's response must use
`receive`; a durable session's response uses `receive_refresh`. The context is
retained through request → HTTP result → callback. Session context currently
permits only refresh effects. The shared type is `NexusAuthOwnerContext.swift`.

The only routes are `POST /send-code`, `POST /verify-code`, `POST /set-profile`,
`GET /users/me`, and `POST /refresh-token`, under the fixed origin
`https://api.nexus-corp.ru/api`. Paths must match the exact ticket kind. The `/api`
prefix is added exactly once. Queries, fragments, credentials in a URL, absolute
input URLs and alternate hosts are impossible through the route allowlist.
Only `/users/me` accepts a bearer header; POST credentials remain in JSON bodies.
The executor also requires validated `NexusAuthHTTPClient` metadata: a positive
build number and a bounded version string. It sends the required fixed platform
`ios` and contract `nexus-native-backend-delta/1`, together with that actual build
and version, in the four `X-Nexus-*` headers. Production values are never guessed;
the checks explicitly use a synthetic build/version. CRLF and oversized version
values are rejected before execution.

Every call uses a fresh ephemeral URLSession with no cookie storage, automatic
cookie handling, URL cache or credential storage. Both task- and session-level
authentication challenges allow only the OS server-trust evaluation for the
fixed host; password/client-certificate challenges are cancelled. Redirects and
cache proposals are rejected. There are no application-level automatic retries.

The response arrives through the streaming data delegate. Declared lengths above
128 KiB are rejected early; each chunk is checked **before** appending, and the
owned response buffer never exceeds 128 KiB. Cancellation, timeout, network loss,
redirects, non-HTTP responses, unexpected response URLs, oversized bodies and
unknown statuses become an explicit `transport_unknown` action carrying the
unchanged ticket. They never become proof that an OTP or refresh token can be
reused. This matters because the Rust flow retains some form credentials after
known validation failures; unknown 2xx/3xx/4xx must not enter that path.

Accepted statuses are 200, 429 and 500–599, plus the route's explicit validation
or authentication failures: send-code 400/409/422, verify-code 400/422,
set-profile 400/401/403/409/422, users/me and refresh 401/403. Other statuses are
unknown outcomes. Successful bodies still require validation by Rust; the HTTP
executor does not declare an account authenticated.

An exact HTTP 426 from the verified fixed response URL additionally produces
`NexusAuthHTTPResult.control == .upgradeRequired`. This is a typed operational
gate, independent of mutation acceptance. The executor completes at those headers
and cancels body loading, so an oversized body or a later stream failure cannot
erase the control. A body flag, redirect or response from another URL cannot
produce it. Ticket, generation and owner context remain unchanged.

The future runtime driver must latch the mandatory-update relay before resuming
UI/network actions. `rustAction()` remains `transport_unknown`: 426 does not prove
that an OTP/refresh was unconsumed, authorize a replay or request credential
revocation. The application update relay is **not wired by this isolated slice**.

`NexusAuthHTTPResult.rustAction()` preserves UInt64 ticket/generation values and
returns `receive` or `receive_refresh` only for accepted HTTP responses. The
caller provides a clock sample closure; wall time is captured at response headers
for HTTP-date Retry-After, and monotonic time at completion. Raw bounded
Retry-After strings go to Rust's parser. An invalid/excessive value is preserved
as an unusable-header signal rather than silently treated as absent. Neither
request/result descriptions nor errors expose bodies or credentials.

Run the HTTP checks:

```sh
python3 nexus-migration/server-auth/run.py --http-checks
```

These use a test-only URLProtocol that intercepts **every** request, including an
accidental redirect destination. They cover method/path enforcement, UInt64
callbacks, Retry-After and clock metadata, unknown statuses, redirect rejection,
streaming/header length limits, cancellation, timeout/network failure, cookie
isolation, header injection, duplicate keys, required client metadata, owner
context and redacted descriptions. A silent fixture also exercises URLSession's
configured one-second deadline without injecting a timeout error. They
perform no live HTTP or real credential operations. Real TLS, actual server
responses and URLSession behavior on an iOS device remain separate release
checks. The platform driver must additionally retain owner/generation checks and
secure-vault write-ahead prerequisites before dispatching an effect.

426 fixtures cover both owner contexts, untrusted origins, false body flags,
redirects and oversized bodies. A separate test-only delegate sequence proves
that a trusted header result survives later oversized chunks, stream errors and
cancellation; its task is never resumed. This avoids claiming URLProtocol headers
were observed when Foundation can coalesce an immediate error before delivery.
The actual Rust ABI probe also verifies that 426 cannot reuse an OTP, replay a refresh, or manufacture a vault revocation write.

The real `--library` ABI probe additionally covers the login-only bounded refresh
branch: Rust `/users/me` 401 → Rust refresh request → intercepted URLProtocol 200
→ the owning flow's HTTP callback → Rust `/users/me` with new credentials →
identity binding and a vault candidate. This catches callback action mismatches
that a pure HTTP fixture cannot detect. It still makes no live network requests.

## Adapter contract

`NexusAuthProfile.swift` decodes the **explicit** observational
`profile_capture { credentials_ticket }` result from the own Rust flow. Construct
`NexusAuthBoundProfile` with the reply bytes, the caller's expected account ID,
the exact existing `persist_login` ticket, and `bridge.ownerContext`. An arbitrary
UUID or a profile-shaped server response is not sufficient. The decoder checks
both ticket owners/generations/sequences, the current-user/persist-login kinds,
the bound account and the permitted `awaiting_vault_commit` or `authenticated`
state. A pre-commit capture is staging data, not permission to publish a session.

Every known optional field retains `.missing`, `.null` or `.value`; strings are
not normalized or filled with defaults. All declared fields and the separately
marked compatibility fields are preserved. Avatar strings remain strings, and
the Rust-validated `created_at` remains its original text; Swift does not repeat
the Rust date validator, convert it into `Date`, fetch URLs or write a cache.
An unavailable profile carries only static field/reason codes and does not
erase valid credentials. Diagnostics redact profile values and account IDs.

This profile decoder accepts only the own version-1 sanitized wire schema. It
bounds the envelope to 256 KiB, limits structural depth and collections, rejects
duplicate/escaped-equivalent keys and unexpected fields, and decodes UInt64
tickets directly rather than via NSNumber. Snapshot/issue Decodable types alone
are not ownership proof; the caller must use the complete bound result. Future
cache/UI consumers still need current owner/generation checks when applying it.

The actual `--library` probe now includes every profile field, null/missing/empty
distinction, precise date/URL strings, ignored unknown server secrets, redacted
diagnostics, invalid profile codes, wrong account/owner/tickets, malformed own
wire input, failed secure readback, and the same capture after successful commit.
It passed against host archive SHA-256
`4c32ab84e093497bd3a1f0027393e04c2cbaa65856859fedae398e23b4a6714c` on 2026-11-05.
This is an isolated ABI result, not native UI/cache integration. The detailed
contract is [PROFILE_CONTRACT_RU.md](PROFILE_CONTRACT_RU.md).

- Each `openFlow` / `restoreSession` generates a fresh 16-byte nonce using
  `SecRandomCopyBytes`. A restored account never reuses a prior instance nonce.
  The nonce is not supplied by a view or stored in a vault record.
- Each actor owns one handle for its lifetime. Calls, opening and closing run on
  a dedicated serial Dispatch queue; synchronous Rust work does not run on the
  main actor. An instance cannot be reopened or rebound to a different account.
- `call(action:)` accepts a JSON object containing the action. It validates the
  action discriminator, then appends the original bytes to a fixed ABI frame.
  No `JSONSerialization` / `NSNumber` round-trip occurs. Handles, generations,
  revisions and ticket sequences use `UInt64` throughout.
- A `NexusAuthReply` retains the complete response, including state, effect and
  domain failure. For example, a rate-limit or consumed-code failure may change
  state and must not be reduced to a thrown error. Protocol failures remain
  visible separately. Transport failure has an unknown execution outcome; a
  mutation must be reconciled instead of automatically replayed. An unknown
  mutation outcome latches the worker closed to further mutations. Observational
  reads and explicit close remain available, but a read never clears this latch.
  Reconcile the secure store/sign-out journal, close the instance and open/restore
  a fresh one; there is intentionally no blind “clear uncertainty” method. A lost
  refresh request effect cannot become a second HTTP attempt through a read.
- Requests and responses are bounded to 2 MiB. Restored vault records are bounded
  to 128 KiB, matching the Rust decoder. Every nonzero response handle is released
  exactly once with `defer`, including copy, size and decode failures.
- Cancellation before the serial worker starts prevents execution. Once execution
  starts, cancellation does not discard the result of a potentially committed
  operation. Closing is serialized and not cancelled by a UI task. Explicit close
  is idempotent; worker destruction also schedules best-effort close. Account/UI
  code must still fence application of already-started results by their owner.
- Raw replies and vault/request payloads can contain secrets. `NexusAuthReply`
  diagnostics are redacted; the adapter never logs bodies, replies or credentials.
  Only the HTTP/secure-vault executor should decode secret fields. Swift `Data`
  copying does not provide a guarantee of memory zeroization.

`NexusAuthOpening.bridge == nil` preserves a rejected restore response for the
caller to inspect; it does not fabricate an authenticated session. The secure
executor supplies the trusted account, expected vault revision and bytes to
`restoreSession`. Reading a revision from untrusted JSON does not establish a
trusted expected revision.

## What the actual ABI probe proves

The probe checks a leading-zero OTP; `/users/me` identity binding; a candidate
response without credential values; an account-bound prepared vault write;
rejection of another instance's secure readback; exact write acknowledgement;
and UInt64 generations/revisions beyond JavaScript's exact numeric range.

It also checks concurrent actor reads, independently generated instance owners,
distinct write identities for two same-account CAS intents, no refresh HTTP
effect before the intent's exact readback acknowledgement, no old-token replay
after restoring a pending rotation, rejection of another account's late callback
before it can advance the clock, publication of rotated tokens only after their
commit, durable local revocation followed by restart, and explicit close.

Passing this probe proves the supplied Rust archive and these Swift sources agree
on the isolated ABI. It does not prove that an HTTP request reached a service,
that a token is valid, or that the platform's secure storage committed anything.

## Platform integration still required

Use a serialized account/server-scoped secure-vault executor with atomic revision
comparison. A retry receipt must certify the exact write identity and actual
stored bytes; equal credentials/revision alone are insufficient. Pass actual
secure readback as `committed_bytes` for both login and session acknowledgements.
Never acknowledge an enqueued or failed write.

`detach` preserves the account vault and is not logout. Local revocation completes
only after the `Revoked` tombstone commits. If a user's sign-out command must
survive interruption before that commit, the executor must durably record the
sign-out intent before asking Rust to revoke, and replay it safely on startup.
Remote logout has a separate server-side contract. None of these operations may
delete the account's drafts, history, attachments or outbox.

Before application wiring, qualify secure storage on device, interrupted writes,
account switching and extension access, real HTTP cancellation/429 handling,
monotonic and wall-clock sourcing, lifecycle cleanup, and existing UI/data
preservation. The current application's appearance and native implementation are
unchanged by this isolated directory.


Системный backing отдельно проверен 9 ноября в изолированном iOS Simulator:
[PENDING_KEYCHAIN_OS_VERIFICATION_RU.md](PENDING_KEYCHAIN_OS_VERIFICATION_RU.md).
Это не физический device и не активация нового auth runtime.

Каталог Rust storage, typed FFI/Swift API и обязательные synthetic checks:
[CATALOG_STORAGE_RU.md](CATALOG_STORAGE_RU.md). Это catalog-only срез без активации входа.
