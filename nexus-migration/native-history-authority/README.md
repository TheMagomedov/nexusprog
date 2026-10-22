# P10.1 synchronous history read provider checks

Run `python3 nexus-migration/native-history-authority/run.py --debug` from the repository root after the exact P10 native approval has been refreshed. The extractor materializes only the reviewed own journal DTOs and complete authority implementation from the canonical patch. No initialized native checkout is required, and no retained table implementation is copied into this harness.

The harness compiles the full production cache, ValueBox decorator and coordinator with Swift 6 strict concurrency and warnings as errors. Small platform, journal and codec doubles supply the surrounding application boundary. It checks:

- Actual committed point, range, key-only, scan and count reads after removing the retained projection; absent rows and empty payloads remain distinct.
- Raw binary order, exclusive query bounds, ascending and descending traversal, callback stop, accepted-row limits, and the native count API's reversed-bound behavior.
- Read-your-writes for insertion, overwrite, deletion, empty values, copy, byte reads/writes and inclusive bulk deletion with reversed endpoints.
- Complete immutable snapshot limits: 128 MiB of decoded keys and values, 1,000,000 rows, 1 MiB per key and 8 MiB per value. Exceeding a limit rejects promotion; it never exposes a truncated history.
- Exact source/draft cursor hydration, unchanged-cursor cache reuse, native-version fencing, and rejection of query IO failures, missing rows, wrong scope or cursor, and failed read-lease release before provider installation.
- Coalesced publication of a captured insert followed by an external edit, deletion or ID change: one final notification for history, point-message, chat-list and unsent observers, with no transient stale payload or pending membership. Immediate legacy notifications, nested batches and reentrant callbacks retain their behavior.

The synchronous native read API cannot propagate storage errors safely from the middle of a caller's mutation. Therefore P10.1 performs all Rust IO before invoking the caller, installs a complete verified bounded memory snapshot, and serves that snapshot plus staged writes without Rust IO. The durable journal remains write ingress. History codecs, associated data, FTS, unsent membership and sending retain their existing implementations and ownership.

These host checks do not replace the application build, real database projection-suppression proof, scrolling/restart tests, or injected publication-failure checks. The DEBUG branch is typechecked and its suppression/restoration paths exercised with platform doubles using `--debug`; the real native decoder proof runs only in the isolated simulator through `NEXUS_HISTORY_AUTHORITY_PROBE=1`. Runtime fault injection uses `NEXUS_HISTORY_AUTHORITY_FAIL_ONCE=before_apply` or `after_apply` after successful promotion. Both must withhold transaction completion until recovery.
