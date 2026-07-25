# NexusChat native iOS acceptance matrix

Матрица проверяется на реальном iPhone и минимум одном Android/Web клиенте.
Она не содержит тестовых credentials: разработчик использует собственную
учётную запись и разрешённые устройства.

## 1. REST/auth baseline

| ID | Сценарий | Ожидаемый результат |
|---|---|---|
| AUTH-01 | email-code login и registration | получена native token pair; tokens только в защищённом хранилище |
| AUTH-02 | несколько параллельных `401` | выполнен один refresh; запросы повторены не более одного раза |
| AUTH-03 | timeout/`5xx` refresh | локальная сессия не удалена |
| AUTH-04 | revoked session | HTTP `401`, WS `session_revoked`/close `4001`, локальный logout |
| AUTH-05 | mandatory update | `426 update_required`, networking/outbox остановлены до обновления |

## 2. GIF providers и attribution

| ID | Сценарий | Ожидаемый результат |
|---|---|---|
| GIF-01 | `/gifs/status` с Nexus-only backend | picker доступен, attribution `Nexus GIFs` |
| GIF-02 | server KLIPY search/trending | API key остаётся на Nexus; iOS грузит media только с `static.klipy.com` и показывает `Powered by KLIPY` |
| GIF-03 | legacy Tenor contract | новый клиент не зависит от отключённого Tenor API; старые payload декодируются без падения |
| GIF-04 | online outage с Nexus fallback | `degraded=true`, results Nexus, UI остаётся рабочим |
| GIF-05 | pagination | `next_position` возвращён byte-for-byte, дубликатов/пропусков нет |
| GIF-06 | token в другом chat/user | `invalid_gif_selection`, send не создан |
| GIF-07 | истёкший token | `gif_selection_expired`; получен новый token, старый `client_temp_id` сохранён |
| GIF-08 | закрытый/E2EE chat | plain GIF picker скрыт: текущий backend не имеет special-media flow и не получает plaintext |
| GIF-09 | status/search/trending/library | `video_playback_configured` одинаково отражает доступность server transcoder |
| GIF-10 | bundle/log/network inspection | iOS не содержит KLIPY key, не вызывает `api.klipy.com` и не отправляет Nexus Authorization/cookies на `static.klipy.com` |
| GIF-11 | KLIPY attribution на light/dark surface | выбран официальный black-wordmark/white-wordmark PNG из `branding/klipy/`; aspect-fit, без crop/stretch/recolor/tint; semantic label точно `Powered by KLIPY`; stale Tenor/Nexus label отсутствует |

## 3. GIF document playback

| ID | Сценарий | Ожидаемый результат |
|---|---|---|
| MEDIA-01 | первая отправка KLIPY GIF | message содержит direct `static.klipy.com` GIF/thumbnail, attribution и не содержит `document_id` |
| MEDIA-02 | KLIPY playback | direct GIF циклический, правильный aspect ratio; CDN error даёт retry state |
| MEDIA-03 | Nexus/legacy document playback | poster виден до кадра; MP4 muted, loop, правильный aspect ratio |
| MEDIA-04 | signed URL истёк | `/media/documents/{id}` возвращает новые signed primary/variants; playback возобновлён |
| MEDIA-05 | document revision вырос | старые URL/metadata сброшены, загружена новая revision |
| MEDIA-06 | неизвестный/чужой document ID | одинаковый `404`, данные другого пользователя не раскрыты |
| MEDIA-07 | legacy message без document | fallback GIF/image работает без падения |
| MEDIA-08 | background/resume дольше TTL URL | document refresh выполняется до/после первого `403`, UI не зацикливается |
| MEDIA-09 | full KLIPY GIF | loader ограничен памятью и не создаёт persistent disk/file/media-library copy; search thumbnail cache разрешён отдельно |

## 4. GIF library multi-device: Nexus/legacy only

| ID | Сценарий | Ожидаемый результат |
|---|---|---|
| GIFSYNC-01 | cold `/gifs/sync` | server возвращает только Nexus/legacy recent+favorites; snapshot сохранён одной local transaction вместе с hash/revision |
| GIFSYNC-02 | повтор с ETag/hash | `304`, local snapshot не очищен |
| GIFSYNC-03 | favorite Nexus/legacy item на Android | iOS получает durable `gif_library_changed`, sync показывает item |
| GIFSYNC-04 | send Nexus/legacy GIF на Web/Android | iOS получает новый recent и увеличенную revision |
| GIFSYNC-05 | unfavorite на iOS при потерянном response | idempotent retry не создаёт ошибку/дубль |
| GIFSYNC-06 | process kill между event и UI | после replay event применяется один раз; sync восстанавливает state |
| GIFSYNC-07 | KLIPY favorite UI и принудительный API call | favorite control отсутствует; direct `PUT /gifs/favorites` даёт exact `409 klipy_gif_library_not_available`, terminal без retry |
| GIFSYNC-08 | успешный KLIPY send | message отправлен, но recent row, GIF library revision и `gif_library_changed` не создаются |
| GIFSYNC-09 | `/gifs/library` и `/gifs/sync` при KLIPY online provider | responses содержат только Nexus/legacy items; defensive client filter также не пропускает KLIPY |
| GIFSYNC-10 | backend compliance snapshot | targeted tests `66 passed`, live KLIPY library rows `0` |

## 5. Sticker library

| ID | Сценарий | Ожидаемый результат |
|---|---|---|
| STK-01 | cold `/stickers/sync` | packs/recent/favorites/order применены атомарно |
| STK-02 | ETag/hash совпал | `304`, cached library сохранена |
| STK-03 | install/uninstall/favorite/recent clear | revision растёт только при реальном изменении; приходит durable event |
| STK-04 | reorder | body содержит каждый installed pack ровно один раз; порядок совпадает на устройствах |
| STK-05 | search cursor | cursor работает только с исходными q/emoji/lang; подмена даёт `invalid_sticker_cursor` |
| STK-06 | pack content изменён | pack revision/hash меняется, установленный iOS получает обновление |
| STK-07 | old sticker без document | `image_url` fallback работает |
| STK-08 | new static sticker document | nested/situational document отображается, URL обновляется по ID |
| STK-09 | animated GIF upload | понятный `animated_sticker_format_unsupported`, false static animation не создаётся |
| STK-10 | отправка installed/public/owned sticker | message создан idempotently, recent sync обновлён |

## 6. WebSocket/outbox/replay

| ID | Сценарий | Ожидаемый результат |
|---|---|---|
| WS-01 | disconnect после socket write до ACK | operation остаётся в outbox и повторяется с тем же ID |
| WS-02 | duplicate same ID/payload | `operation_ack.status=duplicate`, один server mutation |
| WS-03 | same ID/different payload | terminal `operation_id_reused_with_different_payload`; новый ID автоматически не создаётся |
| WS-04 | crash после local event apply до ACK | replay dedup по `event_id`, cursor не откатывается |
| WS-05 | paged replay | страницы применяются по cursor до `has_more=false` |
| WS-06 | cursor outside retention | REST reconciliation выполнена, pending outbox не удалён |
| WS-07 | `gif_library_changed`/`sticker_library_changed` replay | вызывается соответствующий sync; event ACK после local commit |
| WS-08 | typing/presence storm | ephemeral events не попадают в durable outbox и не вытесняют сообщения |
| WS-09 | сеть недоступна долго | reconnect с jitter продолжается без лимита 20 попыток |

## 7. Message consistency

| ID | Сценарий | Ожидаемый результат |
|---|---|---|
| MSG-01 | text/sticker/GIF retry | stable ID, один message, одинаковый result после duplicate |
| MSG-02 | edit/delete/reaction/read/forward/pin retry | удаление из outbox только после accepted/duplicate ACK |
| MSG-03 | incoming while reading history | scroll не прыгает; read только после реальной видимости |
| MSG-04 | reconnect после offline sends | queued/sync/failed UI различимы; terminal error позволяет manual retry/edit |

## 8. E2EE/closed chat

| ID | Сценарий | Ожидаемый результат |
|---|---|---|
| E2EE-01 | Android → iPhone и iPhone → Android vectors | interop vectors проходят byte-for-byte |
| E2EE-02 | retry after restart | повторяется тот же ciphertext fanout/`client_temp_id`, не новое шифрование |
| E2EE-03 | plain GIF/sticker попытка | обычный message route отклоняет; server plaintext не получает |
| E2EE-04 | report | раскрываются только явно выбранные сообщения после preview пользователю |
| E2EE-05 | logout/delete account | local keys/state уничтожены согласно policy |

## 9. Calls Android ↔ iPhone ↔ Web

Для каждого направления проверить answer, decline, caller cancel, no answer,
screen lock/background, Wi-Fi↔LTE, энергосбережение, убитый процесс и reconnect.
Ожидается единый terminal server status по `call_id` на всех устройствах.
PushKit/CallKit/оба WS — transports, а recovery всегда сверяется через
`/calls/ringing` и `/calls/{call_id}/setup`.

## 10. Release gate

Релиз блокируется, если:

- потеряна хотя бы одна durable mutation/event;
- UI удаляет outbox до ACK;
- iOS вызывает `api.klipy.com`/Tenor API или содержит provider key; прямой media host `static.klipy.com` разрешён;
- Nexus Bearer token/cookies уходят на KLIPY CDN, либо full KLIPY GIF сохраняется
  в persistent disk cache;
- KLIPY выдача не имеет официального theme-appropriate PNG/attribution,
  branding изменён/cropped/recolored либо accessibility label отличается от
  `Powered by KLIPY`;
- KLIPY item сохраняется/показывается в server/local recent, favorites или sync,
  либо iOS предлагает favorite для `provider=klipy`;
- KLIPY favorite error не декодируется как terminal exact
  `409 klipy_gif_library_not_available`;
- expired signed URL приводит к постоянной поломке media;
- GIF воспроизводится со звуком или не циклически при готовом MP4;
- closed/E2EE chat передаёт plaintext GIF/sticker серверу;
- Android↔iPhone↔Web расходятся в terminal call state;
- приложенный OpenAPI/fixtures не декодируются текущими моделями.
