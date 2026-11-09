# P18: automatic modal Close is exposed through its container

9 November 2026. Parent `63a638f`, tree
`4194d67596fccaccc72b8e5a408310caf639ecb0`. This checkpoint fixes the actual
Calls chooser accessibility failure recorded in [P17](PHASE17_VERIFICATION.md).
It does not complete migration, VoiceOver qualification or server integration.

## Change and evidence

The existing Close backing view already had the correct localized label and
button trait. Its zero-width glass ancestor prevented remote accessibility
traversal. The exact single-file change explicitly exposes that existing view
through the glass accessibility container and restores the previous container
list when the automatic Close item is removed or replaced. Geometry, drawing,
animation, normal touch callback and visibility gates are unchanged.

The full NavigationBar component ran four actual XCTest cases before and after:
baseline two passes/two failures; candidate four passes. English and Russian
Close, the legacy container and direct activation guards were covered. The
navigation screenshot crop was pixel-identical. This component result is
separate from the full-application cases below.

Source/integration checks passed: 177 boundary, historical/security and extraction
tests; five independent review groups covering generation mixing and artifact
rollback; active P6–P18 replay with actual working-tree comparison; canonical
patch apply/reverse and shared-source snapshot; native release boundary/secrets.
All previous dependency/security approvals and the native gitlink remain exact.

## Build and upgrade

The full native Debug Simulator build passed, including the current 54 Rust
source files and five previously changed native files, one with the new delta.
This includes the own account-adoption code published in `63a638f`, but does not
activate that code in the application's authentication flow.

| Artifact | SHA256 |
| --- | --- |
| App content | `e86418ee7aa5a817e0be4b6034e2d67756e1eaddd7388e4ad0596ebf753b54d0` |
| Executable | `9a3c705d2f42a138982b94a2adea91415fbfb97aa7e4aa08a35885bfe29e8b5d` |
| Source freeze | `ecab559c8190c5e548809329d72ca3cbe16c4e1a6adc816147195997c9907d27` |
| Native build log | `9170fe17f8cc5e1c8518cbd238a8f64be07c552dbd8b8a7d17e450899d7a3835` |
| Source approval | `96616ba2a2d215ca90aa8bae776d40e6a8c338ab6068d8323c68ea8444c812fb` |

Strict signature validation passed: 891 regular files, no symlinks. The prior
P17 app was preserved and verified before rebuilding. P18 was installed once
over the existing isolated QA installation, without reseeding. Both containers
were resolved again after the installer relocated the app container. Every
shared file and every non-SplashBoard app file stayed byte-identical; eight
system snapshot-cache paths changed and were explicitly recorded.

## Actual application results

The unchanged, pinned P17 UI-test binary ran two cases against the new app:
**two passed, zero failed, zero skipped**.

- Calls → New Call exposes exactly one localized, enabled Close Button. A normal
  tap dismisses the chooser, retains the original Calls state and returns to
  Chats. No recipient or call action is selected.
- The attachment picker still exposes exactly one Close and no Back at its root.
  Closing returns to the unsent conversation and Chats without sending.

Screenshots were inspected: the existing layout and appearance remain in these
states. This is not whole-app pixel parity. SpringBoard retained PID 93324 for
the session; the earlier P17 automation crashes remain in their original report.

Stopped before/after snapshots preserve both 16-row raw history tables, empty
pending/thread tables, all three editor records and saved `ru-RU` input language
(only the permitted monotonic target timestamp changes), seven original local
attachments/183017 bytes, zero live commands/preparations/members/resources,
and all five Feed files byte-for-byte.

Private evidence is under `.local/phase18-integration-20261109/`, with separate
component and independent-review records in `phase18-navigation-20261109/` and
`phase18-independent-review-20261109/`. No live server, user account, real call,
message delivery or physical device was exercised. Selected-preview semantics,
orientation/layout branches, real VoiceOver traversal and the other release
requirements remain open.


## Remote checks after publication

Commit `582d95855a07cc1d3777fd49a77a7af77ce15049` was pushed. Its six
normal push checks passed: independent Rust/preservation, iOS/Feed parity,
preserved E2EE sessions, boundary/secrets, Rust security and Swift/Release.
The separate source-replay workflow did not create any jobs. Its second attempt
reported `Internal server error` in GitHub's own run annotations (correlation
`26324878-8a5e-48ab-a38b-76c8d4ec8422`). The subsequent main merge run reported
an equivalent internal error (`f14d068c-02fb-4c7e-8f54-013c54dcca1c`). These
failures are retained; local replay success does not replace remote qualification.

Read-only browser inspection confirmed these annotations after the REST API
returned zero jobs/check runs. A single delayed retry was requested after that
diagnosis. Attempt 3 created the real source-replay job and passed all its steps
on 9 November at 18:42:45 UTC, without any workflow/source changes. All seven
checks for the published push are now successful. Evidence is retained in
`ci-source-ui-diagnosis.json`, `ci-source-final.json` and the separate rerun
receipts under the private P18 evidence directory. The two earlier internal
errors remain recorded; the workflow and required assertions were not weakened.

Run links: [source replay](https://github.com/TheMagomedov/nexusprog/actions/runs/42673415675),
[independent Rust](https://github.com/TheMagomedov/nexusprog/actions/runs/42673415682),
[Swift and Rust release checks](https://github.com/TheMagomedov/nexusprog/actions/runs/42673415518).
