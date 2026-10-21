# Phase 2: isolated storage and Feed domain

Historical P2 boundary. The additive [P3 extension](PHASE3_BOUNDARY.md) now permits
the separate FFI workspace and two exact-hash navigation document updates. The
original app checkpoint and dependency approval below remain unchanged.

This phase adds an independent Rust implementation. It does not link Rust into the
shipping Nexus client, replace any current Swift/native storage, or change the app
or its appearance. The original client retains its existing licenses and notices.

## The app baseline remains immutable

The checkpoint is `d99a1e7282567de49d2fc83d2119232684ead876`
(`nexus-pre-rust-20261020`). `baseline.json` is unchanged and its complete bytes are
pinned by the boundary guard. The existing 2,610 tracked paths remain protected,
including the native gitlink, canonical integration patch, Swift sources, source
manifest, build configuration and existing workflows.

Only additions/changes under `nexus-core/`, `nexus-migration/`, and the separate
`.github/workflows/independent-rust-core-ci.yml` are allowed. The guard compares
the checkpoint with the current commit, index, and working tree separately. A
staged revert cannot conceal a committed change, and restored working-tree bytes
cannot conceal a staged change. Deletions, mode changes, outside untracked files,
and hidden assume-unchanged/skip-worktree entries are rejected.

The native checkout can retain its expected patched worktree, but its gitlink
must remain at `6ad963e5b62d354da79040f388ae2b9132fb17b8`.
The existing `telegram-integration/scripts/verify_source_snapshot.py` remains the
separate native patch/source replay check; this Rust guard does not duplicate or
replace it. Historical build 259 receipt hashes identify existing evidence only:
they do not qualify a new build, and private receipts are not required in CI.

## Exact dependency approval

The new core no longer has a zero-dependency graph. P2 explicitly approves:

| Direct dependency | Exact version | Requested features |
| --- | --- | --- |
| `rusqlite` | `0.40.2` | `bundled` |
| `fs2` | `0.4.3` | defaults |
| `serde` | `1.0.228` | `derive` |
| `serde_json` | `1.0.150` | `arbitrary_precision` |

Default features remain enabled for all four. Versions use Cargo's exact `=`
requirements. No additional dev/build/target/workspace dependencies, dependency
overrides, alternate registries, Git/path dependencies, or root feature switches
are approved.

`approved-dependencies.json` records the exact lock SHA256, direct manifest
entries, and all 45 external registry packages in the complete locked graph.
This graph includes target-specific Windows/wasm packages; it is **not** a claim
that all 45 packages are linked into an iOS artifact.

Each record includes the package version, registry source, archive checksum,
declared license, normalized registry manifest hash, and hashes/relative paths
of its build-script or procedural-macro targets. The approval file itself is
pinned in `check_boundary.py`. Updating a dependency requires explicit review of
the changed lock, approval record and guard pin; regenerating a lock alone fails.

The approval currently contains 16 dependency build-script targets. These are
allowed only for the recorded packages, paths and source hashes. The core itself
cannot have a `build.rs`, a custom-build target, a procedural macro, an FFI
boundary, `unsafe` code, native `links`, or a local Cargo configuration override.
Approved dependencies such as SQLite's bindings contain their own native code
and unsafe implementation; the own-code prohibition does not claim otherwise.

Checksums and declared licenses provide reproducible provenance, not a legal
opinion, vulnerability audit, clean-room certification or memory-safety guarantee.
Third-party notices are maintained separately in `nexus-core/THIRD_PARTY.md`.

## Effects stay inside explicit modules

| Location | Permitted additional effects |
| --- | --- |
| `src/storage.rs`, `src/storage/**` | `std::fs`, `std::io`, `std::path`, explicit platform filesystem APIs; `rusqlite` and `fs2` |
| `tests/storage_*.rs` | Above plus `std::env`, `std::process`, `std::thread` for disposable fixture/crash/concurrency tests |
| Other own Rust sources, including Feed domain and repository | No direct filesystem/database/environment/process/thread effects |

Network APIs remain forbidden in all own Rust code, including storage tests.
Storage accepts an explicit caller-provided database path; it must not discover
or migrate an existing client database, scan root directories, infer an account
from a home directory, or silently open app storage. Test processes operate only
on synthetic, disposable test databases.

The scanner handles qualified and grouped imports, denies root `std` aliases or
globs that would conceal effects, and rejects source `include!`/`#[path]`,
compiler environment expansion and symlink escapes. It is a conservative review
gate, **not a Rust semantic analyzer or an operating-system sandbox**. Runtime
path validation, database ownership, locking, recovery and fail-closed behavior
are storage contract/test responsibilities. New syntax or capabilities require
review rather than bypassing the gate.

## CI sequence and honest results

1. Run the boundary regression tests and `check_boundary.py --pre-fetch`.
   This checks the unchanged app baseline, own sources, manifest and exact lock
   without executing Cargo or any dependency build scripts. Its result is
   `PREFETCH_VALIDATED`, not a full graph PASS.
2. Run `cargo +1.97.0 fetch --locked` against the independent manifest.
3. Run the complete guard using `cargo metadata --locked --offline`, checking
   the downloaded registry manifests and explicitly approved build targets.
4. Run formatting, Clippy, unit/integration tests and doc tests offline on the
   pinned Rust 1.97.0 host toolchain.
5. On macOS, check the library for `aarch64-apple-ios` and
   `aarch64-apple-ios-sim` with the same approved/fetched graph. This compiles
   independent Rust/SQLite code without building or linking the Nexus app.

The manifest still declares Rust 1.85 as its MSRV. The pinned 1.97.0 CI checks do
not constitute a separate MSRV compatibility test.

The Python regression suite uses temporary repositories and synthetic metadata;
it never changes the real app or launches UI. It covers committed/staged/working
tree tampering, native pin changes, dependency/version/feature/checksum/source
changes, added build scripts, unauthorized effects and source escapes.
