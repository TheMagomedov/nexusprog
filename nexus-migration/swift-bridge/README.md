# Swift → C → Rust adapters

The production `RustFeedRepository` conforms to the unchanged Swift Feed protocol.
Posts, comments, reactions, polls, collections, subscriptions, preferences, drafts,
moderation, roles, pagination and media ownership are implemented by the independent
Rust domain and storage. Swift remains responsible for presentation, Foundation
locale comparison, ImageIO and AVFoundation codecs. The old `LocalFeedRepository`
is used by the parity executable as an independent contract oracle.

## Run

On macOS with Xcode and Rust 1.97.0:

```sh
python3 nexus-migration/swift-bridge/run.py
rustup target add --toolchain 1.97.0 aarch64-apple-ios aarch64-apple-ios-sim
python3 nexus-migration/swift-bridge/run.py --apple-targets
```

The runner verifies the migration boundary, uses locked offline dependencies,
prepares symbol-isolated Apple archives, and compiles Swift 6 with strict
concurrency and warnings as errors. Host runtime tests use new synthetic temporary
containers only. macOS 14 and iOS 17 are the minimum deployment targets. No app
or simulator database is opened by the parity executables. The explicit P6
import mode below accepts only a published, checksummed export package.

The Apple option compiles and links the actual production Swift adapter with the
C/Rust archive for device and simulator. Cross-linking is distinct from running
the full application on iOS; that check is performed by the native integration
workflow. No server connection is introduced here.

## Protocol and ownership

[The C header](include/nexus_core_bridge.h) exports call, size, copy and release.
A caller submits one UTF-8 request, obtains an integer response handle, copies the
result into caller-owned memory and releases the response. Copying a response
never repeats its operation. No Rust object pointer or allocation crosses C.

Requests have `{version:1, command:{op,...}}`. Responses have `version`, `ok` and
`result`, or `error:{code,reload_required,message?}`. Typed envelope fields reject
duplicates, unknown fields and unsupported versions. Document commands use the
independent domain's versioned DTO validation and preserve unknown document fields.

| Operation | Result / purpose |
| --- | --- |
| `document_open` | `session`, `revision`; explicit `path`, `legacy_directory`, `context`, optional JSON-string `seed` |
| `document_call` | `{revision,value}`; executes domain `snapshot`, `page`, `search_candidates`, `post`, `perform`, draft and publish operations |
| `document_import_media` | `{revision,value: FeedMedia}`; verified private staging `source` and metadata `media` |
| `document_media_path` | `{revision,value:{path}}`; validates descriptor ownership and file integrity |
| `document_discard_media` | Removes only unreferenced owned media after durable commit |
| `document_reload` | Reconciles durable state and clears a write fence on success |
| `document_export` | Writes a separate complete recovery package to a new directory |
| `document_close` | Releases the session and database owner lock |

`perform` carries the full `FeedAction` mapping. Dates are finite Swift reference
seconds, without epoch conversion. UUIDs are supplied explicitly. Returned DTOs
are decoded for display; the durable document never makes a roundtrip through
Swift Codable or Foundation JSONSerialization. This preserves opaque fields and
arbitrary-precision numbers that Foundation cannot materialize.

Requests and responses are bounded at 128 MiB; product manifests remain bounded
at 64 MiB. At most eight sessions and sixteen retained responses are allowed,
with a 256 MiB response pool. Response capacity is checked before mutation.
Media bytes pass through private staging files rather than base64 JSON.

## Persistence and concurrency

Each account has a separate Rust database directory beside its former account
directory. UTF-8 identity bytes use reversible hex encoding; long valid identities
are split into two path components. Rust records import evidence and hashes,
preserves the original manifest/media, and checks ownership before accessing
files. Existing data takes precedence over first-install fixtures. Unknown,
corrupt, changed or unsupported input fails closed instead of being replaced.

The Swift actor submits immutable bytes to a dedicated serial worker. This worker
alone owns the native handle, and blocking storage stays off the UI thread.
Foundation search/tag/history matching and the resulting Rust query execute in
the same queued work item, with a checked document revision. OS-localized matching
cannot race another queued mutation.

Cancellation observed before execution prevents the operation. Once synchronous
execution starts, cancellation does not pretend a durable write rolled back.
Close revokes queued work and rejects late results. Uncertain outcomes fence
further operations. An ordinary snapshot refresh reconciles durable state when
fenced; the failed mutation itself is never retried automatically. Explicit close
is available for deterministic lifecycle transitions; deinit also releases a
remaining handle.

New unreferenced media is reclaimed only after commit. Original import evidence
is retained for recovery. A separate recovery export includes current writes and
media without replacing the original account directory.

## Executable checks

`FeedParity.swift` exercises real Swift → C → Rust → SQLite calls and compares
unchanged Swift DTOs and query behavior with an independent legacy fixture:

- Unicode and maximum-length account identity, import and byte-exact media;
- localized search/tags, visibility, saved/collection filters and keyset paging;
- reactions, independent subscriptions, interests, history and reading anchors;
- comments, replies, edits, reactions, accepted answers, tombstones and drafts;
- polls, replacement/retraction of votes and idempotent publication;
- real AAC voice/audio codec inspection, waveforms and stickers;
- permissions, reports, appeals, moderation and scoped role grants;
- cancellation before commit, concurrent operations and CAS recovery on refresh;
- restart, account isolation, recovery export and 400-digit opaque fields.

`SQLiteCollision.c` deliberately defines incompatible global SQLite entry points.
The full parity executable links these alongside the isolated Rust archive; the
core must still use its own SQLite. This guards the native app's mixed database
linkage.

The existing `NexusRustBridge.swift` / `BridgeSmoke.swift` P3 probe remains a
regression suite for buffer ownership, stale handles, draft CAS, deterministic
queued cancellation, close reconciliation and large-number preservation. Its
text-only commands are not used by the production Feed UI.

## Isolated rich composer foundation (P5)

`MessagingDraftBridge.swift` and `MessagingDraftParity.swift` exercise the new
draft-only API on synthetic files. They are **not imported by the application**:
the native composer and its original storage remain authoritative. The exact
field inventory and ABI are in [MESSAGING_DRAFT_CONTRACT.md](../MESSAGING_DRAFT_CONTRACT.md).

The runner also compiles this adapter with strict Swift 6 concurrency, executes
its host checks, and cross-links it for Apple targets. Cases cover all native
composer field families, structural media/table/quote blocks, UTF-16 selection,
400-digit unknown metadata, account/chat/thread isolation, restart, duplicate
keys, idempotency conflicts, delayed asynchronous autosave after consume,
clear/consume receipts and cancellation before commit. Snapshot and result JSON
remain strings at the Swift envelope boundary to prevent numeric narrowing.

This check does not export the native database, import actual media, restore a
visible composer or submit messages. Consuming a draft only returns its payload;
atomic integration with a future independent outbox is a separate stage.

## Isolated history and outbox qualification (P6)

`MessagingStoreBridge.swift` and `MessagingStoreParity.swift` qualify the combined
Rust messaging store. They are not instantiated by native chat screens. The
regular runner checks atomic draft consumption/history/outbox creation, an actual
SQL insertion failure followed by reload and retry, stale autosave rejection,
restart during an in-flight attempt, receipt replay and server reconciliation.
Every result denies automatic network authorization; no test sends a message.

To verify a published native snapshot against a new isolated database:

```sh
python3 nexus-migration/swift-bridge/run.py --import-native /absolute/export/package /absolute/new/messages.sqlite /absolute/private/report.json
```

The exporter and its exact limits are documented in
[NATIVE_MESSAGING_EXPORT.md](../NATIVE_MESSAGING_EXPORT.md). Keep real packages and
reports outside Git. This mode hashes source files before and after import,
compares every message, draft and pending-source JSON field through Swift/C/Rust,
checks parent-chat and thread pages, closes/reopens the database, and verifies
repeat import. Unknown numeric lexemes and distinct UTF-8 Unicode keys remain
exact; Foundation's normalized string equality is not used for field parity.
The report contains aggregate counts and hashes rather than message content.

The source raw records and media are retained separately from decoded projections.
This does not establish an independent decoder, a restored live composer or a
production history renderer. Only persisted state is exported; active editor
capture and the production writer transition remain separate acceptance gates.

P10 adds the exact-source committed-history authority harness to the standard
runner, including DEBUG projection restoration and coalesced external-refresh
publication tests. The actual Swift/Rust history fixture also checks decoded-key
ordering, more than 512 rows, 32 MiB response continuation, rekeys/deletes and
read-lease lifecycle. These host checks remain separate from app UI qualification.
