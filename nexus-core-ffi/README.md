# Independent Nexus C boundary

This separate crate exposes the new Rust Feed repository to a small Swift probe.
It is **not linked into the current application** and never discovers or opens the
current client's data. The core remains `#![forbid(unsafe_code)]`; the only own
unsafe Rust here is the caller-buffer C edge in `src/lib.rs`.

The implementation uses exactly the approved core dependency graph. This crate
adds no external package, network client, copied native controller or build
script. Dependency license notices remain in `../nexus-core/THIRD_PARTY.md`.

The [Swift adapter and probe](../nexus-migration/swift-bridge/README.md) document
the API, cancellation, ownership and checks. The crate has its own locked
workspace and release profile with `panic = "unwind"`. Each C entry point catches
unwinding; a poisoned registry stays unavailable. Allocation failure, process
termination and invalid caller pointers are not recoverable exceptions.

```sh
cargo +1.97.0 test --manifest-path nexus-core-ffi/Cargo.toml --locked --offline
cargo +1.97.0 clippy --manifest-path nexus-core-ffi/Cargo.toml --locked --offline --all-targets -- -D warnings
python3 nexus-migration/swift-bridge/run.py --apple-targets
```

This is a bounded platform-adapter milestone, not complete Feed parity or a
production migration switch. Current screens, accounts, media and databases are
unchanged. The independently authored bridge is temporary probe infrastructure
until full command coverage, iOS runtime integration and migration verification
are complete.
