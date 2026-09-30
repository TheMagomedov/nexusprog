# Nexus iOS — запрос серверного handoff

Снимок: 2026-07-15  
Формат: контракты и обезличенные fixtures; исходники backend не требуются.

Не передавать в архиве или чате production-токены, SMTP/Firebase/APNs private
keys, `delivery_secret`, реальные SDP/ICE, дампы пользователей и `.env`.

Статус: handoff `NexusChat-iOS-backend-contract-20260715` получен. Его
authoritative production-контракты безопасного удаления аккаунта и 1:1-звонков
подключены в нативных adapters. Остальные пункты документа остаются запросом
недостающих контрактов или evidence; получение handoff не означает полной
backend/Flutter parity либо готовности к production rollout.

Точный delta-контракт после native reliability/security hardening, включая
уникальные acceptance IDs, negative cases и rollback criteria, находится в
[`NATIVE_SWIFT_BACKEND_DELTA_2026-08-10.md`](../backend/NATIVE_SWIFT_BACKEND_DELTA_2026-08-10.md).
Все server-side пункты в нём имеют статус `PROPOSED/UNVERIFIED` до подписанной
staging-приёмки.

Полный исполнимый план для backend/platform-разработчика — от PostgreSQL,
миграций, object storage и transactional outbox до REST, WebSocket, push,
звонков, CI/CD, observability, backup/DR и staging acceptance — находится в
[`BACKEND_IMPLEMENTATION_MASTER_PLAN_RU_2026-08-11.md`](../backend/BACKEND_IMPLEMENTATION_MASTER_PLAN_RU_2026-08-11.md).
Он также не является доказательством уже развёрнутого server runtime.

Отдельный signed remote rollout/kill-switch контракт, его trust boundary и
stop criteria описаны в
[`REMOTE_ROLLOUT_HANDOFF_2026-08-10.md`](../Security/REMOTE_ROLLOUT_HANDOFF_2026-08-10.md);
он имеет статус `PROPOSED/UNVERIFIED`, production key/endpoints ещё не получены.

## 1. Удаление аккаунта — контракт получен и подключён

Production-конфигурация iOS использует полученные 2026-07-15 paths и поля:

- `POST /users/me/account/deletion/request` с `confirmation: "DELETE"` для
  выдачи challenge и отправки шестизначного email-кода;
- `POST /users/me/account/deletion/confirm` с `challenge_id`,
  `confirmation: "DELETE"` и `code` для необратимого подтверждения.

Для production qualification по-прежнему нужны signed-device evidence и
sanitized negative fixtures для expiry, resend cooldown, `attempts_exhausted`,
rate limiting, timeout/race и повторного подтверждения. Также требуется серверное
evidence, что успешный terminal ответ означает завершённые анонимизацию, отзыв
сессий, push/VoIP-токенов и E2EE-устройств, с утверждёнными retention rules.

## 2. Main WebSocket

Нужны:

- canonical URL/subprotocol/auth и heartbeat;
- версия envelope и allowlist событий message/chat/read/reaction/edit/delete,
  session/device revocation;
- stable event ID, ordering scope/version, tombstone и duplicate rules;
- resume cursor/replay window/gap recovery;
- точная durable ACK boundary и формат ACK;
- 2–3 ordered/replayed/out-of-order fixture-последовательности на событие.

До этого iOS использует WS только как bounded invalidation hint и перечитывает
авторитетное состояние через REST.

## 3. Firebase/APNs

App target теперь содержит exact Firebase Apple SDK 12.14.0
(`FirebaseCore`/`FirebaseMessaging`) и native `GoogleService-Info.plist` для
`com.nexuscorp.chat`, поэтому FCM bridge входит в production build. От владельца
окружения всё ещё нужны подтверждение авторитетного Firebase project, API-key
restrictions и доказательство, что backend Admin SDK и APNs key/team/topic
относятся к тому же окружению. Нужен signed-device trace реального FCM token и
доставки. Нельзя подменять значения конфигурации или отправлять raw APNs device
token вместо FCM token.

Для каждого regular FCM data/notification payload, который должен открыть
экран или запустить background reconciliation, backend обязан передавать
канонические bounded-поля `account_id`, `event_id`, `event` и идентификатор
затронутой сущности (`chat_id`, при наличии `message_id`). `account_id` — это
ID аккаунта-получателя, а не отправителя. `user_id` намеренно не принимается
как owner: в существующих call/message payload он неоднозначен. Клиент ещё
читает legacy camelCase `accountId`/`eventId`, но новый backend contract должен
использовать snake_case. Без точного совпадения `account_id` с одновременно
активными AuthRoute и credential push не создаёт route и не запускает REST.
Silent push должен ставить APNs `content-available: 1`; push остаётся только
сигналом invalidation и не должен содержать plaintext, signed URL или ключи.

Старый обнаруженный `.p8` необходимо отозвать и заменить; новый APNs private
key, Firebase service-account и другие серверные credentials iOS-разработчику и
в репозиторий не передавать.

## 4. Threads, scheduling и расширенные сообщения

Нужны authoritative contracts и fixtures для:

- `/chats/{chat_id}/threads/{root_id}`: pagination, thread read cursor,
  follow/mute, edit/delete/tombstone и notifications;
- schedule/create/edit/cancel/send-now/skip/recurrence с occurrence ID,
  timezone/DST и idempotency;
- точные typed-send DTO и mutation/error/idempotency fixtures для contact,
  location/live-location, poll и checklist; текущий iOS умеет только строго
  декодировать и отображать эти документы;
- production fixtures и access/revision semantics для уже реализованных
  pin/forward, а также album и quote;
- media URL refresh, authenticated download/range/background resume.

Отдельно нужен отсутствующий в legacy-клиенте контракт папок чатов: list,
create, rename/edit, delete, reorder, add/remove chat, limits, default/system
folders, multi-device conflict/version и sanitized fixtures. До его получения
iOS не создаёт локальные несинхронизируемые папки. Для уже подтверждённых
hide/clear/delete нужны retention/legal-hold/tombstone semantics и правило
инвалидации локальной истории после `history/me` и `history/all`.

## 5. Группы, каналы и звонки

Базовые legacy-маршруты edit, leave/delete, invite list/create/revoke,
join-request approve/reject и member mutations уже представлены нативными
contract tests. Для production qualification нужны обезличенные positive/
negative fixtures, authoritative role/permission matrix, pagination и conflict/
version semantics. Отдельно отсутствуют точные owner-transfer, audit и
custom-permission downgrade/recovery contracts; их нельзя выводить из UI-ролей.

Handoff 20260715 для 1:1-звонков получен и подключён как клиентский контракт:
один authenticated signaling socket, REST answer с полным SDP, структурированные
ICE-кандидаты, `/setup` recovery и terminal teardown CallKit. Это не заменяет
signed Android↔iPhone runtime qualification.

Для group calls нужны выбранный RTC engine, create/join/leave/end signaling,
participant/device arbitration, TURN, reconnect/glare, moderation, group E2EE
decision и terminal events. Для 1:1 qualification нужны тестовые Android/iOS
аккаунты, signed iPhone build/provisioning и доступ к обезличенной записи звонка
с `status`, `accepted_at`, `answer_from_user_id` и фактом наличия answer SDP.
Также нужен contract для привязки каждого authenticated call REST-запроса к
неизменному account owner при переключении аккаунта, включая 401/403/409 race
fixtures. `native-delivered`/`native-reject` с delivery secret остаются
unauthenticated и не должны ошибочно наследовать bearer-account scope.

## 6. E2EE и одноразовые медиа

Нужны capability endpoint/flags, protocol version, device identity/rotation/
revocation/recovery, signed Android↔iOS golden vectors и независимое security
approval. Для view-once нужны атомарные claim/lease/view-start/consume/delete,
multi-device conflict и crash/offline/replay fixtures. До этого оба сценария
остаются недоступными и никогда не переходят в plaintext/обычный viewer.

## 7. Entitlements и privacy

Нужны entitlement/subscription authority, expiry/downgrade/offline semantics,
purchase/restore policy и region rules. Владелец backend/legal должен сверить
app-owned `PrivacyInfo.xcprivacy` с фактическим retention, processing purposes,
третьими сторонами и App Store privacy label; текущий manifest консервативно
декларирует только наблюдаемую app functionality и отсутствие tracking.

## Критерий приёмки handoff

Каждый контракт должен иметь версию, окружение, владельца, дату, OpenAPI или
эквивалентную схему, sanitized positive/negative fixtures, status/error matrix,
pagination/limits, authorization/role rules и idempotency/replay semantics.
Описание словами без точных полей и fixtures не включает production-функцию.
