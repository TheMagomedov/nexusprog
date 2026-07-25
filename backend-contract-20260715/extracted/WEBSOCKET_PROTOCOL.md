# NexusChat WebSocket protocol

В NexusChat два разных WebSocket. Не объединять их в один URL и не считать их единственным источником состояния.

## 1. Основной realtime WebSocket

URL:

```text
wss://api.nexus-corp.ru/ws/?build=<CFBundleVersion>&version=<CFBundleShortVersionString>&platform=ios
```

### Авторизация

Предпочтительный способ — subprotocol list:

```text
Sec-WebSocket-Protocol: nexus.auth, <access-token>
```

Backend выбирает negotiated subprotocol `nexus.auth`, а второй элемент использует как access token. Legacy `?token=...` поддержан сервером, но для iOS не рекомендуется: URL попадает в diagnostics/history легче заголовка. Никогда не логировать request headers/subprotocol array целиком.

Если build ниже server minimum, сервер отправляет `error` с `detail.code=update_required` и закрывает socket кодом `4006`. Ошибка auth/revoked session — `4001`.

### Начало сессии

Сервер сначала может выгрузить durable offline events, и только затем отправляет:

```json
{"event":"connected","user_id":"...","display_name":"..."}
```

```json
{
  "event":"sync_required",
  "reason":"connected",
  "scope":["profile","chats","unread","sessions","settings"],
  "event_id":"optional-uuid",
  "server_ts":"optional-iso8601"
}
```

Поэтому parser обязан принимать valid события до `connected`. После `sync_required` выполнить REST reconciliation соответствующих scope; WebSocket delta не заменяет локальную БД и REST snapshot.

### Server envelope и acknowledgement

Большинство событий, проходящих через realtime delivery/queue, имеют:

```json
{
  "event":"message",
  "event_id":"server-delivery-uuid",
  "server_ts":"2026-07-15T12:34:56.000000+00:00",
  "...":"event-specific fields"
}
```

`event_id` и `server_ts` optional: некоторые direct replies (`connected`, `message_sent`, `pong`, часть call events) могут их не иметь.

На каждое полученное непустое `event_id`, кроме `client_ack`/`pong`, клиент отправляет:

```json
{
  "event":"client_ack",
  "event_id":"server-delivery-uuid",
  "source_event":"message"
}
```

Для incoming `message` этот ack позволяет серверу послать отправителю `message_delivered`.

Важно: `client_ack` сейчас не является persistent replay cursor. Offline queue снимает элемент при успешной записи в socket, а reconnect всегда дополняется `sync_required`. Поэтому после разрыва нельзя полагаться на WS replay — надо сверять REST/локальную БД.

### Heartbeat

Сервер примерно каждые 25 секунд отправляет:

```json
{"event":"ping","ts":"..."}
```

Ответить:

```json
{"event":"pong","ts":"..."}
```

Клиент также может отправлять `{"event":"ping"}` и получает `pong`. Использовать WebSocket-level ping можно дополнительно, но application ping/pong всё равно поддержать.

### Reconnect

- retry без фиксированного лимита, пока пользователь авторизован и сеть доступна;
- exponential backoff с jitter: ориентир 3, 6, 12, 24, 48, затем до 60 секунд;
- foreground/network-restored может сбросить delay;
- перед connect/после `4001` выполнить single-flight refresh, если access token истёк;
- при `4006` reconnect loop остановить до обновления app;
- после connect дождаться/обработать `sync_required`, затем flush durable outbox;
- typing/presence не хранить durable; message/mutations хранить до application ack/REST reconciliation.

### Client → server events

Canonical names и минимальные поля:

| Event | Поля | Подтверждение/ответ |
|---|---|---|
| `message` | `chat_id`, `text`, optional `reply_to`, stable `client_temp_id`/`temp_id` | `message_sent` с server `id` и тем же temp id |
| `message_edit` | `message_id`, `text` | broadcast `message_edited` |
| `message_delete` | `message_id`, `chat_id`, `for: me|all` | `message_deleted` |
| `typing` | `chat_id`, `is_typing` | ephemeral `typing` peer event |
| `read` | `chat_id`, `message_id` | filtered `read`/`chat_read` |
| `reaction` | `message_id`, `chat_id`, `emoji`, `remove` и/или `action:add|remove` | `reaction_update` |
| `forward` | `message_id`, `to_chat_id` | new `message`/`message_sent` |
| `message_pin` | `message_id`, `chat_id` | `message_pinned` |
| `message_unpin` | `message_id`, `chat_id` | `message_unpinned` |
| `get_online_status` | `user_id` | `online_status` |
| `client_ack` | `event_id`, optional `source_event` | без отдельного ответа |
| `ping` | optional `ts` | `pong` |
| `pong` | optional `ts` | без ответа |

`message` через main WS принимает только plaintext chats. Для `closed`/`secret` backend возвращает error; использовать `/e2ee/messages`.

Пример durable send:

```json
{
  "event":"message",
  "chat_id":"chat-uuid",
  "text":"Привет",
  "client_temp_id":"0190-stable-operation-id",
  "temp_id":"0190-stable-operation-id"
}
```

Убирать из outbox только после:

```json
{
  "event":"message_sent",
  "id":"server-message-uuid",
  "chat_id":"chat-uuid",
  "client_temp_id":"0190-stable-operation-id",
  "temp_id":"0190-stable-operation-id",
  "is_mine":true
}
```

### Server → client events

Список canonical event names, которые реально создаются backend/используются текущим клиентом:

System/session:

- `connected`
- `sync_required`
- `ping`, `pong`
- `error`
- `session_revoked`
- `kicked` (compatibility event; current backend keeps sessions independently)

Messages/chat state:

- `message`, `message_sent`, `message_delivered`
- `message_edited`, `message_deleted`
- `message_pinned`, `message_unpinned`
- `reaction_update`
- `typing`
- `read`, `chat_read`
- `chat_created`, `chat_updated`, `chat_archived`, `chat_pinned`, `chat_hidden`, `chat_locked`
- `chat_unread`, `chat_settings_updated`
- `member_added`, `member_updated`, `member_removed`

User/story/E2EE:

- `user_updated`
- `online_status`
- `story_created`, `story_deleted`, `story_reacted`, `story_reaction_deleted`, `story_replied`
- `e2ee_envelope_available` — wake hint, затем REST fetch `/e2ee/messages...`

Calls may also be mirrored to main WS for reliability:

- `incoming_call`
- `answer`, `ice`, `reject`, `hangup`
- `call_handled_elsewhere`
- `group_call_started`

Unknown event нельзя считать fatal. Сохранить metrics по имени без payload и инициировать scoped REST sync, если событие содержит `scope`.

### Error event

String:

```json
{"event":"error","detail":"Message not found"}
```

Structured:

```json
{
  "event":"error",
  "detail":{
    "code":"update_required",
    "client_build":70,
    "min_build":71,
    "update_url":"https://..."
  }
}
```

`detail` декодировать как arbitrary JSON value.

## 2. Call/WebRTC signaling WebSocket

URL:

```text
wss://api.nexus-corp.ru/api/calls/signal?build=<CFBundleVersion>&version=<CFBundleShortVersionString>
```

Auth subprotocol тот же: `["nexus.auth", accessToken]`. Этот socket поддерживает несколько user sessions одновременно и не заменяет основной WS.

Canonical client/server signaling events:

| Event | Поля |
|---|---|
| `offer` | `call_id`, `to`, `sdp`, `type:"offer"` |
| `answer` | `call_id`, `to`, `sdp`, `type:"answer"`, optional `renegotiate`/`ice_restart` |
| `ice` | `call_id`, `to`, `candidate` object |
| `camera_state` | `call_id`, `to`, camera state fields |
| `reject` | `call_id`, `to` |
| `hangup` | `call_id`, `to` |
| `ping`, `pong` | optional `ts` |

Backend всегда переписывает outbound `from` на authenticated user id. Никогда не доверять client-provided `from`.

Server может отправить:

- `incoming_call` с `call_id`, caller fields, `call_type`, timestamps и optional offer;
- `offer`, `answer`, `ice`, `camera_state`, `reject`, `hangup`;
- `call_handled_elsewhere` для другой session того же пользователя;
- `session_revoked`, `error`, `ping`, `pong`;
- compatibility `user_unavailable` может быть обработан клиентом, но server-authoritative status всё равно fetch через REST.

Call signaling socket не использует `event_id/client_ack`. Потеря кадра восстанавливается через:

- `GET /calls/ringing`;
- `GET /calls/{call_id}/setup`;
- server-authoritative POST actions `/answer`, `/reject`, `/hangup`, `/ice`.

Нельзя менять UI на `active/completed/...` только по локальному WebRTC callback. Сначала применить server REST response или затем reconcile `setup`.

## 3. Дедупликация и порядок

- Main WS delivery dedupe: `event_id` для transport frame и entity id/version для state.
- Messages: server message `id`; optimistic row связывается по `client_temp_id`.
- Calls: только `call_id`; один reducer получает PushKit + main WS + signal WS + REST.
- E2EE: `message_id`/`envelope_id`, verify gate и durable processed cursor после ratchet persistence.
- Events могут приходить повторно и не строго по времени между разными sockets/sessions.
- Terminal server state всегда выигрывает у `initiated`/локального timer.
