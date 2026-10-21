# Swift → C → Rust: isolated storage probe

The adapter now makes real calls from Swift into Rust and SQLite using synthetic
data. It does not link or switch the existing app, change its design, import old
Feed files or send anything to a server.

## Run

From the repository root, on macOS with Xcode and pinned Rust 1.97.0:

```sh
python3 nexus-migration/swift-bridge/run.py
# Also compile and link Swift + C + Rust for iOS device and simulator:
rustup target add --toolchain 1.97.0 aarch64-apple-ios aarch64-apple-ios-sim
python3 nexus-migration/swift-bridge/run.py --apple-targets
```

The runner verifies both migration boundaries before Cargo runs, uses the exact
offline lock graph and explicit target/output paths, compiles Swift 6 with strict
concurrency and warnings as errors, and creates a new temporary private fixture
directory. It requires `CARGO_TARGET_DIR` to be unset and overrides build target
and target directory explicitly, so global Cargo configuration cannot make it
link a stale archive from a different directory. The deployment targets used by
this probe are macOS 13 and iOS 17. Temporary data and the executable are removed
after completion. No existing app database path is accepted by this runner.

Apple checks compile both Rust static libraries and link the production Swift
adapter with each archive into temporary unsigned device/simulator libraries.
Cross-linking is not an iOS runtime or shipping app integration test. The runtime
test executes the real Swift/C/Rust/SQLite stack on macOS.

## Versioned API and ownership

The C header is [include/nexus_core_bridge.h](include/nexus_core_bridge.h).
A caller submits one UTF-8 JSON request, receives an integer response handle,
queries its size, copies into its own buffer, then releases the response.
Copying or retrying with a larger output buffer never repeats the operation.
No Rust object pointer or allocation crosses the C boundary. Request pointers
are borrowed only for the synchronous call; valid pointer extents and absence
of concurrent modification remain C caller obligations.

Example request:

```json
{"version":1,"command":{"op":"open","path":"/private/fixture/feed.sqlite","account":"qa","actor":"self"}}
```

Every response has `version: 1`, `ok`, and either `result` or
`error: {code, reload_required}`. Session handles are monotonic process-local
integers and cannot be used after close or process restart. Paths/accounts are
not included in error diagnostics. Unknown fields/commands, duplicate typed
fields and unsupported protocol versions are rejected.

| Command | Purpose |
| --- | --- |
| `open`, `close` | Explicit separate database/account/actor; release storage ownership |
| `read`, `reload`, `checkpoint` | Read snapshot, explicitly recover fenced state, persist initial empty state |
| `publish_text` | Create a text post at an expected Feed revision |
| `save_text_draft`, `publish_draft` | Durable text draft with both Feed and draft revisions |
| `set_reaction` | Select/clear a typed post reaction at an expected Feed revision |

All mutations with content require the current Feed revision; stale autosaves
also require the current draft revision. They execute through
`FeedRepository::transaction`. A failed durable write never publishes its
candidate and fences subsequent reads/writes until explicit successful reload.
The text-only editor refuses an existing draft containing media/poll/title/tags
or other unsupported content. It changes text while retaining opaque metadata.

The request bound is 1 MiB for this limited text probe. Responses support a
64 MiB core snapshot plus envelope (72 MiB bound); there are at most 8 sessions
and 16 retained responses, with a 144 MiB response pool. Capacity is reserved
before command execution. These are probe/API bounds, not replacement product
limits. Whole-snapshot import, media, comments, polling and remaining Feed APIs
must receive their own complete bindings before any UI migration.

All calls are serialized by Rust's registry lock, and a database's owner lock
prevents a second repository from writing the same store. This favors a simple
auditable prototype; multi-account throughput and large-snapshot peak memory
have not been qualified for a live iOS application.

## Swift concurrency and cancellation

`NexusRustBridge` is MainActor-isolated. It sends immutable command data to a
dedicated serial worker, which alone owns the Rust session handle and executes
blocking storage calls. Successful data and errors return to MainActor.
The response adapter decodes only a minimal routing envelope with `JSONDecoder`
and returns original bytes. It does not run `JSONSerialization` over an entire
snapshot: doing so would reject valid arbitrary-precision extension numbers.

- Cancellation accepted before worker execution prevents the operation.
- Cancellation after synchronous execution begins does not roll back a commit;
  the result is returned, so callers can reconcile the actual outcome.
- `close()` immediately advances the session generation. Queued old operations
  are rejected; results/errors from an operation already running cannot update a
  newly selected account's UI. An in-flight old-account write may still commit.
- A transport failure is `transportOutcomeUnknown`, not a guaranteed rollback.
  Read/reload before retrying a mutation. A retried close accepts `session_closed`
  as confirmation that a previous uncertain close already completed.
- Call `close()` explicitly. Dropping an adapter also schedules handle cleanup,
  but deterministic lifecycle transitions must await close.

The process-wide C registry fails closed if poisoned by a panic. The application
must restart/reconcile; catch-unwind is not a promise to recover from memory
exhaustion, fatal signals or invalid C pointers.

## Checks

The Rust tests cover malformed/duplicate/unknown input, stale integer handles,
single database owner, failed write fencing/recovery, draft CAS, late autosave
after publication and exact preservation of opaque numeric metadata.

The Swift executable exercises the actual exported C ABI:

1. Publish, react, save/publish draft, reject stale revisions, close and reopen.
2. Cancel before execution; no record or database is created.
3. Force a database identity/write failure, verify fencing and unchanged state.
4. Change accounts and verify independent state and preserved original content.
5. Invalidate queued old-session work using deterministic test-only scheduling.
6. Reconcile a completed close whose first response was discarded.
7. Copy a response twice, reject undersized/null buffers and double release.
8. Read, mutate and reopen a snapshot with an opaque 400-digit integer unchanged.

The only direct fixture edit inserts that large number after the adapter closes
its own temporary database. It never edits app state. Production Swift is
separately typechecked without the test-only queue constructor.

Still required before current app integration: full typed Feed command coverage,
read-only legacy import with verified media mapping, real iOS Swift runtime
tests, lifecycle/background/low-storage tests, retention/encryption policy,
memory/latency measurement, and comparison against the saved UI baseline.
