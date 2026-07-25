# Exact Figma Screen Matrix — 2026-07-19 Export

Source export: `/Users/amirmagomedov/Desktop/Telegram-iOS-UI-Kit-Figma-Export-2026-07-19`.

This matrix is derived from the structured indexes `source/file-full.json`, `reports/pages.json`, and `reports/screens-402x874.json`, not from filename guessing. The selection is the exact set of **49 unique top-level `FRAME` nodes whose Figma geometry is 402×874**. Each has a rendered 582×1274 PNG in `screens/`.

Machine-readable source of this table: [`FIGMA_SCREEN_MATRIX_2026-07-19.json`](FIGMA_SCREEN_MATRIX_2026-07-19.json).

## Status rules

- `IMPLEMENTED` means a routed Swift surface exists for the represented state. It does **not** mean 1:1 parity.
- `PARTIAL` means the nearest production surface exists, but exact state, composition, or interaction coverage is incomplete.
- `BACKEND_BLOCKED` means a dedicated production implementation is intentionally absent because its server contract is missing.
- `NOT_IMPLEMENTED` means no dedicated Swift screen exists.
- Every row remains `VISUAL_REVIEW_REQUIRED`. There are **zero parity PASS rows** because this exact reference set has not yet completed deterministic screenshot diffing.

## Exact 49-screen matrix

| # | Page / node | Screen and purpose | Rendered reference | Swift module / primary implementation | Implementation | Parity |
|---:|---|---|---|---|---|---|
| 1 | General `6016:11367` / `6801:13696` | Contacts — contacts root and discovery | `screens/01__6801-13696.png` | NexusCommunities / `Sources/NexusCommunities/NexusCommunitiesView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 2 | General `6016:11367` / `6801:17401` | Chats - Stories — expanded story rail | `screens/02__6801-17401.png` | NexusChatList + NexusStories / `Sources/NexusChatList/ChatListView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 3 | General `6016:11367` / `6806:19022` | Chats - Stories — primary chat list, stories and folders | `screens/03__6806-19022.png` | NexusChatList + NexusStories / `Sources/NexusChatList/ChatListView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 4 | General `6016:11367` / `6802:4522` | Settings — default root state | `screens/04__6802-4522.png` | NexusProfile + NexusSettings / `Sources/NexusProfile/NexusFigmaSettingsHome.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 5 | General `6016:11367` / `6802:6261` | Settings - Expanded — expanded account header | `screens/05__6802-6261.png` | NexusProfile / `Sources/NexusProfile/NexusFigmaSettingsHome.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 6 | General `6016:11367` / `6802:6870` | Settings - Scroll — collapsed/scrolled header | `screens/06__6802-6870.png` | NexusProfile / `Sources/NexusProfile/NexusFigmaSettingsHome.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 7 | General `6016:11367` / `6802:19987` | Chats - Personal — personal conversation | `screens/07__6802-19987.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 8 | General `6016:11367` / `6842:10336` | Chats - Personal — content variant | `screens/08__6842-10336.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 9 | General `6016:11367` / `6865:17384` | Chats - Personal — toolbar/content variant | `screens/09__6865-17384.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 10 | General `6016:11367` / `6802:22938` | Chats - Personal - Info — user profile/actions/media | `screens/10__6802-22938.png` | NexusCommunities / `Sources/NexusCommunities/NexusCommunitiesView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 11 | General `6016:11367` / `6842:11109` | Chats - Personal - Info — alternate media/profile state | `screens/11__6842-11109.png` | NexusCommunities / `Sources/NexusCommunities/NexusCommunitiesView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 12 | General `6016:11367` / `6865:14622` | Chats - Bot — bot identity/start lifecycle | `screens/12__6865-14622.png` | NexusMessaging / `NexusBotGreetingScreen` | `PARTIAL` (backend-gated) | `VISUAL_REVIEW_REQUIRED` |
| 13 | General `6016:11367` / `6865:14645` | Chats - Bot - Info — bot identity/actions | `screens/13__6865-14645.png` | NexusMessaging / `NexusBotProfileView` | `PARTIAL` (backend-gated) | `VISUAL_REVIEW_REQUIRED` |
| 14 | General `6016:11367` / `6965:20347` | Chats - Group — sender-aware group timeline | `screens/14__6965-20347.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 15 | General `6016:11367` / `6965:20376` | Chats - Group - Info — group profile and members | `screens/15__6965-20376.png` | NexusCommunities / `Sources/NexusCommunities/NexusCommunitiesView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 16 | Chat List Examples `6420:5304` / `6896:22425` | Stories and Archived Chats | `screens/16__6896-22425.png` | NexusChatList + NexusStories / `Sources/NexusChatList/ChatListView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 17 | Chat List Examples `6420:5304` / `6929:28569` | Chats - Edit — list-management mode | `screens/17__6929-28569.png` | NexusChatList / `Sources/NexusChatList/ChatListView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 18 | Chat List Examples `6420:5304` / `6916:25064` | Chats - With Tabs — folder filtering | `screens/18__6916-25064.png` | NexusChatList / `Sources/NexusChatList/ChatListView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 19 | Chat List Examples `6420:5304` / `6929:26749` | Chats - Contextual Menu | `screens/19__6929-26749.png` | NexusChatList / `Sources/NexusChatList/ChatListView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 20 | Chat List Examples `6420:5304` / `6929:29043` | Chats - Search | `screens/20__6929-29043.png` | NexusChatList / `Sources/NexusChatList/ChatListView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 21 | Chat List Examples `6420:5304` / `6929:29611` | Chats - Archived Chats | `screens/21__6929-29611.png` | NexusChatList / `Sources/NexusChatList/ChatListView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 22 | Chat Examples `6421:5305` / `6967:17466` | Chats - Secret Chat — E2EE state | `screens/22__6967-17466.png` | NexusMessaging + NexusE2EE / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 23 | Chat Examples `6421:5305` / `6971:29611` | Chats - Media - Video — full viewer | `screens/23__6971-29611.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 24 | Chat Examples `6421:5305` / `6971:30148` | Chats - Media - Photo — full viewer | `screens/24__6971-30148.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 25 | Chat Examples `6421:5305` / `6967:23320` | Incoming-message context menu | `screens/25__6967-23320.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 26 | Chat Examples `6421:5305` / `6967:23898` | Outgoing-message context menu | `screens/26__6967-23898.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 27 | Chat Examples `6421:5305` / `6967:21884` | Chats - Edit — stable-ID message multi-select state | `screens/27__6967-21884.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 28 | Chat Examples `6421:5305` / `6967:27162` | Bots - Greeting | `screens/28__6967-27162.png` | NexusMessaging / `NexusBotGreetingScreen` | `PARTIAL` (backend-gated) | `VISUAL_REVIEW_REQUIRED` |
| 29 | Chat Examples `6421:5305` / `6967:27243` | Bots - Actions | `screens/29__6967-27243.png` | NexusMessaging / `NexusBotInlineActionGrid` | `PARTIAL` (backend-gated) | `VISUAL_REVIEW_REQUIRED` |
| 30 | Chat Examples `6421:5305` / `6967:28977` | Bots - Action Bar | `screens/30__6967-28977.png` | NexusMessaging / `NexusBotReplyKeyboard` | `PARTIAL` (backend-gated) | `VISUAL_REVIEW_REQUIRED` |
| 31 | Chat Examples `6421:5305` / `6971:30793` | Bots - Web | `screens/31__6971-30793.png` | NexusMessaging / secure `NexusBotWebApplicationView` | `PARTIAL` (backend-gated) | `VISUAL_REVIEW_REQUIRED` |
| 32 | Chat Examples `6421:5305` / `6972:31055` | Bots - Mini App | `screens/32__6972-31055.png` | NexusMessaging / secure `NexusBotWebApplicationView` | `PARTIAL` (backend-gated) | `VISUAL_REVIEW_REQUIRED` |
| 33 | Chat Examples `6421:5305` / `6967:28396` | Bots - Menu | `screens/33__6967-28396.png` | NexusMessaging / `NexusBotCommandMenu` | `PARTIAL` (backend-gated) | `VISUAL_REVIEW_REQUIRED` |
| 34 | Chat Examples `6421:5305` / `6972:31153` | Channel - Join — preview/join CTA | `screens/34__6972-31153.png` | NexusCommunities + NexusMessaging / `Sources/NexusCommunities/NexusCommunitiesView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 35 | Chat Examples `6421:5305` / `6972:31561` | Channel - Default | `screens/35__6972-31561.png` | NexusMessaging + NexusCommunities / `Sources/NexusCommunities/NexusCommunitiesView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 36 | Chat Examples `6421:5305` / `6973:36421` | Write Bar - Idle | `screens/36__6973-36421.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 37 | Chat Examples `6421:5305` / `7016:16003` | Write Bar - Attach | `screens/37__7016-16003.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 38 | Chat Examples `6421:5305` / `7016:16345` | Write Bar - Attach - Stacked | `screens/38__7016-16345.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 39 | Chat Examples `6421:5305` / `6974:40673` | Write Bar - Emoji — GIF/emoji/sticker selector | `screens/39__6974-40673.png` | NexusMessaging / `NexusConversationView.swift` (`NexusEmojiPickerPanel`) | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 40 | Chat Examples `6421:5305` / `6974:41463` | Write Bar - Emoji - Full | `screens/40__6974-41463.png` | NexusMessaging / `NexusConversationView.swift` (`ComposerAccessoryStateMachine`) | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 41 | Chat Examples `6421:5305` / `6974:40077` | Write Bar - Video Message | `screens/41__6974-40077.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 42 | Chat Examples `6421:5305` / `6974:37155` | Write Bar - Typing | `screens/42__6974-37155.png` | NexusMessaging / `Sources/NexusMessaging/NexusConversationView.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 43 | Gifts Examples `6592:17837` / `6974:42603` | Gifts - Strangers - Profile — gallery | `screens/43__6974-42603.png` | NexusProfile / `Sources/NexusProfile/NexusGifts.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 44 | Gifts Examples `6592:17837` / `6975:43555` | Stranger gift details — default | `screens/44__6975-43555.png` | NexusProfile / `Sources/NexusProfile/NexusGifts.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 45 | Gifts Examples `6592:17837` / `6975:43813` | Stranger gift details — alternate | `screens/45__6975-43813.png` | NexusProfile / `Sources/NexusProfile/NexusGifts.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 46 | Gifts Examples `6592:17837` / `6975:44522` | Gifts - Your - Profile — owned gallery | `screens/46__6975-44522.png` | NexusProfile / `Sources/NexusProfile/NexusGifts.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 47 | Gifts Examples `6592:17837` / `6975:45744` | Owned gift details/actions | `screens/47__6975-45744.png` | NexusProfile / `Sources/NexusProfile/NexusGifts.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 48 | Gifts Examples `6592:17837` / `6975:46653` | Gift crafting | `screens/48__6975-46653.png` | NexusProfile / `Sources/NexusProfile/NexusGifts.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |
| 49 | Gifts Examples `6592:17837` / `6975:47293` | Gift crafting selection | `screens/49__6975-47293.png` | NexusProfile / `Sources/NexusProfile/NexusGifts.swift` | `IMPLEMENTED` | `VISUAL_REVIEW_REQUIRED` |

## Totals

| Status | Count |
|---|---:|
| `IMPLEMENTED` | 41 |
| `PARTIAL` | 8 |
| `BACKEND_BLOCKED` | 0 |
| `NOT_IMPLEMENTED` | 0 |
| `VISUAL_REVIEW_REQUIRED` | 49 |
| `PASS` | 0 |

Measured unmasked reports currently exist for `6801:13696`, `6802:6261`, `6802:19987`, `6965:20347`, `6965:20376`, `6806:19022`, `6974:40673`, `6974:41463`, and `7016:16003`. Every result remains `VISUAL_REVIEW_REQUIRED`; the remaining nodes still need deterministic Simulator capture and diff, and no existing metric justifies a parity `PASS`.
