# Nexus — финальный backend/server handoff для публичного релиза

Дата: `2026-09-02`  
Версия документа: `final-backend-release-handoff/1`  
Получатель: backend/platform/SRE/security/DevOps разработчик Nexus.  
Цель: после выполнения этого документа native iOS-команда должна получить всё,
что требуется для полного подключения staging/production и выпуска приложения.

## 0. Короткое поручение получателю

Нужно не просто дописать несколько endpoint-ов. Нужно собрать, развернуть и
доказать работу целого production-контура Nexus:

1. восстановить доступный по TLS production API и отдельный staging;
2. развернуть один неизменяемый backend-артефакт с полной цепочкой миграций;
3. опубликовать точные REST/OpenAPI, WebSocket, push и call-контракты;
4. закрыть auth, сообщения, media, stories, communities, настройки, удаление
   аккаунта, billing, push и 1:1 calls;
5. добавить недостающие durable/idempotent/resumable server semantics;
6. провести автоматические, нагрузочные, fault-injection и physical-device
   проверки;
7. вернуть iOS-команде очищенный от секретов handoff-пакет по разделу 34.

Если функция не готова, сервер должен вернуть её как `disabled` в versioned
capability document. Нельзя отдавать фиктивный успех, пустой объект или
частично работающий маршрут.

### 0.1 Актуальная исходная точка

Последний переданный server snapshot:

- source archive: `NexusChat_Backend_iOS_Handoff_0061_20260812.zip`;
- archive SHA-256:
  `711167a6d46d005981d341caae9c9d7a8bfd55dbfcb0af1f7ce7e09e2a56cab7`;
- contract ID: `nexus-native-backend-delta/1`;
- contract version: `1`;
- main WebSocket protocol/catalog: `2` / `catalog-v1`;
- OpenAPI SHA-256:
  `6afaeafb463abe8c8fc35b573a02c8d763581d8f1ba72030fbb18dc833b66db0`;
- OpenAPI: `249` paths, `300` HTTP operations;
- Alembic head: `0061_nexus_party_birthday`;
- status: `implemented_not_deployed`.

Это только baseline для diff. Он не доказывает, что именно этот код или эта
схема БД работают в staging/production.

### 0.2 Что сейчас блокирует включение клиента

Следующие пункты являются `RELEASE HOLD`:

- нет проверяемого backend Git commit и OCI digest;
- нет отдельного staging environment ID и публичных staging origins;
- нет production deployment/migration receipt;
- из среды проверки production HTTPS/AASA не завершают TLS handshake;
- production message push enrollment выключен в iOS;
- production PushKit/VoIP enrollment выключен в iOS;
- push payload privacy/ownership не принят;
- нет signed iPhone/Android push/call/TURN evidence;
- нет durable terminal receipt для удаления аккаунта;
- нет idempotent upload receipt/status и resumable upload protocol;
- E2EE, remote rollout и group calls не прошли независимые gates;
- нет полного SBOM/provenance для backend images и WebRTC artifacts;
- нет подписанных backup/restore, retention, load и incident run records.

### 0.3 Что нужно вернуть в первом ответе

Backend-команда должна заполнить без секретов:

```text
Backend repository URL:
Branch:
Commit SHA:
OCI image digest for each service:
Staging environment ID:
Staging REST origin:
Staging main WS origin:
Staging call WS origin:
Production environment ID:
Production REST origin:
Production main WS origin:
Production call WS origin:
OpenAPI SHA-256:
Event catalog SHA-256:
Error catalog SHA-256:
Migration head before/after:
Deployment UTC:
Supported iOS build range:
Enabled capability IDs:
Known disabled capability IDs:
Rollback target digest:
Acceptance report URL/artifact SHA-256:
Responsible backend/SRE/security owners:
```

Тестовые email, пароли, OTP seed и bearer tokens передаются только через
утверждённый защищённый канал. В этот документ, Git, ZIP или обычный чат их не
вставлять.

Статус документа:

- `CLIENT VERIFIED` означает только локально проверенное поведение native Swift-клиента;
- `SNAPSHOT EXISTS` означает, что операция есть в переданном OpenAPI, но её наличие в staging/production не доказано;
- `SERVER REQUIRED` означает обязательное серверное поведение для совместимости и безопасности;
- `PROPOSED` означает новый контракт, который необходимо утвердить, описать в OpenAPI и только потом подключать в клиентах;
- `EXTERNAL BLOCKER` означает действие владельца инфраструктуры, Security, Legal, Apple/Google/Firebase или поставщика.

Этот документ является исполнимым планом работ, но не доказательством того, что перечисленный backend уже развёрнут.

## 1. Результат, который должен передать backend-разработчик

Нужен не архив исходников и не сообщение «endpoint работает», а воспроизводимый contract bundle:

1. immutable `openapi.json`;
2. machine-readable WebSocket event catalog;
3. common error catalog;
4. push payload schemas для APNs и FCM;
5. call signaling/state catalog;
6. database migration head и непрерывная цепочка Alembic;
7. retention manifest с конкретными значениями;
8. staging environment manifest без секретов;
9. sanitized fixture pack;
10. backend commit, container image digest и SBOM;
11. SHA-256 manifest для всех contract artifacts;
12. JUnit/JSON результаты negative и integration tests;
13. подписанный acceptance record для staging;
14. rollback/runbook для каждой stateful подсистемы.

Текущий переданный OpenAPI snapshot содержит `249` paths и `300` REST
operations. Это baseline для diff, а не runtime evidence. Snapshot заявляет
непрерывную цепочку миграций до `0061_nexus_party_birthday`, включая
`0045_chat_join_requests`; теперь эту цепочку нужно доказать на fresh DB,
production-like restore и реально развёрнутом immutable image.

## 2. Непереговорные правила

1. Production secrets, `.p8`, Firebase service-account JSON, SMTP credentials, database dumps, bearer/refresh tokens, device tokens, SDP, ICE credentials и E2EE key material не передаются через чат или репозиторий.
2. Владелец аккаунта определяется серверной authenticated session, а не `account_id`/`user_id` из request body.
3. Любая account-scoped операция выполняет exact owner check до чтения или mutation.
4. Cross-account lookup возвращает безопасный `404` либо другой утверждённый неразличимый ответ и не раскрывает существование объекта.
5. Все IDs принимаются без trim/normalization alias: значение должно уже быть canonical, без control characters. До нового подписанного контракта общий mobile boundary — `1...160` UTF-8 bytes.
6. Нельзя автоматически повторять uncertain mutation без стабильной idempotency identity.
7. Push и WebSocket являются hints/delivery transport, но REST/DB остаются authoritative state.
8. Terminal call/message/account state не регрессирует из-за позднего или повторного события.
9. E2EE не имеет plaintext fallback.
10. Mock/test key/test host не попадают в Release/production image.
11. Redirect для authenticated REST, WebSocket и signed-config fetch запрещён, если он отдельно не описан безопасным контрактом. WebSocket redirect всегда отклоняется.
12. Нельзя менять статус `OPEN/PROPOSED` на `PASS` без versioned artifact, negative tests и staging evidence.

## 3. Целевая серверная топология

Допускается модульный монолит на первом этапе. Важны границы и транзакции, а не количество микросервисов.

```text
Clients
  -> CDN/WAF/L7 load balancer
      -> REST API
      -> Main WebSocket gateway
      -> Call signaling gateway
      -> Media upload/download edge

REST/WS services
  -> PostgreSQL primary
  -> PostgreSQL read replicas only for eventually-consistent reads
  -> Redis for bounded cache, locks, rate limits and ephemeral presence
  -> durable queue/outbox workers
  -> S3-compatible object storage + antivirus/transcode workers
  -> APNs/FCM/PushKit providers
  -> TURN/STUN/LiveKit/WebRTC infrastructure
  -> metrics, traces, redacted structured logs and audit storage
```

### 3.1 Обязательные окружения

| Environment | Назначение | Данные | Сеть |
| --- | --- | --- | --- |
| local | deterministic development | synthetic only | без production network |
| CI | migrations, contract, property и integration tests | ephemeral synthetic | deny-by-default egress |
| staging | mobile/device acceptance | disposable test accounts | отдельный exact origin |
| production | пользователи | production data | только approved dependencies |

Для каждого окружения зафиксировать:

- environment ID;
- exact REST origin и exact WS origins;
- backend commit и image digest;
- migration head;
- OpenAPI/event-catalog hashes;
- PostgreSQL/Redis/object-store versions;
- replay, idempotency, media и deletion retention;
- provider project identifiers без credentials;
- feature capability status;
- UTC deployment timestamp.

Raw IP или подмена production origin не является staging.

### 3.2 Exact origins, DNS, TLS и публичные web-файлы

Production-клиент уже ожидает:

| Назначение | Exact origin/path |
| --- | --- |
| REST | `https://api.nexus-corp.ru/api` |
| Main realtime | `wss://api.nexus-corp.ru/api/ws` |
| Call signaling | `wss://api.nexus-corp.ru/api/calls/signal` |
| Media origin | `https://api.nexus-corp.ru` |

Staging должен иметь отдельные DNS/origins, отдельную БД, Redis, object storage,
queues, APNs/FCM sandbox bindings и тестовые данные. Предпочтительная форма,
если другой стандарт ещё не принят:

```text
https://staging-api.nexus-corp.ru/api
wss://staging-api.nexus-corp.ru/api/ws
wss://staging-api.nexus-corp.ru/api/calls/signal
```

Требования к edge:

- публичная полная TLS chain, корректные SNI/SAN и hostname verification;
- TLS 1.3 preferred, TLS 1.2 minimum; устаревшие протоколы/ciphers выключены;
- HTTP/2 для REST/media; HTTP/1.1 Upgrade или поддержанный HTTP/2 механизм для
  WebSocket без неописанных redirects;
- сертификаты мониторятся с алертами за 30/14/7 дней;
- DNS TTL и rollback policy документированы;
- IPv4/IPv6 либо явное подтверждение выбранной сетевой поддержки;
- WAF/rate/body limits не ломают multipart, Range и WebSocket frames;
- `/api/health/live` не зависит от внешних сервисов;
- `/api/health/ready` возвращает `503`, если migration head, PostgreSQL,
  critical queue/worker или object storage не готовы;
- ни health, ни headers не раскрывают private hosts, DSN, versions с CVE,
  credentials или stack traces.

Associated Domains Release-приложения:

```text
applinks:app.nexus-corp.ru
applinks:nexus-corp.ru
applinks:www.nexus-corp.ru
```

На каждом используемом домене нужно отдавать без redirect и с
`Content-Type: application/json`:

```text
/.well-known/apple-app-site-association
/apple-app-site-association
```

AASA должен содержать App ID `5X26MR9G79.com.nexuscorp.chat` и только реально
поддерживаемые universal-link components. Минимально согласовать:

- invite/join links;
- user/profile links;
- chat/message links, если сервер проверяет membership;
- call collaboration links, если функция включена;
- billing handoff links только после legal/App Store approval.

Apple требует отдельный AASA для каждого заявленного поддомена, HTTPS с
валидным сертификатом и отсутствие redirect:
[Supporting associated domains](https://developer.apple.com/documentation/xcode/supporting-associated-domains).

Публично и стабильно по HTTPS также должны быть доступны финальные страницы:

- Privacy Policy;
- Terms of Service;
- Community Guidelines/Acceptable Use;
- Support и контакт для жалоб;
- Account Deletion/Retention explanation;
- при необходимости status page.

Эти URL должны работать без авторизации, не быть placeholder-ами и оставаться
доступными на всём протяжении App Review.

## 4. PostgreSQL: общие правила

### 4.1 Типы и ключи

- внутренние primary keys: UUID/UUIDv7 либо другой один утверждённый sortable opaque type;
- внешние IDs сериализуются канонически и не меняются между REST/WS/push;
- timestamps: `timestamptz`, server UTC;
- версии state: monotonic `bigint` либо transaction sequence;
- payload hashes: SHA-256 bytes, не `hash()` приложения;
- JSONB допускается только для bounded versioned extension payload, а не вместо нормальной schema;
- деньги: integer minor units + ISO currency, никогда float;
- ciphertext/signatures: bytea/object reference с точными limits, не логи.

### 4.2 Tenant/account isolation

Каждая account-owned таблица должна иметь owner key либо однозначную FK-цепочку до owner. Для особо чувствительных таблиц включить PostgreSQL RLS как defense-in-depth. Application role не получает `BYPASSRLS`.

На write:

1. получить authenticated session;
2. определить immutable account owner;
3. проверить session generation/revocation;
4. разрешить entity ownership/membership;
5. выполнить mutation и durable outbox/event journal в одной транзакции;
6. только после commit отправлять внешние provider effects.

### 4.3 Базовые таблицы identity/auth

| Таблица | Минимальные поля/constraints | Индексы/retention |
| --- | --- | --- |
| `users` | `id`, canonical username/email references, status, created/updated/deleted, state version | unique normalized email/username; tombstone policy |
| `user_profiles` | `user_id`, display name, bio, avatar document, profile version | PK/FK user; no arbitrary HTML |
| `auth_challenges` | challenge ID, email hash/reference, purpose, code verifier hash, attempts, expires, consumed, result identity | unique challenge; TTL cleanup; raw code never stored |
| `registration_intents` | temp-token hash, challenge, proposed profile, expires, completion result | one terminal result per intent |
| `devices` | device ID, user ID, platform, app build, public metadata, revoked timestamp | unique user/device installation identity |
| `sessions` | session ID, user/device, generation, refresh family, created/last-used/expires/revoked | active user/device index; no raw token |
| `refresh_token_families` | family ID, current generation/hash, reuse-detected/revoked | rotation under row lock |
| `refresh_tokens` | token hash, family/generation, issued/expires/used/revoked | unique hash; short retention after expiry for reuse evidence |
| `push_bindings` | user, device, provider, environment, token ciphertext/hash, topic, enabled/revoked | unique exact provider token binding; account/device scoped |
| `account_deletion_jobs` | user, challenge, requested/confirmed/executed timestamps, status, retry/error code | one active job per user; durable audit |
| `security_audit_events` | safe enum, actor/session, object class, time, trace ID | append-only; no secret/content |

### 4.4 Настройки и социальный граф

| Таблица | Требование |
| --- | --- |
| `user_privacy_settings` | one row/user, versioned update |
| `notification_settings` | messages/calls/channels/mentions with version |
| `app_lock_settings` | server policy/status only; never store raw client PIN |
| `contacts` | owner + contact user, unique pair, server labels/name bounded |
| `blocked_users` | blocker + blocked, unique ordered pair |
| `user_reports` | reporter, target, bounded reason/evidence references, moderation status |
| `profile_photos` | owner + media document + order/current marker |
| `user_entitlements` | source, product, start/end, state version, provider receipt reference |

### 4.5 Chats and membership

| Таблица | Минимум |
| --- | --- |
| `chats` | type, title, owner, visibility, state version, created/deleted |
| `chat_members` | chat/user, role, membership state, joined/left, version |
| `chat_member_history` | immutable role/membership transitions |
| `personal_chat_pairs` | normalized pair unique constraint, one direct chat per pair |
| `chat_settings` | mutable chat-level settings and version |
| `chat_user_settings` | mute/archive/pin/read/unread per member |
| `chat_invites` | hashed code/token, creator, limits, expires/revoked |
| `chat_join_requests` | chat/user unique active request, decision actor/time |
| `chat_folders` | owner, stable folder ID, title/order/version |
| `chat_folder_members` | owner/folder/chat unique tuple |
| `message_requests` | requester/recipient/chat, state/version |

Индексы:

- `(user_id, membership_state, updated_at desc)` для chat list;
- `(chat_id, membership_state, role)` для members;
- unique active direct pair;
- unique active invite hash;
- unique active join request `(chat_id,user_id)`.

### 4.6 Messages, reads and mutations

| Таблица | Минимум |
| --- | --- |
| `messages` | server ID, chat, sender, `client_temp_id`, kind, bounded body/document refs, reply/thread refs, sequence, created/edited/deleted, version |
| `message_idempotency` | account, operation/client ID, canonical payload hash, result message ID/status, expiry |
| `message_edits` | message, version, editor, previous/current commitment or safe diff metadata |
| `message_tombstones` | message/chat, deleted scope, actor, version, time |
| `message_reactions` | message/user/reaction, version; unique user/reaction semantic key |
| `message_receipts` | message/user/device/type delivered/read, monotonic time/version |
| `chat_read_state` | chat/user, last server sequence/message, unread override, version |
| `message_pins` | chat/message, pinned by/time/version |
| `drafts` | user/chat, version, bounded content/attachment references |
| `scheduled_messages` | user/chat, canonical payload, schedule state, operation identity |
| `reply_reminders` | user/message, trigger/status/version |

Обязательные constraints:

- unique `(sender_account_id, client_temp_id)`;
- same identity + same canonical payload => same committed result;
- same identity + different payload/chat/attachments => terminal conflict;
- message sequence monotonic within chat;
- edit/delete/read version never regresses;
- transaction commits message, chat summary/unread changes, server event and provider outbox atomically.

### 4.7 Media and uploads

| Таблица | Минимум |
| --- | --- |
| `media_blobs` | object key, bytes, SHA-256, detected MIME, state, encryption/storage class, created/expires |
| `media_documents` | stable document ID, owner/visibility, logical type, current blob/version, metadata |
| `media_variants` | document, variant kind, blob, width/height/duration/codec |
| `upload_operations` | account, upload key, expected size/hash/MIME, state, received bytes, expires, result document |
| `upload_parts` | upload, part number/offset/length/hash/object ETag, unique offset/part |
| `blob_claims` | blob/document/message relationship and claim state |
| `attachment_links` | message/story/profile/call owner to media document |
| `media_scan_results` | blob, scanner version, status, safe reason/time |

Правила:

- object key никогда не берётся напрямую из filename пользователя;
- MIME определяется magic bytes и сверяется с declared MIME;
- upload bytes сначала `unclaimed`, после message/story commit — `claimed` в той же DB transaction;
- GC не удаляет `claimed`, `in_flight` или quarantined-for-review bytes;
- rejected malware bytes удаляются и не раздаются;
- orphan retention — минимум 7 дней до отдельного утверждения;
- signed URL не хранится как identity и не входит в content hash;
- storage/CDN redirect и host allowlist фиксируются отдельно.

### 4.8 Realtime journal и transactional outbox

| Таблица | Минимум |
| --- | --- |
| `server_events` | recipient account, global cursor, event ID, schema version, canonical event, bounded payload/target refs, created/expires |
| `session_event_acks` | session/account, last cumulative cursor, updated |
| `client_operation_journal` | account, operation ID/type, payload hash, status/result/error, timestamps/expiry |
| `reconciliation_targets` | event ID, projection, optional entity/chat ID |
| `event_quarantine` | producer/event/cursor, safe reason, status, no raw sensitive payload |
| `provider_outbox` | effect type, entity/event ID, payload reference, attempt/status/lease |

`server_events` и domain mutation создаются одной transaction. Worker читает transactional outbox после commit. Никакого «записали message, затем попробовали создать event» двумя независимыми commit.

Текущий целевой replay window: 14 дней, page default `2000`, cap `10000`; backend должен подтвердить это в environment retention manifest.

### 4.9 Push dispatch

| Таблица | Минимум |
| --- | --- |
| `push_dispatches` | event/account/device/provider, canonical kind/entity IDs, state, created/expires |
| `push_attempts` | dispatch, attempt, provider message ID, safe outcome/error, timestamps |
| `push_token_tombstones` | exact binding hash, provider reason, revoked time |

Unique identity должна исключать повторное создание logical dispatch для одного `event_id + device + delivery_kind`. Provider retry использует тот же logical event ID.

### 4.10 Calls

| Таблица | Минимум |
| --- | --- |
| `calls` | call ID, caller/callee or room, type, state, state version, created/ringing/answered/ended |
| `call_start_operations` | caller account + client operation ID + payload hash + result call ID |
| `call_participants` | call/user/device, role/state/version |
| `call_state_events` | call, monotonic version, transition, actor/source/time |
| `call_delivery_acks` | call/device/delivery kind, first/last time, duplicate count |
| `call_history_entries` | user/call, direction/result/duration visibility |
| `call_rooms` | room, policy, terminal state/version |
| `call_invites` | room/call, invitee, state/expiry |

SDP/ICE не должны бессрочно храниться в обычных logs/DB. Если кратковременное хранение необходимо для signaling recovery, оно шифруется, жёстко ограничивается по размеру и TTL и не попадает в traces.

### 4.11 Stories, communities and libraries

Нужны versioned tables/constraints для:

- `stories`, audience, views, reactions, replies, archive state, expiry;
- community settings, topics, publications, polls/options/votes, events/RSVP;
- sticker packs/items/install/favorite/recent/order/revision;
- GIF catalog/favorite/library revision;
- media documents/variants/user library revision;
- business labels, quick replies, broadcast/scheduled posts;
- moderation actions and appeals.

Уникальные views/votes/reactions должны быть idempotent. Story expiration не удаляет media, пока оно ещё связано с другим object или retention/legal hold.

### 4.12 E2EE tables — только dormant/fail-closed

Подготовить schemas для device identities, signed prekeys, one-time prekeys, claims, encrypted envelopes, idempotency, device tombstones и audit commitments. Не включать production capability до отдельного security sign-off. Сервер не видит и не логирует plaintext.

## 5. Миграции и безопасный rollout БД

1. Проверить непрерывность всех revisions от initial migration до
   `0061_nexus_party_birthday`; ни один predecessor не должен отсутствовать.
2. На чистой PostgreSQL поднять schema от zero до head.
3. На snapshot предыдущей production-like версии выполнить upgrade до head.
4. Проверить повторный запуск каждой migration.
5. Проверить downgrade только там, где он действительно безопасен; destructive downgrade явно запретить.
6. Использовать expand/migrate/contract минимум через два deploy:
   - добавить nullable/new structures;
   - deploy dual-read/write при необходимости;
   - backfill bounded batches;
   - verify counts/checksums;
   - переключить readers;
   - только следующим release удалить legacy structure.
7. Не выполнять долгий table rewrite под глобальным lock в production deploy.
8. Все backfill jobs имеют checkpoint, rate limit, retry и dry-run.
9. Перед destructive step нужен verified backup и restore rehearsal.
10. Migration CI запускается на поддерживаемой версии PostgreSQL, не только SQLite.
11. Head фиксируется в staging manifest и readiness endpoint.
12. Schema drift между running DB и image является deployment failure.

Acceptance:

- fresh install, upgrade и rollback boundary проходят в disposable PostgreSQL;
- FK/check/unique constraints реально срабатывают;
- tenant-negative tests не видят строки другого аккаунта;
- failed migration не оставляет частично объявленный head;
- restore из backup проходит с измеренным RPO/RTO.

## 6. Общий REST contract

Base path текущего native contract: `/api`. Новый server artifact должен явно указать полный exact origin, base path и supported contract IDs.

### 6.1 Request headers

| Header | Правило |
| --- | --- |
| `Authorization: Bearer <token>` | только authenticated routes; не логировать |
| `X-Nexus-Client-Platform` | allowlisted `ios/android/web` |
| `X-Nexus-Platform` | iOS также отправляет `ios`; поддержать в additive режиме |
| `X-Nexus-App-Build` | integer build |
| `X-Nexus-App-Version` | bounded semantic/display version |
| `X-Nexus-Contract-ID` | поддерживаемый client contract |
| `Idempotency-Key` | обязателен для перечисленных mutations |
| `If-None-Match` | cache/sync endpoint, где ETag определён |
| `If-Match` | optimistic revision mutation, где определено |

Backend сам создаёт privacy-safe `trace_id` и возвращает `X-Nexus-Trace-Id`. Входящий client trace можно принять только как bounded correlation hint, а не authority.

Каждый ответ, включая 4xx/5xx и refresh/auth routes, должен возвращать:

```http
X-Nexus-Contract-ID: nexus-native-backend-delta/1
X-Nexus-Trace-Id: <bounded-privacy-safe-id>
```

Текущий iOS всегда отправляет `X-Nexus-Contract-ID` после пользовательских
headers, поэтому сервер не должен позволять feature route подменить contract
identity. Contract negotiation additive: старые поля не удалять в пределах
поддерживаемого build window, новые optional поля можно добавлять.

### 6.2 Typed success responses

Пустая `{}` schema запрещена, кроме документированного `204 No Content`. Каждая operation получает named response schema.

Базовая mutation response:

```json
{
  "status": "accepted",
  "resource_id": "opaque-id",
  "revision": 12,
  "idempotency_status": "accepted",
  "trace_id": "privacy-safe-id"
}
```

`idempotency_status`: `accepted`, `duplicate`, `terminal_noop`.

### 6.3 Typed errors

```json
{
  "error": {
    "code": "stable_machine_code",
    "retryable": false,
    "trace_id": "privacy-safe-id",
    "details": {}
  }
}
```

Разрешённые status families:

| HTTP | Семантика |
| --- | --- |
| `400` | malformed/semantic request |
| `401` | missing, expired или revoked session |
| `403` | permission/policy/capability denied |
| `404` | absent или намеренно скрытый чужой resource |
| `408/425` | bounded timeout/still processing, только когда описано |
| `409` | revision/idempotency/state conflict |
| `410` | expired object с retained tombstone |
| `413` | payload/file too large, безопасный `max_bytes` |
| `422` | typed validation |
| `426` | `update_required`/protocol unsupported |
| `429` | rate limited, обязателен `Retry-After` |
| `5xx` | safe machine code; без provider/raw exception |

`message`, email, token, raw URL, provider response, SDP/ICE, ciphertext/key/plaintext и file bytes не входят в error body.

### 6.4 Pagination

Для изменяемых коллекций использовать opaque cursor:

```json
{
  "items": [],
  "next_cursor": null,
  "has_more": false,
  "snapshot_revision": 42,
  "as_of_cursor": 1200
}
```

Cursor связан с account, endpoint, filters, sort order и snapshot. Смена любого параметра возвращает `400 invalid_cursor`. Повтор страницы должен быть логически стабильным. Offset допустим только для публичного почти статичного catalog.

Reconciliation endpoint возвращает `X-Nexus-As-Of-Cursor` или typed `as_of_cursor`. Это граница данных, которую покрывает response.

### 6.5 Idempotency

Сервер хранит:

- account/session namespace;
- operation kind;
- stable key;
- canonical request digest;
- result/status/error;
- creation, completion и expiry;
- affected resource ID/version.

Same key + same canonical payload возвращает тот же результат. Same key + changed payload возвращает terminal `409`, не выполняя mutation. Journal retention не может быть короче recovery/retry window соответствующего объекта.

### 6.6 Limits

Для каждого route OpenAPI обязан указать:

- JSON body bytes;
- collection counts;
- string UTF-8 bytes;
- nesting depth;
- multipart total/file count/part bytes;
- WebSocket frame/event bytes;
- query length;
- rate-limit bucket;
- timeout и retry semantics.

Проверки выполняются до дорогих DB/object-storage/provider действий. Compressed body проверяется и по compressed, и по expanded size.

## 7. System, health и capabilities

Текущий snapshot содержит:

- `GET /health`;
- `GET /health/live`;
- `GET /health/ready`;
- `GET /public/capabilities`;
- public Firebase web config routes.

Требования:

- liveness проверяет только способность процесса отвечать;
- readiness проверяет migration head, PostgreSQL, event/outbox workers, critical queues и object storage без раскрытия внутренних hosts;
- public capability document versioned и cache-bounded;
- E2EE и remote rollout authority по умолчанию disabled;
- Firebase public config не содержит Admin SDK/service-account secrets;
- response содержит contract ID/build/version и safe dependency statuses;
- `ready=503` при schema drift либо остановленном critical worker.

## 8. Auth, session и текущий recovery blocker

### 8.1 Существующие routes

- `POST /send-code`;
- `POST /verify-code`;
- `POST /set-profile`;
- `POST /refresh-token`;
- `POST /users/logout`;
- `/users/me/sessions*`;
- `/qr-login/*`, `/passkeys/*`, `/users/2fa/*` — отдельные незавершённые product slices.

### 8.2 OTP transaction

`POST /verify-code` должен:

1. lock challenge row;
2. проверить purpose, expiry, attempts и code verifier;
3. определить существующего пользователя или registration intent;
4. создать/вернуть ровно одну session identity;
5. сохранить refresh family и device binding;
6. пометить challenge consumed с terminal result identity;
7. commit;
8. только после commit вернуть response.

Повтор exact verify после потери response не должен повторно потреблять OTP или создавать вторую session. Он возвращает тот же semantic result либо безопасный recovery result. Изменённый email/code/device fingerprint под той же operation identity — terminal conflict.

### 8.3 Исправление наблюдаемого экрана «Код принят, профиль недоступен»

Server-side invariant:

- если verify response содержит authenticated session, `GET /users/me` немедленно видит соответствующего пользователя на authoritative primary/read-your-writes path;
- нельзя ответить success до commit пользователя/session/profile state;
- replica lag не должен давать `404 profile unavailable` сразу после verify;
- если регистрационный профиль объективно ещё не завершён, вернуть typed state `profile_required`/registration intent, а не network-like 404;
- повтор `GET /users/me` идемпотентен и не создаёт state;
- `401` означает только invalid/revoked credential;
- timeout/5xx не отзывает session;
- `404` профиля после выданной session является integrity incident и алертится;
- backend возвращает safe trace ID, по которому support видит stage/result без email/OTP/token.

Для клиента нужно различать machine codes:

| Code | Retry | Смысл |
| --- | --- | --- |
| `profile_hydration_pending` | да, с `Retry-After` | server state ещё обрабатывается, если такой async flow утверждён |
| `profile_temporarily_unavailable` | да | transient dependency failure |
| `session_revoked` | нет | требуется новый вход |
| `profile_required` | нет для hydration; route к set-profile | регистрация не завершена |
| `account_blocked` | нет | policy state |
| `update_required` | нет | client build unsupported |

Backend не должен возвращать произвольный пользовательский текст. UI локализует typed code.

### 8.4 Refresh rotation

- refresh request не требует Bearer;
- token хранится только как hash/secured value;
- rotation atomic под family lock;
- конкурентные запросы имеют deterministic single winner/duplicate policy;
- повтор использованного token определяется как reuse incident;
- transient timeout не считается proof of invalidation;
- family revoke закрывает REST и WS exact session;
- новая пара записывается до признания старой использованной в одной transaction.

### 8.5 Logout/session revoke

- `POST /users/logout` отзывает exact `sid`;
- revoke-others не отзывает current session, если контракт так заявляет;
- push/VoIP bindings удаляются exact device/account/session scoped;
- WS получает `session_revoked` и close `4001`;
- повтор logout — terminal no-op success;
- потеря response разрешается через session list/status, не созданием новой session.

### 8.6 Auth acceptance

- OTP replay/expired/exhausted/rate-limited;
- three-way concurrent refresh;
- response loss после verify/refresh/logout;
- account A credential никогда не видит B;
- exact canonical user ID policy: empty, padded, control и 161-byte reject; 160-byte accept;
- valid retained legacy session после transient migration fault восстанавливается;
- никакой auth fixture/log не содержит реальный email, OTP или token.

### 8.7 TOTP 2FA, QR login и passkeys

#### TOTP 2FA

Baseline имеет только:

```text
POST /users/2fa/generate
POST /users/2fa/enable
```

Текущий `TOTPEnableRequest` передаёт `user_id`, `secret`, `code`. Для финального
контракта это нужно заменить или безопасно мигрировать:

- owner определяется только Bearer session, `user_id` из body не является
  authority;
- `/generate` создаёт cryptographically random pending enrollment, связанный с
  account+session, с TTL и attempt limit;
- secret хранится encrypted/KMS-backed и никогда не логируется;
- ответ возвращает `setup_id`, bounded provisioning URI и secret только на
  экране подтверждения;
- `/enable` принимает `setup_id` и TOTP code, а не доверяет присланному заново
  raw secret;
- enable идемпотентен на operation ID и atomic;
- code replay в том же time-step отклоняется;
- clock window и алгоритм/period/digits фиксируются контрактом;
- recovery codes генерируются cryptographically, хранятся только как hash и
  показываются один раз;
- изменение 2FA отзывает либо повышает generation чувствительных sessions по
  утверждённой policy;
- email/security notification отправляется только после commit;
- brute-force limits не позволяют перечислить наличие 2FA.

Добавить versioned routes/schemas:

```text
GET  /users/2fa/status
POST /users/2fa/disable
POST /users/2fa/recovery-codes/regenerate
POST /users/2fa/recovery/verify
```

Disable/regenerate требуют step-up authentication. Потеря enable-response
разрешается через `/status`, не повторной генерацией нового secret.

#### QR login

- start создаёт one-time challenge и отдельно secret для polling;
- challenge имеет короткий TTL, state version и terminal consumed status;
- QR payload подписан/защищён от подмены и не содержит reusable bearer token;
- approve требует действующую mobile session и показывает пользователю target
  device/browser metadata;
- approve нельзя применить к другому challenge/account;
- poll rate-limited и не раскрывает чужой challenge;
- одна approval создаёт ровно одну device session;
- duplicate approve/poll возвращает тот же terminal result;
- cancel/expiry/revoke имеют typed states;
- все QR auth events попадают в privacy-safe security audit.

#### Passkeys

- challenge хранится server-side, one-time, TTL-bounded;
- RP ID, origin/app association, user verification и allowed algorithms
  зафиксированы;
- credential owner определяется authenticated registration flow;
- authentication проверяет signature, challenge, RP hash, flags и sign counter;
- duplicate credential ID и credential другого account дают safe conflict/404;
- credential list/revoke account-scoped;
- revoke активной passkey не ломает последнюю recovery method без explicit
  confirmation;
- native iOS и web ceremonies имеют отдельные typed schemas и fixtures;
- attestation/credential JSON bounded; raw credential data не логируется.

## 9. Profile, preferences, devices и deletion

Текущие groups:

- `GET/PATCH /users/me`;
- privacy/notification/app-lock/entitlements;
- profile photos;
- blocked users/reports;
- push/VoIP registration;
- sessions;
- deletion request/confirm.

Требования:

- `GET /users/me` всегда возвращает ID exact authenticated owner;
- update использует revision/ETag, stale `If-Match` => `409`;
- backend response с другим user ID является integrity failure;
- push binding identity: account + sid + device + provider + environment + bundle/topic;
- duplicate registration idempotently обновляет exact binding;
- invalid provider token tombstone-ит только exact binding;
- raw token никогда не выводится в log/audit/evidence.

Account deletion:

1. request создаёт challenge с expiry/cooldown/attempt cap;
2. confirm idempotently создаёт durable deletion job;
3. terminal acceptance отзывает sessions и блокирует новые writes;
4. push/VoIP/device/E2EE state обрабатывается по утверждённой policy;
5. user content удаляется/анонимизируется по retention/legal matrix;
6. safe tombstone предотвращает повторное оживление;
7. повтор confirm возвращает terminal result;
8. worker failures retryable и наблюдаемы;
9. support не может вручную снять deletion без audited approved procedure.

## 10. Chats, members, folders и drafts

Текущий snapshot уже содержит chat CRUD, direct lookup, members, invites, join requests, public preview, message requests, read/unread, mute, folders, drafts, scheduled posts, business tools и community routes. Их присутствие не доказывает runtime.

Общие требования:

- response всегда содержит caller role/capabilities и chat revision;
- authorization повторно проверяется в commit transaction;
- role downgrade во время request не допускает mutation;
- direct chat create idempotent на нормализованную пару users;
- member/invite/join-request pages cursor-based;
- owner transfer и last-owner removal имеют отдельный explicit contract;
- `history/me` и `history/all` возвращают affected scope, revision и event cursor;
- folder reorder содержит каждый owned folder ровно один раз;
- foreign/missing/duplicate folder IDs не дают partial mutation;
- draft save/delete revision-bound и account/chat scoped;
- autopost capability передаётся только header, не query/log;
- public preview не раскрывает private member list.

## 11. Messages, reactions, reads, pins и forwards

### 11.1 Send

`POST /messages/`:

- `client_temp_id` создаётся клиентом до первого network attempt;
- `Idempotency-Key` должен совпасть с `client_temp_id`;
- canonical digest включает chat, kind, body, reply/thread, attachment/document IDs и metadata;
- same ID/digest => тот же `message_id` и receipt;
- same ID + changed digest => `409 client_temp_id_reused_with_different_payload`;
- changed account — отдельный namespace без утечки;
- server commit включает message, sequence, chat summary/unread, attachment claim, event journal и provider outbox;
- E2EE chat через ordinary plaintext route отклоняется terminal error;
- response содержит message/server sequence/revision/client ID/idempotency status/as-of cursor.

### 11.2 Edit/delete/reaction/read/forward/pin

Каждая mutation получает stable operation ID и expected revision там, где возможна конкуренция. Duplicate no-op возвращает deterministic terminal success.

- read marker monotonic и не может регрессировать;
- edit/delete late event не восстанавливает старую version;
- locate/window/search проверяют membership до disclosure;
- forward проверяет source access и target capability в одной transaction;
- delete tombstone живёт не меньше idempotency/replay window;
- view/read создаётся только от соответствующего authenticated flow, не от push tap.

### 11.3 History pagination

Canonical sort: `(server_sequence, message_id)`. `window/{message_id}` возвращает before/anchor/after cursors. Pagination при параллельных insert/edit/delete не создаёт duplicate/skip внутри snapshot.

### 11.4 Message acceptance

- kill до request;
- kill после server commit до response;
- response loss;
- duplicate retry после relaunch;
- changed payload conflict;
- cross-account same ID;
- attachment claim rollback;
- edit/delete/react reorder;
- read marker monotonicity;
- 10k history pagination with concurrent writes;
- unauthorized locate/window indistinguishable from absent.

### 11.5 Typed message content required for complete UI

Server должен опубликовать один versioned discriminated union, а не
`attachments: object` без схемы. Минимальные kinds:

```text
text
image
video
gif
sticker
voice
audio
video_note
file
contact
location
live_location
poll
checklist
call
system
deleted
```

Общие поля:

- stable `message_id`, `chat_id`, `sender_id`, `client_temp_id`;
- `kind`, `created_at`, `edited_at`, `deleted_at`, `revision`, `sequence`;
- reply/thread/forward origin с access-safe preview;
- delivery/read state только для authorized caller;
- optional disappearing/view-once policy и expiry;
- stable media `document_id`; signed URL является transient capability;
- bounded caption/text/entities/mentions;
- named typed metadata schema для каждого kind;
- unknown future kind имеет safe fallback без потери timeline cursor.

Отдельно определить:

- album/group identity и порядок элементов;
- voice/video-note duration, codec, dimensions, waveform/sample limits;
- sticker pack/item identity, animation format и attribution;
- contact поля и privacy/consent policy;
- location precision, expiry и запрет бессрочного хранения live trail;
- live-location update/stop operation identity и realtime event;
- poll options, single/multiple vote, anonymity, close state и idempotent vote;
- checklist item IDs, revisions, assignee/complete permissions;
- view-once open receipt, terminal state и запрет повторной signed URL;
- protected content forwarding/screenshot/download policy;
- deleted/tombstone state без возврата старого content поздним event;
- link preview SSRF protection, redirect/size/content-type limits и async update.

До появления typed schema iOS будет держать contact/location/poll/checklist
sending закрытым. Нельзя просить клиента отправлять произвольный JSON.

## 12. Ordinary media upload/download

### 12.1 Existing foreground upload

Сохранить compatibility `POST /files/upload`, но добавить и доказать:

- `Idempotency-Key: attachment-upload-<client_temp_id>`;
- account + key + canonical byte hash + metadata binding;
- same key/file => same `upload_id/document_id`;
- same key/different content => terminal `409`;
- object remains `unclaimed` до atomic message/story/profile claim;
- receipt status lookup после lost response;
- MIME/magic/size/AV checks;
- explicit expiry и idempotency retention;
- cross-account lookup ничего не раскрывает.

Добавить либо утвердить:

`GET /files/uploads/by-idempotency-key/{key}`

States: `unclaimed`, `claimed`, `expired`, `rejected`. `410` используется только при retained tombstone.

### 12.2 PROPOSED resumable upload v1

Versioned endpoints:

- `POST /files/uploads` — init;
- `GET /files/uploads/{upload_id}` — authoritative offset/status;
- `PATCH /files/uploads/{upload_id}` — next chunk;
- `POST /files/uploads/{upload_id}/complete`;
- `DELETE /files/uploads/{upload_id}` — abort.

Init request:

```json
{
  "idempotency_key": "attachment-upload-client-id",
  "byte_count": 12345,
  "sha256": "base64url-or-hex-by-contract",
  "declared_mime": "image/jpeg",
  "purpose": "message_attachment"
}
```

Required semantics:

- upload ID scoped to immutable account/session permission;
- `Upload-Offset` and checksum verified;
- exact duplicate chunk is success/no-op;
- wrong offset => `409` with only expected offset;
- checksum mismatch => `422`;
- status/complete/abort idempotent;
- `401` never rebinds upload to another active account;
- expiry at least 24h unless product signs a different value;
- `413` leaves zero durable user bytes;
- capability header, not secret query parameter;
- parallel chunk support disabled until a defined assembly contract exists.

### 12.3 Download

- signed media capability is opaque and short-lived;
- metadata resolved by stable `document_id`;
- `HEAD`, single `Range` and `206` semantics described in OpenAPI;
- stable ETag/version across URL refresh;
- invalid/multiple ranges bounded/rejected;
- expired URL refreshed via authenticated endpoint;
- URL and query redacted from logs/errors;
- CDN/storage host exact allowlist;
- no client bearer forwarded to arbitrary attachment origin;
- metadata uses `private, no-store` where appropriate.

## 13. GIF, stickers и media libraries

Текущий snapshot содержит `/gifs/*`, `/stickers/*` и media-document routes. Runtime/provider evidence остаётся открытым.

Требования:

- provider API key только backend secret manager;
- third-party selection token bound к user/chat/expiry;
- third-party item не считается persistent Nexus library item без отдельной license/storage policy;
- full provider content не копируется бессрочно без права и provenance;
- favorites/recent/install/order используют stable Nexus IDs и revision;
- `/gifs/sync` и `/stickers/sync` поддерживают ETag/hash/304;
- signed media URL исключён из stable hash;
- library-changed WS event — invalidation, не готовый patch;
- encrypted chat не принимает plaintext GIF/sticker route;
- custom pack upload проверяет MIME, dimensions, animation и malicious decoder corpus.

## 14. Main WebSocket v2

Основной внешний URL текущего contract: `/api/ws` (server также может принять
завершающий `/`). Предпочтительный auth — согласованный subprotocol; query
bearer следует вывести из эксплуатации, потому URL попадает в infrastructure
logs.

### 14.1 Handshake

```json
{
  "event": "connected",
  "account_id": "canonical-owner",
  "protocol_version": 2,
  "capabilities": ["operation_ack", "event_cursor", "replay"],
  "cursor": 1200,
  "resume_from": 1180,
  "event_catalog_version": "catalog-v1",
  "contract_ids": ["nexus-native-backend-delta/1"]
}
```

`connected.cursor` — latest server cursor, но не applied cursor клиента. Server может прислать durable events до `connected`; gateway обязан поддерживать это либо контракт должен быть изменён и versioned.

### 14.2 Durable envelope

```json
{
  "event": "message_edited",
  "event_schema_version": 1,
  "event_id": "stable-id",
  "account_id": "recipient-owner",
  "trace_id": "privacy-safe-id",
  "cursor": 1201,
  "sequence": 1201,
  "server_ts": "2026-09-02T10:00:00Z",
  "reconciliation_targets": [
    {"scope": "messages", "chat_id": "chat-id"},
    {"scope": "chats", "chat_id": "chat-id"}
  ],
  "payload": {}
}
```

Правила:

- cursor monotonic per account, gaps разрешены;
- `(account,event_id)` unique;
- duplicate event ID имеет тот же cursor/name/schema/targets/digest;
- event targets создаются transactionally с domain mutation;
- account mismatch не доставляется;
- target count/depth/bytes bounded;
- payload не применяется старым клиентом как domain state без известной schema;
- protected/E2EE event не содержит plaintext/key metadata;
- event catalog развёрнут до producer rollout.

### 14.3 ACK

```json
{"event":"event_ack","event_id":"stable-id","cursor":1201}
```

- cumulative только после durable client commit;
- duplicate ACK idempotent;
- нельзя ACK cursor выше unresolved delivered prefix;
- session applied cursor хранится отдельно от server latest;
- reconnect с более старым cursor replay-ит suffix, а не доверяет Redis memory.

### 14.4 Replay/reset

Replay pages по возрастанию, текущий baseline `14 days`, default `2000`, cap `10000`, но staging manifest обязан подтвердить значения.

`replay_complete` содержит `from_cursor`, `next_cursor`, `latest_cursor`, `has_more`, `reset_required`.

Reset причины:

- `cursor_outside_retention_window`;
- `cursor_ahead_of_server`.

Reset содержит exact scopes и REST endpoints/high-water semantics. Нельзя сказать клиенту просто сохранить latest cursor. Pending drafts/outbox не удаляются.

### 14.5 Unknown/poison events

Новый durable event:

1. либо имеет catalog fallback `invalidate_only` и полностью покрывающие known reconciliation targets;
2. либо build-gated и не доставляется старому клиенту.

Malformed/oversized event не ACK-ается. Backend считает repeated unacked cursor incident, quarantine-ит producer и предоставляет safe reset; arbitrary cursor skip запрещён.

### 14.6 Client operations

Durable operation kinds: message, edit, delete, read, reaction, forward, pin/unpin. Stable `operation_id <= 128` и canonical digest обязательны.

`operation_ack` возвращает operation, ID, `accepted|duplicate|rejected`, retryable, typed safe error, result, trace и optional diagnostic event cursor.

`GET /ws/operation-status?operation_id=...` возвращает тот же terminal object, `private, no-store`, и ничего не раскрывает другому account.

### 14.7 Backpressure и connection ownership

- один main socket per server `sid`;
- новый socket вытесняет старый close `4002`;
- revoked session close `4001`;
- mandatory update close `4006`;
- heartbeat interval/timeout versioned;
- reconnect exponential with jitter;
- bounded per-connection live buffer;
- overflow close `1013`, recovery только с last applied cursor;
- Redis socket ownership использует fencing epoch; terminal account/session state остаётся PostgreSQL authoritative.

## 15. APNs/FCM/PushKit

### 15.1 Canonical regular payload

Обязательные scalar fields:

- `schema_version=1`;
- `account_id` — recipient owner;
- `event_id` — stable logical event;
- `event`;
- event-specific bounded entity IDs;
- optional `occurred_at` diagnostic only.

Canonical event baseline:

- `message`;
- `message_sent`;
- `message_edited`;
- `message_deleted`;
- `message_delivered`;
- `reaction`;
- `read`;
- `chat_mutation`.

Alert/silent duplicate используют один `event_id`. Silent APNs выставляет `content-available:1`. FCM `data` values — scalar strings.

### 15.2 Security semantics

- push является wake/invalidation hint;
- tap не меняет read/message/call state;
- authoritative object читается через authenticated REST;
- backend проверяет current membership, mute, privacy и exact token owner до enqueue;
- token A никогда не получает account B payload;
- protected push не содержит plaintext, sender/chat/message details сверх минимально утверждённых opaque IDs, signed URL, token, key/envelope или delivery secret;
- provider invalid-token result tombstone-ит exact binding;
- provider retry сохраняет logical event ID;
- dispatch logs не содержат raw token/payload text.

### 15.3 Push acceptance

- alert + silent duplicate => одна reconciliation;
- wrong/missing owner => no provider dispatch;
- invalid-token cleanup не затрагивает другое device/account;
- APNs/FCM provider timeout replay-safe;
- account switch во время dispatch не меняет owner;
- signed iPhone/Android background/tap/kill/revoke matrix;
- old `.p8` provider-revoked, replacement доказан signed incident record без secret bytes.

### 15.4 Provider integration: APNs и FCM

Для APNs:

- development: `api.sandbox.push.apple.com:443`;
- production: `api.push.apple.com:443`;
- persistent HTTP/2 connection pool через TLS 1.2+;
- token-based auth ES256; Key ID/Team ID являются metadata, `.p8` хранится
  только в Secret Manager/HSM-controlled storage;
- provider JWT переиспользуется в разрешённом окне и обновляется по правилам
  Apple; нельзя создавать новый token на каждый push;
- после revoke/rotation закрыть старые HTTP/2 connections и создать новые;
- current native baseline использует FCM registration token для normal message
  push и direct APNs/PushKit token для VoIP; provider path фиксируется в
  capability/environment manifest;
- regular APNs topic, если будет утверждён direct-APNs flow:
  `com.nexuscorp.chat`;
- VoIP topic: `com.nexuscorp.chat.voip`;
- `apns-push-type`, `apns-topic`, priority, expiration и collapse semantics
  задаются явно для alert/background/voip payload schema;
- `apns-id`, provider status и safe reason сохраняются без raw device token;
- `410 Unregistered`/invalid token отключает только точную
  account+device+environment+topic binding;
- `429` и retryable 5xx используют bounded backoff/jitter, terminal 4xx не
  повторяются бесконечно;
- sandbox и production tokens никогда не смешиваются.

Apple требует HTTP/2 и TLS для provider connection, отдельные sandbox и
production endpoints и рекомендует долгоживущие connections:
[Establishing a connection to APNs](https://developer.apple.com/documentation/usernotifications/establishing-a-connection-to-apns),
[Token-based APNs authentication](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns).

Для FCM:

- Firebase project/environment ID фиксируется в environment manifest;
- service-account JSON не хранится в Git/handoff/mobile bundle;
- использовать workload identity либо secret-manager reference;
- message `data` schema versioned и содержит только scalar routing hints;
- provider message ID и safe error category сохраняются в dispatch ledger;
- token refresh/rebind account-scoped;
- Android/iOS provider behavior проверяется отдельно;
- FCM не должен преобразовывать protected notification в plaintext preview.

## 16. Calls and signaling

### 16.1 Authoritative state

Пример допустимых state paths:

- `initiated -> ringing -> active -> completed`;
- `initiated/ringing -> declined|canceled|missed|failed`.

Terminal state никогда не регрессирует. REST, main WS, signaling WS, PushKit/APNs, CallKit/Telecom должны сходиться к одной `state_version`.

### 16.2 PROPOSED `/calls/start` v2

Required:

- `client_operation_id <= 128 ASCII`;
- matching `Idempotency-Key`;
- caller owner/device from session;
- peer/chat/call type/offer digest binding;
- same operation/payload => same `call_id`;
- changed payload => `409`;
- response `call_id,status,terminal,state_version,created_at`;
- operation journal не содержит raw SDP.

Добавить:

`GET /calls/operations/{client_operation_id}`

Он возвращает `200/202/404/409/410`, всегда account-scoped и `private,no-store`. Lost start response не должен создать ghost ringing call.

### 16.3 Delivery ACK

Authenticated identity: call + callee account + device session + surface. Native/PushKit identity: call + one-time delivery-secret identity.

- exact duplicate => `200 duplicate/noop`;
- wrong/expired/changed replay => `403/410`;
- ACK не регрессирует call state;
- secret хранится только hash/encrypted capability;
- raw secret отсутствует в log/error/audit.

### 16.4 Setup/reconnect

`GET /calls/{id}/setup` возвращает `call_id,status,terminal,state_version,updated_at,expires_at` и только authorized setup material. При signaling disconnect клиент ждёт grace и сверяется с setup; transport disconnect сам по себе не terminal.

Call signaling frames typed и bounded: offer/answer/ICE/reject/hangup/ping/pong. Redirect запрещён. Candidate/SDP sizes bounded. Ephemeral signaling восстанавливается через REST truth.

### 16.5 Calls acceptance

- start response loss => один call/ringing/push;
- 100 concurrent same operation => один call;
- changed peer/type/offer => conflict;
- answer/reject/timeout race => один terminal state;
- duplicate ACK => no-op;
- reconnect/error/nonterminal setup сохраняет active call;
- Android/iPhone/Web physical Wi-Fi/LTE/background/lock/headset/TURN matrix;
- group rooms disabled до participant arbitration, reconnect/glare, moderation и privacy/E2EE decision.

## 17. Stories, communities, search and business

### 17.1 Stories

- create имеет stable operation identity;
- media claim transactionally связан со story;
- server time определяет expiry;
- view/reaction/reply duplicate safe;
- viewers/reactions cursor-paginated и privacy-filtered;
- expired/deleted story имеет tombstone и не resurrect-ится late event;
- archive и media retention отдельно утверждены Product/Legal.

Текущий baseline имеет `GET /stories/me/archive`,
`GET /stories/{story_id}/views` и `GET /stories/{story_id}/reactions`; native
iOS уже ожидает эти surfaces. Для production:

- archive доступен только owner и имеет cursor pagination вместо потенциально
  неограниченного массива;
- viewers/reactions доступны только согласно owner/admin/privacy policy;
- view unique/idempotent по story+viewer согласно product semantics;
- blocked/excluded/expired viewer не может получить story по известному ID или
  старому signed URL;
- owner hide/delete немедленно отзывает новые media capabilities;
- story reply atomically создаёт/находит правильный chat/message;
- story `views_count` и viewer page имеют согласованный as-of/version contract;
- cleanup worker учитывает archive, repost, moderation/legal hold и media refs.

### 17.2 Communities

- role проверяется в commit transaction;
- topics/events/polls/publications versioned;
- vote/RSVP unique per account согласно policy;
- publication decision auditable;
- slow mode имеет authoritative DB timestamp, Redis только optimization;
- approved publication и resulting message связаны atomically;
- stale moderator role не проходит.

### 17.3 Search/contacts

- email/phone enumeration запрещён;
- contact batch bounded до DB work;
- result не даёт access к entity без отдельного membership check;
- opaque cursor связан с query/filters/account;
- deletion tombstone обновляет search index;
- E2EE ciphertext/drafts/protected content не индексируются.

### 17.4 Business, scheduling and reminders

- labels/quick replies account-scoped/revisioned;
- broadcast/scheduled operation имеет stable occurrence/operation ID;
- UTC instant + original timezone + явная DST policy;
- worker uses lease/fencing and creates one result message;
- cancel/edit/send race uses revision CAS;
- general recurrence остаётся disabled до отдельного contract.

### 17.5 UGC moderation, reports, blocks и abuse response

Публичный мессенджер должен иметь работающий server-side moderation flow, а не
только кнопку в iOS:

- `POST /users/{user_id}/report`;
- `POST /chats/{chat_id}/report`;
- `POST /chats/{chat_id}/messages/{message_id}/report`;
- `GET /users/me/moderation-reports`;
- appeal route и отдельные admin queue/actions;
- block/unblock user;
- spam/rate/reputation controls;
- policy для illegal/CSAM/extremism/self-harm threats и emergency escalation;
- published contact и response SLA.

Report должен иметь stable ID, category enum, bounded comment, immutable target
references, reporter/subject ownership, status, timestamps и appeal state.
Evidence media/content не копируется без необходимости и имеет отдельный
encrypted access-controlled retention/legal-hold policy.

Block должен немедленно применяться к новым direct messages, calls, invites,
story visibility, contact discovery и push dispatch. Поздний worker или cached
membership не должен обходить block. Block list и report status не раскрывают
лишнюю информацию другой стороне.

Admin tooling:

- MFA/step-up и least privilege;
- every view/action audited;
- no silent impersonation;
- reason, policy version, reviewer and timestamps required;
- bounded export with watermark;
- appeal and false-positive correction;
- SLA dashboards/alerts;
- staff actions никогда не выполняются через mobile public admin route без
  отдельного network/workload boundary.

## 18. Billing and entitlements

Текущий snapshot содержит product, Apple/Google verification, web/YooKassa, channel access и entitlement routes. Production authority не доказана.

Требования:

- provider transaction ID — idempotency identity;
- receipt проверяется server-to-provider;
- duplicate webhook/verify создаёт одну ledger entry;
- webhook signature/timestamp проверяется до projection;
- account из client body не выбирает grant recipient;
- currency/minor units from trusted provider;
- refund/chargeback/grace/expiry versioned;
- entitlement mutation создаёт durable invalidation;
- provider secrets только Secret Manager;
- Wallet/Stars нельзя моделировать как entitlement: для них нужен отдельный ledger contract.

### 18.1 StoreKit 2 и App Store Server Notifications V2

Для iOS public release требуется один из двух вариантов: полностью скрыть
billing/purchase surfaces либо реализовать весь flow ниже.

Существующие mobile-facing routes:

```text
GET  /billing/products
POST /billing/apple/verify
POST /billing/apple/restore
GET  /users/me/entitlements
```

Нужно добавить/зафиксировать server-to-server endpoint, например:

```text
POST /billing/apple/notifications/v2
```

Требования:

- принимать App Store Server Notifications только V2;
- валидировать `signedPayload` как JWS, включая certificate chain/signature;
- валидировать `bundleId == com.nexuscorp.chat`, environment и production
  `appAppleId`;
- валидировать вложенные `signedTransactionInfo` и `signedRenewalInfo`;
- дедупликация по notification/transaction identity;
- initial transaction связывается с authenticated Nexus account через
  `/billing/apple/verify`; account ID из произвольного client/webhook body не
  является authority;
- `originalTransactionId` является стабильной subscription lineage identity;
- restore повторно строит entitlement projection из Apple-authoritative
  transactions, а не выдаёт entitlement по локальному флагу;
- обрабатывать purchase, renewal, billing retry/grace, expiry, revoke, refund,
  upgrade/downgrade и family-sharing status согласно актуальному Apple enum;
- неизвестный новый notification type сохраняется безопасно и вызывает
  reconciliation, а не выдачу/отзыв entitlement по догадке;
- duplicate/out-of-order notifications не регрессируют entitlement version;
- raw signed payload/receipt/user PII не попадают в обычные логи;
- sandbox и production notifications/transactions не смешиваются;
- настроить test notification и зафиксировать успешный run record;
- на успешно обработанный notification отвечать допустимым 2xx; при временной
  ошибке вернуть retryable 5xx, а не ложный success;
- App Store Server API credentials хранятся только в Secret Manager;
- provider reconciliation job регулярно проверяет расхождения ledger и
  entitlement projection.

Apple описывает V2 notification как подписанный JWS `signedPayload`; V1
deprecated:
[Receiving App Store Server Notifications](https://developer.apple.com/documentation/appstoreservernotifications/receiving-app-store-server-notifications),
[App Store Server Notifications V2](https://developer.apple.com/documentation/appstoreservernotifications/app-store-server-notifications-v2).

Web/YooKassa/channel checkout остаётся server-gated и не включается для iOS
storefront, пока Legal/App Review policy не разрешает конкретный flow.

## 19. Bots, Mini Apps, Gifts, Wallet и другие отсутствующие domains

В текущем OpenAPI нет достаточного production contract для:

- bot identity/verification/commands/buttons/conversation lifecycle;
- Mini App launch/origin/session/data bridge;
- gifts catalog/inventory/ownership/send/craft;
- Wallet/Stars balance/ledger/spend/refund;
- полного custom emoji contract;
- некоторых structured send types, если schema остаётся untyped.

До versioned contract:

- production adapters отсутствуют;
- mock доступен только Debug/Test;
- UI показывает typed unavailable либо скрывает действие;
- generic arbitrary JSON/URL не используется как «временное решение»;
- success/inventory/balance нельзя эмулировать в Release.

Backend owner должен на каждый новый domain предоставить data model, ownership, idempotency, abuse/refund/moderation, retention, REST/WS/push events, old-client fallback и negative fixtures.

## 20. E2EE — fail-closed release gate

Server может реализовать public key directory и ciphertext envelope storage, но capability остаётся disabled.

Обязательные свойства:

- device identity/version/revocation;
- signed prekey validation;
- one-time prekey atomic single claim;
- exact recipient device fanout;
- same `client_temp_id` + exact ciphertext fanout => duplicate success;
- changed fanout/TTL/recipient set => `409`;
- no plaintext fallback;
- `e2ee_wake` не содержит chat/message/sender/plaintext/key metadata;
- mismatch protocol/ABI/schema => `426`;
- logs/errors не содержат ciphertext/key/signature/device inventory;
- tombstones предотвращают identity/key resurrection.

Production enablement требует одновременно:

- client readiness true в отдельном reviewed release;
- authenticated staging contract evidence;
- independent crypto/security review;
- exact Rust/source/binary provenance;
- physical Android -> iPhone и iPhone -> Android vectors;
- tamper/replay/identity-change/rollback/crypto-erasure tests;
- signed Product/Security/Backend/iOS/Android acceptance.

## 21. Remote rollout/kill switch

Client Phase A сейчас release-inactive и unlinked. Backend пока не должен пытаться активировать его.

Перед первым network wiring нужны:

- exact versioned endpoints;
- compiled production `kid`/public key shipped заранее;
- HSM-only Ed25519 signing authority;
- strict signed global/account manifests;
- environment/platform/bundle/build/account/time binding;
- monotonic version and equal-version ABA protection;
- sticky disable that expiry cannot lift;
- safe fallback approved Product/Security;
- central generation/lease-aware runtime owner;
- cache/watermark crash tests;
- disable/recovery drill.

Push/WS могут только invalidate и инициировать exact GET; они не несут remote command/config authority.

## 22. Secrets, KMS, TLS and network security

### 22.1 Secrets

- Secret Manager/Vault, workload identity и short-lived access;
- GitHub/CI cloud auth через OIDC, не permanent cloud keys;
- separate namespaces/keys per environment and purpose;
- no secrets in Git, image layers, build args, manifests, logs or evidence;
- inventory owner/rotation/last-used/expiry for every secret;
- automatic rotation where supported;
- break-glass requires two-person approval and immutable audit;
- old APNs/Figma incidents закрываются provider-side revoke evidence, не только repo scan.

Отдельные keys:

- access/session signing;
- rollout Ed25519 signing;
- backup encryption;
- DB/object field-envelope encryption;
- signed-media capability;
- webhook/provider secrets.

Production rollout private key только HSM/signing service. Backend получает sign permission, но не raw private key.

### 22.2 Token storage

- OTP/code только keyed verifier/HMAC + TTL + attempts;
- refresh tokens only hash/family/generation/reuse history;
- provider/device tokens encrypted for delivery + keyed hash for equality;
- one-time delivery capabilities hash/encrypted;
- bearer/access tokens short-lived and audience-scoped;
- proxy sanitizes spoofable forwarded/auth headers;
- refresh rotation/reuse detection обязательны для public mobile clients.

### 22.3 TLS/network

- TLS 1.3 preferred, 1.2 minimum;
- exact DNS/hostname verification;
- PostgreSQL `verify-full`;
- Redis/object/queue TLS;
- service-to-service mTLS or equivalent workload identity;
- WAF/body/rate limits at edge and application;
- egress allowlist for providers;
- DB/cache/admin networks private;
- certificate expiry alerts at 30/14/7 days;
- authenticated API/WebSocket redirect denied;
- network policy prevents CI/mock from reaching production.

## 23. Rate limits and abuse protection

Конкретные production limits утверждаются после load/abuse tests. Начальная staging baseline, помеченная `PROPOSED`:

| Route | Baseline |
| --- | --- |
| `/send-code` | resend 30s; escalation 60s; 5/hour per email+device; 20/hour per IP bucket |
| `/verify-code` | 6 attempts/challenge; challenge TTL 5 min |
| `/set-profile` | 10/hour per temporary session |
| `/refresh-token` | 30/hour per session/device |
| `/users/me` | 60/minute, burst 10 |

Limits комбинируются по challenge, email HMAC, network/IP bucket, device, session и account risk. Ответы не раскрывают существование email/account. `429` всегда имеет typed code и `Retry-After`.

Limiter outage policy:

- sensitive unauthenticated mutations fail conservatively;
- authenticated reads не должны ложно отвечать `401`;
- message/upload limits используют operation/byte quotas;
- WebSocket ограничивает connections, frames, durable operations и live buffer;
- provider/webhook limits отдельны и signature-aware.

## 24. Redis, queues and workers

Redis — rebuildable cache/ephemeral coordination, не authority.

Допустимые namespaces:

- presence/typing short TTL;
- socket ownership + fencing epoch;
- rate-limit buckets с HMAC subject;
- bounded public/catalog/ICE cache;
- ephemeral call signaling strict TTL;
- outbox worker wake hint.

Нельзя хранить только в Redis:

- session validity;
- call terminal state;
- message/outbox;
- event cursor;
- scheduled job;
- media ownership;
- prekey claim;
- moderation evidence;
- rollout watermark.

Worker classes:

1. realtime fanout;
2. push dispatch;
3. auth email;
4. media scan;
5. media transcode;
6. scheduled messages;
7. call timeout/recovery;
8. retention GC;
9. account deletion;
10. audit/evidence export.

Каждый worker:

- получает job из PostgreSQL transactional outbox;
- claim через lease + monotonic fencing token;
- duplicate-safe provider inbox/idempotency;
- retry с тем же event/operation ID;
- bounded exponential backoff;
- terminal/nonterminal safe machine codes;
- dead-letter без content/secrets;
- crash tests до/после каждого external side effect.

## 25. Object storage and CDN

- private buckets only;
- opaque server-generated object keys;
- KMS/server-side encryption;
- size/SHA-256 verified in DB;
- quarantine before MIME/decoder/AV validation;
- variants refer to stable media document;
- short-lived signed capabilities;
- reference graph and owner checked before issuance;
- object versioning/checksum inventory;
- lifecycle policy согласована с DB retention;
- protected/E2EE media disabled until separate accepted contract.

Рекомендуемые prefixes: `quarantine/`, content-addressed originals, document/revision variants. Prefix не является authorization.

GC sequence:

1. mark DB candidate;
2. verify no active reference/claim/hold/in-flight lease;
3. delete object idempotently;
4. mark blob deleted;
5. retain safe tombstone;
6. retry timeout/missing safely.

Удаление object до проверки DB graph запрещено.

## 26. Observability and privacy-safe support

OpenTelemetry/structured telemetry использует allowlist fields.

Разрешено:

- route template, status class, safe machine code;
- latency and retry bucket;
- environment/build/contract/catalog version;
- random trace/span ID;
- categorical recovery/outcome;
- queue depth, lag, counts and age buckets.

Запрещено:

- email/OTP/tokens/account/user/device IDs/raw IP;
- headers/query/body/signed URL;
- message/profile/draft text or filename;
- SDP/ICE/delivery secret;
- ciphertext, key, envelope, signature;
- raw provider/server exception.

Dashboards:

- OTP accepted -> profile ready latency;
- `post_verify_me_401_total`;
- `accepted_code_without_session_total`;
- refresh reuse/revoke;
- REST latency/error/rate-limit;
- WS connected/replay/reset/unacked poison;
- outbox age/dead letters;
- push provider outcomes;
- upload scan/claim/orphan/GC;
- call state divergence/reconnect;
- DB/Redis pool/replication lag;
- deletion backlog;
- backup age/restore status;
- rollout signature/replay rejection.

Immediate stop alert if fresh-token `/users/me` returns 401/404 after accepted verify or if accepted code has no durable session.

Support tooling:

- lookup only by privacy-safe trace ID;
- role-based staff access and MFA/step-up;
- no raw token/SDP/ICE/ciphertext/signed-URL endpoints;
- every allow/deny action audited;
- export redacted and time-bounded;
- no silent impersonation.

## 27. Backup, disaster recovery, retention and deletion

Proposed targets to sign with SRE/Product/Security:

| Domain | RPO | RTO |
| --- | --- | --- |
| auth/session/rollout metadata | <=5 min | <=30 min |
| profile/messages/control DB | <=5 min | <=60 min |
| media object storage | <=15 min | <=4h |

Implementation:

- PostgreSQL continuous WAL/PITR + encrypted immutable snapshots;
- object versioning/replication + checksum inventory;
- Redis rebuilds from authority;
- KMS recovery and two-person break-glass;
- monthly selective restore;
- quarterly full restore;
- half-year region failover;
- isolated restore environment without production email/push/provider credentials.

Proposed retention baseline requiring Legal/Security sign-off:

| Data | Baseline |
| --- | --- |
| OTP challenge | 5 min; bounded abuse tombstone 24h |
| session/refresh security tombstone | 90d after revoke/expiry, subject to policy |
| realtime replay | 14d current baseline |
| event catalog artifact | replay window +30d |
| push dispatch dedupe | replay window +24h |
| unclaimed upload | >=7d |
| resumable session | >=24h inactivity |
| message/E2EE idempotency | >=30d and not shorter than object/tombstone |
| call operation/tombstone | >=7d proposed |
| application logs | 14d hot +30d restricted proposed |
| security/audit events | 365d proposed |
| user-data backups | <=35d proposed unless legal hold |

Account deletion:

- sessions and push/VoIP/E2EE device admission close immediately;
- durable resumable deletion journal;
- primary purge/anonymization target <=24h proposed;
- backup restore reapplies deletion ledger before serving traffic;
- per-account crypto erasure where immutable backup prevents immediate byte deletion;
- every table/bucket/log has purpose, owner, TTL and legal-hold rule;
- no indefinite `configurable` retention.

## 28. CI/CD, IaC and supply chain

Pipeline order:

1. lint/type/unit/property tests;
2. OpenAPI/event catalog validation and breaking diff;
3. migration fresh/upgrade/production-shaped tests;
4. secret scan current tree/history/artifacts;
5. SAST/dependency/license/container/IaC scans;
6. tenant/idempotency/auth race/fault tests;
7. build one immutable OCI image;
8. generate SBOM and provenance;
9. sign digest/attestation through workload identity/HSM;
10. deploy exact digest to staging;
11. run black-box contract/load/chaos/device gates;
12. promote same digest to production through protected approval.

Rules:

- CI actions pinned by commit SHA;
- least privilege/OIDC;
- image non-root/read-only FS/drop capabilities;
- admission accepts only signed approved digest;
- IaC is authoritative, manual drift fails gate;
- production deploy cannot rebuild artifact;
- critical/high vulnerabilities block unless signed time-bounded exception;
- WebRTC binary separately requires source revision, patches, recipe, SBOM, signature and reproducibility evidence.

## 29. Staging fixtures, fault injection, load and chaos

Synthetic personas:

- existing active account;
- registration before/after profile;
- blocked/revoked/deleted/expired session;
- rate-limited challenge;
- three accounts one device;
- A/B cross-owner negative pair;
- 1k chats/100k messages account;
- push/call sandbox pair;
- Android/iPhone two-device E2EE pair, feature disabled except test lab;
- delayed profile/cache/Redis failure persona.

Fixture reset deterministic/idempotent. Email goes only to controlled mail sink. Seed endpoint is staging service identity only and absent from production routing.

Fault matrix:

- lost response after commit;
- DB failover/replica lag/pool exhaustion;
- Redis flush/outage/lag;
- worker kill before/after effect;
- queue duplicate/reorder;
- object-store timeout;
- SMTP/provider delay/duplicate/failure;
- APNs/FCM invalid token/transient error;
- WebSocket disconnect/replay/reset/poison event;
- upload offset/checksum/expiry/account switch;
- call setup/signaling/network change;
- KMS timeout/rotation denial;
- clock skew;
- region recovery.

Load gates:

- 2x expected peak for 1h;
- 5x burst for 5m;
- 24h soak;
- 10,000 verify -> immediate `/users/me`, fresh 401 exactly zero;
- concurrent refresh;
- WS reconnect/replay storm;
- timeline/search pagination at target dataset;
- uploads/calls/push provider-safe sandbox load.

## 30. Acceptance matrix

Минимальные mandatory tests:

| ID | Проверка |
| --- | --- |
| `BE-AUTH-001` | verify commit/lost response => exactly one recoverable session |
| `BE-AUTH-002` | 10k verify -> `/users/me`, zero fresh 401/404 |
| `BE-AUTH-003` | concurrent refresh rotation/reuse/account isolation |
| `BE-TENANT-001` | account A cannot read/mutate/learn B under API and workers |
| `BE-IDEM-001` | 100 same-key/same-payload => one mutation, same receipt |
| `BE-IDEM-002` | same key/changed payload => conflict, zero secondary mutation |
| `BE-OUTBOX-001` | crash around commit/publish loses neither mutation nor event |
| `BE-RT-001` | duplicate/out-of-order/page replay preserves cursor/ACK |
| `BE-RT-002` | poison safe unknown vs malformed quarantine/reset |
| `BE-RT-003` | Redis loss reconstructs from PostgreSQL |
| `BE-MSG-001` | sequence monotonic, lost send receipt recovers |
| `BE-MEDIA-001` | upload duplicate/lost response/cross-account |
| `BE-MEDIA-002` | GC never deletes claimed/in-flight/referenced blob |
| `BE-MEDIA-003` | resumable offset/checksum/401/account-switch |
| `BE-PUSH-001` | alert/silent duplicate and exact owner/device binding |
| `BE-PUSH-002` | invalid token removes exact binding only |
| `BE-CALL-001` | lost start response => one call |
| `BE-CALL-002` | answer/reject/timeout => one monotonic terminal state |
| `BE-STORY-001` | expired/excluded story inaccessible by known ID/URL |
| `BE-E2EE-001` | one OTK claim, exact fanout, no plaintext/private key |
| `BE-MIG-001` | fresh/upgrade/backfill resume and schema drift gate |
| `BE-RET-001` | fake-clock GC respects retention/holds/leases |
| `BE-AUDIT-001` | correlatable safe events, forbidden data scan zero |
| `BE-BACKUP-001` | PITR restore preserves rows/references/object checksums |
| `BE-DEVICE-001` | signed Android/iPhone push/call/background matrix |

Каждый run record содержит UTC, environment ID, backend commit/image, migration/OpenAPI/catalog hashes, app/device artifacts, sanitized fixture/trace IDs, result, deviations and required approvals.

## 31. Порядок реализации

### Phase 0 — containment and evidence

- revoke/rotate exposed APNs/Figma credentials;
- inventory exact backend repo/runtime/DB head;
- secret/history/artifact scan;
- freeze current contract hashes;
- supply missing migration chain;
- establish owners and stop criteria.

### Phase 1 — environment foundation

- local/CI/integration/staging isolation;
- IaC, Secret Manager, KMS, TLS;
- PostgreSQL/Redis/object store/queue;
- observability, backup, restore and synthetic fixtures;
- contract lint/diff CI.

### Phase 2 — identity P0

- typed auth responses/errors;
- verify read-after-write invariant;
- refresh rotation/reuse;
- exact account ID policy;
- session/device/push binding;
- profile/settings/deletion;
- 10k recovery and chaos gate.

### Phase 3 — core messaging

- chat/membership revisions;
- message idempotency/sequence/tombstones;
- media foreground receipt/atomic claim;
- transactional outbox;
- REST pagination/high-water;
- client fixture conformance.

### Phase 4 — realtime and push

- event catalog/journal/targets;
- replay/ACK/reset/quarantine;
- push dispatch ledger and canonical payload;
- signed device tests.

### Phase 5 — transfers and calls

- resumable upload v1;
- media range/refresh/GC;
- call start operation lookup;
- ACK/setup convergence;
- TURN and Android/iPhone matrix.

### Phase 6 — extended product

- stories/community/business/scheduling/billing runtime qualification;
- only then new bots/gifts/wallet/custom emoji contracts;
- no Release mock success.

### Phase 7 — gated security features

- remote rollout central lease/runtime transitions and drill;
- E2EE independent review/physical interop;
- WebRTC provenance;
- production enable only after signed gates.

## 32. Первые 15 рабочих дней backend-разработчика

1. Days 1-2: backend repo/runtime/schema inventory, owners, current
   `alembic current`, schema-only inventory и непрерывность revisions до `0061`.
2. Days 3-4: immutable contract/environment manifest and SHA-256 baseline.
3. Days 5-6: OpenAPI lint — typed responses/errors/headers/limits report.
4. Days 7-8: local/CI PostgreSQL+Redis+object-store stack, fresh migration run.
5. Days 9-10: auth verify/session read-after-write fault suite and fix.
6. Day 11: refresh rotation/reuse/concurrency.
7. Day 12: tenant A/B DB/API negative tests.
8. Day 13: transactional idempotency/outbox skeleton.
9. Day 14: deterministic REST/WS/push fixture runner.
10. Day 15: staging readiness review, evidence bundle and next-phase estimate.

Первый milestone принят только если fresh migration green, typed auth fixture published, 10k recovery has zero fresh 401, tenant negatives pass and no secret appears in evidence.

## 33. Definition of Done backend/platform

- dedicated staging isolated from production;
- full Alembic chain and verified migration head;
- immutable OpenAPI/event/error/push/call/retention artifacts;
- typed success/error schemas instead of unexplained `{}`/all-422;
- contract hashes and supported builds published;
- tenant/RLS and A/B negatives green;
- auth read-after-write/recovery race green;
- idempotency/outbox/replay/fault matrix green;
- media/call/push server tests green;
- telemetry redaction corpus zero findings;
- secrets/KMS/TLS/IaC/admission policies verified;
- backup/restore/DR and deletion-after-restore rehearsed;
- same signed OCI digest promoted from staging;
- signed-device Android/iPhone evidence attached where required;
- E2EE/rollout remain disabled until their independent gates;
- every external credential/provenance blocker has signed closure or remains release HOLD.

## 34. Что backend-разработчик должен вернуть команде

Папка/артефакт без secrets:

```text
backend-handoff/
  MANIFEST.json
  SHA256SUMS
  openapi.json
  error-catalog.json
  event-catalog.json
  endpoint-runtime-status.csv
  capability-matrix.json
  push-schemas/
    regular-apns-v1.json
    silent-apns-v1.json
    fcm-data-v1.json
    voip-apns-v1.json
  call-protocol/
  retention.json
  environment-staging.json
  environment-production.json
  deployment-receipts/
  migrations/
    chain-manifest.json
    fresh-upgrade-restore-results/
  fixtures/
  junit/
  evidence/
    auth/
    tenant-isolation/
    idempotency-outbox/
    websocket/
    media/
    push/
    calls/
    stories/
    billing/
    moderation/
    load-soak-chaos/
    signed-device-matrix/
  runbooks/
    deploy.md
    rollback.md
    incident.md
    backup-restore.md
    account-deletion.md
  web/
    apple-app-site-association.json
    public-urls.json
  sbom/
  provenance/
```

`MANIFEST.json` включает contract ID, UTC, commit, OCI digest, migration head, artifact hashes, supported builds и статусы `verified/proposed/open/external-blocker`.

Минимальная форма `MANIFEST.json`:

```json
{
  "handoff_version": 1,
  "environment": "staging",
  "environment_id": "<non-secret-id>",
  "generated_at": "<RFC3339 UTC>",
  "backend_commit": "<40-char-sha>",
  "images": [
    {"service": "api", "digest": "sha256:<digest>"},
    {"service": "worker", "digest": "sha256:<digest>"},
    {"service": "migrate", "digest": "sha256:<digest>"}
  ],
  "contract_id": "nexus-native-backend-delta/1",
  "contract_version": 1,
  "openapi_sha256": "<sha256>",
  "event_catalog_version": "catalog-v1",
  "event_catalog_sha256": "<sha256>",
  "migration_head": "0061_nexus_party_birthday-or-newer-versioned-head",
  "supported_ios_builds": {"minimum": 257, "maximum": null},
  "capabilities": {
    "message_push": "verified-or-disabled",
    "voip_push": "verified-or-disabled",
    "calls_1to1": "verified-or-disabled",
    "resumable_upload": "verified-or-disabled",
    "billing_apple": "verified-or-disabled",
    "e2ee": "disabled",
    "remote_rollout": "disabled"
  },
  "acceptance": {
    "status": "PASS|HOLD",
    "report_sha256": "<sha256>",
    "approved_by": ["backend", "sre", "security", "ios"]
  }
}
```

`endpoint-runtime-status.csv` должен иметь колонки:

```text
method,path,status,auth,roles,idempotency,pagination,rate_limit,
success_schema,error_schema,staging_test_id,supported_builds,notes
```

Все SHA-256 из `SHA256SUMS` перепроверяются одной командой. Handoff ZIP
получает собственный SHA-256. Test account delivery instructions передаются
отдельно от ZIP.

Ни один secret/value/token/user dump не входит в этот handoff.

## 35. Источники внутри workspace

- `backend-contract-20260812/normalized/openapi.json`;
- `backend-contract-20260812/normalized/IOS_BACKEND_HANDOFF.md`;
- `backend-contract-20260812/normalized/IOS_BACKEND_ROUTE_CATALOG.md`;
- `backend-contract-20260812/normalized/IOS_BACKEND_ACCEPTANCE_STATUS.md`;
- `backend-contract-20260812/normalized/IOS_BACKEND_RELEASE_RUNBOOK.md`;
- `nexus-chat-swift/Docs/backend/NATIVE_SWIFT_BACKEND_DELTA_2026-08-10.md`;
- `nexus-chat-swift/Docs/Quality/SERVER_HANDOFF_REQUEST_RU.md`;
- `nexus-chat-swift/Docs/final/RELEASE_BLOCKERS.md`;
- `nexus-chat-swift/Docs/final/SECURITY_REPORT.md`.

Если prose, OpenAPI, migration или runtime расходятся, backend owner выпускает новый versioned contract artifact и explicit sign-off. Молчаливое «подогнать клиент» запрещено.

## 36. Доступы, которые нужно выдать разработчику

Без этих доступов он может подготовить только mock/contract QA, но не подключить реальный backend:

1. backend repository URL, default branch, protected branch rules и exact current commit;
2. CI read/run и право создавать PR без доступа к production secrets;
3. IaC repository и staging workspace;
4. staging Kubernetes/container platform namespace;
5. staging PostgreSQL schema owner/migrator через short-lived identity;
6. read-only schema inventory и `alembic current` production, без user rows;
7. staging Redis/object-store/queue endpoints через workload identity;
8. secret-manager references и policies, но не значения в handoff;
9. APNs/FCM sandbox project authority и provider audit access;
10. SMTP/mail-sink sandbox;
11. DNS/TLS staging ownership;
12. observability dashboards и redacted logs/traces;
13. synthetic account seed/reset service;
14. incident references для APNs/Figma rotation;
15. Security, SRE, iOS, Android и Product approvers.

До прохождения staging gates не выдавать:

- production database write access;
- raw production dumps;
- production private keys;
- unrestricted provider administrator role;
- rollout HSM private-key export;
- E2EE user private material, которого у backend вообще не должно быть.

## 37. Рекомендуемая последовательность PR

| PR | Scope | Merge gate |
| --- | --- | --- |
| `BE-001` | contract/environment manifest + hash tool | deterministic output, secret scan |
| `BE-002` | OpenAPI typed error/response foundation | breaking diff + fixtures |
| `BE-003` | local/CI PostgreSQL/Redis/object/queue stack | one-command isolated run |
| `BE-004` | migration chain through `0061` + migration CI | fresh/upgrade/restore green |
| `BE-005` | verify-code/session read-after-write P0 | 10k zero fresh 401/404 |
| `BE-006` | refresh rotation/reuse/session revoke | concurrency/fault/account tests |
| `BE-007` | tenant ownership + RLS defense | A/B negative DB/API suite |
| `BE-008` | idempotency journal + transactional outbox | crash/duplicate/conflict suite |
| `BE-009` | message sequence/tombstone/receipt | lost-response and reorder suite |
| `BE-010` | realtime catalog/journal/ACK/replay/reset | poison/reset/Redis-loss suite |
| `BE-011` | push binding/dispatch ledger | provider sandbox + exact owner tests |
| `BE-012` | foreground media receipt/atomic claim/GC | storage/AV/response-loss suite |
| `BE-013` | resumable upload v1 | offset/checksum/expiry/account switch |
| `BE-014` | call start operation + setup/ACK | one-call convergence suite |
| `BE-015` | stories/community/scheduling runtime qualification | role/idempotency/expiry tests |
| `BE-016` | billing provider ledger | signature/replay/refund tests |
| `BE-017` | observability/redaction/SLO/runbooks | secret canary zero leakage |
| `BE-018` | backup/DR/deletion-after-restore | signed restore evidence |
| `BE-019` | signed device staging matrix | iOS/Android/Backend approvals |

Каждый PR малый и вертикальный. Нельзя объединять schema migration, auth rewrite, media GC и rollout activation в один change set.

## 38. Производительность, доступность и capacity gates

Ниже стартовые release targets. Backend/SRE может предложить другие значения,
но они должны быть утверждены письменно и проверены на production-like staging.

| Метрика | Release target |
| --- | --- |
| REST/control-plane availability | `>=99.9%` за rolling 30d, исключая утверждённое окно |
| Auth/session availability | `>=99.95%` |
| Ordinary cached/read REST | p50 `<=150 ms`, p95 `<=400 ms`, p99 `<=1000 ms` |
| Auth/profile/mutation REST | p95 `<=800 ms`, p99 `<=1500 ms` |
| Message commit без media upload | p95 `<=500 ms`, p99 `<=1200 ms` |
| Commit -> realtime enqueue | p95 `<=250 ms`, p99 `<=1000 ms` |
| Main WS connect + accepted handshake | p95 `<=1 s` |
| Resume до 1000 durable events | p95 `<=2 s` |
| Push provider enqueue после commit | p95 `<=1 s`; provider delivery отдельно |
| Call start/setup REST | p95 `<=700 ms`, p99 `<=1500 ms` |
| Signaling frame server transit | p95 `<=200 ms` внутри основного региона |
| Signed media first byte | p95 `<=500 ms`, CDN cache state указывать |
| Critical durable queue oldest age | steady-state `<5 s`, alert `>=30 s` |
| PostgreSQL replication lag | steady-state `<2 s`; auth read-your-writes идёт primary |
| Lost committed mutation/event | ровно `0` |
| Cross-account disclosure | ровно `0` |
| Fresh-token immediate /users/me 401/404 | ровно `0` из 10 000 |

Load profile перед release:

- один час на `2x` ожидаемого peak;
- пять минут на `5x` burst;
- 24-часовой soak;
- WS reconnect storm;
- массовый refresh-token race;
- chat history/search на аккаунте с 100k messages;
- media load только через provider-safe staging limits;
- два реальных клиента в условиях Wi-Fi/LTE switch, background и kill.

Отчёт обязан показывать dataset, concurrency, RPS, WS connections, byte
throughput, p50/p95/p99, error classes, queue age, DB/Redis/object-store
saturation и обнаруженные bottlenecks. Среднее время без percentiles не
принимается.

## 39. Полный baseline-каталог HTTP operations

Источник списка — immutable OpenAPI handoff 0061 с SHA-256
`6afaeafb463abe8c8fc35b573a02c8d763581d8f1ba72030fbb18dc833b66db0`.
Пути ниже записаны так, как находятся внутри OpenAPI. Во внешнем production
origin к ним добавляется `/api`.

Backend должен вернуть по каждой operation:

- `IMPLEMENTED_AND_DEPLOYED`, `IMPLEMENTED_DISABLED`, `NOT_IMPLEMENTED`
  или `DEPRECATED`;
- required auth/scope/role;
- request/response/error schema names;
- idempotency и retry policy;
- pagination/limits;
- staging test ID;
- supported app build range;
- runtime trace/evidence без пользовательских данных.

`/admin/*` и `*/debug*` включены в список только потому, что присутствуют в
baseline OpenAPI. Они не являются mobile contract: в production их нужно
закрыть отдельной staff/workload identity, network policy и MFA/step-up либо
вообще не публиковать через внешний API gateway. Обычный Bearer пользователя
никогда не должен получать к ним доступ.

```text
DELETE /business/customers/{chat_id}/labels/{label_id}
DELETE /business/labels/{label_id}
DELETE /business/quick-replies/{reply_id}
DELETE /calls/collaboration/links/{link_id}
DELETE /calls/history
DELETE /calls/history/{call_id}
DELETE /chat-folders/{folder_id}
DELETE /chats/{chat_id}
DELETE /chats/{chat_id}/autopost-token
DELETE /chats/{chat_id}/history/all
DELETE /chats/{chat_id}/history/me
DELETE /chats/{chat_id}/invites/{code}
DELETE /chats/{chat_id}/members/{user_id}
DELETE /chats/{chat_id}/paid-access/{user_id}
DELETE /chats/{chat_id}/scheduled-posts/{post_id}
DELETE /contacts/{contact_user_id}
DELETE /drafts/{chat_id}
DELETE /gifs/favorites/{library_id}
DELETE /gifs/recent/{library_id}
DELETE /messages/{message_id}
DELETE /messages/{message_id}/pin
DELETE /passkeys/{credential_record_id}
DELETE /prekeys/devices/current
DELETE /reactions/{message_id}
DELETE /reply-reminders/{reminder_id}
DELETE /scheduled-messages/{scheduled_message_id}
DELETE /stickers/favorites/{sticker_id}
DELETE /stickers/packs/{pack_id}
DELETE /stickers/packs/{pack_id}/install
DELETE /stickers/packs/{pack_id}/stickers/{sticker_id}
DELETE /stickers/recent
DELETE /stickers/recent/{sticker_id}
DELETE /stories/{story_id}
DELETE /stories/{story_id}/reaction
DELETE /users/{user_id}/block
DELETE /users/me/account
DELETE /users/me/profile-photos/{photo_id}
DELETE /users/me/push-token
DELETE /users/me/sessions/{session_id}
DELETE /users/me/voip-token
GET /admin/reports
GET /admin/subscriptions
GET /auth/csrf
GET /billing/channel-access/status
GET /billing/google/account-binding
GET /billing/products
GET /billing/web/options
GET /billing/web/status
GET /business
GET /calls/{call_id}/debug
GET /calls/{call_id}/setup
GET /calls/collaboration/links
GET /calls/collaboration/rooms/{room_id}/waiting
GET /calls/debug/{user_id}
GET /calls/history
GET /calls/ice-servers
GET /calls/operations/{client_operation_id}
GET /calls/ringing
GET /chat-folders
GET /chats/
GET /chats/{chat_id}
GET /chats/{chat_id}/analytics
GET /chats/{chat_id}/business-tools
GET /chats/{chat_id}/invites
GET /chats/{chat_id}/join-requests
GET /chats/{chat_id}/members
GET /chats/{chat_id}/scheduled-posts
GET /chats/{chat_id}/theme
GET /chats/by-user/{peer_id}
GET /chats/invite-preview/{code}
GET /chats/message-requests
GET /chats/public/{slug}
GET /chats/saved
GET /chats/search/channels
GET /chats/search/groups
GET /chats/unread/total
GET /community/chats/{chat_id}/events
GET /community/chats/{chat_id}/polls
GET /community/chats/{chat_id}/publications
GET /community/chats/{chat_id}/settings
GET /community/chats/{chat_id}/topics
GET /community/events/{event_id}
GET /community/polls/{poll_id}
GET /community/topics/{topic_id}/messages
GET /contacts/
GET /drafts
GET /drafts/{chat_id}
GET /e2ee/messages
GET /e2ee/messages/{message_id}
GET /files/media/{filename}
GET /gifs/library
GET /gifs/preview/{token}
GET /gifs/status
GET /gifs/sync
GET /health
GET /health/live
GET /health/ready
GET /media/documents/{document_id}
GET /messages/
GET /messages/{chat_id}
GET /messages/{message_id}/ai-jobs/{job_id}
GET /messages/{message_id}/edit-history
GET /messages/by-client-temp-id
GET /messages/locate/{message_id}
GET /messages/search
GET /messages/window/{message_id}
GET /passkeys
GET /prekeys/chats/{chat_id}/devices
GET /prekeys/chats/{chat_id}/devices/{device_id}
GET /prekeys/devices/current
GET /public/capabilities
GET /public/firebase-messaging-config.js
GET /public/firebase-web-config
GET /reply-reminders
GET /scheduled-messages
GET /search
GET /stickers/catalog
GET /stickers/favorites
GET /stickers/installed
GET /stickers/mine
GET /stickers/pack/{pack_id}
GET /stickers/packs
GET /stickers/packs/{pack_id}
GET /stickers/recent
GET /stickers/search
GET /stickers/state
GET /stickers/sync
GET /stories/
GET /stories/{story_id}/reactions
GET /stories/{story_id}/views
GET /stories/me/archive
GET /stories/news-channel
GET /stories/users/{user_id}
GET /users/{user_id}
GET /users/{user_id}/profile-photos
GET /users/{user_id}/status
GET /users/find
GET /users/me
GET /users/me/app-lock
GET /users/me/blocked
GET /users/me/entitlements
GET /users/me/moderation-reports
GET /users/me/notification-settings
GET /users/me/privacy
GET /users/me/profile-photos
GET /users/me/qr
GET /users/me/sessions
GET /users/search
GET /ws/operation-status
HEAD /files/media/{filename}
PATCH /admin/reports/{report_id}
PATCH /business/labels/{label_id}
PATCH /business/quick-replies/{reply_id}
PATCH /business/settings
PATCH /chats/{chat_id}
PATCH /chats/{chat_id}/business-tools
PATCH /chats/{chat_id}/members/{user_id}
PATCH /chats/{chat_id}/notifications
PATCH /community/chats/{chat_id}/settings
PATCH /community/events/{event_id}
PATCH /community/topics/{topic_id}
PATCH /contacts/{contact_user_id}
PATCH /messages/{message_id}
PATCH /stickers/packs/{pack_id}
PATCH /stickers/packs/{pack_id}/stickers/{sticker_id}
PATCH /users/me
POST /admin/subscriptions/{subscription_id}/revoke
POST /admin/subscriptions/grant
POST /auth/logout
POST /billing/apple/restore
POST /billing/apple/verify
POST /billing/channel-access/checkout
POST /billing/google/verify
POST /billing/web/checkout
POST /billing/web/handoff
POST /billing/web/handoff/redeem
POST /billing/yookassa/webhook
POST /business/labels
POST /business/quick-replies
POST /calls/{call_id}/answer
POST /calls/{call_id}/delivered
POST /calls/{call_id}/hangup
POST /calls/{call_id}/ice
POST /calls/{call_id}/native-delivered
POST /calls/{call_id}/native-reject
POST /calls/{call_id}/reject
POST /calls/collaboration/handoff
POST /calls/collaboration/handoff/redeem
POST /calls/collaboration/link-access
POST /calls/collaboration/links
POST /calls/collaboration/rooms/{room_id}/end
POST /calls/collaboration/rooms/{room_id}/waiting/{entry_id}/decision
POST /calls/collaboration/rooms/access
POST /calls/group-room-token
POST /calls/start
POST /chats/
POST /chats/{chat_id}/autopost-token
POST /chats/{chat_id}/broadcasts
POST /chats/{chat_id}/invites
POST /chats/{chat_id}/join
POST /chats/{chat_id}/join-requests/{user_id}
POST /chats/{chat_id}/members
POST /chats/{chat_id}/messages/{message_id}/report
POST /chats/{chat_id}/paid-access/{user_id}
POST /chats/{chat_id}/read
POST /chats/{chat_id}/report
POST /chats/{chat_id}/scheduled-posts
POST /chats/{chat_id}/unread
POST /chats/autopost
POST /chats/join-by-code
POST /chats/message-requests
POST /chats/message-requests/{request_id}
POST /community/chats/{chat_id}/topics
POST /community/events
POST /community/polls
POST /community/polls/{poll_id}/close
POST /community/publications
POST /community/publications/{publication_id}/cancel
POST /community/publications/{publication_id}/decision
POST /community/topics/{topic_id}/messages
POST /contacts/
POST /contacts/sync
POST /e2ee/media/blob
POST /e2ee/media/document
POST /e2ee/messages
POST /e2ee/notification-targets/resolve
POST /files/avatar
POST /files/media-url/refresh
POST /files/upload
POST /gifs/reselect
POST /gifs/search
POST /gifs/trending
POST /invites/{chat_id}/invite-link
POST /invites/join/{token}
POST /link-previews/resolve
POST /messages/
POST /messages/{message_id}/forward
POST /messages/{message_id}/pin
POST /messages/{message_id}/transcription
POST /messages/{message_id}/translation
POST /messages/{message_id}/view
POST /passkeys/authentication/options
POST /passkeys/authentication/verify
POST /passkeys/native/authentication/options
POST /passkeys/native/authentication/verify
POST /passkeys/native/registration/options
POST /passkeys/native/registration/verify
POST /passkeys/registration/options
POST /passkeys/registration/verify
POST /prekeys/chats/{chat_id}/bundles/claim
POST /qr-login/approve
POST /qr-login/poll
POST /qr-login/start
POST /reactions/{message_id}
POST /refresh-token
POST /reply-reminders
POST /scheduled-messages
POST /send-code
POST /set-profile
POST /stickers/packs
POST /stickers/packs/{pack_id}/install
POST /stickers/packs/{pack_id}/publish
POST /stickers/packs/{pack_id}/stickers
POST /stickers/packs/{pack_id}/unpublish
POST /stories/
POST /stories/{story_id}/reaction
POST /stories/{story_id}/reply
POST /stories/{story_id}/view
POST /users/{user_id}/block
POST /users/{user_id}/report
POST /users/2fa/enable
POST /users/2fa/generate
POST /users/logout
POST /users/me/account/deletion/confirm
POST /users/me/account/deletion/request
POST /users/me/app-lock/disable
POST /users/me/app-lock/verify
POST /users/me/moderation-reports/{report_id}/appeal
POST /users/me/profile-photos/{photo_id}/current
POST /users/me/push-token
POST /users/me/sessions/revoke-others
POST /users/me/voip-token
POST /verify-code
PUT /business/customers/{chat_id}/labels/{label_id}
PUT /chat-folders/{folder_id}
PUT /chat-folders/order
PUT /chat-folders/selection
PUT /chats/{chat_id}/theme
PUT /community/events/{event_id}/rsvp
PUT /community/polls/{poll_id}/vote
PUT /drafts/{chat_id}
PUT /e2ee/media/blobs/{blob_id}
PUT /gifs/favorites
PUT /prekeys/devices/current/bundle
PUT /stickers/favorites/{sticker_id}
PUT /stickers/installed/order
PUT /stickers/packs/{pack_id}/stickers/order
PUT /users/me/app-lock
PUT /users/me/notification-settings
PUT /users/me/privacy
```

### 39.1 Отдельные WebSocket endpoints

Они не входят в OpenAPI HTTP-operation count:

```text
WSS /api/ws
WSS /api/ws/
WSS /api/calls/signal
```

Main WS обязан принять только после fail-closed handshake:

```json
{
  "event": "connected",
  "protocol_version": 2,
  "capabilities": ["operation_ack", "event_cursor", "replay"],
  "event_catalog_version": "catalog-v1",
  "contract_ids": ["nexus-native-backend-delta/1"],
  "cursor": 123,
  "resume_from": 120
}
```

Auth для обоих sockets: subprotocol pair `nexus.auth`, затем access token.
Новый iOS не передаёт bearer в URL/query. Token, SDP и ICE не логируются.

### 39.2 Новые обязательные routes, отсутствующие в baseline 0061

Их нельзя считать существующими, пока они не появятся в новом versioned
OpenAPI и staging evidence:

```text
GET    /files/uploads/by-idempotency-key/{key}
POST   /files/uploads
GET    /files/uploads/{upload_id}
PATCH  /files/uploads/{upload_id}
POST   /files/uploads/{upload_id}/complete
DELETE /files/uploads/{upload_id}
```

Дополнительно нужно либо расширить существующий
`GET /messages/by-client-temp-id`, либо создать versioned receipt endpoint,
чтобы ответ однозначно содержал commit identity, `sequence`, `revision` и
`as_of_cursor`.

Для account deletion нужен durable status/receipt, доступный после потери
confirm-response и после revoke credentials. Backend должен предложить
безопасный account-scoped challenge/receipt contract; нельзя заставлять клиента
повторно входить в уже удалённый аккаунт.

## 40. Финальный GO/NO-GO для включения backend в iOS

Backend может быть помечен `GO` только если одновременно выполнено всё:

- [ ] staging и production имеют точные origins и environment IDs;
- [ ] TLS, REST, оба WSS и AASA доступны извне;
- [ ] commit, OCI digests, SBOM, provenance и hashes переданы;
- [ ] fresh/upgrade/restore migrations до exact head прошли;
- [ ] `/health/live`, `/health/ready`, `/public/capabilities` приняты;
- [ ] auth/session/account-switch negative matrix зелёная;
- [ ] message idempotency, reconciliation и outbox matrix зелёная;
- [ ] media claim/GC, signed URL/Range и resumable matrix зелёная;
- [ ] WS replay/ACK/reset/poison/Redis-loss matrix зелёная;
- [ ] APNs/FCM/PushKit payload privacy и owner binding утверждены;
- [ ] push/background/killed-state проверены на signed iPhone;
- [ ] 1:1 audio/video calls через TURN проверены на двух устройствах;
- [ ] account deletion terminal receipt и restore-ledger проверены;
- [ ] moderation/report/block/support backend и SLA работают;
- [ ] StoreKit server verification/restore/webhooks готовы либо billing disabled;
- [ ] backup/PITR/full restore и rollback rehearsed;
- [ ] telemetry redaction corpus имеет zero forbidden-data findings;
- [ ] load/soak/fault reports проходят утверждённые targets;
- [ ] все RELEASE HOLD закрыты или feature явно disabled;
- [ ] iOS/backend/SRE/security владельцы подписали acceptance record.

Только после этого iOS-команда меняет production release gates для normal push
и PushKit и выпускает новый TestFlight RC. E2EE, remote rollout, group calls,
Bots/Mini Apps, Gifts и Wallet включаются только отдельными gates, даже если
core backend уже получил GO.
