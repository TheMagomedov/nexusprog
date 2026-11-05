# NexusChat Backend -> native iOS handoff

Основной исторический handoff: **2026-08-12**. Дополнение к ТЗ v2 от
**2026-10-23**: [IOS_TZ_V2_IMPLEMENTATION_STATUS.md](IOS_TZ_V2_IMPLEMENTATION_STATUS.md).
При расхождении описаний новых контрактов используйте это дополнение и свежий
OpenAPI, а не исторические примеры ниже. Это исходники, не подтверждение деплоя.

Этот документ описывает текущий backend-контракт для будущего native-клиента на Swift/SwiftUI. Он не является доказательством production-деплоя или успешной проверки на iPhone. Полный список маршрутов находится в `IOS_BACKEND_ROUTE_CATALOG.md`, честный статус приёмки — в `IOS_BACKEND_ACCEPTANCE_STATUS.md`.

## 1. Идентичность контракта

- Публичная REST-база: `https://api.nexus-corp.ru/api`.
- В OpenAPI внутренние пути записаны без внешнего nginx-префикса `/api`.
- Contract ID: `nexus-native-backend-delta/1`.
- Contract version: `1`, политика совместимости — additive.
- WebSocket protocol: `2`, event catalog: `catalog-v1`.
- Локальный Alembic head дополнения: `0070_sync_snapshots` (рабочая БД не мигрировалась).

Каждый HTTP-ответ получает:

- `X-Nexus-Contract-ID: nexus-native-backend-delta/1`;
- `X-Nexus-Trace-Id: <privacy-safe-id>`.

OpenAPI помечает следующие native-заголовки как **необязательные для совместимости со старыми клиентами**, но iOS должен отправлять их:

```http
X-Nexus-Client-Platform: ios
X-Nexus-App-Build: <positive integer>
X-Nexus-App-Version: <display version>
X-Nexus-Contract-ID: nexus-native-backend-delta/1
```

Для защищённых маршрутов обязателен `Authorization: Bearer <access-token>`. Не хранить access/refresh token в `UserDefaults`: использовать Keychain с device-only accessibility. Не логировать токены, OTP, заголовки авторизации, URL подписанного медиа, SDP/ICE и пользовательский текст.

`Idempotency-Key` пока не является глобально обязательным для всех mutations:

- отправка сообщения использует стабильный `client_temp_id` в теле;
- forward/pin/unpin/edit/delete требуют `Idempotency-Key` согласно OpenAPI;
- `/calls/start` принимает `Idempotency-Key`, `X-Idempotency-Key` или совместимое поле `idempotency_key` в теле;
- `/files/upload` сейчас не реализует durable idempotency receipt, даже если клиент передаст заголовок.

## 2. Auth и профиль

Основной native flow:

1. `POST /api/send-code`.
2. `POST /api/verify-code`.
3. При требовании профиля — `POST /api/set-profile`.
4. Сразу после получения access token — `GET /api/users/me`.
5. Ротация — `POST /api/refresh-token`.
6. Выход — `POST /api/users/logout`.

Backend-коммитит пользователя/сессию до успешного ответа auth и читает `/users/me` из primary DB. В исходниках и тестах есть read-your-writes/refresh-защита, но нет приложенной 10 000-run staging-приёмки. Поэтому iOS:

- не должен стирать локальный аккаунт после timeout или 5xx;
- на 401 должен сначала применить утверждённый refresh flow, а не бесконечный retry;
- после подтверждённого revoke/logout обязан удалить токены и локальные секреты;
- должен проверять, что `users/me.id` совпадает с активным локальным account namespace.

Профиль и настройки:

- `GET/PATCH /api/users/me`;
- `GET /api/users/me/qr`;
- `GET /api/users/me/entitlements`;
- `GET /api/billing/products`;
- `GET/PUT /api/users/me/notification-settings`;
- `GET/PUT /api/users/me/privacy`;
- `GET/PUT /api/users/me/app-lock` и verify/disable;
- session list/revoke routes;
- двухшаговое удаление аккаунта через deletion request/confirm.

## 3. Чаты и сообщения

Core REST маршруты уже существуют: список/создание/изменение чатов, membership, read/unread, notification policy, личное или полное удаление истории, CRUD сообщений, поиск, forward, pin и reactions.

Для отправки обычного сообщения:

- создать `client_temp_id` до первой сетевой попытки;
- повторять тот же `client_temp_id` только с тем же логическим payload;
- при потерянном ответе проверить `GET /api/messages/by-client-temp-id?chat_id=...&client_temp_id=...`;
- foreign/inaccessible/missing operation намеренно сводится к одинаковому 404.

Текущий lookup receipt содержит `committed`, `deleted`, `status`, `id`, `chat_id`, `sender_id`, `client_temp_id`, `created_at`. Запрошенные iOS-разработчиком поля `sequence`, `revision` и `as_of_cursor` в этом receipt пока отсутствуют — клиент не должен их выдумывать.

Одноразовые фото/видео отправляются тем же `POST /api/messages/` с
`view_once: true` и ровно одним загруженным Nexus media attachment. Получатель
сначала вызывает `POST /api/messages/{message_id}/view-once/open` со стабильным
`Idempotency-Key`, затем один раз скачивает `/api/files/view-once`, передавая
выданный capability в `X-Nexus-View-Once-Token`. Токен нельзя помещать в URL,
логи или persistent storage; ответ следует целиком принять в защищённый
временный buffer. Повторная загрузка и range не поддерживаются намеренно.

## 4. WebSocket v2

E2EE view-once contract: send flat keys `chat_id`, `client_temp_id`, `envelopes`,
`media` to `POST /api/e2ee/messages/view-once`; `media.version` is exact integer
`1` and the remaining fields are the existing blind upload receipt. Do not add
a plaintext `view_once` field. Optional `ttl_seconds` is the server-side
absolute deletion policy (1..2592000 seconds) and may be combined with one-shot
delivery. Open through
`POST /api/e2ee/messages/{message_id}/view-once/open` with `Idempotency-Key`
(8..200 chars), then make one `GET /api/e2ee/media/view-once` with
`X-Nexus-View-Once-Token` (64..256 chars). Both use the access bearer; the E2EE
device is derived from its session. `expires_at` is RFC3339. Reuse/expiry is
terminal `410`; unknown or cross-account state is `404`. Ciphertext is returned
with `private, no-store`, no filename and no range support.

TTL is enforced on reads, not only by the background cleaner. At the exact
expiry boundary the message disappears from ordinary history, search, E2EE
envelope reads and chat previews; message-backed media refresh is denied and
any signed URL minted earlier expires no later than the message. Physical
cleanup publishes a durable content-free `message_deleted` event to every
active participant while atomically repairing chat/topic previews and unread
counts. Clients must treat that event as an invalidation and must not require a
plaintext body, filename or E2EE envelope in it.

Основной endpoint: `wss://api.nexus-corp.ru/api/ws` (также сервер принимает завершающий `/`). Для аутентификации использовать subprotocol-пару `nexus.auth`, `<access-token>`. Legacy query `token=` поддерживается исходником, но новый iOS не должен помещать токен в URL.

Допустимые query-параметры без секрета: `build`, `version`, `platform=ios`, `cursor`.

Первый `connected` frame содержит:

- `protocol_version: 2`;
- `capabilities: [operation_ack, event_cursor, replay]`;
- `cursor`, `resume_from`;
- `event_catalog_version: catalog-v1`;
- `contract_ids: [nexus-native-backend-delta/1]`.

Обязательное поведение клиента:

- применить replay по возрастанию cursor;
- подтверждать durable событие frame-ом `{"event":"event_ack","event_id":"...","cursor":123}`;
- для ручного продолжения отправлять `{"event":"resume","cursor":123}`;
- после `sync_required` перечитать указанные REST snapshots;
- после `replay_reset_required` заменить указанные snapshots, а не пропускать события;
- неизвестное событие обрабатывать только через безопасный invalidate/refetch, если это разрешено каталогом;
- потерянный ACK client operation проверять через `GET /api/ws/operation-status?operation_id=...`.

WS signaling звонков использует `wss://api.nexus-corp.ru/api/calls/signal` и ту же схему subprotocol-аутентификации. Не смешивать основной event cursor с signaling frames.

## 5. Push и VoIP

Токены привязываются к текущей bearer-session, а не к `user_id` из тела:

- `POST/DELETE /api/users/me/push-token` — для iOS обычный push использует FCM registration token;
- `POST/DELETE /api/users/me/voip-token` — APNs VoIP token для PushKit.

Целевой native-контракт рассматривает push только как wake/invalidation hint.
Tap по уведомлению сам по себе не должен отмечать сообщение прочитанным. В
целевом payload не должно быть plaintext сообщения, bearer token, signed media
URL, SDP/ICE, delivery secret или E2EE key material.

**Текущая реализация этому privacy-контракту ещё не соответствует:** обычная
message-push задача может содержать `title`, `body`, sender name и preview, а
VoIP push может содержать `delivery_secret`. Новый iOS не должен считать такой
payload каноническим или безопасным для E2EE-режима. До согласованного
межклиентского redesign push/VoIP capability остаётся закрыта device/release
gate; эти поля нельзя молча удалить только в одном клиенте или одном сервисе.

Исходники регистрации/диспетчеризации и тесты присутствуют, но signed
iPhone/Android provider evidence, APNs topic/entitlement и физическая
PushKit/CallKit-проверка отсутствуют. Не включать production push/call
capability только по этому handoff.

## 6. Звонки

Основной flow:

- `POST /api/calls/start`;
- `GET /api/calls/operations/{client_operation_id}` для восстановления потерянного start-response;
- `GET /api/calls/ringing`, `GET /api/calls/{call_id}/setup`;
- delivered/native-delivered, answer, ICE, reject/native-reject, hangup;
- `GET /api/calls/ice-servers`;
- signaling WS `/api/calls/signal`.

Рекомендуемый iOS start:

```http
POST /api/calls/start
Idempotency-Key: <stable-client-operation-id>
```

```json
{
  "to_user_id": "<uuid>",
  "chat_id": "<uuid-or-null>",
  "call_type": "audio",
  "offer_sdp": "<sdp>",
  "offer_type": "offer"
}
```

Operation ID должен быть 1..128 UTF-8 bytes, без trim-алиасов и control characters. Lookup caller-scoped, хранит hash идентификатора и возвращает одинаковый 404 для отсутствующей/чужой операции. Один ключ с изменённым peer/chat/type/offer получает 409. `delivery_secret`, SDP и ICE считать секретными транспортными данными: не сохранять в analytics и не выводить в логи.

## 7. Media

Текущий foreground upload:

```http
POST /api/files/upload
Content-Type: multipart/form-data
```

Поле формы — `file`. Код ограничивает размер/параллелизм, проверяет MIME/metadata, вызывает antivirus hook, регистрирует owner и выдаёт короткоживущий signed URL. Default retention для незаявленных media uploads установлен в 7 дней (`MEDIA_ORPHAN_RETENTION_SECONDS = 7 * 86400`), но это всё ещё требует staging-проверки cleanup/claim. Для стабильной media identity использовать `GET /api/media/documents/{document_id}` там, где сервер уже возвращает `document_id`; signed URL не является идентификатором.

Для восстанавливаемой загрузки реализован отдельный account-scoped протокол:

- `POST /api/files/resumable` с обязательным `Idempotency-Key`;
- `GET /api/files/resumable/lookup` с тем же ключом в header;
- `GET`, `PATCH`, `POST .../complete`, `DELETE` для `/api/files/resumable/{upload_id}`.

PATCH принимает `application/offset+octet-stream`, точный `Upload-Offset` и `Upload-Checksum: sha256 <base64>`. Повтор уже принятого chunk идемпотентен. Complete выполняет full-object SHA-256, antivirus hook, metadata/thumbnail pipeline и создаёт обычную owner-scoped запись `media_uploads`. Старый multipart `POST /api/files/upload` остаётся для малых foreground uploads и сам по себе не получил durable idempotency. Refresh существующего signed URL: `POST /api/files/media-url/refresh`. Download endpoint поддерживает signed URL и single byte range.

## 8. Ошибки и совместимость

Единый запрошенный envelope

```json
{"error":{"code":"stable_machine_code","retryable":false,"trace_id":"...","details":{}}}
```

пока не внедрён во всех маршрутах. Реальный backend всё ещё возвращает смесь:

- `{"detail":"human-readable text"}`;
- `{"detail":{"code":"machine_code", ...}}`;
- endpoint-specific typed response.

Native decoder должен быть совместим с этими формами, использовать HTTP status + известный machine code и сохранять `X-Nexus-Trace-Id` только для диагностики. Нельзя показывать сырой `detail` пользователю или считать неизвестный 4xx retryable. `426` означает `update_required`; `429` повторять только с учётом `Retry-After`, если он присутствует.

## 9. Security и release gates

- Не включать E2EE: backend transport/prekeys/ciphertext storage не заменяют независимый review, Android<->iPhone vectors и physical-device tests.
- Не включать remote rollout/kill switch: production signed manifest/HSM/key-rotation evidence отсутствуют.
- Не запускать Alembic из iOS-клиента и не применять handoff к production DB.
- Не передавать вместе с архивом `.env`, database dump, APNs `.p8`, Firebase service account, SMTP credentials, токены, signing/private keys, реальные логи, сообщения или пользовательские файлы.
- Перед интеграцией проверить SHA-256 архива, `MANIFEST.json`, свежий `openapi.json` и acceptance status.
- Git URL/commit, OCI digest, staging environment и device evidence можно считать заполненными только при наличии внешней подписанной записи; локальная копия их не доказывает.
