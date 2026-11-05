# Native producer qualification

This harness exercises the real editor, Send action and pasted-image attachment
or explicitly bound synthetic gallery attachment on a copied **offline** Simulator. The app's existing visual layout
is used throughout. It does not activate a production server or claim remote
delivery. Native dispatch is held using the existing DEBUG fixture hook.

The XCTest runner talks only to a token-protected verifier bound to loopback.
That verifier reads committed NXC SQLite transactions and owned media files. It
never changes a database, grants dispatch or acknowledges an operation. The
test cannot proceed to a deliberate process restart before the corresponding
durable witness has been verified. Waiting a fixed delay is not proof of commit.

Run these modes in order with the same private scenario file:

```sh
python3 nexus-migration/native-producer-ui/run.py \
  --receipt nexus-migration/.local/phase13-20261028/qa-receipt.json \
  --baseline-group nexus-migration/.local/phase13-20261028/pre-p13-backup/group \
  --scenario nexus-migration/.local/phase13-20261028/producer-ui-scenario.json \
  --mode edit-held
```

Repeat with `--mode recover-held`, `--mode send-current`, then `--mode image`.
For the separate gallery entrypoint, supply `--gallery-seed /absolute/private/fixture/gallery-seed.json`
from the first mode onward and use `--mode gallery` instead of `image`. The
scenario permanently records the chosen entrypoint. A gallery pass never
qualifies Paste, and failed Paste runs remain failed. The seed binds the exact
QA device, sole imported photo UUID, source/imported SHA-256, six preserved
system sample assets and the observed localized accessibility label. These
checks are specific to the fixed iPhone 17 Pro/iOS 26.5 QA fixture.

Continue with `admit-held`, `admit-recover`, `commit-held`, `commit-recover`
to qualify both post-admission crash windows. Finally run `unchanged-held` and
`unchanged-recover` to test the unchanged prepared draft across startup.
The exact authorized QA device must already be booted and have the newly built
app installed. The harness refuses to use another device or reuse a passed
intentional-send mode. Do not delete the scenario manifest and rerun a failed
case blindly: inspect its committed checkpoints and exact synthetic markers.
The copied-device receipt must explicitly bind `syntheticProducerScope` with
`accountID`, canonical decimal `peerID`, and `threadID: null`. Before the first
UI action, the harness proves that exact baseline editor is empty, including
structural content, selection, reply, forwarding, edit state and media. The
first committed draft witness must match the receipt scope. Other accounts,
peers and threads cannot qualify that target.

Fresh text scenarios use printable ASCII typing without Return. The original
Unicode baseline drafts remain covered by byte-for-byte preservation, and the
attachment case exercises the real Paste action separately via Command-V. An explicit failure
latch stops further actions when XCTest resumes an async method after recording
an event-synthesis error; `continueAfterFailure=false` alone is insufficient.
Replacing an exact synthetic marker uses the hardware-keyboard Select All
shortcut and Delete, followed by an exact empty-value check. This avoids relying
on a long-press menu that may be absent for a multiline selection; all durable
generation and duplicate-send checks remain unchanged. Image pasting verifies the
exact synthetic caption before dispatching the standard keyboard Paste action;
the existing end-caret is preserved so a second tap cannot open spell checking.
Before any Send action, the copied English-language fixture must expose the
actual Message Preview, exactly one photo thumbnail and its visible exact
caption. A missing preview stops the test without sending caption-only text.
It still requires the real attachment preview, image media type, owned leases,
caption, committed receipt and unchanged identities after restart. No UI menu
availability is treated as evidence that a message or image was sent.

The gallery mode opens the actual attachment button and selects only the
SHA-bound synthetic photo. A pre-granted Photos permission can still produce
an iOS 26.5 system prompt; only the observed explicit full-access button is
handled before another app action. Permission UX is not claimed as qualified.
The fullscreen legacy picker lacks labels for its selection and Send buttons;
observed control centers are used only after checking the fixed screen size,
exact destination, exact caption and rendered synthetic image pixels. Before
Send, the visible selected-count label/frame and blue/white selected badge
pixels must prove one image. The static count is not itself a tappable target.
This legacy accessibility gap is retained as a product issue, not hidden by QA.
The real image/lease/receipt/restart checkpoint requirements remain identical
for Paste and Gallery. No app database or internal selection API is modified.

Before any composer edit or attachment entry, the visible exact target header
must be verified; matching a chat-list row or message author is insufficient.
A pending system alert refuses navigation before a stale tap can reach another
peer. Exact synthetic-draft and durable scope checks remain in addition.

For an explicitly reviewed failed first run, diagnostic `recover-held` may use
`--recover-observed-state /absolute/private/run-directory`. This validates its
failed XCTest result, all five durable checkpoints, the exact current prepared
operation and A/B/A generations. It does **not** mark `edit-held` passed. The
manifest permanently records the failed prerequisite. Full-chain qualification
requires a fresh copied QA device/scenario; a diagnostic recovery cannot replace
it.

The cases cover:

- Persist A, tap Send at the durable prepare hold, tap Send again, then edit
  A → B → A. The same operation must be reused, and the three editor generations
  must remain distinct. The second tap requires a new DEBUG hold `invocationID`
  for the same operation; the first tap's stale status cannot qualify it.
  Preparing an operation must not consume its draft.
- Restart and replay the prepared original A. It must create one projected
  message while retaining the newer A draft. A second restart must retain the
  same client, random and native identities.
- Intentionally send the newer A. It must consume only its submitted witness,
  acknowledge the native projection, clear the editor and remain cleared after
  restart. Exactly two A messages are expected because there were two deliberate
  editor actions; duplicate taps must not add another.
- Paste a newly generated synthetic image with a unique caption. Verify the
  typed image member, owned local resource IDs, all lease sizes and SHA-256
  values, committed receipt and stable identities across process restart.
- Stop after Rust admission, before native projection. The original generation
  is consumed in Rust, the projection receipt is absent in both stores and the
  visible editor is still present. Restart must project exactly once and restore
  the cleared editor, with unchanged stable command and member identities.
- Stop after native commit, before Rust acknowledgement. The same-transaction
  native receipt must exist, the Rust receipt must be absent and the visible
  editor must still be present. Recovery must adopt the exact pre-crash native
  IDs, with no duplicated history entry; a second restart must be idempotent.
- Prepare a send without editing its original draft, stop and restart. Once
  that original operation projects, both the current durable draft and visible
  editor must be cleared. Recreating the controller must not turn the unchanged
  old text into a fresh unconsumed editor generation.

Each passing mode checks that original backed-up message rows, all untouched
peer/thread interface rows and original local media are byte-for-byte unchanged.
The explicitly authorized, originally empty target interface may update its
timestamp and input-language metadata after intentional UI editing. A separate
narrow exception permits the observed empty paragraph → canonical empty
`blocks: []` encoding only when its complete input bytes match this scenario's
own durable consumption projection. The version-1 projection wrapper, account,
peer/thread, editor/draft/generation/revision/hash, prepared/admitted operation,
source epoch, fingerprint, synthetic caption and applied native receipt are
checked. A previous acknowledged projection is eligible only in the explicitly
sequenced subsequent hold modes. `commit-held` separately requires its exact
native commit and absent Rust acknowledgement; no generic missing-ACK fallback
exists. Preparation alone cannot authorize normalization.

A fail-closed decoder proves the entire original empty schema, all known fields
in the projected empty schema, and every unchanged raw field/order. Unknown
schemas/types/extra fields, nonempty content, reply/forward/edit/media/selection
changes and missing rows fail. The report separately records
`byteExactOriginalDraftRows`, `permittedEmptyEditorMetadataUpdates` and
`permittedCanonicalEmptyInputProjections` with operation/receipt/projection hash.
Neither metadata changes nor canonicalization are reported as byte equality.
This check follows all durable checkpoints and a passing XCTest.
Prior failed runs retain their original result; a verifier correction requires
a fresh copied fixture and the complete sequence again.

The baseline is bound to the
copied-device receipt, its exact backup directory and the original file
manifest. Every durable DB/WAL/media file hash and the complete file inventory
are verified. SQLite `-shm` files are explicitly excluded from byte hashes:
they are rebuildable indexes that SQLite may update even for a read-only
connection. Baseline SQL queries use private copies of DB and WAL to avoid
changing those indexes again. This is additional evidence, not a substitute for
the full history/draft preservation and visual comparison checks. The UI tests
capture screenshots in their private `.xcresult` bundles. All manifests, logs,
receipts and copied test projects remain under ignored `.local/` paths.

The harness edits only an empty editor or the exact synthetic markers from its
manifest. It does not clear arbitrary drafts, delete messages, reset history,
overwrite resources or rewrite existing fixture databases. Image selection is
limited to a generated clipboard image or the uniquely bound imported synthetic
Gallery photo; the existing six Simulator sample photos are never selected.

Run the read-only verifier regression checks without a Simulator:

```sh
python3 -m unittest discover -s nexus-migration/native-producer-ui -p 'test_*.py'
```
