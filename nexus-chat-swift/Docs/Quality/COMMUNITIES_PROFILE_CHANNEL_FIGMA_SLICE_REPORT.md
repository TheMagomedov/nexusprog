# Communities profile / channel Figma slice — 2026-07-19

## Result

Four production states from the structured local Figma handoff now map to
native SwiftUI surfaces in `Sources/NexusCommunities`. Runtime UI is composed
from Swift controls and Nexus-owned code-native patterns; no Figma screenshot or
third-party branded raster is embedded in the application.

| Figma node | State | Native implementation | Parity |
|---|---|---|---|
| `6802:22938` | Personal info/profile | `ContactDetailView` | `VISUAL_REVIEW_REQUIRED` |
| `6842:11109` | Channel default info | channel branch of `CommunityDetailView` | `VISUAL_REVIEW_REQUIRED` |
| `6972:31153` | Channel preview / join | `NexusChannelConversationPreviewView` + `.canJoin` | `VISUAL_REVIEW_REQUIRED` |
| `6972:31561` | Channel preview / subscribed | `NexusChannelConversationPreviewView` + `.subscribed` | `VISUAL_REVIEW_REQUIRED` |

References and machine-readable review status are stored at:

- `artifacts/visual/contact-profile/6802-22938/light/`;
- `artifacts/visual/channel-profile/6842-11109/light/`;
- `artifacts/visual/channel-preview/6972-31153/light/`;
- `artifacts/visual/channel-preview/6972-31561/light/`.

No state is marked `PASS`: post-change simulator `actual.png`, `diff.png` and
`overlay.png` do not yet exist.

## Structured geometry retained in code

- every reference frame is `402 × 874`;
- personal hero: Figma toolbar `353` pt including the `62` pt status area,
  resulting in a `291` pt app-owned hero;
- channel profile hero: Figma toolbar `328` pt including the `62` pt status
  area, resulting in a `266` pt app-owned hero;
- both profile heroes use a `104 × 104` avatar at `x=149`, local `y=8`;
- title begins at local `y=120`; profile action row begins at local `y=190`;
- personal profile has five `60` pt actions; channel profile has four;
- standard horizontal inset is `16` pt and content width is `370` pt;
- channel information begins `24` pt below the hero and uses a grouped
  `26` pt-radius surface;
- channel chat states use a `54` pt top toolbar and a safe-area-aware bottom
  action surface matching the join/subscribed composition.

The shared values are centralized in `NexusContactProfileMetric` and
`NexusCommunityProfileMetric`, not scattered through feature rows.

## Functional integration

- Personal identity, presence, privacy-safe fields, contact rename/add/remove,
  block/unblock, report, profile-photo history and confirmed mutual groups use
  the existing typed `NexusCommunitiesStore` and production API.
- Call, video-call and message actions remain injected typed app actions. When
  an action is not connected, the UI reports an explicit unavailable error; it
  never claims success.
- Channel identity, description, member count, visibility, membership, role,
  latest server-provided activity and management actions are server-driven.
- Channel join/request uses the existing `joinCommunity` API. The
  `CommunityChannelAccessState` derives join, pending and subscribed UI only
  from authoritative membership and fails closed for unknown/non-channel data.
- Full channel history, reactions, comments, gifts, shared media/files/links,
  notification mutation, publication search and forwarding remain visible only
  as explicit unavailable states because no confirmed contract exists in this
  module.
- Stable server user/community/photo IDs back all lists; no array index or
  random UUID is used as persistent identity.
- Controls preserve 44 pt hit targets, VoiceOver labels/hints and Reduce Motion
  handling. Decorative pattern canvases disable hit testing and accessibility.

## Verification

- `swift build --target NexusCommunities`: **PASS**.
- `swift test --filter NexusCommunitiesTests`: **PASS**, 37/37 tests, including
  the new fail-closed channel access-state coverage.
- Simulator capture and pixel diff: pending app-route integration; every state
  remains `VISUAL_REVIEW_REQUIRED`.

## Deterministic recapture

Use a `402 × 874` simulator viewport with a fixed 9:41 status fixture, light
appearance and deterministic server fixtures. Capture the four states above,
then create unmasked `actual.png`, `diff.png`, `overlay.png` and measured
`report.json`. Only measured results may promote a state to `PASS`.

## Remaining server capability gaps

The actionable handoff is in
`docs/backend/gaps/communities-profile-channel.md`. None of those capabilities
is hidden behind a production mock.
