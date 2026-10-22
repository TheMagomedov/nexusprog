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

## Ongoing saved-draft qualification

After installing the reviewed live-journal build on the same disposable QA copy,
run `--mode verify` first. The additional modes are sequential and refuse text
other than their exact synthetic prerequisite:

- `--mode replace`: replace the seeded marker with a second multiline draft
  containing a joined emoji and a decomposed combining mark.
- `--mode clear`: clear only that replacement draft.
- `--mode restore`: restore the original marker only when text is empty.

Each step navigates back, terminates and relaunches the app, then compares the
restored UTF-8 bytes. Editing uses native Select All, Delete and Paste; no Return
or Send is pressed. A UI pass proves editor persistence only, not which storage supplied it. Separately compare
the Rust journal's current raw rows with a coherent native snapshot and verify
that message/pending streams are unchanged before claiming mirrored parity.

`--pause-journal` sets the DEBUG simulator fixture's drain pause on every launch
in that test. Native journal capture continues while acknowledgement and pruning
stop. Use `replace --pause-journal`, verify retained pending events, then launch
normally and require caught-up cursors and exact raw-row parity. This exercises
restart before Rust application; committed-but-unacknowledged Rust replay is
covered separately by the transport/storage contract tests. Do not describe a
controlled pause/termination as a power-loss test.

## Rust committed-read qualification

On the P8 build, `--probe-authority` asks the application to prove that normal chat,
thread and scoped-preference getters use the exact Rust snapshot. The DEBUG probe
runs on the serialized database queue, temporarily removes only native draft
projection rows, and restores them before commit or publication. Review the fresh
runtime receipt; zero tested thread rows is not thread UI coverage. The ordinary
UI test alone and the standalone SQLite parity verifier cannot establish read
ownership.

Use `--fail-authority before_apply` or `--fail-authority after_apply` with an
explicit synthetic `replace`, `clear` or `restore` step. A failure is injected
once per app launch after startup, only on a draft-changing commit. The same flag
is present on the test's restart, so inspect both the durable journal and runtime
retry evidence; a passing editor assertion alone is not failure proof. Compare
full raw rows and unchanged history, pending messages and media after recovery.

`--pause-journal` is a historical P7 mirror test. P8 refuses to activate draft
reads while that pause is requested. It must not silently open a native-only
editor. All authority flags are restricted to the DEBUG simulator fixture.
