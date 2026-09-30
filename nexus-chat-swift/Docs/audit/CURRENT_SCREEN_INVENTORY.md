# Nexus iOS — инвентаризация текущих экранов

Дата аудита: 2026-07-18. Актуализировано: 2026-08-11.
Статус здесь означает наличие Swift implementation, а не Figma parity или production qualification.

## App shell

Текущий код объявляет четыре основные product tabs:

1. Контакты;
2. Звонки;
3. Чаты;
4. Настройки.

На iOS 18+ Search представлен отдельной системной `Tab(role: .search)` destination, но не входит в enum основных product tabs. В iOS 17 fallback остаются четыре item. Groups/channels доступны через chat/community flows, отдельной нижней вкладки нет.

## Screen matrix

| Область | Экран/состояние | Implementation | Data source | Статус |
| --- | --- | --- | --- | --- |
| Startup | Bootstrap/loading | `NexusAppRootView` | Coordinator/bootstrap services | Реализовано |
| Startup | Bootstrap error/retry | `NexusAppRootView` | Coordinator error state | Реализовано |
| Security | App lock gate | `NexusAppLockGateView` | LocalAuthentication/preferences | Реализовано |
| Security | App-switcher privacy shield | `NexusPrivacyShield` | Local presentation state | Реализовано |
| Auth | Sign in email | `NexusAuthView` | AuthStore/LiveAuthRemoteAPI + RU/EN typed copy | Реализовано |
| Auth | Registration email | `NexusAuthView` | AuthStore/LiveAuthRemoteAPI + RU/EN typed copy | Реализовано |
| Auth | Code confirmation/resend/cooldown | `NexusAuthView` | AuthStore + RU/EN typed copy | Реализовано |
| Auth | Initial profile setup | `NexusAuthView` | AuthStore + RU/EN typed copy | Реализовано |
| Shell | Four-tab root | `NexusAppRootView` | Coordinator | Реализовано |
| Shell | Search destination | `NexusAppRootView` | Global search stores | iOS 18+ отдельная destination |
| Chats | Chat list | `ChatListView` | OfflineFirstChatListRepository | Реализовано |
| Chats | Stories rail | `NexusStoryStrip` inside chat list | Stories API/store | Реализовано |
| Chats | All/Unread/Personal/Groups/Channels filters | `ChatListView` | Local filter + cached/remote chats | Реализовано |
| Chats | Archive row/list behavior | `ChatListView` | Chat management API/cache | Реализовано |
| Chats | Chat row/swipe actions | `ChatListRow` | ChatListStore | Реализовано |
| Chats | Global/user search results | `ChatListView`, `GlobalSearch` | `/search`, `/users/search` adapters | Реализовано |
| Chats | Hidden chats | `HiddenChatsView` | Server list + device-owner auth | Реализовано |
| Chats | Destructive confirmations | `ChatManagementViews` | Chat management API | Реализовано |
| Messaging | Personal/group/channel conversation | `NexusConversationView` | MessagingStore/repository/API/cache | Реализовано |
| Messaging | Loading/offline/error timeline | `NexusConversationView` | MessagingStore | Реализовано |
| Messaging | Message bubbles/renderers | `NexusConversationView` | Domain Message | Реализовано частично по типам |
| Messaging | Composer idle/text/reply/edit | `NexusConversationView` | Draft store/MessagingStore | Реализовано |
| Messaging | Attachment sheet | `NexusConversationView` | PhotosUI/document picker/services | Реализовано для photo/video/document |
| Messaging | Voice recording/preview/playback | `NativeVoiceRecorder`, conversation sheets | AVFoundation + upload API | Реализовано |
| Messaging | Video-note capture/playback | `NativeVideoNoteRecorder`, conversation UI | AVFoundation + media path | Реализовано, qualification не подтверждена |
| Messaging | Message search | Conversation search UI | Messaging API | Реализовано |
| Messaging | Forward target/preview | Conversation forwarding UI | Messaging API | Реализовано |
| Messaging | Image preview | Conversation media presentation | Remote resource service | Реализовано |
| Messaging | Video/audio playback | Conversation media presentation | Shared playback coordinator/AVPlayer | Реализовано |
| Messaging | Document preview/share | QuickLook bridge | Bounded foreground download | Реализовано |
| Calls | Call history | `CallHistoryView` | LiveCallHistoryService | Реализовано |
| Calls | Active audio/video call | `NexusActiveCallView` | CallCoordinator/WebRTC | Реализовано, physical matrix открыта |
| Calls | System incoming/outgoing call | CallKit/PushKit runtime | Call REST/signaling | Реализовано, signed-device validation открыта |
| Contacts | Contacts/search/directory | `NexusCommunitiesView(.contacts)` | Communities API | Реализовано |
| Contacts | User/contact profile | Nested views in `NexusCommunitiesView` | Communities/user API | Реализовано |
| Contacts | Add contact/block/report | Nested community/contact flows | User/contact routes | Реализовано |
| Groups/channels | Directory/create/join | `NexusCommunitiesView` | Communities API | Реализовано |
| Groups/channels | Community details | Nested views in `NexusCommunitiesView` | Communities API | Реализовано |
| Groups/channels | Edit/manage/members/admins | Nested views in `NexusCommunitiesView` | Communities API | Реализовано |
| Groups/channels | Invites/join requests | Nested views in `NexusCommunitiesView` | Communities API | Реализовано |
| Stories | Composer | Story composer in `NexusStoryStrip` | Stories API/media upload | Реализовано |
| Stories | Viewer/progress/navigation | `NexusStoryViewer` | Stories store/API | Реализовано |
| Stories | Reactions/replies/delete | Viewer/store flows | Stories API | Реализовано |
| Profile | Own profile/settings home | `NexusProfileView` | ProfileStore/API | Реализовано |
| Profile | Edit name/username/bio/avatar | `ProfileEditorView` | Profile API/upload | Реализовано |
| Profile | Active devices/session revoke | `ActiveSessionsView` | Sessions API | Реализовано |
| Settings | Privacy overview/visibility | `PrivacySettingsView`, `PrivacyVisibilityPickerView` | Profile/privacy API | Реализовано |
| Settings | Blocked users | `ProfileBlockedUsersView` | Profile API | Реализовано |
| Settings | Notifications | `NotificationSettingsView` | Notification settings API/cache | Реализовано |
| Settings | Appearance | `ProfileAppearanceView` | Local preference | Реализовано |
| Settings | Language | `ProfileLanguageView` | Account-scoped local preference / locale session | Реализовано частично; 80-key RU/EN Auth catalog подключён, остальные product surfaces ещё не каталогизированы полностью |
| Settings | Data/cache | `ProfileDataSettingsView` | Account-owned file/cache manager | Реализовано |
| Settings | QR | `ProfileQRCodeView` | Local profile representation | Реализовано |
| Settings | Subscriptions | `ProfileSubscriptionsView` | Profile entitlements/API state | Реализовано по подтверждённым данным |
| Settings | App lock/Face ID | `ProfileAppLockView` | LocalAuthentication/preferences | Реализовано |
| Settings | Account deletion | `AccountDeletionView` | Deletion request/confirm service | Реализовано; signed-device qualification открыта |

## Message content coverage

Подтверждены native render/send paths:

- text;
- photo;
- video;
- document/file;
- voice;
- reply metadata;
- edit/delete;
- reactions;
- pin/forward/copy/share;
- basic media playback/preview.

Strict contact/location/poll/checklist documents декодируются и отображаются receive-only. Typed creation для них отсутствует и намеренно закрыта до authoritative DTOs. Полная матрица всех Figma message variants и states не подтверждена.

## Не найденные отдельные production screens

- chat folders management с синхронизируемым backend contract;
- group call UI/runtime;
- единый Downloads manager screen с background/resumable transfers;
- Nexus Browser Workspace/Quick View tab system;
- full document office renderers;
- scheduled/recurring message management;
- полноценный media editor crop/draw/trim pipeline;
- snapshot/debug visual-parity gallery.

Отдельные элементы могли существовать в legacy Flutter client, но в текущем Swift tree они не представлены как завершённые production screens.

## Ограничение визуального аудита

Наличие экрана в таблице не означает соответствие Figma 1:1. На дату аудита полный структурированный Figma index и per-screen reference/actual/diff pipeline не завершены, поэтому ни одному экрану здесь не присвоен `parity PASS`.
