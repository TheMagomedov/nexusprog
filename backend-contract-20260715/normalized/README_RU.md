# NexusChat backend handoff для нативного iOS-клиента

Этот каталог собран из актуальных исходников NexusChat на 15 июля 2026 года и содержит только контракт взаимодействия iOS-клиента с backend. В нём нет примеров клиентского кода, рекомендаций по архитектуре клиента, учётных данных, токенов, `.env`, APNs/Firebase-ключей или production-секретов.

Главные файлы:

- `openapi.json` — автоматически экспортированный машиночитаемый REST-контракт текущего FastAPI-приложения: URL, методы, параметры, модели запросов/ответов и статусы ошибок, всего 147 paths;
- `WEBSOCKET_PROTOCOL.md` — основной WebSocket и отдельный WebRTC signaling socket;
- `API_ENV.example` — публичные URL и client metadata без секретов;
- `SOURCES.md` — откуда взят каждый контракт;
- `e2ee-ios/` — зафиксированный Rust E2EE core, C ABI header, iOS build script и interop vectors.

### Что передать разработчику

Передать архив всего этого каталога и зафиксировать commit/hash backend, с которым он работает. Разработчик авторизуется и проверяет клиент со своим аккаунтом. Если staging URL отличается от production, его нужно сообщить отдельно.

Backend `.env`, JWT/Redis/PostgreSQL secrets, APNs provider `.p8`, admin пароль и production access/refresh tokens iOS-разработчику для написания клиента не нужны. APNs provider key остаётся на backend; разработчику нужны корректные signing/entitlements в его Xcode-проекте.

## 1. Адреса

Production:

| Назначение | URL |
|---|---|
| REST API base | `https://api.nexus-corp.ru/api` |
| API origin для server-relative media URL | `https://api.nexus-corp.ru` |
| Основной WebSocket | `wss://api.nexus-corp.ru/ws/` |
| WebRTC signaling WebSocket | `wss://api.nexus-corp.ru/api/calls/signal` |
| LiveKit endpoint для групповых звонков | URL приходит с сервера; backend default — `wss://api.nexus-corp.ru/livekit` |

REST paths в документации относительны к API base. Например, `/users/me` означает `https://api.nexus-corp.ru/api/users/me`.

Не заменять домен сырым IP: сломаются TLS/SNI и nginx routing. Не зашивать production URL по всему коду — держать один `NexusEnvironment`, чтобы staging можно было переключить без переписывания сервисов.

## 2. Обязательные HTTP-заголовки

Для JSON:

```http
Accept: application/json
Content-Type: application/json
X-Nexus-App-Version: <CFBundleShortVersionString>
X-Nexus-App-Build: <целое CFBundleVersion>
X-Nexus-Client-Platform: ios
X-Nexus-Platform: ios
Authorization: Bearer <access_token>  # только для авторизованных routes
```

`X-Nexus-App-Build` обязателен для мобильного клиента. Сервер может вернуть HTTP `426` с `detail.code=update_required`, `min_build` и `update_url`. Не хардкодить текущий минимальный build; читать его из ответа. Те же build/version надо передавать query-параметрами обоих WebSocket.

Для multipart upload клиент сам выставляет boundary. Нельзя вручную ставить `Content-Type: multipart/form-data` без boundary.

## 3. Авторизация и жизненный цикл сессии

### Email code login/registration

1. `POST /send-code`

```json
{
  "email": "user@example.com",
  "is_login": true
}
```

Ответ: `{"status":"code_sent","ttl":300}` (TTL определяется серверной конфигурацией).

2. `POST /verify-code`

```json
{
  "email": "user@example.com",
  "code": "123456",
  "device_name": "Ramazan’s iPhone",
  "device_type": "ios"
}
```

Для существующего пользователя ответ содержит `access_token`, `refresh_token`, `user_id`, `is_new=false` и совместимое поле `temp_token` с тем же access token.

Для нового пользователя ответ содержит короткоживущий `temp_token`, `user_id`, `is_new=true`. Затем выполнить `POST /set-profile`:

```json
{
  "temp_token": "<temporary access token>",
  "username": "username",
  "display_name": "Display name",
  "avatar_url": null,
  "device_name": "Ramazan’s iPhone",
  "device_type": "ios"
}
```

Ответ `/set-profile` уже содержит полноценные access/refresh tokens.

### Refresh

`POST /refresh-token` не требует Bearer header:

```json
{"refresh_token":"<refresh token>"}
```

Успешный ответ возвращает новый `access_token` и новый `refresh_token`. Реализация обязана:

- хранить оба токена в Keychain, не в `UserDefaults`;
- делать один single-flight refresh для всех параллельных `401`;
- атомарно заменить оба токена;
- повторить исходный HTTP-запрос не более одного раза;
- при `401/403` от самого refresh считать сессию окончательно недействительной;
- при timeout/нет сети/`5xx` не удалять локальную сессию — это временная ошибка;
- после refresh переподключить оба WebSocket с новым access token.

Access token привязан к server session (`sid`). Старый/отозванный session закрывает WebSocket кодом `4001` и/или событием `session_revoked`.

### Logout

Перед logout best-effort удалить push registrations текущей сессии:

- `DELETE /users/me/voip-token`;
- `DELETE /users/me/push-token`.

Затем `POST /users/logout` с Bearer access token. После ответа локально удалить access/refresh tokens, WebSocket, обычный cache и E2EE storage key/state. Сервер отзывает текущую session; повторно использовать её refresh token нельзя.

### Push tokens для iOS

- обычный APNs/FCM token: `POST /users/me/push-token`;
- PushKit VoIP token: `POST /users/me/voip-token`.

Тело обоих:

```json
{
  "token": "<device token string>",
  "device_name": "Ramazan’s iPhone",
  "device_type": "ios"
}
```

PushKit `Data` обычно кодируется в непрерывную lowercase hex-строку. При обновлении токена повторить POST; при invalidation/logout выполнить DELETE. Не логировать токены.

## 4. Idempotency и безопасные повторы

В backend нет универсального контракта `Idempotency-Key` для всех POST.

| Операция | Реальный ключ |
|---|---|
| Обычное сообщение через `POST /messages/` | `client_temp_id` (или legacy `temp_id`) в JSON, максимум 120 символов |
| Обычное сообщение через main WS `event=message` | тот же `client_temp_id`/`temp_id` |
| E2EE сообщение `POST /e2ee/messages` | обязательный `client_temp_id`; сервер дополнительно связывает его с точным ciphertext fanout |
| Upload `/files/upload` | универсальной серверной идемпотентности сейчас нет |
| Call answer/reject/hangup | серверные state transitions/CAS; повтор terminal action возвращается как idempotent, если call уже terminal |

Для сообщения создать UUID/ULID до первой отправки, сохранить вместе с payload в локальном durable outbox и при каждом retry отправлять тот же `client_temp_id`. Удалять outbox-запись только после HTTP `2xx` с message либо WS `message_sent`, где вернулся тот же `client_temp_id`.

Для E2EE запрещено повторно шифровать retry: повторить необходимо тот же сохранённый ciphertext fanout. Тот же `client_temp_id` с изменёнными envelopes/TTL даёт `409`.

Header `Idempotency-Key`, который встречается в части Flutter upload-кода, backend upload route сейчас не читает. Нельзя считать его гарантией от дубликатов.

## 5. REST-модули

Ниже — точки, нужные мобильному клиенту. Полный список и JSON Schema находятся в `openapi.json`. Admin routes не использовать из мобильного приложения.

### Пользователь и настройки

| Method/path | Назначение |
|---|---|
| `GET /users/me` | текущий профиль |
| `PATCH /users/me` | имя, username, bio, status, avatar URL |
| `GET /users/me/entitlements` | подписка и feature gates |
| `GET/PUT /users/me/privacy` | privacy settings |
| `GET/PUT /users/me/notification-settings` | категории уведомлений |
| `GET /users/me/sessions` | устройства/sessions |
| `DELETE /users/me/sessions/{session_id}` | отозвать одну session |
| `POST /users/me/sessions/revoke-others` | отозвать остальные sessions |
| `GET /users/find`, `GET /users/search` | поиск пользователей |
| `POST/DELETE /users/{user_id}/block` | блокировка |
| `POST /users/{user_id}/report` | жалоба на пользователя |
| `POST /users/me/account/deletion/request` | запросить email code удаления |
| `POST /users/me/account/deletion/confirm` | подтвердить удаление |

### Контакты

| Method/path | Назначение |
|---|---|
| `GET /contacts/` | контакты пользователя |
| `POST /contacts/` | добавить контакт |
| `POST /contacts/sync` | sync набора контактов |
| `PATCH /contacts/{contact_user_id}` | локальное имя/поля контакта |
| `DELETE /contacts/{contact_user_id}` | удалить контакт |

### Чаты, группы, каналы

| Method/path | Назначение |
|---|---|
| `GET /chats/` | список чатов |
| `POST /chats/` | создать personal/group/channel/closed chat |
| `GET /chats/{chat_id}` | один чат |
| `GET /chats/by-user/{peer_id}` | personal chat с пользователем |
| `PATCH /chats/{chat_id}` | archive/pin/hide/lock/title/settings поля согласно schema |
| `POST /chats/{chat_id}/read` | отметить прочитанным |
| `POST /chats/{chat_id}/unread` | отметить непрочитанным |
| `GET/POST/PATCH/DELETE /chats/{chat_id}/members...` | участники и роли |
| `GET /chats/search/groups` | поиск групп |
| `GET /chats/search/channels` | поиск каналов |
| `POST /chats/{chat_id}/join` | вступить |
| `POST /chats/join-by-code` | вступить по invite code |
| `GET/POST /chats/message-requests...` | запросы на переписку |

Создание personal chat:

```json
{"type":"personal","participant_ids":["peer-user-uuid"]}
```

Создание закрытого E2EE 1:1 chat:

```json
{"type":"closed","participant_ids":["peer-user-uuid"]}
```

Только создателю closed chat нужен entitlement `canCreateClosedChats`; приглашённый пользователь может участвовать без подписки. Membership immutable: ровно два пользователя. Перед показом кнопки проверять `GET /users/me/entitlements`, но всё равно обрабатывать server `403 subscription_required` и `503` feature disabled.

### Сообщения и реакции

| Method/path | Назначение |
|---|---|
| `GET /messages/{chat_id}` | история обычного чата |
| `GET /messages/search` | поиск сообщений |
| `POST /messages/` | отправка plaintext/media message |
| `PATCH /messages/{message_id}` | edit |
| `DELETE /messages/{message_id}` | delete |
| `POST /messages/{message_id}/forward` | forward |
| `POST/DELETE /messages/{message_id}/pin` | pin/unpin |
| `POST/DELETE /reactions/{message_id}` | reaction |
| `POST /chats/{chat_id}/messages/{message_id}/report` | жалоба на одно сообщение |

`/messages` запрещён для `closed`/`secret`: plaintext fallback при ошибке E2EE недопустим.

Обычная отправка:

```json
{
  "chat_id": "chat-uuid",
  "text": "Привет",
  "attachments": [],
  "reply_to": null,
  "ttl_seconds": null,
  "is_voice": false,
  "client_temp_id": "stable-client-generated-id"
}
```

### Stories/statuses, stickers, search, invites

Routes находятся под `/stories`, `/stickers`, `/search`, `/invites`. Точные имена полей и модели зафиксированы в `openapi.json`; Flutter-модели не являются контрактом backend.

## 6. Media

### Upload

- `POST /files/avatar`: multipart field `file`; разрешены JPEG/PNG/WEBP/GIF, max avatar 25 MiB; animated avatar может требовать Plus.
- `POST /files/upload`: multipart field `file`; image/video/audio/document. Реальный лимит приходит из entitlements и security scan policy, поэтому обрабатывать `413` и `detail.maxBytes`.

Upload response имеет:

```json
{
  "url": "/files/media/<filename>?expires=...&signature=...",
  "type": "image|video|voice|file",
  "name": "original.ext",
  "size": 12345,
  "mime": "image/jpeg",
  "width": 1000,
  "height": 800,
  "duration": 2.5,
  "thumbnail": "/files/media/..."
}
```

Некоторые optional поля отсутствуют. URL/thumbnail — opaque signed URL, его нельзя пересобирать и нельзя кэшировать навсегда. Server-relative URL разрешать относительно `NEXUS_API_ORIGIN`; leading `/` должен сохранить корневой `/files`, а не превратиться в локальный file path.

Если media URL истёк (`403 Media URL expired`), вызвать `POST /files/media-url/refresh`:

```json
{"url":"<старый URL>"}
```

Ответ: новый `url` и `expires_in`. Download поддерживает `Range`, возможен `206 Partial Content`.

### Связь upload и message

Сначала upload, затем поместить возвращённый attachment object в `attachments` сообщения. Хранить pending upload/message в durable local DB. При uncertain upload result не считать повтор безопасно идемпотентным — сервер пока не связывает upload с `Idempotency-Key`.

## 7. Звонки и WebRTC

Есть два транспорта:

1. REST `/calls/...` — авторитетное состояние звонка и recovery;
2. `wss://api.nexus-corp.ru/api/calls/signal` — низколатентные offer/answer/ICE/camera events.

Нельзя держать независимые competing state machines для push, main WS, signaling WS и timers. Все сигналы сводить по `call_id` в один reducer; после reconnect/background wake сверять сервер через REST.

### Базовый 1:1 flow

1. Получить `GET /calls/ice-servers` и настроить `RTCPeerConnection`.
2. Открыть call signaling WS.
3. Caller создаёт local offer и делает `POST /calls/start`:

```json
{
  "chat_id": "optional-chat-uuid",
  "to_user_id": "callee-user-uuid",
  "call_type": "audio",
  "offer_sdp": "v=0...",
  "offer_type": "offer"
}
```

Ответ даёт server `call_id`, `status=initiated`, `started_at`.

4. Callee получает `incoming_call` через PushKit, signaling WS или main WS. Дедупликация только по `call_id`.
5. PushKit handler немедленно сообщает CallKit о новом call. Затем:
   - `POST /calls/{call_id}/native-delivered` с `delivery_secret` из push и `source=ios_pushkit`; этот endpoint специально работает до восстановления Bearer session;
   - после auth fetch `GET /calls/{call_id}/setup`, потому что VoIP push содержит `offer_available`, но не SDP;
   - принять: создать answer и `POST /calls/{call_id}/answer` с `sdp`, `type=answer`, optional `video`;
   - отклонить до auth: `POST /calls/{call_id}/native-reject` с delivery secret; после auth можно `POST /calls/{call_id}/reject`.
6. ICE можно отправлять через signaling WS или `POST /calls/{call_id}/ice` с `{"candidate":{...}}`.
7. Завершение: `POST /calls/{call_id}/hangup`.

Авторитетные terminal status: `missed`, `canceled`, `declined`, `completed`. Ring TTL сейчас 75 секунд, но UI не должен считать timer источником истины. `answer`, `reject`, `hangup` выполняют server-side compare-and-set; `409 detail.code=call_not_ringing`/`call_state_changed` означает немедленно принять server status.

Recovery endpoints:

- `GET /calls/ringing` — активные входящие после foreground/reconnect;
- `GET /calls/{call_id}/setup` — `status`, `terminal`, offer, answer, accumulated ICE;
- `GET /calls/history` — история;
- `DELETE /calls/history` и `DELETE /calls/history/{call_id}` — локально-пользовательское удаление истории.

VoIP push payload содержит `call_id`, `delivery_secret`, caller ids/name, `call_type`, `started_at`, `expires_at`, `offer_available`; не содержит offer SDP. `delivery_secret` чувствительный: не логировать, не хранить дольше жизни входящего call, не отправлять третьим сторонам.

Групповые звонки используют `POST /calls/group-room-token`; response определяет LiveKit URL/token/room. Не подменять этот flow 1:1 signaling протоколом.

## 8. E2EE и закрытые чаты

Protocol: `nexus-e2ee-v1`, algorithm/ABI core: `vodozemac_olm_v1`, native ABI v2. Для совместимости нельзя написать «похожее шифрование» только на CryptoKit. iOS должен использовать тот же зафиксированный Rust core из `e2ee-ios/native/nexus_e2ee_core_v2`, собрать XCFramework на доверенном Mac и проверить interop vectors.

Сервер хранит только public device bundles, ciphertext envelopes и integrity metadata. Private identity/session keys, plaintext, verified cache и report opening остаются на устройстве.

### Routes

| Method/path | Назначение |
|---|---|
| `GET /public/capabilities` | server feature gates |
| `PUT /prekeys/devices/current/bundle` | publish/rotate public bundle текущей session/device |
| `GET /prekeys/devices/current` | текущий device directory entry |
| `DELETE /prekeys/devices/current` | явный tombstone/reset identity |
| `GET /prekeys/chats/{chat_id}/devices` | exact active recipient set |
| `GET /prekeys/chats/{chat_id}/devices/{device_id}` | retained historical identity |
| `POST /prekeys/chats/{chat_id}/bundles/claim` | atomic claim OTK других devices |
| `POST /e2ee/messages` | exact encrypted fanout |
| `GET /e2ee/messages?chat_id=...&limit=...&before=...` | envelopes только текущего device |
| `GET /e2ee/messages/{message_id}` | один envelope текущего device |

Критические правила:

- publish `protocol=nexus-e2ee-v1`; max 100 one-time prekeys за upload и max 10 active E2EE devices на пользователя;
- один envelope ровно каждому active device обоих участников, включая device отправителя; missing/duplicate/extra recipient даёт `409`;
- max 32 envelopes; `sealed_payload` — Base64, decoded max 128 KiB каждый; `content_commitment` — canonical padded Base64 32 bytes;
- retry использует неизменный ciphertext-only outbox и тот же `client_temp_id`;
- событие `e2ee_envelope_available` — только wake hint, после него сделать authenticated fetch и полный verify/decrypt gate;
- identity key change без explicit reset — fail closed;
- E2EE state/storage key хранить в Keychain с ThisDeviceOnly semantics; verified plaintext cache шифровать;
- при logout/account removal/delete-account сначала удалить Keychain E2EE storage key, затем file remnants;
- никакого plaintext fallback в `/messages` и никаких sensitive crypto payloads в логах.

E2EE request schemas есть в `openapi.json`, а crypto ABI/interop — в `e2ee-ios/`. До прохождения Android↔real iPhone matrix closed chats на iOS должны fail closed, а не молча уходить в plaintext.

### Жалоба на сообщение в closed chat

Endpoint один для обоих типов:

`POST /chats/{chat_id}/messages/{message_id}/report`

Для plaintext chat:

```json
{"reason":"...","disclosure":null}
```

Для closed/E2EE disclosure обязателен и должен быть построен только native core после локальной проверки конкретного server envelope:

```json
{
  "reason": "...",
  "disclosure": {
    "server_envelope_id": "recipient-envelope-uuid",
    "body_b64": "canonical-padded-base64-verified-plaintext",
    "report_opening_b64": "canonical-padded-base64-32-bytes"
  }
}
```

Сервер сам берёт автора из immutable message row и проверяет disclosed body/opening против сохранённого content commitment. Нельзя собирать disclosure из UI text. Невыбранные сообщения не раскрываются.

## 9. Ошибки

FastAPI error envelope:

```json
{"detail":"Human readable error"}
```

или structured:

```json
{
  "detail": {
    "code": "subscription_required",
    "feature": "canCreateClosedChats",
    "plan": "plus",
    "message": "..."
  }
}
```

Validation `422` обычно имеет `detail`-массив. Поле `detail` может быть string, object или array, а не только `String`.

Основная политика:

| HTTP | Действие клиента |
|---|---|
| `400` | исправить payload; не retry автоматически |
| `401` | single-flight refresh и один retry; если refresh отвергнут — logout |
| `403` | permissions/privacy/subscription/banned/media signature; показать server code/message |
| `404` | объект отсутствует или намеренно скрыт privacy guard |
| `409` | state/idempotency conflict; fetch server state, не повторять вслепую |
| `413` | payload/file слишком большой; читать structured max |
| `422` | model validation bug/input error |
| `426` | обязательное обновление приложения |
| `429` | rate limit; показать retry state и применить backoff |
| `5xx`/network | временная ошибка; durable retry только для идемпотентных операций |

Не показывать пользователю пустой чат при transport/server error: UI state должен различать empty success, offline cache, syncing и failed.

`openapi.json` не описывает WebSocket paths/events — для них source of truth `WEBSOCKET_PROTOCOL.md` и перечисленные в `SOURCES.md` backend files.
