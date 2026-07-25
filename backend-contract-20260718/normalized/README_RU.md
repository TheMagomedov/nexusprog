# NexusChat: backend handoff для нативного iOS-клиента

Снимок контракта: `2026-07-18`, backend Alembic head
`0050_media_documents`.

Пакет предназначен для реализации нативного iOS-клиента. В нём нет Swift-кода,
тестового аккаунта, паролей, access/refresh tokens, APNs/Firebase ключей,
backend `.env` или иных production-секретов.

## Состав пакета

- `openapi.json` — экспорт текущего FastAPI-приложения: `231` paths и `147`
  schemas;
- `BACKEND_CHANGELOG_2026-07-16_17.md` — что изменилось на backend 16–17 июля
  и какие действия обязательны для native iOS;
- `GIF_STICKER_API.md` — платформенно-нейтральный контракт GIF и стикеров,
  включая каталог, избранное, recent, отправку и восстановление истёкшего GIF
  selection token;
- `KLIPY_GIF_IOS.md` — точный native iOS flow для KLIPY: server-only key,
  status/search/trending, pagination, direct media, send/outbox, fallback,
  attribution и Swift wiring checklist;
- `branding/klipy/` — официальные light/dark PNG `Powered by KLIPY` и точный
  rendering/accessibility contract;
- `MEDIA_DOCUMENTS.md` — canonical media documents, signed variants и refresh;
- `ERROR_CATALOG.md` — точные machine-readable ошибки GIF/sticker/media/WS;
- `ACCEPTANCE_MATRIX.md` — обязательная матрица интеграционной приёмки;
- `fixtures/` — JSON-примеры snapshots, media document, ACK и replay events;
- `backend-migrations/0046...0050` — точные Alembic revisions для
  GIF/sticker schema, встроенных каталогов и media documents; нужны только
  backend deployment, iOS-приложение их не запускает;
- `WEBSOCKET_PROTOCOL.md` — protocol v2: `operation_ack`, cursor/sequence,
  ACK, replay и восстановление после реконнекта;
- `API_ENV.example` — публичные URL и client metadata;
- `e2ee-ios/INTEROP_VECTORS.json` — обязательные Android ↔ iOS E2EE-векторы;
- `e2ee-ios/native/nexus_e2ee_core_v2/` — зафиксированный Rust core, C ABI,
  build-инструкция и полный interop vector; готового бинарника и ключей нет;
- `SOURCES.md` — источники каждого контракта;
- `PACKAGE_MANIFEST.json` и `PACKAGE_SHA256SUMS.txt` — состав и SHA-256.

`openapi.json` является источником истины для REST-методов, параметров и JSON
schemas. Эта памятка фиксирует обязательную логику, которую OpenAPI не выражает.
Production endpoints документации намеренно отключены: не использовать
`/openapi.json` или `/api/openapi.json` как источник контракта. Для разработки
и генерации моделей использовать приложенный файл `openapi.json`.

## 1. Публичная конфигурация

| Назначение | Значение |
|---|---|
| REST API base | `https://api.nexus-corp.ru/api` |
| API origin для server-relative media URL | `https://api.nexus-corp.ru` |
| Основной WebSocket | `wss://api.nexus-corp.ru/ws/` |
| Call signaling WebSocket | `wss://api.nexus-corp.ru/api/calls/signal` |
| Web origin | `https://app.nexus-corp.ru` |

REST paths ниже относительны к API base. Сырой IP вместо домена использовать
нельзя: нужны TLS/SNI и nginx routing.

Для нативных HTTP-запросов передавать:

| Header | Требование |
|---|---|
| `Accept: application/json` | для JSON endpoints |
| `Content-Type: application/json` | для JSON body |
| `X-Nexus-Client-Platform: ios` | обязательно для iOS |
| `X-Nexus-App-Build` | целое значение `CFBundleVersion` |
| `X-Nexus-App-Version` | значение `CFBundleShortVersionString` |
| `X-Nexus-Trace-Id` | рекомендуемый стабильный ID запроса, 8–128 символов |
| `Authorization: Bearer …` | только для авторизованных endpoints |

Сервер возвращает `X-Nexus-Trace-Id`; сохранять его в безопасной диагностике.
HTTP `426` с `detail.code=update_required` означает, что build клиента ниже
`min_build`. Минимальный build не хардкодить.

Для multipart upload boundary выставляет HTTP-библиотека. Не задавать вручную
`multipart/form-data` без boundary.

## 2. Native auth и сессии

### Email-code flow

1. `POST /send-code`: schema `SendCodeRequest` (`email`, `is_login`).
2. `POST /verify-code`: schema `CodeVerifyRequest`; для iOS передавать
   `device_type=ios` и реальное `device_name`.
3. Если `is_new=true`, сервер возвращает временный `temp_token`; завершить
   профиль через `POST /set-profile` (`SetProfileRequest`).
4. Для существующего пользователя `/verify-code`, а для нового
   `/set-profile` возвращают `access_token`, `refresh_token`, `user_id`.

Временный token предназначен только для `/set-profile` и не заменяет обычную
сессию.

### Refresh

Native iOS вызывает `POST /refresh-token` без Bearer и передаёт
`RefreshTokenRequest.refresh_token` в JSON. Успешный refresh ротирует refresh
token и возвращает новую пару токенов.

Обязательная клиентская семантика:

- хранить токены в Keychain, не в `UserDefaults`;
- выполнять один single-flight refresh для параллельных `401`;
- атомарно заменить оба токена и не использовать старый refresh повторно;
- повторить исходный HTTP-запрос не более одного раза;
- при `401` от refresh завершить локальную сессию;
- при timeout, offline или `5xx` не удалять сессию;
- после refresh переподключить оба WebSocket с новым access token.

Access token содержит server-session ID (`sid`). Отозванная сессия приводит к
HTTP `401` и закрытию WS кодом `4001`/событию `session_revoked`.

### Logout и push tokens

Перед logout best-effort удалить registrations текущей сессии:

- `DELETE /users/me/voip-token`;
- `DELETE /users/me/push-token`.

Затем вызвать `POST /users/logout` с Bearer access token и очистить локальные
токены, обычный cache и E2EE storage key/state.

Регистрация:

- `POST /users/me/push-token` — обычный APNs/FCM token, schema
  `PushTokenRequest`;
- `POST /users/me/voip-token` — PushKit VoIP token, schema
  `VoipTokenRequest`.

Для обоих передавать `device_type=ios` и текущий `device_name`. PushKit token
передаётся строкой, принятой backend; токены нельзя логировать.

### Web-only routes

Нативный iOS не использует:

- `GET /auth/csrf`;
- `POST /auth/logout`;
- `/passkeys/*` в текущем backend.

Первые два работают с Web HttpOnly cookie + CSRF. Passkey authentication
сейчас проверяет Web-клиент и иначе возвращает
`400 detail.code=passkeys_web_only`. Для native passkey нужен отдельный
backend-контракт; самовольно подменять им email-code flow нельзя.

## 3. REST-модули

Полный перечень находится в `openapi.json`. Основные группы:

| Область | Routes |
|---|---|
| Профиль и privacy | `/users/me`, `/users/me/privacy`, `/users/me/notification-settings`, `/users/me/entitlements` |
| Сессии | `/users/me/sessions`, `/users/me/sessions/{session_id}`, `/users/me/sessions/revoke-others` |
| Контакты | `/contacts/`, `/contacts/sync`, `/contacts/{contact_user_id}` |
| Чаты | `/chats/`, `/chats/{chat_id}`, `/chats/by-user/{peer_id}` |
| Сообщения | `/messages/`, `/messages/{chat_id}`, `/messages/search`, `/messages/locate/{message_id}`, `/messages/window/{message_id}` |
| Правки/реакции | `/messages/{message_id}`, `/messages/{message_id}/edit-history`, `/reactions/{message_id}` |
| Forward/pin | `/messages/{message_id}/forward`, `/messages/{message_id}/pin` |
| Read state | `/chats/{chat_id}/read`, `/chats/{chat_id}/unread` |
| Draft sync | `/drafts`, `/drafts/{chat_id}` |
| Папки | `/chat-folders`, `/chat-folders/order`, `/chat-folders/selection`, `/chat-folders/{folder_id}` |
| Отложенные ЛС | `/scheduled-messages`, `/scheduled-messages/{scheduled_message_id}` |
| Напоминания | `/reply-reminders`, `/reply-reminders/{reminder_id}` |
| Файлы/media | `/files/avatar`, `/files/upload`, `/files/media-url/refresh`, `/media/documents/{document_id}` |
| GIF | `/gifs/status`, `/gifs/search`, `/gifs/trending`, `/gifs/library`, `/gifs/sync`, `/gifs/reselect`, `/gifs/favorites`, `/gifs/favorites/{library_id}`, `/gifs/preview/{token}` |
| Стикеры | `/stickers/sync`, `/stickers/state`, `/stickers/search`, `/stickers/catalog`, `/stickers/installed`, `/stickers/installed/order`, `/stickers/recent`, `/stickers/favorites`, `/stickers/packs`, `/stickers/packs/{pack_id}`, `/stickers/packs/{pack_id}/install`, `/stickers/packs/{pack_id}/publish`, `/stickers/packs/{pack_id}/stickers` |
| Сообщества | `/community/chats/{chat_id}/*`, `/community/topics/*`, `/community/polls/*`, `/community/events/*`, `/community/publications/*` |
| Business | `/business`, `/business/settings`, `/business/quick-replies`, `/business/labels`, `/business/customers/{chat_id}/labels/{label_id}` |
| Совместные звонки | `/calls/collaboration/links`, `/calls/collaboration/rooms/*`, `/calls/collaboration/handoff` |
| Модерация пользователя | `/users/me/moderation-reports`, `/users/me/moderation-reports/{report_id}/appeal` |
| Поиск/прочее | `/search`, `/stories`, `/invites` |

Историю подгружать страницами по параметрам конкретного route из OpenAPI.
`GET /messages/locate/{message_id}` возвращает позицию сообщения, а
`GET /messages/window/{message_id}` — само окно истории вокруг него. Не
ограничивать клиент последними 100 сообщениями.

Автопубликация использует только `POST /chats/autopost` с секретом в header
`X-Nexus-Autopost-Token`. Устаревшего route `/chats/autopost/{token}` больше
нет; capability нельзя помещать в URL, query или логи.

Обычные сообщения используют стабильный `client_temp_id`. Повтор того же
payload с тем же ID должен переиспользовать ID. Нельзя считать произвольный
`Idempotency-Key` универсальной защитой всех REST POST: такой гарантии нет.

Signed media URL является opaque. Server-relative URL разрешать относительно
`NEXUS_API_ORIGIN`, не перестраивать вручную. Для нового контракта хранить
стабильный `document_id` и при истечении capability запрашивать
`GET /media/documents/{document_id}`; legacy URL можно обновить через
`POST /files/media-url/refresh`. Полный контракт — `MEDIA_DOCUMENTS.md`.
Pending upload/message хранить в локальном durable outbox.

### GIF и стикеры

Полный общий контракт находится в `GIF_STICKER_API.md`, сфокусированная
инструкция подключения KLIPY к native iOS — в `KLIPY_GIF_IOS.md`, а точные
request/response schemas — в `openapi.json`.

- Стикер отправляется через `POST /messages/` с `sticker_id`, GIF — с
  `gif_token`. Поля `sticker_id`, `gif_token` и `attachments` взаимоисключающие.
- Для сообщения сохранять стабильный `client_temp_id`; сетевой retry не должен
  создавать новый idempotency key.
- Официальный набор Nexus Essentials доступен по умолчанию. Пользовательские
  наборы остаются `unlisted`: публикация делает их доступными по ID/ссылке, но
  не добавляет в публичный каталог без модерации.
- Детальная карточка набора декодируется по OpenAPI schema
  `StickerPackDetailResponse`; не подменять её упрощённой моделью каталога.
- Поиск и provider key принадлежат только backend. Для KLIPY iOS получает от
  Nexus уже проверенные URL точного CDN `https://static.klipy.com` и загружает
  media напрямую; к `api.klipy.com` клиент не обращается и ключ не получает.
  Tenor API закрыт 30.06.2026 и остаётся только legacy-контрактом.
- `provider` находится в item, а `attribution` — в page response и message
  attachment. Показывать актуальную строку response рядом с online results;
  для KLIPY release UI использует официальный theme-appropriate PNG из
  `branding/klipy/` с semantic label `Powered by KLIPY`.
- `preview_url`, `url` и sticker `image_url` могут быть server-relative; их
  разрешать только относительно `NEXUS_API_ORIGIN`. Единственное online-GIF
  исключение — абсолютный HTTPS host `static.klipy.com`, возвращённый backend.
- Статические `/static/stickers/` и `/static/gifs/` отдаются backend origin с
  корректным MIME и ограниченным серверным cache policy; клиент может уважать
  HTTP cache headers, но не должен превращать URL в бессрочный локальный ключ.
- GIF `selection_token` является opaque capability, привязан к пользователю и
  чату и имеет срок действия. Не разбирать и не логировать его.
- Nexus/legacy GIF document воспроизводится по canonical primary как muted loop
  `video/mp4` H.264; до готовности показывается JPEG poster. KLIPY не создаёт
  Nexus document: `image/gif` загружается напрямую с `static.klipy.com`,
  отображается циклически и может не иметь `document_id`.
- KLIPY search thumbnail можно кешировать в пользовательской копии приложения;
  full KLIPY GIF не помещать в persistent disk cache. Media-запрос на KLIPY CDN
  не должен содержать Nexus Bearer token, cookies или `selection_token`.
- Nexus/legacy multi-device reconciliation выполняется через `/gifs/sync` и
  `/stickers/sync` с hash/ETag (`304` либо полный snapshot). Durable WS events
  `gif_library_changed` и `sticker_library_changed` являются invalidation,
  а не patch; подробности — `WEBSOCKET_PROTOCOL.md`.
- При `410 gif_selection_expired` для KLIPY повторить search/trending; для
  Nexus/legacy можно использовать `POST /gifs/reselect` или library lookup.
  Исходный `client_temp_id` при этом не менять.
- KLIPY разрешён для direct search/trending/send, но не участвует в server/local
  recent, favorites, sync или reselect. Для `provider=klipy` iOS не показывает
  favorite action. Backend пропускает recent upsert при KLIPY send, фильтрует
  KLIPY из library/sync и возвращает terminal
  `409 klipy_gif_library_not_available` на favorite mutation; iOS сохраняет
  defensive filter для несовместимого старого сервера.
- Plain GIF/стикер нельзя отправлять в closed/E2EE chat через обычный message
  route. Готового server-side special-media flow сейчас нет: GIF picker скрыть;
  E2EE endpoint принимает только ciphertext envelopes. Native-клиенты могут
  согласовать sticker reference внутри ciphertext, но backend не валидирует её
  и не обновляет библиотеку.

## 4. Межплатформенные звонки

### Источник истины

Состояние звонка хранится сервером и идентифицируется `call_id`. REST
`/calls/*` — авторитетный state/recovery. Main WS, call signaling WS, PushKit и
локальные timers являются транспортами одного reducer, а не независимыми
машинами состояний.

Авторитетные статусы:

| Статус | Значение |
|---|---|
| `initiated` | звонок ещё звонит |
| `active` | принят |
| `missed` | истёк без ответа |
| `canceled` | вызывающий отменил до ответа |
| `declined` | вызываемый отклонил |
| `completed` | активный разговор завершён |

Terminal: `missed`, `canceled`, `declined`, `completed`. После terminal UI
нельзя вернуть в ringing/active более поздним push или WS-событием.

### REST contract

| Method/path | Назначение |
|---|---|
| `GET /calls/ice-servers` | актуальная ICE/TURN конфигурация |
| `POST /calls/start` | создать 1:1 звонок; schema `CallStartRequest` |
| `GET /calls/ringing` | восстановить все ещё звонящие входящие |
| `POST /calls/{call_id}/delivered` | ACK показа входящего авторизованным клиентом |
| `POST /calls/{call_id}/native-delivered` | ранний native ACK по одноразовому delivery secret |
| `POST /calls/{call_id}/native-reject` | native reject по delivery secret |
| `POST /calls/{call_id}/answer` | принять и сохранить SDP answer |
| `POST /calls/{call_id}/reject` | отклонить; только callee |
| `POST /calls/{call_id}/hangup` | отменить/завершить |
| `POST /calls/{call_id}/ice` | сохранить и переслать ICE candidate |
| `GET /calls/{call_id}/setup` | authoritative status + offer + answer + накопленные ICE |
| `GET /calls/history` | история |
| `DELETE /calls/history[/{call_id}]` | очистка истории |
| `POST /calls/group-room-token` | token/URL для групповой комнаты |

`/calls/start` принимает `to_user_id`, optional `chat_id`, `call_type`,
`offer_sdp`, `offer_type`. SDP ограничен 256 KiB. ICE body использует schema
`CallIceCandidateRequest` и обязан содержать непустой `candidate.candidate`.

### PushKit

`incoming_call` содержит как минимум `call_id`, sender metadata, `call_type`,
`status`, `expires_at`, optional offer и `delivery_secret`. Delivery secret —
короткоживущий capability только для `/native-delivered` и `/native-reject`;
его нельзя сохранять дольше звонка или логировать.

После показа системного CallKit UI немедленно отправить native-delivered.
После восстановления обычной авторизации подтвердить
`POST /calls/{call_id}/delivered` и запросить
`/calls/{call_id}/setup`. Если push пришёл после terminal state, закрыть UI.

Body native ACK содержит полученный `delivery_secret`, `source=ios_native`,
`displayed=true` только после фактического показа и `surface=callkit`. Для
`/calls/{call_id}/delivered` delivery secret не нужен: endpoint проверяет
Bearer-сессию и разрешён только вызываемому пользователю.

### Call signaling WS

URL: `wss://api.nexus-corp.ru/api/calls/signal`.

Query metadata: `build`, `version`; access token передаётся либо query
`token`, либо согласованным WS subprotocol `nexus.auth` + token. События клиента:
`offer`, `answer`, `ice`, `camera_state`, `reject`, `hangup`, `ping`, `pong`.
Для state-changing событий обязательны `call_id` и корректный peer `to`.

Сервер дополняет применённый сигнал `status`, `call_status` и `terminal`.
Неприменимый переход возвращает `call_state` с текущим authoritative status.
Signaling queue не является долговременным журналом: после реконнекта всегда
делать `/calls/ringing` и `/calls/{call_id}/setup`.

### Минимальная матрица приёмки

Нельзя считать звонки готовыми без реальных Android, iPhone и Web. Для каждой
пары направлений проверить: answer/reject/cancel, screen lock/background,
Wi-Fi ↔ LTE, энергосбережение, убитый процесс, реконнект после потери сети и
одинаковое terminal-состояние на всех устройствах. Сохранять `call_id` и
redacted trace IDs, не SDP, ICE credentials или delivery secret.

## 5. E2EE closed chats

Closed chat создаётся обычным `POST /chats/` с `type=closed`. Право на создание
проверяет серверный entitlement; приглашённый участник может не иметь подписки.
Closed chat остаётся строго 1:1 и не должен иметь plaintext fallback.

### Routes

| Method/path | Назначение |
|---|---|
| `PUT /prekeys/devices/current/bundle` | опубликовать `DeviceBundlePublish` |
| `GET /prekeys/devices/current` | текущий device bundle |
| `DELETE /prekeys/devices/current` | сброс текущего E2EE device |
| `GET /prekeys/chats/{chat_id}/devices` | устройства участников |
| `GET /prekeys/chats/{chat_id}/devices/{device_id}` | историческое устройство |
| `POST /prekeys/chats/{chat_id}/bundles/claim` | atomically claim bundles |
| `POST /e2ee/messages` | ciphertext fanout, schema `E2EEMessageSend` |
| `GET /e2ee/messages` | ciphertext history: `chat_id`, `limit`, `before` |
| `GET /e2ee/messages/{message_id}` | один encrypted message |

Protocol: `nexus-e2ee-v1`. Native core: `nexus_e2ee_core 0.2.0`, ABI `2`,
algorithm `vodozemac_olm_v1`, minimum iOS `13.0`.

Каждый `E2EEEnvelopeInput` привязан к `recipient_device_id` и содержит только
`envelope_type`, `sealed_payload`, `content_commitment`. Сервер не получает
plaintext или private keys. При retry запрещено шифровать заново: повторить
точно сохранённый ciphertext fanout с тем же `client_temp_id`. Изменённый
fanout/TTL с тем же ID конфликтует.

Обязательные векторы:

- `e2ee-ios/INTEROP_VECTORS.json` — commitment и required behavior;
- `e2ee-ios/native/nexus_e2ee_core_v2/interop_vectors/android_ios_v2.json` —
  полный двунаправленный ratchet flow и negative cases.

Feature нельзя включать только по факту сборки XCFramework. Должны пройти
Android → real iPhone, iPhone → Android, restart/offline retry того же
ciphertext, multi-device fanout, tamper/key-signature rejection, replay,
identity change и crypto erase при logout/delete-account.

### Жалоба из closed chat

Endpoint: `POST /chats/{chat_id}/messages/{message_id}/report`, schema
`MessageReportRequest`.

Для closed chat пользователь явно выбирает раскрываемое сообщение и передаёт
`disclosure`: `server_envelope_id`, `body_b64`, `report_opening_b64`. До
отправки UI обязан показать точный раскрываемый текст. Core проверяет commitment
локально; остальной чат не раскрывается и не логируется. Нельзя отправлять
закрытый чат серверному AI для расшифровки/перевода.

## 6. Ошибки и recovery

| Код | Действие клиента |
|---|---|
| `400/422` | показать validation error, не бесконечно повторять |
| `401` | один single-flight refresh; затем logout при окончательном отказе |
| `403` | показать policy/permission/subscription reason |
| `404` | ресурс удалён или недоступен; удалить stale local reference |
| `409` | конфликт состояния/idempotency; перечитать server state |
| `413` | payload/media слишком большой; использовать серверный detail |
| `426` | обязательное обновление до `min_build` |
| `429` | уважать retry window/backoff |
| `5xx`/offline/timeout | сохранить operation в durable outbox и повторить позже |

`detail` бывает строкой или объектом с `code`, `message`, `status`, `min_build`
и другими полями. Декодер ошибок обязан поддерживать обе формы. В отчёт об
ошибке включать redacted `X-Nexus-Trace-Id`, но не токены, email, SDP,
ciphertext, E2EE key material или delivery secret.

Полный каталог кодов, terminal/retryable семантика и ожидаемое действие клиента
зафиксированы в `ERROR_CATALOG.md`.

## 7. Критерии готовности iOS-клиента

- OpenAPI-модели сгенерированы/проверены по приложенному `openapi.json`;
- native auth использует JSON refresh и Keychain, Web cookie routes исключены;
- main WS реализует protocol v2 из `WEBSOCKET_PROTOCOL.md`;
- durable outbox удаляет mutation только после `operation_ack`;
- cursor сохраняется только после атомарного применения server event;
- call reducer использует `call_id` и authoritative server status;
- PushKit, CallKit и `/calls/*` проходят реальную Android ↔ iPhone ↔ Web матрицу;
- E2EE проходит оба приложенных interop vector набора и не имеет plaintext fallback;
- GIF и стикеры реализуют `GIF_STICKER_API.md`; KLIPY дополнительно проходит
  wiring checklist из `KLIPY_GIF_IOS.md`, включая server-only key, direct media,
  pagination, outbox, отсутствие KLIPY library, attribution/logo и
  восстановление истёкшего token;
- custom sticker packs не становятся публичными без серверной модерации;
- все сценарии из `ACCEPTANCE_MATRIX.md` пройдены на реальном iPhone и в
  Android/Web counterpart;
- SHA-256 пакета проверены до начала интеграции.
