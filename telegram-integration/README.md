# Nexus native iOS client

Nexus integrates its email-auth and Feed modules with native UIKit navigation,
chat, calling and settings screens. `nexus-chat-swift` remains the source of
the shared Nexus modules and the previous client. Third-party origins and
required notices are documented in `PROVENANCE.md` and the license files.

Requirements: Apple Silicon Mac, Xcode 26.5 (the verified local toolchain), Python 3,
and the pinned Git submodules. The application deployment minimum is iOS 17;
its Nexus modules require Swift 6 and a recent SDK. Bazel 8.4.2 is checksum-verified
from `versions.json`. `NEXUS_TG_XCODE_VERSION` can select another installed toolchain,
but other toolchain versions have not been qualified by this integration.

```sh
python3 telegram-integration/scripts/nexus_telegram.py bootstrap
python3 telegram-integration/scripts/nexus_telegram.py build
python3 telegram-integration/scripts/nexus_telegram.py run --skip-build --device SIMULATOR_UDID
```

To reuse the already downloaded binary during bootstrap, pass
`--bazel-from /path/to/build-input/bazel-8.4.2-darwin-arm64`.
Ordinary Debug simulator launches open the isolated local messenger immediately,
including launches from its Home Screen icon without arguments. Authentication is
disabled in this local entry flow; its source and real server contracts remain intact.
`run --auth` passes the internal `--nexus-auth` argument to restore the email-auth
entry point for development. That argument takes precedence over the legacy
`--local-demo` argument; `run --demo` remains a compatibility alias for local mode.
Ordinary Release builds never fabricate a fixture session. A separate, explicitly
compiled `NEXUS_LOCAL_PREVIEW` flavour supports the requested offline TestFlight
beta on physical devices; it cannot switch to real authentication via launch
arguments. See [TestFlight build and upload](TESTFLIGHT.md).

Local mode retains transport isolation and a separate fixture database.
It does not prove server message delivery, calls, push, or backend integration.
A completed Nexus authentication session still needs the Postbox/transport adapter
before native chat surfaces can use Nexus server data.

The preview is named **Nexus** and defaults to the separate bundle
`com.nexuscorp.chat.telegram-preview`. It does not replace other installed
apps. Its app group, keychain prefix and local container follow that bundle.
The launcher rejects production bundle identifiers. It never deletes simulator data.
The build is Debug, simulator arm64, minimum iOS 17, with extensions disabled.
Only the isolated `nexus-telegram-preview` URL scheme is registered; this app does
not claim the upstream `tg`, `telegram`, or `tonsite` links. The preview build keeps
legacy Swift warnings visible without promoting them to errors; Clang relaxes
only deprecated-API warnings. These compatibility settings do not qualify a release.

`configuration.example.json` contains nonfunctional upstream API placeholders.
Optional `NEXUS_TG_BUNDLE_ID`, `NEXUS_TG_API_ID`, `NEXUS_TG_API_HASH`, and
`NEXUS_TG_TEAM_ID` are read only during bootstrap. Real upstream API credentials
must belong to the application developer; they are unrelated to Nexus email login.
Generated configuration stays under ignored `telegram-ios/build-input`, mode 0600.
Do not copy signing profiles, credentials, app containers or the reference's private configuration.

Build logs and the installable `Nexus.app` stay in ignored `telegram-integration/.local`.
`NEXUS_TG_BAZEL_ROOT` controls the workspace-isolated Bazel state;
`NEXUS_TG_DISK_CACHE` and `NEXUS_TG_REPOSITORY_CACHE` can reuse download/action caches.
The existing `~/telegram-bazel-cache` is reused when available. No build auto-syncs
or overwrites the Nexus module mirror. Bootstrap creates a missing mirror from
the parent sources and verifies its recorded SHA256 manifest; existing mirrors are checked only.

The gitlink remains at the upstream revision recorded in `PROVENANCE.md`.
Bootstrap applies the parent repository's ordered patch series without resetting
local edits. Updating the fork requires updating that patch series and provenance.
The generated Xcode wrapper is optional: the reference's wrapper failed while
copying Bazel products, so these scripts build the application directly with Bazel.

## Feed and native chat integration

The primary Feed share action uses the native writable-chat selector, then a
review with an optional message and an explicit Send button. Confirmation stores
a rich source card and original owned photo, video or audio attachments in the
isolated local chat database. It leaves the destination's existing compose state
and draft untouched; cancelling does not write a message. The bridge never
enqueues a network message or represents this local insertion as remote delivery.
The older String-based callback remains available for draft-text compatibility.

Account-scoped source links reopen the original post or exact comment inside
Nexus. Opening and closing that view preserves its pending comment draft; the
source Close action saves before returning to the native chat. Source and media
ownership are checked again before forwarding, and deleted or unavailable
sources cannot be sent. Public links, real delivery and server-backed message
states still require the future Nexus transport integration. See
[the local Feed handoff](FEED_LOCAL_HANDOFF.md) for the repository boundary and
server integration work.

Feed follows the native theme, RU/EN language selection and Reduce Motion setting
in its main view, search and sheets. Unsupported languages fall back to English.
The Feed tab uses the original `NexusFeedTab.json` vector animation. Three
individual cards change stack positions over roughly 0.7 seconds on selection
and reselect: the front card moves to the back as the next card comes forward.
The first and last silhouettes match. A static parent applies an 88% scale
around the icon center to retain its earlier compact size; the card keyframes
and timing are unchanged. It uses the native Lottie rendering and
theme tint, including the liquid lens; layout and the compose button remain
fixed. System or native Reduce Motion disables playback. Settings use the original Nexus icon style,
and the native composer uses the upright arrow in `assets/nexus-send.svg`.
The Feed header uses compact glass controls and a centered mode capsule, with
an expanded layout for accessibility text sizes. Native confirmation alerts expose
their title, content and actions to VoiceOver without changing their presentation.

Feed's interests, composer, editing, reporting, collections and moderation forms
use compact adaptive grouped sections. Secondary Feed sheets share neutral
backgrounds, while floating navigation keeps the native glass treatment.

Feed comments use compact chat bubbles and an inline message composer. Replies
retain a source quote and can jump to the original comment. Reactions, edits to
one's own comments and deletion with a stable tombstone are stored locally.
Each comment can enter the same native chat picker and rich review as a
publication; an unsent comment is saved before leaving. The source card retains
its author and post context. Owned media bytes are copied into native resources;
local sticker comments are rendered to an image for forwarding.
Likes expose a selected capsule and count, with success animation only after a
saved mutation and with Reduce Motion respected.

The compact timeline keeps independent reading positions for its modes, exposes
new posts through an explicit banner and scrolls to the top on tab reselect.
The editor supports an optional title, basic text formatting, preview, attachment
reordering and saved drafts. Local photo viewing, video/audio attachments and
polls are implemented; a poll vote can be changed or removed. Collections include
covers, counts and saved-post actions. These are local feature capabilities;
the validation record below identifies which UI flows have actually passed.

The timeline registers its top and bottom controls as system safe-area bars on
iOS 26, uses soft scroll edges, and keeps a feathered material fallback on earlier
systems. The native tab bar uses the same measured inset during selection and
normal layout, so reselecting Feed does not move its compose button. Decorative
local-storage labels are removed from Feed; Settings retains the local-mode notice.

AI entry controls are removed from message, expanded, caption and reply input
surfaces. The exact local fixture also bypasses rich-formatting, emoji and effect
subscription gates. Recipient permissions and actual payment conditions are
unchanged. The default empty-chat card has centered Nexus copy and no automatic
greeting sticker. Custom peer-authored introductions remain intact.

## Offline settings and free local features

The native Language screen loads an immediate bundled catalogue instead of
waiting for a remote network catalogue. This snapshot contains English plus
49 public iOS translation packs. Missing or incompatible format strings fall
back to English. The original Nexus Feed/Auth modules currently support RU/EN;
other native language selections use English in those modules. Translation
coverage and unavailable exports are recorded in `localization-provenance.json`.
`scripts/import_native_localizations.py` is an explicit import tool, never a
build-time network dependency. Imported display copy uses the Nexus name while
upstream/third-party attribution stays intact.

The exact isolated local fixture receives free native personalization
capabilities, including three local emoji statuses and preset profile colors.
Its Premium-compatible flag is an internal UI input, not a purchased subscription
or a grant for real accounts. Local status/color changes persist without
enqueuing account requests. Two local demo stories are seeded without replacing
existing content: Anna and an identified official Nexus demo channel. Real
account handling and transport isolation remain unchanged.

Nexus Premium has an accessible informational placeholder for future extras,
without prices or purchase controls. Cloud storage, message delivery, calling,
transcription and other server services still require the Nexus backend; UI
capabilities alone do not implement them. Collectible ownership is not fabricated.

The QR card and exported image use the original vector N in
`assets/nexus-qr-n.svg`. Local fixture QR payloads identify a local preview and
do not export upstream contact links. Server-issued Nexus profile links remain
future work. System duck illustrations and the proposed Nix character are absent
from the updated empty states and guidance surfaces; their reserved layout space
is removed as well. Functional icons, labels, buttons and user sticker content
are preserved. Twenty remaining bundled duck animations used by progress,
completion and settings headers are replaced by original neutral line icons.
Their original canvas, frame rate and in/out points are retained so existing
completion callbacks continue to work. Reproduce those resources explicitly with
`python3 -B telegram-integration/scripts/generate_neutral_ui_animations.py --apply`.

## Simulator UI checks

After installing the source fork on a dedicated simulator, the standalone test
project verifies direct launch without authentication, the internal opt-in email form,
minimal Feed and Nexus branding, conversation opening/back navigation, and Feed-scoped
bottom search. It also checks that Business is absent from the visible settings,
Feed sharing preserves an existing native draft through relaunch, and native Night
Mode propagates to Feed and its search. Further scenarios cover offline language
switching and persistence, the Nexus QR screen, persisted Feed interests, draft
restoration/publication/deletion in the isolated local Feed, and the Premium
information placeholder. It targets only
`com.nexuscorp.chat.telegram-preview`, never another installed account.
It does not submit credentials or test delivery over a live network. Run the write
scenario on a fresh, separate QA simulator: it deliberately leaves a marked draft
in the sample Alex chat for inspection and skips if an unrelated draft is present.
The exact unmodified test marker can be reused after an interrupted run.
Keep the developer's working simulator and its App Group intact.

```sh
xcodebuild build-for-testing \
  -project telegram-integration/NexusTelegramTests.xcodeproj \
  -scheme NexusTelegramSmokeTests \
  -destination 'platform=iOS Simulator,id=SIMULATOR_UDID' \
  -derivedDataPath telegram-integration/.local/UITestBuild CODE_SIGNING_ALLOWED=NO

# With all test runs stopped, remove only the disposable test runner. This avoids
# a stale runner executing old test methods after an unsigned incremental build.
# Keep Nexus and its App Group intact so existing-data migrations are exercised.
xcrun simctl uninstall SIMULATOR_UDID com.nexuscorp.chat.telegram-preview.smoketests.xctrunner

xcodebuild test-without-building \
  -project telegram-integration/NexusTelegramTests.xcodeproj \
  -scheme NexusTelegramSmokeTests \
  -destination 'platform=iOS Simulator,id=SIMULATOR_UDID' \
  -derivedDataPath telegram-integration/.local/UITestBuild \
  -resultBundlePath telegram-integration/.local/Smoke.xcresult \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO
```

Choose a new result bundle path for subsequent runs. The result contains screenshots
and accessibility snapshots for inspection. These smoke tests qualify only the
listed local scenarios, not every native feature or a production release.

### Discussion presentation update — 2026-10-07, v10

Comments now use the native conversation theme and wallpaper, compact grouped
message bubbles, absolute times, date separators and a glass input surface.
Own comments omit the repeated sender name. Reply/forward/edit/delete actions
use the message context menu; the source/draft save barrier is preserved. Native
font size is already resolved by presentation settings, so Feed does not apply
Dynamic Type a second time. Short one-line messages share a baseline with time;
multiline text keeps a separate, non-overlapping footer.

The frozen patch is SHA-256
`503bb5d96d05d8a62acb99c3609b7c73857bb4c87a80bbe770b624b261c21e7b`
(43,210,004 bytes). The native v10 build and exact clean replay passed:
391 patch paths, 93 source/resource files in eight bridge modules, all 49
translation packs, 20 neutral assets and the unchanged 88% Feed tab animation.
Replay: `/tmp/nexus-clean-replay-20261007-discussion-v10.log`.
All 99 Feed tests in 12 suites passed, including seven grouping regressions:
`/tmp/nexus-discussion-style-v10-unit.log`.

`nexus-discussion-style-ui-v7.xcresult` passed native light/dark comparison and
input positioning above the keyboard. Its two mutation scenarios stopped at
an obsolete test locator for the removed ellipsis button. Accessibility evidence
confirmed the complete message container is the correct long-press target; the
updated tests locate that container by the saved comment ID.

Both mutation scenarios then passed in `nexus-discussion-style-ui-v9.xcresult`:
comment forwarding/source navigation with both drafts preserved (89.283s), and
comment creation/reply/edit/delete with persisted source quotes (158.792s).
The final v10 change aligns a separate timestamp footer with the bubble’s inner
trailing edge; it does not change message/draft/forwarding state.
The final focused rerun passed in `nexus-discussion-style-ui-v10.xcresult`
(162.171s), including a geometry assertion on that footer, plus creation, reply,
source jumping, editing, persisted quotes and deletion. Final light-theme
screenshots were visually inspected. These results qualify the named local
scenarios; they are not a claim of full native-feature or backend coverage.

The final v10 app was installed in place on `Nexus Tests iPhone 17 Pro` and
launched without authentication arguments. The stopped-app hash audit preserved
the App Group identity, native databases, Feed/bridge files and preferences;
no uninstall/reset was used. Record:
`.local/feed-share-user-install-preservation-20261007T104508.074414Z.json`.

Native colors/gradient stops are shared. Bubbles currently render their gradient
locally, rather than sharing the native screen-wide animated gradient. The local
preview does not invent network delivery/read indicators for comments.

### Earlier local Feed validation — 2026-10-07, v6

The frozen source patch is SHA-256
`3d06c52365cb0b158f213b380f1df7dfa3aec586172da7d1a1c2a551547c1554`
(43,202,994 bytes). The v6 native build and full clean replay passed. Replay
compared bytes and modes for all 391 patch paths, applied and reversed the patch
against the pinned upstream, and verified all 91 mirrored source files across
eight modules, 49 bundled translation packs, 20 neutral animation assets and the
unchanged approved 88% Feed tab animation. The private replay record is
`/tmp/nexus-clean-replay-20261007-feed-rich-forward-v6.log`.

All 92 Feed unit tests in 11 suites passed in
`/tmp/nexus-feed-complete-final-unit-tests.log`. Targeted simulator passes are
recorded separately:

| Result bundle | Passed local scenarios |
| --- | --- |
| `nexus-feed-complete-ui-v2.xcresult` | Composer draft saving/restoration and local publication |
| `nexus-feed-complete-ui-v3c.xcresult` | Native appearance changes propagated to Feed |
| `nexus-feed-complete-ui-v4.xcresult` | Rich comment forwarding, exact source reopening/closing and draft preservation; poll preview, publication and persisted voting |
| `nexus-feed-complete-ui-v6.xcresult` | Feed reselect with stable compose position and reaction state; rich post forwarding with source return and native draft preservation; comment creation, reply, editing and deletion |
| `nexus-feed-complete-ui-media.xcresult` | System photo-picker import of two QA images, attachment reordering, published grid order, viewer zoom/reset, next/previous, closing and cleanup |

These are focused passes across successive builds, not a full-suite pass. The
same bundles retain their failed intermediate scenarios. In particular, earlier
source Close failures exposed a header beneath the native status-bar hit region;
the source host now places its child below that region. Comment forwarding
passed after that fix in v4, and post forwarding passed in v6.

The photo scenario failed in the v6 multi-test run while locating the seeded
system photo library. Its separate photos-only rerun passed with zero failures
in 191.479 seconds, recorded in `/tmp/nexus-feed-complete-ui-media.log`. An
independent import check matched both owned JPEG files and decoded pixel hashes
against the converted QA originals in `/tmp/nexus-qa-import-hash.log`. The earlier
failure remains recorded. Video/audio capture and playback, all native settings
and live backend operations are not qualified by the focused results above.

This v6 build was installed in place on the developer's working simulator and
launched without authentication arguments. Before launch, the stopped-app audit
passed: App Group identity and every recorded native database, Feed/bridge file
and preference hash were unchanged. The app data container relocated during
installation while its contents were preserved; no uninstall or reset occurred.
The private record is
`.local/feed-share-user-install-preservation-20261007T095513.614166Z.json`.
Earlier installation records below apply only to their stated builds.

### Earlier validation records

The earlier baseline was verified on 2026-10-06 with iPhone 17 Pro / iOS 26.5:
all seven baseline scenarios passed. Six passed in
`FeedShare-20261006-final.xcresult`; the remaining tab/branding scenario passed in
`FeedShare-20261006-tabs-recheck.xcresult` after replacing an ambiguous test swipe
with an explicit margin drag and a root-screen assertion. The first run's
navigation failure remains recorded in its result bundle; no production changes
were needed for that rerun.

The checks cover no-argument local launch, opt-in email-form preservation, all
four tabs, settings without Business/sign-in, scoped Feed search, native chat
navigation, sharing with picker/review cancellation and existing-draft persistence
through relaunch, and native light/dark theme propagation to Feed/search.
Feed, settings, calls, draft/send-arrow and review screenshots were inspected.
The Foundation draft-joining regression and clean patch replay also passed.

The later refinement build uses source patch SHA-256
`731cd11e22f466100da2441bbb1af7b24dcb926ab242eb463a15b2931e446c37`.
Native compilation, exact clean patch replay, 23 Feed store tests and nine
localization-import tests passed. Replay also checked all 49 bundled translation
packs, the 20 neutral animation assets and the 84-file bridge mirror.

`NexusRefinement-20261006-final-focused.xcresult` records full passes for Feed
draft restoration/publication/search/deletion, the Premium information page,
and opening/closing the QR card. The final QR screenshot confirms a visible N.
The interests persistence/restoration scenario passed in
`NexusRefinement-20261006-modal-focused.xcresult`. These checks exposed and led
to fixes for UIKit-owned sheet dismissal and glass-control accessibility.

The complete twelve-test suite is not claimed as passing. The language round
trip remains unverified: later runs navigated away from Settings before its
assertions, including into a Feed report sheet, without corresponding test
actions. Earlier evidence confirmed applying Russian and retaining it through
relaunch, but not the full return-to-English scenario. Failed and interrupted
runs are retained separately; their results are not replaced by focused passes.

The existing developer simulator was updated in place and launched without
authentication arguments. The installation preservation check passed: App Group
identity and hashes of native databases, Feed files, bridge files and preferences
were unchanged across installation. No developer app data was reset.

The working preview was updated without uninstalling it. All 28 native database
and companion file hashes, the Feed JSON and preferences matched before and
after installation, and the App Group retained its identity. The simulator
relocated the application data container while preserving these contents; the
private install report and separate relocation review record that distinction.

The Feed refinement was verified on 2026-10-07 using patch SHA-256
`2b9e6474cfaca724934c1895a1884fb242ec694f210b93da153571c9dd7dd23e`.
Native compilation and clean replay passed, including the complete mirror,
49 translation packs and 20 neutral animation assets. All 69 Feed unit tests,
the Foundation native-draft regression and nine localization-import tests passed.

Five runtime scenarios passed in
`NexusFeedRefinement-20261006-runtime.xcresult`: scoped search, tab reselect/reaction,
post forwarding with existing-draft preservation, conversation navigation, and
native tabs/settings/branding. The comment-forwarding scenario found a genuine
layout livelock while dragging the discussion with a visible keyboard. Changing
the discussion to dismiss the keyboard at the start of a drag fixed that case;
comments continue to use lazy rendering.

Both focused scenarios passed in
`NexusFeedRefinement-20261006-keyboard-recheck.xcresult`: comment publication,
native picker/review cancellation and draft opening, return with the unsent
comment intact, plus repeated Feed selection, like state/count restoration and
actual timeline scrolling with a stable compose-button position. Screenshots
confirm the soft header/bottom edges, comment bubbles and native forward review.
The initial failing result remains recorded; this is not a claim that the full
fourteen-test suite or every native setting passed. Attachment forwarding still
uses descriptive text rather than original media files.

The 2026-10-07 build was installed in place on the existing developer simulator
and launched without authentication arguments. During the strict post-install
snapshot the app became active, so that strict preservation run is recorded as
failed, not as a byte-for-byte pass. A separate stopped-app audit confirmed the
same App Group, all seven main database hashes, Feed/bridge JSON and preferences.
Only one database WAL and two shared-memory files changed after the intervening
launch. The application data container relocated during the update; no app or
user data was uninstalled or reset. The private post-launch audit retains this
qualification separately from the earlier fully matching installation reports.
The final no-argument launch also showed the existing dark theme and previously
stored messages in the sample conversation, with the AI input control absent.

The earlier Feed tab pulse refinement used patch SHA-256
`db1745ff81d84c6142024a2e4afc8303350366efa24ce1ab4b24b41cbaf4d388`.
Native build and exact clean replay passed. A recorded simulator check confirmed
both changed-tab selection and already-selected Feed activation; frame inspection
shows the icon compressing, lifting and returning while its title stays fixed.
The system/native Reduce Motion guards and other tabs' animations are unchanged.

The replacement card-reorder animation uses patch SHA-256
`b45684af0f3d57fec7f2ed35403d65513a9743eece4e6e81a796e2e17f984843`.
Native build and clean replay passed, including the new original vector resource.
The bundled JSON matches its source. The 43-frame, 60-fps animation keeps three
separate cards inside its 48-point canvas and returns to the same resting stack.
A simulator recording confirmed moving card layers on reselect and returning
from Calls; the former scale/lift pulse was removed. Reduce Motion is checked
before invoking native Lottie playback.

The final size adjustment uses patch SHA-256
`56b020eae65ca89ddb7bee77604cd04a405d3eae64686724ddbfbfe5374e0c69`.
A static 88% parent scale is the only animation change: the three existing card
layers, keyframes, paths and timing compare equal. Native build, clean replay
and a simulator inspection of the compact resting icon passed.

The focused draft-joining regression can also run without the simulator:

```sh
xcrun swiftc telegram-ios/submodules/TelegramUI/Sources/NexusFeedShareDraftText.swift \
  telegram-integration/tests/FeedShareDraftTextTests.swift -o /tmp/nexus-feed-share-policy
/tmp/nexus-feed-share-policy
```

See `PROVENANCE.md`, the root `LICENSE`, and `licenses/GPL-2.0.txt` before distributing
this combined client. Preserve upstream and third-party notices with the source.
