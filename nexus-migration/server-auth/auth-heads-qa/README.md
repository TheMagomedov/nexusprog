# Auth storage crash qualification

Run the same offline entrypoint used by CI after fetching the approved locked
dependency graph:

```sh
python3 nexus-migration/server-auth/auth-heads-qa/run_auth_crash_ci.py \
  --manifest-path nexus-core/Cargo.toml \
  --output-root .local/auth-crash-qualification \
  --deadline-seconds 300
```

Each invocation creates a fresh evidence directory. It copies the four QA scripts
there, runs 15 protocol/artifact-selection/deadline selftests, and builds the
actual `nexus_core` library test target in its own Cargo target directory. Cargo
JSON must identify exactly one executable for the requested package, manifest,
library source and test profile. The executable's SHA256 is pinned before the
14 real crash cases run. No filename glob selects a possibly stale test binary.

Every real case uses three owned processes: preparation, a blocked transaction
checkpoint terminated with SIGKILL, and a fresh verifier. The verifier checks
disk state and recovery. No failed case is automatically retried, and no
existing application database, Keychain object or server endpoint is used.

The 300-second overall deadline includes selftests, compilation and workers.
Each SQL worker has an additional maximum 30-second deadline. The CI step cap is
six minutes. Logs, source hashes, selected binary identity, exact child-process
receipts and `ci-receipt.json` remain on success or failure. CI uploads these
artifacts for 14 days; intermediate Cargo build products are excluded.

Running only `cargo test` does not perform these external crash scenarios:
the no-request helper is inert. Protocol fake workers test the runner and must
not be counted as SQLite crash evidence. Direct protocol-unit invocation may
write test evidence beside its script; the entrypoint above keeps that evidence
in the newly owned output directory.

On 9 November, the active source passed all 15 selftests and all 14 real cases
in 27.099 seconds, including a fresh isolated test build. The ordinary core suite
also passed 449 tests, with one existing subprocess helper intentionally ignored,
and the FFI suite passed 28 tests. These results do not activate the new storage
route in the application; see [the integration boundary](../ACCOUNT_ADOPTION_STORAGE_RU.md).
