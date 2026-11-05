# Native iOS backend route catalog

Сверено с `app.main.app.openapi()` и WebSocket decorators: **2026-08-12**.

Это исторический обзор, не полный каталог дополнения 2026-10-23. Новые пути:
`/public/native-integration`, `/operations/status`, `/feed/*`, `/sync/snapshots*`.
Полные схемы и методы берите из свежего OpenAPI; границы реализации описаны в
[IOS_TZ_V2_IMPLEMENTATION_STATUS.md](IOS_TZ_V2_IMPLEMENTATION_STATUS.md).
AI-маршруты намеренно удалены по решению владельца и не подлежат восстановлению.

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
| POST | `/api/files/diagnostics/probe` | authenticated rate-limited write/read/hash/delete probe of actual media storage; no request body or stored `MediaUpload` |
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
| GET | `/api/health/ready` | Redis/PostgreSQL/schema readiness; schema mismatch даёт 503; AI удалён |
| GET | `/api/health` | совместимый readiness alias |

## Присутствуют, но требуют отдельной runtime-приёмки

OpenAPI также содержит chat folders, drafts, scheduled messages/posts, GIF library, stickers, stories, community topics/polls/events/publications, contacts, passkeys, business tools, E2EE transport и prekeys. Их не нужно изобретать повторно, но наличие route не означает, что native iOS может включить функцию без typed negative fixtures и staging/device acceptance.

## Resumable media uploads

Следующие маршруты присутствуют в `app.main.app.openapi()` и требуют аутентификацию владельца.

| Method | Public path | Назначение |
|---|---|---|
| POST | `/api/files/resumable` | Создать account-scoped session; `Idempotency-Key` обязателен |
| GET | `/api/files/resumable/lookup` | Найти session по `Idempotency-Key` header без ключа в URL |
| GET | `/api/files/resumable/{upload_id}` | Статус и точный `Upload-Offset` |
| PATCH | `/api/files/resumable/{upload_id}` | Chunk с `Upload-Offset` и `Upload-Checksum: sha256 <base64>` |
| POST | `/api/files/resumable/{upload_id}/complete` | Идемпотентные AV scan, metadata finalization и media receipt |
| DELETE | `/api/files/resumable/{upload_id}` | Идемпотентно прервать загрузку |

PATCH принимает только `application/offset+octet-stream`. Каждый chunk фиксируется точным offset и SHA-256 receipt; повтор того же chunk возвращает актуальный offset без повторного списания квоты и без двойной записи.

### Opaque E2EE resumable uploads

Protected media uses a separate fixed-shape contract. The server stores only
the uploader account fence, random blob/session identifiers, one padded
ciphertext bucket, opaque SHA-256 values, offsets and expiry timestamps. It
never receives a chat id, media kind, MIME type, file name, plaintext size or
hash, source selector, decryption key or bearer capability.

| Method | Public path | Purpose |
|---|---|---|
| POST | `/api/e2ee/media/resumable` | Create an owner-fenced opaque session with `Idempotency-Key` |
| GET | `/api/e2ee/media/resumable/lookup` | Recover the session after a lost create response |
| GET | `/api/e2ee/media/resumable/{upload_id}` | Read the authoritative ciphertext offset |
| PATCH | `/api/e2ee/media/resumable/{upload_id}` | Append one checksummed opaque chunk |
| POST | `/api/e2ee/media/resumable/{upload_id}/complete` | Verify the full padded hash and issue the owner-bound `eb2` receipt |
| DELETE | `/api/e2ee/media/resumable/{upload_id}` | Abort an incomplete opaque upload |

Completed ownership rows live through capability expiry. This prevents a
recipient from downloading an existing ciphertext, re-uploading the exact
bytes and laundering a new uploader capability under another account. Legacy
pre-ledger files remain readable by their signed bearer but fail closed for a
new ownership claim.

## Strict view-once photo/video

E2EE uses a separate server-blind vertical. `POST /api/e2ee/messages/view-once`
accepts the normal opaque envelope fan-out plus one exact v1 blind-blob upload
receipt. The route, rather than a plaintext request flag, selects one-shot
semantics. Optional `ttl_seconds` may be combined with one-shot delivery and
deletes the message at `created_at + ttl_seconds`. The backend stores only
`blob_id`, padded ciphertext bytes, SHA-256
and blob expiry; it stores no media kind, source label, MIME, key, URL or bearer
capability. Clients open with `POST /api/e2ee/messages/{message_id}/view-once/open`
and consume once with `GET /api/e2ee/media/view-once`, using header-only
capabilities. The legacy reusable `POST /api/e2ee/media/blob` returns `410` for
a blob after it is reserved by a view-once message.

All projections expose `view_once_state`: `null` for ordinary messages;
`available|opened|consumed|expired` for recipients; and
`sent|opened|consumed|expired` for senders. No state contains delivery material.
Standard view-once media is capped at configurable 32 MiB. Opaque E2EE media is
already stricter: exact padded buckets with a 26 MiB maximum.

`POST /api/messages/` принимает `view_once: true` только с одним account-owned
фото или видео в personal/group chat. `ttl_seconds` можно сочетать с view-once:
он абсолютно удаляет сообщение от `created_at`, а one-shot receipt по-прежнему
открывается только один раз. Диапазон standard TTL: `1...31536000` секунд.

| Method | Public path | Назначение |
|---|---|---|
| POST | `/api/messages/{message_id}/view-once/open` | Атомарно открыть receipt конкретного получателя; обязателен `Idempotency-Key` |
| GET | `/api/files/view-once` | Один раз отдать байты; capability передаётся только в `X-Nexus-View-Once-Token` |

Обычная история, поиск, chat preview и WebSocket не получают `url`, thumbnail или
имя файла для recipient. Повтор `open` с тем же idempotency key возвращает тот же
ещё действующий capability; другой key, истечение или consumption дают `410`.
Недоступный message/account/chat/member и чужой token сводятся к `404`. Delivery
не поддерживает range/reusable signed URL: клиент загружает файл один раз в
защищённый локальный buffer и воспроизводит его оттуда. Ответ имеет `no-store`.

Message TTL is fail-closed even while the cleanup worker is stopped. History,
message-by-id/window, search, E2EE envelope reads, chat previews, replies,
mutations and every message-backed media capability use the same active-row
predicate: a row is unavailable exactly at `created_at + ttl_seconds`.
Reusable media signatures issued through a TTL message are capped to the
remaining message lifetime and cannot be refreshed after expiry. The cleanup
transaction locks a bounded batch, repairs chat/topic last-message projections
and per-participant unread counts, stages a content-free durable
`message_deleted` journal/outbox event for every active participant, then
physically deletes the rows. Post-commit WebSocket delivery is only a latency
optimization; reconnect replay/outbox delivery is authoritative.

## One-shot E2EE recovery MOVE

Recovery artifacts and their AES/recovery keys never enter the API. A source
client generates a separate random 32-byte transfer capability, registers it
before presenting a ready kit, and puts that capability only in the local v3
QR/reference. PostgreSQL stores SHA-256(capability), owner/source session,
expiry and the eventual target/consumption timestamps; it stores no artifact,
artifact digest, recovery key, E2EE key or ciphertext contents.

| Method | Public path | Purpose |
|---|---|---|
| POST | `/api/e2ee/recovery/transfers` | Authenticated source registers the independent capability digest; fixed expiry is seven days |
| POST | `/api/e2ee/recovery/transfers/redeem` | Atomically row-lock, bind the authenticated target, revoke a different source, and consume once |

The exact same target session may retry after a lost response and receives
`already_redeemed`. Any other target gets `409`; an expired capability or an
inactive source gets `410`; an account mismatch is indistinguishable from
missing (`404`). Consumed/expired rows have bounded 30-day replay retention and
are then cleaned opportunistically. This is a safe MOVE, not simultaneous
multi-device cloning.

## Self-custodied E2EE disaster recovery v4

The long-lived v4 backup is separate from MOVE. The user keeps the encrypted
snapshot and an independent 256-bit recovery capability; the API never receives
the snapshot, its storage/decryption key, an account pickle or old ratchets.
Registration stores only a random salt, the capability verifier, public source
identity metadata and a monotonic recovery generation. It has no server expiry,
so a revoked, deleted or permanently lost source session/device is not required
for redemption.

| Method | Public path | Purpose |
|---|---|---|
| POST | `/api/e2ee/recovery/backups` | Authenticated source registers the salted capability verifier and its current public E2EE identity before the local kit is exposed |
| POST | `/api/e2ee/recovery/backups/redeem` | Authenticated same-account target submits only a fresh signed public candidate bundle and its deterministic hash; atomically binds once and revokes old E2EE/auth state |

The client first derives a pending account candidate locally. It preserves the
long-term Curve25519/Ed25519 identity but discards every old Olm session,
one-time key and fallback key, then generates 50 fresh one-time keys and a fresh
fallback key. Under row locks the server verifies the independent capability,
account fence, preserved identity, every public-key signature and bundle hash;
it then tombstones all old E2EE devices, deletes their prekeys, revokes every
other authenticated session, publishes exactly the target bundle and increments
the generation in one transaction. Only that committed response permits the
client to install its exact pending candidate.

The same target session may retry only with the same bundle hash after response
loss and receives `already_recovered`. A changed candidate or different target
gets `409`; another account gets the same `404` as a missing backup. Recovered
old sessions remain retired/read-only and are never used for outbound
encryption. The backup restores E2EE identity/access, but undelivered or locally
unavailable message history is not guaranteed.

## Другие не закрытые product contracts

Отдельной спецификации/приёмки всё ещё требуют: Bots/Mini Apps, Gifts, Wallet/Stars ledger, complete community owner transfer/avatar, expanded story privacy, authoritative active-call convergence и product-wide recurrence. Их отсутствие нельзя маскировать произвольным JSON, fake inventory или client-only success.
