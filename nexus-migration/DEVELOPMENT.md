# Локальная разработка Nexus

Команды выполняются из корня репозитория. Новая локальная лента использует Rust;
чаты, звонки и настройки сохраняют текущую native-реализацию. Сервер этими
командами не подключается. Визуальный эталон и исходные пользовательские данные
не очищаются.

## Подготовка

Нужны Python 3.11+, Rust **1.97.0** с rustfmt/clippy и Apple targets,
Apple Silicon Mac, Xcode 26.5 и закреплённые Git submodules. Точные зависимости
и разрешённые изменения проверяются до компиляции. Первичная загрузка:

```sh
python3 nexus-migration/check_boundary.py --pre-fetch
cargo +1.97.0 fetch --manifest-path nexus-core/Cargo.toml --locked
cargo +1.97.0 fetch --manifest-path nexus-core-ffi/Cargo.toml --locked
python3 nexus-migration/check_boundary.py
```

Соберите отдельные host/device/simulator-библиотеки и игнорируемый XCFramework
для Swift package:

```sh
python3 telegram-integration/scripts/prepare_rust_feed.py --platform all --swift-package
```

Скрипт проверяет границу, использует закреплённые зависимости offline и оставляет
глобальными только четыре C ABI символа. SQLite и внутренние Rust-символы
изолированы от других библиотек приложения. Сгенерированные архивы и
`nexus-chat-swift/Vendor/NexusRustC.xcframework` не коммитятся.
Переопределяющие `CARGO_BUILD_TARGET`, `CARGO_TARGET_DIR`, `RUSTFLAGS`,
`CARGO_ENCODED_RUSTFLAGS`, `LIBSQLITE3_FLAGS` и `LIBSQLITE3_SYS_USE_PKG_CONFIG`
нужно убрать из окружения: подготовщик намеренно отклоняет их.

## Проверки

| Команда | Что подтверждает |
| --- | --- |
| `python3 nexus-migration/dev.py status` | Ветка, коммит и наличие локальных компонентов |
| `python3 nexus-migration/dev.py check` | Boundary/lockfile, Python, Rust tests, rustfmt и Clippy |
| `python3 nexus-migration/dev.py bridge` | Реальные host-вызовы Swift → C → Rust, сравнительные Feed-сценарии и тест коллизии SQLite |
| `python3 nexus-migration/swift-bridge/run.py --apple-targets` | Те же host-сценарии и связывание production-адаптера для iOS device/simulator |
| `python3 telegram-integration/scripts/verify_source_snapshot.py` | Чистое применение/обратное применение native-патча и соответствие зеркала |
| `python3 nexus-migration/check_native_phase6.py --working-tree` | Точный P5→P6 экспортёр без соседних UI-изменений и совпадение рабочего native checkout с патчем |
| `python3 nexus-migration/dev.py audit` | Размеры отслеживаемых файлов; команда ничего не удаляет |

Bridge harness создаёт временные synthetic-контейнеры. Старый репозиторий
используется там только как проверяемый образец поведения. В работающем
приложении фабрика выбирает `RustFeedRepository`; стандартные ошибки не
переключают его обратно на старый writer.

## Native-приложение и Simulator

Каноническая сборка приложения:

```sh
python3 telegram-integration/scripts/nexus_telegram.py bootstrap
python3 telegram-integration/scripts/nexus_telegram.py build
python3 telegram-integration/scripts/nexus_telegram.py run --skip-build --device SIMULATOR_UDID
```

Подробности конфигурации и offline preview: [native build](../telegram-integration/README.md).
Сборка проверяет канонический source snapshot и воспроизводимый патч. Нельзя
править только зеркальные файлы `telegram-ios/NexusBridge` и считать это
завершённым изменением: родительские исходники, патч и manifest должны совпадать.

Для просмотра уже установленной копии на отдельном review-устройстве:

```sh
python3 nexus-migration/dev.py simulator
python3 nexus-migration/dev.py simulator --device UUID
```

Этот helper не пересобирает и не обновляет уже установленное приложение скрыто.
Для установки нового результата используйте канонический `run` выше. Helper
принимает устройства с именем `Nexus Rust …`; существующие данные не сбрасывает.
Автоматические UI-тесты запускайте на отдельном QA-устройстве.

## Работа с данными

Старый `account-<hex>/feed-v1.json` и его media читаются без вызова изменяющего
загрузчика. Новый `rust-account-<hex>` содержит SQLite и recovery evidence;
для длинных идентификаторов используется обратимое разбиение пути. Не копируйте
новую SQLite-базу поверх исходного manifest и не удаляйте `origin/` для экономии
места. После неизвестного результата записи обновление ленты перечитывает
состояние; mutation автоматически не повторяется.

`RustFeedRepository.exportRecovery(to:)` создаёт отдельный пакет текущих данных
для проверки отката. Старый бинарник не должен открывать новую SQLite напрямую.
Путь отката проверяется на копиях, а не посредством сброса пользовательского
контейнера. Ключи, базы, media и приватные выгрузки в Git не попадают.

## Граница изменения

Актуальные правила: [P6: экспорт и изолированный импорт](PHASE6_BOUNDARY.md),
[проверки P6](PHASE6_VERIFICATION.md), [полная карта переноса](FULL_MIGRATION_STATUS.md).
[Хранилище черновиков P5](PHASE5_BOUNDARY.md) пока не подключено вместо текущего composer.
Лента сохраняет [границу P4](PHASE4_BOUNDARY.md) и [результаты проверки](PHASE4_VERIFICATION.md).
Исторические P0–P5 approvals и [визуальный эталон](visual-baseline/2026-10-20/README.md)
сохраняются. Разрешены только точные native-пути экспортёра; соседние экраны,
ресурсы, зависимости, активные writer и отправка не переключаются.

После изменения: выполнить проверки, подготовить Apple-библиотеки, пересобрать
native-приложение и отдельно сверить UI. Успех Rust-тестов не подтверждает
внешний вид, аппаратные функции, сервер или готовность TestFlight.
