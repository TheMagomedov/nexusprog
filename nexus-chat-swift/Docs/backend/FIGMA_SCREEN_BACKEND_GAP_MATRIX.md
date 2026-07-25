# Figma screen → backend capability matrix

Дата статического аудита: 2026-07-19  
Источник экранов: `docs/figma/FIGMA_SCREEN_MATRIX_2026-07-19.json`  
Машиночитаемый отчёт: `docs/backend/FIGMA_SCREEN_BACKEND_GAP_MATRIX.json`

## Область и правила доказательности

Проверены все 49 production screen frames из нового Figma export, все 147 paths
переданного `openapi.json`, backend handoff и production Swift adapters. Этот
документ не является live smoke test production-сервера.

Статусы относятся к backend capability, а не к visual parity:

- **VERIFIED** — операция есть в переданном контракте и используется production
  Swift adapter;
- **INCOMPLETE** — backend primitive существует, но schema либо native
  integration не покрывает полный Figma flow;
- **UNKNOWN** — есть только generic/косвенные primitives, которых недостаточно
  для утверждения typed contract;
- **MISSING** — соответствующие path/schema/event отсутствуют в полном backend
  snapshot;
- **CLIENT_ONLY** — сервер для функции не требуется.

Production mocks не считаются доказательством. Для UNKNOWN/MISSING действует
fail-closed policy из `docs/backend/BACKEND_MOCK_PLAN.md`.

## Результат

| Итоговый статус экрана | Количество |
|---|---:|
| VERIFIED | 7 |
| INCOMPLETE | 3 |
| UNKNOWN | 3 |
| MISSING | 36 |
| CLIENT_ONLY | 0 |
| **Всего** | **49** |

Большое число `MISSING` не означает, что базовые чаты не работают. Итог экрана
консервативен: если в reference frame видна хотя бы одна server-owned функция
без контракта (например Bots folder, Gift, Apps или Add to Folder), весь frame
не может считаться полностью backend-ready.

## Матрица 49 экранов

Пустая ячейка означает отсутствие capability этого класса в конкретном frame.
Подробное finding и evidence IDs для каждой строки находятся в JSON-отчёте.

| № | Figma node | Экран | Итог | VERIFIED | INCOMPLETE | UNKNOWN | MISSING | CLIENT_ONLY |
|---:|---|---|---|---|---|---|---|---|
| 1 | `6801:13696` | Contacts | **INCOMPLETE** | contacts.list_crud, people.discovery_profile | contacts.device_sync, contacts.presence |  |  | contacts.sort_and_invite |
| 2 | `6801:17401` | Chats - Stories | **MISSING** | chat_list, stories.feed |  |  | bot_folder_identity | story_rail_layout |
| 3 | `6806:19022` | Chats - Stories | **MISSING** | chat_list, stories.feed |  |  | bot_folder_identity | folders.local_projection |
| 4 | `6802:4522` | Settings | **MISSING** | settings.profile_qr_avatar, settings.calls_devices, settings.notifications_privacy | settings.saved_messages, settings.plus_checkout | settings.custom_emoji_status | settings.wallet, settings.chat_folder_crud, settings.stars_gifts | settings.account_switching, settings.appearance_language_power |
| 5 | `6802:6261` | Settings - Expanded | **MISSING** | settings.expanded_profile, settings.profile_photo_history, settings.core_destinations |  | settings.custom_emoji_status | settings.wallet_folders_gifts |  |
| 6 | `6802:6870` | Settings - Scroll | **MISSING** | settings.core_destinations | settings.plus_checkout |  | settings.wallet_folders_stars_gifts | settings.local_preferences |
| 7 | `6802:19987` | Chats - Personal | **UNKNOWN** | messages.text_media_video_note, calls.one_to_one |  | messages.live_location |  | media_playback |
| 8 | `6842:10336` | Chats - Personal | **MISSING** | channel_style_posts_reactions | post_views |  | gift_action | share_sheet |
| 9 | `6865:17384` | Chats - Personal | **MISSING** |  |  | ordinary_message_history | bot_identity_verification, bot_action_bar_wallet |  |
| 10 | `6802:22938` | Chats - Personal - Info | **MISSING** | user_profile_contact_block_report, profile_calls | shared_media_tabs |  | profile_gifts |  |
| 11 | `6842:11109` | Chats - Personal - Info | **MISSING** | user_profile | channel_or_profile_posts |  | profile_gifts |  |
| 12 | `6865:14622` | Chats - Bot | **MISSING** |  |  | bot_ordinary_messages | bot_identity_greeting_start |  |
| 13 | `6865:14645` | Chats - Bot - Info | **MISSING** |  |  | bot_media_tabs | bot_profile_verification, bot_open_app |  |
| 14 | `6965:20347` | Chats - Group | **UNKNOWN** | group_messages_sender_directory, group_role_authorization, voice_playback |  | poll_receive_send |  |  |
| 15 | `6965:20376` | Chats - Group - Info | **INCOMPLETE** | group_profile_members_roles | group_presence_aggregate, group_video_chat, group_shared_media_tabs |  |  |  |
| 16 | `6896:22425` | Chats - Stories and Archived Chats | **MISSING** | chat_list_archive, stories.feed |  |  | bot_folder_identity |  |
| 17 | `6929:28569` | Chats - Edit | **MISSING** | chat_read_archive_delete |  |  | bot_rows_and_open_action | chat_multi_selection |
| 18 | `6916:25064` | Chats - With Tabs | **MISSING** | chat_list |  |  | bot_folder_identity | fixed_folder_filtering |
| 19 | `6929:26749` | Chats - Contextual Menu | **MISSING** | chat_unread_pin_mute_delete |  |  | chat_add_to_custom_folder | context_menu_presentation |
| 20 | `6929:29043` | Chats - Search | **MISSING** | people_community_search | global_search_chats_posts_media |  | apps_search | recent_searches |
| 21 | `6929:29611` | Chats - Archived Chats | **MISSING** | archived_chat_projection |  |  | archived_bot_open_action |  |
| 22 | `6967:17466` | Chats - Secret Chat | **INCOMPLETE** | e2ee_prekeys_envelopes | e2ee_release_readiness |  |  | secret_chat_local_chrome |
| 23 | `6971:29611` | Chats - Media - Video | **VERIFIED** | signed_video_resource, media_message_actions |  |  |  | video_player_controls |
| 24 | `6971:30148` | Chats - Media - Photo | **VERIFIED** | signed_photo_resource, media_message_actions |  |  |  | photo_viewer_zoom_save |
| 25 | `6967:23320` | Chats - Context Menu - Recipter | **VERIFIED** | message_reply_pin_forward_delete_react |  |  |  | message_copy_select_menu |
| 26 | `6967:23898` | Messages - Context Menu - Sender | **VERIFIED** | message_edit_reply_pin_forward_delete_react |  |  |  | message_copy_select_menu |
| 27 | `6967:21884` | Chats - Edit | **UNKNOWN** | message_bulk_delete_forward |  | sticker_message_projection |  | message_multi_selection |
| 28 | `6967:27162` | Bots - Greeting | **MISSING** |  |  |  | bot_greeting_start |  |
| 29 | `6967:27243` | Bots - Actions | **MISSING** |  |  |  | bot_reply_action_buttons |  |
| 30 | `6967:28977` | Bots - Action Bar | **MISSING** |  |  |  | bot_persistent_action_bar |  |
| 31 | `6971:30793` | Bots - Web | **MISSING** |  |  |  | bot_web_app_launch | web_view_host |
| 32 | `6972:31055` | Bots - Mini App | **MISSING** |  |  |  | mini_app_manifest_session |  |
| 33 | `6967:28396` | Bots - Menu | **MISSING** |  |  |  | bot_command_menu |  |
| 34 | `6972:31153` | Channel - Join | **MISSING** | channel_preview_join, channel_posts_reactions |  | channel_comments | channel_gift_action |  |
| 35 | `6972:31561` | Channel - Default | **MISSING** | channel_membership_mute, channel_posts_reactions |  | channel_comments | channel_gift_action |  |
| 36 | `6973:36421` | Write Bar - Idle | **VERIFIED** | text_and_file_send |  |  |  | composer_draft_toggle |
| 37 | `7016:16003` | Write Bar - Attach | **MISSING** | attachment_gallery_camera_file |  | attachment_location_poll_checklist_contact | attachment_gift_wallet | attachment_sheet_selection |
| 38 | `7016:16345` | Write Bar - Attach - Stacked | **MISSING** | attachment_gallery_file |  | attachment_structured_types | attachment_gift_wallet | stacked_sheet_state |
| 39 | `6974:40673` | Write Bar - Emoji | **MISSING** |  | sticker_catalog | sticker_send | gif_catalog_send, custom_animated_emoji | unicode_emoji_picker |
| 40 | `6974:41463` | Write Bar - Emoji - Full | **MISSING** |  | sticker_catalog | sticker_send | gif_catalog_send, custom_animated_emoji | unicode_emoji_picker |
| 41 | `6974:40077` | Write Bar - Video Message | **VERIFIED** | video_note_upload_send |  |  |  | video_note_recording |
| 42 | `6974:37155` | Write Bar - Typing | **VERIFIED** | text_send |  |  |  | composer_text_keyboard |
| 43 | `6974:42603` | Gifts - Strangers - Profile | **MISSING** | other_user_profile |  |  | gift_catalog_other_inventory_send |  |
| 44 | `6975:43555` | Gifts - Strangers - Profile - Default | **MISSING** |  |  |  | gift_details_ownership_provenance | gift_details_sheet |
| 45 | `6975:43813` | Gifts - Strangers - Profile- Other | **MISSING** |  |  |  | gift_alternate_details |  |
| 46 | `6975:44522` | Gifts - Your - Profile | **MISSING** | self_profile |  |  | owned_gift_inventory |  |
| 47 | `6975:45744` | Gifts - Your - Profile - Gift Info | **MISSING** |  |  |  | owned_gift_management |  |
| 48 | `6975:46653` | Gifts - Your - Profile - Gift Info - Craft | **MISSING** |  |  |  | gift_crafting_quote_commit | craft_sheet |
| 49 | `6975:47293` | Gifts - Your - Profile - Gift Info - Craft Select | **MISSING** |  |  |  | craft_candidate_inventory | craft_local_selection |

## Особые проверки

### Bots и Mini Apps

`ChatKind` не содержит bot, OpenAPI не содержит bot path/schema, а WebSocket
catalog не содержит bot events. Поэтому verified badge, Start, action buttons,
command menu и Mini App launch нельзя выводить из username, avatar, URL или
обычного text message. Подробная спецификация gap уже находится в
`docs/backend/gaps/bot_conversations.md`.

### Gifts, Wallet и Stars

Во всём OpenAPI отсутствуют gift/wallet/stars schema и routes. Существующие
`/billing/*` отвечают за products/checkout/verification и не доказывают наличие
balance, ledger, owned gifts, supply, price, recipient inventory или atomic
crafting. Production UI не должен возвращать fake success.

### Emoji, stickers и GIF

- Unicode emoji — CLIENT_ONLY;
- `GET /stickers/packs` и `GET /stickers/pack/{pack_id}` — backend существуют,
  но production Swift sticker service отсутствует: INCOMPLETE;
- typed sticker attachment/send receipt — UNKNOWN;
- GIF discovery/send и custom/animated emoji catalog — MISSING.

### Media viewers

Обычные photo/video viewer screens backend-ready: signed media refresh/download
подтверждены, а zoom/playback/chrome являются CLIENT_ONLY. Durable background
resume остаётся отдельным transfer gap и не отменяет обычный foreground viewer.

### Settings

Профиль, QR, avatar history, devices, privacy, notifications, entitlements и
call history подтверждены. `GET /chats/saved` также существует, но Settings row
не подключён. Wallet, Stars/Gifts и configurable chat folder sync отсутствуют.
Appearance/language/power policy не требуют server contract.

### Calls

1:1 audio/video, CallKit, answer SDP, ICE, terminal recovery и call history
имеют production adapters. `/calls/group-room-token` существует, но native group
room flow отсутствует — это client integration gap, а не новый backend endpoint.

## Каталог доказательств

| Evidence ID | Файл | Что подтверждает |
|---|---|---|
| `openapi` | `../backend-contract-20260715/normalized/openapi.json` | Полный supplied REST path/schema snapshot; проверено 147 paths |
| `backendReadme` | `../backend-contract-20260715/normalized/README_RU.md` | Backend handoff, включая stickers/media/calls/E2EE |
| `endpointMatrix` | `docs/backend/API_ENDPOINT_MATRIX.md` | Предыдущая статическая верификация routes |
| `websocketCatalog` | `docs/backend/WEBSOCKET_EVENT_CATALOG.md` | Main/call WebSocket events |
| `contactsAdapter` | `Sources/NexusCommunities/CommunitiesRemoteAPI.swift` | Contacts/users/groups/channels/members/invites/join |
| `chatListAdapter` | `Sources/NexusChatList/ChatListRepository.swift` | Chat list/archive/pin/mute/read |
| `chatManagementAdapter` | `Sources/NexusChatList/ChatManagement.swift` | Chat/history delete operations |
| `globalSearchAdapter` | `Sources/NexusChatList/GlobalSearch.swift` | `/search`, `/users/search` и empty response-schema limitation |
| `storiesAdapter` | `Sources/NexusStories/StoriesRemoteAPI.swift` | Stories lifecycle subset |
| `messagesAdapter` | `Sources/NexusMessaging/LiveMessagingRemoteAPI.swift` | Messages/media/reactions/search/pin/forward and fail-closed decoding |
| `attachmentPolicy` | `Sources/NexusMessaging/MessagingAttachments.swift` | Supported files/voice/video note; unconfirmed location rejection |
| `mediaService` | `Sources/NexusMessaging/OrdinaryMediaResourceService.swift` | Signed media refresh/download/share safety |
| `messagingUI` | `Sources/NexusMessaging/NexusConversationView.swift` | Viewer/composer/context menus; unavailable GIF/Sticker tabs |
| `e2eeAdapter` | `Sources/NexusE2EE/E2EEBackendAPI.swift` | Typed prekey/device/envelope transport |
| `e2eeGate` | `Sources/NexusE2EE/E2EEGates.swift` | Production E2EE readiness gate |
| `profileAdapter` | `Sources/NexusProfile/ProfileRemoteAPI.swift` | Profile/QR/entitlements/billing/avatar/sessions/privacy |
| `settingsUI` | `Sources/NexusProfile/NexusFigmaSettingsHome.swift` | Honest unavailable settings actions |
| `localProfileServices` | `Sources/NexusProfile/ProfileLocalServices.swift` | Device-local appearance/language |
| `notificationAdapter` | `Sources/NexusSettings/NotificationSettingsAPI.swift` | Notification settings |
| `callREST` | `Sources/NexusCalls/LiveCallRESTService.swift` | Production call REST transport |
| `callWire` | `Sources/NexusCalls/CallWireContracts.swift` | Typed call wire routes |
| `callHistory` | `Sources/NexusCalls/CallHistory.swift` | Call history |
| `callRuntime` | `Sources/NexusCalls/NexusCallRuntime.swift` | CallKit/WebRTC/VoIP runtime |
| `chatKinds` | `Sources/NexusDomain/ChatModels.swift` | No authoritative bot kind |
| `featureFlags` | `Sources/NexusCore/FeatureFlags.swift` | No bot/gift/wallet/custom-emoji production route |
| `botGap` | `docs/backend/gaps/bot_conversations.md` | Full bot/Mini App absence proof and required future semantics |
| `backendGaps` | `docs/backend/BACKEND_GAPS.md` | Consolidated MISSING/UNKNOWN server work |
| `mockPolicy` | `docs/backend/BACKEND_MOCK_PLAN.md` | No production fake success policy |

## Что запросить у backend-команды

Для снятия всех server blockers нужен новый versioned OpenAPI/handoff, а не
список придуманных URL. В порядке влияния на 49 screens:

1. Bot/Mini App: authoritative discriminator/verification, activation state,
   idempotent Start, command/action schemas, origin-bound short-lived launch
   session и security/error/reconciliation rules.
2. Gifts/Wallet/Stars: catalog, balance/ledger, recipient/current-user
   inventories, ownership/provenance, price/supply, send, management и atomic
   craft quote/commit with idempotency.
3. Custom folders: CRUD, ordering, include/exclude/membership semantics,
   pagination/version, multi-device sync event/reconciliation.
4. Messaging structured types: exact send/receive schemas for location/live
   location, poll, checklist, contact, sticker and channel comments/threads.
5. GIF/custom emoji: catalog/search pagination, licensed asset references,
   entitlement rules, typed send references, custom emoji status/expiry.
6. Typed response schemas for `/search`, `/messages/{chat_id}`, `/chats/` and
   `/users/{user_id}/status`, plus stable pagination/version/error semantics.
7. Staging URL and non-secret test fixtures/accounts for contract integration
   tests. Tokens, private keys and production credentials в чат/репозиторий
   передавать нельзя.

Нужно передать обновлённые OpenAPI/WS documents и staging test matrix. Нельзя
просить только примеры JSON: пример не определяет nullable rules, enum values,
authorization, error codes, rate limits, idempotency и event ordering.
