# API endpoint matrix

Paths ниже относительны к REST base `/api`. Call wire layer формирует `/api/calls/...` от API origin; это тот же контракт.

| Method/path | Назначение / Swift owner | Статус |
|---|---|---|
| `POST /send-code` | email code, `LiveAuthRemoteAPI` | EXISTS_AND_VERIFIED |
| `POST /verify-code` | verify existing/new user | EXISTS_AND_VERIFIED |
| `POST /set-profile` | finish registration | EXISTS_AND_VERIFIED |
| `POST /refresh-token` | rotating token pair, single-flight refresh | EXISTS_AND_VERIFIED |
| `POST /users/logout` | revoke current session | EXISTS_AND_VERIFIED |
| `POST/DELETE /users/me/push-token` | FCM token lifecycle | EXISTS_AND_VERIFIED |
| `POST/DELETE /users/me/voip-token` | PushKit token lifecycle | EXISTS_AND_VERIFIED |
| `POST /qr-login/*` | QR auth server flow; no complete client flow | EXISTS_BUT_INCOMPLETE |
| `POST /users/2fa/*` | 2FA server flow; no complete client flow | EXISTS_BUT_INCOMPLETE |
| `GET/PATCH /users/me` | profile load/update | EXISTS_AND_VERIFIED |
| `GET /users/me/entitlements` | subscription feature gates | EXISTS_AND_VERIFIED |
| `GET /users/me/qr` | profile QR | EXISTS_AND_VERIFIED |
| `GET/PUT /users/me/app-lock` and verify/disable | app lock | EXISTS_AND_VERIFIED |
| `GET/PUT /users/me/privacy` | privacy settings | EXISTS_AND_VERIFIED |
| `GET/PUT /users/me/notification-settings` | messages/calls/channels/mentions | EXISTS_AND_VERIFIED |
| `GET /users/me/sessions`, revoke routes | device sessions | EXISTS_AND_VERIFIED |
| `GET /users/me/profile-photos`, current/delete | avatar history | EXISTS_AND_VERIFIED |
| `GET /users/me/blocked`, `POST/DELETE /users/{id}/block` | block list | EXISTS_AND_VERIFIED |
| `POST /users/{id}/report` | user report | EXISTS_AND_VERIFIED |
| `POST /users/me/account/deletion/request` | DELETE + email challenge | EXISTS_AND_VERIFIED |
| `POST /users/me/account/deletion/confirm` | challenge/code confirmation | EXISTS_AND_VERIFIED |
| `DELETE /users/me/account` | legacy route intentionally unused | NOT_REQUIRED |
| `GET/POST /contacts/`, `PATCH/DELETE /contacts/{id}` | contacts | EXISTS_AND_VERIFIED |
| `POST /contacts/sync` | backend exists; native sync adapter not found | EXISTS_BUT_INCOMPLETE |
| `GET /users/find`, `/users/search`, `/users/{id}` | people discovery/profile | EXISTS_AND_VERIFIED |
| `GET/POST /chats/`, `GET/PATCH/DELETE /chats/{id}` | chat/community CRUD | EXISTS_AND_VERIFIED |
| `GET /chats/by-user/{peer}` | personal chat lookup | EXISTS_AND_VERIFIED |
| `POST /chats/{id}/read`, `/unread` | read/unread state | EXISTS_AND_VERIFIED |
| `PATCH /chats/{id}/notifications` | per-chat mute | EXISTS_AND_VERIFIED |
| `DELETE /chats/{id}/history/me|all` | history cleanup | EXISTS_AND_VERIFIED |
| `GET/POST/PATCH/DELETE /chats/{id}/members...` | members/roles | EXISTS_AND_VERIFIED |
| `GET/POST/DELETE /chats/{id}/invites...` | invites | EXISTS_AND_VERIFIED |
| `POST /chats/{id}/join`, `/chats/join-by-code` | join flows | EXISTS_AND_VERIFIED |
| `GET/POST /chats/{id}/join-requests...` | approval flows | EXISTS_AND_VERIFIED |
| `GET /chats/search/groups|channels` | community search | EXISTS_AND_VERIFIED |
| message requests/business/broadcast/analytics/scheduled-post routes | backend exists; client coverage not complete | EXISTS_BUT_INCOMPLETE |
| `GET /messages/{chat_id}` | ordinary history | EXISTS_AND_VERIFIED |
| `POST /messages/` | text/media send with stable `client_temp_id` | EXISTS_AND_VERIFIED |
| `PATCH/DELETE /messages/{message_id}` | edit/delete | EXISTS_AND_VERIFIED |
| `POST /messages/{id}/forward` | forward | EXISTS_AND_VERIFIED |
| `POST/DELETE /messages/{id}/pin` | pin/unpin | EXISTS_AND_VERIFIED |
| `GET /messages/search` | in-chat search | EXISTS_AND_VERIFIED |
| `POST/DELETE /reactions/{message_id}` | reactions | EXISTS_AND_VERIFIED |
| message view/report routes | backend exists; client coverage not confirmed | EXISTS_BUT_INCOMPLETE |
| `POST /files/avatar` | avatar multipart | EXISTS_AND_VERIFIED |
| `POST /files/upload` | generic multipart field `file` | EXISTS_AND_VERIFIED |
| `POST /files/media-url/refresh` | renew opaque signed URL | EXISTS_AND_VERIFIED |
| `GET/HEAD /files/media/{filename}` | signed media, Range/206 supported | EXISTS_AND_VERIFIED |
| `GET/POST /stories/`, `GET /stories/users/{id}` | feed/create/profile stories | EXISTS_AND_VERIFIED |
| story view/reaction/reply/delete routes | lifecycle subset | EXISTS_AND_VERIFIED |
| story archive/viewers/reactions/news routes | backend exists; client coverage incomplete | EXISTS_BUT_INCOMPLETE |
| `GET /calls/ice-servers`, `POST /calls/start` | 1:1 call setup | EXISTS_AND_VERIFIED |
| call delivered/native-delivered/answer/ice/reject/native-reject/hangup/setup | authoritative call state | EXISTS_AND_VERIFIED |
| `GET/DELETE /calls/history` | call history | EXISTS_AND_VERIFIED |
| `GET /calls/ringing`, history item delete | backend recovery routes not fully wired | EXISTS_BUT_INCOMPLETE |
| `POST /calls/group-room-token` | LiveKit token; native group-call flow absent | EXISTS_BUT_INCOMPLETE |
| billing products/web checkout | catalog wired; checkout gated by legal/config confirmation | EXISTS_BUT_INCOMPLETE |
| Apple restore/verify, Google verify | backend exists; native StoreKit integration not found | EXISTS_BUT_INCOMPLETE |
| E2EE capabilities/prekeys/envelopes routes | exact transport adapters | EXISTS_AND_VERIFIED |
| admin, health and public Firebase config routes | not mobile feature adapters | NOT_REQUIRED |
