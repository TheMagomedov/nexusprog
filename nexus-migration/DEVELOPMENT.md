# Локальная разработка Nexus

Команды выполняются из корня репозитория. Новая локальная лента использует Rust;
чаты, звонки и настройки сохраняют текущую native-реализацию. Сервер этими
командами не подключается. Визуальный эталон и исходные пользовательские данные
не очищаются.

В существующем iOS-клиенте Rust читает сохранённые черновики и поддерживаемые записи истории, а также проверяет команду перед допуском в очередь. В независимом Swift-клиенте Rust управляет правом на отправку обычного текста и сверкой при потере ответа. Текущие проверенные сценарии и границы подключения описаны в [отчёте P23](PHASE23_VERIFICATION.md).

Python нужен разработчикам для подготовки сборки, сверки исходников и серверных контрактов, запуска проверок и сравнения данных симулятора. Интерфейс приложения написан на Swift, а переносимая логика и хранение реализуются на Rust.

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
| `python3 nexus-migration/check_native_phase12.py --working-tree` | Исторические P5→P11 и точная P11→P12 дельта допуска отправки; совпадение рабочего native checkout с финальным патчем |
| `python3 nexus-migration/native-draft-authority/run.py` | Точные собственные DTO/cache/gate: проверка snapshot, очередь публикации и ошибки; реальные table routes проверяются в app |
| `python3 nexus-migration/native-history-authority/run.py --debug` | Точный собственный адаптер t4/t7/t11, cache/overlay и coordinator; DEBUG-ветвь probe проверяется с doubles, реальный decoder — отдельно в app |
| `python3 nexus-migration/render_independence_status.py --check` | Полнота 239 ID и соответствие сгенерированного статуса реестру; не runtime-квалификация |
| `python3 nexus-migration/dev.py audit` | Размеры отслеживаемых файлов; команда ничего не удаляет |

Bridge и protocol harness P7/P8/P9/P10/P11/P12 используют точные новые native-исходники из
канонического патча. Если native checkout отсутствует (как в независимом core CI),
они извлекают только эти файлы во временную папку после проверки hash approvals.
При наличии checkout его байты должны совпадать. Это не заменяет полную сборку
приложения и проверку реальных callback/transaction в Simulator.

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

Актуальные правила: [P12: допуск отправки](PHASE12_BOUNDARY.md),
[P11: очередь и durable команды](PHASE11_BOUNDARY.md),
[P10: committed-чтение t4/t7](PHASE10_BOUNDARY.md),
[P9: live-history mirror](PHASE9_BOUNDARY.md),
[проверки P9](PHASE9_VERIFICATION.md), [P8: чтение сохранённых черновиков из Rust](PHASE8_BOUNDARY.md),
[проверки P8](PHASE8_VERIFICATION.md), [полная карта переноса](FULL_MIGRATION_STATUS.md).
Native journal остаётся транзакционным входом; после durable Rust ACK таблицы
сохранённых peer/topic/composer-черновиков читают проверенный Rust snapshot.
P9 durable mirror history/unsent проверен на реальных локальных enqueue/delete
с перезапуском и внедрённых ошибках; в этом сохранённом срезе история и sender
работали через native. Проверены отсутствие acknowledged NXH1 без создания пустой базы, возврат
исходного файла, финальная пересборка и повторное чтение черновика из Rust.
Native codecs и editor сохранены. Подробные результаты — в отчёте P9.
P10 реализует чтение committed t4/t7 из полного проверенного Rust snapshot,
готового до входа в caller или публикации. Предел — 128 MiB декодированных
ключей/значений и 1 000 000 строк суммарно; это не RSS-лимит. Превышение
удерживает завершение без усечения истории и без native fallback. Native ingress,
кодеки, остальные индексы и sender сохранены; атомарный live enqueue остаётся
следующим этапом. Сборка, enqueue/delete, restart, оба сбоя, отсутствие/возврат базы и прежний
черновик проверены. Все 16 исходных строк истории и семь media-файлов сохранены;
большие аккаунты и атомарная отправка остаются отдельной квалификацией.
P11 сохраняет t11-кандидаты в NXO1 с receipt-barrier перед публикацией.
Общий предел cache теперь относится к t4/t7/t11. Отправщик и media ownership
остаются native; NXO1 не объявляет local enqueue серверной доставкой.
P12 добавляет отдельный durable initial-dispatch admission. Повторная выдача
запрещена; начальная передача использует проверенное сообщение, а не последующее
чтение по mutable ID. Внутренние sender continuations и transport остаются native.
P0–P11 — исторические срезы;
их approvals, визуальный эталон, зависимости, ресурсы и gitlinks не меняются.
Лента сохраняет [границу P4](PHASE4_BOUNDARY.md). Новый checker сначала
проверяет сохранённые P6–P11 патчи, затем точную P12-дельту. Старые
`check_native_phase6.py`…`check_native_phase11.py` проверяют свои исторические checkout.

Сервер реализуется по [заданию backend-разработчику](NEXUS_BACKEND_HANDOFF_RU.md)
и [карте всех 239 ID](NEXUS_BACKEND_HANDOFF_COVERAGE.json). Документ отделяет
действующие локальные контракты от предложенных server API и не подтверждает
настройку доменов, push, signaling или реальную доставку.

После изменения: выполнить проверки, подготовить Apple-библиотеки, пересобрать
native-приложение и отдельно сверить UI. Успех Rust-тестов не подтверждает
внешний вид, аппаратные функции, сервер или готовность TestFlight.
