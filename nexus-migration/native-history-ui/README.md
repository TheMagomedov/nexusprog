# Live history fixture checks

This opt-in XCTest runner exercises actual enqueue and deletion in a copied,
disposable, offline preview account. Preserve a baseline of the original device
and use a separately prepared Nexus QA simulator. The installed application and
both containers must belong to that exact, already booted device.

The private receipt uses the established native-draft device validator and adds
explicit authorization for this history fixture. It must contain these fields:

    {
      "deviceID": "<approved QA UUID>",
      "deviceName": "<exact Nexus QA simulator name>",
      "bundleID": "com.nexuscorp.chat.telegram-preview",
      "syntheticNativeDraftAuthorized": true,
      "syntheticNativeHistoryAuthorized": true
    }

Run one test at a time:

    python3 nexus-migration/native-history-ui/run.py --receipt PRIVATE_RECEIPT --mode baseline
    python3 nexus-migration/native-history-ui/run.py --receipt PRIVATE_RECEIPT --mode enqueue
    python3 nexus-migration/native-history-ui/run.py --receipt PRIVATE_RECEIPT --mode verify
    python3 nexus-migration/native-history-ui/run.py --receipt PRIVATE_RECEIPT --mode delete

The runner validates the receipt, booted simulator and application/container
registration before and after execution. XCTest also checks the supplied device
identity before launching the app. Parallel simulator cloning is disabled. A
successful result must contain exactly one passing, non-skipped test on the
approved device.

Baseline records the chat layout and requires the synthetic message to be absent.
Enqueue refuses existing composer text or the synthetic message prefix, pastes
the Unicode marker and taps the actual Send button in the offline demo group.
It checks the bubble and cleared composer, restarts the app and checks again.
Verify reopens the same synthetic message without changing its text. Empty
composer text alone does not establish absence of rich draft state; prepare and
inspect only the disposable offline fixture.

Delete opens the synthetic bubble's context menu. Its action rows lack usable
accessibility labels, so the test uses Vision OCR on the current screenshot. It
requires the synthetic message prefix and one exact Delete label before tapping
that observed label. It handles the local confirmation when present, waits
through the Undo grace period and verifies absence after restart. It never clears
global history or uses message multi-selection.

Optional --fail-history before_apply, after_apply or after_chunk requests one
simulated mirror failure per app process. The flag also applies to launches made
by the restart checks. Inspect retained failure/retry receipts and native/Rust
byte parity separately; a UI pass does not prove that an injection occurred.

Logs, screenshots, accessibility attachments, copied projects and result bundles
remain under ignored nexus-migration/.local/native-history-ui/. Do not commit
those artifacts or account content. These checks qualify the synthetic local UI
scenario; they do not establish Rust read authority, network delivery, full
corruption recovery or a complete application migration.
