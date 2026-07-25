# Implemented component list

Snapshot: 2026-07-19.

The local Figma export contains 398 component sets and 2,067 component records. The existing detailed [FIGMA_COMPONENT_MATRIX.md](../figma/FIGMA_COMPONENT_MATRIX.md) was generated from an older offline handoff and must not be treated as a complete 398-set code parity claim. The list below records components that are present in the Swift source now.

## Shared Nexus design system

| Swift component/token | File | Coverage |
|---|---|---|
| `NexusColor`, `NexusSpacing`, `NexusRadius`, `NexusControlMetric`, `NexusMotion` | `Sources/NexusDesignSystem/NexusTokens.swift` | shared tokens; full Figma variable provenance unavailable |
| `NexusGlassSurface`, `NexusControlCluster` | `NexusGlassSurface.swift` | shared material containers |
| `NexusLiquidSurface`, `NexusLiquidCapsule`, `NexusLiquidOrb`, `NexusLiquidPanel`, `NexusLiquidContainer` | `NexusLiquidMaterial.swift` | typed glass geometry |
| `NexusLiquidMorphingCapsule`, `NexusLiquidPressStyle` | `NexusLiquidMaterial.swift` | selection/press morph behavior |
| `NexusGlassButton`, `NexusGlassIconButton` | `NexusButtons.swift` | button prominence and icon controls |
| `NexusInputField` | `NexusInputField.swift` | typed input variants |
| `NexusSegmentedRing` | `NexusSegmentedRing.swift` | segmented control |
| `NexusRemoteImage` | `NexusRemoteImage.swift` | bounded remote-image phases |
| `NexusAmbientBackground` | `NexusAmbientBackground.swift` | branded background |
| `NexusBrandMark` | `NexusBrandMark.swift` | Nexus-owned branding |
| `NexusConversationMetric`, `NexusConversationTypography` | `NexusMessagingMetrics.swift` | measured conversation geometry/type |
| `NexusTopChromeSlotPresentation` | `NexusTopChromeSlotPresentation.swift` | shared top chrome state |

## Product components

| Component family | Primary Swift surface | Current state |
|---|---|---|
| Four-tab app shell and typed routes | `NexusAppRootView`, `NexusAppCoordinator` | implemented; restoration not fully qualified |
| Chat row, archive row, folders, edit toolbar, search and context menu | `ChatListView`, `ChatListRow` | implemented; 0 visual PASS |
| Story rail/rings/viewer | `NexusStoryStrip`, `NexusStoryViewer` | basic lifecycle implemented |
| Conversation toolbar/timeline/message bubble | `NexusConversationView` | broad renderer, secret state, media viewers, typed context menus and multi-select implemented |
| Composer accessory state machine | `NexusConversationView` | idle/typing/attach/emoji/video-note states implemented |
| Voice/video-note recorder and playback coordinator | `NativeVoiceRecorder`, `NativeVideoNoteRecorder`, `MediaPlaybackCoordinator` | integrated; physical-device qualification pending |
| Ordinary media viewer/resource handling | `OrdinaryMediaResourceService`, conversation media views | foreground path implemented; durable transfer absent |
| Contacts and community rows/profiles | `NexusCommunitiesView`, `NexusCommunityProfileView`, `NexusChannelConversationPreviewView` | contacts, personal/group/channel profile and join/subscribed states implemented |
| Settings hero/grouped rows | `NexusFigmaSettingsHome` | three Figma states implemented |
| Gifts gallery/detail/crafting | `NexusGiftsView` | UI implemented; production service fail-closed |
| Bot greeting/profile/actions/keyboard/menu/web app | `NexusBotExperienceViews`, `NexusBotWebApplicationView` | partial and backend-gated |
| Active audio/video call UI | `NexusActiveCallView` | implemented; signed-device matrix pending |

## Component parity limitations

- No reusable component has been promoted to Figma parity `PASS` through a complete snapshot matrix.
- Figma variables and variable collections are absent from the export.
- Distinctive Community assets are not licensed for shipping.
- The project does not yet have a dedicated `NexusDesignSystem` snapshot-test target covering every variant.
- A typed Swift component does not imply that all Figma variant axes, pressed/disabled/loading states, Dynamic Type sizes or themes are complete.
