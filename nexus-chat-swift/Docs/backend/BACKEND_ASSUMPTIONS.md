# Backend assumptions

| Assumption | Статус | Проверка/ограничение |
|---|---|---|
| Production domain и `/api` base соответствуют handoff | EXISTS_AND_VERIFIED | AppEnvironment + API_ENV.example |
| Raw IP взаимозаменяем с domain | NOT_REQUIRED | запрещено: ломает TLS/SNI/routing |
| OpenAPI snapshot соответствует deploy после 2026-07-15 | UNKNOWN | нужен staging/live contract smoke test |
| Все optional response fields присутствуют | NOT_REQUIRED | decoders обязаны принимать отсутствие optional media/profile fields |
| HTTP `client_ack` заменяет REST reconciliation | NOT_REQUIRED | контракт явно утверждает обратное |
| `before` cursor одинаков для всех feeds | UNKNOWN | stories feed cursor отсутствует; message/E2EE cursor проверять отдельно |
| Web checkout допустим в любой App Store build | UNKNOWN | клиент правильно держит legal/config gate выключенным |
| E2EE можно включить только по server flag | NOT_REQUIRED | нужны одновременно server flag, ABI/version и Android↔iPhone matrix |
| Generic upload retry идемпотентен | NOT_REQUIRED | сервер этого не гарантирует |
| `delivery_secret`, SDP, ICE или signed URL безопасно логировать | NOT_REQUIRED | запрещено |
| App-lock server state заменяет локальную iOS protection policy | UNKNOWN | требует отдельного security review |

Runtime facts, которые не проверялись этим статическим аудитом: доступность production host, SMTP delivery, APNs credentials, TURN reachability, LiveKit deployment и фактические rate-limit значения.
