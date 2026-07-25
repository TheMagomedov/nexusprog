# Feature dependency graph: chat and messaging

Дата среза: 2026-07-18. Граф отражает текущий Swift-код и подтверждённые
backend boundaries; он не описывает желаемые, но ещё не созданные модули как
существующие.

## Runtime graph

```mermaid
flowchart TD
    Auth[Authenticated UserProfile] --> Shell[NexusAuthenticatedShell]
    Flags[NexusBuildRolloutManifest] --> Shell
    Shell --> ChatRoute[NexusShellTab.chats]
    ChatRoute --> CLV[ChatListView]
    ChatRoute --> StoryStrip[NexusStoryStrip]

    CLV --> CLS[ChatListStore @MainActor]
    CLS --> CLR[OfflineFirstChatListRepository actor]
    CLR --> ChatDB[(NexusDatabase / ChatCache)]
    CLR --> ChatHTTP[HTTPChatListRemoteSource]
    ChatHTTP --> ChatsAPI[GET/PATCH chats API]

    CLS --> GlobalSearch[LiveGlobalSearchRemoteSource]
    CLS --> UserSearch[LiveGlobalUserSearchRemoteSource]
    GlobalSearch --> SearchAPI[Search APIs]
    UserSearch --> SearchAPI

    StoryStrip --> StoryStore[NexusStoriesStore @MainActor]
    StoryStore --> StoryAPI[LiveNexusStoriesAPI]
    StoryAPI --> StoriesBackend[Stories/files endpoints]

    CLV -->|stable ChatSummary.chatID| SelectedRoute[SelectedChatRoute]
    SelectedRoute --> Conversation[NexusConversationView]
    Conversation --> MS[MessagingStore @MainActor]
    MS --> MR[MessagingRepository actor]
    MR --> MsgDB[(NexusDatabase / MessageCache)]
    MR --> DraftDB[(NexusDatabase / ComposerDraftStore)]
    MR --> MsgAPI[LiveMessagingRemoteAPI]
    MsgAPI --> MessagesBackend[Messages/reactions/files endpoints]

    MainWS[Main realtime socket] --> Coordinator[NexusAppCoordinator]
    Coordinator -->|debounced invalidation| CLS
    Coordinator -->|debounced invalidation| MS
    Coordinator -->|debounced invalidation| StoryStore

    Conversation --> Playback[MediaPlaybackCoordinator]
    Conversation --> Voice[NativeVoiceRecorder]
    Conversation --> VideoNote[NativeVideoNoteRecorder]
    Conversation --> MediaService[OrdinaryMediaResourceService actor]
    MediaService --> MsgAPI

    Design[NexusDesignSystem] --> CLV
    Design --> StoryStrip
    Design --> Conversation
```

## Package dependency direction

| Target | Relevant direct dependencies | Owned state/resource in this scope |
|---|---|---|
| `NexusDomain` | `NexusCore` | stable `ChatID`, `MessageID`, `ClientMessageID`, `ChatSummary`, `Message` |
| `NexusPersistence` | `NexusCore`, `NexusDomain` | actor-owned SQLite chat/message cache and composer drafts |
| `NexusNetworking` | `NexusCore`, `NexusDomain`, `NexusSecurity` | account-scoped REST and realtime transports |
| `NexusDesignSystem` | `NexusCore`, `NexusNetworking` | semantic colors, spacing, motion, image and glass primitives |
| `NexusChatList` | Core/Domain/Networking/Persistence/DesignSystem | list/filter/search/mutation presentation and stores |
| `NexusMessaging` | Core/Domain/Networking/Persistence/DesignSystem | timeline, outbox, draft, actions, media preparation and capture UI |
| `NexusStories` | Networking/DesignSystem | story models/API/store/strip/viewer |
| `NexusCommunities` | Core/Networking/DesignSystem | group/channel search, join and role operations |
| `NexusAppFeature` | all feature targets above | composition, account scope, route and realtime invalidation ownership |

No feature View directly constructs a database or raw URLSession request.
Concrete adapters are assembled in `NexusAppCoordinator`.

## Capability dependencies

| Feature capability | Required upstream state | Backend status | Current client status |
|---|---|---|---|
| Chat list render | authenticated account, stable chat IDs, chat cache, `GET /chats/` | EXISTS_AND_VERIFIED | wired offline-first |
| Chat row open | stable `ChatSummary.chatID`, one route owner | EXISTS_AND_VERIFIED | wired through `SelectedChatRoute` |
| Archive/pin/mute/read | chat role/state + exact mutation endpoint | EXISTS_AND_VERIFIED | wired, optimistic rollback exists |
| Folders/tabs | chat projection | CLIENT_ONLY for current fixed filters; server folder contract UNKNOWN | fixed filter rail only |
| Global search | account scope, query guard, authoritative result revalidation | mixed: users/messages/community verified; aggregate `/search` requires reconciliation | wired but incomplete categories |
| Story rail | stories flag, account ID, story API, media playback | EXISTS_AND_VERIFIED for basic lifecycle | wired; compact/expanded Figma variants missing |
| Open personal chat | stable chat ID and current account | EXISTS_AND_VERIFIED | wired |
| Group/channel conversation | stable chat ID, server role/membership | EXISTS_AND_VERIFIED | generic conversation UI; profile/header states incomplete |
| Secret conversation | E2EE capability, device keys, verified interop, encrypted persistence | transport verified; release EXISTS_BUT_INCOMPLETE | plaintext send fails closed |
| Text timeline | message cache, REST pagination, stable server/client IDs | EXISTS_AND_VERIFIED | wired |
| Optimistic text send | durable local row, `client_temp_id`, rate/length guards, REST acceptance | EXISTS_AND_VERIFIED | wired; server persistent WS replay cursor missing |
| Composer draft | account+chat scoped draft store | CLIENT_ONLY | wired |
| Rich typing presence | main WS typed state and UI reducer | EXISTS_BUT_INCOMPLETE | invalidation-only; no presentation state |
| Ordinary photo/video/voice/file | permission/capture, foreground upload, message send, signed media resolver | EXISTS_AND_VERIFIED | wired foreground path |
| Durable resumable transfer | upload session/checksum/resume contract, persistent task store | MISSING/UNKNOWN | not present |
| Contact/location/poll/checklist send | typed request/response/mutation schema | UNKNOWN | receive-only/fail-closed |
| Call bubble | typed call-message document | EXISTS_BUT_INCOMPLETE | calls separate; renderer absent |

## First vertical slice critical path

```mermaid
flowchart LR
    A[Auth/session restored] --> B[native_app_shell_v1]
    B --> C[native_chat_list_v1]
    C --> D[GET chats + cache]
    D --> E[Tap stable ChatID]
    E --> F[native_text_messaging_v1]
    F --> G[GET message page + cache]
    G --> H[Local per-chat draft]
    H --> I[Optimistic ClientMessageID]
    I --> J[POST message with client_temp_id]
    J --> K[Reconcile server MessageID/sequence]
    K --> L[REST refresh after WS invalidation/reconnect]
```

Required visual references for that path are:

- default compact list screen `6806:19022`;
- chat row set `6027:251` and preview set `6026:2360`;
- personal conversation `6802:19987`;
- incoming/outgoing text bubbles `6771:7157` / `6786:8283`;
- write-bar set `6035:2423`, specifically idle `6036:2594` and typing
  `6036:2606`;
- field set `6793:20439`.

## Ownership and cycle constraints

1. `NexusAppFeature` is the only concrete composition root.
2. `ChatListView` emits a stable `ChatSummary`; it does not instantiate a
   message repository.
3. `NexusConversationView` observes `MessagingStore`; it does not call REST or
   SQLite directly.
4. `MessagingRepository` is the only core-slice owner that reconciles local
   optimistic messages with server receipts.
5. Main WS payloads are invalidation hints; REST/cache remain authoritative.
6. Story view events belong to `NexusStoriesStore`, never to chat-avatar render.
7. Secret/E2EE delivery cannot fall back to plaintext messaging.
8. Upload progress, message delivery and read state remain separate.
9. A future renderer extraction may depend on domain presentation models, but
   must not own players, downloads or network adapters.

## Blocking dependency gaps

- No signed remote rollout/kill-switch contract is published; current bundled
  production manifest is local and cannot be treated as remote release safety.
- No dedicated staging URL is present.
- No server-synced folder model is confirmed.
- No persistent main-WS replay cursor exists; reconciliation must stay REST
  based.
- No resumable upload contract or durable unified transfer store exists.
- Structured contact/location/poll/checklist send schemas remain unknown.
- E2EE production conversation is blocked by the native interop gate.
- Visual parity, snapshot, gesture UI and accessibility UI suites do not yet
  exist for these screens.
