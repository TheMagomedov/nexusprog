# Nexus: backend-контракты Message Editing, Quick View и документов

Этот документ — production handoff для backend-команд. Он дополняет, но не
дублирует:

- [контракт планировщика](../lib/scheduling/BACKEND_CONTRACT.md) — выполнение
  расписаний, occurrence idempotency и durable scheduled assets;
- [единую клиентскую архитектуру](NEXUS_UNIFIED_WORKSPACE_ARCHITECTURE_RU.md) —
  ownership coordinators, drafts, z-order и resource budget.

Во всех примерах идентификаторы opaque, даты передаются в UTC ISO 8601, а URL,
signed URL, headers, текст сообщений и ключи E2EE не попадают в логи, traces,
analytics и WebSocket events.

## 1. Общие инварианты

- Message edit создаёт новую revision того же `messageId`. Исходное время,
  author, replies, thread root, reactions, read state, pin и deep link не
  переписываются.
- Загруженный asset становится доступен commit только после durable storage и
  проверки целостности. Старые bytes не удаляются до успешного commit.
- Document tab всегда закреплена за `(assetId, revision, checksum)`. Замена
  вложения создаёт новую immutable asset revision, а не мутирует старую.
- Quick View backend получает только публичный URL без cookies, auth headers,
  form data и HTML приватной вкладки. Он не является proxy авторизованной
  browser session.
- HTTP mutation использует idempotency key; realtime доставляется at-least-once
  через transactional outbox и применяется клиентом идемпотентно.
- Фактическая отправка расписаний остаётся в backend согласно отдельному
  schedule contract. Редактирование уже отправленного occurrence не меняет
  template будущих occurrence без отдельной подтверждённой команды.

Стандартная ошибка:

```json
{
  "code": "revision_conflict",
  "message": "Message was changed on another device",
  "retryable": false,
  "request_id": "req_01J...",
  "details": {}
}
```

`message` пригодна для fallback UI, но клиентская логика опирается только на
стабильный `code` и HTTP status. Для конфликта `current_message` передаётся на
верхнем уровне либо в `data.current_message`.

## 2. Atomic Message Editing

### 2.1 HTTP API

| Method | Route | Назначение |
|---|---|---|
| `GET` | `/v1/chats/{chatId}/messages/{messageId}/edit-capabilities` | Актуальные права и лимиты |
| `POST` | `/v1/chats/{chatId}/messages/{messageId}/edit-uploads` | Создать upload session |
| `PUT/POST/PATCH` | короткоживущий storage URL | Загрузить bytes без Nexus auth/cookies |
| `POST` | `/v1/message-edit-uploads/{sessionId}/complete` | Проверить upload и получить durable asset version |
| `DELETE` | `/v1/message-edit-uploads/{sessionId}` | Идемпотентно отменить session |
| `PATCH` | `/v1/chats/{chatId}/messages/{messageId}/revision` | Атомарно применить новую revision |
| `DELETE` | `/v1/message-assets/{assetId}/uncommitted` | Освободить загруженный, но не привязанный asset |

Capabilities response:

```json
{
  "capabilities": {
    "can_edit_text": true,
    "can_add_media": true,
    "can_replace_media": true,
    "can_remove_media": true,
    "can_change_caption_placement": true,
    "can_edit_link_preview": true,
    "maximum_media_items": 10,
    "expires_at": "2026-07-14T10:30:00Z"
  }
}
```

Backend заново проверяет эти права внутри commit-транзакции. Ответ capabilities
не является authorization token.

Prepare upload принимает `chat_id`, `message_id`, `client_asset_id`, metadata и
тот же `idempotency_key`, который передан в `Idempotency-Key`. Session response
содержит `id`, `upload_url`, `expires_at`, `maximum_bytes`, `encrypted_upload`,
`method`, allowlisted storage headers. Storage URL обязан быть HTTPS; Nexus
bearer/cookies в data plane не передаются.

Complete upload возвращает durable reference:

```json
{
  "asset": {
    "client_asset_id": "local-selection-id",
    "kind": "document",
    "file_name": "BoardingPass.pdf",
    "mime_type": "application/pdf",
    "byte_size": 184022,
    "asset_version": {
      "asset_id": "asset_01J...",
      "revision": 1,
      "checksum": "64-char-sha256-hex",
      "created_at": "2026-07-14T09:00:00Z"
    },
    "encrypted": false,
    "protected": false
  }
}
```

До completion asset имеет состояние `uploading`/`verifying`/`quarantined` и не
может участвовать в message revision.

Commit передаёт одновременно:

- `If-Match: "revision-{expectedRevision}"`;
- `X-Nexus-Expected-Revision` и body `expected_revision` с тем же значением;
- `Idempotency-Key` и body `idempotency_key` с тем же значением;
- полный `content`, `removed_asset_ids` и `preserve_identity` assertion.

Server не принимает client `preserve_identity` как источник истины: он сверяет
assertion с текущей записью и запрещает изменение identity-полей. Успешный
response содержит `message = {identity, content, revision}` и `asset_events`.

### 2.2 Persistence и refcounts

Минимальные сущности:

```text
messages(id, chat_id, author_id, sent_at, current_revision, current_content, ...)
message_revisions(message_id, revision, editor_id, edited_at, content_hash,
                  content, idempotency_key, request_hash)
asset_versions(asset_id, revision, checksum, byte_size, state, protected,
               encrypted, created_at, revoked_at)
asset_references(asset_id, asset_revision, owner_type, owner_id,
                 owner_revision, slot, created_at)
outbox_events(event_id, aggregate_type, aggregate_id, aggregate_version,
              event_type, payload, created_at, published_at)
```

Обязательные constraints:

```text
UNIQUE(message_id, revision)
UNIQUE(message_id, idempotency_key)
UNIQUE(asset_id, revision)
UNIQUE(owner_type, owner_id, owner_revision, slot)
CHECK(asset reference counter >= 0)  // если счётчик материализован
```

Источником истины предпочтительно считать строки `asset_references`, а
материализованный `ref_count` — проверяемой проекцией. Reference на старую
message revision хранится согласно retention/edit-history policy; активная
revision и историческая revision должны быть различимы, чтобы GC не раскрыл и
не удалил защищённые данные ошибочно.

### 2.3 Commit transaction

```text
commitEdit(messageId, expectedRevision, idempotencyKey, request):
  validate request size/schema; requestHash = canonicalHash(request)
  begin
    message = SELECT ... FOR UPDATE
    require authenticated actor is message author and still has chat access

    prior = SELECT revision/result WHERE message_id + idempotency_key
    if prior exists:
      require prior.request_hash == requestHash
      return exact prior committed result

    if message.current_revision != expectedRevision:
      return 409 revision_conflict + current_message

    recompute edit capabilities, edit window and content-type policy
    compare preserve_identity assertion with server-owned identity
    require every new asset version is durable, ready, owned/usable by actor,
            checksum-bound and compatible with the requested layout

    nextRevision = expectedRevision + 1
    insert message_revisions(nextRevision, content, contentHash, key, requestHash)
    insert references for every new asset used by nextRevision
    update messages set current_revision, current_content, edited_at
      // do not update id/sent_at/replies/thread/reactions/read/pin/deep-link
    mark removed active references superseded; never delete bytes here

    insert outbox message_edited(nextRevision)
    for each changed asset slot:
      insert outbox message_asset_replaced(oldVersion, newVersion)
    if normalized URL changed/was removed:
      insert outbox message_link_preview_invalidated(oldUrlHash, newUrlHash)
  commit
  return stored result
```

Outbox insert, revision and ref swap происходят в одной DB transaction. Blob
delete, CDN purge, thumbnail regeneration и link preview fetch выполняют
идемпотентные workers после commit. При rollback исходное сообщение и его
references остаются неизменными.

Reuse одного idempotency key с тем же canonical request возвращает тот же
result; с другим request hash возвращает `422 idempotency_key_reused`. Timeout
после отправки commit безопасно повторяется с тем же ключом.

### 2.4 Asset lifecycle и E2EE

```text
created -> uploading -> verifying -> scanning -> ready -> referenced
                                  \-> rejected
ready/unreferenced -> gc_pending -> deleted
referenced -> revoked  // policy/security action, bytes удаляются по policy
```

- Non-E2EE: server проверяет declared size, MIME, magic bytes, SHA-256 и malware
  scan до `ready`; Office macros/active content не исполняются.
- E2EE: server хранит ciphertext и проверяет ciphertext checksum/size. Он не
  заявляет `malware_scan_complete=true`, если не видел plaintext. Новый content
  key передаётся только E2EE device protocol, не upload/commit response.
- Новый asset полностью готов до commit. Old reference уменьшается логически в
  transaction, но physical GC стартует только после committed outbox/refcount.
- Uncommitted uploads имеют TTL и удаляются идемпотентным sweeper. DELETE
  uncommitted asset не может освободить asset, уже появившийся в reference edge.

### 2.5 Message edit statuses

| Status | Stable code | Поведение |
|---|---|---|
| `400` | `invalid_request` | Повреждённая схема/headers disagree |
| `401` | `unauthenticated` | Повторить только после re-auth |
| `403` | `edit_forbidden` | Не retry; capability становится false |
| `404` | `message_not_found` | Не раскрывать чужой message |
| `409/412` | `revision_conflict` | Вернуть `current_message`; пользователь решает rebase |
| `410` | `upload_session_expired` / `asset_revoked` | Создать новый upload |
| `413` | `asset_too_large` | Не retry с теми же bytes |
| `422` | `edit_window_expired`, `invalid_content`, `invalid_asset`, `incompatible_media`, `identity_mismatch`, `idempotency_key_reused` | Исправить draft/завершить edit |
| `423` | `asset_processing` | Retry с bounded backoff или ждать event |
| `429` | `rate_limited` | Уважать `Retry-After` |
| `5xx` | `editing_temporarily_unavailable` | Retryable; тот же idempotency key |

## 3. Nexus Quick View

### 3.1 HTTP и cache contract

| Method | Route | Result |
|---|---|---|
| `GET` | `/browser/quick-view/eligibility?url=...` | `unavailable`, `likely(score)` или `confirmed(template_id)` |
| `GET` | `/browser/quick-view/article?url=...&known_content_hash=...` | Sanitized `QuickViewArticle`, либо `304` |
| `POST` | `/browser/quick-view/report` | Parsing issue без HTML/cookies |

Eligibility unavailable reasons: `not_an_article`, `authentication_required`,
`paywall_detected`, `private_page`, `unsupported_content_type`, `unsafe_url`,
`extraction_failed`.

Article response хранит attribution и source:

```text
canonical_url, source_url, site_name, title, subtitle, author,
published_at, updated_at, reading_time_minutes, hero_image,
blocks[], content_hash, parser_version, fetched_at
```

Допустимые block kinds: `paragraph`, `heading(1...6)`, `image`, `quote`, `list`,
`code`, `table`, `divider`, `embeddedLink` и `footnotes`. Backend не возвращает
raw HTML/CSS/JavaScript. `ETag` соответствует content hash; `If-None-Match` или
`known_content_hash` даёт `304`, если sanitized content не изменился.

Cache key:

```text
canonicalPublicUrl + sourceContentHash + parserVersion + templateId/templateVersion
```

Cache не связывается с `messageId`. После edit URL новый URL получает другой
key; старый cache может жить по общей retention policy, но больше не является
preview этого сообщения.

### 3.2 Public-only, auth/paywall и SSRF boundary

Backend обязан повторить проверки клиента:

1. Разрешены только `http/https`, без URL credentials; production default —
   HTTPS и allowlisted ports.
2. Нормализовать host через IDNA, запретить localhost, `.local`, loopback,
   private/link-local/multicast/reserved IPv4 и IPv6.
3. DNS проверять перед каждым connection и каждым redirect; подключаться только
   к уже проверенному IP, защищаясь от DNS rebinding.
4. Ограничить redirect count; каждый `Location` проходит ту же проверку.
5. Не передавать cookies, Authorization, client TLS identity, browser headers,
   referrer, form values и private-tab state. Не принимать их в API request.
6. Ограничить connect/read timeout, compressed и decompressed bytes,
   content-type (`text/html`/разрешённый article format) и compression ratio.
7. Запретить `file:`, `data:`, `blob:`, `javascript:`, FTP, metadata endpoints,
   Unix sockets и произвольный proxy routing.

Если origin требует login, возвращает paywall/consent gate или содержит только
закрытый teaser, server extraction прекращается с unavailable reason. Нельзя
искать AMP/print/API endpoint с целью обойти ограничение, раскрывать hidden DOM
или подменять User-Agent ради более полного закрытого текста.

Локальный fallback анализирует только уже загруженную пользователем страницу в
isolated WebKit world. HTML, cookies и private content на backend не отправляет;
при `authenticatedPage`, private browsing или paywall server route не вызывается.

### 3.3 Template/extraction worker

```text
extract(publicUrl, knownHash):
  canonicalInput = validateAndNormalize(publicUrl)
  fetch = ssrfSafeFetch(canonicalInput, no credentials, strict limits)
  if auth/paywall/private/unsupported: return unavailable
  signals = schema.org + OpenGraph + article/main + text-density/readability
  template = registry.match(host, activeTemplateVersion)
  candidate = template ? template.extract(fetch) : readability.extract(fetch)
  preserve title/author/date/source/captions/attribution
  blocks = sanitizeToNativeSchema(candidate)
  reject empty/malformed/meaning-changing result
  contentHash = sha256(canonical sanitized representation)
  cache(canonicalUrl, contentHash, parserVersion, templateVersion, blocks)
  return article; never cache response cookies or source scripts
```

Template deployment версионируется, canary-тестируется на fixtures и может быть
откачен без изменения client parser. Cache entry всегда содержит parser и
template versions, fetched time, ETag/Last-Modified source и expiry.

Sanitization удаляет scripts, styles с глобальным эффектом, iframes, forms,
event handlers, tracking pixels, autoplay, unknown custom elements и remote
fonts. Links/images повторно проходят public URL validation; 1–2 px images
удаляются. External embed остаётся inert `embeddedLink` и загружается только
после отдельного user tap. Limits должны быть не слабее клиента: 5000 blocks,
500 list items, 500 table rows, 50 cells/row и bounded text/image metadata.

### 3.4 Quick View statuses

| Status | Code/reason | Retry |
|---|---|---|
| `200` | article либо eligibility result | — |
| `304` | `not_modified` | использовать cache |
| `400` | `invalid_url` | нет |
| `403` | `policy_denied`, `authentication_required`, `paywall_detected` | нет |
| `404` | `not_an_article` | нет до изменения source |
| `408` | `origin_timeout` | да |
| `413` | `source_too_large` | нет |
| `415` | `unsupported_content_type` | нет |
| `422` | `extraction_failed`, `sanitization_failed` | обычно нет; local fallback допустим |
| `429` | `rate_limited` | по `Retry-After` |
| `5xx` | `quick_view_*_failed` | да; local fallback допустим |

Report issue принимает только URL, `parser_version`, bounded `issue_code` и
request/account pseudonymous context. Нельзя прикладывать DOM, cookies или
текст приватной страницы автоматически.

## 4. Immutable document asset revisions

### 4.1 Resolve signed download

```http
GET /browser/document-assets/{assetId}/revisions/{revision}/download
    ?checksum={sha256}
```

Control-plane endpoint аутентифицирован. Он проверяет account, доступ к source
message/asset, protected/view-once policy, конкретную revision, revoke state и
checksum. Response:

```json
{
  "download": {
    "asset_id": "asset_01J...",
    "revision": 3,
    "checksum": "64-char-sha256-hex",
    "url": "https://storage.example/...?...signature=...",
    "expires_at": "2026-07-14T09:05:00Z",
    "malware_scan_complete": true
  }
}
```

Signed URL:

- HTTPS, без credentials/fragment, с коротким TTL и scope ровно на одну
  `(assetId, revision, checksum)`;
- не хранится в tab state/cache/analytics и не включается в WebSocket;
- не наследует Nexus auth/cookie/logging interceptors;
- не делает redirect на другой host; если storage требует redirect, target
  должен быть заранее ограничен signed audience;
- поддерживает `Range` и стабильный ETag для resumable download;
- 401/403 data-plane приводит к одному control-plane refresh, не к бесконечному
  retry.

`asset_versions` immutable. Replacement создаёт новую revision и переводит
message на неё atomic message-edit commit. Старая открытая tab продолжает читать
старую revision до выбора пользователя.

### 4.2 Integrity, malware и active content

Download считается готовым только после:

1. size limit и полный byte count;
2. SHA-256 downloaded bytes равен immutable checksum;
3. MIME/extension/magic bytes совместимы;
4. non-E2EE asset имеет `malware_scan_complete=true`;
5. ZIP проверен на entry count, expansion ratio и path traversal;
6. Office/Quick Look открыт read-only, macros/scripts/external content disabled.

Non-E2EE signer не выдаёт URL для `uploading`, `quarantined`, `scanning`,
`rejected`, `revoked` или `deleted`. Для E2EE checksum относится к ciphertext;
server честно возвращает `malware_scan_complete=false`. Client decrypts через
инъецированный protected materializer в отдельный ephemeral namespace. Key и
plaintext не попадают в browser/document cache, backup, logs или crash payload.

### 4.3 Revocation

- `message_asset_replaced` уведомляет о новой revision, но не отзывает старую
  автоматически.
- `document_asset_revoked` запрещает новые signed URLs и инициирует purge.
- Protected/view-once revoke должен прекращать уже выданный доступ немедленно:
  использовать auth-gated origin/token introspection либо revocable token `jti`;
  одного короткого CDN TTL и client event недостаточно.
- Для обычного content ранее downloaded copy живёт по privacy/cache policy.
  Protected plaintext удаляется немедленно; ciphertext — по E2EE policy.
- Physical deletion выполняется только когда нет references/retention hold;
  security revoke может блокировать чтение до удаления bytes.

Document endpoint statuses:

| Status | Stable code | Поведение |
|---|---|---|
| `400` | `invalid_asset_revision` / `invalid_checksum` | нет retry |
| `401` | `unauthenticated` | re-auth |
| `403/404` | `document_access_denied` | не раскрывать существование чужого asset |
| `409/423` | `asset_processing` / `malware_scan_required` | bounded retry/event |
| `410` | `asset_revoked` / `asset_deleted` | закрыть protected tab, purge lease |
| `412` | `asset_revision_mismatch` | refetch message projection; не подменять tab |
| `429` | `rate_limited` | `Retry-After` |
| `5xx` | `signed_url_failed` | retryable |

## 5. Realtime и outbox

Envelope:

```json
{
  "event_id": "01J...",
  "type": "message_asset_replaced",
  "account_id": "user-id",
  "aggregate_id": "message-id",
  "aggregate_version": 7,
  "occurred_at": "2026-07-14T09:00:00Z",
  "payload": {
    "chat_id": "chat-id",
    "message_id": "message-id",
    "old_asset_version": {
      "asset_id": "asset-old",
      "revision": 1,
      "checksum": "...",
      "created_at": "2026-07-01T10:00:00Z"
    },
    "new_asset_version": {
      "asset_id": "asset-new",
      "revision": 1,
      "checksum": "...",
      "created_at": "2026-07-14T09:00:00Z"
    },
    "protected": false
  }
}
```

Требуемые события в этом scope:

| Type | Минимальный payload |
|---|---|
| `message_edited` | `chat_id`, `message_id`, `revision`, `content_hash`; message projection либо fetch token |
| `message_asset_replaced` | `chat_id`, `message_id`, old/new immutable versions, `protected` |
| `message_deleted` | `chat_id`, `message_id`, deletion version |
| `document_asset_revoked` | `chat_id`, `message_id`, `asset_id`, `revision`, reason |
| `browser_bookmark_updated` | bookmark id/version без sensitive URL query |

Для global asset revoke backend отправляет account-scoped event для каждого
доступного origin reference с `chat_id/message_id`, потому что текущий workspace
router сопоставляет открытые tabs с source message. Protected revoke также
обрабатывается server-side, независимо от доставки WebSocket.

Outbox relay:

```text
loop:
  rows = SELECT unpublished outbox FOR UPDATE SKIP LOCKED LIMIT N
  publish envelope(event_id = persisted UUID/ULID)
  mark published_at only after broker acknowledgement
  retry with backoff; never mint a new event_id for the same row
```

Client сохраняет bounded set `event_id`, применяет только более новую aggregate
version/revision, а при gap делает authoritative fetch. Event order между
разными aggregates не гарантируется. Signed URLs, message text, private media
URL и E2EE metadata в payload запрещены.

## 6. Background workers и recovery

### Asset GC/refcount reconciliation

```text
claim gc_pending asset version
recount durable asset_references under lock
if references > 0 or retention/legal hold: restore referenced state; stop
revoke outstanding ordinary leases / protected tokens
delete thumbnails and blobs idempotently
mark deleted; emit revoke only when policy requires client action
```

Периодический auditor сравнивает materialized refcount с reference rows,
останавливает deletion при расхождении и создаёт alert. Refcount underflow —
security incident, не повод «починить» значение в ноль.

### Malware pipeline

```text
after upload completion: verify checksum/size/magic -> quarantine
if non-E2EE: scan in isolated worker with timeout and no active execution
  clean -> ready + malware_scan_complete
  malicious/unknown permanent -> rejected
if E2EE: ready_ciphertext; never claim plaintext scan
publish asset_ready/rejected when asynchronous UI needs it
```

### Quick View cache refresh

Conditional fetch использует source ETag/Last-Modified и повторяет полный SSRF
check при каждом refresh/redirect. Parser/template upgrade пишет новую cache
version рядом со старой; stale article можно отдавать только с явным age/source
и никогда после policy/auth/paywall transition.

## 7. Client implementation anchors

Backend contract сверялся с текущими symbol boundaries:

- `MessageEditingService`, `CommitMessageEditRequest` и
  `DioMessageEditingService` — `lib/message_editing/data/`;
- `MessageEditCapabilities`, `EditableMessageSnapshot`,
  `DocumentAssetVersion` и `MessageAssetReplacedEvent` —
  `lib/message_editing/domain/message_editing_models.dart`;
- `DioQuickViewService`, `QuickViewExtractionClient` и `QuickViewSanitizer` —
  `lib/browser_workspace/integration/` и `lib/browser_workspace/quick_view/`;
- `DioDocumentSignedUrlProvider`, `ProductionDocumentSourceResolver`,
  `DioBrowserDocumentDownloadTransport` и `DocumentSecurityValidator` —
  `lib/browser_workspace/integration/` и `lib/browser_workspace/documents/`;
- `WorkspaceRealtimeEventDecoder` и `BrowserWorkspaceEventProcessor` —
  realtime normalization и immutable-tab reducer.

Backend rollout считается безопасным после contract tests на: duplicate commit
после timeout, concurrent expectedRevision conflict, upload-before-ref swap,
refcount/GC race, SSRF redirects/DNS rebinding/IPv6, auth/paywall denial,
malicious HTML sanitization, checksum mismatch, malware quarantine, E2EE
fail-closed materializer, signed URL expiry/revoke и duplicate/out-of-order
WebSocket events.
