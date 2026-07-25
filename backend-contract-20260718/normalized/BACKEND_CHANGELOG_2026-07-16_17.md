# NexusChat backend changelog: 16–17 июля 2026

Документ предназначен для разработчика нативного iOS-клиента. Он описывает
изменения публичного REST/WebSocket-контракта и обязательные действия клиента.
Точные JSON-схемы находятся в приложенном `openapi.json`; Swift-примеров,
тестовых аккаунтов и секретов здесь нет.

Снимок после финального развёртывания 17 июля:

- Alembic head: `0050_media_documents`;
- OpenAPI: `231` path, `147` schemas;
- backend regression: `579 passed`, `12 skipped`;
- API health: PostgreSQL, Redis и antivirus — `ok`;
- migration `0050` применена в production после проверенного PostgreSQL backup;
- новые API-логи после перезапуска не содержат `ERROR`, `CRITICAL` или
  `Traceback`.

Дополнение 18 июля: KLIPY разрешён только для direct search/trending/send.
KLIPY Content нельзя включать в server/client recent/favorites/sync/reselect;
full media нельзя хранить в persistent cache, а UI обязан показывать
`Powered by KLIPY` вместе с утверждённым logo. Backend enforcement уже
развёрнут: send пропускает KLIPY library upsert, library/sync фильтруют KLIPY,
favorite возвращает exact `409 klipy_gif_library_not_available`, live KLIPY
library rows равны `0`, targeted suite — `66 passed`. Client compliance gate
перед ZIP 0035 завершён: Flutter source frozen, targeted tests — `35/35`,
`flutter analyze` clean. На deployed production web build с SHA-256 prefix
`50fe006f` проверены light/dark logo, Search/Powered markers и memory-only
KLIPY source policy; client API/HMAC secret отсутствует.

## 16 июля 2026

### 1. Надёжные операции, ACK и replay

WebSocket protocol v2 получил единый durable operation ledger для:

- `message`;
- `message_edit`;
- `message_delete`;
- `read`;
- `reaction`;
- `forward`;
- `message_pin` / `message_unpin`.

Новый iOS-клиент обязан передавать стабильный `operation_id` длиной 1–128
символов. `idempotency_key` является alias; если переданы оба поля, значения
должны совпадать. Операция удаляется из локального outbox только после
`operation_ack.status=accepted|duplicate` либо terminal
`rejected` с `retryable=false`.

Добавлены:

- `operation_ack` со статусом, `retryable`, `trace_id`, `result` и optional
  `server_event_cursor`;
- `GET /ws/operation-status?operation_id=...` для HTTP-восстановления после
  потерянного ACK;
- user-scoped `cursor == sequence`, `event_id` и `event_ack`;
- paged `resume` / `replay_complete`;
- `replay_reset_required`, если cursor старше retention или находится впереди
  сервера;
- PostgreSQL journal + transactional outbox: domain mutation и replayable
  events коммитятся одной транзакцией;
- bounded cleanup, связь operation ledger с outbox и fencing token для защиты
  от двух одновременно исполняющих worker-ов;
- бесконечный reconnect остаётся обязанностью клиента; typing/presence не
  должны попадать в durable outbox.

`connected.cursor` и `operation_ack.server_event_cursor` нельзя считать
локально применённым cursor. Durable event подтверждается только после
атомарного применения в локальной БД.

Полный wire contract: `WEBSOCKET_PROTOCOL.md`.

### 2. Серверный статус звонка и восстановление

Migration `0039_direct_call_sessions` перенесла состояние прямого звонка в
PostgreSQL. Для одного `call_id` действует монотонный `revision`; terminal
состояние нельзя воскресить поздним accept, retry или старым таймером.

Добавлены/усилены:

- `POST /calls/start` с idempotency;
- `GET /calls/ringing` и `GET /calls/{call_id}/setup` как authoritative HTTP
  recovery;
- delivered/native-delivered/native-reject/answer/reject/hangup transitions;
- durable события жизненного цикла для обоих участников;
- PostgreSQL recovery ringing work и безопасные повторные push;
- APNs VoIP delivery для iOS;
- история звонков и её удаление;
- privacy-safe trace ID без SDP, ICE, push-token и call capability в journal.

Migration `0035_call_collaboration` и `/calls/collaboration/*` добавили ссылки
на звонок, waiting room, решение по ожидающему участнику и перенос активного
звонка между устройствами.

WebSocket, PushKit/CallKit и Android notification — только transports. После
reconnect/resume iOS всегда сверяет UI с `/calls/ringing` и
`/calls/{call_id}/setup`.

### 3. E2EE, устройства, сессии и модерация

Усилены device-scoped E2EE directory и prekey lifecycle:

- публикация/получение bundle и signed-prekey rotation;
- immutable device revocation;
- durable `e2ee_device_directory_changed` и
  `e2ee_envelope_available` без ключевого материала в event payload;
- Android ↔ iOS interop vectors включены в `e2ee-ios/`.

Добавлены durable directory events для session revoke/logout, passkey/TOTP и
изменений публичного профиля. Секреты, credential handles, prekeys и raw tokens
в journal/outbox не записываются.

Жалоба на сообщение доступна через
`POST /{chat_id}/messages/{message_id}/report`; для закрытого чата сервер
принимает только явно раскрываемые пользователем evidence. Пользователь может
получить собственные receipts через `GET /users/me/moderation-reports` и
обжаловать завершённое решение. Durable moderation events не раскрывают текст
жалобы, evidence или личности модератора другим устройствам.

### 4. История, поиск и серверная синхронизация

Добавлены или усилены:

- `GET /messages/window/{message_id}` для загрузки окна вокруг старого
  найденного сообщения;
- PostgreSQL multilingual FTS по тексту и attachment labels
  (`0044_message_full_text_search`);
- `GET /messages/{message_id}/edit-history`;
- durable folders/order/selection в `/chat-folders`;
- cursor-safe message idempotency fingerprints;
- moderated join requests (`0045_chat_join_requests`);
- scheduled messages/posts с stable idempotency и retry lease;
- authoritative chat archive/pin/hide/lock/mute/unread state в PostgreSQL;
- server-side trace ID для диагностики доставки без содержимого сообщения.

### 5. Сообщества и business-функции

Migration `0037_community_features` и `/community/*` добавили topics, polls,
events/RSVP/reminders, slow mode и очередь публикаций.

Migration `0038_business_productivity` и `/business/*` добавили greeting,
away-message, расписание, quick replies, customer labels и их привязку к
чатам. Channel business state, paid access, hashed autopost credentials и
scheduled channel posts перенесены из Redis в PostgreSQL migration `0036`.

### 6. Upload/media security и Web-auth

Migration `0043_media_upload_registry` добавила authoritative lifecycle
загруженного media: владелец, статус, TTL, attachment/reference state и
безопасную orphan-cleanup. Усилены MIME/metadata/animation limits, thumbnails,
antivirus, quota locking и signed media URL.

Web refresh-session переведена на HttpOnly/Secure/SameSite cookie с CSRF
endpoint и logout contract. Native iOS этот cookie-flow не использует: для
iOS остаётся JSON `POST /refresh-token` и Keychain.

### 7. Первая версия библиотек стикеров и GIF

Migration `0046_sticker_gif_library` добавила:

- наборы стикеров, install/order, recent и favorites;
- user-created unlisted packs;
- приватную GIF library recent/favorites;
- лимиты и индексы для повторяемых операций.

Migrations `0047` и `0048` добавили официальный Nexus Essentials pack и
встроенный Nexus GIF catalog. Отправка выполняется через `POST /messages/` с
`sticker_id` или server-sealed `gif_token` и стабильным `client_temp_id`.

## 17 июля 2026

### 1. Telegram-подобная media-document модель

Migration `0050_media_documents` добавила стабильную server-owned сущность
media document:

- `document_id` и монотонный `revision` вместо постоянного хранения signed
  URL;
- content-addressed blobs с SHA-256/size/sidecar validation и dedup;
- `primary` и variants (`source`, `poster`, thumbnail/playback);
- `GET /media/documents/{document_id}` для авторизованного обновления истёкших
  capabilities;
- user library revisions;
- normalized `message_media` и dual-write вместе с legacy attachment JSON;
- одинаковый `404` для неизвестного и недоступного document ID.

Новый iOS использует `document_id` как ключ кэша. Signed URL является
временной capability и не хранится как идентичность media.

### 2. GIF search, локализация выбранного media и playback

Backend получил server-owned provider abstraction:

1. KLIPY — предпочтительный новый online provider;
2. Nexus — встроенный fallback;
3. Tenor — только legacy-поля совместимости: API отключён 30.06.2026.

iOS не обращается к provider API, не содержит provider key и не отправляет
произвольный provider URL. Search/trending возвращают opaque
`selection_token`, привязанный к user + chat + expiry. Для KLIPY backend
проверяет точный host `static.klipy.com` и возвращает прямые media URL:
Nexus не кэширует, не проксирует, не скачивает и не хранит KLIPY Content.
KLIPY selection разрешён для send, но не для favorite/recent/library; URL и
metadata не должны сохраняться как интеграционная коллекция.

Для Nexus/legacy GIF document:

- primary — H.264 `video/mp4`, `has_audio=false`;
- poster — `image/jpeg`;
- source — локальный `image/gif` для старых клиентов;
- iOS показывает poster, затем воспроизводит MP4 muted + loop;
- повторная отправка favorite не зависит от доступности provider.

KLIPY GIF воспроизводится как `image/gif` напрямую с `static.klipy.com`; его
история зависит от доступности provider CDN, потому что хранить локальную копию
нельзя по условиям API.

Для Nexus/legacy добавлены advisory lock и повторная проверка document, чтобы
два concurrent favorite/send не запускали двойной transcode. Их capability
token также содержит `document_id` и остаётся user/chat-bound. KLIPY selection
остаётся user/chat-bound, но `document_id` не создаёт.

Все ответы `/gifs/status`, `/gifs/search`, `/gifs/trending` и `/gifs/library`
теперь одинаково выставляют `video_playback_configured` из реального наличия
FFmpeg/FFprobe.

### 3. Atomic Nexus/legacy GIF и sticker sync между устройствами

Добавлены:

- `GET /gifs/sync?chat_id=...`;
- `GET /stickers/sync` и alias `/stickers/state`;
- ETag/hash/`304` без зависимости hash от истекающих signed URLs;
- user/pack `revision` и sticker pack `content_hash`;
- cursor search с серверной подписью;
- install/uninstall/reorder, Nexus/legacy recent/favorites;
- durable `gif_library_changed` и `sticker_library_changed` после commit.

Initial `sync_required.scope` и `replay_reset_required.scope` additive
расширены значениями `stickers` и `gifs`. Клиент больше не должен угадывать,
нужно ли восстанавливать библиотеки после первого входа или полного replay
reset.

### 4. Новый официальный pack

Migration `0049_expand_nexus_essentials` расширила официальный набор до 12
полноценных прозрачных стикеров. Старые UUID/порядок сохраняются; изменение
additive.

## Что обязательно реализовать на iOS

1. Использовать приложенный `openapi.json`, а не production `/openapi.json` —
   endpoint документации отключён.
2. Хранить access/refresh token в Keychain; выполнять single-flight refresh и
   не удалять сессию при offline/timeout/`5xx`.
3. Хранить WebSocket outbox в локальной транзакционной БД. Повторять тот же
   `operation_id`, пока не получен окончательный ACK.
4. Сохранять cursor только после local commit; на reconnect передавать его и
   дочитывать replay до `has_more=false`.
5. На `sync_required`/reset загружать chat/message state, stickers и
   Nexus/legacy GIF library snapshots; KLIPY items не сохранять.
6. Для GIF/стикеров использовать `GIF_STICKER_API.md`; provider key не является
   частью iOS-контракта, а единственное внешнее media-исключение — проверенный
   backend URL точного host `static.klipy.com`.
7. Для Nexus/legacy media использовать `MEDIA_DOCUMENTS.md`: MP4 muted/loop,
   poster, `document_id`, refresh после истёкшего URL и legacy fallback. KLIPY
   воспроизводить напрямую как циклический `image/gif`, без persistent full
   media cache; показывать `Powered by KLIPY` и утверждённый logo.
8. Plain GIF/sticker нельзя отправлять обычным `/messages/` в
   `closed`/`secret` chat. Не передавать plaintext серверу; до отдельного E2EE
   media contract GIF picker в закрытом чате скрывается.
9. Прогнать `ACCEPTANCE_MATRIX.md`, включая Android ↔ iPhone ↔ Web звонки на
   реальных устройствах.

## Совместимость и известные ограничения

- REST/WS изменения additive; старые sticker/GIF URL/MIME остаются в message
  attachment вместе с новыми document fields.
- Клиент обязан игнорировать неизвестные additive JSON fields и WS events.
- `/gifs/sync` требует доступный non-E2EE `chat_id`, потому что выдаёт свежие
  chat-bound selection tokens для Nexus/legacy items. KLIPY в sync не входит.
- TGS/WebM и animated sticker import пока не объявлены production-ready;
  поддерживаются static PNG/WEBP/однокадровый GIF.
- Passkey routes сейчас Web-only; native iOS использует email-code flow.
- Production KLIPY integration настроена server-side; iOS не получает и не
  хранит provider key. Встроенные Nexus GIF остаются fallback.
- Серверная часть звонков recoverable, но готовность звонков нельзя объявлять
  без физической device-матрицы из `ACCEPTANCE_MATRIX.md`.

## Где читать детали

- `README_RU.md` — общий порядок интеграции;
- `WEBSOCKET_PROTOCOL.md` — ACK, cursor, replay и close/error contract;
- `GIF_STICKER_API.md` — picker, sync, selection token и отправка;
- `MEDIA_DOCUMENTS.md` — playback, signed URLs и cache rules;
- `ERROR_CATALOG.md` — machine-readable recovery policy;
- `ACCEPTANCE_MATRIX.md` — release gate;
- `SOURCES.md` — соответствие документов backend-коду;
- `backend-migrations/` — точные migrations `0046...0050`.
