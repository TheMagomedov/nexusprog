# P5: additive rich composer draft foundation

Reference integration: `c6b247733b1810635bb1e800b8b0eae71b50bdbd`.
This scope adds independently authored rich draft state, durable storage, bounded
FFI and an isolated Swift contract harness. The current application composer,
message history, account ownership, UI and server activation remain unchanged.
This is not a complete messaging migration or permission to remove native code.

## Exact scope

- New pure domain code and tests under the existing `nexus-core/` boundary.
  Preserve structural rich content, selection, entities, reply/forward/edit
  state, recording descriptors and unknown metadata; do not reduce a draft to
  one text string. See [the draft contract](MESSAGING_DRAFT_CONTRACT.md).
- New local I/O stays under `nexus-core/src/storage/`, including
  `messaging_drafts.rs`. Storage tests keep the `tests/storage_*.rs` convention.
  Domain code receives identifiers, timestamps and requests explicitly.
- The only additional safe FFI module is
  `nexus-core-ffi/src/messaging_draft.rs`. Existing engine dispatch and boundary
  tests may call it. Unsafe C conversion stays in `src/lib.rs`; the safe command
  module cannot use filesystem, threads, network, process, environment, SQLite
  directly, or source inclusion from another implementation.
- `nexus-migration/swift-bridge/MessagingDraftBridge.swift` and
  `MessagingDraftParity.swift` exercise the new ABI on disposable containers.
  They are not a production composer adapter or an importer of actual messages.
- No new dependencies, features, registry sources or build scripts are approved.
  Both workspaces retain the exact 56-package P4 dependency graph.

`phase5-approval.json` is separately digest-pinned. P0 baseline, P2 dependency
approval, P3 approval, P4 approval/dependencies and Dart retirement evidence remain
byte-identical. P5 grants **no existing application-file exceptions**. In addition
to all earlier checks, the guard compares every non-migration committed/index/
working-tree path against the current P4 integration checkpoint above. An older
P4-approved state cannot silently restore the previous writer or change the UI.
The existing native patch remains pinned; its canonical replay remains required.

This additional checkpoint does not allow bypasses through hidden index flags,
symlinks, mode changes, neighbouring files, arbitrary FFI modules or source-path
attributes. Guard mutation tests cover those constraints and P5's exact scope.
The current native source fork remains an intentional temporary runtime dependency;
the new core does not import or link its implementation.

## Verification and further activation

The new domain/storage/bridge tests must cover account/actor/chat/thread identity,
rich structural data, UTF-16 boundaries, exact unknown numbers, bounded inputs,
reopen, expected revisions, repeated request identity, conflicting retries and
late saves after clear/consume. A failed or uncertain commit must not publish a
candidate or automatically replay it. Consume is not message delivery and is not
yet atomic with a future message outbox. A media descriptor does not prove that
its referenced bytes have been copied safely.

Before the active composer can switch, another reviewed scope must supply a
consistent native export (including transient live fields), media ownership and
checksums, reversible identity mappings, lossless import/recovery, old/new writer
ownership and visible restoration/keyboard tests. Native Postbox and MediaBox are
not the old standalone Swift database. Passing that older package's tests alone
cannot demonstrate preservation of the current native app.

The full programme is tracked separately in [FULL_MIGRATION_STATUS.md](FULL_MIGRATION_STATUS.md).
It requires independently authored Swift/UIKit or SwiftUI screens matching the
accepted design, in addition to Rust logic. Keeping inherited views temporarily
preserves the current interface; those views cannot be counted as a completed
independent UI. Source, resource and third-party provenance remain separate gates.
