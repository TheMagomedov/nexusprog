# Native draft qualification

This narrow XCTest harness checks a synthetic unsent draft through the current
native editor. It does not switch the native writer to Rust, send a message,
exercise forwarding, activate authentication, or qualify media editing.

Use only a separately created, verified QA simulator containing a copy of the
local preview. Do not copy Apple container-registration metadata. The application
and app-group paths must both resolve inside that QA device. Keep the original
device unchanged. The tested application must already be installed and booted.

Create a private receipt outside tracked files with these fields:

```json
{
  "deviceID": "<approved QA UUID>",
  "deviceName": "<exact Nexus QA simulator name>",
  "bundleID": "com.nexuscorp.chat.telegram-preview",
  "syntheticNativeDraftAuthorized": true
}
```

Run `python3 nexus-migration/native-messaging-ui/run.py --receipt PRIVATE_RECEIPT
--mode seed`. The runner validates that exact device and both containers, copies
the existing native XCTest project into ignored private output, and passes the
approved identity through test-runner environment variables. The test checks the
runtime identity before launching the application. Parallel simulator cloning is
disabled; the result must report the same device and one non-skipped pass.

The seed opens the local demo conversation, refuses nonempty composer text,
and pastes `Проверка Rust 🙂` followed by a newline and
`Черновик остаётся на месте`. It uses the English or Russian system Paste menu.
It never presses Return: that key can send in the native editor. It never taps
Send. The disposable QA clipboard receives only the synthetic marker, without
reading its previous contents. Empty text does not prove that reply-only,
selection, recording or other rich draft state is absent. Seed only on the
disposable QA copy after its complete baseline export has been preserved.
The test navigates back, restarts the application
normally, and requires exact persisted text before returning to the chat list.

Export this seeded native state with a fresh export nonce and import the package
into a separate qualification database. Label that package **synthetic native UI
fixture**, separately from the untouched baseline export. Confirm that message
and pending counts did not increase, and compare the full draft projection and
raw source bytes through the Rust bridge. Then run the same command with
`--mode verify` to reopen the native editor after export and require the exact
draft again. Verify mode does not paste or alter the text.

All logs, screenshots, copied projects, result bundles and simulator identities
stay under `nexus-migration/.local/native-draft-ui/`. Do not commit those artifacts
or real account content. A pass covers the seeded Unicode/newline text draft;
it does not imply a rich-media draft, every codec, or a production UI cutover.
