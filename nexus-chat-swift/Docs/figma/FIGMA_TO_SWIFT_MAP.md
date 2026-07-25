# Figma-to-Swift Map

> **2026-07-19 update:** the exact production-screen mapping has moved to
> [`FIGMA_SCREEN_MATRIX.md`](FIGMA_SCREEN_MATRIX.md) and its machine-readable
> companion `FIGMA_SCREEN_MATRIX_2026-07-19.json`. Those files supersede any
> screen-render availability or screen-status statement below. This older map
> is retained only as a page/design-family ownership record.

> Generated from the local offline Figma handoff at `/Users/amirmagomedov/Desktop/NexusFigmaHandoff` on 2026-07-18T17:22:12Z.
> Requested source: [Telegram iOS UI Kit — Community](https://www.figma.com/design/Q10WASJCMawTp2J1QEitGI/Telegram-IOS-UI-Kit--Community-?node-id=6016-11367). The offline payload does not embed a file key, so identity is recorded as requested context, not independently verified payload metadata.

This is a source-ownership map, not a parity claim. `SOURCE_PRESENT_PARITY_UNVERIFIED` means relevant Swift exists but has not been approved against every Figma state. Pages without a dedicated source remain explicitly unmapped.

| # | Figma page | Node ID | Swift owner / source | Status |
|---:|---|---|---|---|
| 1 | Cover | `2:4` | Reference cover only | `REFERENCE_ONLY` |
| 2 | Getting Started | `6036:470` | Project documentation / onboarding reference | `REFERENCE_ONLY` |
| 3 | --- | `2944:26341` | No implementation; organizational separator | `REFERENCE_ONLY` |
| 4 | General | `6016:11367` | `NexusAppFeature/NexusAppRootView.swift`; `NexusChatList/ChatListView.swift`; `NexusMessaging/NexusConversationView.swift`; `NexusProfile/NexusProfileView.swift`; `NexusSettings/*`; `NexusCalls/*`; `NexusStories/*`; `NexusCommunities/*` | `SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 5 | Chat Examples | `6421:5305` | `NexusMessaging/NexusConversationView.swift`; `ConversationPresentation.swift`; `MessagingAttachments.swift`; `NativeVoiceRecorder.swift`; `NativeVideoNoteRecorder.swift` | `SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 6 | Chat List Examples | `6420:5304` | `NexusChatList/ChatListView.swift`; `ChatManagementViews.swift`; `GlobalSearch.swift` | `SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 7 | System | `2944:26607` | `NexusDesignSystem/NexusTokens.swift`; `NexusLiquidMaterial.swift`; `NexusGlassSurface.swift`; `NexusButtons.swift`; `NexusInputField.swift` | `DESIGN_SYSTEM_SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 8 | Gifts Examples | `6592:17837` | No dedicated gifts/subscription UI implementation located | `NO_DEDICATED_IMPLEMENTATION` |
| 9 | --- | `3270:25186` | No implementation; organizational separator | `REFERENCE_ONLY` |
| 10 | App Icons | `6020:23674` | `NexusApp/Assets.xcassets/AppIcon.appiconset` | `ASSET_ONLY` |
| 11 | Backgrounds | `65:2478` | `NexusDesignSystem/NexusAmbientBackground.swift`; approved app assets still required | `DESIGN_SYSTEM_SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 12 | Emoji | `62:2425` | System emoji/media reference; no dedicated exported kit assets | `ASSET_ONLY` |
| 13 | Sources | `2:3` | Reference/source boards; binaries require provenance | `REFERENCE_ONLY` |
| 14 | Materials | `6016:23662` | `NexusDesignSystem/NexusLiquidMaterial.swift`; `NexusGlassSurface.swift`; `NexusTokens.swift` | `DESIGN_SYSTEM_SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 15 | --- | `3270:25185` | No implementation; organizational separator | `REFERENCE_ONLY` |
| 16 | Action Sheets | `6211:4413` | System SwiftUI presentation primitives; no dedicated parity component | `NO_DEDICATED_IMPLEMENTATION` |
| 17 | Alerts | `2944:26356` | System SwiftUI alert/confirmation primitives; no dedicated parity component | `NO_DEDICATED_IMPLEMENTATION` |
| 18 | Buttons | `2944:26349` | `NexusDesignSystem/NexusButtons.swift`; `NexusLiquidMaterial.swift` | `DESIGN_SYSTEM_SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 19 | Contextual Menus | `6916:25534` | System SwiftUI context menus used by feature views; no canonical kit wrapper | `NO_DEDICATED_IMPLEMENTATION` |
| 20 | Folders | `2944:26351` | `NexusChatList/ChatManagement.swift`; `ChatManagementViews.swift`; `ChatListView.swift` | `SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 21 | Keyboards | `2944:26463` | System keyboard/input behavior in feature views; no dedicated implementation | `NO_DEDICATED_IMPLEMENTATION` |
| 22 | Lists | `2944:26345` | `NexusChatList/ChatListView.swift`; `NexusProfile/ProfileSettingsViews.swift`; `NexusSettings/*` | `SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 23 | Messages | `2944:26353` | `NexusMessaging/NexusConversationView.swift`; `ConversationPresentation.swift`; recorders and attachments | `SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 24 | Menus | `6211:4842` | Feature-local menus in ChatList, Messaging, Profile, and Settings; no canonical kit wrapper | `SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 25 | Page Controls | `2944:26343` | System SwiftUI paging primitives; no dedicated parity component | `NO_DEDICATED_IMPLEMENTATION` |
| 26 | Sheets | `6211:4913` | Feature-local SwiftUI sheets; no canonical kit wrapper | `SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 27 | Sliders | `6211:5140` | System controls; no dedicated parity component | `NO_DEDICATED_IMPLEMENTATION` |
| 28 | Tab Bars | `2944:26350` | `NexusAppFeature/NexusAppRootView.swift` | `SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 29 | Text Fields | `6211:5207` | `NexusDesignSystem/NexusInputField.swift`; `NexusAuth/NexusAuthView.swift` | `DESIGN_SYSTEM_SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 30 | Toggles | `2944:26346` | System controls in feature views; no dedicated kit wrapper | `NO_DEDICATED_IMPLEMENTATION` |
| 31 | Toolbars | `2944:26347` | `NexusMessaging/NexusConversationView.swift`; `NexusChatList/ChatListView.swift`; `NexusProfile/NexusProfileView.swift` | `SOURCE_PRESENT_PARITY_UNVERIFIED` |
| 32 | --- | `6036:6069` | No implementation; organizational separator | `REFERENCE_ONLY` |
| 33 | _Kit Helpers | `6036:6068` | Internal Figma helper page; no shipping implementation expected | `REFERENCE_ONLY` |

## Design-family ownership

| Figma family | Swift target |
|---|---|
| Materials / glass surfaces | `NexusDesignSystem/NexusLiquidMaterial.swift`, `NexusGlassSurface.swift`, `NexusTokens.swift` |
| Buttons | `NexusDesignSystem/NexusButtons.swift` |
| Text fields | `NexusDesignSystem/NexusInputField.swift` |
| Backgrounds | `NexusDesignSystem/NexusAmbientBackground.swift` |
| Messages / write bar / media capture | `NexusMessaging/NexusConversationView.swift`, `ConversationPresentation.swift`, `MessagingAttachments.swift`, `NativeVoiceRecorder.swift`, `NativeVideoNoteRecorder.swift` |
| Chat lists / folders / search | `NexusChatList/ChatListView.swift`, `ChatManagementViews.swift`, `GlobalSearch.swift` |
| Stories | `NexusStories/NexusStoryStrip.swift`, `NexusStoryViewer.swift` |
| Profile and profile settings | `NexusProfile/NexusProfileView.swift`, `ProfileSettingsViews.swift` |
| Notification and deletion settings | `NexusSettings/NotificationSettingsView.swift`, `AccountDeletionView.swift` |
| Calls | `NexusCalls/NexusActiveCallView.swift`, `CallHistoryView.swift` |
| Communities | `NexusCommunities/NexusCommunitiesView.swift` |
| Root navigation / tab bar | `NexusAppFeature/NexusAppRootView.swift`, `NexusAppCoordinator.swift` |

Backend/API ownership is outside this matrix: a visual Figma node does not prove an endpoint contract, and an endpoint does not prove a visual state.
