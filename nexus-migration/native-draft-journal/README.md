# Native draft journal protocol checks

Run on macOS; an initialized native checkout is not required:

```sh
python3 nexus-migration/native-draft-journal/run.py
```

The runner extracts the exact reviewed journal, transport and Mirror source
additions from the digest-pinned canonical patch into a fresh temporary directory.
If a native checkout is initialized, its source bytes and modes must match. It
compiles the journal with Swift 6 and warnings treated as errors. Its minimal in-memory `ValueBox`
test double checks the journal's own record protocol:

- Activation, source identity, repeated activation and preference-prefix fencing.
- Exact binary payloads, ordered changes, explicit JSON nulls, empty payloads and
  deletion tombstones.
- Rejection of wrong source IDs/fingerprints without pruning; idempotent valid
  acknowledgement and monotonic acknowledgement cursors.
- Retained metadata and pending records when a new journal object opens the same
  store; this is a protocol reopen, not a process-crash test.
- Batches limited to 64 entries and a 24 MiB ordinary batch budget, with tail
  records retained and no truncation of individual payloads.
- Durable acknowledgement receipts after payload pruning.
- An explicit capture-failure fence that keeps pending source records.

This test double does **not** prove SQLite durability, native transaction
atomicity, actual app callbacks or UI preservation. Those require the native
app build, isolated simulator scenarios and exact source/Rust comparisons in
the P7 verification report. The Rust sink, Swift bridge and simulator tests are
separate layers; passing this check does not transfer editor/send authority.

The same runner also extracts the exact private directory helper from the
reviewed `NexusLiveDraftMirror.swift` into a small host compilation unit. Four regression
groups cover first creation and repeated reopen without changing existing bytes,
0700 permissions, a canonicalized parent alias, and rejection of a leaf symlink
or ordinary file without touching its contents. This catches the actual startup
regression where a second non-recursive Foundation `createDirectory` threw
`NSCocoaErrorDomain` 516 after the bootstrap receipt had created the directory.
The production helper now inspects the inode, creates only when absent, safely
revalidates an `EEXIST` race and syncs the parent before use.
