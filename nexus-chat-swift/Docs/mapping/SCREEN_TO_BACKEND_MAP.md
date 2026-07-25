# Screen → backend map: chat and messaging

Дата среза: 2026-07-18  
Все REST paths относительны к подтверждённому base `/api`.

## Статусы

Статусы используются только в значениях, определённых backend-аудитом:

- `EXISTS_AND_VERIFIED` — route/event и production adapter подтверждены
  статическим контрактом.
- `EXISTS_BUT_INCOMPLETE` — server route существует, но Swift integration или
  полный lifecycle не завершён.
- `UNKNOWN` — точный typed contract в backend-аудите не подтверждён.
- `MISSING` — server capability отсутствует.
- `CLIENT_ONLY` — server не нужен.
- `NOT_REQUIRED` — операция намеренно не должна обращаться к server.

Источник статусов: `docs/backend/API_INVENTORY.md`,
`API_ENDPOINT_MATRIX.md`, `BACKEND_CAPABILITY_MATRIX.md`,
`WEBSOCKET_EVENT_CATALOG.md`, `MEDIA_UPLOAD_PROTOCOL.md`,
`MEDIA_DOWNLOAD_PROTOCOL.md` и `BACKEND_GAPS.md`.

`EXISTS_AND_VERIFIED` здесь означает статическое совпадение с OpenAPI/handoff,
а не выполненный live production smoke test. Отдельный staging URL остаётся
`UNKNOWN`.

## Screen matrix

| Figma node / screen | Backend capability | Production Swift adapter | Статус и ограничение |
|---|---|---|---|
| `6801:17401` `Chats - Stories` | `GET /chats/`; `GET /stories/`; story view/reaction/reply | `HTTPChatListRemoteSource`; `LiveNexusStoriesAPI`; main WS invalidation | Chat list and basic stories `EXISTS_AND_VERIFIED`; compact/expanded presentation is `CLIENT_ONLY` |
| `6806:19022` `Chats - Stories` | same chat/story sources | same adapters plus `NexusTopChromeSlotPresentation.compact` | Data `EXISTS_AND_VERIFIED`; compact/expanded rail mode is implemented `CLIENT_ONLY` presentation |
| `6896:22425` `Chats - Stories and Archived Chats` | `GET /chats/`, `PATCH /chats/{id}` archive state, `GET /stories/` | chat list repository + stories API | Chat/archive/stories `EXISTS_AND_VERIFIED`; a persisted/server-synced folder model is `UNKNOWN` |
| `6929:28569` `Chats - Edit` | archive/pin/mute/read operations | `HTTPChatListRemoteSource.apply`, `ChatListStore` | `EXISTS_AND_VERIFIED`; multi-select aggregation itself is `CLIENT_ONLY` |
| `6916:25064` `Chats - With Tabs` | current all/unread/personal/community filtering uses loaded `GET /chats/` snapshot | `ChatListFilter`, `ChatListOrdering` | Filter UI `CLIENT_ONLY`; independent server folder CRUD/sync contract is `UNKNOWN` |
| `6929:26749` `Chats - Contextual Menu` | archive `PATCH /chats/{id}`; mute `PATCH /chats/{id}/notifications`; read/unread routes; delete/history routes | `HTTPChatListRemoteSource`, `LiveChatManagementRemoteSource` | Listed mutations `EXISTS_AND_VERIFIED`; menu presentation `CLIENT_ONLY` |
| `6929:29043` `Chats - Search` | current adapter calls `GET /search` plus `GET /users/search`; audited endpoints also confirm `GET /messages/search` and `GET /chats/search/groups|channels` | `LiveGlobalSearchRemoteSource`, `LiveGlobalUserSearchRemoteSource`, `GlobalSearchWireDecoder` | users/messages/community search capabilities are `EXISTS_AND_VERIFIED`; exact current aggregate `GET /search` route is not listed in `API_ENDPOINT_MATRIX.md`, so that aggregate route remains `UNKNOWN` pending fixture reconciliation |
| `6929:29611` `Chats - Archived Chats` | `GET /chats/` authoritative snapshot and archive mutation | `OfflineFirstChatListRepository`, `HTTPChatListRemoteSource` | `EXISTS_AND_VERIFIED` |
| `6802:19987` `Chats - Personal` | `GET /messages/{chat_id}`, `POST /messages/`, `POST /chats/{id}/read`, `GET /chats/by-user/{peer}` | `LiveMessagingRemoteAPI`, `MessagingRepository`, `LivePersonalChatService` | `EXISTS_AND_VERIFIED` |
| `6842:10336` `Chats - Personal` | same message routes; channel-shaped composer in Figma has no separate screen contract | same messaging adapters | Messaging `EXISTS_AND_VERIFIED`; interpretation as a separate product state is `CLIENT_ONLY`/unresolved in UI |
| `6865:17384` `Chats - Personal` | history, send, read, edit/delete/reaction/pin/forward/search | `LiveMessagingRemoteAPI`, `MessagingRepository` | Core messaging `EXISTS_AND_VERIFIED`; main WS rich typing handling is `EXISTS_BUT_INCOMPLETE` |
| `6865:14622` `Chats - Bot` | bot discriminator, verified identity, greeting, Start activation and optional Mini App launch | no production adapter | `MISSING`; see `docs/backend/gaps/bot_conversations.md`. Generic messaging routes do not prove bot activation semantics |
| `6865:14645` `Chats - Bot - Info` | bot profile/verification/capability projection | no production adapter | `MISSING`; generic user/profile fields are insufficient and heuristic verified/Open App behavior is forbidden |
| `6965:20347` `Chats - Group` | `GET /messages/{chat_id}` plus one chat-scoped `GET /chats/{id}/members`; optional bounded sender aliases embedded in legacy message payload | `LiveMessagingRemoteAPI`, `CommunityMessageSenderDirectoryAdapter`, `MessagingStore`; current directory data wins over immutable snapshot | Core group/message author identity is `EXISTS_AND_VERIFIED` without per-message user requests; aggregate online/typing remains `EXISTS_BUT_INCOMPLETE`/`UNKNOWN` |
| `6965:20376` `Chats - Group - Info` | `GET /chats/{id}`, `GET /chats/{id}/members`, verified membership/permission mutations | `LiveNexusCommunitiesAPI`, `NexusCommunitiesStore`, `NexusCommunityProfileView` | profile/member data and existing mutations `EXISTS_AND_VERIFIED`; aggregate online count, group video chat, group mute and Media/Files/Music/Voice profile feeds are `MISSING`/`UNKNOWN` and are not faked |
| `6967:17466` `Chats - Secret Chat` | E2EE capabilities/prekeys/envelopes exist; ordinary plaintext is forbidden | `LiveE2EEBackendAPI` exists separately; `NexusConversationView` fails closed via `secretRequiresE2EE` | E2EE transport `EXISTS_AND_VERIFIED`; production conversation release `EXISTS_BUT_INCOMPLETE` because device interop gate is false and `NexusMessaging` has no E2EE send path |
| `6972:31153` `Channel - Join` | `POST /chats/{id}/join`, `POST /chats/join-by-code`, join requests | `LiveNexusCommunitiesAPI`, `NexusCommunitiesStore` | Server capability `EXISTS_AND_VERIFIED`; dedicated Figma conversation state is client-missing |
| `6972:31561` `Channel - Default` | channel/member roles plus message history/send; non-admin send denied | communities + messaging adapters; `MessagingSendPolicy.channelRoleRequired` | `EXISTS_AND_VERIFIED`; business/scheduled channel tools are `EXISTS_BUT_INCOMPLETE` |
| `6973:36421` `Write Bar - Idle` | no server request until send; draft persisted locally | `NexusDatabase` as `ComposerDraftStore` | idle/draft `CLIENT_ONLY`; send route separately `EXISTS_AND_VERIFIED` |
| `7016:16003` `Write Bar - Attach ` | `POST /files/upload`, then `POST /messages/` with `attachments` and stable `client_temp_id` | `LiveMessagingRemoteAPI.sendAttachment` | foreground upload/send `EXISTS_AND_VERIFIED`; background upload `EXISTS_BUT_INCOMPLETE`; resumable chunk contract `MISSING` |
| `7016:16345` `Write Bar - Attach - Stacked` | same upload/send endpoints, but album/stack atomic schema is not confirmed in backend audit | no multi-item stack production model | individual media upload `EXISTS_AND_VERIFIED`; atomic stacked/album contract `UNKNOWN` |
| `6974:40673` `Write Bar - Emoji` | ordinary text send after Unicode input | `MessageTextGuard`, `LiveMessagingRemoteAPI.sendText` | input panel `CLIENT_ONLY`; text send `EXISTS_AND_VERIFIED` |
| `6974:41463` `Write Bar - Emoji - Full` | text send; sticker/GIF typed send contract not confirmed | no full picker/typed sticker sender | text `EXISTS_AND_VERIFIED`; sticker/GIF send `UNKNOWN` |
| `6974:40077` `Write Bar - Video Message` | `POST /files/upload` + `POST /messages/` media attachment | recorder + `LiveMessagingRemoteAPI.sendAttachment` | foreground video-note send `EXISTS_AND_VERIFIED`; durable resumable transfer `MISSING`; capture UI is client-owned |
| `6974:37155` `Write Bar - Typing` | `POST /messages/`; optional C→S WS typing event exists in server contract | REST send implemented; rich typing WS state is not end-to-end | text send `EXISTS_AND_VERIFIED`; typing WS/UI `EXISTS_BUT_INCOMPLETE` |

## Message component capabilities

| Figma type in `6771:7156` | Backend operation/model | Статус | Production client policy |
|---|---|---|---|
| Text | history + `POST /messages/` | EXISTS_AND_VERIFIED | send/render enabled within 16,384 scalar and 120/min guards |
| Voice | generic file upload + message attachment | EXISTS_AND_VERIFIED | foreground send/render enabled |
| File | generic file upload + message attachment; signed download/refresh | EXISTS_AND_VERIFIED | foreground send/open enabled with size/host checks |
| Contact | structured typed send schema not confirmed | UNKNOWN | strict receive-only projection; production send fails closed |
| Media | upload + message attachment | EXISTS_AND_VERIFIED | photo/video foreground path enabled |
| Caption Above/Bottom | outgoing attachment contains a caption-placement field, but backend audit does not establish complete round-trip/album semantics | EXISTS_BUT_INCOMPLETE | do not claim placement parity until response fixture preserves it |
| Map | structured location/live-location send schema not confirmed | UNKNOWN | receive-only map link; production send fails closed |
| Video | upload + message attachment | EXISTS_AND_VERIFIED | ordinary video/video-note path enabled |
| Sticker - Emoji | dedicated typed sticker/GIF send schema not catalogued | UNKNOWN | no fabricated send payload |
| Poll | typed poll/checklist send and vote schema not confirmed | UNKNOWN | strict read-only projection |
| Call | 1:1 call infrastructure exists, but a call-history message document schema is not mapped to Messaging | EXISTS_BUT_INCOMPLETE | calls work through `NexusCalls`; no fabricated call bubble |

## Realtime boundary

- Main WS events `message`, `message_sent`, delivered/edit/delete/reaction/read,
  chat mutations and story mutations are `EXISTS_AND_VERIFIED`.
- Current `NexusAppCoordinator` treats them as bounded invalidation hints and
  reloads authoritative REST state; the event payload is not applied directly
  to the domain timeline.
- C→S typing and rich S→C typing/error/E2EE handling are
  `EXISTS_BUT_INCOMPLETE`.
- A persistent server replay cursor is `MISSING`; reconnect correctness depends
  on local durable state plus REST reconciliation.

## Local state boundary

`NexusDatabase` owns account-scoped chat cache, message cache and composer
drafts. Optimistic rows/outbox/drafts are `CLIENT_ONLY`. The server remains
authoritative for chat membership, roles, message acceptance, read state and
story lifecycle.
