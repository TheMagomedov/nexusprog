# Committed draft read protocol checks

```sh
python3 nexus-migration/native-draft-authority/run.py
```

The runner extracts the exact reviewed `NexusDraftAuthority.swift` and journal
source from the canonical patch. It compiles their byte-for-byte DTO/key and
snapshot/cache/publication-gate prefixes, before the native transaction
coordinator, with Swift 6 complete concurrency checking and warnings as errors.
There is no copied native table/getter implementation and no native checkout is
required. An initialized checkout must match the reviewed source bytes/modes.

Minimal key/peer/codec doubles let the own cache compile. They test cache key
identity, byte preservation and decoder-error propagation; they do not qualify
the real native codecs. A fixed snapshot fixture with an independently computed
SHA-256 checks Unicode/binary/empty/tombstone values, signed IDs, topic isolation,
source/cursor validation, duplicates/order, canonical base64, content tampering
and invalid records. Gate checks cover withheld events, ordered/reentrant and
concurrent submission, cancellation and post-open events.

This harness does **not** prove native transaction durability, receipt-before-view
publication, actual table routing, pending source replay or startup UI behavior.
Those require the full native build and isolated runtime proof described in
[PHASE8_VERIFICATION.md](../PHASE8_VERIFICATION.md). The DEBUG runtime proof
exercises actual getters after temporary native projection suppression inside
one unpublished transaction, with restoration before commit.

A separate optional check requires the initialized native checkout:

```sh
python3 nexus-migration/native-draft-authority/run.py --native-preferences
```

It verifies the final P8 mode/hash of `PreferencesView.swift`, copies those exact
bytes into a temporary build directory and compiles the real view methods with
minimal doubles. The test covers delayed stale operations against a newer
snapshot, nil/new scoped keys, fixed/prefix refresh and unchanged unscoped/legacy
behavior. No retained implementation is copied into the repository. Independent
CI keeps the default submodule-free runner. This focused method test does not
qualify a live external process racing with app publication or ViewTracker.
