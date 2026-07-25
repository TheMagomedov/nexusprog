# NexusChat Media Documents

Media document — стабильная server-owned идентичность одного reusable media
объекта. Она отделена от короткоживущих signed URL и от provider metadata.
REST schema: `MediaDocumentResponse` в `openapi.json`.

## 1. Модель

`MediaDocumentResponse` содержит:

| Поле | Семантика |
|---|---|
| `id` | стабильный UUID; основной ключ client cache |
| `kind` | `image`, `video`, `audio`, `animation`, `sticker` или `file` |
| `status` | `processing`, `ready`, `rejected` или `deleted` |
| `revision` | версия metadata/variants данного document |
| `width`, `height`, `duration_ms` | canonical playback параметры |
| `codec`, `has_audio` | свойства основного playback |
| `attributes` | ограниченный публичный metadata map |
| `primary` | основной воспроизводимый blob |
| `variants` | source/poster/thumbnail/preview/playback variants |

Каждый `MediaDocumentFileResponse` содержит `role`, `mime_type`, `byte_size`,
`sha256`, signed `url` и optional dimensions/duration. `sha256` служит для
integrity/dedup diagnostics, но не является authorization token или публичным
ID.

## 2. Signed URLs

- URL может быть server-relative; разрешать только относительно
  `NEXUS_API_ORIGIN`.
- URL непрозрачен. Не менять path/query/signature и не переносить capability
  между пользователями.
- Срок URL короче срока `document_id`. Нельзя сохранять URL как бессрочный
  ключ local cache.
- Текущий default TTL — около 3600 секунд, но клиент его не хардкодит.
- Media endpoint поддерживает `HEAD` и один byte `Range` (`206`); multiple
  ranges не поддерживаются.
- При `403` из-за истёкшей capability либо перед повторным playback после
  долгого background вызвать:

  `GET /media/documents/{document_id}`

Endpoint требует Bearer, проверяет доступ через message/library/sticker/
ownership references, возвращает `404` и для отсутствующего, и для
недоступного ID, ставит `Cache-Control: private, no-store` и header
`X-Media-Document-Revision`.

`/gifs/sync` и `/stickers/sync` хешируют стабильное состояние, а не signed URL.
Поэтому `304` не продлевает старую capability: обновление конкретного media
выполняется через document endpoint.

Для старых attachments без `document_id` используется существующий
`POST /files/media-url/refresh`.

## 3. Nexus/legacy GIF playback contract

Для Nexus/legacy GIF после первого favorite/send backend скачивает source,
проверяет его, транскодирует и регистрирует `kind=animation`:

- `primary`: `video/mp4`, codec `h264`, `has_audio=false`;
- variant `poster`: `image/jpeg`;
- variant `source`: локальный `image/gif`;
- `duration_ms`, width и height фиксируются сервером;
- blobs проверяются по DB SHA-256, sidecar metadata, byte size и наличию файла.

Native iOS:

1. предпочитает `document.primary.url` либо attachment `playback_url`;
2. показывает `poster`/`poster_url` до первого готового кадра;
3. воспроизводит MP4 muted и loop;
4. не использует provider URL для Nexus/legacy documents; KLIPY direct GIF
   является отдельным reference-only контрактом из `GIF_STICKER_API.md`;
5. при истечении URL обновляет document по ID и повторяет playback;
6. сбрасывает cached representation при увеличении `document.revision`.

В Nexus/legacy message attachment остаются `url`, `legacy_url` и
`mime=image/gif`. Они нужны старым клиентам. Новый iOS не должен выбирать
legacy GIF, если доступен готовый MP4 document. KLIPY attachment из этого
раздела исключён: это direct `image/gif` reference без локального document.

## 4. Sticker documents

Новые sticker items могут содержать `document_id`, `format` и nested
`document`. Текущий upload создаёт static PNG/WEBP/однокадровый GIF document.
Если document отсутствует у старой записи, использовать `image_url`.

Animated GIF sticker отклоняется с
`animated_sticker_format_unsupported`; TGS/WebM пока не объявлены готовым
production contract.

## 5. Безопасность и provenance

- Provider identity (`provider`, `provider_id`, attribution) относится к
  конкретной GIF reference/library item, а не к глобально deduplicated blob.
- Client не доверяет provider metadata внутри произвольного attachment.
- Client не отправляет серверу свой `document` JSON как доказательство доступа;
  для GIF отправляется server-sealed token, для sticker — server-known ID.
- Signed URL, `selection_token`, access/refresh token и E2EE material нельзя
  логировать или включать в crash analytics.
- `deleted`/`rejected` document не воспроизводится; удалить stale local
  reference либо выполнить библиотечную reconciliation.

## 6. Пример структуры

Канонический JSON без реальных capabilities находится в
`fixtures/media_document_response.json`. Точные required/optional поля всегда
определяет приложенный `openapi.json`.
