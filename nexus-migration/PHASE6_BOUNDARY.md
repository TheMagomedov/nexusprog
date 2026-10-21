# P6: native export and isolated independent messaging

Parent: `29e7d76e574dbffcdb1a3551d4aeee527cd1610b`, tree
`263869f236d749f362308c2cf2bc25b58e7b2884`.
This phase qualifies preservation of real native data and independently authored
rich messaging storage. The current native UI, message writer, composer and send
pipeline remain authoritative. There is no production switch, server activation,
message delivery claim or native-source retirement in P6.

## Exact source scope

Pure rich message/draft/import contracts and tests stay inside `nexus-core/`.
Filesystem and SQLite effects stay under `src/storage/` and `tests/storage_*.rs`.
The new independent `NXM1` database is separate from the existing application
databases; its own draft/history/outbox transaction is not a transaction with the
native sender. The only new safe FFI command module is `src/messaging.rs`.
The existing unsafe ABI ownership boundary and full 56-package P4 graph remain.

Native export is limited to these four reviewed paths:

- `submodules/Postbox/Sources/Postbox.swift`: one read-only snapshot entrypoint.
- `submodules/Postbox/Sources/NexusMessagingSnapshot.swift`: immutable raw snapshot DTO.
- `submodules/TelegramUI/Sources/NexusMessagingExporter.swift`: platform export,
  resource copying and private package publication.
- `submodules/TelegramUI/Sources/SharedAccountContext.swift`: one explicit,
  environment-controlled DEBUG simulator trigger after account loading and before
  local fixture backfills.

There is no visible UI, editor, design token, layout, animation or production
launch behavior change. Missing media, incomplete snapshots and unknown required
data prevent a complete restoration qualification; retaining opaque bytes or an
explicit issue is not proof that the app can use them. They must not be silently
omitted or replaced with empty records. Native credentials and key material are
outside this export scope.

The parent repository permits exact reviewed replacements only for the canonical
native patch, its CI check in `native-source-ci.yml`, and one exact `.gitattributes`
rule. That rule disables only `blank-at-eol` on the canonical patch artifact, whose
context includes unchanged upstream spaces; it does not change Swift whitespace
policy. No path wildcard is added.
The approval separately pins each native path's P5 origin and reviewed P6 bytes.
`check_native_phase6.py` replays both patches in disposable repositories and
rejects any other native delta, even if the whole canonical patch was repinned.
It also runs `git diff --check` on the actual four-source delta extracted from Git
blobs, independently of patch-artifact attributes; newly added whitespace errors
fail even when their hashes are reviewed. Its `--working-tree` mode also checks
the actual native checkout against replay.
Existing apply/reverse and mirror validation remain mandatory.

All P0–P5 baseline, approval, dependency and retirement records remain immutable.
The P6 overlay verifies each reviewed origin against the P5 parent and freezes
every other application input there. The native upstream and all nested gitlinks
remain pinned. Generated shared module mirrors are excluded from the patch and
must match the existing manifest; unrelated refreshes are not part of this scope.

## Data and authority gates

The export must take raw persisted drafts, thread state, history and pending
messages from one coherent read transaction. Media is copied outside that
transaction from explicitly retained resource references; identity, byte counts,
hashes and unavailable resources must be recorded and checked before publication.
A database snapshot cannot reconstruct transient live video frames, keyboard/IME
state or metadata omitted by native encoders. Such gaps remain explicit and
prevent claiming a complete active-composer migration.

Import runs only against a disposable or separate private NXM1 database. Preserve
the exact original export and raw payloads, unknown fields and native identities.
Reject wrong owners, future formats, duplicate/conflicting identities, invalid
resource paths and mismatched bytes without replacing current data. Round-trip
checks compare raw originals, normalized semantics, resource hashes and reopen
results; crash/failure tests must prove retry and preservation.

An internal draft-to-message/outbox transaction proves only independent local
atomicity. Connecting the app requires a separately reviewed single-writer
handoff, stable identity mapping, crash reconciliation, pending-send deduplication,
UI restoration and media ownership. Never consume the Rust draft and enqueue into
the native sender as two uncoordinated writes. No automatic fallback or dual
autosave is allowed after future authority transfer.

See [verification](PHASE6_VERIFICATION.md) and the
[complete independence ledger](FULL_MIGRATION_STATUS.md). This remains a partial
migration; inherited screens/resources, other subsystems and backend qualification
are separate unfinished work.
