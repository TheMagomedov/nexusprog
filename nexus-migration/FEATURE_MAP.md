# Карта функций Nexus

Эталон: **1.1.0 (259)**, сохранённый commit `d99a1e7282567de49d2fc83d2119232684ead876`. Карта составлена 20 октября 2026 года по текущим исходникам и release-документам.

В каталоге **239 сценариев** в **13 областях**. Это реестр для сохранения поведения, а не отчёт о завершённом переносе. Новый полный проход всех экранов ещё предстоит. Критерии ниже — будущая приёмка новой реализации; наличие исходника не означает, что сценарий проверен на устройстве или доступен без сервера.

[План перехода](PLAN.md) · [Визуальный контракт](VISUAL_CONTRACT.md) · [Границы независимости](INDEPENDENCE.md) · [Первый Rust-модуль](../nexus-core/README.md)

## Состояние исходного приложения

| Статус | Количество |
| --- | ---: |
| `local_implemented` — Локально реализовано | 96 |
| `source_present_unverified` — Исходники есть; сценарий не подтверждён | 72 |
| `backend_pending` — Нужен серверный контракт/транспорт | 61 |
| `disabled_by_design` — Намеренно отключено | 9 |
| `historical_only` — Только историческая реализация | 1 |

`local_implemented` означает найденную локальную реализацию в активном пути, а не новый успешный UI-прогон. `source_present_unverified` требует проверки доступности и поведения. `backend_pending` сохраняет требование к продукту, но не обещает его работу в offline preview. `disabled_by_design` фиксирует намеренное текущее ограничение. `historical_only` не включается в паритет активного приложения без отдельного решения.

## Области

| Область | Сценариев |
| --- | ---: |
| [Навигация и доступность](#area-1) | 15 |
| [Лента](#area-2) | 54 |
| [Чаты](#area-3) | 29 |
| [Редактор сообщения](#area-4) | 12 |
| [Медиа](#area-5) | 18 |
| [Группы](#area-6) | 10 |
| [Каналы](#area-7) | 9 |
| [Звонки](#area-8) | 9 |
| [Истории](#area-9) | 12 |
| [Авторизация](#area-10) | 15 |
| [Настройки и внешний вид](#area-11) | 28 |
| [QR-коды](#area-12) | 5 |
| [Платформа, хранение и безопасность](#area-13) | 23 |

Каждый ID остаётся постоянным. Новые находки добавляются в каталог до замены соответствующего экрана/модуля. Полный перенос ID требует проверки данных, перезапуска, отмены/ошибки, изоляции аккаунтов, внешнего вида и происхождения реализации по общему Definition of Done в плане.

<a id="area-1"></a>

## Навигация и доступность

### NAV-001 — Четыре вкладки и сохранение текущего визуального языка

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI: навигация, жизненный цикл и системная интеграция; Rust: безопасное состояние сессии.

**Приёмка:**

- Сохраняется порядок Feed → Calls → Chats → Settings при включённой вкладке звонков; настройка showCallsTab, размеры, материалы, safe area и выбранные состояния остаются эквивалентны эталону.
- Переключение и возврат сохраняют собственные состояния экранов; переписывание ядра не заменяет текущий интерфейс унифицированным Rust-рендерером.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift); [telegram-ios/submodules/TelegramUI/Sources/NexusHostController.swift](../telegram-ios/submodules/TelegramUI/Sources/NexusHostController.swift).

### NAV-002 — Повторный выбор Feed и стабильная геометрия

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI: навигация, жизненный цикл и системная интеграция; Rust: безопасное состояние сессии.

**Приёмка:**

- Повторный выбор Feed возвращает к началу без гонки восстановления scroll anchor.
- Отступы слева/справа и положение compose-кнопки не скачут после возврата и повторного выбора.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift); [telegram-ios/submodules/Display/Source/TabBarController.swift](../telegram-ios/submodules/Display/Source/TabBarController.swift).

### NAV-003 — Поиск, ограниченный текущей вкладкой Feed

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI: навигация, жизненный цикл и системная интеграция; Rust: безопасное состояние сессии.

**Приёмка:**

- Нативная кнопка поиска в Feed открывает отдельную Feed-проекцию, а не общий поиск чатов.
- Закрытие сохраняет основную ленту, обновляет общие мутации и не теряет черновики.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift); [telegram-ios/NexusBridge/Sources/NexusBridgeViews.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeViews.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift).

### NAV-004 — Нативные sheets и pushed-экраны SwiftUI

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI: навигация, жизненный цикл и системная интеграция; Rust: безопасное состояние сессии.

**Приёмка:**

- Закрытие корректно работает и для sheet-компоновки, и для источника пересылки, размещённого в стеке.
- UIKit-owned presented controller закрывается через системный путь с completion; собственная навигация не теряет исходный стек.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/NexusHostController.swift](../telegram-ios/submodules/TelegramUI/Sources/NexusHostController.swift); [telegram-ios/submodules/Display/Source/ViewController.swift](../telegram-ios/submodules/Display/Source/ViewController.swift); [telegram-ios/submodules/Display/Source/Navigation/NavigationController.swift](../telegram-ios/submodules/Display/Source/Navigation/NavigationController.swift); [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift).

### NAV-005 — Возврат, отмена и безопасный жизненный цикл пересылки

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI: навигация, жизненный цикл и системная интеграция; Rust: безопасное состояние сессии.

**Приёмка:**

- Выход из выбора чата/темы/обзора возвращает в исходный Feed/source screen без фантомных окон.
- Устаревшая подготовка чата, смена сессии, повторное нажатие и уход со вкладки не завершают чужую операцию.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift).

### NAV-006 — Глобальное оформление и передача темы в собственные модули

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI: навигация, жизненный цикл и системная интеграция; Rust: безопасное состояние сессии.

**Приёмка:**

- Изменение темы, языка, шрифта и Reduce Motion доходит до основной ленты, поиска, sheets и обсуждения.
- Каждый новый экран получает актуальное оформление; нет двойного масштабирования шрифта или перетягивания единственного wallpaper view.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift); [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift); [nexus-chat-swift/Sources/NexusFeed/FeedConversationStyle.swift](../nexus-chat-swift/Sources/NexusFeed/FeedConversationStyle.swift).

### NAV-007 — Анимация оригинального значка Feed

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный оригинальный вектор и платформенный renderer; независимость используемых библиотек проверяется отдельно.

**Приёмка:**

- Сохраняются три карточки, компактный размер, тема/tint и согласованные начало/конец анимации при выборе.
- При Reduce Motion виден статический значок; анимация не меняет размер tab bar и контентные inset.

**Источники:** [telegram-ios/submodules/TelegramUI/Resources/Animations/NexusFeedTab.json](../telegram-ios/submodules/TelegramUI/Resources/Animations/NexusFeedTab.json); [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift); [telegram-integration/README.md](../telegram-integration/README.md).

### NAV-008 — Доступные подтверждения и основные действия

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI: навигация, жизненный цикл и системная интеграция; Rust: безопасное состояние сессии.

**Приёмка:**

- VoiceOver получает заголовок, содержание, действия и disabled-состояние подтверждений без изменения внешнего дизайна.
- Кнопки закрытия/сохранения/отправки имеют понятные подписи; действие доступно не только через координату или жест.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/AlertComponent/Sources/AlertComponent.swift](../telegram-ios/submodules/TelegramUI/Components/AlertComponent/Sources/AlertComponent.swift); [telegram-integration/README.md](../telegram-integration/README.md).

### NAV-009 — Клавиатура, safe area и крупный текст

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI: навигация, жизненный цикл и системная интеграция; Rust: безопасное состояние сессии.

**Приёмка:**

- При появлении клавиатуры поле и send-кнопка видимы; скрытие клавиатуры и прокрутка не зависают и не теряют ввод.
- Портрет/ландшафт, iPad и accessibility text size сохраняют доступ к меню, режимам, Close и публикации.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift).

### NAV-010 — Изолированный offline bootstrap и постоянные demo-данные

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: собственный bootstrap, namespace и идемпотентный seed; платформа: sandbox и конфигурация сборки.

**Приёмка:**

- Запуск beta открывает локальный интерфейс без входа и хранит данные в Application Support/nexus-testflight-preview-v1.
- Повторный запуск не перезаписывает пользовательские локальные изменения fixture seed и не мигрирует старую клиентскую БД.

**Источники:** [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift); [telegram-ios/submodules/TelegramUI/Sources/AppDelegate.swift](../telegram-ios/submodules/TelegramUI/Sources/AppDelegate.swift); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

### NAV-011 — Demo-истории и локальная персонализация без подмены аккаунта

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI: навигация, жизненный цикл и системная интеграция; Rust: безопасное состояние сессии.

**Приёмка:**

- Локальные истории Anna и явно обозначенного demo-канала добавляются, не заменяя существующее содержимое.
- Показ sample-истории или Premium-compatible UI flag не считается серверной публикацией или приобретённым правом.

**Источники:** [telegram-integration/README.md](../telegram-integration/README.md); [telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift](../telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift).

### NAV-012 — Отключённые сетевые и фоновые службы offline beta

**Сейчас:** `disabled_by_design` — Намеренно отключено.

**Новая реализация:** Rust: явные capabilities и сетевой gate; платформенная конфигурация background/entitlements.

**Приёмка:**

- Нет реальной email-авторизации, транспорта сообщений, live calls, APNs/PushKit, analytics startup, StoreKit и automatic updates.
- Загрузка старых экранов не включает отключённую службу; сетевое подключение вводится отдельными проверяемыми этапами.

**Источники:** [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md); [telegram-integration/tests/check_local_preview_guards.py](../telegram-integration/tests/check_local_preview_guards.py).

### NAV-013 — Системные разрешения по действию пользователя

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Платформенные permission/picker/capture API; Rust: состояние операции и локальный каталог.

**Приёмка:**

- Фото, камера и микрофон запрашиваются в ответ на соответствующее действие; отказ даёт понятный безопасный результат.
- Отказ/отмена выбора не удаляют текст и ранее выбранные вложения и не включают серверную передачу.

**Источники:** [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md); [nexus-chat-swift/Sources/NexusFeed/FeedCommentAudio.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentAudio.swift); [nexus-chat-swift/Sources/NexusFeed/FeedPhotoImportUI.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPhotoImportUI.swift).

### NAV-014 — Внутренние ссылки и границы внешних переходов

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: парсинг маршрутов и проверка владельца; собственный нативный router.

**Приёмка:**

- Строгий внутренний парсер отклоняет неверную схему, повторяющиеся/лишние параметры и чужой scope.
- Открытие ссылки не запускает авторизацию, отправку или удаление и не раскрывает файлы другого аккаунта.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedForwardPayload.swift](../nexus-chat-swift/Sources/NexusFeed/FeedForwardPayload.swift); [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift).

### NAV-015 — Платформенный релиз: app-only beta и сохранение sandbox

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Платформенный packaging/signing/privacy; Rust: совместимая миграция собственных локальных данных.

**Приёмка:**

- В текущей preview-сборке нет extensions, App Groups, APNs, Siri/iCloud entitlement; установка обновляет binary, не стирает sandbox.
- Новая независимая сборка отдельно проверяет подписи, privacy manifest, ресурсы и миграцию данных; исходники/CI не заменяют запуск на устройстве.

**Источники:** [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md); [telegram-ios/Telegram/BUILD](../telegram-ios/Telegram/BUILD).

<a id="area-2"></a>

## Лента

### FEED-001 — Режимы «Для вас» и «Подписки»

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Переключение режимов сохраняет текущий вид компактного переключателя; подписки включают выбранных авторов и сообщества.
- Состав и порядок определяются локальными данными; отсутствие серверной рекомендательной модели не выдаётся за персонализацию сервера.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-002 — Категории и интересы

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Категории «Технологии», «Дизайн», «Жизнь», «Вопросы» фильтруют публикации и имеют доступное состояние выбора.
- Интересы сохраняются после перезапуска и влияют на локальную выдачу, сохраняя возможность открыть другие категории.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift); [nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-003 — Текстовый поиск публикаций

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Поиск сопоставляет заголовок, текст, автора и темы; очистка возвращает соответствующую выдачу.
- Запоздалый результат предыдущего запроса не заменяет новый; поиск не меняет независимую позицию основной ленты.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-004 — Поиск по теме и автору; начальные подсказки

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Выбор темы или автора задаёт явный фильтр по идентификатору; его можно снять.
- Пустой поиск показывает локальные темы, авторов и историю, без фиктивных результатов сетевого поиска.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedTimelineSupport.swift](../nexus-chat-swift/Sources/NexusFeed/FeedTimelineSupport.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift).

### FEED-005 — Недавние поисковые запросы

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Сохраняются не более 20 недавних запросов текущего аккаунта; повтор не создаёт дубликат.
- Выбор повторяет запрос, очистка удаляет историю и переживает перезапуск.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift).

### FEED-006 — Постраничная загрузка и устойчивые идентификаторы

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Догрузка сохраняет порядок и не дублирует идентификаторы.
- Курсор другого аккаунта или запроса отклоняется; конец списка и ошибка отличаются визуально.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/FeedRepository.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift).

### FEED-007 — Позиция чтения отдельно для каждого режима

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- После переключения режимов и перезапуска восстанавливается доступный пост своего режима.
- Скрытый, удалённый или исключённый запросом якорь сбрасывается; далёкий допустимый якорь не теряется из-за произвольного лимита страницы.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift); [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift).

### FEED-008 — Баннер новых публикаций и обновление

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Поступившие данные не сдвигают читаемый список без действия пользователя.
- Нажатие баннера применяет новые публикации и обновляет счётчик; повторный выбор вкладки предсказуемо возвращает к началу.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift).

### FEED-009 — Компактная карточка и раскрытие публикации

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI: размеры, текстовая вёрстка, материалы и карточки; Rust: содержимое и состояния.

**Приёмка:**

- Сохраняются автор, контекст сообщества, категория, время, краткий текст и действия в текущей визуальной иерархии.
- Длинный текст раскрывается без изменения идентификатора поста; пустой необязательный заголовок не оставляет пустую строку.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedUIComponents.swift](../nexus-chat-swift/Sources/NexusFeed/FeedUIComponents.swift).

### FEED-010 — Реакции на публикацию

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Поддерживаются ❤️, 👍, 🔥, 😂, 😮; у текущего пользователя одна выбранная реакция, доступна смена и снятие.
- Счётчики и совместимость старого heart/isLiked сохраняются; успешная анимация возникает после записи, VoiceOver сообщает выбор и число.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCoreModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCoreModels.swift); [nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-011 — Закладки публикаций

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Добавление и снятие закладки синхронно отражается в карточке и библиотеке.
- Закладка сохраняется после перезапуска в пределах аккаунта.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift); [nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedLibraryView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedLibraryView.swift).

### FEED-012 — Коллекции сохранённых публикаций

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Можно создать, переименовать и удалить коллекцию, добавить или убрать пост.
- Обложки, количество и пустое состояние соответствуют содержимому; удаление коллекции не удаляет публикацию.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedLibraryView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedLibraryView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/FeedRepository.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-013 — Автор и сообщество; подписки

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Страница показывает автора либо сообщество и все доступные локальные публикации соответствующего источника.
- Подписка на автора и подписка на сообщество независимы и сразу меняют режим «Подписки».

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedAuthorView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedAuthorView.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-014 — Скрытие, «Неинтересно» и блокировка автора

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Действия исключают соответствующие публикации из выдачи и сохраняются после перезапуска.
- В интересах можно восстановить скрытые посты, сбросить «Неинтересно» и разблокировать автора.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedAuthorView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedAuthorView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-015 — Создание заметки, медиа, вопроса и опроса

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Каждый формат имеет явные требования; вопрос требует заголовок, медиа — вложение, опрос — валидные варианты.
- Необязательный заголовок обычного поста можно не добавлять; успешная локальная публикация появляется в выдаче и очищает свой черновик.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedComposerView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-016 — Редактор текста, форматирование и предпросмотр

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный текстовый редактор и предпросмотр; Rust: каноническое содержимое и валидация.

**Приёмка:**

- Жирный, курсив, зачёркивание, цитата, список, код и ссылка применяются к выделению, сохраняя остальной текст.
- Предпросмотр показывает фактический текст и вложения; изменение формата не создаёт пустой опрос и не теряет введённый.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedEditorSupport.swift](../nexus-chat-swift/Sources/NexusFeed/FeedEditorSupport.swift); [nexus-chat-swift/Sources/NexusFeed/FeedComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedComposerView.swift).

### FEED-017 — Темы и параметры публикации

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Можно выбрать категорию и до пяти непустых тем длиной до 32 символов.
- Заголовок до 140 и текст до 8000 символов проверяются при записи; ошибки не закрывают форму и не теряют ввод.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedComposerView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-018 — Постоянный черновик публикации

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Закрытие, смена экрана и перезапуск сохраняют текст, формат, темы, опрос и вложения.
- При ошибке сохранения пользователь остаётся в редакторе; поздний autosave не воскрешает уже опубликованный черновик.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedComposerView.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-019 — Редактирование и удаление собственного поста

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Автор может менять заголовок, текст, темы и порядок/состав вложений; чужой пост изменить или удалить нельзя.
- После подтверждённого удаления пост исключается из выдач и коллекций; недоступный источник нельзя переслать.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedEditPostView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedEditPostView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-020 — Импорт фото и порядок вложений

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: каталог, квоты и принадлежность медиа; платформенные Photos/декодеры и собственный UI.

**Приёмка:**

- Пользователь выбирает фото, видит превью, меняет порядок и удаляет вложения; максимум шесть вложений публикации.
- Файлы копируются в хранилище аккаунта; JPEG/PNG до 12 МБ и общий локальный лимит проверяются, исходный picker URL не сохраняется.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedPhotoImportUI.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPhotoImportUI.swift); [nexus-chat-swift/Sources/NexusFeed/FeedEditorSupport.swift](../nexus-chat-swift/Sources/NexusFeed/FeedEditorSupport.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-021 — Полноэкранные фотографии

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный просмотрщик и платформенный декодер; Rust: упорядоченные ссылки на принадлежащие аккаунту файлы.

**Приёмка:**

- Открывается выбранное фото, доступны листание, подпись, номер страницы, увеличение и возврат.
- Масштаб ограничен; доступные действия увеличения и переключения работают без жестов.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedMediaViewerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedMediaViewerView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedMediaPresentation.swift](../nexus-chat-swift/Sources/NexusFeed/FeedMediaPresentation.swift).

### FEED-022 — Локальные видео и аудиовложения публикации

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Платформенные AVFoundation/аудиосессия и собственный UI; Rust: метаданные, квоты и каталог.

**Приёмка:**

- MP4/MOV и M4A/MP3/WAV проходят проверку содержимого, размера до 64 МБ и длительности до десяти минут.
- Воспроизведение использует собственный локальный файл; неизвестная waveform не изображается как измеренная.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedComposerView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedMediaPresentation.swift](../nexus-chat-swift/Sources/NexusFeed/FeedMediaPresentation.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-023 — Опросы и смена голоса

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- При публикации вопрос непустой, вариантов от 2 до 10 без повторов, каждый до 100 символов; вопрос до 300.
- Выбор одного варианта, смена и снятие голоса сохраняют корректные локальные счётчики; черновик не содержит заранее выбранного голоса.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCoreModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCoreModels.swift); [nexus-chat-swift/Sources/NexusFeed/FeedEditorSupport.swift](../nexus-chat-swift/Sources/NexusFeed/FeedEditorSupport.swift); [nexus-chat-swift/Sources/NexusFeed/FeedTimelineSupport.swift](../nexus-chat-swift/Sources/NexusFeed/FeedTimelineSupport.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-024 — Обсуждение со свёрнутым исходным постом

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный экран обсуждения; Rust: состояние конкретного поста.

**Приёмка:**

- Экран открывает нужный пост и комментарии; исходный пост можно раскрыть и свернуть без сброса позиции.
- Вложенный экран-источник имеет доступную кнопку закрытия; обычная sheet сохраняет текущий вариант панели.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift).

### FEED-025 — Группировка комментариев, даты и время

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: чистые правила группировки; собственный нативный UI: пузырьки, даты, время и адаптивные размеры.

**Приёмка:**

- Соседние комментарии одного автора в один календарный день с интервалом не более пяти минут группируются без перестановки исходного массива.
- Смена автора/дня, обратная дата и удалённая запись разрывают группу; время и отметка изменения не перекрывают текст.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCommentGrouping.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentGrouping.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift).

### FEED-026 — Текстовый комментарий и атомарная отправка

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Непустой комментарий до 2000 символов создаётся один раз под стабильным ID; повтор операции не дублирует его.
- Запись комментария и очистка отправленного черновика атомарны; ошибка не очищает ввод.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift).

### FEED-027 — Ответ с цитатой и переход к источнику

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Ответ доступен свайпом и явным пунктом меню; превью цитаты можно отменить.
- Цитата хранит автора и снимок текста из того же поста; нажатие прокручивает к исходному комментарию и временно выделяет его.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift).

### FEED-028 — Реакции на комментарии

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Набор пяти реакций, переключение и снятие аналогичны публикации; удалённая запись не принимает новые реакции.
- Выбор, счётчик и состояние ожидания записи доступны VoiceOver; ошибка не показывает успешное сохранение.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCoreModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCoreModels.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-029 — Редактирование собственного комментария

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Изменить текст может только автор; сохраняются ID, дата создания, вложения и ссылки ответов.
- Успешное изменение получает editedAt и видимую отметку; ошибка оставляет редактор с введённым текстом.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-030 — Удаление комментария с устойчивой заглушкой

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Удаление требует подтверждения и права автора; остаётся запись с тем же ID и deletedAt.
- Ссылки/цитаты остаются разрешимыми; удалённый текст и ненужные вложения не выдаются как действующий комментарий.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-031 — Принятие ответа на вопрос

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Автор вопроса либо разрешённая роль может принять один ответ и снять отметку.
- Операция для обычного поста, чужого вопроса без прав или недоступного комментария отклоняется.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-032 — Черновик комментария отдельно для каждого поста

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Текст, ответ, фото, стикер или голос восстанавливаются у своего поста; не более 20 сохранённых черновиков.
- Устаревшее сохранение после успешной отправки не восстанавливает отправленный черновик; черновик другого поста не изменяется.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift); [nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-033 — Безопасное закрытие и пересылка при незавершённом комментарии

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Перед закрытием или переходом в пересылку сохраняется текущий черновик и позиция; повторное нажатие не запускает второй переход.
- Ошибка сохранения предлагает повтор или явно выбранный выход без последних изменений; автоматического молчаливого удаления нет.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift).

### FEED-034 — Позиция чтения и баннер новых комментариев

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Для каждого поста сохраняется допустимый comment ID и восстанавливается при возврате.
- Новые чужие комментарии показывают баннер, не сдвигая читаемый список; собственная успешная отправка переводит к своему комментарию без ложного баннера.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift).

### FEED-035 — Фото в комментариях

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: допустимые комбинации и каталог; платформенный Photos и собственный нативный UI.

**Приёмка:**

- Можно приложить до четырёх фото, открыть превью и удалить выбранное до отправки.
- Нельзя смешать фотографии со стикером или голосом; отмена импорта сохраняет остальной черновик.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-036 — Локальные стикеры и emoji-панель комментария

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственные векторные ресурсы и нативная панель; Rust: стабильный каталог и сохранённый выбор.

**Приёмка:**

- Панель позволяет вставить emoji или выбрать один из восьми локальных стикеров с постоянным ID; выбранный стикер можно убрать.
- Локальные изображения не выдаются за серверный каталог; смена панели не теряет текст или ответ.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCommentStickerUI.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentStickerUI.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift).

### FEED-037 — Запись, отмена и воспроизведение голосового комментария

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Платформенные микрофон, AVAudioSession, кодек и плеер; Rust: состояние записи и принадлежность готового файла.

**Приёмка:**

- Микрофон запрашивается по действию; запись до двух минут можно остановить, прослушать и удалить или отменить.
- Моно AAC до 4 МБ и waveform до 96 отсчётов проверяются; фон/прерывание/ошибка не отправляют запись автоматически.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCommentAudio.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentAudio.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentVoiceView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentVoiceView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-038 — Контекстные действия и доступный эквивалент жестов

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI/буфер обмена; Rust: разрешения и блокировки операций.

**Приёмка:**

- Для комментария доступны ответ, реакция, пересылка, копирование и разрешённые собственные действия.
- Действия не доступны во время защищённого перехода/отзыва сессии; свайп и долгое нажатие имеют доступную альтернативу.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostCardView.swift).

### FEED-039 — Структурированный снимок для пересылки

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Снимок публикации или комментария содержит источник, автора, контекст поста, фактический текст, цитату и вложения.
- Незавершённый черновик никогда не входит в payload; изменение источника после выбора требует повторной проверки.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedForwardPayload.swift](../nexus-chat-swift/Sources/NexusFeed/FeedForwardPayload.swift).

### FEED-040 — Нативный выбор получателя и просмотр перед пересылкой

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный выбор/обзор; Rust: состояние операции и проверка получателя; будущая серверная отправка отдельна.

**Приёмка:**

- Выбирается доступный для записи чат и при необходимости тема форума; перед записью есть обзор и необязательное сообщение.
- Отмена на любом шаге ничего не отправляет; запись возможна только по явному Send в актуальной сессии.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift); [telegram-ios/NexusBridge/Sources/NexusFeedForwarding.swift](../telegram-ios/NexusBridge/Sources/NexusFeedForwarding.swift).

### FEED-041 — Локальная пересылка с оригинальными вложениями

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: независимая локальная БД и атомарная вставка; собственный нативный UI; перенос текущего Postbox-кода требует отдельного анализа происхождения.

**Приёмка:**

- Карточка источника и принадлежащие аккаунту байты фото/видео/аудио записываются в изолированный локальный чат; стикер преобразуется в изображение.
- Существующий черновик получателя сохраняется; локальная вставка не выдаётся за сетевую доставку и не создаёт сетевую очередь.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift](../telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift); [telegram-ios/NexusBridge/Sources/NexusFeedForwarding.swift](../telegram-ios/NexusBridge/Sources/NexusFeedForwarding.swift); [telegram-integration/FEED_LOCAL_HANDOFF.md](../telegram-integration/FEED_LOCAL_HANDOFF.md).

### FEED-042 — Открытие пересланного поста или точного комментария

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: строгий парсер и проверка источника; собственный нативный маршрутизатор.

**Приёмка:**

- Внутренняя ссылка разрешается только для своего account scope; открывает правильный пост и при наличии comment ID выделяет нужный комментарий.
- Закрытие возвращает в исходный чат с сохранённым черновиком комментария; внешние, неоднозначные, чужие или удалённые источники отклоняются.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedForwardPayload.swift](../nexus-chat-swift/Sources/NexusFeed/FeedForwardPayload.swift); [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift); [telegram-ios/NexusBridge/Sources/NexusFeedForwarding.swift](../telegram-ios/NexusBridge/Sources/NexusFeedForwarding.swift).

### FEED-043 — Совместимый текстовый маршрут пересылки

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: безопасное объединение черновика; собственный нативный UI; историческую совместимость сохранять только для действующих вызовов.

**Приёмка:**

- Если используется старый String callback, выдерживается лимит и текущий состав черновика получателя, исходный текст не перезаписывается.
- Текстовый маршрут не заявляет перенос бинарных вложений и не отправляет сообщение сам.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/NexusFeedShareDraftText.swift](../telegram-ios/submodules/TelegramUI/Sources/NexusFeedShareDraftText.swift); [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift); [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift).

### FEED-044 — Жалоба и локальный журнал

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Можно выбрать причину и комментарий до 1000 символов; повторная открытая жалоба на тот же пост ограничена.
- UI ясно сообщает о локальном журнале, не о доставке в поддержку; запись ошибки не закрывает форму.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-045 — Модерация, решение и обжалование

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Разрешённый модератор видит жалобу, оставляет обязательное обоснование и принимает допустимое решение.
- Автор/заявитель видят только разрешённые записи; обжалование сохраняется один раз, восстановление не отменяет удаление самим автором.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-046 — Кураторские подборки

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Роль с подходящей областью может установить и снять кураторскую отметку.
- Пользователь без соответствующего разрешения не меняет подборку обходом UI.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-047 — Роли и область полномочий

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Редактор, владелец, куратор, модератор и администратор ограничены сообществом/категорией; проверка проводится в репозитории.
- Выдача/отзыв сохраняются; владелец назначается конкретному сообществу, локальная demo-роль не переносится на реальный аккаунт.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift); [nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedSettingsView.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### FEED-048 — Изоляция аккаунтов, миграция данных и атомарная запись

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: версионируемое хранилище, миграции, атомарность и идентичность аккаунта.

**Приёмка:**

- Аккаунты не читают чужие посты, черновики, предпочтения и медиа; старые Codable-снимки открываются с безопасными defaults.
- При отказе файловой записи прежние данные остаются согласованными; успешная запись переживает перезапуск.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift); [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCoreModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCoreModels.swift).

### FEED-049 — Принадлежность медиа, квоты и очистка сирот

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: пути, каталог ссылок, квоты и сборка мусора; платформенные защищённые каталоги.

**Приёмка:**

- Нельзя прочитать произвольный внешний путь или файл другого аккаунта через FeedMedia.
- Неиспользуемые вложения освобождаются без удаления файлов, на которые ещё ссылается пост/черновик; лимиты 256 МБ медиа и 64 МБ манифеста имеют понятную ошибку.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift).

### FEED-050 — Отзыв сессии, очереди мутаций и запоздалые результаты

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: сериализация операций, generation tokens, отмена и барьер завершения I/O.

**Приёмка:**

- После отзыва сессии новые действия блокируются и старые задачи не обновляют UI другого владельца.
- Последовательные мутации и проекция поиска отражают один канонический снимок без потери более нового черновика.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift).

### FEED-051 — Ошибки, пустые состояния и повтор

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: модель, проверки и локальное хранилище; собственный нативный UI: текущий вид и взаимодействия.

**Приёмка:**

- Пустая выдача, загрузка, локальное уведомление и ошибка различимы и локализованы.
- Повтор не создаёт дубликаты; вторичные формы сохраняют ввод при ошибке, недоступный репозиторий не подменяется фиктивным успехом.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedUIComponents.swift](../nexus-chat-swift/Sources/NexusFeed/FeedUIComponents.swift); [nexus-chat-swift/Sources/NexusFeed/FeedInterfaceCopy.swift](../nexus-chat-swift/Sources/NexusFeed/FeedInterfaceCopy.swift).

### FEED-052 — Обсуждение следует реальному оформлению чатов

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI и независимый движок оформления; Rust хранит настройки, но не заменяет нативную вёрстку.

**Приёмка:**

- Сохраняются текущие входящие/исходящие цвета, шрифт, скругление, обои, компактная панель и положение своих сообщений справа.
- Отдельный экран не забирает wallpaper view у чата; короткое время располагается в строке только при достаточном месте, длинный текст имеет отдельный footer.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedConversationStyle.swift](../nexus-chat-swift/Sources/NexusFeed/FeedConversationStyle.swift); [nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPostDetailView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift).

### FEED-053 — Доступность, крупный шрифт и Reduce Motion

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI/VoiceOver/Dynamic Type и платформенные настройки; Rust: семантическое состояние.

**Приёмка:**

- Контролы имеют подписи, выбранные состояния, счётчики и действия без жестов; крупный шрифт перестраивает панели без скрытых действий.
- Системное и внутриприложенное снижение движения отключает лишние анимации; клавиатура скрывается без зависания и потери черновика.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentRowView.swift); [nexus-chat-swift/Sources/NexusFeed/FeedGlassModePicker.swift](../nexus-chat-swift/Sources/NexusFeed/FeedGlassModePicker.swift); [nexus-chat-swift/Sources/NexusFeed/FeedMediaViewerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedMediaViewerView.swift).

### FEED-054 — Серверная лента и публичные ссылки

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: новый серверный адаптер и контракты; сохранить интерфейс репозитория и локальный режим.

**Приёмка:**

- До появления адаптера отсутствие сервера явно отражается статусом; локальные account-scoped ссылки не обещают открытие на другом устройстве.
- Для включения сети нужны реальные ID/права, пагинация, идемпотентные мутации, загрузка медиа и подтверждённые публичные ссылки.

**Источники:** [nexus-chat-swift/Sources/NexusFeed/FeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/FeedRepository.swift); [nexus-chat-swift/Sources/NexusFeed/FeedForwardPayload.swift](../nexus-chat-swift/Sources/NexusFeed/FeedForwardPayload.swift).

<a id="area-3"></a>

## Чаты

### CHAT-001 — Список локальных демонстрационных чатов и открытие беседы

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: локальный каталог бесед и хранилище; собственный нативный UI списка и навигации

**Приёмка:**

- При автономном запуске видны сохранённые диалоги; открытие «Анна · Демо» и возврат сохраняют выбранную вкладку.
- Сохранить текущие строки списка, аватары, отступы, меню и нативную анимацию перехода; наличие теста в evidence не означает новый прогон.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift:872](../telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift#L872); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift); [telegram-integration/UITests/NexusTelegramSmokeTests.swift:72](../telegram-integration/UITests/NexusTelegramSmokeTests.swift#L72).

### CHAT-002 — История сообщений, группировка пузырей и переход к сообщению

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: сообщения, индексы и курсорная выборка; собственный нативный список пузырей

**Приёмка:**

- История сохраняет порядок, даты, авторов, подписи и визуальную группировку личной беседы, группы и канала.
- Переход к цитируемому сообщению и возврат восстанавливают позицию; большая история подгружается порциями без загрузки всех медиа в память.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatHistoryNode.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatHistoryNode.swift); [telegram-ios/submodules/TelegramUI/Components/Chat/ChatMessageItemView/Sources/ChatMessageItemView.swift](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatMessageItemView/Sources/ChatMessageItemView.swift); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerNavigateToMessage.swift](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerNavigateToMessage.swift).

### CHAT-003 — Закрепление, архив, прочитано/непрочитано и массовый выбор в списке

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: локальные метки и очередь изменений; нативные свайпы, меню и режим выбора

**Приёмка:**

- Проверить одиночный свайп и массовое действие на выбранных беседах, отмену и сохранение результата после перезапуска.
- Локальные отметки отделены от подтверждения сервером; недоступная синхронизация не обозначается как завершённая.

**Источники:** [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:4944](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L4944); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:5369](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L5369); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:6085](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L6085).

### CHAT-004 — Папки и фильтры списка чатов

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: фильтры и сохранённые представления; собственный нативный переключатель папок

**Приёмка:**

- Создание, изменение состава, переименование, порядок и удаление папки не удаляют сами беседы.
- Переключение папок сохраняет выбранный фильтр и позицию; счётчики соответствуют доступной локальной истории.

**Источники:** [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:4006](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L4006); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:4132](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L4132); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:4528](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L4528); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:6279](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L6279).

### CHAT-005 — Совместное использование папки по приглашению

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: приглашения и политика доступа; собственный backend и нативный экран подтверждения

**Приёмка:**

- Создание и открытие ссылки на папку требуют собственного серверного контракта доступа и согласия на присоединение.
- В автономном режиме не выдавать рабочую публичную ссылку и не имитировать вступление.

**Источники:** [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:4198](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L4198); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

### CHAT-006 — Поиск по доступным чатам и сообщениям

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: локальный поисковый индекс; нативные поисковые панели

**Приёмка:**

- Поиск по локальным текстам, людям и текущей беседе открывает точное совпадение; очистка запроса возвращает прежнее состояние.
- Проверить пустой запрос, отсутствие результатов, RU/EN, отмену и независимость поиска Feed от поиска чатов.

**Источники:** [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:4665](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L4665); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:9990](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L9990); [telegram-ios/submodules/TelegramUI/Sources/ChatHistoryNode.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatHistoryNode.swift).

### CHAT-007 — Глобальный поиск пользователей, публичных групп и каналов

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: поиск и разрешение идентификаторов; собственный backend/API

**Приёмка:**

- Удалённые результаты и разрешение имени пользователя приходят только из собственного сервиса, с пагинацией и обработкой удаления/переименования.
- При недоступном сервере локальные результаты остаются полезными, а удалённый раздел не обещает найденные данные.

**Источники:** [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:4689](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L4689); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:9466](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L9466); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:9535](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L9535); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift).

### CHAT-008 — Отправка и получение обычных сообщений, доставка и прочтение

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: message/outbox/sync state machines и хранилище; собственный backend и push adapter

**Приёмка:**

- Два реальных клиента обмениваются сообщениями; повтор запроса и переподключение не создают дубликатов.
- Очередь, ошибка, доставлено и прочитано различаются; offline preview не выдаёт локальную запись за доставку собеседнику.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8977](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8977); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:9046](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L9046); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift:974](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift#L974); [telegram-integration/TESTFLIGHT.md:3](../telegram-integration/TESTFLIGHT.md#L3).

### CHAT-009 — Ответ, цитирование фрагмента и переход к исходному сообщению

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: ссылки на сообщения и цитаты; собственный нативный reply UI

**Приёмка:**

- Ответ на текст и медиа показывает автора и выбранную цитату; отмена ответа не стирает набранный текст.
- Переход открывает исходное сообщение либо понятное состояние «недоступно»; серверная доставка ответа относится к CHAT-008.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageActionOptions.swift:359](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageActionOptions.swift#L359); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageActionOptions.swift:631](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageActionOptions.swift#L631); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerNavigateToMessage.swift](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerNavigateToMessage.swift).

### CHAT-010 — Пересылка обычных сообщений и выбор адресата

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: forward intent и права; собственные transport API и нативный selector

**Приёмка:**

- Выбор одного или нескольких допустимых адресатов сохраняет порядок сообщений и настройки подписи/автора; отмена не отправляет.
- Защита от копирования, права получателя и подтверждение отправки соблюдаются; не путать этот маршрут с локальным Feed forward.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatControllerForwardMessages.swift:18](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerForwardMessages.swift#L18); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageActionOptions.swift:151](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageActionOptions.swift#L151); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageActionOptions.swift:355](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageActionOptions.swift#L355); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift).

### CHAT-011 — Локальная пересылка публикации/комментария Feed в нативный чат

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: account-scoped forward validation и атомарная локальная запись; нативный selector и отображение карточки

**Приёмка:**

- Явное подтверждение создаёт локальную карточку источника, заметку и принадлежащие аккаунту фото/видео/аудио; отмена не пишет сообщения.
- Черновик адресата не изменяется; недоступный источник, чужой аккаунт, запрещённый адресат и secret chat отклоняются; сетевой enqueue не вызывается.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift:9](../telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift#L9); [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift); [telegram-integration/README.md:70](../telegram-integration/README.md#L70); [telegram-integration/UITests/NexusTelegramSmokeTests.swift:113](../telegram-integration/UITests/NexusTelegramSmokeTests.swift#L113); [telegram-integration/UITests/NexusTelegramSmokeTests.swift:475](../telegram-integration/UITests/NexusTelegramSmokeTests.swift#L475).

### CHAT-012 — Возврат из карточки к публикации или точному комментарию Feed

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: собственные локальные deep links и проверка владельца; нативный navigation adapter

**Приёмка:**

- Нажатие ссылки открывает точный источник в том же аккаунте, а Close возвращает в исходный чат.
- Черновик комментария сохраняется; удалённый либо чужой источник открывает состояние недоступности без утечки данных.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:9864](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L9864); [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift); [telegram-integration/README.md:78](../telegram-integration/README.md#L78); [telegram-integration/UITests/NexusTelegramSmokeTests.swift:475](../telegram-integration/UITests/NexusTelegramSmokeTests.swift#L475).

### CHAT-013 — Контекстное меню: выбор, копирование, системная отправка и ссылки

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: capability policy и link model; собственный нативный context menu и share-sheet adapter

**Приёмка:**

- Долгое нажатие открывает действия для конкретного сообщения; выделение части текста, копирование и системная отправка используют фактический контент.
- Copy protection и ephemeral ограничения сохраняются; локальный идентификатор не превращается в вымышленную публичную ссылку.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift:23](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift#L23); [telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift:494](../telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift#L494); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerQuickShare.swift](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerQuickShare.swift).

### CHAT-014 — Редактирование и удаление сообщений

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: message mutations, authorization и sync; собственный нативный editor/confirmation

**Приёмка:**

- Редактирование текста/подписи/разрешённого медиа сохраняет id, метку изменения и историю ответа; отмена возвращает исходное.
- Удаление для себя и для всех различается, проверяет роль/срок и требует реального серверного подтверждения.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift:52](../telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift#L52); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8478](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8478); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8509](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8509); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8437](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8437); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift).

### CHAT-015 — Закреплённые сообщения и навигация по ним

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: pinned-message state и permissions; собственный backend и нативная панель

**Приёмка:**

- Закрепление и снятие учитывают права; переход из панели открывает нужное сообщение без потери позиции.
- При удалении/изменении закреплённого сообщения панель обновляется; offline UI не имитирует серверное закрепление.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:10532](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L10532); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8242](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8242); [telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift).

### CHAT-016 — Реакции на сообщения и список отреагировавших

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: reactions и права; собственный backend; нативные picker/animation adapters

**Приёмка:**

- Добавление, замена и снятие реакции синхронизируют один голос пользователя и корректный счётчик между клиентами.
- Разрешённый набор реакций, платные реакции и недоступный сервер обрабатываются явно; локальный UI не фабрикует чужие реакции.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift:517](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift#L517); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift:626](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift#L626); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift).

### CHAT-017 — Избранное / сообщения самому себе

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: self-conversation и локальное хранилище; собственный native UI

**Приёмка:**

- Чат с собой имеет отдельную историю и черновик; локальное сохранение можно открыть после перезапуска.
- Облачная доступность между устройствами и разделение по источникам принимаются только после интеграции синхронизации.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8181](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8181); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift); [telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift](../telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift).

### CHAT-018 — Сохранение черновика, языка ввода и позиции истории

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: durable compose/interface state по account/chat/thread; нативный lifecycle adapter

**Приёмка:**

- Выход из беседы, переход к источнику Feed и возврат не изменяют текст, reply/edit контекст и выбранный язык ввода.
- После фона/перезапуска восстановить сохранённый черновик и позицию для той же беседы и темы; не переносить их в другой аккаунт.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8145](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8145); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8181](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8181); [telegram-integration/UITests/NexusTelegramSmokeTests.swift:113](../telegram-integration/UITests/NexusTelegramSmokeTests.swift#L113); [telegram-integration/UITests/NexusTelegramSmokeTests.swift:475](../telegram-integration/UITests/NexusTelegramSmokeTests.swift#L475).

### CHAT-019 — Пустая беседа с квадратной карточкой Nexus

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный empty-state UI и локализованная копия

**Приёмка:**

- Сохранить округлённую квадратную карточку с центральными NEXUS и RU/EN приглашением начать беседу, без маскота и пустой области под него.
- При клавиатуре, малой высоте и крупном тексте карточка вмещается; пользовательские/business introductions не подменяются стандартной.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Chat/ChatEmptyNode/Sources/ChatEmptyNode.swift:168](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatEmptyNode/Sources/ChatEmptyNode.swift#L168); [telegram-ios/submodules/TelegramUI/Components/Chat/ChatEmptyNode/Sources/ChatEmptyNode.swift:292](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatEmptyNode/Sources/ChatEmptyNode.swift#L292); [telegram-integration/README.md:131](../telegram-integration/README.md#L131).

### CHAT-020 — Фон, возврат в приложение и память длинной истории

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: bounded history/cache и lifecycle state; собственный iOS lifecycle/UI adapter

**Приёмка:**

- При уходе в фон сохранить draft/scroll и завершить либо приостановить запись согласно состоянию; при возврате не сбрасывать выбранную беседу.
- Прогнать длинную историю и многократное открытие/закрытие: невидимые анимации останавливаются, подписки и медиа освобождаются; текущий аудит не является memory benchmark.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:6857](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L6857); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8181](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8181); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:7017](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L7017); [telegram-ios/submodules/TelegramUI/Sources/ChatHistoryNode.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatHistoryNode.swift).

### CHAT-021 — Настройки уведомлений, звука и mute отдельной беседы

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: per-conversation preferences; собственный notifications/push adapter и backend

**Приёмка:**

- Локальные выбранные mute/sound/preview значения сохраняются и отображаются последовательно в списке и профиле.
- Реальные push и межустройственная синхронизация проверяются отдельно; текущая TestFlight preview не регистрирует APNs.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3121](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3121); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3320](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3320); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3358](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3358); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3378](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3378); [telegram-integration/TESTFLIGHT.md:18](../telegram-integration/TESTFLIGHT.md#L18).

### CHAT-022 — Блокировка, жалоба, удаление и очистка беседы

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: moderation/privacy intents и permissions; собственный backend и native confirmations

**Приёмка:**

- У каждого разрушительного действия есть точная область и подтверждение; отмена сохраняет историю и контакты.
- Блокировка/жалоба/удаление для всех подтверждаются сервером, с понятной ошибкой и без автоматической повторной жалобы.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3479](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3479); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3603](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3603); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8437](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8437); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:9700](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L9700); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerReport.swift](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerReport.swift).

### CHAT-023 — Секретная беседа, ключи и эфемерная история

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: отдельно проверяемая криптография и жизненный цикл ключей; secure-storage и screen-privacy adapters

**Приёмка:**

- Создание защищённой сессии и сравнение ключей требуют отдельно спроектированного протокола; не заявлять защиту по наличию экрана.
- TTL, очистка ключей, блокировка preview/screenshot и отсутствие обычной пересылки проверяются сквозными сценариями на двух устройствах.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3160](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3160); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3654](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3654); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:6876](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L6876); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenViewOnceMediaMessage.swift](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenViewOnceMediaMessage.swift).

### CHAT-024 — Боты, inline-результаты, mini apps и быстрые ответы

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: bot/app contracts и capability boundaries; собственный backend и sandboxed web/platform adapter

**Приёмка:**

- Inline-поиск, кнопки бота, открытие приложения и разрешения используют собственный API и подтверждённую идентичность источника.
- Доступ к контактам, оплатам и внешним ссылкам не наследуется из видимой кнопки; offline preview не имитирует ответ бота.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8516](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8516); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:9309](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L9309); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:930](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L930); [telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextQueries.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextQueries.swift).

### CHAT-025 — Перевод текста и расшифровка речи

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: service contracts и cache; собственный translation/transcription backend либо лицензированный локальный движок

**Приёмка:**

- Перевод и транскрипция показывают действительный результат с языком, ошибкой и отменой запроса.
- Пока сервис не подключён, не выдавать исходный текст/заглушку за перевод и не обещать расшифровку; offline packs интерфейса — отдельная возможность.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift:673](../telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift#L673); [telegram-ios/submodules/TranslateUI/Sources/TranslateScreen.swift](../telegram-ios/submodules/TranslateUI/Sources/TranslateScreen.swift); [telegram-integration/README.md:157](../telegram-integration/README.md#L157).

### CHAT-026 — Изоляция offline preview от реального транспорта

**Сейчас:** `disabled_by_design` — Намеренно отключено.

**Новая реализация:** Rust: mode/capability gate и изолированное хранилище; собственный transport adapter

**Приёмка:**

- Preview никогда не открывает прежний MTProto transport, не посылает push registration и не использует реальные аккаунты для демонстрационных данных.
- Новая реализация различает local-only и connected mode; отсутствие backend остаётся явной границей, а не скрытым успехом.

**Источники:** [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift:8](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift#L8); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift:974](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift#L974); [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift:176](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift#L176); [telegram-integration/TESTFLIGHT.md:3](../telegram-integration/TESTFLIGHT.md#L3); [telegram-integration/tests/check_local_preview_guards.py](../telegram-integration/tests/check_local_preview_guards.py).

### CHAT-027 — Новая личная беседа и выбор контакта

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: conversation identity и локальный каталог; собственный нативный selector и contact/resolver adapter

**Приёмка:**

- Открыть новый диалог через compose/contact selector, найти доступного локального собеседника и вернуться без создания пустых дубликатов.
- Разрешение удалённого пользователя и первая фактическая доставка требуют backend; отмена выбора не изменяет текущий чат или draft.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ComposeController.swift:98](../telegram-ios/submodules/TelegramUI/Sources/ComposeController.swift#L98); [telegram-ios/submodules/TelegramUI/Sources/ComposeController.swift:294](../telegram-ios/submodules/TelegramUI/Sources/ComposeController.swift#L294); [telegram-ios/submodules/TelegramUI/Sources/ComposeController.swift:312](../telegram-ios/submodules/TelegramUI/Sources/ComposeController.swift#L312).

### CHAT-028 — Профиль собеседника и действия с контактом

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: peer/contact model и privacy policy; собственный нативный профиль, Contacts adapter и backend

**Приёмка:**

- Открыть профиль из заголовка, просмотреть доступные данные/общие материалы, добавить или удалить контакт с понятной областью изменения.
- Системная адресная книга и серверный контакт различаются; permission denial, скрытый номер и недоступный профиль не раскрывают отсутствующие данные.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:2917](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L2917); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3388](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3388); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3461](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3461); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4369](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4369).

### CHAT-029 — Индивидуальная тема и обои беседы

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: per-chat appearance preferences; собственный нативный theme/wallpaper renderer и upload adapter

**Приёмка:**

- Предпросмотр темы/обоев сохраняет читаемость текущих пузырей и composer в Light/Dark; отмена не заменяет выбранное оформление.
- Локальная персонализация отделена от серверной установки для обоих собеседников; выбор/сброс не подтверждают удалённое изменение без API.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerThemeManagement.swift:125](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerThemeManagement.swift#L125); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerThemeManagement.swift:218](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerThemeManagement.swift#L218); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerThemeManagement.swift:254](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerThemeManagement.swift#L254).

<a id="area-4"></a>

## Редактор сообщения

### COMPOSER-001 — Компактный многострочный ввод и клавиатура

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Собственный нативный text-input UI; Rust: compose state и validation

**Приёмка:**

- Сохранить текущий внешний вид нативного composer: поле около 40 pt, согласованные 44 pt touch targets, attach/emoji/mic/send, плавный рост строк.
- Проверить RU/EN, emoji, IME, selection, аппаратную клавиатуру, поворот, safe area, Dynamic Type и VoiceOver без потери текста.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerNode.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerNode.swift); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift).

### COMPOSER-002 — Форматирование и бесплатные локальные возможности

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: собственная модель formatted text и feature policy; нативное меню форматирования

**Приёмка:**

- Bold/italic/underline/strike/code/link/quote и поддерживаемое rich content сохраняют диапазоны Unicode и доступны без покупки в собственном local fixture.
- Политика бесплатных базовых функций не выдаёт подписку реальным сторонним аккаунтам и не снимает права адресата или реальные платёжные условия.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatControllerNode.swift:4876](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerNode.swift#L4876); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerNode.swift:4907](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerNode.swift#L4907); [telegram-ios/submodules/AccountContext/Sources/AccountContext.swift:1778](../telegram-ios/submodules/AccountContext/Sources/AccountContext.swift#L1778); [telegram-integration/README.md:131](../telegram-integration/README.md#L131).

### COMPOSER-003 — Emoji, стикеры, GIF и пользовательские emoji

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: entity/catalogue/cache model; нативные keyboard/media pickers и собственный catalogue backend

**Приёмка:**

- Переключение text/emoji/sticker/GIF сохраняет draft; доступные локальные элементы вставляются и корректно отображаются.
- Поиск, загрузка и синхронизация каталога требуют сервиса; не удалять пользовательские стикеры вместе с запрещёнными системными маскотами.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:2299](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L2299); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:2577](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L2577); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerNode.swift:4955](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerNode.swift#L4955); [telegram-ios/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift:4300](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift#L4300).

### COMPOSER-004 — Подсказки упоминаний, hashtags и команд

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: text entities и локальные suggestions; собственный resolver API и native popup

**Приёмка:**

- Выбор локальной подсказки вставляет правильный entity, учитывая курсор и частично введённое слово.
- Удалённые имена/команды не появляются из вымышленных данных; отмена поиска не стирает введённое.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextQueries.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextQueries.swift); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:9466](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L9466); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:9535](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L9535).

### COMPOSER-005 — Панели reply, forward, edit и предпросмотр ссылки

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: compose mode state machine; собственные нативные accessory panels

**Приёмка:**

- Переход между режимами сохраняет текст и точный источник; cancel панели отменяет только соответствующий режим.
- Удалённый источник и недоступное link preview не ломают отправку обычного текста; сетевой preview не маскируется под локально проверенный.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateAccessoryPanels.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateAccessoryPanels.swift); [telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateInputPanels.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateInputPanels.swift); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageActionOptions.swift](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageActionOptions.swift); [telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift:450](../telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift#L450).

### COMPOSER-006 — Долгое нажатие Send, визуальные эффекты и rich preview

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: send intent/effect metadata; собственный нативный preview и animation adapter

**Приёмка:**

- Preview соответствует реально подготовленному тексту/медиа и выбранному эффекту; dismiss не очищает draft.
- В local fixture визуальные эффекты не требуют покупки; применение в удалённом сообщении проверяется только вместе с реальной отправкой.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageDisplaySendMessageOptions.swift:34](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageDisplaySendMessageOptions.swift#L34); [telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift:174](../telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift#L174); [telegram-ios/submodules/AccountContext/Sources/AccountContext.swift:1778](../telegram-ios/submodules/AccountContext/Sources/AccountContext.swift#L1778).

### COMPOSER-007 — Тихая и отложенная отправка

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: scheduled outbox и idempotent delivery; собственный scheduler backend и native date picker

**Приёмка:**

- Дата/часовой пояс, отправка сейчас, изменение и отмена расписания согласуются между клиентами и сервером.
- При отсутствии сервера не обещать фоновую доставку; draft остаётся доступным после закрытия picker.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:10507](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L10507); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:10655](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L10655); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageDisplaySendMessageOptions.swift](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageDisplaySendMessageOptions.swift); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift).

### COMPOSER-008 — Права отправки, slow mode, блокировки и реальные платежи

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: explicit permission/payment capability model; native disabled/confirmation UI и собственный backend

**Приёмка:**

- Недоступные text/photo/video/file/poll действия объясняют конкретное ограничение адресата; slow mode имеет корректный срок.
- Бесплатная локальная персонализация не отменяет permissions, business/Stars/paid-message условия реального аккаунта; платёж не выполняется без явного согласия.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:10477](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L10477); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:174](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L174); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:259](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L259); [telegram-ios/submodules/AccountContext/Sources/AccountContext.swift:1778](../telegram-ios/submodules/AccountContext/Sources/AccountContext.swift#L1778).

### COMPOSER-009 — Rich text: статьи, формулы и расширенный редактор

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: собственный rich document schema; нативный editor/renderer и платформенный formula adapter

**Приёмка:**

- Расширенный текст, формула и вложения возвращаются в исходный composer без потери структуры и Unicode.
- Preview и итоговый payload совпадают; неподдерживаемые элементы дают явную совместимость/ошибку, а не молча исчезают.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:949](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L949); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:1091](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L1091); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:1116](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L1116); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageDisplaySendMessageOptions.swift:27](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageDisplaySendMessageOptions.swift#L27).

### COMPOSER-010 — Вставка фото, GIF, видео и sticker data из буфера

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: attachment validation/ownership; iOS pasteboard adapter и native preview

**Приёмка:**

- Вставка показывает фактическое вложение и допускает отмену; медиа импортируется в собственное account-scoped хранилище.
- Ограничить размер/тип и обработать отказ системного paste permission; чужие файловые пути не принимаются как доверенные.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerPaste.swift:14](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerPaste.swift#L14); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerPaste.swift:57](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerPaste.swift#L57); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerPaste.swift:80](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerPaste.swift#L80); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerPaste.swift:103](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerPaste.swift#L103).

### COMPOSER-011 — Отсутствие AI-кнопок и зарезервированного места

**Сейчас:** `disabled_by_design` — Намеренно отключено.

**Новая реализация:** Собственный нативный UI без AI entry point; Rust compose model без фиктивного AI действия

**Приёмка:**

- В обычном, расширенном, caption и reply composer нет AI-кнопки, скрытой hit area или пустого места под неё.
- Удаление AI не меняет доступность форматирования, сохранение draft и расположение оставшихся действий.

**Источники:** [telegram-integration/README.md:131](../telegram-integration/README.md#L131); [telegram-ios/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerNode.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerNode.swift).

### COMPOSER-012 — Независимые черновики по беседе и теме

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: per-account/chat/thread draft storage; собственный native input adapter

**Приёмка:**

- Текст, reply, selection и вложения одной беседы не переносятся в другую; смена аккаунта изолирует draft.
- Отмена picker/forward и закрытие источника не очищают draft; сохранение при background выполняется атомарно.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8181](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8181); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:9442](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L9442); [telegram-integration/UITests/NexusTelegramSmokeTests.swift:113](../telegram-integration/UITests/NexusTelegramSmokeTests.swift#L113); [telegram-integration/UITests/NexusTelegramSmokeTests.swift:475](../telegram-integration/UITests/NexusTelegramSmokeTests.swift#L475).

<a id="area-5"></a>

## Медиа

### MEDIA-001 — Выбор фото и видео из системной медиатеки

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: attachment metadata/ownership; Photos adapter и собственный native media picker

**Приёмка:**

- Выбрать одно/несколько фото и видео, получить limited Photos access, отменить и вернуться с тем же draft.
- Порядок, ориентация, подпись и реальные media permissions сохраняются; выбор не означает удалённую отправку.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:453](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L453); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:1578](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L1578).

### MEDIA-002 — Камера: фото и видео

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Собственный AVFoundation/camera adapter; Rust: recording/attachment state

**Приёмка:**

- Разрешить/запретить камеру, сменить камеру, снять/переснять материал и подтвердить только выбранный результат.
- Запись корректно завершается при фоне/прерывании; камера не включается при простом открытии беседы.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:2013](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L2013); [telegram-ios/submodules/TelegramUI/Components/CameraScreen/Sources/CameraScreen.swift](../telegram-ios/submodules/TelegramUI/Components/CameraScreen/Sources/CameraScreen.swift); [telegram-integration/TESTFLIGHT.md:21](../telegram-integration/TESTFLIGHT.md#L21).

### MEDIA-003 — Редактирование медиа: crop, поворот, подпись, рисунок и стикеры

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: edit recipe и attachment metadata; собственные native/GPU/media-export adapters

**Приёмка:**

- Crop/rotate/mirror/drawing/caption и undo/redo дают соответствующий preview и экспорт; отмена сохраняет исходник.
- Сохранить оригинал и метаданные отдельно; экспорт больших изображений/видео ограничивает память и допускает отмену.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/MediaEditorScreen/Sources/MediaEditorScreen.swift](../telegram-ios/submodules/TelegramUI/Components/MediaEditorScreen/Sources/MediaEditorScreen.swift); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:1994](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L1994); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:2109](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L2109).

### MEDIA-004 — Файлы, системный document picker и сканирование в PDF

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: file metadata/limits; document picker, VisionKit и local-copy adapters

**Приёмка:**

- Выбор локального файла или скан нескольких страниц создаёт доступный preview/PDF с правильным именем и порядком страниц.
- Security-scoped доступ закрывается после импорта; недоступный iCloud-файл, отказ камеры и превышение размера не теряют draft.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:1426](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L1426); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:1436](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L1436); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenDocumentScanner.swift:14](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenDocumentScanner.swift#L14).

### MEDIA-005 — Музыка и аудиофайлы как вложения

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: audio attachment model; собственный AVFoundation/file adapter

**Приёмка:**

- Аудиофайл импортируется с реальным MIME/длительностью; play/pause/seek работают для полного локального ресурса.
- Системная библиотека и DRM/недоступный файл не обходятся; отправка файла требует CHAT-008.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:530](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L530); [telegram-ios/submodules/TelegramUI/Sources/MediaManager.swift:484](../telegram-ios/submodules/TelegramUI/Sources/MediaManager.swift#L484); [telegram-ios/submodules/Postbox/Sources/MediaBox.swift](../telegram-ios/submodules/Postbox/Sources/MediaBox.swift).

### MEDIA-006 — Запись голосового сообщения с preview, паузой и обрезкой

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: recording state machine и owned media; собственный AVAudioSession/encoder adapter

**Приёмка:**

- Удержание/lock, pause/resume, прослушивание, trim, discard и send используют один согласованный draft записи.
- Отказ микрофона, interruption, background и закрытие экрана не оставляют активную скрытую запись; send не выдаёт локальный файл за доставку.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift:124](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift#L124); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift:460](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift#L460); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift:675](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift#L675).

### MEDIA-007 — Круглые видеосообщения

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: recording/attachment state; собственный camera/audio/codec adapter и круглый native preview

**Приёмка:**

- Переключение voice/video, запись, cancel, preview и отправка сохраняют правильные длительность/ориентацию.
- Проверить permissions, interruption и ограничения адресата; реальную удалённую доставку принимать только вместе с CHAT-008.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift:148](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift#L148); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift:685](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift#L685).

### MEDIA-008 — Фотогалерея: открытие, zoom, перелистывание и закрытие

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: gallery selection и bounded cache; собственный native image/gesture adapter

**Приёмка:**

- Открыть принадлежащее аккаунту локальное фото, pinch/double-tap zoom, перейти к соседнему и закрыть в исходную позицию истории.
- Защищённые/удалённые ресурсы обрабатываются явно; галерея не декодирует одновременно весь альбом в полном разрешении.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/OpenChatMessage.swift:32](../telegram-ios/submodules/TelegramUI/Sources/OpenChatMessage.swift#L32); [telegram-ios/submodules/GalleryUI/Sources/GalleryController.swift:1512](../telegram-ios/submodules/GalleryUI/Sources/GalleryController.swift#L1512); [telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift:30](../telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift#L30).

### MEDIA-009 — Видео: playback, seek, скорость, качество и picture-in-picture

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: playback/cache state; собственные AVPlayer/PiP/codec adapters

**Приёмка:**

- Локальное видео запускается, останавливается, перематывается и закрывается без потери состояния; PiP возвращает в правильное сообщение.
- Сетевой streaming/quality не объявляется доступным offline; audio session и память освобождаются при окончательном закрытии.

**Источники:** [telegram-ios/submodules/GalleryUI/Sources/GalleryController.swift:1981](../telegram-ios/submodules/GalleryUI/Sources/GalleryController.swift#L1981); [telegram-ios/submodules/GalleryUI/Sources/GalleryController.swift:1991](../telegram-ios/submodules/GalleryUI/Sources/GalleryController.swift#L1991); [telegram-ios/submodules/GalleryUI/Sources/GalleryController.swift:2064](../telegram-ios/submodules/GalleryUI/Sources/GalleryController.swift#L2064); [telegram-ios/submodules/TelegramUI/Sources/OpenChatMessage.swift:374](../telegram-ios/submodules/TelegramUI/Sources/OpenChatMessage.swift#L374).

### MEDIA-010 — Голосовые/музыка: playlist и управление с системного плеера

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: playlist/playback state; собственные AVAudioSession/NowPlaying adapters

**Приёмка:**

- Play/pause/seek/следующий элемент и системные remote controls управляют текущим локальным ресурсом, а не другой беседой.
- Проверить headphones/interruption/background и возврат в приложение; download и серверные play-count/read states не фабрикуются.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/MediaManager.swift:484](../telegram-ios/submodules/TelegramUI/Sources/MediaManager.swift#L484); [telegram-ios/submodules/TelegramUI/Sources/MediaManager.swift:587](../telegram-ios/submodules/TelegramUI/Sources/MediaManager.swift#L587); [telegram-ios/submodules/TelegramUI/Sources/MediaManager.swift:657](../telegram-ios/submodules/TelegramUI/Sources/MediaManager.swift#L657); [telegram-ios/submodules/TelegramUI/Sources/SharedMediaPlayer.swift](../telegram-ios/submodules/TelegramUI/Sources/SharedMediaPlayer.swift).

### MEDIA-011 — Сохранение и системный share медиа

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: export capability и ownership checks; собственные system share/Photos adapters

**Приёмка:**

- Экспорт передаёт реальные принадлежащие аккаунту байты и корректный MIME/имя; отмена системного share не удаляет источник.
- Учитывать copy protection, ephemeral media, Photos permission и отсутствие полного файла; не экспортировать чужой private path.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/OpenChatMessage.swift](../telegram-ios/submodules/TelegramUI/Sources/OpenChatMessage.swift); [telegram-ios/submodules/GalleryUI/Sources/GalleryController.swift](../telegram-ios/submodules/GalleryUI/Sources/GalleryController.swift); [telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift).

### MEDIA-012 — Медиакэш, загрузка, отмена и очистка

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: account-scoped blob store, integrity, quotas и eviction; собственный downloader adapter

**Приёмка:**

- Локально завершённый ресурс доступен offline; неполный не отображается как готовый, повтор загрузки не создаёт дубликаты.
- Очистка освобождает кэш, не уничтожая пользовательский оригинал/draft; проверять квоты, отмену и восстановление после нехватки места.

**Источники:** [telegram-ios/submodules/Postbox/Sources/MediaBox.swift:520](../telegram-ios/submodules/Postbox/Sources/MediaBox.swift#L520); [telegram-ios/submodules/Postbox/Sources/MediaBox.swift:903](../telegram-ios/submodules/Postbox/Sources/MediaBox.swift#L903); [telegram-ios/submodules/Postbox/Sources/MediaBox.swift:1770](../telegram-ios/submodules/Postbox/Sources/MediaBox.swift#L1770).

### MEDIA-013 — Общие фото, видео, файлы, музыка и ссылки в профиле беседы

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: media/link indexes и paginated queries; собственные native profile panes

**Приёмка:**

- Каждая вкладка показывает только соответствующие сообщения выбранной беседы; нажатие открывает ресурс и точный контекст.
- Фильтры, сортировка и пагинация корректны после удаления/импорта; пустые состояния не содержат маскотов.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/PeerInfoVisualMediaPaneNode.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/PeerInfoVisualMediaPaneNode.swift); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/Panes/PeerInfoListPaneNode.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/Panes/PeerInfoListPaneNode.swift); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift).

### MEDIA-014 — Отправка контакта и геопозиции, live location

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: contact/location messages; собственные Contacts/CoreLocation adapters и location backend

**Приёмка:**

- Выбор контакта/координат показывает точный payload и требует явного подтверждения; можно отказаться от permissions.
- Live location требует собственного сервера, времени действия, stop и фоновой политики; offline не показывает вымышленное обновление адресату.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:580](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L580); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:640](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L640); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:1798](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L1798); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:1843](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L1843); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift).

### MEDIA-015 — Нативные опросы и викторины в сообщениях

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: poll domain, voting и permissions; собственный backend и native poll UI

**Приёмка:**

- Вопрос, варианты, quiz/correct answer, сроки и разрешённые настройки валидируются; голос/отмена/закрытие синхронизируются между клиентами.
- Не путать native poll с работающим локальным Feed poll; отсутствие сервера не создаёт чужие голоса или итоговые результаты.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:2197](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L2197); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenPollContextMenu.swift:26](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenPollContextMenu.swift#L26); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift).

### MEDIA-016 — Нативные списки задач в сообщениях

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: task-list domain и collaborative sync; собственный native checklist UI

**Приёмка:**

- Создание/добавление/редактирование/отметка задач сохраняют авторство и права участника; конфликт обновлений разрешается предсказуемо.
- Маршрут присутствует в исходниках, но local end-to-end не подтверждён; server/premium условия не обходятся чужой подпиской.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:2271](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L2271); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:2317](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L2317); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenTodoContextMenu.swift:25](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenTodoContextMenu.swift#L25).

### MEDIA-017 — Просмотр один раз, таймер медиа и защита от копирования

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: ephemeral-resource lifecycle и authorization; собственный secure media/native privacy adapter

**Приёмка:**

- Эфемерный ресурс открывается по разрешённому сценарию, истекает и очищает локальный доступ после просмотра/TTL.
- Повторный запуск, пересылка, export и screen capture не обходят политику; отдельная серверная/криптографическая проверка обязательна.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenViewOnceMediaMessage.swift](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenViewOnceMediaMessage.swift); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:10707](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L10707); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift:167](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift#L167); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift:334](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift#L334).

### MEDIA-018 — Платные медиа, подарки и коммерческие вложения

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: entitlements/payment domain; собственный backend и platform payment adapter

**Приёмка:**

- Коммерческое действие показывает действительную цену/получателя и требует подтверждённого платежа до предоставления доступа.
- В preview нет StoreKit покупки и выдуманного владения; бесплатные локальные UI возможности не дают платный чужой контент.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:352](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L352); [telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift:863](../telegram-ios/submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift#L863); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageDisplaySendMessageOptions.swift:112](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatMessageDisplaySendMessageOptions.swift#L112); [telegram-integration/TESTFLIGHT.md:18](../telegram-integration/TESTFLIGHT.md#L18).

<a id="area-6"></a>

## Группы

### GROUP-001 — Открытие группового чата и отображение участников

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: group conversation model и local fixtures; собственный native group chat UI

**Приёмка:**

- Открыть настоящую локальную/серверную сущность группы и проверить авторов, участников, права и навигацию с сохранением draft.
- Текущий «Команда Nexus · Демо» создаётся как TelegramUser, а не TelegramGroup/групповой канал; этот fixture не доказывает паритет группового чата.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift:872](../telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift#L872); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/Panes/PeerInfoMembersPane.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/Panes/PeerInfoMembersPane.swift).

### GROUP-002 — Создание группы и выбор участников

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: group creation и membership; собственный backend и native contact selector

**Приёмка:**

- Выбрать участников, имя и аватар, подтвердить создание и получить один серверный group id при повторе запроса.
- Отмена не создаёт группу; недоступный сервер/недостаточные права не завершаются фиктивным успехом.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ComposeController.swift:138](../telegram-ios/submodules/TelegramUI/Sources/ComposeController.swift#L138); [telegram-ios/submodules/TelegramUI/Sources/CreateGroupController.swift:541](../telegram-ios/submodules/TelegramUI/Sources/CreateGroupController.swift#L541); [telegram-ios/submodules/TelegramUI/Sources/CreateGroupController.swift:700](../telegram-ios/submodules/TelegramUI/Sources/CreateGroupController.swift#L700).

### GROUP-003 — Профиль группы: имя, описание и изображение

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: group profile/permissions; собственный backend и native editing UI

**Приёмка:**

- Уполномоченный участник меняет имя/описание/аватар; все клиенты видят подтверждённое значение.
- Пустое/слишком длинное значение, failed upload и отсутствие роли сохраняют исходные данные и дают понятный отказ.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:1930](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L1930); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:1938](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L1938); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:2705](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L2705); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4649](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4649).

### GROUP-004 — Участники, администраторы, приглашение и исключение

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: membership/roles policy; собственный backend и native member screens

**Приёмка:**

- Добавление, удаление, назначение/снятие администратора и ограничения работают в пределах прав текущего участника.
- Отображать реальные роли и результат сервера; повтор действия и изменение роли во время запроса не повышают полномочия.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4282](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4282); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4376](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4376); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4663](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4663); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/Panes/PeerInfoMembersPane.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/Panes/PeerInfoMembersPane.swift).

### GROUP-005 — Разрешения группы, slow mode и видимость истории

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: group permission matrix и backend enforcement; собственный native settings UI

**Приёмка:**

- Настройки отправки текстов/медиа, ограничения участников, slow mode и история для новых членов применяются одинаково у всех клиентов.
- Нельзя обходить запрещённую операцию через альтернативный composer или пересылку; ошибки не сбрасывают остальные настройки.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4329](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4329); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4302](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4302); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:10477](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L10477).

### GROUP-006 — Пригласительные ссылки и запросы на вступление

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: invite/join-request state; собственный backend и native review UI

**Приёмка:**

- Создать, скопировать, отозвать ссылку; принять/отклонить конкретный join request с актуальным сроком и лимитом.
- Открытие отозванной/истёкшей ссылки и повторное принятие не создают участие; offline не выпускает рабочие ссылки.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4065](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4065); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4282](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4282).

### GROUP-007 — Темы форума и навигация по веткам

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: thread model и permissions; собственный backend и native topic lists

**Приёмка:**

- Создать/переименовать/закрыть/закрепить разрешённую тему, открыть её историю и сохранить отдельный draft/scroll.
- Удаление, права администратора и unread по темам синхронизируются; обычная группа не получает темы без подтверждения изменения типа.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4219](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4219); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4227](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4227); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:5787](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L5787); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:5874](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L5874); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:5878](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L5878); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:5882](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L5882).

### GROUP-008 — Автоудаление и очистка истории группы

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: retention policy и server-coordinated deletion; native timer/confirmation UI

**Приёмка:**

- Выбранный TTL влияет только на определённую политикой область и сохраняется после перезапуска; участникам виден срок.
- Очистка/TTL учитывают права и серверный clock, не удаляют чужую историю по ошибке и не обещают удаление при offline.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3092](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3092); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3140](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3140); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4320](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4320); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:10772](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L10772).

### GROUP-009 — Выход, удаление группы и общая модерация

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: membership lifecycle и moderation; собственный backend и native confirmations

**Приёмка:**

- Выход участника отличается от удаления владельцем; подтверждение называет точную группу и последствия.
- Отмена сохраняет участие, повторный запрос идемпотентен; жалобы/блокировки/админские действия требуют собственного сервиса.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4532](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4532); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4577](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4577); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4629](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4629); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3603](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3603).

### GROUP-010 — Статистика, boosts и дополнительные серверные настройки

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: group capability/statistics contracts; собственный backend и native conditional screens

**Приёмка:**

- Счётчики статистики, boost-права и доступные реакции основаны на серверных данных и роли пользователя.
- Наличие исходного экрана не означает готовность в Nexus; offline не подставляет вымышленные показатели или оплаты.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3551](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3551); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3570](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3570); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4173](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4173).

<a id="area-7"></a>

## Каналы

### CHANNEL-001 — Официальный локальный демонстрационный канал Nexus

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: account-scoped channel fixture; собственный native channel UI

**Приёмка:**

- Локальный канал содержит собственную приветственную публикацию и доступную демоисторию; повторный запуск не дублирует их.
- Сохранить маркировку демонстрационного происхождения; verified UI у fixture не является серверной верификацией реального канала.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift:174](../telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift#L174); [telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift:192](../telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift#L192).

### CHANNEL-002 — Создание публичного/частного канала

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: channel creation/naming; собственный backend и native creation flow

**Приёмка:**

- Создание канала с названием/описанием и выбором видимости возвращает действительный id и права владельца.
- Занятое имя, отмена, отсутствие сети и повтор запроса не создают несколько каналов либо ложный успех.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ComposeController.swift:240](../telegram-ios/submodules/TelegramUI/Sources/ComposeController.swift#L240); [telegram-ios/submodules/TelegramUI/Sources/CreateChannelController.swift:355](../telegram-ios/submodules/TelegramUI/Sources/CreateChannelController.swift#L355); [telegram-ios/submodules/TelegramUI/Sources/CreateChannelController.swift:443](../telegram-ios/submodules/TelegramUI/Sources/CreateChannelController.swift#L443).

### CHANNEL-003 — Публикации, редактирование и запланированные посты

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: channel posting/outbox/permissions; собственный backend и native composer

**Приёмка:**

- Администратор с правом post/edit публикует текст/альбом/опрос, изменяет или удаляет его и управляет расписанием.
- Подписчик не получает редактор отправки без права; просмотры и доставка публикации не фабрикуются offline.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:8977](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L8977); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:10507](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L10507); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:10655](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L10655); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:1988](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L1988).

### CHANNEL-004 — Подписка, отписка и уведомления канала

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: subscription/membership; собственный backend и notifications adapter

**Приёмка:**

- Вступление/выход и mute синхронизируют членство и список бесед; закрытый канал требует действительного приглашения.
- Offline browsing локальной истории не подразумевает подписку на сервере или работающие push.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4577](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4577); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3121](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3121); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift).

### CHANNEL-005 — Профиль, публичная ссылка, администраторы и права

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: channel profile/roles/link policy; собственный backend и native profile screens

**Приёмка:**

- Имя, описание, username, изображение и роли обновляются только авторизованным пользователем и отражаются на другом клиенте.
- Публичная ссылка разрешается собственным сервисом; запрет forwarding/copy и права публикации применяются не только в UI.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:1988](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L1988); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:1996](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L1996); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3804](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3804); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4282](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4282); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4329](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4329).

### CHANNEL-006 — Связанная группа обсуждений и комментарии к посту

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: channel-thread linkage и permissions; собственный backend и native thread UI

**Приёмка:**

- Связать разрешённую группу, открыть комментарии конкретной публикации и вернуться к ней с сохранённым draft.
- Членство, ограничения и id ветки проверяются сервером; native channel comments не следует считать реализованными локальными Feed comments.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4069](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4069); [telegram-ios/submodules/TelegramUI/Sources/ChatController.swift:11096](../telegram-ios/submodules/TelegramUI/Sources/ChatController.swift#L11096); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerNavigateToMessage.swift](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerNavigateToMessage.swift).

### CHANNEL-007 — Просмотры, статистика и разрешённые реакции

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: analytics/reaction contracts; собственный backend и native presentation

**Приёмка:**

- Просмотры/реакции/статистика соответствуют реальным данным с доступом по роли и без двойного учёта повторов.
- В preview отсутствие статистики не заменяется декоративными числами; анимация реакции сама по себе не подтверждает голос.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3551](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3551); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4173](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4173); [telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift:517](../telegram-ios/submodules/TelegramUI/Sources/Chat/ChatControllerOpenMessageContextMenu.swift#L517).

### CHANNEL-008 — Доходы, Stars, предложения публикаций и коммерческие настройки

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: коммерческие права и транзакционная модель; собственный backend/payment adapter

**Приёмка:**

- Денежные балансы, оплаченные предложения и действия имеют отдельный серверный/payment контракт и подтверждённые права.
- Offline preview не покупает, не выводит средства и не создаёт владение; видимые upstream маршруты не считаются работающим Nexus бизнесом.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4140](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4140); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4157](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4157); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4166](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4166); [telegram-integration/TESTFLIGHT.md:18](../telegram-integration/TESTFLIGHT.md#L18).

### CHANNEL-009 — Истории от имени канала и права публикации

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: channel-story authorization; собственный stories backend и native editor

**Приёмка:**

- Публикация/редактирование/удаление от имени канала проверяет отдельные story rights и отображает правильного автора.
- Локальная демоистория канала остаётся fixture; публикация нового содержимого и boost/server eligibility требуют backend.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4769](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4769); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:6019](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L6019); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:7055](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L7055).

<a id="area-8"></a>

## Звонки

### CALL-001 — Вкладка звонков, история и фильтр пропущенных

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: call log storage/query; собственный native call list UI

**Приёмка:**

- Сохранить визуальный вид вкладки, состояния all/missed, пустое состояние без маскота и переход к контакту.
- Записи истории отображают реальные сохранённые события; доступность вкладки не является доказательством состоявшегося звонка.

**Источники:** [telegram-ios/submodules/CallListUI/Sources/CallListController.swift:156](../telegram-ios/submodules/CallListUI/Sources/CallListController.swift#L156); [telegram-ios/submodules/CallListUI/Sources/CallListController.swift:347](../telegram-ios/submodules/CallListUI/Sources/CallListController.swift#L347); [telegram-integration/UITests/NexusTelegramSmokeTests.swift:32](../telegram-integration/UITests/NexusTelegramSmokeTests.swift#L32).

### CALL-002 — Исходящий личный аудио- и видеозвонок

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: call signaling/state; собственный backend и media/WebRTC/audio-video adapters

**Приёмка:**

- Два клиента проходят outgoing/ringing/connected/ended; cancel, busy, timeout и отказ показываются точно.
- Без backend не запускать фиктивный connected state; отдельно требуются signaling, media transport, NAT traversal и авторизация.

**Источники:** [telegram-ios/submodules/CallListUI/Sources/CallListController.swift:719](../telegram-ios/submodules/CallListUI/Sources/CallListController.swift#L719); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift:430](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift#L430); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift:580](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift#L580); [telegram-integration/TESTFLIGHT.md:3](../telegram-integration/TESTFLIGHT.md#L3).

### CALL-003 — Входящий звонок, ответ, отклонение и системный экран

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: incoming call lifecycle; собственные CallKit/PushKit adapters и signaling backend

**Приёмка:**

- Входящий вызов достоверно доставляется на активное/фоновое устройство, принимается или отклоняется один раз и согласуется на двух сторонах.
- CallKit/PushKit интеграция и entitlement проверяются отдельно; текущий offline TestFlight не регистрирует входящие VoIP push.

**Источники:** [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift:319](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift#L319); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift:1438](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift#L1438); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift:1515](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift#L1515); [telegram-integration/TESTFLIGHT.md:18](../telegram-integration/TESTFLIGHT.md#L18).

### CALL-004 — Управление активным звонком: mute, маршрут, камера

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: call control model; собственные AVAudioSession/camera/media adapters

**Приёмка:**

- Mute, speaker/headset, video on/off, pause и смена камеры меняют действительные аудио/видеопотоки.
- Проверить permission denial, Bluetooth, interruption, background и hang up без оставшейся активной камеры/микрофона.

**Источники:** [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift:1546](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift#L1546); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift:1566](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift#L1566); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift:1607](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift#L1607); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift:1733](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift#L1733); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift:1864](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCall.swift#L1864).

### CALL-005 — Групповые аудио- и видеозвонки

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: conference state/permissions; собственный signaling backend и group media adapter

**Приёмка:**

- Создание/вход/приглашение/выход с несколькими участниками синхронизируют список, активного говорящего и завершение.
- Роли ведущего и права приглашения проверяются backend; локальный список не заменяет многопользовательский media session.

**Источники:** [telegram-ios/submodules/CallListUI/Sources/CallListController.swift:239](../telegram-ios/submodules/CallListUI/Sources/CallListController.swift#L239); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift:973](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift#L973); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift:3045](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift#L3045); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift:3765](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift#L3765).

### CALL-006 — Групповые права: поднятая рука, mute участников и запись

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: conference moderation/recording policy; собственный backend и recording adapter

**Приёмка:**

- Raise/lower hand, запрет речи и запись доступны правильной роли и видимы участникам с действительными состояниями.
- Запись требует явного уведомления/разрешения и реального артефакта; не показывать запись, если поток не записывается.

**Источники:** [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift:3196](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift#L3196); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift:3625](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift#L3625); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift:3663](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift#L3663); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift:4002](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift#L4002).

### CALL-007 — Запланированные звонки и приглашение по ссылке

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: scheduled call/invite domain; собственный backend и native schedule/join UI

**Приёмка:**

- Расписание и invite link приводят в конкретную разрешённую сессию с корректным временем, отменой и истечением.
- Offline не создаёт действительную ссылку или напоминание о несуществующей серверной сессии.

**Источники:** [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift:923](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift#L923); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift:1139](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationCallManager.swift#L1139).

### CALL-008 — Демонстрация экрана

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: screen-share session state; собственный ReplayKit/broadcast adapter и media backend

**Приёмка:**

- Системное согласие запускает фактическую трансляцию выбранного экрана, остановка и disconnect прекращают захват.
- Нужен собственный ReplayKit/extension deployment и media route; offline TestFlight без extensions не считать рабочей демонстрацией.

**Источники:** [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift:3441](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift#L3441); [telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift:3472](../telegram-ios/submodules/TelegramCallsUI/Sources/PresentationGroupCall.swift#L3472); [telegram-integration/TESTFLIGHT.md:18](../telegram-integration/TESTFLIGHT.md#L18).

### CALL-009 — Редактирование/очистка истории и повторный набор

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: call log mutations; собственный native list actions и call adapter

**Приёмка:**

- Выбор и очистка затрагивают только указанную историю с подтверждением; отмена сохраняет записи.
- Повторный набор обращается к правильному собеседнику/типу вызова; удаление истории не завершает чужую активную сессию.

**Источники:** [telegram-ios/submodules/CallListUI/Sources/CallListController.swift:476](../telegram-ios/submodules/CallListUI/Sources/CallListController.swift#L476); [telegram-ios/submodules/CallListUI/Sources/CallListController.swift:666](../telegram-ios/submodules/CallListUI/Sources/CallListController.swift#L666); [telegram-ios/submodules/CallListUI/Sources/CallListController.swift:702](../telegram-ios/submodules/CallListUI/Sources/CallListController.swift#L702); [telegram-ios/submodules/CallListUI/Sources/CallListController.swift:719](../telegram-ios/submodules/CallListUI/Sources/CallListController.swift#L719).

<a id="area-9"></a>

## Истории

### STORY-001 — Две собственные локальные демонстрационные истории

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: local story fixture/resource ownership; собственный native story UI

**Приёмка:**

- Истории Анны и официального демоканала открываются из локальных ресурсов без сети и без замены уже существующего содержимого.
- После повторного запуска нет дубликатов; демо не изображает реальную публикацию или аудиторию.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift:150](../telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift#L150); [telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift:174](../telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift#L174); [telegram-integration/README.md:148](../telegram-integration/README.md#L148).

### STORY-002 — Просмотр, перелистывание, пауза и закрытие

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: story playback state; собственный native gesture/timer/media adapter

**Приёмка:**

- Tap/swipe/long press/close управляют текущей историей и возвращают в правильный экран без смены вкладки.
- Проверить autoplay progression, звук, keyboard shortcuts, safe area, VoiceOver и Reduce Motion; удалённый media resource не заменять фиктивным.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift:835](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift#L835); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift:921](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift#L921); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift:942](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift#L942); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift:1197](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift#L1197); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift:2264](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift#L2264).

### STORY-003 — Создание и редактирование фото- или видеоистории

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: story/edit/upload domain; собственный media editor adapter и stories backend

**Приёмка:**

- Camera/library, crop/drawing/text/sticker/music/cover и draft сохраняют исходники; cancel не публикует.
- Публикация/обновление требует реального upload и server id; созданный локально preview не становится успешно опубликованной историей.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:4769](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L4769); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:5730](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L5730); [telegram-ios/submodules/TelegramUI/Components/MediaEditorScreen/Sources/MediaEditorScreen.swift](../telegram-ios/submodules/TelegramUI/Components/MediaEditorScreen/Sources/MediaEditorScreen.swift).

### STORY-004 — Аудитория, срок действия и privacy истории

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: story audience/expiration policy; собственный backend и native privacy selector

**Приёмка:**

- Выбор аудитории, включений/исключений и срока ограничивает фактическое чтение на других аккаунтах.
- Изменение privacy проверяется backend; локальный переключатель без enforce не называется защитой доступа.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:5376](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L5376); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:5424](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L5424); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:5468](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L5468).

### STORY-005 — Ответ на историю текстом, стикером, медиа или голосом

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: story reply intent/drafts; собственный messaging backend и native reply composer

**Приёмка:**

- Ответ сохраняет связь с конкретной историей и автором; draft, reply media и cancel изолированы между историями.
- Доставка и paid-message ограничения используют реальные chat API; offline не очищает draft после фиктивного успеха.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:675](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L675); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:886](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L886); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:1084](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L1084); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:1666](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L1666).

### STORY-006 — Реакции, лайк и взаимодействия с областями истории

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: story reactions/actions; собственный backend и native hit-target/animation UI

**Приёмка:**

- Лайк/реакция и media-area action привязаны к нужной истории, синхронизируются и допускают корректную отмену.
- Счётчики/платные реакции и действия внешних областей не подделываются; соблюдаются права и подтверждение перехода.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:6190](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L6190); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:3618](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L3618); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:3791](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L3791).

### STORY-007 — Просмотры и список зрителей

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: story view receipts/query policy; собственный backend и native viewer list

**Приёмка:**

- Владелец получает реальные просмотры/реакции с допустимой политикой доступа и пагинацией.
- В offline preview список не заполняется выдуманными людьми; screen presence не является доказательством серверного просмотра.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetViewListComponent.swift](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetViewListComponent.swift); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift); [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift).

### STORY-008 — Архив, сохранение в профиль и удаление

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: story lifecycle/archive storage; собственный backend и native profile/archive panes

**Приёмка:**

- Архив/профиль/удаление отражают собственную историю и права; подтверждение удаления не затрагивает соседние истории.
- Срок жизни, закрепление и удаление согласованы с сервером; локальные fixture-ресурсы не подтверждают работающий cloud archive.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift:3547](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift#L3547); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/PeerInfoStoryPaneNode.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode/Sources/PeerInfoStoryPaneNode.swift); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:6416](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L6416); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:6783](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L6783).

### STORY-009 — Пересылка, repost, ссылка и сохранение истории

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: share/repost capabilities и provenance; собственный backend и system export adapter

**Приёмка:**

- Разрешённое содержимое пересылается/сохраняется с правильным источником; repost не теряет авторство и контекст.
- Частная/защищённая история не экспортируется обходным путём; public link и repost publication требуют действительного сервера.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:1261](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L1261); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:1621](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L1621); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:5730](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L5730); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:5968](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L5968).

### STORY-010 — Меню автора/чужой истории, жалоба и скрытие

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: story moderation/subscriptions; собственный backend и native contextual menus

**Приёмка:**

- Меню показывает только допустимые edit/delete/report/mute действия для владельца, администратора и зрителя.
- Скрытие подписок сохраняется, жалоба требует явного выбора причины; offline не показывает отправленную жалобу без сервера.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:6000](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L6000); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:6416](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L6416); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift:7117](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerComponent.swift#L7117); [telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift:3403](../telegram-ios/submodules/ChatListUI/Sources/ChatListController.swift#L3403).

### STORY-011 — Stealth, повышенное качество и платные story-действия

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: explicit story capabilities/payment policy; собственный backend и native explanatory UI

**Приёмка:**

- Серверные режимы приватности, качество и платежи доступны только при действительной поддержке/праве, без выдуманной подписки.
- Локальные бесплатные визуальные возможности не обещают серверный stealth, облачное качество или реальный перевод Stars.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:3427](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L3427); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:3547](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L3547); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:3594](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L3594); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift:3901](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift#L3901); [telegram-integration/README.md:157](../telegram-integration/README.md#L157).

### STORY-012 — Фокус, фон и освобождение ресурсов просмотра

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: bounded story preload/cache и lifecycle; собственный native media adapter

**Приёмка:**

- При потере фокуса, появлении другого экрана и фоне приостанавливать требуемые media/timers; возврат сохраняет текущую историю.
- Повторное открытие/закрытие длинной последовательности не оставляет звук, listeners и декодированные кадры; нужен отдельный memory/runtime прогон.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift:1135](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift#L1135); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift:1508](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift#L1508); [telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift:2284](../telegram-ios/submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryContainerScreen.swift#L2284); [telegram-ios/submodules/Postbox/Sources/MediaBox.swift](../telegram-ios/submodules/Postbox/Sources/MediaBox.swift).

<a id="area-10"></a>

## Авторизация

### AUTH-001 — Приветствие, вход и регистрация по email

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: состояние авторизации и сетевой контракт; платформенный Keychain и собственный нативный UI.

**Приёмка:**

- Собственный экран сохраняет текущую типографику, иллюстративные элементы, порядок шагов и переключение вход/регистрация.
- Переход назад и повторный вход в форму не смешивают режимы; наличие исходника не считается доступным live-сценарием beta.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/NexusAuthView.swift](../nexus-chat-swift/Sources/NexusAuth/NexusAuthView.swift); [nexus-chat-swift/Sources/NexusAuth/AuthOnboardingViews.swift](../nexus-chat-swift/Sources/NexusAuth/AuthOnboardingViews.swift); [nexus-chat-swift/Sources/NexusAuth/AuthOnboardingPresentation.swift](../nexus-chat-swift/Sources/NexusAuth/AuthOnboardingPresentation.swift).

### AUTH-002 — Нормализация email и код подтверждения

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: состояние авторизации и сетевой контракт; платформенный Keychain и собственный нативный UI.

**Приёмка:**

- Email нормализуется и валидируется до запроса; допустимый код обрабатывается без потери ведущих нулей.
- Некорректные значения дают локальную понятную ошибку, не запускают запрос и не очищают соседние поля.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/AuthValidation.swift](../nexus-chat-swift/Sources/NexusAuth/AuthValidation.swift); [nexus-chat-swift/Sources/NexusAuth/AuthStore.swift](../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift).

### AUTH-003 — Запрос OTP и повторная отправка

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: состояние авторизации и сетевой контракт; платформенный Keychain и собственный нативный UI.

**Приёмка:**

- Запрос использует выбранный режим и серверный контракт; успех показывает состояние отправленного кода.
- Серверный cooldown и ограничение повторов не обходятся быстрыми нажатиями, сменой экрана или конкурентными задачами.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/AuthStore.swift](../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift); [nexus-chat-swift/Sources/NexusAuth/AuthRemoteAPI.swift](../nexus-chat-swift/Sources/NexusAuth/AuthRemoteAPI.swift).

### AUTH-004 — Подтверждение кода и состояния ошибок

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: состояние авторизации и сетевой контракт; платформенный Keychain и собственный нативный UI.

**Приёмка:**

- Неверный/истёкший код, отсутствующий аккаунт, занятый email, блокировка и временный сбой различимы.
- Успешный OTP переводит только в подтверждённое сервером состояние; ошибка не даёт доступ к чужому или demo-аккаунту.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/AuthRemoteAPI.swift](../nexus-chat-swift/Sources/NexusAuth/AuthRemoteAPI.swift); [nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift](../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift); [nexus-chat-swift/Sources/NexusAuth/AuthUserMessage.swift](../nexus-chat-swift/Sources/NexusAuth/AuthUserMessage.swift).

### AUTH-005 — Смена email и перезапуск регистрации

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: состояние авторизации и сетевой контракт; платформенный Keychain и собственный нативный UI.

**Приёмка:**

- Возврат к email отменяет прежний challenge; поздний ответ не восстанавливает старый шаг.
- Перезапуск завершает/очищает соответствующий незавершённый сценарий по текущим правилам и сохраняет понятный путь назад.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/AuthStore.swift](../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift); [nexus-chat-swift/Sources/NexusAuth/NexusAuthView.swift](../nexus-chat-swift/Sources/NexusAuth/NexusAuthView.swift); [nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift](../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift).

### AUTH-006 — Имя пользователя и отображаемое имя

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: состояние авторизации и сетевой контракт; платформенный Keychain и собственный нативный UI.

**Приёмка:**

- Новый пользователь заполняет валидные username и displayName; занятое имя не закрывает шаг.
- После подтверждённого профиля отображаются данные этого пользователя, не fixture-профиль.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/AuthValidation.swift](../nexus-chat-swift/Sources/NexusAuth/AuthValidation.swift); [nexus-chat-swift/Sources/NexusAuth/NexusAuthView.swift](../nexus-chat-swift/Sources/NexusAuth/NexusAuthView.swift); [nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift](../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift).

### AUTH-007 — Восстановление профиля после принятого OTP

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: состояние авторизации и сетевой контракт; платформенный Keychain и собственный нативный UI.

**Приёмка:**

- Если сервер принял OTP и credentials сохранены, но загрузка профиля не завершилась, открывается sessionRecovery.
- Повтор запрашивает профиль и не пересылает уже принятый OTP; таймаут не уничтожает рабочую сессию.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/AuthStore.swift](../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift); [nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift](../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift).

### AUTH-008 — Восстановление сохранённой сессии и offline-профиля

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: состояние авторизации и сетевой контракт; платформенный Keychain и собственный нативный UI.

**Приёмка:**

- При запуске различаются signedOut, незавершённый challenge/profile setup, authenticated и допустимый offline-профиль.
- Временная сеть/бизнес-ошибка не очищает credentials; подтверждённая ошибка авторизации приводит к контролируемому выходу.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift](../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift); [nexus-chat-swift/Sources/NexusAuth/AuthStore.swift](../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift).

### AUTH-009 — Безопасное хранение credentials и идентичности устройства

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: модели сессии и операции без раскрытия секретов; платформенный Keychain/идентичность устройства.

**Приёмка:**

- Токены сохраняются через защищённый платформенный адаптер и не попадают в описание UI или логи.
- Идентичность устройства устойчива в разрешённом scope; ошибка безопасного хранилища не объявляется успешной авторизацией.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift](../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift); [nexus-chat-swift/Sources/NexusAuth/DeviceIdentity.swift](../nexus-chat-swift/Sources/NexusAuth/DeviceIdentity.swift).

### AUTH-010 — Выход с барьером сохранения и ошибкой удаления

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: состояние авторизации и сетевой контракт; платформенный Keychain и собственный нативный UI.

**Приёмка:**

- Перед сменой владельца отзываются старые задачи и заканчивается согласованная запись локальных данных.
- Если удалить credentials не удалось, UI сообщает ошибку и не подтверждает ложный успешный выход.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/AuthStore.swift](../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift); [nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift](../nexus-chat-swift/Sources/NexusAuth/AuthRepository.swift).

### AUTH-011 — Отмена конкурентных операций авторизации

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: автомат состояний, cancellation и generation; собственный нативный UI.

**Приёмка:**

- Двойное нажатие не создаёт два активных запроса; отменённый или устаревший ответ не меняет новый шаг.
- Смена challenge/session generation изолирует таймеры, notice и загрузку профиля.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/AuthStore.swift](../nexus-chat-swift/Sources/NexusAuth/AuthStore.swift).

### AUTH-012 — Доступность и локализация авторизации

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Собственный нативный UI и каталог переводов; платформенные text input/OTP autofill.

**Приёмка:**

- RU/EN показывают понятный шаг, подписи, ошибки и состояние занятости; клавиатура не перекрывает основную кнопку.
- VoiceOver читает поля и сообщения, Dynamic Type сохраняет доступ к отправке/назад, Reduce Motion убирает необязательное движение.

**Источники:** [nexus-chat-swift/Sources/NexusAuth/NexusAuthView.swift](../nexus-chat-swift/Sources/NexusAuth/NexusAuthView.swift); [nexus-chat-swift/Sources/NexusAuth/AuthOnboardingPresentation.swift](../nexus-chat-swift/Sources/NexusAuth/AuthOnboardingPresentation.swift); [nexus-chat-swift/Sources/NexusAuth/AuthUserMessage.swift](../nexus-chat-swift/Sources/NexusAuth/AuthUserMessage.swift).

### AUTH-013 — Запрет реального входа в offline TestFlight

**Сейчас:** `disabled_by_design` — Намеренно отключено.

**Новая реализация:** Rust: явная конфигурация режима; собственная платформа сборки и изолированный bootstrap.

**Приёмка:**

- Сборка NEXUS_LOCAL_PREVIEW остаётся локальной независимо от launch arguments и не запускает AuthRemoteAPI.
- Ни fixture-профиль, ни флаг персонализации не считаются подтверждённой учётной записью Nexus.

**Источники:** [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

### AUTH-014 — Шлюз после входа до подключения транспорта

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: собственная сессия, протокол и серверный адаптер; собственный нативный gate UI.

**Приёмка:**

- Успешная Nexus email-сессия не создаёт Telegram/MTProto account и не передаёт токены в старый транспорт.
- Пока независимый серверный адаптер отсутствует, показывается честный экран недоступного транспорта с разрешённым выходом.

**Источники:** [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift); [telegram-ios/NexusBridge/Sources/NexusBridgeViews.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeViews.swift).

### AUTH-015 — Обязательное обновление и отзыв серверной сессии

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: типизированная обработка ответа API; собственный нативный экран обязательного обновления.

**Приёмка:**

- Подтверждённое требование обновления/инвалидация отзывает доступ и текущие операции без показа старого аккаунта.
- В offline preview автоматическая проверка обновлений не активируется.

**Источники:** [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift); [nexus-chat-swift/Sources/NexusNetworking/MandatoryUpdateRelay.swift](../nexus-chat-swift/Sources/NexusNetworking/MandatoryUpdateRelay.swift).

<a id="area-11"></a>

## Настройки и внешний вид

### SETTINGS-001 — Основная страница настроек и локальная идентичность

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Сохраняются группы, иконки, заголовки и текущая визуальная иерархия Settings.
- Локальный профиль явно отличается от настоящего Nexus-аккаунта; номер/переключение Telegram-аккаунтов не подставляются вместо email.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift).

### SETTINGS-002 — Редактирование профиля: границы локального и сетевого

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Экран редактирования сохраняет имя, описание и доступные поля, но не обещает изменение Nexus-аккаунта через fixture peer.
- Для реального сохранения имени/avatar/bio/birthday требуется собственный контракт и подтверждённый ответ; без него состояние не выдаётся за синхронизированное.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift).

### SETTINGS-003 — Светлая/тёмная тема и акцент

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Выбранное локальное оформление применяется к вкладкам, поиску, Feed и sheets без перезапуска.
- После перезапуска восстанавливается выбранная встроенная тема/акцент; недоступные облачные темы не считаются загруженными.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift); [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift).

### SETTINGS-004 — Автоматическая ночная тема

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Сохранённый режим автоночи и параметры корректно меняют локальную тему при наступлении условия.
- Ручной и системный режимы не конфликтуют; сценарии времени/яркости должны быть заново проверены на устройстве.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeAutoNightSettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeAutoNightSettingsController.swift).

### SETTINGS-005 — Размер текста и геометрия пузырьков

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Размер текста и скругление сохраняются и отображаются в предпросмотре, чате и обсуждении Feed.
- Шрифт масштабируется один раз; крупные размеры не перекрывают время, кнопки или содержимое.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Text Size/TextSizeSelectionController.swift](../telegram-ios/submodules/SettingsUI/Sources/Text%20Size/TextSizeSelectionController.swift); [telegram-ios/submodules/SettingsUI/Sources/BubbleSettings/BubbleSettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/BubbleSettings/BubbleSettingsController.swift); [nexus-chat-swift/Sources/NexusFeed/FeedConversationStyle.swift](../nexus-chat-swift/Sources/NexusFeed/FeedConversationStyle.swift).

### SETTINGS-006 — Обои и предпросмотр оформления

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Пользователь может предварительно посмотреть выбранные доступные локальные обои и применить их.
- Обсуждение получает отдельный renderer того же оформления; удалённые каталоги и загрузка облачных обоев требуют отдельного адаптера.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Themes/CustomWallpaperPicker.swift](../telegram-ios/submodules/SettingsUI/Sources/Themes/CustomWallpaperPicker.swift); [telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift); [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift).

### SETTINGS-007 — Альтернативные значки приложения

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Платформенные icon API/asset packaging и собственный нативный UI; Rust хранит предпочтение при необходимости.

**Приёмка:**

- Выбор поддерживаемого значка выполняется через платформенный API с обратной связью об ошибке.
- Основной и все двенадцать альтернативных значков содержат корректные iPhone/iPad ресурсы, в том числе 152/167; выбор переживает перезапуск.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsAppIconItem.swift](../telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsAppIconItem.swift); [telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift); [telegram-ios/Telegram/BUILD](../telegram-ios/Telegram/BUILD); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

### SETTINGS-008 — Энергосбережение и снижение движения

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Системное и нативное снижение движения отражается в Feed, обсуждении и анимации вкладки.
- Остальные настройки энергосбережения сохраняются; их действие на видео/stickers нужно подтвердить отдельными платформенными сценариями.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedView.swift); [telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift](../telegram-ios/submodules/TelegramUI/Sources/TelegramRootController.swift).

### SETTINGS-009 — Язык нативного интерфейса без сети

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Каталог English и 49 включённых переводов открывается без ожидания сети; можно найти, выбрать и сохранить язык.
- Неполные plural families и отсутствующие/несовместимые строки получают безопасный English fallback; список не содержит недоставленных pack-файлов.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Language Selection/NexusBundledLocalizations.swift](../telegram-ios/submodules/SettingsUI/Sources/Language%20Selection/NexusBundledLocalizations.swift); [telegram-ios/submodules/SettingsUI/Sources/Language Selection/LocalizationListController.swift](../telegram-ios/submodules/SettingsUI/Sources/Language%20Selection/LocalizationListController.swift); [telegram-integration/localization-provenance.json](../telegram-integration/localization-provenance.json).

### SETTINGS-010 — Язык Feed/Auth и предпочтения аккаунта

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- RU/EN синхронно меняются в Feed, поиске и вторичных формах; иной нативный язык даёт English, не старый случайный язык.
- Гостевой и аккаунтный выбор сохраняются раздельно; запоздалое обновление прошлого аккаунта не меняет текущий.

**Источники:** [nexus-chat-swift/Sources/NexusLocalization/NexusLocalization.swift](../nexus-chat-swift/Sources/NexusLocalization/NexusLocalization.swift); [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift).

### SETTINGS-011 — Поиск по настройкам

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Поиск с синонимами и нормализацией открывает нужный экран и позволяет вернуться.
- В локальном режиме исключены недоступные маршруты добавления аккаунта, logout/change number/login email/delete account и devices; поиск не обходит ограничения основного меню.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift](../telegram-ios/submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift).

### SETTINGS-012 — Бесплатный локальный emoji-статус

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- В точном изолированном fixture можно выбрать/снять один из трёх локальных статусов и сохранить его после перезапуска.
- Изменение не создаёт сетевой account request и не выдаёт реальные collectible-права.

**Источники:** [telegram-ios/submodules/TelegramCore/Sources/TelegramEngine/AccountData/TelegramEngineAccountData.swift](../telegram-ios/submodules/TelegramCore/Sources/TelegramEngine/AccountData/TelegramEngineAccountData.swift); [telegram-integration/README.md](../telegram-integration/README.md).

### SETTINGS-013 — Бесплатные локальные цвета профиля и имени

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Доступные preset-цвета применяются и сохраняются локально без платёжного окна.
- Флаг возможностей распространяется только на fixture; права реального аккаунта и collectible ownership не фабрикуются.

**Источники:** [telegram-ios/submodules/TelegramCore/Sources/TelegramEngine/AccountData/TelegramEngineAccountData.swift](../telegram-ios/submodules/TelegramCore/Sources/TelegramEngine/AccountData/TelegramEngineAccountData.swift); [telegram-integration/README.md](../telegram-integration/README.md).

### SETTINGS-014 — Бесплатное форматирование, emoji и эффекты в fixture

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Текущий локальный composer не блокирует богатое форматирование, emoji и эффекты подпиской.
- Разрешения получателя и реальные платёжные условия не отключаются вне точного fixture; серверные функции не считаются реализованными из-за снятого UI gate.

**Источники:** [telegram-integration/README.md](../telegram-integration/README.md); [telegram-ios/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift).

### SETTINGS-015 — Информационный Nexus Premium без покупки

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Экран доступно объясняет будущие дополнительные функции и не показывает активные цены или покупку в local preview.
- Переход и возврат не запускают StoreKit и не меняют реальные права аккаунта.

**Источники:** [telegram-ios/submodules/PremiumUI/Sources/PremiumIntroScreen.swift](../telegram-ios/submodules/PremiumUI/Sources/PremiumIntroScreen.swift); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift).

### SETTINGS-016 — Отсутствие Business, AI и системных маскотов

**Сейчас:** `disabled_by_design` — Намеренно отключено.

**Новая реализация:** Собственные нативные экраны и оригинальные ресурсы; сохранить пользовательский контент и отдельный аудит лицензий.

**Приёмка:**

- В основных настройках отсутствует Business, в composer нет AI-входов; удалённые системные утки/Nix не возвращаются.
- Функциональные иконки, пользовательские stickers и тексты сохраняются; оригинальные нейтральные векторные анимации сохраняют семантику прогресса/успеха.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift); [telegram-integration/README.md](../telegram-integration/README.md); [telegram-integration/scripts/generate_neutral_ui_animations.py](../telegram-integration/scripts/generate_neutral_ui_animations.py).

### SETTINGS-017 — Справка, FAQ и советы: честная заглушка

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Все три входа показывают понятное сообщение о недоступной поддержке Nexus и локальном режиме.
- Они не открывают чужую поддержку и не подтверждают отправку обращения.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift); [telegram-ios/submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift](../telegram-ios/submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift).

### SETTINGS-018 — Устройства и управление сессиями

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- В preview Devices показывает ограничение, а не вымышленные устройства Nexus.
- После подключения сервера нужны список реальных сессий и подтверждённый отзыв выбранной; код старого UI не считается готовым Nexus-контрактом.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift); [telegram-ios/submodules/SettingsUI/Sources/Privacy and Security/Recent Sessions/RecentSessionsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Privacy%20and%20Security/Recent%20Sessions/RecentSessionsController.swift).

### SETTINGS-019 — Уведомления и звуки

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Сохраняется иерархия настроек категорий/звуков/исключений с понятным системным статусом разрешения.
- Пока APNs и сервер не подключены, настройки не обещают доставку уведомлений; отдельный сценарий должен подтвердить локальную часть.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Notifications/NotificationsAndSoundsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Notifications/NotificationsAndSoundsController.swift); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

### SETTINGS-020 — Приватность: видимость, блокировки и разрешения получателей

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Собственный контракт должен поддержать соответствующие области: видимость номера/статуса/аватара/bio, пересылки, приглашения, звонки и сообщения.
- UI подтверждает изменение только после сервера и сохраняет исключения; унаследованное наличие экранов не считается работающей Nexus-приватностью.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Privacy and Security/PrivacyAndSecurityController.swift](../telegram-ios/submodules/SettingsUI/Sources/Privacy%20and%20Security/PrivacyAndSecurityController.swift); [telegram-ios/submodules/SettingsUI/Sources/Privacy and Security/SelectivePrivacySettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Privacy%20and%20Security/SelectivePrivacySettingsController.swift).

### SETTINGS-021 — Код-пароль и биометрическая блокировка

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: политика блокировки и жизненный цикл; платформенные LocalAuthentication/Keychain и собственный UI.

**Приёмка:**

- Нативные code/biometry controls требуют проверки локального lock/unlock, background и безопасного восстановления.
- Перед live-доступом новая политика app lock должна быть связана с собственной сессией; текущий transport gate не обходится.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Privacy and Security/PrivacyAndSecurityController.swift](../telegram-ios/submodules/SettingsUI/Sources/Privacy%20and%20Security/PrivacyAndSecurityController.swift); [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift).

### SETTINGS-022 — Двухэтапная проверка, passkeys, email и удаление аккаунта

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Каждый чувствительный маршрут требует отдельного Nexus-контракта, проверки текущего владельца и подтверждения результата.
- Недоступные маршруты не открываются обходом через поиск; локальный UI не меняет удалённый аккаунт.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Privacy and Security/PrivacyAndSecurityController.swift](../telegram-ios/submodules/SettingsUI/Sources/Privacy%20and%20Security/PrivacyAndSecurityController.swift); [telegram-ios/submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift](../telegram-ios/submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift).

### SETTINGS-023 — Автоудаление сообщений и неактивного аккаунта

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Будущая реализация различает локальную очистку, таймер сообщений и серверное удаление аккаунта.
- Изменение таймера без подтверждённого серверного сохранения не отображается как действующая политика.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Privacy and Security/PrivacyAndSecurityController.swift](../telegram-ios/submodules/SettingsUI/Sources/Privacy%20and%20Security/PrivacyAndSecurityController.swift).

### SETTINGS-024 — Данные и хранилище: объём, очистка, автозагрузка

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Экран сохраняет группы storage/network usage, cellular/Wi-Fi, autosave и background download.
- Очистка локального кэша не удаляет нужные черновики/собственные файлы; сетевые счётчики и загрузки не выдумываются в offline preview.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Data and Storage/DataAndStorageSettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Data%20and%20Storage/DataAndStorageSettingsController.swift).

### SETTINGS-025 — Воспроизведение, запись и параметры клавиатуры

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Параметры pause music on recording, raise to listen, save edited photos, следующее медиа по нажатию и Cmd-Enter сохраняются раздельно.
- Действие каждого параметра проверяется на соответствующем платформенном сценарии, а не только по состоянию переключателя.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Data and Storage/DataAndStorageSettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Data%20and%20Storage/DataAndStorageSettingsController.swift); [telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift).

### SETTINGS-026 — Прокси и сетевые настройки

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Существующий экран прокси не подключает MTProto к Nexus и не снимает offline-изоляцию.
- Для будущего собственного транспорта поддерживаемые типы/валидация/ошибки соединения определяются явно.

**Источники:** [telegram-ios/submodules/SettingsUI/Sources/Data and Storage/DataAndStorageSettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Data%20and%20Storage/DataAndStorageSettingsController.swift); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift).

### SETTINGS-027 — Быстрые переходы: избранное, звонки и папки

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Из Settings доступны текущие нативные назначения Saved Messages, Recent Calls и Chat Folders с корректным возвратом.
- Переход не выдаёт локальные данные за синхронизированные; доменная реализация этих сущностей входит в отдельную карту чатов/звонков.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift).

### SETTINGS-028 — Облачные темы, перевод/транскрипция, покупки и дополнительные сервисы

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: сохраняемые предпочтения; собственный нативный UI и платформенные адаптеры.

**Приёмка:**

- Сервисные элементы не признаются работающими по одному наличию старого UI; у каждого есть собственный контракт и статус готовности.
- StoreKit, облачное хранение и серверная транскрипция остаются неактивны в offline beta; будущий UI не имитирует успешный ответ.

**Источники:** [telegram-integration/README.md](../telegram-integration/README.md); [telegram-ios/submodules/SettingsUI/Sources/Language Selection/TranslatonSettingsController.swift](../telegram-ios/submodules/SettingsUI/Sources/Language%20Selection/TranslatonSettingsController.swift); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift).

<a id="area-12"></a>

## QR-коды

### QR-001 — Профильная QR-карточка с оригинальным N

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI и платформенный экспорт; Rust: типизированный адрес и проверка принадлежности.

**Приёмка:**

- В центре кода сразу виден исходный векторный N, без пустого первого кадра или внешнего логотипа.
- Сканируемая геометрия, контекст профиля и доступная кнопка Close сохраняются в светлом/тёмном оформлении.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Chat/ChatQrCodeScreen/Sources/ChatQrCodeScreen.swift](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatQrCodeScreen/Sources/ChatQrCodeScreen.swift); [telegram-ios/submodules/TelegramUI/Images.xcassets/Share/NexusQrIcon.imageset/Contents.json](../telegram-ios/submodules/TelegramUI/Images.xcassets/Share/NexusQrIcon.imageset/Contents.json); [telegram-integration/assets/nexus-qr-n.svg](../telegram-integration/assets/nexus-qr-n.svg).

### QR-002 — Оформление QR и экспорт изображения

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI и платформенный экспорт; Rust: типизированный адрес и проверка принадлежности.

**Приёмка:**

- Сохраняются текущие выбор оформления/фон, предпросмотр и системный share/export.
- Экспорт содержит статический N и тот же payload; анимация не делает изображение пустым и не портит код.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Chat/ChatQrCodeScreen/Sources/ChatQrCodeScreen.swift](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatQrCodeScreen/Sources/ChatQrCodeScreen.swift).

### QR-003 — Явный локальный payload QR

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI и платформенный экспорт; Rust: типизированный адрес и проверка принадлежности.

**Приёмка:**

- QR fixture кодирует nexus-telegram-preview://local-profile/<peerId>, а не публичную Telegram-ссылку.
- Пользователь не получает обещания открытия этого локального peer на другом устройстве или входа в реальный аккаунт.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Chat/ChatQrCodeScreen/Sources/ChatQrCodeScreen.swift](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatQrCodeScreen/Sources/ChatQrCodeScreen.swift).

### QR-004 — Сканирование и серверные профильные/входные QR

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Платформенная камера/сканер и собственный UI; Rust: безопасный формат, validation и будущий серверный протокол.

**Приёмка:**

- Наличие Scan UI не считается рабочей авторизацией Nexus; камера и отказ разрешения должны проверяться отдельно.
- Публичный профиль, добавление устройства и login QR требуют серверного протокола, сроков действия и проверки назначения.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Chat/ChatQrCodeScreen/Sources/ChatQrCodeScreen.swift](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatQrCodeScreen/Sources/ChatQrCodeScreen.swift); [telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift](../telegram-ios/submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift).

### QR-005 — Доступность и статический режим QR

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Собственный нативный UI и платформенный экспорт; Rust: типизированный адрес и проверка принадлежности.

**Приёмка:**

- VoiceOver находит Close и действия карточки; при Reduce Motion код остаётся полностью видимым.
- Статический export совпадает по смыслу с текущим экраном, без зависимости от проигранного кадра анимации.

**Источники:** [telegram-ios/submodules/TelegramUI/Components/Chat/ChatQrCodeScreen/Sources/ChatQrCodeScreen.swift](../telegram-ios/submodules/TelegramUI/Components/Chat/ChatQrCodeScreen/Sources/ChatQrCodeScreen.swift).

<a id="area-13"></a>

## Платформа, хранение и безопасность

### PLATFORM-001 — Транзакционная локальная база нативной оболочки: Postbox

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: собственный транзакционный storage engine и доменные индексы; platform adapter: sandbox, файловый I/O. Postbox служит источником требований/миграции, не остаётся обязательным runtime независимого клиента.

**Приёмка:**

- Сообщения, peers, состояния и индексы нативной оболочки читаются из текущего аккаунтного Postbox; подтверждённая локальная запись доступна после перезапуска.
- Перенос в собственную БД сохраняет согласованность идентификаторов и связанных записей: пакет сообщений либо фиксируется целиком, либо не считается сохранённым. Локальная запись не означает сетевую доставку.

**Источники:** [telegram-ios/submodules/Postbox/Sources/Postbox.swift](../telegram-ios/submodules/Postbox/Sources/Postbox.swift); [telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift](../telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift).

### PLATFORM-002 — Сохранённое состояние чата и темы форума независимо от содержимого истории

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: раздельные records истории, peer/thread draft и позиции; собственный нативный UI: восстановление выделения/редактора через типизированный adapter.

**Приёмка:**

- Черновик и интерфейсное состояние адресуются правильным peer/thread; открытие другой темы не заменяет состояние первой.
- Локальная вставка пересланного материала не переписывает compose state получателя; независимый storage сохраняет этот контракт при восстановлении процесса.

**Источники:** [telegram-ios/submodules/Postbox/Sources/Postbox.swift](../telegram-ios/submodules/Postbox/Sources/Postbox.swift); [telegram-ios/submodules/ChatInterfaceState/Sources/ChatInterfaceState.swift](../telegram-ios/submodules/ChatInterfaceState/Sources/ChatInterfaceState.swift); [telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift](../telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift).

### PLATFORM-003 — Версии БД, upgrade и обработка невозможного открытия

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: явные versioned schemas, миграторы, журнал и проверка целостности; platform adapter: безопасная замена файлов. Совместимость с Postbox не предполагается автоматически.

**Приёмка:**

- До миграции определяется версия каждого формата; неподдерживаемый новый формат не трактуется как пустая новая БД.
- Сбой миграции/декодирования не должен незаметно уничтожать исходные данные. Унаследованные removeDatabaseOnError/upgrade ветви требуют отдельной проверки, новый Rust-переход имеет резервную копию и проверяемый откат.

**Источники:** [telegram-ios/submodules/Postbox/Sources/Postbox.swift](../telegram-ios/submodules/Postbox/Sources/Postbox.swift); [telegram-ios/submodules/Postbox/Sources/SqliteValueBox.swift](../telegram-ios/submodules/Postbox/Sources/SqliteValueBox.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### PLATFORM-004 — MediaBox: устойчивые локальные ресурсы и производные представления

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: собственный каталог объектов, references, состояния complete/partial и атомарное завершение; platform adapter: декодирование и создание thumbnails. MediaBox не переносится как обязательная Telegram-зависимость.

**Приёмка:**

- Оригинал, preview и cached representation адресуются стабильным resource ID; завершённый файл не смешивается с частично записанным.
- При копировании Feed-вложения в нативный локальный чат проверяются доступность полного файла и фактический размер; удалённый URL не подменяет принадлежащие аккаунту байты.

**Источники:** [telegram-ios/submodules/Postbox/Sources/MediaBox.swift](../telegram-ios/submodules/Postbox/Sources/MediaBox.swift); [telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift](../telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift).

### PLATFORM-005 — Кэш: учёт объёма, удержание используемых ресурсов и очистка

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: reference-aware cache policy, quota и сборщик мусора; platform adapter: свободное место/файловые метаданные и уведомления о давлении на ресурсы.

**Приёмка:**

- Очистка различает оригинал, производный и короткоживущий ресурс; ресурс, удерживаемый активным потребителем, не удаляется как свободный.
- Показанный объём соответствует файлам; low-space/частичная ошибка очистки возвращает понятный результат и не считается удалением серверного сообщения. Полный сценарий очистки build 259 здесь не заявлен проверенным.

**Источники:** [telegram-ios/submodules/Postbox/Sources/MediaBox.swift](../telegram-ios/submodules/Postbox/Sources/MediaBox.swift); [telegram-ios/submodules/Postbox/Sources/MediaBoxFileManager.swift](../telegram-ios/submodules/Postbox/Sources/MediaBoxFileManager.swift).

### PLATFORM-006 — Единый изолированный namespace preview и исключение из backup

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: storage namespace и владение файлами; platform adapter: Application Support, backup attributes и sandbox. Миграция в новый namespace выполняется только явным импортом.

**Приёмка:**

- Native database и shared Feed находятся ниже Application Support/nexus-testflight-preview-v1; запуск preview не читает и не очищает старую клиентскую БД.
- Preview-root помечен isExcludedFromBackup. При переносе в Rust решение о backup задаётся явно, не смешивая локальную demo-идентичность с реальными аккаунтами.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/AppDelegate.swift](../telegram-ios/submodules/TelegramUI/Sources/AppDelegate.swift); [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

### PLATFORM-007 — Идемпотентный seed и сохранение пользовательских изменений fixture

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: отдельный versioned seed и миграции demo-содержимого; platform adapter: отсутствует бизнес-логика seed. Производственная синхронизация не использует fixture-ID как реальные server ID.

**Приёмка:**

- Создание demo-peers/постов/историй повторяемо: перезапуск не дублирует исходные записи.
- Миграция fixture заменяет только распознанную нетронутую исходную копию и сохраняет пользовательские правки, вложения и новые сообщения.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift](../telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift); [nexus-chat-swift/Sources/NexusFeed/FeedFixtures.swift](../nexus-chat-swift/Sources/NexusFeed/FeedFixtures.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift).

### PLATFORM-008 — Раздельное владение Nexus-сессией и аккаунтом нативной оболочки

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: один собственный AccountId/SessionId с типизированными scope и capabilities; platform adapter: только UI snapshot. Старые идентификаторы оболочки преобразуются явной таблицей миграции.

**Приёмка:**

- Bridge передаёт UI только профиль и непрозрачный session generation; credentials не экспортируются в Postbox, Telegram account manager или MTProto.
- Тестовый peer с ID fixture не считается подтверждённым Nexus account; запросы локального forward дополнительно проверяют точный режим/владельца.

**Источники:** [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift); [telegram-ios/submodules/TelegramCore/Sources/Account/AccountManager.swift](../telegram-ios/submodules/TelegramCore/Sources/Account/AccountManager.swift); [telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift](../telegram-ios/submodules/TelegramUI/Sources/SharedAccountContext.swift).

### PLATFORM-009 — Завершение сессии как барьер активных задач и I/O

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: scoped task manager, generation checks, отмена и сериализованный I/O barrier; platform adapter: lifecycle callbacks без самостоятельной смены владельца.

**Приёмка:**

- Отзыв сессии синхронно запрещает новые действия; результаты старого поколения не обновляют нового владельца.
- Перед удалением credentials/сменой владельца ожидается завершение нужного storage barrier; отменённые media/share задачи не возобновляются в другой сессии.

**Источники:** [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift); [nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift](../nexus-chat-swift/Sources/NexusFeed/NexusFeedStore.swift).

### PLATFORM-010 — Keychain для credentials: ошибки не равны отсутствию данных

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: типы credentials, сравнение владельца и orchestration без логирования секретов; platform adapter: Security.framework/Keychain, доступность после unlock и точные ошибки.

**Приёмка:**

- Read/write/delete различают not found, недоступный Keychain и повреждённый payload; ошибка не превращается в ложный logout или новую пустую учётную запись.
- Сохраняется device-only класс AfterFirstUnlockThisDeviceOnly и адресация service/account. Этот модуль включён в bridge, но live-auth в build 259 выключен и его рабочая сессия не утверждается.

**Источники:** [nexus-chat-swift/Sources/NexusSecurity/KeychainCredentialBacking.swift](../nexus-chat-swift/Sources/NexusSecurity/KeychainCredentialBacking.swift); [nexus-chat-swift/Sources/NexusSecurity/KeychainCredentialVault.swift](../nexus-chat-swift/Sources/NexusSecurity/KeychainCredentialVault.swift); [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift).

### PLATFORM-011 — Миграция прежних credentials без потери исходных записей

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: проверяемый migration plan/журнал и безопасный повтор; platform adapter: точный доступ к legacy Keychain. Перенос приватных данных требует явного миграционного маршрута, не общей очистки sandbox.

**Приёмка:**

- Миграция сначала строит валидный план, сохраняет источник при неудаче и отмечает completion только после требуемых записей.
- Изменение legacy-row адресуется persistent reference, не широким запросом по неоднозначному service; нечитаемое native-состояние не перезаписывается legacy-копией. Preview 259 не запускает live-миграцию автоматически.

**Источники:** [nexus-chat-swift/Sources/NexusSecurity/KeychainCredentialVault.swift](../nexus-chat-swift/Sources/NexusSecurity/KeychainCredentialVault.swift); [nexus-chat-swift/Sources/NexusSecurity/KeychainCredentialBacking.swift](../nexus-chat-swift/Sources/NexusSecurity/KeychainCredentialBacking.swift).

### PLATFORM-012 — Шифрование локальных данных и сквозное шифрование — разные границы

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: явная политика at-rest encryption и форматов; platform adapter: key vault и Data Protection. Нельзя автоматически наследовать обещания безопасности MTProto/Postbox.

**Приёмка:**

- Наличие SQLCipher/ValueBoxEncryptionParameters не объявляется доказательством E2EE или шифрования всех файлов: Feed JSON и media имеют собственный файловый формат.
- Для собственной Rust-БД отдельно фиксируются охват шифрования, источник/жизненный цикл ключа и поведение до первого unlock; тест должен проверять реальные артефакты, а не импорт криптобиблиотеки.

**Источники:** [telegram-ios/submodules/Postbox/Sources/SqliteValueBox.swift](../telegram-ios/submodules/Postbox/Sources/SqliteValueBox.swift); [telegram-ios/submodules/Postbox/Sources/ValueBox.swift](../telegram-ios/submodules/Postbox/Sources/ValueBox.swift); [nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift](../nexus-chat-swift/Sources/NexusFeed/LocalFeedRepository.swift); [nexus-chat-swift/Sources/NexusFeed/FeedModels.swift](../nexus-chat-swift/Sources/NexusFeed/FeedModels.swift).

### PLATFORM-013 — Существующий Rust E2EE v2: отдельная неподключённая реализация

**Сейчас:** `historical_only` — Только историческая реализация.

**Новая реализация:** Rust: потенциально переиспользуемое криптографическое ядро vodozemac/ChaCha20-Poly1305 после аудита и квалификации; platform adapter: защищённые ключи. Подключение — отдельная фаза, а не уже существующее runtime-свойство.

**Приёмка:**

- Catalogue не приписывает build 259 Rust E2EE: NexusBridge не связывает NexusE2EE/NexusE2EECoreC, а clientBuildReady и marketingClaimAuthorized равны false.
- До повторного использования требуются messaging integration, authenticated backend contract, физическая межплатформенная совместимость и независимый review/provenance; операции account/session/ratchet/cache из библиотеки не заменяют эти проверки.

**Источники:** [nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/Cargo.toml](../nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/Cargo.toml); [nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/src/lib.rs](../nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/src/lib.rs); [nexus-chat-swift/Sources/NexusE2EE/E2EEWire.swift](../nexus-chat-swift/Sources/NexusE2EE/E2EEWire.swift); [telegram-ios/NexusBridge/BUILD](../telegram-ios/NexusBridge/BUILD).

### PLATFORM-014 — Синхронизация, outbox и подтверждения доставки Nexus

**Сейчас:** `backend_pending` — Нужен серверный контракт/транспорт.

**Новая реализация:** Rust: новый transport-independent outbox/inbox, идемпотентность, retry, cursor и conflict policy; platform adapter: сеть и планировщик. Старый Telegram sync не включается как короткий путь.

**Приёмка:**

- Унаследованные pending-message/state managers не считаются адаптером Nexus: local forward записывает без pending-send flag и enqueue API.
- Будущая собственная очередь различает local committed, queued, sent, acknowledged и failed; перезапуск/повтор не дублируют сообщения, серверный cursor и ID сверяются с контрактом.

**Источники:** [telegram-ios/submodules/TelegramCore/Sources/State/PendingMessageManager.swift](../telegram-ios/submodules/TelegramCore/Sources/State/PendingMessageManager.swift); [telegram-ios/submodules/TelegramCore/Sources/Account/Account.swift](../telegram-ios/submodules/TelegramCore/Sources/Account/Account.swift); [telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift](../telegram-ios/submodules/TelegramUI/Sources/NexusFeedLocalForward.swift); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

### PLATFORM-015 — Отсечение старого сетевого транспорта в preview

**Сейчас:** `disabled_by_design` — Намеренно отключено.

**Новая реализация:** Rust: явный capability gate перед любым transport/worker; platform adapter: socket/HTTP только по разрешённой конфигурации. Backend_pending не заменяется подключением к Telegram.

**Приёмка:**

- isLocalOfflinePreview принудительно запрещает context network access, keep connection и worker/background download connections.
- Повторное открытие экрана или background lifecycle не запускают MTProto; новое Rust-ядро сохраняет offline-capability boundary независимо от UI.

**Источники:** [telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift](../telegram-ios/submodules/TelegramCore/Sources/Network/Network.swift); [telegram-integration/tests/check_local_preview_guards.py](../telegram-integration/tests/check_local_preview_guards.py); [telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift](../telegram-ios/NexusBridge/Sources/NexusBridgeRuntime.swift).

### PLATFORM-016 — APNs/PushKit и фоновая доставка в build 259 отключены

**Сейчас:** `disabled_by_design` — Намеренно отключено.

**Новая реализация:** Rust: device-registration и обработка событий/дедупликация; platform adapter: APNs, PushKit, notification lifecycle и entitlements после отдельной интеграции backend.

**Приёмка:**

- Preview не регистрирует APNs/PushKit и не запрашивает соответствующий entitlement; наличие кода уведомлений не означает доставку push.
- До включения нужны собственная регистрация устройства, безопасный payload, отзыв токена и политика background delivery; приглашение звонка не имитируется локальным успешным статусом.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/AppDelegate.swift](../telegram-ios/submodules/TelegramUI/Sources/AppDelegate.swift); [telegram-ios/Telegram/BUILD](../telegram-ios/Telegram/BUILD); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

### PLATFORM-017 — Фоновые задачи, истечение системного времени и локальная запись

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: cancellable операции и восстановление только durable состояния; platform adapter: begin/end background task, scene/app lifecycle, audio interruptions. Rust не обещает произвольное время работы в фоне.

**Приёмка:**

- Унаследованный lifecycle использует системные background task/foreground callbacks; каждый task должен завершаться и обрабатывать expiration без бесконечного удержания процесса.
- В preview uploadInBackround отключён; уход в фон прекращает незавершённую запись комментария без автоматической отправки. Перезапуск после системного завершения требует отдельного device-сценария.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/AppDelegate.swift](../telegram-ios/submodules/TelegramUI/Sources/AppDelegate.swift); [telegram-ios/submodules/TelegramUI/Sources/ApplicationContext.swift](../telegram-ios/submodules/TelegramUI/Sources/ApplicationContext.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentAudio.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentAudio.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentComposerView.swift).

### PLATFORM-018 — Матрица системных разрешений и восстановление после Settings

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: capability/status model без прямых обращений к OS; platform adapter: DeviceAccess-equivalent через AVFoundation/Photos/Contacts/CoreLocation и purpose-specific prompts.

**Приёмка:**

- Camera/microphone/photos/contacts/location имеют отдельные статусы not determined, denied/restricted, allowed и limited где поддерживается; возвращение из системных Settings обновляет доступность.
- Наличие usage description или разрешения location не означает включённую серверную геопередачу; пользовательский отказ не меняет аккаунт и не очищает несвязанные данные.

**Источники:** [telegram-ios/submodules/DeviceAccess/Sources/DeviceAccess.swift](../telegram-ios/submodules/DeviceAccess/Sources/DeviceAccess.swift); [nexus-chat-swift/Sources/NexusFeed/FeedPhotoImportUI.swift](../nexus-chat-swift/Sources/NexusFeed/FeedPhotoImportUI.swift); [nexus-chat-swift/Sources/NexusFeed/FeedCommentAudio.swift](../nexus-chat-swift/Sources/NexusFeed/FeedCommentAudio.swift); [telegram-ios/Telegram/BUILD](../telegram-ios/Telegram/BUILD).

### PLATFORM-019 — Изоляция адресной книги в локальном fixture

**Сейчас:** `disabled_by_design` — Намеренно отключено.

**Новая реализация:** Rust: контакты разделены на локальный provider и серверную синхронизацию; platform adapter: opt-in Contacts с явным пустым/отказным результатом. Demo provider не читает реальные контакты.

**Приёмка:**

- Точный preview-account получает importableContacts = .single([:]); локальная оболочка не импортирует личную адресную книгу в demo-данные.
- Пустой результат является явным завершённым snapshot, а не бесконечным permission-pending ожиданием, блокирующим первый переход истории.

**Источники:** [telegram-ios/submodules/TelegramUI/Sources/ApplicationContext.swift](../telegram-ios/submodules/TelegramUI/Sources/ApplicationContext.swift).

### PLATFORM-020 — App-only preview: extensions, совместные контейнеры и Watch не обещаны

**Сейчас:** `disabled_by_design` — Намеренно отключено.

**Новая реализация:** Rust: минимальные независимые service interfaces и безопасный shared-data protocol только при необходимости; platform adapter: каждый extension target, entitlement и lifecycle отдельно.

**Приёмка:**

- Текущая preview-конфигурация отключает extensions и не запрашивает App Groups/Siri/iCloud; присутствие их исходников не означает доступность пользователю.
- Отправка через системный share sheet основного приложения не путается с отдельной Share Extension. Widget/Notification Service/Intents/Broadcast/Watch требуют собственной упаковки и отдельного scope данных перед включением.

**Источники:** [telegram-ios/Telegram/BUILD](../telegram-ios/Telegram/BUILD); [telegram-integration/scripts/nexus_testflight.py](../telegram-integration/scripts/nexus_testflight.py); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

### PLATFORM-021 — iPad: поддерживаемое семейство, адаптивный стек и ориентации

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Собственный нативный platform adapter: UIWindow/size class/orientation/multitasking и навигация; Rust: независимые selected-item/detail state. Не переносить координатную геометрию в доменное ядро.

**Приёмка:**

- Сборка заявляет iphone/ipad и содержит требуемые icon resources; исходный navigation поддерживает compact/regular, split stack и ограничения ориентации.
- Паритет требует отдельных iPad size-class/rotation/keyboard сценариев: сборка и наличие split-кода не считаются их UI-подтверждением. Не теряются selected peer, detail route и draft при изменении размеров.

**Источники:** [telegram-ios/Telegram/BUILD](../telegram-ios/Telegram/BUILD); [telegram-ios/submodules/Display/Source/Navigation/NavigationController.swift](../telegram-ios/submodules/Display/Source/Navigation/NavigationController.swift); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

### PLATFORM-022 — Privacy manifest и состав встроенных SDK

**Сейчас:** `local_implemented` — Локально реализовано.

**Новая реализация:** Rust: прозрачный список dependencies и фактически используемых API; platform adapter/build pipeline: manifest placement, SDK provenance и проверка готового bundle. Новый продукт требует собственной декларации.

**Приёмка:**

- Preview пакует app, пять framework и три SDK resource-bundle manifests; декларации относятся к текущему offline-составу, а не к будущему сетевому продукту.
- Добавление Rust-библиотеки, analytics, общих контейнеров или нового API сопровождается фактической сверкой required-reason/collection declarations; отсутствие tracking не выводится только из имени библиотеки.

**Источники:** [telegram-ios/Telegram/NexusPreviewPrivacy/PrivacyInfo.xcprivacy](../telegram-ios/Telegram/NexusPreviewPrivacy/PrivacyInfo.xcprivacy); [telegram-ios/Telegram/NexusPreviewPrivacy/SDKs/provenance.json](../telegram-ios/Telegram/NexusPreviewPrivacy/SDKs/provenance.json); [telegram-ios/Telegram/BUILD](../telegram-ios/Telegram/BUILD); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

### PLATFORM-023 — Удаление аккаунта и очистка legacy-данных требуют подтверждённой серверной границы

**Сейчас:** `source_present_unverified` — Исходники есть; сценарий не подтверждён.

**Новая реализация:** Rust: проверяемый account-deletion state machine и scoped cleanup plan; platform adapter: адресное удаление файлов/Keychain/preferences. Старые purger-функции переиспользуются только после анализа области удаления.

**Приёмка:**

- Существующие purger-утилиты не считаются работающим удалением Nexus account в offline build 259; destructive cleanup допускается только после авторитетного подтверждения соответствующего сценария.
- Обычный logout/установка preview не запускают широкую очистку старого Flutter sandbox. Будущая операция отдельно учитывает БД, media, preferences, Keychain и незавершённый журнал.

**Источники:** [nexus-chat-swift/Sources/NexusSecurity/LegacyFlutterLocalDataPurger.swift](../nexus-chat-swift/Sources/NexusSecurity/LegacyFlutterLocalDataPurger.swift); [nexus-chat-swift/Sources/NexusSecurity/NativeAccountPreferencePurger.swift](../nexus-chat-swift/Sources/NexusSecurity/NativeAccountPreferencePurger.swift); [telegram-integration/TESTFLIGHT.md](../telegram-integration/TESTFLIGHT.md).

---

Сгенерировано из `catalogue/*.json` командой `python3 nexus-migration/render_catalogue.py`. Проверка актуальности: `--check`; дополнительная проверка локальных исходников/номеров строк: `--verify-evidence`. Эти проверки не исполняют приложение.
