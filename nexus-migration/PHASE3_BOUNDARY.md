# P3: isolated migration tools and Swift adapter

This reviewed expansion preserves the immutable source checkpoint, its
`baseline.json`, the existing app, native patch, resources and source manifest.
It authorizes the following additions only; it does not switch the running app
or import any user database automatically.

| Surface | Scope |
| --- | --- |
| `nexus-core/` | Existing safe Rust domain/storage; still forbids all own unsafe code and FFI |
| `nexus-core-ffi/` | Separate standalone Rust workspace; a small C ABI and typed synthetic Feed adapter |
| `nexus-migration/swift-bridge/` | Swift caller and synthetic host verification; not linked into the app |
| `nexus-migration/legacy-feed/` | Read-only export/preflight and verified separate copy; no legacy repository load, cutover or deletion |
| Root `README.md`, `PROJECT_MANIFEST.md` | Two reviewed navigation/status edits, pinned by exact before/after SHA256 |
| Separate independent-core workflow | New boundary, exporter and bridge checks |

`phase3-approval.json` is itself SHA256-pinned in `check_boundary.py`. It records
the separate FFI manifest/lock hashes and the two exact document exceptions.
Every committed, staged and working-tree document must match an approved version;
symlinks, deletion, executable mode and hidden index entries remain disallowed.
The original baseline's allowlist stays unchanged. No general root-document or
native-source exception was added.

## Independent dependency graph

The FFI workspace depends only on `../nexus-core` plus the same exact serde and
serde_json versions/features approved for the core. Its locked registry graph
must match the complete approved core graph, including archive checksums.
Downloaded registry manifests and build/procedural-macro targets receive the
same validation as the core. Only the two independently written local crates
are permitted. No legacy package, alternate registry, added build script or
source include is authorized.

The exact manifest fixes the standalone release profile to `panic = "unwind"`
so the C shim can contain Rust panics. The core's own standalone profile remains
unchanged. This does not recover allocation failure, aborts, process termination
or an invalid C pointer supplied by a caller.

## Effects and memory boundary

Only `nexus-core-ffi/src/lib.rs` may contain the unsafe C shim. It accepts a
bounded caller buffer, returns integer handles and copies response bytes into
caller-owned buffers; Rust allocation pointers are not transferred. Every
unsafe block must retain a local safety explanation and a documented caller
lifetime/extent contract.

`src/engine.rs` performs safe typed request dispatch through the core API. It may
use explicit `std::path` validation and a synchronized handle registry, but no
direct filesystem, environment, process, thread, socket or SQLite API. Core
storage remains the only database owner. Synthetic tests may use disposable
filesystem/process/thread fixtures; `src/tests.rs` requires the explicit
`#[cfg(test)] mod tests;` gate. Network remains forbidden. New source
modules need explicit review of the scanner's permitted files.

The scanner is a conservative source/dependency review gate, not a semantic
Rust analyzer or OS sandbox. A passing guard is not proof of memory safety,
product parity or a release qualification.

## Verification order

1. Boundary regressions and `check_boundary.py --pre-fetch` validate approved
   source/manifests/locks before invoking Cargo fetch/build scripts.
2. Fetch both exact locked graphs, then validate offline metadata and build
   targets with `check_boundary.py`.
3. Format, Clippy and Rust tests run offline for each workspace. Python export
   tests use synthetic files only.
4. Apple targets compile both independent libraries. The macOS Swift harness
   exercises actual C calls on separate temporary databases, including
   reopening, stale mutations, cancellation and failure paths.

Apple cross-compilation is not an app launch. The Swift host harness is not an
on-device iOS memory/performance test. The visible Simulator continues to show
the preserved native client until a separately qualified UI adapter is ready.
