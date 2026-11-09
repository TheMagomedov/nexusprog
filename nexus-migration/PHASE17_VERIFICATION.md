# P17: built accessibility changes and observed runtime gaps

Date: 9 November 2026. Source parent: `d7be17e`; exact scope is in
[P17_BOUNDARY.md](P17_BOUNDARY.md). This is an engineering checkpoint, not a
completed accessibility, migration or release qualification.

## Build and existing-installation upgrade

The full native Debug Simulator build passed. Strict bundle-signature checking
passed; the app has 891 regular files and no symlinks. Source capture verified
all 47 existing Rust source files and all five approved native changes. The
later proposed account-adoption implementation is not in this app.

| Artifact | SHA256 |
| --- | --- |
| P17 app content | `8b1ad3b8c27ea7ede458da5b48d8e213f1110010caba96a0ce9b436ca67a325e` |
| Primary executable | `98ba16668109a80bc1e62a3980869ae1ebe4eccf8a34285017d017e1c254f36f` |
| Source freeze | `48c523676a49f1ea5a4f2f18a8928c346ec3a78a5e3feec73064809d05ac8aca` |
| Build log | `a5adcff9ecc457d76c558ffefc3b305e8e0d8c7546bd9f1781897bffb81c8e7f` |

The previous P16 app was preserved with an exact 891-file comparison. P17 was
installed once over the existing isolated QA installation, without reseeding.
The installer relocated the application container; both containers were resolved
again before validation. Every shared-container file and every non-SplashBoard
application file remained byte-identical. Eight system snapshot-cache paths
changed; their before/after hashes were recorded explicitly.

## Actual app results

The first XCTest command pointed at the wrong DerivedData directory. It failed
before launching any test. Its zero-case failure and stopped snapshots remain
evidence; it is not a product failure or a passed run. Only the directory argument
was corrected before the next run of the unchanged test binary.

The next run executed three tests: **one passed, two failed**.

| Scenario | Observed result |
| --- | --- |
| Media root Close | PASS: one exposed localized Button, no Back, normal return to the unsent composer and Chats |
| Calls → New Call → Close | FAIL: visible close icon still appears as unnamed Other elements; zero exposed elements named Close. The component-level fix does not cover the full navigation-container path |
| Photo preview and rotation | Portrait checks passed: exactly one exposed Send and one Back, each a visible enabled Button. The device changed orientation, but the app/window/screenshot remained portrait; the test requiring landscape layout failed. Neither landscape toolbar branch is qualified |

Screenshots confirm the previous visual layout and our send-arrow appearance
in the inspected states. This is visual inspection, not whole-app pixel parity.
The failed rotation expectation must be investigated against the presentation's
orientation policy, rather than enabling a new layout merely to satisfy a test.
Selected-media Back requires a separate observed selection route; ordinary photo
preview Back is not equivalent.

After test completion, SpringBoard crashed in
`XCTAutomationSession initWithAccessibilityFramework:dataSource:`. The system
process restarted. The original crash report and its SHA256
`8abd2cd7c4460e36947d235d18a30ff24c18fdbc357842414cf80758d1fe78c7`
are retained. This is an observed Simulator automation failure outside the app;
it is not silently removed from the qualification record.

## Data preservation

A separately named follow-up case passed after device-left, device-right and
portrait requests while explicitly requiring the observed portrait window and
exactly one exposed Send/Back pair. It returned normally without sending. This
narrower result does not replace the original failed landscape requirement.

A discovery run selected only the synthetic photo through the visually reviewed
checkbox, captured the selected state, then undid that selection and returned to
Chats. Screenshots show the same photo selected with ordinal one and unselected
after undo. The new selected-media entry appears as a single unnamed Button;
its actual Back route had not yet been exercised in that run. The discovery deliberately
ends as `discoveryRequired`, not an acceptance PASS. The follow-up session has
one passing test and one explicit discovery failure, with no skips. SpringBoard
retained the same PID throughout this session.

A subsequent selected-media test exercised the real selected-header route and
Back, retained the exact synthetic asset's selection, undid it and returned to
Chats without sending. Visual review confirms the same blue Nexus synthetic
image in the selected preview and the ordinal-one selection before and after
Back. The preview does not expose a proven asset accessibility identity, so the
test deliberately ends as `discoveryRequired`: zero passes, one failure, no
skips. This observed functional Back path does not qualify selected-preview
accessibility. All original data and five Feed files remained exact. After this
test, SpringBoard again crashed in the same XCTest automation initialization
block; report SHA256
`9d1fe29c8d13914127c32b8b8edfc79a0ab15fc10ff707f5dadcf8bba7348a31`
is retained in `runtime-selected-back/`, alongside the visual review and xcresult.

Stopped snapshots before and after both runs passed the existing read-only
preservation check against the original fixture:

- Original history tables: 16 rows each, raw-byte equality.
- Pending/thread tables: zero rows, unchanged.
- Three stored editor records: all content and saved `ru-RU` input language
  preserved; only a monotonic target timestamp may change.
- Seven original local attachments: 183,017 bytes, all exact.
- Rust live commands, preparations, members and resources: zero, no send created.
- Five Feed files, including the Rust database and preserved import/origin:
  byte-identical before and after the original runs and the follow-up.

No recipient was chosen, no message/photo sent, no real call started, no backend
authorization performed and no production account modified.

Private evidence: `.local/phase17-integration-20261109/`, especially
`approved-artifact.json`, `upgrade-receipt.json`, `runtime-acceptance/` and
`runtime-acceptance-correct-derived-data/`. Original logs, xcresults, screenshots,
AX trees and container snapshots remain separate from published source.
The published P17 commit is `46fb988`; all seven remote CI checks passed.

## Still required

Fix and reproduce the actual Calls navigation-container accessibility route;
give the selected-preview media and selection control meaningful accessibility
semantics; establish the supported
orientation policy and separately qualify landscape/simple layouts and
transient toolbar visibility. Actual VoiceOver traversal, physical devices,
iPad, multiple locales and all remaining media/send entry points remain open.
