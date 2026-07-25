# Backend API inventory

Дата аудита: 2026-07-18. Аудит read-only: Swift-код и backend не изменялись.

## Источники

- `backend-contract-20260715/normalized/openapi.json`: экспорт текущего FastAPI, 147 paths, снимок 2026-07-15.
- `backend-contract-20260715/normalized/WEBSOCKET_PROTOCOL.md`: два WebSocket и их события.
- `backend-contract-20260715/normalized/README_RU.md`: handoff, media/call/E2EE правила.
- Production adapters в `Sources/` и их tests.

`EXISTS_AND_VERIFIED` означает совпадение Swift route/model с OpenAPI или handoff. Это статическая проверка контракта, не результат live smoke test.

## Environment и transport

| Область | Реализация | Статус |
|---|---|---|
| REST | `https://api.nexus-corp.ru/api` | EXISTS_AND_VERIFIED |
| Media origin | `https://api.nexus-corp.ru`; server-relative URL считается opaque | EXISTS_AND_VERIFIED |
| Main realtime | `wss://api.nexus-corp.ru/ws/` | EXISTS_AND_VERIFIED |
| Call signaling | `wss://api.nexus-corp.ru/api/calls/signal` | EXISTS_AND_VERIFIED |
| Staging/dev URL | В репозитории отдельный environment не найден | UNKNOWN |
| HTTP metadata | app version/build/platform headers, Bearer auth | EXISTS_AND_VERIFIED |
| Error mapping | 401/403/404/409/429 и общий server/transport mapping | EXISTS_BUT_INCOMPLETE |

## Модули

| Capability | Swift production adapter | Статус |
|---|---|---|
| Email auth, registration, refresh, logout | `LiveAuthRemoteAPI`, `LiveAPIClient` | EXISTS_AND_VERIFIED |
| Push/VoIP registration | `LivePushTokenRemoteAPI`, call runtime | EXISTS_AND_VERIFIED |
| Chat list and personal chat | `RemoteChatListDataSource`, `LivePersonalChatService` | EXISTS_AND_VERIFIED |
| Messages, reactions, search, forward, pin | `LiveMessagingRemoteAPI` | EXISTS_AND_VERIFIED |
| Generic upload and signed media refresh/download | messaging/profile/story adapters | EXISTS_BUT_INCOMPLETE |
| Contacts, groups, channels, invites, members | `LiveNexusCommunitiesAPI` | EXISTS_AND_VERIFIED |
| Stories create/view/react/reply/delete | `LiveNexusStoriesAPI` | EXISTS_AND_VERIFIED |
| Profile, privacy, devices, app lock | `LiveProfileRemoteAPI` | EXISTS_AND_VERIFIED |
| Notification settings and account deletion | NexusSettings live adapters | EXISTS_AND_VERIFIED |
| 1:1 calls, CallKit recovery, signaling | NexusCalls live adapters | EXISTS_AND_VERIFIED |
| E2EE transport routes | `LiveE2EEBackendAPI` | EXISTS_AND_VERIFIED |
| E2EE production release | `clientBuildReady == false` until device interop matrix | EXISTS_BUT_INCOMPLETE |
| QR login, 2FA, group calls, story archive/viewers | Backend routes exist; no complete Swift integration found | EXISTS_BUT_INCOMPLETE |

## Конфиденциальность

Ни один token, delivery secret, SDP, ICE candidate, signed URL или E2EE payload не включён в этот отчёт. Production URLs являются публичной конфигурацией, не секретами.
