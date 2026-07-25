# Nexus Stories, Replies 2.0 и Media Caption Placement

## Production-архитектура Flutter/Dart-реализации

Документ фиксирует фактическую архитектуру репозитория `nexus-chat-flutter` на уровне домена, UI-компонентов, координации, транспорта, кэшей и тестов. Референсные iOS-видео определяют ожидаемое поведение, но приложение реализовано на Flutter. Поэтому ниже используются Flutter-эквиваленты `SwiftUI`, `TextKit` и `AVFoundation`, а нативное управление аудиосессией остаётся за iOS bridge.

### Статусы в документе

- **Канонический модуль** — типизированная реализация в `lib/features/...` или `lib/nexus_system/...`, пригодная для прямого подключения.
- **Подключено** — код уже участвует в основном пользовательском потоке приложения.
- **Compatibility boundary** — временная прослойка между канонической моделью и старым экраном/API.
- **Точка интеграции** — публичный callback/interface существует, но конкретный продуктовый экран или backend-адаптер должен быть передан приложением.

Важно не смешивать наличие канонического компонента с его полной маршрутизацией в legacy-экранах. Актуальные границы миграции перечислены в конце документа.

---

## 1. Общая схема

```text
MaterialApp.builder
  └─ AppLockGate
      └─ NexusSystemHost                         lib/nexus_system/system_host.dart
          ├─ NexusGlassEnvironment
          ├─ NexusSystemScope
          └─ NexusOverlayHost
              └─ _GlobalVoicePlayerHost
                  └─ Navigator / screens

lib/nexus_system/
  tokens.dart                  единые визуальные, motion и z-index токены
  overlay_host.dart            детерминированный общий overlay stack
  interaction_coordinator.dart арбитраж конфликтующих пользовательских действий
  geometry_registry.dart       геометрия только видимых shared elements
  chat_scroll_coordinator.dart компенсация inset и последовательный reply jump
  glass_rendering_budget.dart  лимит blur/glass и деградация качества
  performance_instrumentation.dart frame/media/overlay метрики
  system_host.dart             lifecycle, memory pressure, scope и leases

lib/features/stories/          Stories 2.0: domain/application/data/presentation
lib/features/replies/          Replies 2.0: domain/application/data/presentation/integration
lib/features/media_editor/     media draft, caption placement, layout и send facade
lib/services/media_session_coordinator.dart
                               единый владелец app-level media/audio activity
```

`NexusSystemHost` уже подключён в `lib/main.dart` для авторизованного native-клиента. Он оборачивает `_GlobalVoicePlayerHost`, но не перестраивает существующий bottom tab bar и не меняет его размеры. Web и состояние до авторизации пока проходят без этого host.

---

## 2. Единые токены и Liquid Glass

### 2.1 Токены

Основной системный набор находится в `lib/nexus_system/tokens.dart`:

- `NexusColorTokens` — canvas/surface/elevated surface, text, blue/cyan, close friends, destructive, warning, separator и seen ring;
- `NexusTypographyTokens` — title, headline, body, caption, metadata;
- `NexusSpacingTokens` — шкала от `xxs` до `xxl` и minimum touch target 44 pt;
- `NexusCornerTokens` — compact/control/panel/sheet/media/capsule;
- `NexusMotionTokens` — feedback, control, reflow, rail, hero, Reduce Motion, стандартные curves, spring response 0.42 и damping 0.88;
- `NexusHapticTokens` — единая маршрутизация selection/light/medium/success/warning/error;
- `NexusZIndexTokens` — стабильный порядок глобальных слоёв.

Низкоуровневый glass primitive и его собственные surface-токены находятся в `lib/design_system/nexus_glass.dart`:

- `NexusGlassTokens` и `NexusGlassConfiguration`;
- `NexusGlassEnvironment`, объединяющий Reduce Motion, Reduce Transparency, Low Power и high contrast;
- `NexusGlassSurface`, `NexusGlassButton`, `NexusGlassIconButton`, `NexusGlassCapsule`, `NexusGlassToast`, `NexusGlassBottomSheet`, `NexusGlassContextMenu` и другие общие controls.

Новая функциональность должна получать цвет, motion, corner radius и haptic из этих двух канонических файлов. Локальные hardcoded-стили в legacy-экранах считаются миграционным долгом, а не новым источником токенов.

### 2.2 Z-order

`NexusOverlayLayer` из `lib/nexus_system/overlay_host.dart` сортируется по `NexusZIndexTokens`, а не по времени вставки `OverlayEntry`.

| Порядок | Слой | Назначение |
|---:|---|---|
| 0 | `background` | фон приложения |
| 100 | `screenContent` | содержимое текущего route |
| 200 | `messageList` | список сообщений |
| 300 | `storyRail` | story rail |
| 400 | `contentLocal` | локальные overlay конкретного контента |
| 500 | `composer` | chat/reply composer |
| 600 | `bottomTabBar` | существующий tab bar без изменения geometry |
| 700 | `replyTransition` | flying snapshot ответа/цитаты |
| 800 | `storyHeroTransition` | story avatar/profile cell hero |
| 900 | `attachmentSheet` | Attachment Hub и media sheet |
| 1000 | `reactionPicker` | story/message reaction picker |
| 1100 | `contextMenu` | контекстное меню сообщения |
| 1200 | `alert` | продуктовые alerts |
| 1300 | `systemCritical` | критический системный overlay/debug overlay |

`NexusOverlayController` владеет `NexusOverlaySpec`, сортирует entries и вызывает `onDismiss`. `NexusOverlayHost` исключает нижележащую семантику, если верхний слой имеет `opaqueForAccessibility`. `NexusSystemController.showOverlay()` атомарно получает interaction permit и создаёт `NexusOverlayLease`; отзыв permit автоматически удаляет overlay.

Текущий root host уже готов для feature overlays, но часть legacy `showModalBottomSheet`, `Navigator.push` и локальных `OverlayEntry` ещё не переведена на него.

### 2.3 Interaction coordinator

`NexusInteractionCoordinator` из `lib/nexus_system/interaction_coordinator.dart` — сериализованный Dart-эквивалент actor. Он выдаёт `InteractionPermit`, публикует `NexusInteractionSnapshot` и поддерживает отзыв уже выданного permit.

Поддерживаемые activities:

```text
idle, navigationTransition, storyRailInteraction, storyViewer,
storyReactionPicker, storyReply, messageTextSelection, messageContextMenu,
replyNavigation, crossChatPicker, attachmentSheet, keyboardTransition,
recordingVoice, recordingVideo, alert, criticalModal
```

Ключевые правила, уже выраженные в coordinator:

- `criticalModal` отзывает все остальные permits;
- активный `alert` блокирует новые действия; alert может накрыть уже открытый story viewer;
- `replyNavigation` отзывает message context menu;
- reaction picker разрешён только при активном story viewer;
- story viewer совместим только с собственными reaction/reply/keyboard подактивностями;
- text selection совместим с keyboard transition, но конфликтует со story rail и прочими жестами;
- context menu, attachment sheet, cross-chat picker, navigation transition, reply navigation и запись являются эксклюзивными;
- `InteractionPermit.release()` идемпотентен, а `revoked` позволяет UI немедленно очистить временное состояние.

Открывать новый полноэкранный или глобальный overlay следует только через `NexusSystemController.showOverlay()` либо вручную связывать `InteractionPermit` и `NexusOverlaySpec` в одном lifecycle.

### 2.4 Media coordination

`MediaSessionCoordinator` в `lib/services/media_session_coordinator.dart` сериализует владение app-level audio/camera/microphone. Сам coordinator не хранит player/recorder — feature передаёт `MediaSessionClientHooks` (`onPause`, `onStop`, `onMute`, `onReleaseResources`). Нативный bridge управляет `AVAudioSession` через method channel и `ios/Runner/AppDelegate.swift`.

Приоритеты:

| Activity | Приоритет | Поведение |
|---|---:|---|
| voice/video recording, media capture | 500 | вытесняет playback/preview |
| voice draft/video note preview | 400 | выше обычного playback |
| audible story video / media editor preview | 350 | ставит voice playback на паузу |
| voice playback | 300 | может владеть аудиосессией при muted visual |
| audible profile video | 200 | ниже voice playback |
| muted profile/story/editor visual | 100 | может остаться визуально активным без владения аудио |

`MediaSessionActivity.storyVideo`, `mediaEditorPreview` и `mediaCapture` уже включены. `NexusStoryViewer` запрашивает story activity и освобождает только собственную активность, поэтому запоздалый release не сбивает нового владельца. Background и system interruption не вызывают автоматического самовольного resume capture/playback.

### 2.5 Geometry registry

`NexusGeometryRegistry` хранит только видимые `Rect` по паре `NexusGeometryKind + id`:

```text
toolbarItem, storyAvatar, profileStoryCell, messageBubble,
replyPanel, composer, attachmentCell
```

`NexusGeometryReporter` измеряет child после frame, обновляет record и удаляет его при `dispose`/смене id. Владение record защищает от удаления новой geometry старым widget. Registry используется как единый источник destination geometry для hero, send/reply transitions и fallback-решений. На memory pressure он очищается `NexusSystemController`.

### 2.6 Chat scroll coordination

`ChatScrollCoordinator` работает поверх `NexusScrollViewport`; production adapter — `FlutterScrollViewport(ScrollController)`.

- `updateInset(id, extent, compensate: true)` смещает физический scroll offset на точную дельту, сохраняя логическое сообщение под viewport;
- holds `storyRail`, `replyJump`, `keyboard`, `navigation` временно запрещают конфликтующие изменения;
- `runReplyJump()` последовательно выполняет context load → scroll → `endOfFrame` → highlight;
- пока активен reply jump, collapse story rail запрещён;
- операции reply jump сериализуются через внутренний tail.

`ChatsScreen` уже использует coordinator для story rail: compact/expanded extent компенсируется, а ListView не прыгает.

### 2.7 Glass budget

`GlassRenderingBudget` ограничивает один large sheet и восемь независимых controls. Controls с одинаковым `containerId` считаются одним compositor-контейнером. Качество:

- `dynamic` — nominal thermal, обычное питание и прозрачность;
- `simplified` — Low Power либо thermal fair/serious;
- `solid` — Reduce Transparency либо thermal critical.

`NexusSystemHost` отображает эту политику в `NexusGlassEnvironment`: simplified отключает дорогую динамику, solid заменяет прозрачность сплошной surface. Каждый feature должен удерживать `GlassRenderingLease` ровно на время жизни видимого glass-слоя.

### 2.8 Performance instrumentation

`NexusPerformanceMonitor` собирает только timings и identifiers, не содержимое сообщений/историй. Он измеряет:

- average frame time и frames выше 16.667 ms;
- `story_first_frame`;
- `reply_context_load`;
- `scroll_to_message`;
- число glass layers, overlays, visible geometries, active players;
- cache/memory bytes;
- current activity, top overlay, visible story id и reply source id.

`NexusSystemController` синхронизирует runtime snapshots с monitor. `NexusPerformanceDebugOverlay` показывает FPS, dropped frames, activity, overlay, player/glass count и geometry; он выключен по умолчанию и может быть включён через `NexusSystemHost.showPerformanceOverlay`.

---

## 3. Nexus Stories

### 3.1 Domain model

Канонические модели — `lib/features/stories/domain/nexus_story_models.dart`:

- `NexusStoryItem`: stable `id`, `ownerId`, media, UTC timestamps, optional expiry/caption, privacy, lifetime, pin/archive/upload/view/reaction state и optimistic concurrency `version`;
- sealed `NexusStoryMedia`: `NexusStoryPhoto` и `NexusStoryVideo` с remote/preview/thumbnail URI, dimensions; video дополнительно хранит duration, muted default и cover time;
- `NexusAttributedTextSnapshot` и `NexusStoryTextEntity` — caption + UTF-16 entities;
- `NexusStoryPrivacyRule`: audience, immutable include/exclude sets, replies/sharing flags; пересечение include/exclude запрещено конструктором;
- `NexusStoryAudience`: everyone, contacts, closeFriends, selectedContacts;
- sealed `NexusStoryLifetime`: `NexusStoryHoursLifetime(6...48)` и `NexusStoryProfilePermanentLifetime`;
- `NexusStoryUploadState` и `NexusStoryItemViewerState`;
- `NexusStoryOwnerSummary`, `NexusStoryOwnerGroup`, `NexusStoryGroupSorter`.

Сортировка групп детерминирована: собственная → unseen → close friends → recent seen → muted; внутри категории — newest first, затем owner id. У story с permanent lifetime `expiresAt` обязан быть `null`.

### 3.2 Rail и ring

`NexusStoryRail` и `NexusStoryRailController` находятся в `lib/features/stories/presentation/nexus_story_rail.dart`.

- compact extent по умолчанию 52, expanded — 108;
- compact avatars морфят из перекрывающейся группы в horizontal `ListView`;
- label появляется после 55% transition;
- длительность берётся из `NexusMotionTokens.rail`, Reduce Motion — из общего environment;
- `handleChatScroll` сворачивает rail при движении вниз и раскрывает при pull-down у top edge;
- `centerOwner()` центрирует активного владельца;
- увеличение количества own stories автоматически раскрывает rail;
- `onExtentChanged` подключён к `ChatScrollCoordinator`.

`NexusStoryRing` (`nexus_story_ring.dart`) рисуется одним `CustomPainter`, поддерживает 1–50 сегментов, gaps, seen/unseen, close friends, upload progress, failure/retry и own plus. Это не набор тяжёлых widgets и не emitter.

**Текущее подключение.** `ChatsScreen` использует новый rail. Данные пока поступают из старого `StoryService` и преобразуются через `NexusLegacyStoryAdapter` (`lib/features/stories/legacy/legacy_story_adapter.dart`). Для групп, состоящих только из photo/video stories, rail уже открывает канонический `NexusStoryViewer`. Adapter остаётся переходной границей формата данных; placeholder URI используется только при legacy-преобразовании записи без пригодного media URL, которая не отправляется в новый media viewer.

### 3.3 Viewer

Канонический `NexusStoryViewer` — `lib/features/stories/presentation/nexus_story_viewer.dart`.

Он принимает полный список owner groups, initial owner/story id, `NexusStoryPlaybackCoordinator`, `NexusVideoPlayerFactory`, interaction/geometry/media coordinators и callback-порты `onReact`, `onReply`, `onShare`, `onViewers`, `onMore`.

Реализованное поведение:

- black media canvas, cover-first image/video rendering без создания второго player;
- `NexusStoryHeroTag.forStory(storyId)` для stable Hero tag;
- segmented progress по stories текущего owner;
- фото использует configurable duration, видео — duration модели;
- tap по левой/правой зоне переключает segment, затем owner;
- horizontal drag показывает соседнего owner, меняет translate/scale и подтверждает выбор haptic;
- vertical drag интерактивно уменьшает canvas, увеличивает corner radius, ослабляет backdrop и закрывает по threshold/velocity;
- long press удерживает progress/playback и скрывает controls;
- buffering, reaction tray, reply, share, background и system interruption используют reference-counted pause reasons;
- sound preference живёт в viewer session;
- owner controls включают viewers; privacy flags скрывают запрещённые reply/share actions;
- lifecycle observer освобождает playback и media session.

`NexusStoryVideoSurface` (`nexus_story_video_player.dart`) отображает тот же `VideoPlayerController`, которым владеет playback coordinator. Preview остаётся до фактического первого кадра; отдельный controller на rebuild не создаётся.

**Текущая маршрутизация.** `_openNexusStoryGroup()` в `ChatsScreen` разделяет поток по фактическому содержимому:

- выбранная группа, где каждая story имеет media, открывается через `PageRouteBuilder` и `NexusStoryViewer`;
- соседняя навигация нового viewer получает только media-only groups, поэтому не попадает в неподдерживаемую text story;
- initial segment — первая unseen story, либо первая story группы;
- route создаёт один `NexusVideoPlayerFactory` и один `NexusStoryPlaybackCoordinator`, передаёт из `NexusSystemScope` interaction, geometry и media-session coordinators, а после закрытия гарантированно освобождает playback/factory;
- callbacks reaction/reply/share/viewers/more подключены к реальным методам `ChatsScreen`, `onStoryChanged` регистрирует просмотр;
- rail avatar и media canvas используют согласованный `NexusStoryHeroTag`, а Reduce Motion route заменяет переход на fade.

Legacy `StoryViewerPage` остаётся fallback только для text-only и mixed групп, то есть когда хотя бы одна story не имеет media. Это осознанная compatibility boundary до появления typed text-story media/presentation, а не основной viewer для фото и видео.

### 3.4 Playback policy

`NexusStoryPlaybackCoordinator` (`application/nexus_story_playback_coordinator.dart`):

- владеет максимум одним active player;
- держит максимум один prepared next player;
- при activate использует preloaded player, если URI совпадает;
- гарантирует, что preloaded player никогда не играет;
- освобождает previous/unused controller;
- сериализует все media mutations;
- reference-counts `NexusStoryPauseReason`: hold, buffering, reactionPicker, keyboard, sharing, manual, app background, system interruption;
- сохраняет mute preference на viewer session;
- публикует `NexusStoryPlaybackSnapshot`.

`NexusVideoPlayerFactory` — production adapter к `video_player`; `MediaSessionCoordinator` решает конфликт с global voice player.

### 3.5 Reactions

`NexusStoryQuickReaction` (`presentation/nexus_story_reactions.dart`) поддерживает:

- tap quick like с optimistic selected state через callback;
- повторный tap удаляет reaction, если `allowRemove`;
- pulse 1 → 0.82 → 1.08 → 1;
- 10 лёгких particles, Reduce Motion — одна частица;
- long-press tray, drag-to-select, scale 1.45 и haptic при смене emoji;
- отправка только один раз при release;
- interaction permit `storyReactionPicker` и callback pause/resume viewer.

Текущий tray принимает переданный короткий список reactions. Полноэкранный searchable secondary emoji picker, recent/favorites/skin tone/custom emoji являются отдельной продуктовой точкой интеграции и в этом компоненте не реализованы.

### 3.6 Reply и Share из Stories

Viewer не знает о конкретной реализации чатов и не должен её импортировать. Он сообщает активный `NexusStoryItem` через `onReply`/`onShare`:

- adapter приложения открывает composer или chat picker в соответствующем overlay layer;
- на время async callback viewer удерживает pause reason;
- backend-операции выполняются через `NexusStoryRepository.reply()` и `.share()`;
- `StoryPrivacyRule.allowReplies/allowSharing` определяет доступность controls;
- repository возвращает `NexusStoryReplyReceipt` или `NexusStoryShareReceipt`.

Полный reply composer, success banner «Открыть в чате» и chat picker должны быть подключены на уровне route/application adapter; внутри `NexusStoryViewer` они намеренно не зашиты.

### 3.7 Creator и editor

`NexusStoryCreator` (`presentation/nexus_story_creator.dart`) — orchestration UI со стадиями source → editor → privacy → lifetime. Camera/Gallery передаются через `NexusStorySourceHook`, а platform capture остаётся за app adapter.

**Текущее подключение.** Media-action из own story в `ChatsScreen` реально открывает `_openNexusStoryCreator()`. App adapter:

- вызывает `ImagePicker` для camera photo/video и gallery `pickMedia()`;
- проверяет файл и извлекает dimensions/duration для typed photo/video draft;
- передаёт локальный photo/video preview в creator без второго player на rebuild;
- открывает реальный exception editor для четырёх audience rules;
- загружает media через `FileService`, затем публикует через `StoryService` с caption, dimensions/duration, mute/cover, overlay JSON, include/exclude, replies/sharing и lifetime 6–48/permanent;
- после success раскрывает rail, перезагружает stories и показывает success haptic/toast.

`NexusStoryEditorController` и `NexusStoryEditorCanvas` (`nexus_story_editor.dart`) хранят overlays как редактируемые `NexusStoryOverlayEntity`, а не запекают их в bitmap. Поддержаны kinds text/emoji/sticker/drawing/mention/hashtag/link/location, normalized frame, rotation, scale, z-index, animation, payload, undo/redo, selection, scale gesture, snap guides, trash zone и haptic alignment. Canvas резервирует top/bottom safe fractions.

Crop/rotate исходного media, video trim/volume, drawing engine и media export должны предоставляться media-processing adapter. Текущий Story Editor реализует entity canvas и сериализует overlays в publication payload, но не заменяет полный raster/video processor.

### 3.8 Privacy и lifetime

`NexusStoryPrivacyPicker` показывает четыре audience и summary; `onEditRule` позволяет приложению подключить include/exclude contact editor. Domain rule уже поддерживает исключения и replies/sharing.

`NexusStoryLifetimePicker` предлагает 6/12/24/48 часов и permanent profile. `NexusStoryHoursLifetime` также допускает пользовательское целое значение 6...48. Expiry authoritative time приходит как `NexusStoryRailPage.serverTime`; UI и cache cleanup не должны полагаться только на часы устройства.

После publication privacy обновляется `updatePrivacy(storyId, privacy, expectedVersion)`. На successful update приложение обязано заменить story, инвалидировать private cache и закрыть active viewer при revoked access.

### 3.9 Profile grid и archive

`NexusStoryProfileGrid` (`presentation/nexus_story_library.dart`):

- три колонки;
- thumbnail/video duration;
- owner-only view count, privacy/pinned badges и actions;
- geometry reporter `profileStoryCell` для hero destination;
- callbacks open, pin, edit privacy, delete, reorder;
- load-more near list end.

`NexusStoryArchive` имеет секции current, expired, pinned, drafts и failed uploads, grid/list presentation и callbacks open/repost/add-to-profile/delete/resume draft.

`UserProfileScreen` уже загружает canonical owner stories (с fallback через `NexusLegacyStoryAdapter`), показывает трёхколоночную сетку, открывает выбранный элемент в typed viewer через profile-cell hero geometry и подключает owner actions pin/privacy/delete. Перестановка отправляется отдельным profile reorder contract; archive route показывает current/expired/pinned и предусмотренные секции drafts/failed.

Календарь, archive search и отдельный realtime statistics screen не входят в эти widgets; их следует реализовать поверх существующих callbacks/repository, не расширяя presentation сетевыми зависимостями.

### 3.10 Backend contracts

Интерфейс `NexusStoryRepository` находится в `lib/features/stories/data/nexus_story_repository.dart`, production HTTP adapter — `DioNexusStoryRepository`.

| Метод | HTTP contract |
|---|---|
| `fetchStoryRail` | `GET /stories/?limit=&cursor=` |
| `fetchStories` | `GET /stories/users/{ownerId}` |
| `fetchStory` | `GET /stories/{storyId}` |
| `publishStory` | `POST /stories/` |
| `updatePrivacy` | `PATCH /stories/{id}/privacy`, включая `expected_version` |
| `react` | `POST` или `DELETE /stories/{id}/reaction` |
| `reply` | `POST /stories/{id}/reply` |
| `registerView` | `POST /stories/{id}/view`, `watch_time_seconds` |
| `pinToProfile` | `POST /stories/{id}/pin` |
| `deleteStory` | `DELETE /stories/{id}` |
| `share` | `POST /stories/{id}/share` |

Adapter нормализует legacy wrappers и типизирует network/cancel/auth/forbidden/notFound/conflict/expired/rateLimit/server/privacyRevoked/protectedContent/invalidResponse ошибки через `NexusStoryRepositoryException`.

До замены legacy rail adapter фактический creator route публикует через расширенный `StoryService.createStory()`. Compatibility payload уже несёт `expires_in_hours` 6–48 либо `profile_permanent`, `pin_to_profile`, `allow_replies`, `allow_sharing`, mute/cover, include/exclude и structured `overlays`; permanent story не получает client expiry.

### 3.11 Upload и cache

`NexusStoryUploadCoordinator` отделяет draft persistence, media upload и story publication:

```text
queued → preparing → uploading → publishing → published
                                   └──────────→ failed / cancelled
```

- один in-flight Future на draft id;
- progress монотонный;
- cancellation token;
- persisted `NexusStoryUploadDraft` до старта сети;
- `restorePending()` после перезапуска;
- retry только для retryable failure;
- draft удаляется после publication, сохраняется при recoverable failure.

`NexusStoryMediaCache<T>` — cost/count bounded LRU. Он различает thumbnail/resource keys, хранит expiry/restricted flags, не разрешает persistent storage private stories, отменяет зарегистрированные downloads при access revocation, удаляет expired protected data и очищает optional resources на memory pressure.

### 3.12 Accessibility

Rail/ring/viewer/reactions/profile/library используют `Semantics`, минимум 44 pt и общие Reduce Motion правила. Для полноэкранного viewer app adapter должен:

- сделать overlay `opaqueForAccessibility`;
- перевести focus на story title после presentation;
- вернуть focus на avatar/profile cell после dismiss;
- скрыть bottom menu от VoiceOver только на время fullscreen overlay;
- предоставить explicit previous/next/pause/reply/share/viewers semantic actions вместо зависимости от tap-zones.

---

## 4. Nexus Replies 2.0

### 4.1 Domain model

Канонический домен находится в `lib/features/replies/domain/`.

`MessageReference` содержит immutable snapshot источника: reference id, source chat/message/thread/author, revision, timestamp, chat/author names, optional quote/media preview и `MessageReferenceType` (`reply`, `quote`, `threadReply`, `crossChatReply`, `genericEphemeral`). `genericEphemeral` запрещает экспорт quote и thumbnail.

`QuoteFragment` содержит `startUTF16`, `lengthUTF16`, plain/attributed snapshot, SHA-256 content hash и leading/trailing context. `QuotedMediaPreview` хранит content type, optional thumbnail URI и caption quote.

`ComposerDocument` — структурированный список:

```dart
sealed ComposerBlock
  ├─ ComposerTextBlock(CodableAttributedText)
  └─ ComposerQuoteBlock(MessageReference)
```

Цитата никогда не кодируется в обычную строку. Порядок нескольких text/quote blocks сохраняется в payload и draft.

### 4.2 Unicode-safe quote pipeline

Flutter `String.length`, `TextSelection` и backend range здесь измеряются UTF-16 code units, то есть совпадают с `NSRange`. `QuoteFragmentBuilder` (`application/quote_fragment_builder.dart`) использует пакет `characters` для extended grapheme clusters.

Pipeline:

1. принимает `Utf16TextRange` от selection;
2. проверяет bounds и entity ranges;
3. расширяет начало/конец до границ grapheme cluster;
4. визуально trim-ит whitespace, сохраняя реальные normalized offsets;
5. применяет atomic entity policy для links, mentions, email, phone и custom emoji;
6. ограничивает фрагмент максимумом grapheme clusters и optional UTF-16 length;
7. clip/shift-ит attributed entities в snapshot;
8. вычисляет SHA-256 всего source text;
9. сохраняет leading/trailing context для последующего reconciliation.

Policy может расширить частично выбранную atomic entity или отклонить selection. Emoji ZWJ, skin tone, regional flags и combining marks не разрезаются.

`QuoteRangeReconciler` обрабатывает edited source:

- совпали revision/hash/offsets — `exact`;
- snapshot найден единожды с context — `relocated`;
- несколько кандидатов — `ambiguous`;
- фрагмент отсутствует — `missing`.

При ambiguous/missing navigation обязана подсветить bubble целиком.

### 4.3 TextKit-эквивалент во Flutter

На iOS внутри Flutter отдельный `TextKit 2` bridge не нужен для базовой функции: framework selection уже выдаёт UTF-16 offsets.

- `QuoteSelectionController` хранит selection вне transient widget и строит `QuoteFragment`;
- `MessageTextSelectionOverlay` создаётся только для активного сообщения и рендерит только body через `SelectableText` — timestamp, delivery state и reactions не попадают в quote;
- Flutter selection handles/magnifier/context menu предоставляются `SelectableText` и `TextSelectionControls`;
- `QuoteHighlightRectCalculator` строит `TextPainter` только для активного bubble и получает line rects через `getBoxesForSelection`;
- `MessageQuoteHighlighter` рисует rounded per-line sweep и restrained bubble pulse;
- при Reduce Motion остаётся статичный highlight на одну секунду.

Если продукту потребуется нативное поведение TextKit, bridge должен возвращать те же `Utf16TextRange` и entities; домен/transport менять не нужно.

### 4.4 Swipe, panel и previews

`MessageReplyGesture` наблюдает raw pointer через `Listener`, поэтому не захватывает вертикальный gesture arena у scroll view. Directional lock включается после slop, horizontal должен превосходить vertical по ratio. Defaults: reveal 20, threshold 52, max 60; haptic вызывается один раз на threshold, bubble возвращается animation.

`NexusReplyPanel`, `MessageReplyPreview` и `CrossChatReplyPreview` показывают accent line, author, exact fragment, optional thumbnail, origin chat и status. В основном chat также существует compatibility presentation в `lib/replies/`, используемая legacy `ChatScreen`; канонический домен при этом тот же.

`ReplySourceTransitionOverlay` и `ReplySourceTransitionController` в compatibility-модуле отвечают за flying snapshot source bubble → composer. Они должны быть размещены на `replyTransition` layer при полном переходе на `NexusOverlayHost`.

### 4.5 Rich composer

Канонический `RichReplyComposerController` (`presentation/rich_reply_composer.dart`) хранит стабильный `TextEditingController` и `FocusNode`, а blocks — отдельно:

- insert/remove quote;
- несколько text blocks до/между/после quotes;
- reorder blocks;
- remove quote by reference id;
- active text block и cursor не теряются при изменении quote blocks;
- `buildDocument()` удаляет только пустые text blocks, сохраняя quotes.

`ReplyDraft` дополнительно хранит reply/transferred reference, cursor и attachments. Это предотвращает потерю target draft при cross-chat transfer.

**Текущее подключение.** `ChatScreen` держит `ComposerDocument` отдельно от plain-text controller. Exact цитаты добавляются как независимые `ComposerQuoteBlock`, показываются над composer, удаляются и меняют порядок без потери cursor. После send документ проходит через optimistic `Message`, `PendingMessage`, `OutboxWorker` и `ChatService.text_blocks`; bubble рисует каждый reference и не дублирует legacy reply preview.

### 4.6 Context menu и exact selection

Feature предоставляет primitives, но доступность actions должна рассчитываться до построения меню:

- protected/ephemeral/system content не получает export quote/cross-chat action;
- caption выбирается только если оно существует;
- atomic entities обрабатываются builder policy;
- selection overlay создаётся для одного active message и уничтожается после finish/cancel.

Основной `ChatScreen` уже хранит canonical `_replyReference`, использует exact quote bottom sheet, reply panel/composer и `MessageReplyPreview` в bubble. Thread flow также передаёт structured `SendReplyRequest`.

### 4.7 Cross-chat picker и draft transfer

`NexusChatPicker<T>` — lazy searchable picker с debounce, cancellable generation и внешним filter. Он не знает о модели `Chat`; application adapter строит `NexusChatPickerEntry`, исключая read-only, blocked, protected и forbidden targets.

`NexusRepliesChatBridge` (`integration/nexus_replies_chat_bridge.dart`) связывает канонический домен с `Message`, `Chat`, legacy `DraftService` и `ReplyMetadata`:

- создаёт whole/exact `MessageReference` из текущей модели сообщения;
- выбирает message text или media caption как quote source;
- строит compatibility projection без потери canonical reference;
- сериализует `StructuredReplySendPayload` в `SendReplyRequest` или `CrossChatReplyRequest`;
- раздельно загружает/сохраняет draft по `accountId + chatId`;
- мигрирует legacy plain-text draft один раз;
- `mergeCrossChatDraft` поддерживает add/replace/cancel;
- `evaluateAccess` объединяет chat permissions с `ReplyPermissionValidator`;
- `navigateToReference` загружает context, jump-ит и выбирает exact/bubble highlight;
- serializes draft writes по account/chat key.

**Текущее подключение.** `_replyInAnotherChat()` в основном `ChatScreen` подключён end-to-end для текстового structured reply:

- запрашивает global `crossChatPicker` permit и открывает searchable `NexusChatPicker`;
- до показа фильтрует non-writable, locked и secret targets;
- после выбора вызывает `DioReplyService.validateReference()` и прерывает transfer при access/protection failure или недоступной сети; validation намеренно fail-closed;
- сохраняет source draft, загружает target draft и требует явный add/replace/cancel; add сохраняет text, quote blocks и cursor;
- если target draft содержит attachments, скрывает add и разрешает только replace/cancel, чтобы не сделать вложения скрытыми;
- переносит canonical cross-chat reference в target `ComposerDocument`, открывает target chat и оставляет source route в back stack.

Cross-chat media/attachment, voice и video-note sends намеренно запрещены fail-closed в Attachment Hub, unified recorder и media send path. Их можно включать только после backend-контракта, который валидирует protected media и формирует safe target snapshot.

### 4.8 Deep-link navigation и highlight

`MessageNavigationCoordinator` принимает два порта:

- `MessageNavigationContextLoader` — проверка доступа/загрузка context around message id;
- `MessageNavigationViewport` — open source chat, scroll, bubble/exact highlight.

Он отменяет предыдущую navigation, сначала получает context, затем только при allowed status открывает cross-chat source, scroll-ит и reconciles quote. Результаты различают completed/deleted/inaccessible/notFound/cancelled/failed.

`NexusRepliesChatBridge.navigateToReference` предоставляет аналогичный adapter для текущих `Message`/`Chat`. Back-stack/scroll restoration остаются ответственностью route adapter и должны сохраняться до открытия source chat.

### 4.9 Backend и validation

`ReplyService` и `DioReplyService` находятся в `lib/features/replies/data/`.

| Метод | HTTP contract |
|---|---|
| `sendReply` | `POST /chats/{chatId}/replies` |
| `sendCrossChatReply` | `POST /chats/{targetChatId}/cross-chat-replies` |
| `validateReference` | `POST /message-references/validate` |
| `fetchMessageContext` | `GET /chats/{chatId}/messages/context` |

Send endpoints получают `Idempotency-Key = clientMessageId`. Payload передаёт `text_blocks`, source revision/range/hash/context и canonical reference. Server обязан повторно проверить source existence/access/revision/range, quoting policy, target access/write permission, protected content и encryption boundary.

Основной `ChatService.sendMessageHttp()` также определяет foreign/cross-chat reference и отправляет его только в `/chats/{targetChatId}/cross-chat-replies`, без foreign `reply_to`. Transport принимает любой 2xx, нормализует direct/message/receipt/result envelopes, отклоняет malformed success и не ретраит conflict 409. Receipt reconciliation сохраняет `ComposerDocument` и canonical metadata optimistic message.

`DioReplyService` типизирует deleted/inaccessible/read-only/protected/secret-boundary/invalid-range/revision/network/rate-limit/server ответы. Клиентский `ReplyPermissionValidator` нужен для корректного UI, но не заменяет server authorization.

### 4.10 Security и deleted/edited source

- protected content разрешает in-chat reply, но запрещает quote export/cross-chat;
- secret source нельзя перенести в обычный cloud chat, а разные secret sessions несовместимы;
- `genericEphemeral` не сериализует quote/thumbnail;
- media URL не должен попадать в safe cross-chat snapshot без server approval;
- deleted source возвращает конечный unavailable state, без бесконечного loading;
- immutable text/author snapshot может остаться в уже отправленном reply согласно privacy policy;
- edited source открывает актуальное сообщение, а reconciliation решает exact vs bubble highlight.

### 4.11 Draft storage

`CodecBackedReplyDraftStore` использует versioned `JsonReplyDraftCodec` и abstract `ReplyDraftKeyValueStorage`. Key namespace включает account и chat, поэтому аккаунты и чаты не смешиваются. Codec принимает legacy plain text и version-zero payload, но отклоняет unsupported schema/chat mismatch.

Production adapter `UserScopedReplyDraftKeyValueStorage` (`integration/user_scoped_reply_draft_storage.dart`) уже подключён к `ChatScreen`. Он хранит versioned structured draft в `UserScopedPrefs`, сериализует read/write/remove одним tail и проверяет active account до и после await. Это fail-closed защищает text, quote blocks, transferred reference, cursor и attachment metadata от попадания в другой account при switch race.

---

## 5. Media caption placement

### 5.1 Models

Канонический домен — `lib/features/media_editor/domain/media_editor_models.dart`:

- `MediaCaptionPlacement.above/below`; неизвестное или отсутствующее wire value всегда декодируется как `below`;
- `CaptionDocument` + UTF-16 `CaptionEntity` для mention/link/hashtag/custom emoji/formatting/spoiler;
- `MediaDraftItem`: local URI, photo/video/animatedImage, original size, normalized crop, rotation, trim, mute, cover, processing state;
- `MediaSendPolicy`: normal/viewOnce/timed;
- `MediaEditorDraft`: chat/items/caption/placement/spoiler/policy/editing state/reply reference/UTC timestamps.

`replyReference` внутри media draft временно хранится как neutral JSON, чтобы media module не зависел от Replies feature; adapter обязан передать `MessageReference.toJson()` без потери полей.

### 5.2 Stable caption editor

`CaptionEditorHost` (`presentation/caption_editor_host.dart`) содержит ровно один стабильный `TextField`, `TextEditingController` и `FocusNode`. Placement не меняет key, не создаёт второй editor и не reparent-ит editable subtree.

- caption и media находятся в одном `Stack`;
- два `AnimatedPositioned` меняют только frame;
- external controller/focus можно передать из route;
- при model update selection clamp-ится к новой длине, а не сбрасывается;
- keyboard/first responder остаются активными;
- длинный caption scroll-ится внутри editor;
- Semantics sort order меняется вместе с placement;
- max length передаётся backend configuration.

В Flutter это даёт ту же гарантию, что стабильный `UITextView` host в UIKit: IME composing region, cursor и selection не теряются из-за placement reflow.

### 5.3 Placement transition

`MediaCaptionEditorController` отделяет requested placement от текущей visual position. State phases: idle, editing, moving, preparingSend, sending, sent, failed.

- обычная duration 320 ms, Reduce Motion 190 ms;
- новый tap прерывает previous timer и продолжает от текущей visual position;
- завершение старого request возвращает `false`, последний intent остаётся authoritative;
- caption scale временно уменьшается максимум до 0.985;
- media и caption движутся синхронно без fade/rotation/white flash;
- send terminal phases отменяют незавершённую reflow animation.

`MediaCaptionPlacementButton` имеет 44 pt hit area, понятные above/below icons и accessibility label. Long press вызывает компактное menu с checkmark. `MediaCaptionToastController` обновляет один существующий toast и не складывает несколько сообщений.

### 5.4 Editor и albums

`NexusMediaEditor` (`presentation/nexus_media_editor.dart`) объединяет:

- top bar: recipient, index/count, close/more;
- `MediaEditorCanvas` с `PageView` и внешним media builder;
- один `CaptionEditorHost`;
- crop/drawing/text/settings callback ports;
- placement и send-policy controls;
- processing/error banner;
- toast host;
- stable `RepaintBoundary` для send transition.

Общий caption принадлежит всему draft, а не item, поэтому album reorder/add/remove не сбрасывает placement. `MediaAlbumMessageLayout` располагает caption над или под всей сеткой, но не между cells.

Фактические crop/drawing/transcode/export операции должны быть реализованы внешним `onToolSelected` и processing pipeline. Editor не декодирует и не перекодирует media самостоятельно.

### 5.5 Message layout

`MediaCaptionPreviewLayout`, `MediaMessageLayout` и `MediaAlbumMessageLayout` находятся в `presentation/media_caption_layouts.dart`.

- `captionAbove`: caption section → media/album;
- `captionBelow`: media/album → caption section;
- `noCaption`: только media;
- caption остаётся selectable/semantic text, не становится частью bitmap;
- metadata передаётся отдельным widget и располагается после content;
- layouts используют один общий bubble composition, без одновременного caption сверху и снизу.

Video controls остаются внутри media section, caption — снаружи frame. Fullscreen viewer должен читать placement, но возвращаться к тому же chat layout.

### 5.6 Send transition

`MediaEditorSendTransitionFacade` и `MediaEditorSendTransitionDescriptor` (`media_editor_transition_adapter.dart`) являются стабильным портом к существующему `MessageSendTransitionCoordinator`.

Descriptor передаёт source boundary/key/global rect, client message id, placement, item count, leading media type и Reduce Motion. Runner вызывает `sendOnce` в момент резервирования destination; facade гарантирует at-most-once даже если runner не вызвал callback.

Destination bubble обязан заранее зарезервировать полную высоту. Для album ведущая thumbnail может быть shared element, остальные cells — stagger, caption — отдельный shared element с фиксированным placement.

### 5.7 Backend contract

`MediaMessagePayload` и `EditMediaCaptionPayload` (`application/media_message_service.dart`) сериализуют:

```json
{
  "chat_id": "...",
  "media": [],
  "caption": {"plain_text": "...", "entities": []},
  "caption_placement": "above",
  "send_policy": {"type": "normal"},
  "spoiler_enabled": false,
  "reply_reference": {},
  "client_message_id": "..."
}
```

`MediaMessageService` задаёт `sendMedia()` и optimistic-concurrency `editMediaCaption(... expectedRevision)`. Специализированного Dio adapter для этого interface пока нет.

Основной backend path уже поддержан `ChatService.sendMessageWithAttachment()` и `_uploadAndSendFile()` в `lib/screens/chat_screen_media_actions.dart`: `media_caption`, `caption_placement`, reply reference и client id отправляются в `/messages/`. `Message.fromJson/toJson/copyWith` (`lib/models/message.dart`) хранит caption placement, а missing value декодируется как below.

### 5.8 Текущее подключение

Фактический photo/video/GIF flow, включая mixed multi-select, уже использует один `NexusMediaEditor`:

1. `_confirmMediaBeforeSend()` в `lib/screens/chat_screen_media_actions.dart` принимает весь список media и открывает `_MediaSendPreviewPage` с `chatId`, recipient title и canonical reply reference.
2. `_MediaSendPreviewPage` в `lib/screens/chat_screen_media_preview.dart` создаёт один `MediaEditorDraft` со всеми selected items и рендерит их в `NexusMediaEditor.PageView`. Видео preview запрашивает `MediaSessionActivity.mediaEditorPreview`, играет только active item и освобождает activity/controllers при закрытии.
3. Stable caption editor, общий caption, `MediaCaptionPlacement`, send policy и reply reference живут в этом же draft и не сбрасываются при перелистывании элементов.
4. `_sendUnifiedMediaDraft()` проверяет draft один раз и проецирует его в upload items. До появления atomic album backend транспорт отправляет items по одному: общие caption и reply reference получает только leading item, чтобы не дублировать их в каждом сообщении; placement передаётся всем items.
5. Optimistic `Message` сразу получает `mediaCaption` и `captionPlacement`; retry closure сохраняет те же значения.
6. `/messages/` payload записывает `media_caption` и `caption_placement` как на message level, так и на attachment level, а reply metadata/reference не теряются.
7. При server acknowledgement reconciliation сохраняет локальные caption/placement, если backend не вернул новые поля; final `Message` остаётся согласован с optimistic bubble.
8. `_buildMediaMessageContent()` в `lib/screens/chat_screen_message_ui.dart` выбирает `captionAbove`, `captionBelow` или `noCaption` и рендерит через `MediaMessageLayout`. Caption остаётся selectable, а links — интерактивными через `ClickableMessageText`.

`_LegacyMediaSendPreviewPage` сохранён только как fallback для восстановления уже сериализованных старых routes; новые routes его не создают.

Оставшаяся граница находится не в editor UX, а в транспорте: backend пока не принимает atomic album message, поэтому `MediaAlbumMessageLayout` не используется для фактической группы как одного bubble. После server parity upload должен отправлять весь `MediaEditorDraft` одним idempotent payload.

---

## 6. State machines

### Stories

`lib/features/stories/domain/nexus_story_states.dart` содержит валидируемые state machines:

```text
Rail:
compact ↔ expanding ↔ expanded ↔ collapsing

Viewer:
closed → presenting/loading → playing/paused
       → changingSegment | reactionPicker | replying | sharing
       → interactivelyDismissing → dismissing → closed
       ↘ failed → loading/dismissing/closed

Creation:
idle → selectingSource → capturing/editing → choosingPrivacy
     → choosingLifetime → preparing → uploading → published
     ↘ failed → editing/preparing/uploading/idle
```

Некорректный переход вызывает `NexusStoryInvalidTransition`, а не silently mutates state.

### Replies

`ReplyComposerState` и `ReplyComposerPhase` находятся в `features/replies/integration/nexus_replies_chat_bridge.dart`. Состояние хранит chat id, structured document, local/transferred reference, cursor, attachments и error. Navigation имеет отдельные конечные outcomes в `MessageNavigationCoordinator`; cooperative cancellation не оставляет старый highlight после нового tap.

### Media caption

```text
idle/editing → moving → idle/editing
idle/editing → preparingSend → sending → sent
                                  └────→ failed → resumeEditing
```

Во время moving новый placement intent прерывает старый и продолжает с текущей geometry.

### Global coordination

Feature state machine не заменяет global permit. Например, viewer может локально перейти в `reactionPicker` только после получения `NexusActivity.storyReactionPicker`; при revoke UI обязан закрыть tray и вернуть playback policy.

---

## 7. Сквозные последовательности

### 7.1 Chat story open

```text
tap avatar
  → request storyViewer permit
  → register visible avatar geometry
  → show storyHeroTransition overlay
  → activate StoryPlaybackCoordinator
  → request MediaSessionActivity.storyVideo
  → first frame replaces cover
  → release hero snapshot
```

При dismiss destination сначала ищется в `NexusGeometryRegistry`; если rail collapsed/offscreen — fallback shrink/fade. Reduce Motion пропускает hero и делает короткий fade.

### 7.2 Reply jump при раскрытом rail/keyboard

```text
close context menu
  → request replyNavigation permit
  → ChatScrollCoordinator.hold(replyJump)
  → validate/load context around message id
  → open source chat if required
  → compensate current insets
  → scroll
  → await endOfFrame
  → reconcile and highlight exact range/bubble
  → release hold and permit
```

Keyboard transition не должен удалять reply panel; route adapter сначала стабилизирует keyboard inset, затем выполняет jump.

### 7.3 Story video при voice playback

- muted story может продолжить visual rendering, voice остаётся audible;
- при включении sound story request с приоритетом 350 ставит voice playback на паузу;
- входящий звонок/system interruption вызывает pause/release, auto-resume не выполняется;
- закрытие viewer освобождает только свою activity.

### 7.4 Cross-chat reply

```text
reference → picker → target selection → fail-closed server validation
  → target draft load
  → add / replace / cancel
  → persist target structured draft
  → save source chat scroll + draft
  → open target chat
  → send text_blocks to dedicated cross-chat endpoint with idempotency key
  → back restores source route state
```

Attachment/voice/video-note branch завершается до optimistic send с понятной ошибкой, пока backend не предоставит protected-media-safe cross-chat contract.

### 7.5 Media send with reply

`MediaEditorDraft.replyReference` получает canonical JSON. Send transition резервирует destination, `_uploadAndSendFile`/service передаёт `source_reference`/`reply_reference`, caption document и placement. Optimistic `Message` обязан сохранить все эти поля до server acknowledgement.

---

## 8. Test matrix

Ниже перечислены существующие automated suites. Наличие файла означает покрытие компонента, но итоговый release gate должен запускать весь suite на целевой Flutter/iOS версии.

| Область | Существующие тесты |
|---|---|
| System runtime | `test/nexus_system/interaction_coordinator_test.dart`, `overlay_host_test.dart`, `system_host_test.dart` |
| Geometry/scroll/glass | `geometry_registry_test.dart`, `chat_scroll_coordinator_test.dart`, `glass_rendering_budget_test.dart` |
| Media arbitration | `test/media_session_coordinator_test.dart`, `test/nexus_system/media_story_integration_test.dart` |
| Performance/glass | `test/performance/nexus_glass_performance_test.dart`, `test/nexus_system/*` |
| Stories domain/states | `nexus_story_models_test.dart`, `nexus_story_states_test.dart` |
| Stories playback/cache/upload | `nexus_story_playback_coordinator_test.dart`, `nexus_story_media_cache_test.dart`, `nexus_story_upload_coordinator_test.dart` |
| Stories widgets | `nexus_story_rail_test.dart`, `nexus_story_viewer_widget_test.dart`, `nexus_story_reactions_widget_test.dart`, creator/library widget tests |
| Story compatibility boundary | `legacy_story_adapter_test.dart`; media-only/new-viewer и actual creator routes требуют отдельных screen-level integration tests |
| Replies Unicode/domain | `message_reference_test.dart`, `quote_fragment_builder_test.dart`, `quote_range_reconciler_test.dart` |
| Replies gestures/UI | reply gesture, panel, selection overlay, rich composer, picker, highlighter widget tests |
| Replies navigation/security | `message_navigation_coordinator_test.dart`, `reply_permission_validator_test.dart` |
| Replies persistence/backend | `reply_draft_store_test.dart`, `user_scoped_reply_draft_storage_test.dart`, `reply_service_contract_test.dart`, `dio_reply_service_test.dart`, `chat_service_cross_reply_transport_test.dart` |
| Media models/controller | `media_editor_models_test.dart`, `media_caption_editor_controller_test.dart` |
| Stable caption/layout/editor | `caption_editor_host_test.dart`, `media_caption_layouts_test.dart`, `nexus_media_editor_test.dart` |
| Media persistence/payload/schema | `media_editor_draft_store_test.dart`, `media_message_payload_test.dart`, `test/message_unified_schema_test.dart` |
| Existing send transitions | `test/send_transitions/` |
| Existing attachments | `test/attachments/` |

Обязательная release-матрица поверх unit/widget tests:

- emoji ZWJ, flags, skin tone, combining marks, RTL и mixed RU/EN selection;
- long source text, 2048-cluster cap, atomic mentions/links/custom emoji;
- edited/deleted/inaccessible/protected/secret source;
- multiple quotes, target draft add/replace/cancel, restart restore;
- rail + pinned banner + keyboard + reply jump без изменения logical position;
- audible/muted story при voice playback, incoming call, background/foreground;
- avatar/profile-cell hero, offscreen fallback, Reduce Motion;
- reaction drag не отправляет промежуточные emoji;
- upload cancel/retry/restore, privacy revoke download cancellation, memory warning;
- caption focus/cursor/composing region при быстрых above/below taps;
- album 10 items, photo/video/GIF, view-once, reply media, slow upload и export failure;
- Dynamic Type XXL, VoiceOver focus restoration, Reduce Transparency, Low Power, thermal serious;
- integration test существующего bottom menu: bounds до/после fullscreen/overlay идентичны;
- profile 60 fps trace, first story frame latency, один active player, bounded glass count/cache.

Рекомендуемые команды:

```bash
flutter analyze
flutter test --no-pub test/nexus_system
flutter test --no-pub test/features/stories
flutter test --no-pub test/features/replies
flutter test --no-pub test/features/media_editor
flutter test --no-pub test/send_transitions test/attachments
```

---

## 9. Migration и compatibility plan

### 9.1 Stories

1. Сохранить уже подключённый media-only маршрут `NexusStoryRail` → `_openNexusStoryGroup()` → `NexusStoryViewer` и покрыть его screen-level hero/playback tests.
2. Добавить typed представление text story либо разбить mixed legacy group на поддерживаемые typed segments; после этого удалить fallback на `StoryViewerPage`.
3. Перевести `/stories/` payload с legacy `StoryService` на `DioNexusStoryRepository`; после parity удалить `NexusLegacyStoryAdapter` и placeholder boundary.
4. Перевести route/reaction/reply/share sheets на `NexusSystemController.showOverlay()`, сохранив уже подключённые interaction/geometry/media coordinators.
5. Сохранить уже подключённый `ImagePicker`/`NexusStoryCreator` flow и добавить в app adapter явные limited-library/permission states, crop/trim/export, rich story reply/share picker и viewers statistics.
6. Сохранить подключённый `UserProfileScreen` → `NexusStoryProfileGrid`/`NexusStoryArchive` flow; после server parity заменить optimistic reorder contract и пустые локальные draft/failed projections на repository-backed страницы.

### 9.2 Replies

1. Оставить `MessageReference` единственным source of truth; legacy `replyToId`/`MessageReply` — только server/backward projection.
2. Сохранить подключённые versioned `ReplyDraftStore`, `UserScopedReplyDraftKeyValueStorage` и `ComposerDocument` transport; legacy draft/reply projections удалять только после restart/outbox parity tests.
3. Завершить cross-chat source navigation через `MessageNavigationContextLoader`/`DioReplyService.fetchMessageContext()` с восстановлением source scroll/focus и reconciliation после edited source.
4. Включать cross-chat attachments/voice/video notes только после server authorization и safe snapshot contract; до тех пор сохранять текущий fail-closed guard.
5. Переместить reply transition/context menu/picker в глобальные overlay layers; удалить дублирующие widgets из `lib/replies/` только после parity tests.

### 9.3 Media caption

1. Сохранить подключённый single/multi-media pipeline `NexusMediaEditor` → unified `MediaEditorDraft` → optimistic/final `Message` → `/messages/` → `MediaMessageLayout` и добавить screen-level regression tests для above/below, keyboard/cursor и mixed selection.
2. После backend parity заменить текущую поэлементную отправку unified draft на один atomic album payload с общей подписью/placement/reply reference.
3. Подключить реальный runner `MediaEditorSendTransitionFacade` к существующему `MessageSendTransitionCoordinator`; сейчас facade и source descriptor готовы, но preview использует default runner.
4. Подключить `MediaAlbumMessageLayout` к фактическим album messages и добавить edit flow с optimistic `expectedRevision` rollback.
5. Добавить production implementation `MediaMessageService` либо формально зафиксировать `ChatService`/`_uploadAndSendFile()` как adapter того же payload/result contract.
6. Оставить fallback `below` для сообщений старых клиентов, старых routes и draft schemas; удалить `_LegacyMediaSendPreviewPage` после завершения route restoration window.

### 9.4 Global overlays и budgets

1. Переводить legacy `showModalBottomSheet`/`OverlayEntry` по одному feature, не меняя bottom tab geometry.
2. Каждый новый overlay связывать с activity permit и lease.
3. Каждый glass cluster регистрировать в `GlassRenderingBudget`; nearby controls объединять `containerId`.
4. Кэши/players регистрировать через `NexusSystemController.registerMemoryPressureHandler`.
5. На время миграции не размещать один и тот же overlay одновременно в local Stack и `NexusOverlayHost`.

---

## 10. Production invariants

Следующие правила должны оставаться истинными после завершения wiring:

1. Bottom menu не меняет bounds, padding и visual style из-за Stories, Replies или Media Editor.
2. В приложении не более одного audible media owner и не более одного active story player.
3. Preloaded video подготовлено, но никогда не играет.
4. Любая реакция/reply/share/keyboard/buffering pause имеет симметричный release.
5. Private story не попадает в persistent media cache; access revoke отменяет download и закрывает viewer.
6. Quote offsets всегда UTF-16 и никогда не режут grapheme cluster/atomic entity.
7. Server validation является окончательной для access, protected content, revision и quote range.
8. Cross-chat operation не перезаписывает target draft без явного add/replace choice.
9. Cross-chat media/voice/video-note не стартуют optimistic upload без server-проверяемого protected-media contract.
10. Caption placement хранится в draft, optimistic message, backend revision и rendered bubble; missing value означает below.
11. Caption editor имеет одну identity на весь route, keyboard/cursor/selection не сбрасываются при reflow.
12. Geometry registry содержит только видимые elements и очищается на disappearance/memory pressure.
13. Global overlay удаляется вместе с permit; hidden overlay не остаётся в VoiceOver tree.
14. Reduce Motion, Reduce Transparency, Low Power и thermal downgrade меняют поведение централизованно.
15. Performance instrumentation не логирует содержимое сообщений, captions, quotes или private stories.

Эта архитектура позволяет завершать миграцию по вертикальным slices без изменения канонических domain contracts и без визуальной перестройки существующего нижнего меню.
