# Backend gaps

> Snapshot note (2026-08-15): this inventory predates handoff 0061. Use
> [HANDOFF_0061_INTEGRATION.md](HANDOFF_0061_INTEGRATION.md) for current
> source-contract compatibility and remaining deployment blockers. A route
> present in 0061 is not considered deployed without environment evidence.

Этот файл перечисляет только отсутствующие или неподтверждённые server capabilities; отсутствие Swift-экрана при существующем endpoint сюда не относится.

| Gap | Evidence | Статус | Client policy |
|---|---|---|---|
| Универсальная идемпотентность upload | handoff явно говорит, что `/files/upload` не читает универсальный ключ | MISSING | не считать uncertain retry безопасным |
| Resumable upload contract | нет chunk/init/commit/abort schema | MISSING | только foreground upload |
| Полные Range resume semantics | нет подтверждённых ETag/version/partial-file renewal правил | UNKNOWN | не сохранять partial resume как production guarantee |
| Persistent WS replay cursor | `client_ack` не persistent; reconnect требует REST sync | MISSING | durable local outbox + REST reconciliation |
| Общий scheduler будущих/recurring личных сообщений | найдены только channel scheduled-post routes | MISSING | production action должен быть unavailable |
| Типизированные contracts для contact/location/poll/checklist send | client отмечает receive-only, отдельный подтверждённый send schema не найден | UNKNOWN | fail closed, не кодировать произвольный JSON |
| Bot conversation lifecycle: identity/verification, Start, action buttons, command menu и Mini App launch | Figma `6865:14622`, `6865:14645`, `6967:27162`, `6967:27243`, `6967:28977`, `6971:30793`, `6972:31055`, `6967:28396` требуют bot states; OpenAPI не содержит bot path/schema, а Swift неизвестный kind переводит в `.unknown`; подробности: `gaps/bot_conversations.md` | MISSING | не показывать Start/Open App/verified/actions по эвристике, не отправлять `/start` как text, Release mock запрещён |
| Gift catalog, inventories, send, ownership management и crafting | Figma `6974:42603`, `6975:43555`, `6975:43813`, `6975:44522`, `6975:45744`, `6975:46653`, `6975:47293`; полный аудит 147 OpenAPI paths и schema names не нашёл gift-моделей или операций | MISSING | gift UI может быть только Debug fixture; в production не показывать цену, ownership, Send/Craft success или изменённый inventory |
| Wallet/Stars ledger и операции | Settings/attachment/bot Figma states требуют balance/ledger/action authority; billing catalog/checkout routes не являются кошельком, а wallet/stars path/schema отсутствуют | MISSING | не переиспользовать billing entitlement как balance и не открывать произвольный bot URL вместо server-owned wallet contract |
| Configurable chat folders: CRUD, ordering, membership и multi-device sync | Figma `6802:6870`, `6929:26749` требует Settings destination и Add to Folder; OpenAPI не содержит folder path/schema | MISSING | фиксированные локальные фильтры допустимы как CLIENT_ONLY, но не показывать сохранение/синхронизацию пользовательской папки |
| GIF discovery/send и custom/animated emoji catalog | Figma `6974:40673`/`6974:41463`; OpenAPI содержит только `/stickers/packs` и `/stickers/pack/{pack_id}`, но не GIF/custom-emoji path/schema | MISSING | стандартные Unicode emoji остаются CLIENT_ONLY; GIF/custom emoji tabs в production disabled до versioned contract |
| Typed sticker message send/receive | backend подтверждает каталог `/stickers/*`, но `MessageSend.attachments` является untyped object и Swift decoder не подтверждает sticker attachment fields | UNKNOWN | каталог не считать доказательством отправки; не кодировать догаданные `sticker_id`/`pack_id` поля |
| Dedicated staging environment URL | handoff требует сообщить отдельно, в repo отсутствует | UNKNOWN | не подменять production сырым IP |

E2EE, stories archive/viewers, group-call token, QR login, 2FA, billing verification,
saved chat (`GET /chats/saved`) и sticker catalog (`GET /stickers/packs`,
`GET /stickers/pack/{pack_id}`) не являются backend gaps: соответствующие routes
существуют; это клиентские integration gaps. Полная привязка 49 Figma-экранов:
`FIGMA_SCREEN_BACKEND_GAP_MATRIX.md` и
`FIGMA_SCREEN_BACKEND_GAP_MATRIX.json`.
