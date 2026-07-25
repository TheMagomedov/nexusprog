# Источники контрактов

Документы собраны без изменения backend/Flutter. Ниже указаны исходные файлы и строки в рабочем дереве на момент экспорта (15.07.2026). Если backend изменился, сначала пересобрать `openapi.json`, затем сверить WebSocket/call/E2EE документы вручную — OpenAPI не описывает WebSocket.

## Backend (`C:\NexusChat\backend-master`)

### Public routing и app metadata

- `nginx/default.conf:95-146` — public `/health`, `/api/` proxy и root `/ws` upgrade routing.
- `nexus-api/app/main.py:81-126` — mobile build gate и `update_required` payload.
- `nexus-api/app/main.py:224-296` — FastAPI metadata, routers и docs/openapi exposure switch.
- `nexus-api/app/main.py:257-267` — обязательный mobile version middleware (`426`).
- `nexus-api/app/main.py:299-339` — health routes.

### Auth, sessions, client headers

- `nexus-api/app/api/auth.py:51-73` — send/verify/refresh/profile request models.
- `nexus-api/app/api/auth.py:304-358` — `/send-code`.
- `nexus-api/app/api/auth.py:476-632` — `/verify-code` и `/set-profile`, new/existing response variants.
- `nexus-api/app/api/auth.py:634-700` — rotating `/refresh-token` response.
- `nexus-api/app/api/users.py:203-212` — normal push и VoIP token request schemas.
- `nexus-api/app/api/users.py:860-1000` — register/unregister push and PushKit VoIP tokens.
- `nexus-api/app/api/users.py:1004-1099` — sessions list/revoke/revoke-others.
- `nexus-api/app/api/users.py:1853-1883` — logout/revoke current session.
- `nexus-api/app/auth.py` — Bearer access token/session validation and WebSocket auth helpers.

### REST data models/modules

- `nexus-api/app/schemas.py:11-55` — user and chat create/response models.
- `nexus-api/app/schemas.py:57-105` — normal message and file response models.
- `nexus-api/app/schemas.py:222-228` — call start request.
- `nexus-api/app/api/users.py:1101-2123` — profile, entitlements, privacy, search, deletion, block/report/status.
- `nexus-api/app/api/contacts.py:16-190` — contact sync/CRUD.
- `nexus-api/app/api/chats.py:57-61` — `/chats` router plus discovery/members/requests/business subrouters.
- `nexus-api/app/api/chats.py:519-947` — list/create/get/by-user; closed chat creation at `684-747`.
- `nexus-api/app/api/chat_members.py:88-323` — member sync events and member CRUD.
- `nexus-api/app/api/chat_discovery.py:51-616` — groups/channels search, join, invite codes and join requests.
- `nexus-api/app/api/chat_requests.py:98-247` — message requests.
- `nexus-api/app/api/messages.py:987-1203` — normal message send, stable `client_temp_id`, server echo.
- `nexus-api/app/api/messages.py:1318-1672` — forward/pin/edit/delete.
- `nexus-api/app/api/reactions.py:11-87` — reaction CRUD.
- `nexus-api/app/api/stories.py:712-1231` — stories REST and realtime events.
- `nexus-api/app/api/public_config.py:113-153` — public config/capabilities routes.

### Idempotency, main WebSocket and delivery

- `nexus-api/app/api/messages.py:422-516` — HTTP message idempotency helpers.
- `nexus-api/app/api/ws.py:41-43` — WebSocket router and seven-day message idempotency TTL.
- `nexus-api/app/api/ws.py:116-162` — `nexus.auth` subprotocol/token extraction and build payload.
- `nexus-api/app/api/ws.py:165-174` — optional server `event_id`/`server_ts` envelope.
- `nexus-api/app/api/ws.py:230-300` — client ack and `message_delivered` receipt.
- `nexus-api/app/api/ws.py:514-600` — heartbeat and offline queue flush semantics.
- `nexus-api/app/api/ws.py:914-973` — message event serialization.
- `nexus-api/app/api/ws.py:974-1078` — stable client temp id/idempotent lookup helpers.
- `nexus-api/app/api/ws.py:1081-1177` — `/ws`, auth/build validation, initial `connected`/`sync_required`.
- `nexus-api/app/api/ws.py:1178-2087` — actual client event handlers and server event names.
- `nexus-api/app/api/ws.py:2082-2129` — ping/unknown event/disconnect cleanup.

### Media

- `nexus-api/app/api/files.py:379-472` — avatar multipart contract/limits/response.
- `nexus-api/app/api/files.py:625-772` — media multipart contract, scanning/entitlement limits and response fields.
- `nexus-api/app/api/files.py:944-1020` — signed URL refresh and range-capable media delivery.
- `nexus-api/app/utils/media_urls.py:29-166` — canonical URL parsing, signing, expiry and attachment URL refresh behavior.
- `nginx/default.conf:165-183` — public avatar/media proxy routing.

### Calls, PushKit, WebRTC

- `nexus-api/app/api/calls.py:42-60` — call router and answer/ICE schemas.
- `nexus-api/app/api/calls.py:75-205` — ring TTL, terminal statuses, min call build and `nexus.auth` constant.
- `nexus-api/app/api/calls.py:312-325` — call signaling WebSocket auth subprotocol.
- `nexus-api/app/api/calls.py:360-390` — canonical `incoming_call` payload.
- `nexus-api/app/api/calls.py:419-500` — call build gate and canonical signaling event aliases.
- `nexus-api/app/api/calls.py:788-910` — authoritative call status update from signal.
- `nexus-api/app/api/calls.py:1439-1495` — ICE server endpoint.
- `nexus-api/app/api/calls.py:1727-1840` — group call token/LiveKit flow.
- `nexus-api/app/api/calls.py:2648-2818` — `/calls/signal` auth, heartbeat and forwarding.
- `nexus-api/app/api/calls.py:2823-3060` — `/calls/start`, incoming multi-transport delivery and `/ringing` data.
- `nexus-api/app/api/calls.py:3063-3433` — delivery ack, native delivery/reject, answer/reject/hangup/ICE REST transitions.
- `nexus-api/app/api/calls.py:3477-3547` — `/calls/{id}/setup` recovery snapshot.
- `nexus-api/app/services/apns_voip.py:22-213` — PushKit APNs topic, payload fields and delivery behavior.

### Closed chats, E2EE and reports

- `nexus-api/app/services/e2ee_chats.py:1-8` — E2EE chat types (`secret`, `closed`).
- `nexus-api/app/services/e2ee_protocol.py:17-154` — protocol name, exact recipient/fanout and commitment hashing rules.
- `nexus-api/app/e2ee_schemas.py:7-70` — bundle, envelope, ciphertext request/response schemas.
- `nexus-api/app/api/prekeys.py:45-124` — current session→E2EE device and closed chat authorization.
- `nexus-api/app/api/prekeys.py:173-420` — publish/current/reset/list/historical/claim prekey routes.
- `nexus-api/app/api/e2ee.py:207-415` — exact fanout validation, strict idempotency and `e2ee_envelope_available`.
- `nexus-api/app/api/e2ee.py:418-496` — current-device envelope history/fetch.
- `nexus-api/app/api/chats.py:64-83` — chat/message report request schemas.
- `nexus-api/app/api/chats.py:950-1293` — verified chat report disclosure.
- `nexus-api/app/api/chats.py:1296-1385` — report exactly one plaintext/E2EE message.

## Flutter reference client (`C:\NexusChat\nexus-chat-flutter-master\nexus_chat`)

- `lib/services/api_config.dart:1-55` — production REST/main WS/public web URLs and relative URL rules.
- `lib/services/api_client.dart:31-60` — HTTP timeouts/base URL.
- `lib/services/api_client.dart:104-217` — single-flight refresh and rotated token persistence.
- `lib/services/api_client.dart:226-305` — version/platform/Bearer headers and one retry after refresh.
- `lib/services/auth_service.dart:500-770` — send-code/verify-code/set-profile client shapes.
- `lib/services/auth_service.dart:1155-1210` — logout call and local cleanup flow.
- `lib/services/websocket_service.dart:250-320` — main WS query metadata and `nexus.auth` subprotocol.
- `lib/services/websocket_service.dart:440-560` — parsing, event aliases, heartbeat and `client_ack`.
- `lib/services/websocket_service.dart:609-631` — unlimited exponential reconnect with jitter.
- `lib/services/websocket_service.dart:850-1020` — durable outbox/idempotency keys.
- `lib/services/websocket_service.dart:1167-1255` — canonical client event payloads.
- `lib/services/call_service.dart:29-143` — monotonic server call status model.
- `lib/services/call_service.dart:584-620` — call signaling URL and auth subprotocol.
- `lib/services/call_service.dart:950-1207` — `/calls/{id}/setup` recovery and server status polling.
- `lib/services/call_service.dart:1450-1505` — start/answer HTTP transitions.
- `lib/services/call_service.dart:2327-2355` — local ring timer only triggers server reconciliation.
- `lib/services/chat_service.dart:763-793` — create `type=closed` 1:1 chat.
- `lib/services/e2ee_backend_adapter.dart:7-154` — exact vodozemac↔backend bundle/envelope mapping.
- `lib/services/e2ee_backend_adapter.dart:163-255` — ciphertext-only strict persisted request.
- `lib/services/e2ee_backend_adapter.dart:279-335` — inbound envelope expected metadata/decrypt mapping.
- `lib/services/e2ee_native_core_bridge_ffi.dart:12-127` — C ABI call/free boundary and current iOS fail-closed status.
- `lib/services/e2ee_ciphertext_outbox.dart:65-282` — crash-safe exact ciphertext retry.
- `lib/services/secret_chat_pipeline.dart:43-83` — capability/client/native-core send gate.
- `lib/services/secret_chat_pipeline.dart:287-910` — publish/claim/send/fetch/verify/report flow.
- `native/nexus_e2ee_core_v2/src/lib.rs:20-31` — ABI version/algorithm constants.
- `native/nexus_e2ee_core_v2/src/lib.rs:401-493` — content commitment/report disclosure verification.
- `native/nexus_e2ee_core_v2/src/lib.rs:771-810` — exported C functions.
- `native/nexus_e2ee_core_v2/include/nexus_e2ee.h:1-19` — public C header.
- `native/nexus_e2ee_core_v2/IOS_BUILD.md:1-52` — reproducible XCFramework build/verification.
- `docs/ios_e2ee_handoff/INTEROP_VECTORS.json` — cross-platform machine-readable vectors copied into this package.

## Как получен `openapi.json`

Экспорт выполнен локально из FastAPI app без запуска uvicorn/lifespan, без подключения к PostgreSQL/Redis и без сетевых запросов. Module-level `os.makedirs` был временно подменён только внутри export process, чтобы импорт не создавал `/uploads`:

```powershell
$env:EXPOSE_API_DOCS='true'
$env:APP_ENV='development'
$env:SENTRY_DSN=''
& 'C:\NexusChat\backend-master\.venv-dev\Scripts\python.exe' -c "import os,json,pathlib; os.makedirs=lambda *a,**k: None; from app.main import app; pathlib.Path(r'C:\NexusChat\ios-swift-backend-handoff\openapi.json').write_text(json.dumps(app.openapi(),ensure_ascii=False,indent=2)+chr(10),encoding='utf-8')"
```

FastAPI production route `/openapi.json` доступен только если backend запущен с `EXPOSE_API_DOCS=true`; исходный switch находится в `nexus-api/app/main.py:93` и `224-230`. В production включать docs только по отдельному решению владельца backend не требуется для iOS-разработки: этот пакет уже содержит snapshot.
