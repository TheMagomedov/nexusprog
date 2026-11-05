# Provenance of the new domain module

Created: 2026-10-20. Baseline product: native Nexus build 259.

- `src/lib.rs`, `src/outbox.rs` and `tests/outbox_contract.rs` were newly authored
  for this migration from generic requirements: account-scoped identity,
  idempotent submission, explicit authoritative acknowledgement, stale-response
  rejection, cancellation, and reconciliation of ambiguous outcomes.
- No native-source files, message serializers, Postbox code, transport protocol,
  old Swift reducer, E2EE implementation, UI implementation or assets were copied
  or mechanically translated into this crate.
- Phase one had no third-party Cargo dependencies. Phase two adds independently
  authored `storage`, `feed` and `feed_repository` implementations, synthetic
  contract tests, and explicitly reviewed rusqlite/fs2/Serde dependencies.
  No current client database decoder, serializer or source implementation was
  copied into these modules. The new snapshot format is not a legacy importer.
- The core has no own build script, network fetcher, FFI or unsafe block.
  Storage alone performs explicit local I/O. Approved dependencies do contain
  native/unsafe code and build scripts; this is recorded, not hidden.
  Rust's standard library/toolchain and OS/runtime retain their respective terms.
  Dependency versions/checksums/build targets are pinned in
  `../nexus-migration/approved-dependencies.json`; notices are in `THIRD_PARTY.md`.
- The current app and the earlier Rust E2EE module are outside this crate.
  Their licences, provenance records, obligations and history remain intact.
- No claim of a legally certified clean-room process is made. Participants have
  inspected the existing project. Source separation and original implementation
  must be assessed along with contributors' provenance before an independent
  commercial distribution is claimed.
- The repository's existing derivative application is not relicensed by creating
  this directory. No final distribution licence or copyright ownership of
  unrelated contributors is assigned here.

Future changes must record the source of algorithms, dependencies, bindings,
schemas and assets. A rewrite in a different language is not by itself evidence
of independent authorship. Reference implementations belong outside production
dependencies. Behavioural parity tests must use synthetic, non-personal data.

## Phase four dependency record — 2026-10-21

The current graph extends the retained phase-two approval with Unicode grapheme
segmentation, canonical comparison normalization and SHA-256 media/import integrity. Exact versions, registry archive
checksums, manifest hashes and build targets are recorded separately in
`../nexus-migration/phase4-dependencies.json`; the previous approval is immutable.
The eleven added packages are third-party implementations with notices recorded in
`THIRD_PARTY.md`. Their inclusion does not make third-party code Nexus-authored.
The only new build script is the pinned compiler-version cfg probe in
generic-array 0.14.7. No messaging-client package is added.

## Server authentication domain — 2026-11-05

`src/server` is independently authored from the user-supplied backend OpenAPI
and handoff documents retained in `../nexus-migration/server-contracts-20261028/`.
It models request intent, authentication/session transitions, stale callback
rejection and credential-vault acknowledgement. It does not copy the earlier
Swift authentication implementation and adds no dependency or network effect.
The archive has untyped authentication success schemas; the accepted response
subset and remaining live-fixture verification are explicit. Unit tests do not
establish a working deployed login, completed iOS integration or server parity.
