# NexusChat GIF и Sticker API

Контракт платформенно-нейтрален и одинаков для Android, Web и native iOS.
Swift-примеров, тестовых аккаунтов, provider keys и других секретов в документе
нет. Точные типы и ограничения полей находятся в `openapi.json`.
Пошаговый native iOS wiring для KLIPY находится в `KLIPY_GIF_IOS.md`.

Все методы требуют обычный Bearer access token, кроме capability endpoint
`GET /gifs/preview/{token}` и двух старых read-only методов официальных
стикеров.

## 1. Общие правила совместимости

- GIF и стикер отправляются только через `POST /messages/`.
- Для стикера клиент передаёт `sticker_id`; для GIF — `gif_token`.
- `sticker_id`, `gif_token` и `attachments` взаимоисключающие. Клиент не
  создаёт attachment и не подставляет provider URL самостоятельно.
- До первой попытки отправки создаётся стабильный `client_temp_id`. При
  timeout, offline, reconnect и обновлении истёкшего GIF token этот ID не
  меняется.
- Старые поля `image_url`, GIF `url` и attachment `url` сохраняются. Новые
  клиенты дополнительно используют `document_id` и `document`.
- Server-relative URL разрешается только относительно
  `https://api.nexus-corp.ru`. Для `provider=klipy` backend возвращает прямой
  HTTPS URL только с `static.klipy.com`; никакие другие внешние media hosts не
  разрешаются. URL является reference/capability, а не идентификатором объекта.
- Plain GIF/стикер запрещён в `closed`/`secret` E2EE chat через обычный message
  route. Готового server-side special-media flow для таких чатов сейчас нет:
  GIF picker следует скрыть. Стикер допустим только как данные внутри
  зашифрованного E2EE payload, если это реализовано native-клиентами; backend не
  валидирует item и не обновляет recent/favorites.

## 2. GIF: поиск принадлежит серверу

iOS не обращается к KLIPY API и не содержит provider key. Проверенные KLIPY
media URL загружаются напрямую с `https://static.klipy.com`, без Nexus proxy.
Backend выбирает источник:

1. online provider, настроенный на сервере (`KLIPY`);
2. встроенный каталог `Nexus`;
3. при временном отказе online provider — Nexus fallback с `degraded=true`.

Tenor API закрыт 30.06.2026. Его поля остаются в additive legacy-контракте, но
новая iOS-интеграция не должна рассчитывать на Tenor.

### Состояние и поиск

| Метод | Назначение |
|---|---|
| `GET /gifs/status` | доступность, активный online provider, attribution и наличие video playback |
| `POST /gifs/search` | поиск; body `GifSearchRequest` |
| `POST /gifs/trending` | популярные GIF; body `GifTrendingRequest` |
| `GET /gifs/preview/{token}` | Nexus/legacy preview capability; KLIPY его не использует |

Оба POST требуют `chat_id`, потому что результат и `selection_token`
привязываются к пользователю и конкретному чату. `limit` — `1...20`.
`next_position` непрозрачен: сохранить и вернуть без разбора или изменения.

`GifSearchResponse` содержит:

- `configured` — доступен ли хотя бы один источник;
- `online_configured` и `online_provider` (`klipy`, `tenor`, `none`);
- `video_playback_configured` — способен ли backend подготовить MP4 для
  Nexus/legacy documents; KLIPY всё равно остаётся direct `image/gif`;
- `source` (`klipy`, `tenor`, `nexus`, `mixed`, `none`);
- `degraded` — online provider отказал и показан fallback;
- `attribution` — готовая подпись для UI;
- `results`, `next_position`, `unavailable_reason`.

Каждый `GifSearchItem` содержит provider metadata, preview/playback URL,
размеры, `selection_token`, optional `library_id`, `document_id` и `document`.
Для KLIPY `preview_url`/`url` — `static.klipy.com`, `mime_type=image/gif`, а
`document_id`/`document` отсутствуют.
`selection_token` — server-sealed opaque capability. Его запрещено разбирать,
модифицировать, логировать или использовать в другом чате/аккаунте.

### Attribution

Показывать значение ответа сервера рядом с picker/результатами:

| Источник результата | Текст |
|---|---|
| Nexus | `Nexus GIFs` |
| KLIPY | `Powered by KLIPY` |
| Tenor legacy | `Powered by Tenor` |

Нельзя показывать Tenor attribution для `provider=nexus` или `provider=klipy`.
Для KLIPY одной строки недостаточно для release UI: рядом с выдачей нужен
официальный logo из `branding/klipy/`:

- `powered_by_klipy_yellow_black_horizontal.png` — light surface;
- `powered_by_klipy_yellow_white_horizontal.png` — dark surface.

Оба PNG рендерятся целиком с aspect-fit, без crop/stretch/recolor/tint. Один
semantic/accessibility element имеет точную label `Powered by KLIPY`.

### Отправка GIF

`POST /messages/` получает `chat_id`, `gif_token` и стабильный
`client_temp_id`. Сервер проверяет token и коммитит message/durable events
одной согласованной операцией; recent обновляется только для Nexus/legacy.
Для KLIPY attachment содержит
только проверенные `static.klipy.com` URL и metadata: backend не кэширует,
не скачивает и не сохраняет копию content. Nexus/legacy source использует
проверку, antivirus и reusable media document.

Если тот же `client_temp_id` уже был успешно применён, idempotent message
разрешается до проверки срока token. Поэтому потерянный HTTP/WS ответ не
создаёт дубль.

Для Nexus/legacy media-document GIF message имеет:

- `document_id` и `document_revision`;
- `document.primary`: локальный `video/mp4`, H.264, `has_audio=false`;
- variant `poster`: `image/jpeg`;
- variant `source`: локальный `image/gif` для совместимости;
- `playback_url`, `poster_url`, `duration_ms`, размеры и attribution.

Legacy `attachment.url`/`mime=image/gif` сохраняются для старых клиентов.
Native iOS должен предпочитать MP4, воспроизводить без звука и циклически,
используя poster до готовности первого кадра. Полный контракт описан в
`MEDIA_DOCUMENTS.md`.

Для KLIPY message имеет `type=gif`, `provider=klipy`, `mime=image/gif`, прямые
`url` и `thumbnail` на `static.klipy.com`, `attribution=Powered by KLIPY` и не
имеет media `document_id`. Показывать GIF циклически; при недоступности CDN
показывать retry/error state, не переписывать URL на Nexus origin.
Nexus Bearer token/cookies на KLIPY CDN не отправляются. Search thumbnail может
использовать локальный thumbnail cache, но full KLIPY GIF не должен попадать в
persistent disk cache клиента.

## 3. GIF library и multi-device sync: только Nexus/legacy

KLIPY не участвует в server recent/favorites/sync/reselect: provider terms
запрещают integration-managed database/directory/collection KLIPY Content.
iOS не показывает favorite action для `provider=klipy`, не вызывает library
mutations с KLIPY token и сохраняет defensive filter для ответа несовместимого
старого сервера. Compliant backend сам исключает KLIPY из library/sync.

| Метод | Назначение |
|---|---|
| `GET /gifs/library?chat_id=&kind=recent&limit=` | Nexus/legacy recent с новым chat-bound token |
| `GET /gifs/library?chat_id=&kind=favorites&limit=` | Nexus/legacy favorites с новым chat-bound token |
| `GET /gifs/sync?chat_id=&hash=` | Nexus/legacy recent+favorites snapshot |
| `PUT /gifs/favorites` | только Nexus/legacy `selection_token`; body содержит `chat_id` |
| `DELETE /gifs/favorites/{library_id}` | idempotent удаление favorite |
| `POST /gifs/reselect` | новый Nexus/legacy token по принадлежащему пользователю `library_id` |

`GET /gifs/sync` принимает query `hash` и/или `If-None-Match`. При совпадении
возвращается `304` без body; иначе `GifLibrarySyncResponse`:

```json
{
  "not_modified": false,
  "hash": "sha256-state-hash",
  "revision": 12,
  "recent": [],
  "favorites": []
}
```

Ответ имеет `ETag` и `Cache-Control: private, no-cache`. `hash` описывает
состояние библиотеки, а не временные signed URLs. После favorite/unfavorite и
успешной отправки GIF сервер увеличивает `revision` и публикует durable WS
`gif_library_changed`. На это событие клиент вызывает `/gifs/sync` со своим
последним hash.

Безопаснее отправлять один quoted ETag: текущий GIF matcher не поддерживает
comma-list/`*`, тогда как sticker matcher поддерживает strong/weak validators.

`PUT /gifs/favorites` для Nexus/legacy сразу создаёт локальный document, чтобы
последующий reselect/send не зависел от доступности provider. Лимиты: до 200
favorites и 100 newest non-favorite recent на пользователя.

Отдельных endpoints очистки/reorder GIF recent и reorder favorites сейчас нет.
Recent обновляется только после успешной отправки GIF-сообщения.

Сохранение KLIPY reference metadata несовместимым старым backend не является
клиентским контрактом. Текущий backend блокирует KLIPY library
upsert, пропускает recent при KLIPY send и фильтрует KLIPY из `/gifs/library` и
`/gifs/sync`. `PUT /gifs/favorites` с KLIPY token возвращает exact
`409 detail="klipy_gif_library_not_available"` без cache/DB mutation. На дату
снимка live KLIPY library rows равны `0`, targeted suite: `66 passed`. Provider
policy: `https://klipy.com/support/api-terms`.

## 4. Sticker picker и multi-device sync

### Основные чтения

| Метод | Назначение |
|---|---|
| `GET /stickers/sync?hash=` | основной атомарный snapshot |
| `GET /stickers/state?hash=` | совместимый alias `/sync` |
| `GET /stickers/search?q=&emoji=&lang=&cursor=&limit=` | поиск отдельных стикеров |
| `GET /stickers/installed` | legacy-compatible список установленных наборов |
| `GET /stickers/catalog` | опубликованные публичные наборы |
| `GET /stickers/packs/{pack_id}` | набор и ordered items; поддерживает ETag/304 |
| `GET /stickers/recent` | recent |
| `GET /stickers/favorites` | favorites |

`GET /stickers/sync` принимает query `hash` и/или `If-None-Match`. `304`
означает, что локальный snapshot актуален. Полный ответ содержит:

- `hash`, монотонный user `revision`;
- ordered `packs` со всеми `stickers`;
- `recent` и `favorites`;
- `not_modified=false`.

Поля набора:

- `short_name` и alias `slug`;
- `revision` и alias `version`;
- `content_hash` и alias `hash`;
- `position`, `is_installed`, `sticker_count` и legacy metadata.

Поля стикера сохраняют legacy `image_url` и добавляют `document_id`, `format`
и optional nested `document`. Отсутствие `document` у старой записи не является
ошибкой: использовать `image_url`.

Search cursor подписан сервером, непрозрачен и привязан к `q`/`emoji`/`lang`.
Его нельзя использовать с другим фильтром. Поиск видит публичные,
установленные и принадлежащие пользователю наборы.

Параметр `lang` сейчас участвует в fingerprint cursor, но не меняет SQL search;
не обещать пользователю отдельную языковую выдачу.

### Изменения библиотеки

| Метод | Семантика |
|---|---|
| `POST /stickers/packs/{pack_id}/install` | установить, `204`, idempotent |
| `DELETE /stickers/packs/{pack_id}/install` | удалить установку, `204`, idempotent |
| `PUT /stickers/installed/order` | body `pack_ids` содержит каждый установленный набор ровно один раз |
| `PUT /stickers/favorites/{sticker_id}` | favorite, `204`, idempotent |
| `DELETE /stickers/favorites/{sticker_id}` | unfavorite, `204`, idempotent |
| `DELETE /stickers/recent/{sticker_id}` | удалить один recent, `204`, idempotent |
| `DELETE /stickers/recent` | очистить recent, `204`, idempotent |

Каждое реальное изменение увеличивает user sticker `revision` и создаёт
durable WS `sticker_library_changed`. Изменение содержимого набора увеличивает
pack `revision`, пересчитывает `content_hash` и уведомляет владельца/явно
установивших набор пользователей.

### Отправка стикера

`POST /messages/` получает `chat_id`, `sticker_id` и стабильный
`client_temp_id`. Сервер разрешает только официальный, публичный,
принадлежащий пользователю или установленный стикер. Успешный commit обновляет
recent и создаёт `sticker_library_changed`.

### Пользовательские наборы

1. `POST /stickers/packs` создаёт draft `visibility=unlisted`.
2. Static PNG/WEBP/однокадровый GIF загружается через `POST /files/upload`.
3. Полученный Nexus URL передаётся в
   `POST /stickers/packs/{pack_id}/stickers`.
4. Полный порядок задаётся через
   `PUT /stickers/packs/{pack_id}/stickers/order`.
5. `POST /stickers/packs/{pack_id}/publish` публикует unlisted набор по ID/
   ссылке, но не добавляет его в public discovery без модерации.

Animated GIF не маскируется как static sticker и возвращает
`422 detail.code=animated_sticker_format_unsupported`. TGS/WebM import пока не
поддерживается.

Лимиты: 20 активных и 100 lifetime authored packs, 100 пользовательских
установок, 200 favorite stickers, 120 items/pack, 2 MiB/item, edge 16–512 px,
aspect ratio не более 4:1.

## 5. Ошибки и recovery

Полный список находится в `ERROR_CATALOG.md`. Ключевая логика:

- `400 invalid_gif_selection`: token повреждён/из другого user или chat;
- `410 gif_selection_expired`: для KLIPY повторить search/trending; для
  Nexus/legacy можно использовать sync/library/reselect. Прежний
  `client_temp_id` сохранить;
- `400 invalid_sticker_cursor`: сбросить cursor и повторить поиск с начала;
- `409 gif_not_available_in_encrypted_chat`: скрыть plain GIF picker; готового
  server special-media flow для E2EE сейчас нет;
- `409 klipy_gif_library_not_available`: terminal для попытки сохранить KLIPY
  favorite; не повторять и не добавлять в outbox, search/trending/send доступны;
- `503` provider/search: повторить запрос picker с backoff; ошибки
  cache/transcode относятся только к Nexus/legacy materialization — оставить
  operation в outbox и повторить с тем же idempotency ID;
- истёкший URL media document обновляется через
  `GET /media/documents/{document_id}`.

## 6. Legacy contract

- `GET /stickers/packs` и `GET /stickers/pack/{pack_id}` остаются
  official-only и сохраняют старые response models.
- `GET /stickers/installed`, catalog, favorites и recent сохраняют legacy
  поля; новые sync/detail models только добавляют данные.
- Message attachment продолжает содержать старые URL/MIME, одновременно
  добавляя media-document поля.
- Клиент обязан переживать неизвестные additive JSON поля и неизвестные WS
  events без падения.
