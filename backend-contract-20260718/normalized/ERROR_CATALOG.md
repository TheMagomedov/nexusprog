# NexusChat iOS error catalog

Каталог фиксирует production-коды, относящиеся к GIF, стикерам, media
documents, message outbox и WebSocket reliability. Для остальных REST методов
источник истины — `openapi.json` и HTTP `detail`.

`detail` может быть строкой либо объектом `{ "code": ..., "message": ... }`.
Decoder обязан поддерживать обе формы и сохранять redacted
`X-Nexus-Trace-Id`.

## 1. GIF

| HTTP | `detail` / `detail.code` | Действие iOS |
|---:|---|---|
| 400 | `invalid_gif_query` | исправить query; не повторять автоматически |
| 400 | `invalid_gif_position` | сбросить `next_position`, начать страницу заново |
| 400 | `invalid_gif_selection` | token повреждён/подменён/не от этого user/chat; удалить token |
| 400 | `gif_source_invalid` | server media reference непригодна; обновить picker/library |
| 400 | `gif_media_rejected` | Nexus/legacy media отвергнута security scan; не повторять тот же выбор |
| 409 | `gif_catalog_item_unavailable` | убрать отключённый Nexus item, обновить picker |
| 409 | `gif_library_item_unavailable` | Nexus/legacy: удалить stale item или заново получить через search |
| 409 | `gif_not_available_in_encrypted_chat` | использовать E2EE media flow |
| 409 | `gif_favorite_quota_reached` | Nexus/legacy: показать управление favorites; KLIPY favorite UI отсутствует |
| 409 | `klipy_gif_library_not_available` | terminal: KLIPY favorite/recent/library запрещены; не retry, search/trending/send доступны |
| 410 | `gif_selection_expired` | KLIPY: повторить search/trending; Nexus/legacy: sync/library/reselect; сохранить `client_temp_id` |
| 410 | `gif_preview_expired` | Nexus/legacy: обновить result/token, не переиспользовать preview capability |
| 413 | `gif_media_too_large` | Nexus/legacy materialization: выбрать другой GIF |
| 413 | `gif_media_too_complex` | Nexus/legacy materialization: выбрать другой GIF |
| 429 | `gif_preview_byte_quota_exceeded` | Nexus/legacy preview: уважать `Retry-After`/`windowSeconds` |
| 503 | `gif_search_not_configured` | скрыть online picker; Nexus может оставаться доступен по status |
| 503 | `gif_provider_unavailable` | показать Nexus fallback либо повторить с backoff |
| 503 | `gif_search_temporarily_unavailable` | временная ошибка provider search; backoff |
| 503 | `gif_preview_temporarily_unavailable` | Nexus/legacy preview: временная ошибка; backoff |
| 503 | `gif_cache_unavailable` | Nexus/legacy: оставить send/favorite в outbox; повторить |
| 503 | `gif_cache_temporarily_unavailable` | Nexus/legacy: оставить operation; backoff |
| 503 | `gif_security_scan_unavailable` | Nexus/legacy: оставить operation; уважать `Retry-After` |
| 503 | `gif_document_unavailable` | Nexus/legacy document не подготовлен; повторить позже |
| 503 | `gif_document_invalid` | Nexus/legacy incomplete document; повторить с тем же operation ID |

Подготовка Nexus/legacy playback может вернуть object detail с одним из кодов
и `Retry-After: 5`:

- `gif_transcode_unavailable`;
- `gif_transcode_failed`;
- `gif_playback_probe_failed`;
- `gif_playback_invalid`;
- `gif_playback_size_invalid`;
- `gif_poster_failed`;
- `gif_poster_size_invalid`;
- `gif_poster_invalid`.

`gif_transcode_unavailable` обычно перехватывается backend и даёт legacy GIF
fallback. Если код всё же дошёл до клиента, все эти ошибки считаются
временными для message outbox; новый `client_temp_id` создавать нельзя.

Direct KLIPY не проходит preview/cache/scan/document/transcode стадии Nexus.
Ошибку загрузки `static.klipy.com` iOS показывает как CDN/network retry state,
а не преобразует в один из перечисленных серверных materialization-кодов.
KLIPY также не участвует в recent/favorites/sync/reselect. Текущий backend
пропускает library upsert при KLIPY send, фильтрует KLIPY из library/sync и
возвращает exact `409 klipy_gif_library_not_available` до cache/DB mutation.
Defensive client filter остаётся для несовместимого старого сервера.

`404 gif_library_item_not_found` относится к Nexus/legacy и означает
stale/чужой `library_id`: обновить snapshot и не повторять тот же reselect
автоматически.

## 2. Stickers

| HTTP | `detail` / `detail.code` | Действие iOS |
|---:|---|---|
| 400 | `invalid_sticker_cursor` | удалить cursor и повторить тот же search с начала |
| 403 | `sticker_pack_review_required` | user pack остаётся `unlisted`; не повторять как public |
| 404 | `Sticker pack not found` | удалить stale pack reference/обновить sync |
| 404 | `Sticker not found` | удалить stale item/обновить sync |
| 403 | `Sticker pack is not editable` | скрыть author controls |
| 409 | `Sticker asset is unavailable` | обновить pack; не отправлять старую запись |
| 409 | `Sticker pack quota reached` | показать управление authored packs |
| 409 | `Lifetime sticker pack quota reached` | создание новых packs недоступно |
| 409 | `Installed sticker pack quota reached` | удалить одну установку |
| 409 | `Favorite sticker quota reached` | удалить favorite |
| 409 | `Sticker pack limit reached` | в pack уже максимум items |
| 409 | `Sticker pack must contain at least one sticker` | добавить item до publish |
| 422 | `animated_sticker_format_unsupported` | предложить static PNG/WEBP; TGS/WebM пока не поддержаны |
| 422 | `Order must contain every installed sticker pack exactly once` | повторно получить `/stickers/sync` и отправить полный порядок |
| 422 | `Order must contain every sticker exactly once` | повторно получить pack detail и отправить полный порядок |
| 409 | `media_upload_expired` | заново загрузить custom sticker |

Также возможны строковые validation errors для MIME, 2 MiB, dimensions
16–512 px и aspect ratio 4:1. Они terminal для текущего файла.

## 3. Media documents и signed media

| HTTP | Detail | Действие iOS |
|---:|---|---|
| 403 | `Media URL expired` | при наличии `document_id` запросить `/media/documents/{id}`; иначе legacy refresh |
| 403 | `Invalid media signature` | не изменять URL; получить новую capability |
| 400 | `Invalid media URL` | не пытаться реконструировать URL; перечитать document/message |
| 400 | `Invalid media filename` | client bug/stale legacy URL; не повторять |
| 403 | `Media access denied` | terminal для этого legacy URL/user |
| 404 | `Media document not found` | недоступный и отсутствующий ID неразличимы; убрать stale reference |
| 404 | `Media not found` | обновить document/library/message state |
| 416 | `Invalid range` / `Range not satisfiable` / `Multiple byte ranges are not supported` | сбросить partial download и запросить один корректный byte range либо весь файл |

Нельзя бесконечно повторять тот же expired URL.

## 4. Message/GIF/sticker restrictions

| HTTP | Detail | Действие iOS |
|---:|---|---|
| 400 | `sticker_id or gif_token cannot be combined with attachments or each other` | исправить composer payload |
| 400 | `sticker_id cannot be combined with attachments` | исправить composer payload |
| 409 | `Use POST /e2ee/messages for device-scoped encrypted messages` | обычный media route запрещён; GIF picker скрыть, E2EE endpoint принимает только ciphertext envelopes |
| 409 | idempotency conflict | перечитать server result; не создавать новый ID автоматически |
| 429 | rate limit | сохранить outbox и уважать retry/backoff |

## 5. WebSocket `operation_ack.error`

| Error | Retryable | Семантика |
|---|---:|---|
| `invalid_operation_id` | false | пустой/слишком длинный ID; client bug |
| `idempotency_key_mismatch` | false | `operation_id` и alias расходятся |
| `operation_id_reused_with_different_payload` | false | fatal local outbox conflict |
| `operation_is_still_processing` | true | повторить тот же payload/ID позже |
| `operation_rejected` | зависит от ACK | использовать `retryable` и `result` |
| `client_temp_id_too_long` | false | исправить local ID policy |
| `invalid_message_text` | false | text имеет неверный тип |
| `message_text_too_long` | false | предложить редактирование |
| `message_payload_required` | false | отсутствует chat/text для WS text-message operation |
| `invalid_chat_id` | false | client state повреждён |
| `message_send_not_allowed` | false | policy/permission error в `result/detail` |
| `message_send_retryable` | true | временный backend/rate failure |
| `message_blocked` | false | пользовательская policy/block |

Для edit/delete/read/reaction/forward/pin могут прийти event-specific terminal
errors. Единственный авторитет retry — boolean `retryable` в
`operation_ack`, а не догадка по тексту.

Полный текущий набор event-specific кодов:

```text
unknown_operation
reply_not_found
message_rejected
message_edit_payload_required
message_id_required
invalid_delete_scope
invalid_message_id
message_not_found
encrypted_message_edit_not_supported
message_not_owned
message_mutation_retryable
message_mutation_not_allowed
chat_id_required
not_a_participant
reaction_payload_required
invalid_reaction
forward_payload_required
invalid_forward_ids
encrypted_message_forward_not_supported
source_not_a_participant
target_not_a_participant
target_chat_not_found
encrypted_chat_forward_not_supported
channel_post_not_allowed
community_send_retryable
community_send_not_allowed
chat_id_mismatch
chat_not_found
pin_not_allowed
```

`retryable=true` выставляется для эквивалентов HTTP `408`, `425`, `429`,
`>=500` и processing conflict. Исходный HTTP status/detail в ACK не переносится.

## 6. WebSocket close/error

| Close | Значение |
|---:|---|
| `4001` | unauthorized/session revoked; прекратить reconnect до новой auth |
| `4002` | тот же server session открыт другим socket; устройства должны иметь разные sessions |
| `4006` | `update_required`; обновить приложение |
| `1013` | replay live-buffer превысил лимит; reconnect с прежним applied cursor |

Malformed JSON/non-object/cursor дают обычный `event=error`, не terminal close.
Неверный event ACK сервер молча игнорирует, поэтому applied cursor хранится
клиентом и передаётся при каждом reconnect.

## 7. Общая HTTP policy

- `401`: один single-flight refresh; logout только при окончательном отказе
  refresh.
- `403`: permission/policy/capability; не повторять без изменения состояния.
- `404`: ресурс отсутствует либо намеренно скрыт; удалить stale reference.
- `409`: конфликт server state/idempotency; сначала reconciliation.
- `413`/`422`: исправить payload; автоматический retry бессмысленен.
- `426 detail.code=update_required`: обязательное обновление до `min_build`.
- `429`: уважать `Retry-After`, сохранить pending operation.
- offline/timeout/`5xx`: не удалять сессию или outbox, повторить с тем же ID.
