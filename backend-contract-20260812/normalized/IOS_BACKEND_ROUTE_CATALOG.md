# Native iOS backend route catalog

Сверено с `app.main.app.openapi()` и WebSocket decorators: **2026-08-12**.

Публичный REST-префикс — `https://api.nexus-corp.ru/api`. Ниже пути приведены уже с `/api`; в сгенерированном OpenAPI они находятся без этого внешнего nginx-префикса. Почти все пользовательские маршруты требуют bearer access token, кроме auth/public/health операций, явно отмеченных OpenAPI.

## Auth

| Method | Public path | Назначение |
|---|---|---|
| POST | `/api/send-code` | создать OTP challenge |
| POST | `/api/verify-code` | подтвердить OTP, получить session/token result |
| POST | `/api/set-profile` | закончить первичное создание профиля |
| POST | `/api/refresh-token` | rotation refresh family |
| GET | `/api/users/me` | authoritative current account/profile |
| POST | `/api/users/logout` | revoke текущей сессии |

## Профиль, настройки и удаление аккаунта

| Method | Public path |
|---|---|
| GET, PATCH | `/api/users/me` |
| GET | `/api/users/me/qr` |
| GET | `/api/users/me/entitlements` |
| GET | `/api/billing/products` |
| GET, PUT | `/api/users/me/notification-settings` |
| GET, PUT | `/api/users/me/privacy` |
| GET, PUT | `/api/users/me/app-lock` |
| POST | `/api/users/me/app-lock/verify` |
| POST | `/api/users/me/app-lock/disable` |
| GET | `/api/users/me/sessions` |
| DELETE | `/api/users/me/sessions/{session_id}` |
| POST | `/api/users/me/sessions/revoke-others` |
| GET | `/api/users/me/profile-photos` |
| POST | `/api/users/me/profile-photos/{photo_id}/current` |
| DELETE | `/api/users/me/profile-photos/{photo_id}` |
| POST | `/api/users/me/account/deletion/request` |
| POST | `/api/users/me/account/deletion/confirm` |

Legacy `DELETE /api/users/me/account` существует, но authoritative irreversible iOS flow должен использовать request + confirm.

## Чаты

| Method | Public path |
|---|---|
| GET, POST | `/api/chats/` |
| GET, PATCH, DELETE | `/api/chats/{chat_id}` |
| GET | `/api/chats/by-user/{peer_id}` |
| POST | `/api/chats/{chat_id}/read` |
| POST | `/api/chats/{chat_id}/unread` |
| PATCH | `/api/chats/{chat_id}/notifications` |
| DELETE | `/api/chats/{chat_id}/history/me` |
| DELETE | `/api/chats/{chat_id}/history/all` |
| GET, POST | `/api/chats/{chat_id}/members` |
| PATCH, DELETE | `/api/chats/{chat_id}/members/{user_id}` |
| POST | `/api/chats/{chat_id}/join` |
| GET | `/api/chats/{chat_id}/join-requests` |
| POST | `/api/chats/{chat_id}/join-requests/{user_id}` |
| GET, POST | `/api/chats/{chat_id}/invites` |
| DELETE | `/api/chats/{chat_id}/invites/{code}` |

## Сообщения и reactions

| Method | Public path |
|---|---|
| GET, POST | `/api/messages/` |
| GET | `/api/messages/{chat_id}` |
| PATCH, DELETE | `/api/messages/{message_id}` |
| GET | `/api/messages/by-client-temp-id?chat_id=...&client_temp_id=...` |
| GET | `/api/messages/search` |
| GET | `/api/messages/window/{message_id}` |
| GET | `/api/messages/locate/{message_id}` |
| POST | `/api/messages/{message_id}/forward` |
| POST, DELETE | `/api/messages/{message_id}/pin` |
| GET | `/api/messages/{message_id}/edit-history` |
| POST | `/api/messages/{message_id}/view` |
| POST, DELETE | `/api/reactions/{message_id}` |

## Media: существующие маршруты

| Method | Public path | Статус |
|---|---|---|
| POST | `/api/files/upload` | foreground multipart upload, field `file` |
| POST | `/api/files/avatar` | profile avatar upload |
| POST | `/api/files/media-url/refresh` | обновить short-lived signed URL |
| GET | `/api/files/media/{filename}` | signed download; query signature/expiry |
| HEAD | `/api/files/media/{filename}` | source route существует, но HEAD может не отображаться в обычной OpenAPI paths-выборке |
| GET | `/api/media/documents/{document_id}` | stable document metadata/capability after auth |

## Realtime

| Transport | Public path | Назначение |
|---|---|---|
| WebSocket | `/api/ws` и `/api/ws/` | main realtime v2: cursor/replay/ACK/reset |
| GET | `/api/ws/operation-status?operation_id=...` | восстановить durable client operation result |
| WebSocket | `/api/calls/signal` | call signaling |

Для обоих WebSocket новый iOS использует subprotocol `nexus.auth` + access token. Query `token=` — legacy fallback, не использовать в новом коде.

## Push

| Method | Public path |
|---|---|
| POST, DELETE | `/api/users/me/push-token` |
| POST, DELETE | `/api/users/me/voip-token` |

Регистрация токенов существует, но текущий payload-контракт ещё не принят для
native iOS/E2EE: message push может включать plaintext title/body/sender/preview,
а VoIP push — `delivery_secret`. Это отмечено как `OPEN` в acceptance matrix;
новый клиент не должен включать capability только по наличию этих routes.

## Звонки

| Method | Public path |
|---|---|
| POST | `/api/calls/start` |
| GET | `/api/calls/operations/{client_operation_id}` |
| GET | `/api/calls/ice-servers` |
| GET | `/api/calls/ringing` |
| GET | `/api/calls/{call_id}/setup` |
| POST | `/api/calls/{call_id}/delivered` |
| POST | `/api/calls/{call_id}/native-delivered` |
| POST | `/api/calls/{call_id}/answer` |
| POST | `/api/calls/{call_id}/ice` |
| POST | `/api/calls/{call_id}/reject` |
| POST | `/api/calls/{call_id}/native-reject` |
| POST | `/api/calls/{call_id}/hangup` |
| GET, DELETE | `/api/calls/history` |
| DELETE | `/api/calls/history/{call_id}` |

Debug routes не являются iOS production contract и намеренно не перечислены как клиентские.

## System

| Method | Public path | Назначение |
|---|---|---|
| GET | `/api/health/live` | process liveness через внешний `/api` proxy |
| GET | `/api/health/ready` | Redis/PostgreSQL/schema/message-AI readiness; schema mismatch даёт 503 |
| GET | `/api/health` | совместимый readiness alias |

## Присутствуют, но требуют отдельной runtime-приёмки

OpenAPI также содержит chat folders, drafts, scheduled messages/posts, GIF library, stickers, stories, community topics/polls/events/publications, contacts, passkeys, business tools, E2EE transport и prekeys. Их не нужно изобретать повторно, но наличие route не означает, что native iOS может включить функцию без typed negative fixtures и staging/device acceptance.

## Запрошенные, но отсутствующие media routes

Следующих routes нет в текущем `app.main.app.openapi()` и decorators:

| Proposed method | Proposed public path | Требуемое назначение |
|---|---|---|
| GET | `/api/files/uploads/by-idempotency-key/{key}` | account-scoped status/receipt: `unclaimed`, `claimed`, `expired`, `rejected` |
| POST | `/api/files/uploads` | создать resumable upload |
| GET | `/api/files/uploads/{upload_id}` | status и exact expected offset |
| PATCH | `/api/files/uploads/{upload_id}` | записать chunk с exact `Upload-Offset` и checksum |
| POST | `/api/files/uploads/{upload_id}/complete` | idempotent finalize |
| DELETE | `/api/files/uploads/{upload_id}` | idempotent abort |

До появления этих routes они считаются `OPEN`, а не скрытыми или готовыми API. Клиент не должен обращаться к ним, включать resumable capability или считать `Idempotency-Key` у текущего `/files/upload` подтверждённым сервером.

## Другие не закрытые product contracts

Отдельной спецификации/приёмки всё ещё требуют: Bots/Mini Apps, Gifts, Wallet/Stars ledger, protected/view-once media, complete community owner transfer/avatar, expanded story privacy, authoritative active-call convergence и product-wide recurrence. Их отсутствие нельзя маскировать произвольным JSON, fake inventory или client-only success.
