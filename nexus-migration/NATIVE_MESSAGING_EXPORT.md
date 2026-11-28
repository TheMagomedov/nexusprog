# Native messaging export for migration qualification

The exporter is an additive, read-only bridge from the current native client.
It does not switch any screen, change the active writer, restore a draft, send
messages, fetch a resource, or activate a server. Create a fresh isolated QA
simulator, install the baseline app, and verify its absolute app/group container
paths differ from the original before copying any contents. A simulator clone
registration can retain original absolute container paths and is not sufficient
isolation. Copy only backed-up contents into the fresh verified containers; keep
their own registration metadata. Verify source/destination hashes before launch
and leave the original simulator and its containers unchanged.

## Invocation and output

Build the Debug simulator client and launch it with
`SIMCTL_CHILD_NEXUS_MESSAGING_EXPORT_ID=<fresh UUID>`. The process consumes
`NEXUS_MESSAGING_EXPORT_ID`; it cannot accept an arbitrary output path. The hook
requires the local testing account with peer ID 90000001 and rejects the
`--nexus-auth` route. Device and Release builds cannot activate it.

The hook runs after account loading and before local fixture backfills. It reads
the already opened account using its ordinary Postbox transaction queue. It
does not open another writable database instance. Account initialization itself
is still native app behavior, which is why qualification uses independently
verified QA containers and a before-launch backup.

Successful output is placed inside the app's Application Support directory:

```
nexus-migration-exports/<lowercase UUID>/export.json
nexus-migration-exports/<lowercase UUID>/messages.ndjson
nexus-migration-exports/<lowercase UUID>/drafts.ndjson
nexus-migration-exports/<lowercase UUID>/pending.ndjson
nexus-migration-exports/<lowercase UUID>/rawTables.ndjson
nexus-migration-exports/<lowercase UUID>/resources.ndjson
nexus-migration-exports/<lowercase UUID>/media/<SHA-256>
```

The package is written in a new private staging directory, then renamed into
place. Existing destinations are never overwritten. Failed runs leave a
`failed-<UUID>.json` receipt and do not publish a package. A native process crash
can leave a private `.partial-<UUID>` directory; its presence is not success.

## Isolated import qualification

After a successful export, the independent harness accepts only an absolute
private destination database path; a relative database path is rejected before
opening it. Use a new database directory for each dataset, never a native account
database or an already active writer:

```sh
python3 nexus-migration/swift-bridge/run.py --import-native /absolute/export/package /absolute/new/messages.sqlite /absolute/private/report.json
```

Keep the export, database, report and retained origin outside tracked source.
This validates isolated storage/reopen; it does not switch the application's
reader, writer, composer or sending pipeline.

## Manifest and identities

`export.json` contains:

```json
{
  "format": "nexus.messaging.export",
  "version": 1,
  "exportID": "UUID",
  "context": {"accountID": "native-account:<signed64>", "actorID": "peer:<packed64>"},
  "capturedAtMilliseconds": 0,
  "qualificationOnly": true,
  "source": {"kind": "postbox-qa-simulator", "fingerprint": "SHA-256", "nativeAuthority": true},
  "files": [{"kind": "messages", "path": "messages.ndjson", "sha256": "SHA-256", "bytes": 0, "records": 0}],
  "issues": [],
  "opaqueMediaResourceTypes": [],
  "capabilities": {"automaticSending": false, "liveComposerCaptured": false, "unknownCodecsPreservedAsRaw": true, "derivedMediaCachesIncluded": false, "resourceReferenceCoverageComplete": false, "projectionEncoderSelfTest": true}
}
```

File descriptors cover every stream and every deduplicated media payload.
Media descriptors use `kind: "media"` and omit `records`. A file hash covers
exact bytes, including each NDJSON newline. Each JSON record is limited to
8 MiB; over-limit records fail the export rather than truncate data. Raw native
rows are separately limited to 6 MiB before base64 expansion; complex projected
records may reach the JSON limit sooner. There is no whole-history 64 MiB limit.

IDs are strings, preserving signed 64-bit source values and namespaces. Chat
IDs are `peer:<packed64>`, thread IDs are `thread:<signed64>`, and message keys
are `message:<packedPeer>:<namespace>:<messageID>`. A missing thread is distinct
from a named thread. Draft seed identities are deterministic UUIDs over owner,
scope and source bytes. Import receipts must prevent a repeated export from
replacing a subsequently edited independent draft.

## Record streams

- **Messages:** direct canonical records with `accountID`, `actorID`, `chatID`,
  optional `threadID`, `messageKey`, `lane`, `order`, `text`, `attributes`,
  `media`, `flags`, optional `authorID`/`clientID`, and `source`. Order contains
  `timestamp` in Unix milliseconds, `namespace` and `id`. Original seconds,
  stable identities, grouping, tags, forwarding information and exact native
  row bytes remain under `source`. Only regular cloud/local/secret namespaces
  use lane `regular`; other namespaces retain an opaque named lane.
- **Drafts:** `{scope, document, source}`. `document` contains the deterministic
  identity, structured content and selection, all available native composer
  field families, and persisted/effective native projections. `source` retains
  exact outer row and internal bytes. Native decoders can ignore unknown fields,
  so decoded output is labelled `native_decoded_unverified`; decoding failure
  produces an opaque preserved document and an issue, never fabricated text.
- **Pending:** one `{messageKey, source}` per native unsent index entry. Source
  marks `awaiting_reconciliation` and `automaticSending: false`. Neither an
  unsent index nor a native acknowledgement flag authorizes an independent
  send/retry. Other pending actions remain raw evidence, not outgoing sends.
- **Raw tables:** exact selected native key/value bytes in base64, with table
  labels and an exact decimal `integerKey` for integer SQL keys. These are
  migration/recovery evidence, not independently implemented native codecs.
- **Resources:** opaque resource ID, source-relative filename, status
  `available`/`partial`/`missing`, role `original`/`partial`/`metadata`, and local
  copied hash/path/size where bytes exist. Availability means bytes exist; it
  does not certify decodability or complete network content.

Original history rows and the complete media table preserve unknown native
attributes and media. Per-attribute/media projections are explicitly labelled
`native-reencoded-projection`, because decoding and re-encoding is not proof
that unknown native fields survived. The original row is the recovery source.

The projection encoder intercepts native `RawObjectData` wrappers as
`{nativeTypeHash,nativeRawBase64}` and ordinary `Data` as base64. Sending these
wrappers to Foundation's ordinary JSON encoder would trigger a native
precondition failure. Each QA export first checks the real native wrapper in
nested keyed/unkeyed containers, optional/nil values, binary data and exact
signed/unsigned integer limits; `projectionEncoderSelfTest: true` in the
capabilities records successful preflight. This synthetic check does not imply
that a particular source container contained every kind of rich media draft.

## Consistency and scope

The new Postbox method streams all selected tables in one transaction. It
enumerates message and draft table keys directly, including hidden/draft-only
peers and thread-only drafts; the visible chat list is not the enumeration
authority. Selected tables cover peers, history/index, media, chat list/index,
peer/thread draft states, read states, history/thread holes, thread indexes,
pins/combined state, unsent/failed indexes, pending actions/metadata, custom tag
tables, and only the persistent-composer prefix in preferences. Credential and
keychain tables are excluded.

Primary local MediaBox files, including partial payloads and their metadata,
are copied without invoking fetch APIs. Files must be regular files, opened
without following symlinks. Each copy checks source identity, size and timestamps
before/after reading, and every source file is hashed again. A second read-only
Postbox transaction verifies the exact selected-source fingerprint before
publishing. A changed source fails the run; it is not repaired or overwritten.
The consistent transaction can temporarily occupy the native database queue;
this is qualification tooling, not a background production export scheduler.

Derived media-cache directories are excluded. Local available primary files are
preserved even when their codec is unknown. Image/file resource references and
audio/structured-media drafts receive explicit local availability checks;
other media resource codecs are listed in `opaqueMediaResourceTypes` and need
their own qualification before a complete resource-restoration claim. Resource
reference recursion limits also emit explicit issues. The current export never
claims exhaustive reference-codec coverage, even when all known files exist.

The launch exporter captures persisted state. Unsaved live editor state,
nonpersisted video preview frames and resolved transient objects are outside
this snapshot. Source preservation alone does not qualify an independent editor,
history renderer, media codec, outbox transport, or native UI cutover.

## P6 qualification snapshot

The isolated existing local account successfully exported 15 messages, 3 saved
draft states, 61 raw rows, 8 resource records and 8 media payload files (183,037 bytes). It contained
zero pending sends. The manifest reported no issues and the real native wrapper
encoder preflight passed. `liveComposerCaptured` and
`resourceReferenceCoverageComplete` remained false; zero reported issues is not
proof of exhaustive native codec or transient-state coverage. All three saved
draft states had empty projected text, no detected native raw media wrapper and
no observed recording state; other fields are not declared empty. Thus,
real nonempty/rich/media-draft restoration remains unverified. The native wrapper
preflight is synthetic coverage, not evidence that such a draft existed.

The original package passed actual Swift → C → Rust import, comparison of all
JSON fields/numbers, 5 history scopes and reopen. All 87 retained source records
are byte-identical; all 13 manifest file hashes match, including the 8 media
payloads. Seven resource records remain `available` and one remains `partial`;
preservation does not turn a partial payload into complete media. Further
qualification is tracked in [the P6 verification record](PHASE6_VERIFICATION.md).
Synthetic outbox scenarios
remain separate from this actual export; they do not turn zero real pending sends
into evidence for a live-send migration. Native writers remain authoritative.

A second, explicitly synthetic native-UI dataset also passed: the QA editor saved
and reopened a Unicode/newline marker (43 UTF-16 units), then the independent
bridge imported and reopened that exact draft state and receipt. All raw records
and retained file hashes matched. Messages, pending entries, resources and media
streams were byte-identical to the original export, confirming no Send action.
The [reproducible XCTest harness](native-messaging-ui/README.md) also verified the
native draft after export on the exact approved QA device. This adds one persisted
text-draft case; rich media/recording and unsaved live editor coverage remain open.

## Read a message by its stable identity

Open a native history read with the committed cursor and blob-key tables t4 and
t7, then pass its session and read ID to `messaging_native_history_read_message`.
The identity has a signed 64-bit `peerID` and signed 32-bit `namespace` and
`id`. Both index and history resolve in this pinned read. A missing ID returns
a null message. A present message index with a missing history record reports
an error. The outbox uses the same identity resolution.

Omitting `view` returns the original keys and payloads in base64. With
`"view":"preview"`, the response includes the index timestamp and incoming
direction, message text, author, forward information, flags, tags, stable and
group identifiers, thread, and counts of attributes, embedded media, referenced
media and custom tags. Object bodies are available through the raw view. Unknown
layouts and invalid lengths return an error. The same read can still retrieve the
raw record. Clients must retain 64-bit fields as integers and account for JSON
escaping when sizing a preview response.

On 28 November 2026 the original Swift reader and the Rust preview returned
equal projected fields on all 16 retained messages from five conversations,
including seven incoming messages and nine outgoing messages. The separate app
export also matched the 15 records shared with that export. The retained sample
contained three attributes and no forwards or media. Binary test cases cover
forwarded metadata, media sections, truncation and rows preceding custom tags.

To read one object, pass `"view":{"object":{"section":"attribute","index":0}}`.
The four sections are `attribute`, `embedded_media`, `referenced_media` and
`custom_tag`; the index is zero-based within that section. The response under
`message.object` contains `bytesBase64` for a length-delimited object, or a
signed 32-bit namespace and signed 64-bit ID for a media reference. An empty
object has an empty base64 string. An index past the end yields a null object.
The reader validates the complete row before exposing any object. Parity on the
retained sample was byte-exact for all three stored attributes. Binary fixtures
also cover opaque embedded bytes, signed references, custom tags and empty values.

## Read a stored media descriptor

Use `messaging_native_history_read_media` with the history session, the pinned
`read_id` and `id` containing a signed 32-bit `namespace` and signed 64-bit
`id`. Include t6 with `blob-v1` when opening the read. For a message and its
media, request t4, t6 and t7 together and reuse that read ID.

The response includes the same cursor and ID. A missing record returns
`media: null`. A `direct` entry returns the original encoded root object in
`bytesBase64` and the signed `referenceCount`. A `messageReference` entry
returns the stored `messageID` and `timestamp`. The reader validates type,
lengths, root framing and the end of the record, and preserves opaque class
data. Malformed or unfamiliar framing reports a conflict. A descriptor
describes what the database stores. File availability and delivery require
separate checks.

The 28 November 2026 comparison used copies of the retained account database
with its WAL and its matching Rust history store at cursor 461. All three t6
rows matched via the C ABI, including every object byte (338, 339 and 341 bytes)
and all three reference counts (2). The same pinned read retrieved a message
whose bytes matched t7. The original files retained their SHA-256 hashes.
The retained t6 rows were direct objects. A binary fixture covers the historical
message-reference layout, signed limits, malformed lengths and unknown tags.
