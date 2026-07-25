# Figma → Swift map: chat and messaging

> **2026-07-19 update:** the new structured export supplies rendered references
> for all 49 exact top-level 402×874 screens. Use
> [`../figma/FIGMA_SCREEN_MATRIX.md`](../figma/FIGMA_SCREEN_MATRIX.md) for current
> screen status. Earlier `BLOCKED_BY_FIGMA` statements caused only by a missing
> PNG are historical; they are not parity PASS and require fresh diffs against
> the 2026-07-19 files.

Дата среза: 2026-07-18  
Статус: `CURRENT_IMPLEMENTATION_AUDITED`; этот документ не присваивает
`pixel-perfect` или visual-parity `PASS`.

## Источники и правила

- Точные Figma ID, имена, размеры, hierarchy и variants взяты из
  `docs/figma/partials/CHAT_AND_MESSAGING_INDEX.json`.
- Swift mapping получен из фактически существующих `Package.swift`,
  `Sources/**` и `Tests/**`.
- `WIRED` означает, что route/state/data path существует. Это не означает
  визуальное совпадение с Figma.
- `PARTIAL` означает, что путь работает только для части состояния или не имеет
  типизированного Figma-component эквивалента.
- `NOT_IMPLEMENTED` означает отсутствие отдельного production state/component
  в текущем Swift-коде.
- Все screen frames ниже имеют точный размер `402 × 874` и являются прямыми
  детьми page, поэтому `section = null`.

## Screen frames

| Page | Figma node / exact name | Текущий Swift route и screen | Фактические Swift components/state | Mapping |
|---|---|---|---|---|
| General `6016:11367` | `6801:17401` — `Chats - Stories` | `NexusAuthenticatedShell.chats()` → `ChatListView` | one measured top chrome; `NexusStoryStrip` expanded slot; `ChatListRow`; Figma toolbar `6041:4664` | IMPLEMENTED — 52+101+51 geometry and 62×81 story tiles; visual diff blocked because no rendered local reference |
| General `6016:11367` | `6806:19022` — `Chats - Stories` | `NexusAuthenticatedShell.chats()` → `ChatListView` | compact story slot, `ChatListStore`, `ChatListRow`; Figma toolbar `6041:3106` | `BLOCKED_BY_FIGMA` — compact slot and 52+51 chrome implemented; [Simulator actual](../../artifacts/visual/chat-list/6806-19022/light/actual.png) exists, but no reference PNG was exported |
| Chat List Examples `6420:5304` | `6896:22425` — `Chats - Stories and Archived Chats` | `ChatListView` + `NexusStoryStrip`; real archive projection via `ChatListScope.archive` | inline `archiveEntry`, `selectScope(.archive)`, bounded archive projection | IMPLEMENTED — row appears only for authoritative/cached archived data and never invents a count; visual diff pending reference export |
| Chat List Examples `6420:5304` | `6929:28569` — `Chats - Edit` | `ChatListView` | `isEditingChats`, `selectedChatIDs`, `bulkActionBar`, `selectionIndicator` | WIRED; visual/snapshot parity не проверена |
| Chat List Examples `6420:5304` | `6916:25064` — `Chats - With Tabs` | `ChatListView` | 370×41 `filters`, 35 pt typed items, `ChatListFilter.all/unread/personal/communities` | IMPLEMENTED for existing Nexus local filters; independent server-synced folder CRUD remains backend `UNKNOWN` |
| Chat List Examples `6420:5304` | `6929:26749` — `Chats - Contextual Menu` | `ChatListView` | native `.contextMenu`, `mutationMenu`, native `.swipeActions` | WIRED; Figma contextual-menu geometry/variants не вынесены в typed component |
| Chat List Examples `6420:5304` | `6929:29043` — `Chats - Search` | `ChatListView` | `searchBar`, `globalSearchContent`, `GlobalSearchRow`, `ChatListStore` search state | PARTIAL — messages/chats/users реализованы; media/files/links/music/download categories отсутствуют |
| Chat List Examples `6420:5304` | `6929:29611` — `Chats - Archived Chats` | `ChatListView` | `ChatListScope.archive`, `selectScope`, archive repository projection | WIRED; visual/snapshot parity не проверена |
| General `6016:11367` | `6802:19987` — `Chats - Personal` | `SelectedChatRoute` → `NexusConversationView` | typed metrics in `NexusMessagingMetrics`; exact 402×874 toolbar/write-bar bounds, affine Figma background paints, timeline/composer backed by the production messaging store | `VISUAL_REVIEW_REQUIRED` — build/tests pass; [measured diff](../../artifacts/visual/conversation-personal/6802-19987/light/report.json) exists; fixture content and unavailable `Toys` vector still differ |
| General `6016:11367` | `6842:10336` — `Chats - Personal` | `SelectedChatRoute` → `NexusConversationView` | текущий state определяется `ChatSummary.kind/role`, а не Figma node | PARTIAL — frame использует `Type=Channels`, но отдельной same-name Swift state нет |
| General `6016:11367` | `6865:17384` — `Chats - Personal` | `SelectedChatRoute` → `NexusConversationView` | idle composer, personal-only profile/call closures | WIRED; visual/snapshot parity не проверена |
| General `6016:11367` | `6865:14622` — `Chats - Bot` | unknown backend chat kinds remain fail-closed; no production bot route | no verified bot discriminator, Start state, greeting or Mini App service | `BLOCKED_BY_BACKEND` — exact missing contract: `docs/backend/gaps/bot_conversations.md`; fake Start and `/start` text fallback are forbidden |
| General `6016:11367` | `6865:14645` — `Chats - Bot - Info` | no production bot-profile route | generic profile DTO has no bot/verified/Mini App authority | `BLOCKED_BY_BACKEND` — rendered frame is indexed, but production cannot infer bot identity or actions |
| General `6016:11367` | `6965:20347` — `Chats - Group` | `SelectedChatRoute` → `NexusConversationView`; identity action → `NexusCommunityProfileView` | `MessagingContext(chatKind:.group, role:...)`; exact shared conversation metrics; bulk `MessageSenderDirectory`; immutable sender snapshot fallback; server-backed community profile route | `VISUAL_REVIEW_REQUIRED` — [measured diff](../../artifacts/visual/conversation-group/6965-20347/light/report.json) exists; author name/avatar now use the verified members contract without N+1 requests; aggregate online/typing toolbar state and exact licensed art remain absent |
| General `6016:11367` | `6965:20376` — `Chats - Group - Info` | `NexusCommunityProfileView` → `CommunityDetailView` | expanded measured profile header, permission-gated action rail, member selector/list/search, live `NexusCommunitiesStore` | `VISUAL_REVIEW_REQUIRED` — [measured diff](../../artifacts/visual/community-group-profile/6965-20376/light/report.json); video chat/mute, online aggregate and media tabs remain backend-blocked rather than mocked |
| Chat Examples `6421:5305` | `6967:17466` — `Chats - Secret Chat` | `SelectedChatRoute` → `NexusConversationView` | `MessagingSendPolicy.secretRequiresE2EE`, warning state | PARTIAL — secret plaintext fail-closed; E2EE transport не подключён к `NexusMessaging` conversation path |
| Chat Examples `6421:5305` | `6972:31153` — `Channel - Join` | directory/join выполняет `NexusCommunitiesView`; conversation открывается после authoritative join | `NexusCommunitiesStore`, `LiveNexusCommunitiesAPI`; отдельного channel-join composer screen нет | NOT_IMPLEMENTED как отдельный Figma screen |
| Chat Examples `6421:5305` | `6972:31561` — `Channel - Default` | `SelectedChatRoute` → `NexusConversationView` | `MessagingContext(chatKind:.channel, role:...)`, `channelRoleRequired` | PARTIAL — generic toolbar; typed channel header/profile/read-only variants отсутствуют |
| Chat Examples `6421:5305` | `6973:36421` — `Write Bar - Idle` | `NexusConversationView.composer` | SwiftUI `TextField(axis:.vertical)`, 42 pt paperclip/input/capture controls, 28 pt outer insets, 6 pt gaps, 74 pt total height from component `6036:2594` | `VISUAL_REVIEW_REQUIRED` — exact bounds are implemented and included in the `6802:19987` visual artifact; isolated component snapshot remains pending |
| Chat Examples `6421:5305` | `7016:16003` — `Write Bar - Attach ` | `NexusConversationView` 595 pt sheet | private `AttachmentPickerSheet`; native Photos/file paths plus verified voice/video-note capture; Figma 70 pt header and 103 pt bottom tool rail | PARTIAL — real single-selection pipeline is wired; a fake thumbnail grid is intentionally not shown and multi-item albums remain backend/client-model blocked; strict diff: `artifacts/visual/composer-attachment/7016-16003/light/report.json` |
| Chat Examples `6421:5305` | `7016:16345` — `Write Bar - Attach - Stacked` | large detent of `AttachmentPickerSheet` | same verified pickers and capability-gated tool rail | PARTIAL — large/stacked presentation exists; atomic album/stack model is not claimed without a confirmed contract |
| Chat Examples `6421:5305` | `6974:40673` — `Write Bar - Emoji` | `NexusConversationView.emojiPicker` | private `NexusEmojiPickerPanel`, `ComposerAccessoryStateMachine`; 346 pt compact geometry, category/search/grid/backspace | PARTIAL — Unicode emoji input is production-wired; GIF/sticker controls remain visibly unavailable pending typed send contracts; strict diff: `artifacts/visual/composer-emoji/6974-40673/light/report.json` |
| Chat Examples `6421:5305` | `6974:41463` — `Write Bar - Emoji - Full` | `NexusConversationView.emojiPicker` full surface | deterministic vertical expansion/collapse, header/timeline replacement, accessibility actions | PARTIAL — full emoji surface implemented; GIF/sticker transport remains unverified; strict diff: `artifacts/visual/composer-emoji-full/6974-41463/light/report.json` |
| Chat Examples `6421:5305` | `6974:40077` — `Write Bar - Video Message` | `NexusConversationView` full-screen overlay | `VideoNoteRecordingSheet`, `NativeVideoNoteRecorder`, `ComposerCaptureStateMachine`; large circular preview, progress, cancel/lock guidance and finish control | PARTIAL — foreground capture/upload/send exists; pause/resume, camera switch and flash are not falsely exposed |
| Chat Examples `6421:5305` | `6974:37155` — `Write Bar - Typing` | `NexusConversationView.composer` | nonempty `store.draft` morphs capture button to `sendButton` | WIRED; exact Figma geometry and keyboard screenshot parity absent |

## Component sets

| Figma component set | Exact axes | Swift owner/component | Mapping |
|---|---|---|---|
| `6027:251` `Row - Chats` | `Type=Default|Group`; text/boolean properties from handoff | `ChatListRow`, private `ChatListAvatar`, `ChatListPresentation` | PARTIAL — not a typed variant API; several Figma properties have no domain field |
| `6026:2360` `_Message` | `Default|Video Message|Photo|Album|Voice Message|Video|Sticker` | `ChatSummary.subtitle` rendered inline by `ChatListRow` | PARTIAL — no typed preview renderer or album/media thumbnail variant |
| `5:1136` `_Folder` | `Selected=True|False` | `ChatListView.filters`, `ChatListFilter` | PARTIAL — local filters only; no persisted folder entity |
| `6041:1607` `_Story` | `Type=Default|LIVE|My Story|Watched`, `Expaned=False|True` | private `StoryRailTile` in `NexusStoryStrip` | PARTIAL — no typed compact/expanded or LIVE variant |
| `6806:18745` `Story Outline` | `Type=Storie|Live Sream` | `NexusSegmentedRing` | PARTIAL — viewed segments exist; live-stream type absent |
| `6041:4663` `Toobar - Top - Chats` | `Type=Default|Stories Expanded` | `ChatListView.compactHeader` + injected story header | PARTIAL — no one-to-one typed toolbar component |
| `6036:3685` `_Search - Top` | `Mode=Light|Dark`, `State=Placeholder|Value|Typing` | `ChatListView.searchBar` | PARTIAL — appearance follows environment; no explicit typed axes |
| `6133:11727` outer `Message` | `Default|Gift|Greeting|Capsule` | `MessageBubble`, `ConversationDateSeparator`, state/service labels | PARTIAL — gift/greeting renderers absent |
| `6771:7156` bubble `Message` | `Sender=False|True` × 12 message types | private `MessageBubble`, `MediaMessageContent`, `StructuredMessageContent` | PARTIAL — exact coverage listed below |
| `6130:16901` `Media Message` | `Type=Photo|Video`; disappearing-mask boolean | `MediaMessageContent`, `MediaAttachmentCard`, prepared image/video views | PARTIAL — ordinary photo/video exist; disappearing mask is not parity-complete |
| `6121:6093` `_Voice Message` | `Lenght=Short|Medium|Large` | `NativeAudioAttachment`, `PreparedAudioAttachment`, `AudioWaveformProgress` | PARTIAL — layout length is content-driven, not exact enum variants |
| `6123:6217` `_File Message` | `Type=Audio|Default|Media` | `MediaAttachmentCard` document/audio paths, document preview | PARTIAL — no typed Figma file enum |
| `6131:1169` `_Message Reply` | `Type=Default|Media|Video Message` | bubble `replyPreview`, `ReplyComposerPanel` | PARTIAL — preview is currently text-only |
| `6035:2423` `Write Bar` | `Idle|Typing|Video Message|Voice Message|Channels|Button` | `NexusConversationView.composer`, `ComposerCaptureStateMachine`, `ComposerAccessoryStateMachine` | PARTIAL — typed interaction states are implemented; channel/button specializations remain feature-owned |
| `6793:20439` `_Write Bar` | `Mode=Light|Dark` and boolean/text properties | SwiftUI `TextField(axis:.vertical)` and adjacent buttons | PARTIAL — no TextKit 2/entities/selection model |
| `6036:778` `_Write Bar - Reply` | `Sticker|Photo|Text Message|Call|Voice Message|Video Message` | `ReplyComposerPanel` | PARTIAL — current preview is a bounded text string, not typed media/call variants |

## Bubble variants: exact Figma IDs → current renderer

| Message type | Incoming Figma ID | Outgoing Figma ID | Current Swift rendering | Mapping |
|---|---|---|---|---|
| Text | `6771:7157` | `6786:8283` | `MessageBubble.messageText` | WIRED |
| Voice | `6770:4993` | `6786:8310` | media attachment → `NativeAudioAttachment` / `PreparedAudioAttachment` | WIRED, parity unverified |
| File | `6772:11600` | `6786:8334` | document/audio attachment path in `MediaAttachmentCard` | WIRED, parity unverified |
| Contact | `6772:30825` | `6786:8358` | read-only `StructuredMessageContent.contact` | PARTIAL — send contract intentionally unavailable |
| Media | `6772:31435` | `6786:8382` | `MediaMessageContent` / `MediaAttachmentCard` | WIRED, parity unverified |
| Message + Caption Above | `6772:32529` | `6786:8409` | generic media caption; placement is not preserved in `Message` domain | PARTIAL |
| Message + Caption Bottom | `6772:32666` | `6786:8438` | generic media caption | PARTIAL |
| Map | `6772:32977` | `6786:8469` | read-only `StructuredMessageContent.location` | PARTIAL — send contract intentionally unavailable |
| Video | `6773:2836` | `6786:8516` | prepared video or circular video-note surface | WIRED, parity unverified |
| Sticker - Emoji | `6773:5197` | `6786:8546` | `MediaKind.sticker/gif` exists, but live decoder does not produce a dedicated sticker/GIF renderer | NOT_IMPLEMENTED as dedicated variant |
| Poll | `6775:16309` | `6786:8492` | read-only `StructuredMessageContent.poll` | PARTIAL — vote/send schema unknown |
| Call | `6973:31766` | `6973:31794` | no dedicated call-message document/renderer | NOT_IMPLEMENTED |

## Actual Swift ownership

- Composition/navigation: `Sources/NexusAppFeature/NexusAppRootView.swift`,
  `Sources/NexusAppFeature/NexusAppCoordinator.swift`.
- Chat list: `Sources/NexusChatList/ChatListModels.swift`,
  `ChatListRepository.swift`, `ChatListStore.swift`, `ChatListView.swift`,
  `GlobalSearch.swift`, `ChatManagement.swift`, `PersonalChatService.swift`.
- Messaging: `Sources/NexusMessaging/MessagingContracts.swift`,
  `MessagingRepository.swift`, `MessagingStore.swift`,
  `LiveMessagingRemoteAPI.swift`, `NexusConversationView.swift`.
- Stories: `Sources/NexusStories/StoryModels.swift`, `StoriesRemoteAPI.swift`,
  `NexusStoriesStore.swift`, `NexusStoryStrip.swift`,
  `NexusStoryViewer.swift`.
- Stable domain IDs/models: `Sources/NexusDomain/ChatModels.swift`,
  `Sources/NexusDomain/MessageModels.swift`.
- Local ownership: `Sources/NexusPersistence/NexusDatabase.swift` implements
  `ChatCache`, `MessageCache` and `ComposerDraftStore`.

No current component in this scope has an independent snapshot test, Figma-node
provenance metadata, `#Preview`, or measured screenshot diff. Therefore no row
in this document is marked visual-parity `PASS`.
