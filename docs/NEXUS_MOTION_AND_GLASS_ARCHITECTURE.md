# Nexus Motion & Liquid Glass Architecture

Статус: архитектурный контракт и план миграции  
Дата аудита: 14 июля 2026  
Область: мобильный Nexus на Flutter, iOS-адаптер UIKit и текущий HTTP/WebSocket backend

## 1. Назначение и обязательные решения

Этот документ фиксирует единую архитектуру для трёх связанных направлений:

1. shared-element анимации отправки сообщений по мотивам `105.mp4`;
2. Attachment Hub, выросший из кнопки скрепки, по мотивам `733.mp4`;
3. системный control layer в стиле Liquid Glass по мотивам `7499.mp4`.

Референсы задают причинность и хореографию, но не копируются визуально. Nexus сохраняет собственную тёмную палитру, текущую структуру продукта и плоский content layer.

Ключевые решения:

- Локальное сообщение создаётся до сети. Анимация никогда не ждёт backend ACK.
- Для каждого сообщения используется стабильный `clientMessageId`; server id не меняет идентичность transition.
- Геометрия source и destination измеряется в координатах одного корневого overlay.
- Snapshot создаётся не более одного раза, затем анимируются только transform, position, clip/mask, corner radius и opacity.
- Состояние визуального transition и состояние доставки независимы.
- Attachment Hub — набор подключаемых модулей, а не один монолитный bottom sheet.
- Liquid Glass применяется к control layer. Сообщения, списки, карты, фотографии и формы остаются спокойными плоскими поверхностями.
- Нативный iOS 26 glass используется точечно. Flutter fallback обязан иметь ту же геометрию и семантику.
- Нижняя навигация в эту миграцию не входит и не должна изменяться.

## 2. Что действительно показано в референсах

### 2.1. `105.mp4`: отправка сообщений

Параметры файла: 25,333 с, 1080 × 1080, 60 fps.

Ключевые участки, погрешность таймкода около 50 мс:

| Таймкод | Наблюдаемое поведение |
|---|---|
| 1,03–1,20 | Короткое `Hello!` перемещается из composer в bubble. |
| 3,05–3,22 | Однострочное длиннее первого перемещается тем же способом. |
| 5,05–5,35 | Emoji вырастает из строки ввода, приземляется справа и продолжает менять кадры. |
| 7,05–7,27 | Reply preview и текст отправляются как связанный блок. |
| 9,05–9,35 | Reply preview и большой emoji сохраняют пространственную связь. |
| 11,05–11,25 | Многострочный текст становится bubble без посимвольного morph. |
| 13,03–13,23 | Высокий текстовый блок раскрывается вместе с синхронным scroll списка. |
| 15,03–15,25 | Длинный reply повторяет тот же coordinated reveal. |
| 17,05–17,40 | Sticker увеличивается из конкретной ячейки picker и летит вверх-вправо; picker остаётся на месте. |
| 19,05–19,42 | Второй sticker повторяет переход, сохраняя reply context. |
| 22,05–22,55 | Recording bar становится voice bubble; duration, waveform и ведущая круглая кнопка не мигают. |
| 24,03–24,43 | Загруженный link preview поднимается и раскрывается целой карточкой. |

Короткие text-переходы в ролике занимают примерно 150–220 мс, sticker — около 350 мс, voice/link — 400–500 мс. В Nexus короткий текст следует сделать немного медленнее, 280–360 мс, чтобы связь source → destination читалась на современном интерфейсе. Переносится не старая графика Telegram, а три свойства:

- source не исчезает до появления destination;
- список резервирует место и прокручивается согласованно с полётом;
- metadata, timestamp, tail и delivery status появляются после посадки, а не летят вместе с основным контентом.

Ролик не показывает photo, video, file, contact, location, poll, checklist и video note. Их хореография ниже является продуктовым расширением, а не наблюдением из видео.

### 2.2. `733.mp4`: скрепка и Attachment Hub

Параметры файла: 9,000 с, 1920 × 1920, 60 fps.

| Таймкод | Наблюдаемое поведение |
|---|---|
| 0,70–1,45 | Вокруг paperclip растёт стеклянная линза; кнопка остаётся смысловым центром. |
| 1,50–1,85 | Из области paperclip появляется маленькая rounded card и расширяется до attachment sheet. |
| 2,15–2,80 | Gallery → File: glass reaction на dock, контент меняется через blur/crossfade. |
| 3,15–3,85 | File → Location повторяет тот же паттерн. |
| 4,15–4,85 | Search расширяется, sheet переходит к большему detent, затем появляется keyboard. |
| 5,15–5,65 | Результаты поиска мест проявляются списком. |
| 6,10–6,45 | Выбранное место получает стеклянную реакцию. |
| 6,55–6,85 | Sheet схлопывается, а под ним формируется map message с тем же marker/name. |
| 8,35–8,65 | Зернистый dissolve зацикливает рекламный ролик; это не продуктовая анимация. |

Полное открытие в ролике длится около 1,1 с — для продукта это слишком долго. Nexus использует 300–420 мс, оставляя ту же причинность: paperclip → общая форма → sheet → dock/content.

В видео детализированы Gallery, File и Location. Poll, Checklist и Contact видны только как пункты dock, поэтому их UX определяется этим документом.

### 2.3. `7499.mp4`: системный Liquid Glass

Параметры файла: 13,000 с, 1920 × 1920, 60 fps.

| Таймкод | Наблюдаемое поведение |
|---|---|
| 0,00–0,40 | Абстрактный circle → title capsule; это заставка, не реальный экран. |
| 1,10–1,80 | Capsule делится на back/badge, title и avatar в общей visual group. |
| 2,20–2,70 | Live Location banner «прорастает» вниз из title control. |
| 3,15–3,65 | Pinned banner раскрывается под navigation controls. |
| 4,10–4,70 | Compact shape расширяется в единый alert; actions лежат внутри одной поверхности. |
| 6,10–6,90 | Нижняя capsule становится composer, edge controls отделяются после формирования формы. |
| 8,10–8,50 | Круглая Search становится длинным field, X отделяется соседним кругом. |
| 9,10–9,50 | Filters вырастают над search surface. |
| 10,10–10,55 | Один selected blob растягивается от старого segment к новому и сжимается. |
| 11,10–11,70 | Compact blob становится вертикальным context menu с единым фоном. |

Фон-сетка специально подчёркивает преломление. В реальном чёрном Nexus эффект должен читаться через тонкую кромку, tint и specular highlight, а не через сильный blur. Абстрактные межсценовые blobs, giant ripples и монтажные dissolve не являются обычными UX-переходами.

## 3. Визуальная система Nexus

### 3.1. Content layer и control layer

| Слой | Входит | Правило |
|---|---|---|
| Content | messages, chat rows, settings rows, media, maps, contacts, text, grids, poll options | Плоский, тёмный, без отдельного blur на каждой строке. |
| Control | navigation controls, search, composer chrome, floating actions, banners, alerts, menus, selected filters, transient sheets | Может использовать glass, press response и morph. |

Стекло не должно использоваться как декоративная рамка вокруг всего. Один логический набор controls получает одну стеклянную группу; длинный list остаётся обычным list.

### 3.2. Design tokens

Целевые значения совпадают с уже заложенной палитрой Nexus:

| Token | Значение | Назначение |
|---|---:|---|
| `regularTint` | white 2,5% | Обычный control glass. |
| `emphasizedTint` | `#0A84FF` 12% | Selected/prominent glass. |
| `border` | white 9% | Тонкая кромка. |
| `highlightedBorder` | white 16% | Pressed/selected/high contrast. |
| `innerHighlight` | white 8% | Верхний specular highlight. |
| `shadow` | black 28% | Лёгкое отделение от content. |
| `contentBackground` | `#000000` | Основной фон чата. |
| `sheetBackground` | `#111216` | Непрозрачная основа sheet. |
| `groupedSurface` | `#1C1C1E` | Cards и Reduce Transparency. |
| `primaryText` | `#F5F5F7` | Основной текст. |
| `secondaryText` | `#8E8E93` | Вторичный текст. |
| `accent` | `#0A84FF` | Accent/action. |
| `destructive` | `#FF453A` | Ошибки/destructive. |
| `success` | `#30D158` | Успех. |
| `smallRadius` | 14 pt | Малые объединённые части. |
| `controlRadius` | 18 pt | Обычные controls. |
| `panelRadius` | 24 pt | Banners/menus/cards. |
| `sheetRadius` | 30 pt | Верхние углы sheet. |
| `circularSize` | 44 pt | Видимый круглый control; hit target не менее 48 pt. |

### 3.3. Motion tokens

| Контент | Duration | Response | Damping |
|---|---:|---:|---:|
| short text | 280–360 мс | 0,40 | 0,88–0,92 |
| long text | 340–440 мс | 0,42 | 0,88–0,92 |
| large emoji | 320–380 мс | 0,42 | 0,86–0,90 |
| sticker | 320–420 мс | 0,44 | 0,86–0,90 |
| voice | 320–420 мс | 0,42 | 0,88–0,92 |
| video note | 340–440 мс | 0,44 | 0,88–0,92 |
| photo/video | 360–460 мс | 0,44 | 0,88–0,92 |
| file/location/contact/poll | 360–420 мс | 0,44 | 0,88–0,92 |
| search/category blob | 240–320 мс | 0,40 | 0,86–0,92 |

Flutter не имеет прямого аналога `UISpringTimingParameters(response:dampingFraction:)`. В реализации используется один централизованный перевод этих токенов в `SpringDescription`/simulation либо согласованную curve. Нельзя вручную подбирать разные `Curves.easeOutBack` в каждом widget.

## 4. Общая архитектура отправки

### 4.1. Компоненты

Целевая граница модулей:

```text
composer / picker / recorder / preview
                │
                ▼
MessageSourceGeometryRegistry ── snapshot once
                │
                ▼
MessageSendTransitionCoordinator ── SendTransitionQueue
                │                         │
                ├── optimistic store      └── max 3 active, 65 ms stagger
                ├── destination registry
                ├── scroll preparation
                └── NexusMessageTransitionOverlay
                              │
                              └── content-specific animator

HTTP upload/send + WebSocket ACK run independently beside this graph.
```

Обязательные типы:

- `MessageSendTransitionCoordinator` — управляет одним lifecycle по `clientMessageId`.
- `SendTransitionQueue` — ограничивает число активных snapshots и задаёт stagger.
- `MessageSourceGeometryRegistry` — composer, sticker cell, media preview, voice draft, video note.
- `MessageDestinationGeometryRegistry` — только оптимистичные outgoing bubbles.
- `MessageTransitionSnapshotProvider` — one-shot capture и гарантированный release.
- `NexusMessageTransitionOverlay` — единственный overlay над chat/list/composer/sheet.
- `MessageSendAnimating` и специализированные animators.
- `MessageIdentityMap` — стабильная связь `clientMessageId ↔ serverMessageId`.
- `MessageTransitionPresentationStore` — sidecar visibility/interactivity; geometry не хранится в backend model.

В текущем дереве уже есть контракты `send_transitions` для моделей состояния, source/destination registries, one-shot `RepaintBoundary` snapshot и очереди до трёх transitions. Они являются фундаментом, но сами по себе не означают, что coordinator, overlay и интеграция с chat lifecycle завершены.

### 4.2. Send lifecycle

Порядок является контрактом:

1. Send button принимает tap и немедленно блокирует только повторную локальную фиксацию этого draft.
2. Создаётся UUID/ULID `clientMessageId`. Timestamp не является достаточным идентификатором.
3. Draft превращается в immutable local payload; composer продолжает владеть исходными пикселями.
4. Optimistic message вставляется в store со статусом `sending`.
5. Destination registry помечает bubble как `hiddenForTransition`; bubble занимает реальную высоту, но исключён из hit testing и semantics.
6. Список выполняет мягкий auto-scroll при необходимости.
7. Source и destination измеряются относительно одного root overlay.
8. Source захватывается ровно один раз.
9. После успешного capture реальный source скрывается. До capture composer/picker не очищается.
10. Snapshot переносится в `NexusMessageTransitionOverlay`.
11. Специализированный animator выполняет shared transition.
12. При progress около 0,72 начинает проявляться destination bubble.
13. К progress 1,0 snapshot прозрачен, destination полностью видим и интерактивен.
14. Snapshot image/layer освобождается в `finally`, включая cancel, route pop и app background.
15. Composer очищается без скачка keyboard; placeholder можно вернуть после начала движения.
16. Network upload/send уже идёт параллельно и никак не задерживает шаги 7–15.
17. ACK заменяет только server identity/status, но не Flutter key и не `clientMessageId`.
18. Ошибка оставляет bubble на месте; retry не запускает send animation повторно.

Preparation budget — 100–180 мс. Если destination не измерен к deadline, запускается fallback возле нижнего правого края chat viewport.

### 4.3. Две независимые state machine

Один enum, где `animating` конкурирует с `uploading`, создаёт гонки: upload может начаться до завершения анимации. Источник истины должен содержать две оси.

```text
VisualTransitionState:
idle
→ preparingLocalMessage
→ reservingDestination
→ waitingForGeometry
→ animating(source, destination, progress)
→ completed | fallback | cancelled

DeliveryState:
local
→ queued | uploading(progress) | awaitingServer
→ sent → delivered → read
                  ↘ failed(retryable, code)
```

Публичный `OutgoingMessageSendState` допустим как проекция для UI/analytics, но не должен быть единственным внутренним состоянием. Изменение animation progress обновляет только overlay notifier/controller, а не весь message list.

### 4.4. Идентичность и интеграция со store

Сейчас мобильный chat хранит `_messages` внутри `State<ChatScreen>`, создаёт `temp_<microseconds>` и затем заменяет temp message объектом с server id. Это уже даёт optimistic UI, но недостаточно для shared transition и быстрых отправок.

Целевой store contract:

```text
insertOptimistic(localMessage)
acknowledge(clientMessageId, serverMessage)
updateDelivery(clientMessageId, status)
updateUpload(clientMessageId, progress)
fail(clientMessageId, failure)
retry(clientMessageId)
```

Правила:

- Widget key и destination registry всегда используют `clientMessageId`.
- `serverMessageId` добавляется в identity map после ACK, а не заменяет UI identity.
- Reply, upload progress, local media path и transition presentation сохраняются при merge server response.
- Fallback сопоставление ACK по одинаковому тексту запрещено: два одинаковых быстрых сообщения перепутаются.
- Store не хранит `Rect`, `AnimationController`, `ui.Image` или BuildContext.
- Geometry/presentation sidecar очищается после transition, но identity сохраняется до удаления сообщения из store.

Первый этап может адаптировать текущий `_messages` через bridge. Долгосрочно coordinator не должен жить внутри огромного `ChatScreen` state.

### 4.5. Geometry registry

Source и destination оборачиваются в один `RepaintBoundary` и имеют стабильный key. Frame переводится в координаты root `OverlayState`, а не сравнивается в локальных координатах разных subtree.

Правила измерения:

- source регистрируется конкретным `sourceId`, например `composer:text`, `sticker:<id>`, `voice:<draftId>`;
- destination регистрируется только по `clientMessageId`;
- измерение происходит после optimistic insertion и минимум одного end-of-frame;
- валидны только attached `RenderBox` с ненулевым size;
- при scroll принимается последняя стабильная frame; желательно два последовательных frame без существенного изменения;
- registry использует lease/owner при скрытии, чтобы два быстрых send не раскрыли общий composer source преждевременно;
- `hiddenForTransition` реализуется через opacity/IgnorePointer/ExcludeSemantics, не `Offstage` и не удаление из list;
- GlobalKey ставится на bubble container, а не на каждую строку `ListView` без необходимости.

Auto-scroll:

1. вставить скрытый destination;
2. начать scroll к нижней границе;
3. дождаться frame destination в пределах budget;
4. запустить snapshot по актуальной frame;
5. если пользователь активно scroll-ит, на 250–400 мс либо заморозить конфликтующий gesture, либо перейти к fallback; весь интерфейс блокировать нельзя.

### 4.6. Snapshot и overlay

Для Flutter-источника используется `RenderRepaintBoundary.toImage` один раз. Pixel ratio ограничивается так, чтобы самая длинная сторона texture обычно не превышала 2048 px. Для длинного текста flying texture ограничивается 180–240 pt по высоте.

`NexusMessageTransitionOverlay`:

- один `OverlayEntry` на chat route;
- расположен выше list, composer и Attachment Hub, но ниже system alerts/critical call overlay;
- `IgnorePointer` и `ExcludeSemantics` для всех snapshots;
- хранит максимум 2–3 lightweight entries;
- каждый entry имеет immutable snapshot и дешёвый presentation state;
- position вычисляется по quadratic/cubic arc, scale и rotation — отдельно;
- destination reveal передаётся в registry, не перестраивает весь list;
- cleanup выполняется в `try/finally` и при route disposal/lifecycle pause.

Нельзя каждый кадр:

- повторно выполнять text layout;
- вызывать `toImage`;
- обновлять `BackdropFilter`/blur radius;
- перестраивать `ListView`/все bubbles;
- декодировать full-resolution media;
- читать geometry через множество `GlobalKey`.

Platform views — MapKit, camera и native glass — не гарантируют корректный Flutter snapshot. Для них source module обязан заранее предоставить frozen bitmap/last frame/widget snapshot.

### 4.7. Общая физика

Arc строится между центрами source и destination. Control point находится на 14–32 pt выше линейной траектории. Для очень короткой дистанции дуга уменьшается до нуля.

- scale start: 0,96–1,00;
- mid-flight: максимум 1,01–1,03;
- end: 1,00;
- text/voice rotation: 0°;
- photo/video: максимум 1–2°;
- sticker: максимум 2–4°;
- snapshot opacity держится 1 до ~0,72, затем уходит в 0;
- destination opacity: 0 до ~0,68–0,72, затем 1;
- metadata/tail/status проявляются в последней трети.

### 4.8. Animators

| Animator | Source | Хореография | Особые ограничения |
|---|---|---|---|
| `TextSendAnimator` | Точный text region без caret/buttons | Text snapshot и bubble shell движутся вместе; shell меняет bounds/radius; baseline сохраняется. | Для long text mask раскрывает destination, snapshot ≤ 240 pt. |
| `LargeEmojiSendAnimator` | Emoji около caret | Emoji летит отдельно, scale до 1,04, очень мягкая посадка. | Только emoji-only message. Нативный emoji rendering. |
| `StickerSendAnimator` | Конкретная picker cell | Cell frame → destination, лёгкий scale/rotation; picker закрывается позади snapshot. | Сохранить playback position либо короткий crossfade текущего кадра. |
| `VoiceSendAnimator` | Frozen voice draft bar | Capsule → voice bubble; waveform/play/duration сохраняют места. | Waveform фиксируется до capture и не пересчитывается. |
| `VideoNoteSendAnimator` | Recorder preview | Circle остаётся circle, уменьшается, last frame не исчезает; progress ring morph. | Никакого чёрного кадра; camera session закрывается после snapshot. |
| `MediaSendAnimator` | Thumbnail/preview | Aspect-fill crop, bounds/radius/contents rect; первая media ведёт album. | Не растягивать pixels; остальные 35–60 мс stagger, не 10 full snapshots. |
| `FileSendAnimator` | File row | Icon/name baseline переходят в document bubble, size становится metadata. | Provider URL сначала копируется в Nexus temp. |
| `LocationSendAnimator` | Static map/card snapshot | Card/marker/name переходят в map bubble; interactive map подменяет bitmap после landing. | Не держать две активные map view. |
| `LinkPreviewSendAnimator` | URL text + готовая preview | Text летит первым, card раскрывается снизу. | Если metadata не готова, send text сразу; preview добавляется позже. |
| `PollSendAnimator` | Compact form preview | Header сохраняется, options раскрываются сверху вниз. | Vote controls становятся интерактивными только в destination. |
| `ChecklistSendAnimator` | Первые 2–3 строки | Snapshot летит компактно, остальные строки раскрываются в destination. | Не создавать texture всего checklist. |
| `ContactSendAnimator` | Avatar/name card | Avatar и name — shared elements, поля проявляются в конце. | Только подтверждённые пользователем поля. |
| `MessageSendFallbackAnimator` | Нет надёжной geometry/snapshot | Source fade, destination 0,97 → 1 + fade, 160–220 мс. | Используется также при Reduce Motion. |

`MessageSendAnimating` в Flutter должен иметь общий lifecycle `prepare → animate → cancel → release`. Animator не отправляет сеть и не изменяет store identity.

### 4.9. Composer и Send button

Send press:

- scale 1 → 0,88 за 70–90 мс;
- release 0,88 → 1 за 120–160 мс;
- light haptic;
- arrow может подняться на 1–2 pt;
- repeat блокируется только до создания local message/snapshot lease, не до HTTP response.

Long press открывает «Отправить без звука» и «Запланировать»; обычный send не запускается до выбора.

Composer:

- keyboard остаётся открыт;
- source скрывается только после capture;
- controller очищается после capture/start, а не до него;
- изменение высоты многострочного field анимируется отдельно от полёта;
- reply/edit/voice preview визуально объединены с composer, но snapshot включает только релевантный payload;
- caret, placeholder, paperclip, mic/camera и Send не входят в text snapshot.

Текущая `_isSending` остаётся true до завершения HTTP request и блокирует быстрые text send. Это нужно изменить: локальная защита заканчивается сразу после optimistic insertion; network concurrency регулируется отдельной очередью.

### 4.10. Network, ACK, upload и retry

Текущий проект уже имеет:

- optimistic temp message;
- `client_temp_id`/`clientTempId` для text и media request;
- durable text outbox на `SharedPreferences` с account scope и backoff;
- HTTP send и события WebSocket `message_sent`, `message_delivered`, `read`;
- media upload progress и cancel внутри temp bubble.

Целевой backend contract:

- client генерирует UUID/ULID `client_message_id`;
- POST и upload-finalize принимают его как idempotency key;
- HTTP response и все WS events возвращают тот же id;
- повторный POST с тем же id не создаёт дубликат;
- attachment message создаётся локально до upload;
- upload progress не меняет transition state;
- retry использует тот же client id и не повторяет animation;
- permanent failure возвращает privacy-safe code, transient failure остаётся в outbox.

Нельзя логировать text, captions, contact fields, coordinates с высокой точностью или private media URL. Существующий debug log `sendMessageHttp` с текстом должен быть удалён либо жёстко отключён в production.

## 5. Attachment Hub

### 5.1. UX flow

Открытие:

1. Tap paperclip, light haptic, scale 1 → 0,91.
2. В течение 0–80 мс появляется компактная glass reaction.
3. В 70–220 мс reaction расширяется до 84–116 pt, paperclip поворачивается не более 8–12°.
4. В 160–360 мс форма соединяется с нижним sheet; chat dimming достигает только 0,12–0,20.
5. Сначала стабилизируется silhouette sheet, затем header, active module и dock.
6. Opening завершается за 300–420 мс, а не за 1,1 с как в рекламном референсе.

Переключение category:

1. moving blob начинает движение/растяжение;
2. старый module suspend/cancel async generation;
3. около середины transition контент меняется `opacity 1 → 0`, offset `0 → -8`, затем `8 → 0`, duration 180–240 мс;
4. новый module load/restore draft;
5. blob заканчивает движение за 240–320 мс;
6. selection haptic происходит после прохождения середины;
7. быстрый повторный tap продолжает из текущего visual state и отменяет предыдущую async generation.

Отправка:

1. module возвращает `PreparedAttachment`;
2. source card не удаляется;
3. `AttachmentSendBridge` создаёт local message и резервирует destination;
4. snapshot source переносится в общий send overlay;
5. sheet уходит вниз позади snapshot, dock растворяется;
6. snapshot становится bubble;
7. upload продолжается внутри bubble;
8. только после landing тяжёлые preview resources освобождаются.

Закрытие без send сохраняет draft. Poll/checklist text сохраняется обязательно; gallery/file selection — по продуктовой политике, по умолчанию в рамках текущего chat.

### 5.2. State machine

```text
closed
→ opening(sourceFrame, progress)
→ presented(category, detent)
↔ switchingCategory(from, to, progress)
↔ searching(category)
↔ previewing(attachmentId)
→ preparingSend
→ sending(attachmentId/clientMessageId, progress)
→ closing → closed

presented → interactivelyDismissing(progress)
             ├── cancel → presented
             └── commit → closing

любое load/prepare → failed(error) → recover → presented
```

`AttachmentCoordinator` владеет state, active category, detent, drafts и module lifecycle. Sheet view только отображает state и отправляет intents.

В текущем дереве уже есть базовые `AttachmentCategory`, `PreparedAttachment`, sealed sheet states, module registry/coordinator и account-scoped draft store. Реальные шесть модулей, custom sheet UI, permissions и send bridge ещё должны считаться отдельными deliverables.

### 5.3. Plugin boundary

Flutter-эквивалент `AttachmentModule`:

```text
category, title, icon
preparedAttachments, canSend, isLoading
load()
suspend()
restoreDraft(serializedDraft)
exportDraft()
clearDraft()
buildView(context, moduleContext)
dispose()
```

Правила:

- Coordinator знает только protocol и `PreparedAttachment`.
- Одновременно mounted только active heavy module.
- Inactive controller может хранить лёгкий state, но camera/map/player observers остановлены.
- Все async operations имеют generation/cancellation token.
- Module не вставляет message напрямую и не закрывает sheet самостоятельно.
- Backend-specific payload инкапсулирован в `AttachmentSendPayload` и валидируется send bridge.

### 5.4. Custom bottom sheet

Detents:

- compact: 42–48% доступной высоты;
- medium: 68–78%;
- large: safe-area full screen с небольшим верхним inset.

Предпочтительные: Gallery medium, Files medium, Location large, Poll medium, Checklist medium, Contact large.

Sheet учитывает keyboard, Dynamic Island/safe area и маленькие iPhone. Drag выбирает detent по position + velocity. Corner radius и dimming интерполируются, dock слегка сжимается.

Gesture arbitration:

- inner scroll не отдаёт drag sheet, пока offset > 0;
- при offset 0 downward drag переходит sheet;
- map pan никогда не закрывает sheet; drag sheet начинается только с header/handle/нейтральной зоны;
- photo grid и file swipe actions не включают horizontal category swipe;
- keyboard dismiss не должен случайно закрывать sheet;
- интерактивный cancel возвращает тот же mounted module без пересоздания.

### 5.5. Category dock и liquid blob

Dock — одна floating glass capsule над safe area/keyboard. Все items имеют hit target минимум 52–60 pt по ширине. На узких устройствах dock прокручивается, первая и последняя category не обрезаются.

Selected blob — один объект, а не background каждого item. Его geometry хранится централизованно. При обычном motion он кратко растягивается по горизонтали; при Reduce Motion выполняется только crossfade selected fill.

Нативный iOS segmented control допустим только если он сохраняет требуемые шесть items, accessibility и идентичную layout geometry. Иначе dock остаётся Flutter-rendered, а native glass используется как пассивная подложка логической группы.

### 5.6. Native Liquid Glass и fallback

Текущий iOS bridge уже содержит:

- `UIGlassEffect` для passive surface на iOS 26;
- native glass/prominent glass `UIButton.Configuration` при сборке подходящим SDK/compiler;
- native `UISegmentedControl`;
- `UIVisualEffectView`/Material fallback на старых iOS;
- Flutter `BackdropFilter` fallback для transient routes.

Архитектурные ограничения:

- `UiKitView` дорог и не должен создаваться для каждой row/cell.
- Platform view teardown может конфликтовать с reverse animation popup route. Transient alert/menu/sheet использует Flutter fallback или отдельный стабильный native host.
- Native control и Flutter child не могут произвольно morph-иться как один SwiftUI hierarchy. Для shared transition всё равно нужен frozen snapshot.
- На iOS 26 один native container создаётся на логическую fixed group, а не на весь экран.
- На iOS 13–25 сохраняется та же geometry через dark material, tint, border и highlight; требование исходного промта «iOS 17+» не соответствует текущему deployment target iOS 13 и требует отдельного продуктового решения.

Reduce Transparency заменяет glass на solid `#1C1C1E`. Low Power Mode отключает specular movement и снижает blur. Increase Contrast усиливает border, но не меняет размеры.

### 5.7. Modules

#### Gallery

- Camera tile + thumbnail grid 3/4 columns.
- Не декодировать originals; thumbnail cache и prefetch.
- Multi-select сохраняет порядок; selection badge morph, preview strip, reorder/remove.
- Limited Photos access показывает системное действие «Выбрать ещё фото».
- Long press открывает fullscreen preview; crop/trim/mute/cover являются отдельным editor flow.
- Album send: один leading snapshot, остальные tiles проявляются stagger 35–60 мс.

Текущий `image_picker.pickMultipleMedia` даёт базовый выбор, но не custom recent grid, limited-library management, ordering strip и prefetch. Для полного модуля нужен Photos bridge/plugin.

#### Files

- Быстрые действия «Файлы» и «Галерея как файл».
- Recent/drafts/search/type filter/sort.
- Security-scoped provider URL немедленно копируется в Nexus-owned temp/support directory; bookmark/provider URL не хранится в message.
- Проверяются existence, readable access, size entitlement и MIME/UTType.
- Backend malware validation остаётся серверной обязанностью.

Текущий `file_picker` и upload limit можно переиспользовать, но durable copied resource/outbox отсутствует.

#### Location

- Одна живая MapKit/map view, current/selected marker, current-location/style/search controls.
- Search переводит sheet в large detent и держит dock над keyboard.
- Выбор place создаёт static map snapshot + name/address/distance.
- Live location требует duration, privacy explanation, backend session id и stop action.
- При смене category observers/location updates останавливаются.

В текущих dependencies нет MapKit Flutter wrapper/geolocation module и backend schema location/live-location.

#### Poll

- Question, минимум два валидных options, add/reorder/delete.
- Anonymous, multiple answers, quiz/correct answer/explanation, optional deadline.
- Send доступен только при валидной модели.
- Draft сериализуется на каждом meaningful edit с debounce.

Текущий backend/message model не имеет типизированной poll schema.

#### Checklist

- Title, items, reorder/delete, optional assignee/due date/participant editing.
- Новая строка появляется height + fade.
- Draft обязателен и account/chat scoped.

Текущий backend/message model не имеет checklist schema и conflict/version contract.

#### Contact

- System Contacts permission, search/recent, one/multi-select.
- Preview перечисляет только выбранные name/phone/email fields.
- Скрытые поля не отправляются без подтверждения.
- Отказ в permission не закрывает весь Hub.

Текущий app contact list — серверные Nexus users, а не системный Contacts framework; потребуется отдельный native/plugin слой и backend payload.

### 5.8. Permissions

| Capability | Состояния | UX |
|---|---|---|
| Photos | notDetermined/full/limited/denied | Request только по действию; limited management; Settings CTA при denied. |
| Camera | notDetermined/granted/denied/restricted | Объяснение перед request; module остаётся доступным без camera tile. |
| Microphone | notDetermined/granted/denied/restricted | Нужно для video audio/voice; без него предложить mute where valid. |
| Location When In Use | notDetermined/approximate/precise/denied | Static search доступен без текущей точки; Settings CTA; не блокировать Hub. |
| Contacts | notDetermined/limited-or-granted/denied | Пояснить поля; manual/share alternative при denied. |
| Files provider | security-scoped access per URL | Начать access, скопировать, закончить access в `finally`. |

Permission status не хранится как бессрочная истина в module; перечитывается при app resume. Запросы не должны запускаться автоматически при простом переключении tab.

### 5.9. Draft storage

Draft key: account id + chat id + schema version. Сохраняются category, detent и module draft. Не сохраняются bitmap thumbnails, raw contact book, precise live coordinates и provider security tokens в `SharedPreferences`.

- Poll/checklist/contact field selection — JSON metadata.
- Gallery/file selection — Nexus-owned local resource references и минимальная metadata.
- Voice/video drafts уже имеют отдельный durable `RecordingDraftStore`; его не дублировать.
- Large binary data лежат в Application Support/temp с manifest и TTL cleanup.
- Draft write сериализован и debounced; corrupt/old schema безопасно очищается.
- Logout/account switch очищает или изолирует ресурсы по account scope.

### 5.10. AttachmentSendBridge

`AttachmentSendBridge` — единственная точка, соединяющая Hub, optimistic store, transition и upload.

```text
PreparedAttachment[]
  → validate local resources and entitlement
  → create clientMessageId
  → insert optimistic MessageAttachment/local payload
  → reserve hidden destination
  → capture selected source
  → start shared transition + sheet close
  → enqueue upload/finalize independently
  → release module preview after landing
```

Bridge возвращает Hub результат `accepted(clientMessageId)` сразу после локальной фиксации, не после upload. Ошибка до local insertion оставляет sheet открытым; ошибка сети после insertion отображается в bubble.

Для multi-attachment один client id представляет album/message. Не создавать отдельное сообщение и transition для каждого файла, если продукт ожидает album.

## 6. UI audit и migration matrix

Нижняя навигация намеренно отсутствует в этой матрице: её geometry, icons, labels, order, active indicator и navigation logic не изменяются.

| Зона | Текущее состояние проекта | Целевой компонент | Content остаётся плоским | Morph | Fallback | Риск |
|---|---|---|---|---|---|---|
| Chat header | Material `AppBar`; уже есть native glass back и title surface | `NexusGlassNavigationHeader`, back/title/avatar/action group | Да | title ↔ profile hero, banners | Flutter material/solid | Platform-view composition и scroll edge, средний |
| Message selection header | Material `AppBar` + native icon buttons | Compact glass selection toolbar | Да | normal header ↔ selection toolbar | Flutter surface | Много actions на узком экране, низкий/средний |
| Chat composer | Native glass paperclip/send и Flutter input capsule; несколько recorder paths | `NexusGlassComposer` + единый recorder state + transition sources | Да | mic/camera ↔ Send; reply panel; send source | Flutter dark material | Keyboard/layout и platform view, высокий |
| Reply/edit/voice draft | Встроены в большой ChatScreen widget tree | Unified composer panels | Да | height + shape continuity | Solid grouped surface | State races, высокий |
| Pinned/connection/live location banners | Частично разные widgets/snack patterns | `NexusGlassBanner` | Да | source/close ↔ banner | Flutter/solid | Не допустить скачок list inset, средний |
| Chat list navigation | Material `AppBar`; search уже использует glass field | Glass header + `NexusGlassSearchExperience` | Chat rows да | search button ↔ field | Flutter fallback | Focus/keyboard, средний |
| Global search filters | Нет единого системного API | Search capsule + one-blob segmented filter | Results да | moving blob | Flutter segmented | Rapid interruption, средний |
| Attachment menu | Простой `showModalBottomSheet`, 4 gradient tiles | `NexusAttachmentSheet` + 6 plugin modules | Module cards/lists да | paperclip ↔ sheet/dock/source ↔ message | Custom Flutter sheet; native fixed controls | Самая большая новая подсистема, высокий |
| Message context menu | Есть custom `message_context_overlay` и несколько menu paths | `NexusGlassContextMenu` + anchored overlay | Message да | selected message lift + menu scale | Flutter only in popup | Edge placement/scroll, средний |
| Alerts/confirmations | Много `AlertDialog`/`CupertinoAlertDialog` по screens | `showNexusGlassAlert`/единый dialog host | Подложка да | scale/fade; optional source morph | Solid `#1C1C1E` | Массовая миграция и lifecycle, средний |
| Action sheets/bottom sheets | Много независимых `showModalBottomSheet` | `NexusGlassBottomSheet` + lifecycle-safe route | List rows да | short slide/shape | Flutter material | Native view teardown, средний |
| Profiles | `SliverAppBar`, large avatar, частичные glass buttons | Profile content + floating glass controls | Bio/media/groups да | avatar ↔ toolbar avatar, title collapse | Hero/Flutter | Hero с network image, высокий |
| Settings | Grouped dark cards + Material AppBar, отдельные sheets/dialogs | Flat grouped content + glass nav/search/transient actions | Да | Только transient controls | Solid grouped | Over-glassing, низкий/средний |
| Chat/groups/contacts FAB | Часть уже native prominent glass | `NexusGlassFloatingAction` | Да | FAB ↔ create panel where needed | Material prominent | Overdraw/glow, низкий |
| Media preview controls | Material FAB/AppBar и custom overlay | Glass close/more/send/progress group | Media да | thumbnail ↔ preview ↔ bubble | Flutter controls | Video texture/platform composition, высокий |
| Voice playback/progress | Bubble controls + mini-player | `NexusGlassProgressControl` только для floating/temporary control | Bubble content да | mini-player/banner expansion | Solid/translucent | Frequent progress rebuild, средний |
| Story controls | Custom viewer/tray, Material sheets/dialogs | Glass temporary controls; story media остаётся content | Да | avatar/story hero where stable | Flutter | Video + blur overdraw, высокий |
| Calls/live controls | Native/Flutter mixed controls | Compact logical glass groups | Call video да | state-specific group morph | Native/Material | Real-time video GPU budget, высокий |
| In-app notifications/toasts | SnackBar и custom connection banner | `NexusGlassToast`/`NexusGlassBanner` | Да | short reveal/retract | Solid | Route/safe-area stacking, низкий |
| Upload/download indicators | Встроенные progress maps и отдельные controls | Progress внутри owning bubble/banner/control | Да | icon ↔ progress ↔ status | Flutter | Rebuild frequency, средний |

Порядок миграции:

1. Стабилизировать tokens/environment и compile/test baseline.
2. Завершить primitives: surface/button/capsule/search/segmented/banner/alert/menu/sheet.
3. Внедрить stable client identity и optimistic store bridge.
4. Завершить send coordinator/overlay и text/voice/video-note paths.
5. Построить custom Attachment Hub и Gallery/File bridge.
6. Добавить Location/Poll/Checklist/Contact вместе с backend contracts.
7. Мигрировать navigation/search/banners/alerts/context menus.
8. Мигрировать profiles/settings/story/media controls.
9. Провести GPU/accessibility/performance audit на физических устройствах.

## 7. Energy и performance contract

### 7.1. Render budget

- Цель — 60 fps на поддерживаемом базовом устройстве; на ProMotion нельзя предполагать, что 60 fps автоматически достаточно для идеальной плавности, но acceptance baseline остаётся 60.
- На 60 Hz UI thread и raster thread должны укладываться примерно в 16,7 мс; p95 каждого — ниже budget.
- Не более трёх flying snapshots, рекомендуемый максимум два на старых устройствах/Low Power Mode.
- Stagger быстрых отправок 45–90 мс, default 65 мс.
- Geometry preparation 100–180 мс; после timeout fallback предпочтительнее зависшего UI.
- Snapshot longest side ≤ 2048 px; long text visual height ≤ 240 pt.
- Все `ui.Image`, controllers, timers, listeners и overlay entries освобождаются после terminal state.

### 7.2. Запрещённые паттерны

- `BackdropFilter` внутри каждой list/message row.
- Один fullscreen glass container поверх всего приложения.
- Blur/shader, зависящий от каждого scroll pixel.
- `GlobalKey`/geometry reader на каждой row без активной transition.
- `setState` всего ChatScreen на каждый animation/upload frame.
- Full-resolution image decode для gallery grid.
- Одновременные camera session и heavy map вне active module.
- Две интерактивные map view для source и destination.
- Много `UiKitView` в scrolling content.
- Параллельная отправка десятка full-screen snapshots для album.

### 7.3. Low Power Mode

- выключить moving specular highlight и decorative refraction;
- уменьшить blur либо заменить полупрозрачным solid surface;
- максимум один-два active snapshots;
- анимировать только transform/opacity/clip;
- camera/map/module observers останавливать немедленно при suspend;
- animated sticker continuity может перейти на single-frame + short crossfade.

### 7.4. Метрики

Собирать без содержимого:

- `preparation_latency_ms`;
- `animation_duration_ms`;
- UI/raster dropped frames;
- fallback rate и reason;
- geometry timeout rate;
- active snapshot high-water mark;
- send failure code/retry count;
- upload duration/bytes bucket;
- attachment module load latency;
- permission outcome category, без contact/media данных.

## 8. Accessibility

### 8.1. Reduce Motion

- Убрать arc, stretch и сильный morph.
- Source быстро исчезает после capture.
- Destination делает fade + scale 0,97 → 1 за 160–220 мс.
- Attachment sheet использует короткий slide, selected blob — обычный crossfade.
- Haptic остаётся, если системные настройки его допускают.

### 8.2. Reduce Transparency и Increase Contrast

- Glass заменяется solid `#1C1C1E` в dark mode.
- Border усиливается; размеры и layout не меняются.
- Selected/destructive/success остаются различимыми без одной только прозрачности.
- Text contrast проверяется на реальном wallpaper/media под control.

### 8.3. VoiceOver/Semantics

- Send: «Сообщение отправляется»; ACK announcement только когда полезен, без спама.
- Snapshot/overlay всегда исключены из accessibility tree.
- Destination исключён, пока скрыт, и не забирает focus автоматически после landing.
- Paperclip: «Открыть вложения».
- Category: «Галерея, выбрано», «Файлы», «Геопозиция», «Опрос», «Чек-лист», «Контакт».
- Selected blob не является отдельным semantic element.
- Category switch объявляет новый title.
- Send button объявляет count: «Отправить 3 вложения».
- Dialog/context rows имеют role, enabled/destructive state и корректный traversal order.
- Dynamic Type не должен обрезать critical action; dock при необходимости scrollable.
- Minimum touch target — 44 × 44 pt, предпочтительно 48 × 48 pt.

## 9. Test strategy

### 9.1. Unit tests

Send:

- все разрешённые/запрещённые state transitions;
- network и visual states могут меняться независимо;
- queue соблюдает FIFO, 45–90 мс stagger и максимум 3 active;
- duplicate client id rejected;
- cancel pending/active всегда освобождает snapshot;
- duration/spring mapping каждого content type;
- ACK сохраняет client identity и повышает status монотонно;
- retry не создаёт новый client id и не вызывает animation;
- privacy-safe analytics не содержит text/URL.

Geometry/snapshot:

- перевод local → overlay coordinates;
- hidden destination сохраняет size;
- lease-based source hiding при overlap;
- timeout возвращает fallback;
- one capture per id;
- 2048 px cap и long-text cap;
- release/dispose идемпотентны.

Attachment:

- полная state machine, interactive cancel/commit;
- rapid category switching отменяет stale load;
- только active heavy module загружен;
- draft version/account/chat isolation;
- poll/checklist validation;
- file size/resource validation;
- PreparedAttachment serialization без запрещённых private fields;
- send bridge возвращает accepted до upload completion.

### 9.2. Widget tests

- destination hidden, но занимает ту же geometry;
- source исчезает только после snapshot callback;
- composer не очищается до capture;
- keyboard inset не меняет source frame скачком;
- destination reveal начинается около 72%;
- overlay не принимает hit testing и не имеет semantics;
- Reduce Motion/Transparency/High Contrast branches;
- category dock не обрезает крайние items;
- sheet + inner scroll gesture handoff;
- map neutral zone не закрывает sheet;
- context menu меняет направление у краёв;
- alerts не создают nested glass rows.

### 9.3. Golden/snapshot tests

Goldens запускаются на детерминированном Flutter fallback, а native `UiKitView` заменяется fake surface. Матрица:

- dark/light;
- normal/high contrast;
- transparency on/off;
- Dynamic Type default/XL/AX size;
- selected/pressed/disabled/loading/destructive;
- compact/medium/large sheet;
- composer idle/text/reply/voice/attachment;
- alert/banner/context/search/segmented.

Native iOS glass проверяется отдельными XCTest screenshot tests на поддерживаемом simulator/device SDK, без pixel-identical сравнения между версиями iOS.

### 9.4. Integration/UI tests

Обязательные сценарии:

1. short/long/emoji send при открытой keyboard;
2. быстрые три send с одинаковым текстом;
3. offline send → restart → outbox restore → ACK;
4. permanent failure → retry без повторной animation;
5. sticker picker остаётся непрерывным;
6. voice waveform/duration не меняются;
7. video note без black frame;
8. Gallery multi-select → album transition → upload progress;
9. Files provider URL скопирован и переживает закрытие picker;
10. Location search → keyboard → place → map bubble;
11. Poll/checklist draft переживает category switch/close/reopen;
12. permission denied/limited/Settings return;
13. interactive sheet dismissal cancel/commit;
14. route pop/app background посреди transition не оставляет overlay;
15. VoiceOver focus и announcements;
16. Reduce Motion/Transparency на runtime change.

### 9.5. Performance tests

- Flutter `integration_test`/profile trace с frame timings для 30 последовательных text sends.
- Long text 10k characters, flying cap подтверждён.
- Album из 20 выбранных media, только один leading snapshot.
- Gallery 1k assets: thumbnail memory и scroll jank.
- Map/category switching 50 раз: observers/session count возвращается к baseline.
- Camera open/close 20 раз: session освобождается.
- Xcode Instruments: Core Animation, Time Profiler, Allocations, Energy Log, GPU overdraw.
- Проверить physical iPhone на старшей поддерживаемой iOS, iOS 26 и минимальной поддерживаемой iOS.
- Acceptance: p95 frame build/raster в budget, zero leaked overlay images, fallback rate объясним и измерим.

Текущий проект имеет много unit/widget tests, но не содержит оформленного golden, `integration_test` и performance harness. Их создание — часть задачи, а не уже выполненный acceptance.

## 10. Честные ограничения текущего проекта

### 10.1. Flutter, а не SwiftUI-приложение

Исходный продукт — Flutter/Dart. Требование «compile-ready Swift/SwiftUI/UIKit implementation» нельзя буквально выполнить без отдельного native chat UI или переписывания экрана. Практичный путь:

- lifecycle, store, geometry, overlay и modules — Flutter/Dart;
- нативный UIKit bridge — только glass controls, platform-specific permissions/snapshots и системные pickers при необходимости;
- shared transition между Flutter и `UiKitView` выполняется через frozen snapshot, а не прямой CALayer morph.

### 10.2. Версии iOS

Текущий deployment target — iOS 13, хотя продуктовый промт говорит iOS 17+. Нельзя молча поднять minimum version. Нужно отдельное решение владельца продукта:

- сохранить iOS 13: fallback поддерживает 13–25, native glass — только 26;
- поднять до iOS 17: удалить старые ветки после анализа аудитории и dependencies.

Native iOS 26 API также требует сборки подходящим Xcode/SDK/compiler. Runtime `#available` недостаточно, если SDK не содержит symbols; текущий Swift bridge правильно нуждается и в compile-time guards.

### 10.3. Current chat architecture

- Сообщения хранятся в локальном `_messages` большого stateful `ChatScreen`, а не в отдельном `ChatMessageStore`.
- Text optimistic update существует, но `_isSending` блокирует следующий send до HTTP completion.
- Temp id основан на timestamp, а ACK при отсутствии `temp_id` может сопоставляться по text/sender; это небезопасно для быстрых одинаковых сообщений.
- Geometry keys уже частично присутствуют для message UI, но нет завершённого единого send overlay lifecycle.
- Composer очищается сразу после optimistic insertion; для shared transition очистку нужно сдвинуть после capture.
- Secret chat sending намеренно заблокирован до настоящего E2EE; новая анимация не должна обходить эту проверку.

### 10.4. Current backend и outbox

- Durable `PendingMessagesQueue` хранит text/reply, но не полноценные attachments, local resources, upload session и progress resume.
- Media upload создаёт optimistic bubble и умеет progress/cancel, но его retry/outbox живёт отдельно и не гарантирует восстановление после process death.
- Generic `MessageAttachment` поддерживает media/file/voice/video circle, но нет типизированных schemas/endpoints для location, live location, poll, checklist и system contact.
- Link metadata lifecycle не оформлен отдельным payload/state.
- Sticker model/player continuity не определены в message schema.
- Для live location нужны session id, duration, updates, authorization и stop API.
- Для idempotency backend должен гарантированно эхоить `client_message_id` во всех HTTP/WS путях.
- Backend malware validation для файлов является отдельной серверной задачей.

Без этих backend изменений можно сделать красивый локальный prototype, но нельзя честно считать все attachment types production-ready.

### 10.5. Current Attachment UI

Существующий mobile menu — обычный Material bottom sheet с четырьмя gradient tiles: Gallery, Camera, Video, File. Custom dock, detents, Location, Poll, Checklist, Contact и shared send bridge отсутствуют в текущем product flow. Новые contracts в `lib/attachments` — scaffold, а не завершённые modules.

В dependencies нет готового custom Photos grid, Map/location search и system Contacts integration. Нужно выбрать поддерживаемые plugins либо написать узкие method-channel adapters.

### 10.6. Native glass composition

Существующий native bridge использует `UiKitView`. Это хорошо для небольшого числа стабильных controls, но:

- плохо масштабируется на scrolling rows;
- complicates clipping, transforms, screenshots и overlay ordering;
- transient PopupRoute уже вынужден переходить на Flutter fallback;
- true shared morph между несколькими независимыми platform views невозможен без отдельного native container.

Поэтому «native везде» не является целью. Цель — одинаковая geometry и UX при минимальном количестве native views.

## 11. Definition of Done

Функция считается готовой только одновременно при выполнении всех условий:

- Пользователь видит однозначную связь source → конкретный outgoing message.
- Destination всегда связан с правильным `clientMessageId`, включая три быстрых одинаковых send.
- Keyboard и composer не прыгают.
- Text не дублируется; timestamp/tail/status не летят раньше времени.
- Sticker не исчезает и не сбрасывает playback без необходимости.
- Voice waveform и duration стабильны.
- Video note не показывает black frame.
- Attachment sheet закрывается позади source snapshot.
- Upload/send начинается независимо от animation и переживает визуальное завершение.
- Retry не повторяет animation.
- Reduce Motion, Reduce Transparency, Increase Contrast и VoiceOver проверены.
- Закрытие route/background/cancel не оставляет snapshot, timer, listener, camera или map observer.
- Нижняя навигация не изменилась.
- Flat content остаётся читаемым, glass ограничен control layer.
- Performance tests подтверждают 60 fps baseline и отсутствие утечек.
- Backend contracts для заявленного типа реально существуют; неподдержанные типы не маскируются mock payload.

Этот документ является источником архитектурных решений. Конкретные implementation PR должны ссылаться на соответствующий раздел и явно отмечать, какой текущий limitation они закрывают.
