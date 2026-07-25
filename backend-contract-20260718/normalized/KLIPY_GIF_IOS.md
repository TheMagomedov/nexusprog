# KLIPY GIF: подключение native iOS к Nexus backend

Этот документ описывает текущий клиентский контракт NexusChat для GIF из
KLIPY. Источник истины для типов — приложенный `openapi.json`; общий контракт
GIF/стикеров и media documents находится в `GIF_STICKER_API.md` и
`MEDIA_DOCUMENTS.md`.

В документе нет provider key, access token, тестового аккаунта или другого
секрета. Значения UUID, token, cursor и URL в примерах являются заглушками.

## 1. Граница доверия: KLIPY key принадлежит только backend

- KLIPY API key и `client_key` настраиваются только на Nexus backend.
- iOS никогда не вызывает `api.klipy.com` и не знает provider credentials.
- iOS вызывает только Nexus REST API с пользовательским Bearer access token.
- После серверной проверки iOS может загрузить GIF напрямую только с
  `https://static.klipy.com`.
- В запрос к `static.klipy.com` нельзя передавать Nexus `Authorization`, cookies,
  `selection_token` или какие-либо provider credentials.
- Не добавлять KLIPY key в `.xcconfig`, `Info.plist`, bundle resources, remote
  config, analytics, crash reports или URL query.

В `API_ENV.example` намеренно нет `KLIPY_*`: iOS-конфигурации этих значений не
существует. Если picker требует provider key на устройстве, архитектура собрана
не по этому контракту.

## 2. Base URL, auth и общие headers

Все пути ниже относительны к:

```text
https://api.nexus-corp.ru/api
```

`GET /gifs/status`, `POST /gifs/trending`, `POST /gifs/search`, библиотека и
отправка сообщения требуют обычную авторизованную Nexus-сессию:

```http
Accept: application/json
Content-Type: application/json
Authorization: Bearer <NEXUS_ACCESS_TOKEN>
X-Nexus-Client-Platform: ios
X-Nexus-App-Build: <CFBundleVersion>
X-Nexus-App-Version: <CFBundleShortVersionString>
X-Nexus-Trace-Id: <8-128 safe characters>
```

Для `GET` не нужен `Content-Type`. При `401` выполнить один single-flight
refresh и повторить исходный запрос не более одного раза. Токены хранить только
в Keychain и никогда не логировать.

## 3. Проверка доступности: `GET /gifs/status`

Status вызывается при первом открытии picker и после смены сессии/окружения. У
метода нет body и query-параметров. Он использует ту же schema, что search, но
`results` обычно пуст.

Пример ответа с активным KLIPY:

```json
{
  "configured": true,
  "attribution": "Powered by KLIPY",
  "online_configured": true,
  "video_playback_configured": true,
  "source": "klipy",
  "online_provider": "klipy",
  "degraded": false,
  "results": [],
  "next_position": null,
  "unavailable_reason": null
}
```

Смысл полей:

| Поле | Клиентская семантика |
|---|---|
| `configured` | доступен хотя бы KLIPY или встроенный Nexus catalog |
| `online_configured` | на backend настроен online provider |
| `online_provider` | текущий provider: `klipy`, legacy `tenor` или `none` |
| `source` | источник этого ответа: `klipy`, `nexus`, `mixed`, legacy `tenor` или `none` |
| `degraded` | online provider отказал и backend вернул Nexus fallback |
| `attribution` | готовая текстовая подпись для текущей выдачи |
| `video_playback_configured` | относится к Nexus/legacy document pipeline; KLIPY остаётся direct `image/gif` |
| `unavailable_reason` | machine-readable причина, когда picker недоступен |

Не связывать видимость picker только с `online_configured`: при
`configured=true`, `online_configured=false`, `source=nexus` встроенный каталог
полностью работоспособен.

## 4. Trending и search

### `POST /gifs/trending`

```json
{
  "chat_id": "00000000-0000-0000-0000-000000000001",
  "limit": 12,
  "position": null,
  "locale": "ru_RU",
  "country": "RU"
}
```

### `POST /gifs/search`

```json
{
  "chat_id": "00000000-0000-0000-0000-000000000001",
  "query": "hello",
  "limit": 12,
  "position": null,
  "locale": "ru_RU",
  "country": "RU"
}
```

Ограничения request:

| Поле | Ограничение |
|---|---|
| `chat_id` | обязательный UUID чата; пользователь должен иметь доступ к чату |
| `query` | только search, `1...80` символов после клиентской нормализации |
| `limit` | `1...20`, default `12` |
| `position` | `null` для первой страницы либо точный предыдущий `next_position`, максимум 256 символов |
| `locale` | `xx` или `xx_YY`, default `ru_RU` |
| `country` | две заглавные ASCII-буквы, default `RU` |

`chat_id` обязателен даже для просмотра: backend запечатывает каждый
`selection_token` для конкретных user + chat + expiry.

## 5. Search response и `GifSearchItem`

Полный безопасный пример находится в `fixtures/gif_search_response.json`:

```json
{
  "configured": true,
  "attribution": "Powered by KLIPY",
  "online_configured": true,
  "video_playback_configured": true,
  "source": "klipy",
  "online_provider": "klipy",
  "degraded": false,
  "results": [
    {
      "provider": "klipy",
      "provider_id": "example-provider-id",
      "title": "Example animation",
      "preview_url": "https://static.klipy.com/example-preview.gif",
      "url": "https://static.klipy.com/example-full.gif",
      "width": 480,
      "height": 270,
      "selection_token": "OPAQUE_EXAMPLE_SELECTION_TOKEN",
      "library_id": null,
      "is_favorite": false,
      "document_id": null,
      "mime_type": "image/gif",
      "duration_ms": 2400,
      "size_bytes": 245760,
      "document": null
    }
  ],
  "next_position": "OPAQUE_EXAMPLE_CURSOR",
  "unavailable_reason": null
}
```

Правила декодирования:

- `provider`, `source` и `online_provider` хранить как строки с безопасным
  unknown fallback: контракт additive, новый enum не должен ронять клиент.
- `selection_token` — opaque server capability длиной до 8192 символов. Его
  нельзя декодировать, модифицировать, логировать или использовать в другом
  чате/аккаунте.
- Для KLIPY `preview_url` предназначен для grid/picker, `url` — для выбранного
  full GIF и message playback. Оба URL абсолютные HTTPS и имеют точный host
  `static.klipy.com`.
- Для KLIPY `mime_type=image/gif`, а `document_id` и `document` равны `null`.
  `video_playback_configured` не превращает KLIPY в Nexus MP4.
- Для разрешённого KLIPY flow `library_id=null` и `is_favorite=false`: KLIPY не
  участвует в server recent/favorites. `library_id` относится только к
  Nexus/legacy library items.
- Размер tile вычислять из `width / height`; не ждать загрузки media для layout.
- Не конструировать provider URL из `provider_id` и не заменять URL своим CDN.

## 6. Pagination

1. Первая страница отправляется с `position=null` или без поля.
2. Если `next_position` не `null`, следующая страница отправляет его как
   request field `position` без декодирования, trimming или изменения.
3. Для продолжения сохраняются те же `chat_id`, `query`, `locale`, `country` и
   выбранный page size.
4. При новом query/чате/локали cursor сбрасывается.
5. `next_position=null` означает конец выдачи.
6. Старый ответ отменённого search не должен дописывать результаты в новый
   query: хранить request generation ID либо сравнивать query state.

Backend может помечать cursor внутренним provider prefix. Этот prefix также
не является клиентским контрактом и должен оставаться opaque.

## 7. Preview, full GIF, cache и attribution

Для `provider=klipy`:

- picker загружает `preview_url` напрямую с `static.klipy.com`;
- после выбора и в сообщении загружается `url` напрямую с того же host;
- media request не содержит Nexus Bearer header;
- `/gifs/preview/{token}` для KLIPY не используется;
- при CDN/network error показывается retry/error state; URL не переписывается
  на Nexus origin;
- thumbnail можно кешировать в пользовательской копии приложения; full KLIPY
  GIF не сохранять в постоянный disk cache, Photos, Files или собственную media
  database. Для full media использовать memory-bounded/ephemeral загрузчик.

Для текущей KLIPY-выдачи показывать `attribution` рядом с picker/results и в
контексте отправленного GIF. Помимо строки `Powered by KLIPY`, release UI должен
использовать один из официальных PNG, включённых в handoff:

| Surface | Asset |
|---|---|
| light/white | `branding/klipy/powered_by_klipy_yellow_black_horizontal.png` |
| dark/black | `branding/klipy/powered_by_klipy_yellow_white_horizontal.png` |

Оба файла имеют размер `640×137` и прозрачность. Выбирать variant по реальному
background contrast. Рендерить только целиком через aspect-fit/scaled-to-fit,
сохраняя `640:137`: запрещены crop, stretch, recolor, tint/template rendering,
mask, color filter и перерисовка. Semantic/accessibility label всего logo:
точно `Powered by KLIPY`. Подробности и provenance —
`branding/klipy/README.md`. Search placeholder не должен называться Tenor.

Не смешивать KLIPY search page с GIF другого provider в одной выдаче. Текущий
backend возвращает одну online page либо Nexus fallback; `source` и
`attribution` необходимо обновлять из каждого нового response, а не сохранять
старую KLIPY/Tenor подпись.

Provider policy перед release сверять с актуальными условиями:
`https://klipy.com/support/api-terms`.

## 8. Выбор и отправка GIF в сообщение

iOS не создаёт attachment и не отправляет provider URL. После выбора отправить
только server-issued token:

```http
POST /messages/
```

```json
{
  "chat_id": "00000000-0000-0000-0000-000000000001",
  "gif_token": "OPAQUE_EXAMPLE_SELECTION_TOKEN",
  "client_temp_id": "ios-gif-00000000-0000-0000-0000-000000000002"
}
```

- `attachments`, `sticker_id` и произвольный GIF URL в этом запросе не
  передаются.
- `client_temp_id` создаётся до первой попытки и остаётся неизменным при
  timeout, offline retry, refresh access token и обновлении `gif_token`.
- Pending operation хранится в durable outbox без логирования полного token.
- После успеха сервер возвращает обычный message. У KLIPY attachment ожидаются
  `type=gif`, `provider=klipy`, `mime=image/gif`, direct `url`/`thumbnail`,
  `attribution=Powered by KLIPY`, `delivery=provider_reference`; media
  `document_id` отсутствует. Дополнительные attachment fields игнорировать
  безопасно.
- При повторе уже закоммиченного запроса тот же `client_temp_id` защищает от
  дубля. Не создавать новый ID из-за потерянного HTTP/WS ответа.

Если token истёк до первого успешного commit (`410 gif_selection_expired`):

1. для `provider=klipy` повторить search/trending и попросить пользователя
   подтвердить выбор, если item нельзя однозначно сопоставить;
2. для Nexus/legacy item с `library_id` можно вызвать `POST /gifs/reselect` с
   тем же `chat_id`;
3. заменить только `gif_token`, сохранив прежний `client_temp_id`.

Plain GIF через `/messages/` сейчас запрещён в `closed`/secret E2EE chat. В
таком чате picker следует скрыть; не создавать plaintext fallback.

## 9. Recents и favorites: только Nexus/legacy

KLIPY API Terms запрещают integration-managed database/directory/collection
KLIPY Content. Поэтому KLIPY direct разрешён только для search/trending/send:

- для `provider=klipy` не показывать favorite control;
- не вызывать `PUT /gifs/favorites` с KLIPY `selection_token`;
- не сохранять KLIPY item в server/local recent или favorites database;
- не использовать `/gifs/reselect` для KLIPY;
- backend гарантированно исключает KLIPY из `/gifs/library` и `/gifs/sync`;
  iOS дополнительно сохраняет defensive filter и не принимает KLIPY library
  item от несовместимого старого сервера;
- отправленный KLIPY GIF остаётся видимым как attachment в истории сообщения,
  но это не превращает его в recent/favorite library item.

Следующие routes остаются частью Nexus/legacy GIF library:

| Метод | Назначение |
|---|---|
| `GET /gifs/library?chat_id=<uuid>&kind=recent&limit=40` | Nexus/legacy recent с новыми chat-bound tokens |
| `GET /gifs/library?chat_id=<uuid>&kind=favorites&limit=40` | Nexus/legacy favorites с новыми chat-bound tokens |
| `GET /gifs/sync?chat_id=<uuid>&hash=<optional>` | Nexus/legacy recent + favorites snapshot, ETag/304 |
| `PUT /gifs/favorites` | только Nexus/legacy: body `{chat_id, selection_token}` |
| `DELETE /gifs/favorites/{library_id}` | idempotent unfavorite, `204` |
| `POST /gifs/reselect` | только Nexus/legacy: body `{chat_id, library_id}` |

Для Nexus/legacy recent создаётся только после успешной отправки. Лимиты
backend: до 100 recent и 200 favorites.

Backend enforcement на дату снимка:

- library service отклоняет любое сохранение KLIPY до database write;
- отправка KLIPY message пропускает library upsert и не создаёт recent,
  `gif_library_changed` или GIF library revision;
- `/gifs/library` и `/gifs/sync` имеют server-side filter `provider != klipy`;
- `PUT /gifs/favorites` с KLIPY token возвращает
  `409 detail="klipy_gif_library_not_available"` до cache/DB mutation;
- в live database KLIPY library rows: `0`;
- targeted compliance suite: `66 passed`.

Backend blocker снят. ZIP остаётся заблокированным только до client
verification: favorite UI скрыт, KLIPY full media не попадает в persistent
cache, attribution имеет text + logo и CDN request не получает Nexus auth.

## 10. Error и fallback states

| Сигнал | Состояние iOS |
|---|---|
| `configured=false`, `source=none` | скрыть/disable picker, показать `unavailable_reason` без бесконечного retry |
| `configured=true`, `online_configured=false`, `source=nexus` | показать встроенный Nexus catalog; KLIPY branding не показывать |
| `source=nexus`, `degraded=true` | online provider временно недоступен; показать Nexus fallback и ненавязчивый retry |
| `configured=true`, пустой `results` | нормальная пустая выдача, не ошибка конфигурации |
| `400 invalid_gif_query` | исправить/сбросить query, автоматически не повторять |
| `400 invalid_gif_position` | сбросить cursor и загрузить первую страницу |
| `400 invalid_gif_selection` | удалить token; перечитать picker/library |
| `401` | один single-flight refresh, затем один retry |
| `403/404` chat access | закрыть picker для недоступного/удалённого чата |
| `409 gif_not_available_in_encrypted_chat` | скрыть plain GIF flow в E2EE chat |
| `409 klipy_gif_library_not_available` | terminal для library mutation: убрать favorite action, не повторять; search/trending/send остаются доступны |
| `410 gif_selection_expired` | обновить token, сохранив `client_temp_id` |
| `429` | уважать `Retry-After`, debounce search и применить backoff |
| `503 gif_provider_unavailable` | backend обычно отдаёт Nexus fallback; если fallback нет — retry с backoff |
| ошибка загрузки `static.klipy.com` | отдельный CDN/network retry state; не вызывать Nexus preview proxy |

`detail` может быть строкой или объектом с `code`. Полный перечень находится в
`ERROR_CATALOG.md`. В диагностику допускается redacted `X-Nexus-Trace-Id`, но не
Bearer token, `selection_token`, полный media URL query или пользовательский
поисковый текст.

## 11. Swift wiring checklist

### Networking и модели

- [ ] Сгенерировать/проверить модели по приложенному `openapi.json`; задать
      `JSONDecoder.keyDecodingStrategy = .convertFromSnakeCase` либо явные
      `CodingKeys`.
- [ ] Представлять provider/source как forward-compatible String/unknown case.
- [ ] Реализовать authenticated request builder с Nexus headers и single-flight
      refresh; не использовать его Bearer headers для KLIPY media session.
- [ ] Разделить Nexus API session и provider media loader.
- [ ] Не помещать KLIPY key/client key в iOS target или CI variables клиента.

### Picker state

- [ ] При открытии вызвать `/gifs/status`; учитывать `configured`, а не только
      `online_configured`.
- [ ] Начать с `/gifs/trending`, search debounce делать на клиенте; отменённые
      responses не должны менять новый query state.
- [ ] Хранить `next_position` opaque и сбрасывать при изменении query/chat/locale.
- [ ] Обновлять `source`, `degraded` и `attribution` из каждого page response.
- [ ] Использовать `preview_url` и server dimensions для grid layout.

### Media и UI

- [ ] Для KLIPY разрешать exact HTTPS host `static.klipy.com`; Nexus relative URL
      разрешать только относительно `NEXUS_API_ORIGIN`.
- [ ] Не передавать access token/cookies/provider token на KLIPY CDN.
- [ ] Не сохранять full KLIPY GIF в persistent disk cache; ограничить memory и
      отменять off-screen downloads.
- [ ] Показывать response attribution и официальный theme-appropriate PNG из
      `branding/klipy/`; semantic label точно `Powered by KLIPY`.
- [ ] Рендерить branding через aspect-fit без crop/stretch/recolor/tint и не
      оставлять stale Tenor/Nexus подпись после смены source.
- [ ] На CDN error показывать retry tile/message без подмены URL.

### Selection, outbox и library

- [ ] Передавать в `/messages/` только `gif_token` и стабильный
      `client_temp_id`; не создавать attachment вручную.
- [ ] Хранить pending send в durable outbox и повторять с тем же ID.
- [ ] На `gif_selection_expired` для KLIPY повторять search/trending; reselect
      использовать только для Nexus/legacy, не меняя operation ID.
- [ ] Не показывать favorite action и не создавать recent для KLIPY; сохранить
      defensive filter, хотя compliant backend уже исключает KLIPY из library/sync.
- [ ] Негативный вызов KLIPY favorite декодирует точный terminal
      `409 klipy_gif_library_not_available` и не ставится в retry outbox.
- [ ] Nexus/legacy recent считать подтверждённым только после server commit/sync.
- [ ] Применять `/gifs/sync` snapshot атомарно; `gif_library_changed` считать
      invalidation, а не patch.
- [ ] `/gifs/sync`, favorites и reselect применять только к Nexus/legacy items.
- [ ] Скрывать plain GIF picker в closed/E2EE chat.

### Обязательные проверки

- [ ] Выполнить GIF/MEDIA cases и Nexus/legacy GIFSYNC cases из
      `ACCEPTANCE_MATRIX.md` на реальном iPhone.
- [ ] Проверить отсутствие строк `KLIPY_API_KEY`, реального provider host API
      key и `selection_token` в app bundle, logs, analytics и crash reports.
- [ ] Проверить fallback KLIPY outage → Nexus, cursor pagination, token expiry,
      offline send retry и восстановление после process kill.
- [ ] Проверить, что KLIPY send не создаёт recent/library invalidation, а
      `/gifs/library` и `/gifs/sync` возвращают только Nexus/legacy items.
