# NexusChat WebSocket protocol v2

Контракт соответствует backend Alembic head `0050_media_documents`. Протокол
v2 добавляет durable server-event
journal, cursor/sequence, replay и idempotent client operations. Он совместим
со старыми клиентами, но native iOS обязан использовать v2.

## 1. Основной WebSocket

URL: `wss://api.nexus-corp.ru/ws/`.

Query parameters:

| Параметр | Значение |
|---|---|
| `build` | целое `CFBundleVersion` |
| `version` | `CFBundleShortVersionString` |
| `platform` | `ios` |
| `cursor` | optional, последний атомарно применённый server cursor, `>=0` |
| `token` | access token, если не используется subprotocol auth |

Предпочтительный auth transport — согласованный WebSocket subprotocol
`nexus.auth` и access token. Query token поддерживается backend, но URL чаще
попадает в инфраструктурные логи. При revoked session сервер отправляет
`session_revoked` и закрывает соединение кодом `4001`. Старый build может быть
закрыт кодом `4006` после `detail.code=update_required`.

Одна server auth session (`sid`) допускает один основной socket. Новый socket
с тем же `sid` вытесняет старый кодом `4002`; iPhone, Web и Android должны иметь
разные device sessions.

### Handshake

Первое служебное событие:

```json
{
  "event": "connected",
  "user_id": "uuid",
  "display_name": "string",
  "protocol_version": 2,
  "capabilities": ["operation_ack", "event_cursor", "replay"],
  "cursor": 1200,
  "resume_from": 1180
}
```

После него сервер отдаёт replay, `replay_complete`, legacy queue/ringing data и
`sync_required`. Не считать `connected` окончанием синхронизации.
`connected.cursor` — latest server cursor, а не подтверждение локального
применения; сохранять его как applied cursor запрещено.

Если query cursor отсутствует, backend использует сохранённый cursor этой
server session. Для совершенно новой session стартовой точкой является текущий
latest cursor: полная старая история через WS не replay-ится, её загружает REST.

## 2. Server-event journal, cursor и ACK

Durable server event содержит:

- `event` — тип;
- `event_id` — стабильный идентификатор доставки;
- `trace_id` — privacy-safe correlation ID;
- `cursor` и `sequence` — одинаковый монотонно растущий порядок для этого
  пользователя;
- event-specific payload.

`server_ts` может присутствовать, но не является обязательным transport field.

Числа cursor могут иметь пропуски; важен порядок, а не арифметическая
непрерывность. Dedup выполняется по `event_id`. Событие сначала атомарно
применяется к локальной БД вместе с новым cursor, и только после commit
отправляется ACK.

Использовать ACK protocol v2:

```json
{
  "event": "event_ack",
  "event_id": "server-event-id",
  "cursor": 1201
}
```

`sequence` принимается как alias cursor. Legacy `client_ack` также
поддерживается. Для входящего `message` при валидном `event_id` сервер создаёт
отправителю delivery receipt до продвижения cursor.

ACK cumulative для server session. Нельзя ACK более новый cursor, пока все
предыдущие полученные события не применены или не были безопасно dedup-нуты.

Ephemeral события не получают durable replay. К ним относятся heartbeat,
typing, presence/online status и call invitation/signaling. Звонки
восстанавливаются отдельными `/calls/ringing` и `/calls/{call_id}/setup`.

## 3. Replay после реконнекта

Клиент хранит cursor рядом с локальными данными, к которым он относится.
Reconnect передаёт его query-параметром или после подключения:

```json
{"event":"resume","cursor":1201}
```

Replay events идут по возрастанию и имеют `replayed=true`. Страница завершается:

```json
{
  "event": "replay_complete",
  "from_cursor": 1201,
  "next_cursor": 1701,
  "latest_cursor": 2450,
  "has_more": true,
  "reset_required": false
}
```

Если `has_more=true`, применить и ACK страницу, затем отправить новый `resume`
с `next_cursor`. Повторять до `has_more=false`. Текущий server default:
retention `14` дней и page limit `2000`, configurable cap `10000`; это
настройки сервера, а не клиентские константы.

Если cursor слишком старый или оказался впереди server:

```json
{
  "event": "replay_reset_required",
  "reason": "cursor_outside_retention_window",
  "requested_cursor": 100,
  "oldest_cursor": 900,
  "latest_cursor": 1200,
  "scope": ["profile", "chats", "messages", "unread", "settings", "stickers", "gifs"]
}
```

Вторая причина: `cursor_ahead_of_server`. После reset сервер ещё может прислать
retained suffix, затем `replay_complete`; дополнительных страниц он не ожидает.
Нельзя молча присвоить latest: дождаться completion, выполнить полную REST
reconciliation указанного scope, транзакционно перестроить cache и согласовать
cursor. Pending local outbox не удалять.

`sync_required` после подключения является дополнительным reconciliation hint,
а не заменой replay. Обрабатывать scope и обновлять REST state без удаления
неподтверждённого local outbox.

Текущие `sync_required` и reset scope additive включают `stickers`/`gifs`.
Клиент всё равно должен терпимо относиться к незнакомым будущим scope values.

### Изменения GIF- и sticker-библиотек

Изменения recent/favorites/installed/order доставляются всем активным сессиям
пользователя как обычные durable server events и потому имеют `event_id`,
`trace_id`, `cursor`, `sequence` и replay-семантику:

```json
{
  "event": "gif_library_changed",
  "library": "gifs",
  "revision": 13,
  "event_id": "server-event-id",
  "cursor": 1202,
  "sequence": 1202
}
```

Для стикеров используются `event=sticker_library_changed` и
`library=stickers`. `revision` — hint о новой нижней границе версии, а не patch.
Содержимое event нельзя накладывать на библиотеку как готовый snapshot.

При получении события iOS в одной local transaction:

1. dedup-ит `event_id`;
2. помечает соответствующую библиотеку как требующую reconciliation;
3. сохраняет cursor;
4. после commit отправляет `event_ack`.

Затем клиент вызывает `GET /gifs/sync?chat_id=...` или `GET /stickers/sync`
со своим последним hash и `If-None-Match`. Ответ `304` означает, что snapshot не
изменился; ответ `200` атомарно заменяет локальный snapshot. HTTP-ошибка не
должна блокировать ACK/cursor: сохранённый флаг reconciliation остаётся pending
и повторяется после восстановления сети. Signed media URLs в hash не входят и
при необходимости обновляются через `GET /media/documents/{document_id}`.

`gif_library_changed` не содержит `chat_id`, хотя `/gifs/sync` требует контекст
доступного non-E2EE чата. Клиент хранит подходящий chat ID; если его пока нет,
оставляет reconciliation pending до появления такого чата.

Примеры: `fixtures/ws_library_events.json`, `fixtures/gif_sync_response.json` и
`fixtures/sticker_sync_response.json`.

## 4. Durable client operations

Операции, для которых backend ведёт idempotency journal:

| `event` | Назначение |
|---|---|
| `message` | новое сообщение |
| `message_edit` | правка |
| `message_delete` | удаление |
| `read` | позиция прочтения |
| `reaction` | реакция |
| `forward` | пересылка |
| `message_pin` | закрепление |
| `message_unpin` | открепление |

Каждой mutation назначается стабильный `operation_id` до первой отправки.
Допустим alias `idempotency_key`; длина не более 128. Для `message` backend
может использовать `client_temp_id`/`temp_id`, но iOS должен передавать явный
`operation_id`, равный стабильному local outbox ID.

Один `operation_id` навсегда привязан к operation type и каноническому payload.
Нельзя создавать новый ID на reconnect и нельзя повторно использовать старый ID
для изменённого payload.

Ответ:

```json
{
  "event": "operation_ack",
  "operation": "message_edit",
  "operation_id": "stable-local-id",
  "idempotency_key": "stable-local-id",
  "status": "accepted",
  "retryable": false,
  "server_ts": "RFC3339 timestamp",
  "trace_id": "privacy-safe-correlation-id",
  "result": {},
  "server_event_cursor": 1300
}
```

Статусы:

| Status | Семантика |
|---|---|
| `accepted` | операция выполнена; удалить local outbox после сохранения result |
| `duplicate` | операция уже была выполнена; считать успехом и применить result |
| `rejected`, `retryable=false` | окончательная ошибка; показать retry/edit flow согласно error |
| `rejected`, `retryable=true` | временно/ещё обрабатывается; оставить outbox и повторить с тем же ID |

Специальные errors:

- `operation_is_still_processing` — повторить позже с тем же ID;
- `operation_id_reused_with_different_payload` — fatal client/outbox conflict,
  не генерировать новый ID автоматически;
- event-specific validation/permission errors — использовать `error` и `result`.

Если соединение оборвалось после отправки operation, но до ACK, состояние можно
проверить авторизованным `GET /ws/operation-status?operation_id=...`. `404`
означает, что журнал этой операции не найден; `accepted`/`rejected` содержит
тот же объект `ack`, который отправляется по WS. Endpoint отвечает с
`Cache-Control: private, no-store`.

`server_event_cursor` — диагностическая граница на момент ACK, а не разрешение
пропустить ещё не применённые server events.

### Outbox state machine

1. В одной local DB transaction сохранить payload, operation ID и UI-state
   `queued`.
2. Отправить по открытому WS.
3. На timeout/disconnect оставить запись.
4. На reconnect сначала восстановить server events, затем повторить pending
   operations с теми же IDs.
5. На `accepted`/`duplicate` транзакционно применить result и удалить/закрыть
   запись outbox.
6. На non-retryable rejection сохранить ошибку для действия пользователя.

Факт успешного `send` в WebSocket означает только запись байтов в транспорт.
Удалять mutation из outbox до `operation_ack` запрещено.

GIF/стикер не отправляются через WS text-message operation: используется
`POST /messages/` с `gif_token` либо `sticker_id` и стабильным
`client_temp_id`. Их HTTP idempotency подтверждается message result/events, а
не отдельным `operation_ack`.

## 5. Heartbeat и backoff

Сервер примерно каждые 25 секунд отправляет JSON `ping`, но ответа не ждёт.
Не отправлять unsolicited JSON `pong`: входящий `pong` не является допустимой
операцией. Клиентский `ping` поддерживается и получает `pong`. При отсутствии
транспорта соединение закрывается и восстанавливается.

Reconnect использовать с exponential backoff + jitter без лимита в 20 попыток.
Остановка допустима только при logout/revoked session, mandatory update или
явной terminal policy. После возврата сети reconnect запускается немедленно.

## 6. Call signaling WebSocket

URL: `wss://api.nexus-corp.ru/api/calls/signal`.

Auth/build правила совпадают с основным WS. Допустимые client events:
`offer`, `answer`, `ice`, `camera_state`, `reject`, `hangup`, `ping`, `pong`.
События требуют `call_id`; state-changing peer events требуют `to`.

Сервер проверяет actor, peer и текущую фазу, затем добавляет authoritative
`status`, `call_status`, `terminal`. Если переход неприменим, участник получает
`call_state` с `reason=signal_not_applied`; посторонний —
`error detail=forbidden_call_signal`.

Этот socket не использует operation journal/cursor/replay. После потери связи:

1. переподключить signaling WS;
2. запросить `GET /calls/ringing`;
3. для известного call запросить `GET /calls/{call_id}/setup`;
4. свести все push/WS/REST результаты по `call_id` в один reducer;
5. terminal server status всегда побеждает локальный timer/UI.

## 7. Обязательные проверки клиента

- process restart между local commit и ACK не создаёт дубль;
- duplicate `event_id` не применяется дважды;
- duplicate operation с тем же payload завершается как success;
- тот же operation ID с другим payload блокируется как fatal conflict;
- replay с несколькими страницами не теряет события;
- `gif_library_changed` и `sticker_library_changed` переживают offline/replay,
  а локальный snapshot обновляется через hash/ETag sync без дублирования;
- retention reset выполняет REST rebuild и сохраняет pending outbox;
- новые входящие не меняют scroll position, если пользователь читает историю;
- read operation создаётся только для реально видимого сообщения;
- revoked session прекращает reconnect до новой авторизации;
- call terminal state одинаков на iPhone, Android и Web после реконнекта.
