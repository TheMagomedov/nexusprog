# Каталог auth storage: изолированный Rust → FFI → Swift срез

Этот API создаёт или восстанавливает каталог нового хранилища. Он не регистрирует
пользователя, не выполняет HTTP и не включает авторизованный интерфейс. Успешный
результат всегда имеет `capability: catalog_only` и `account_ready: false`.

## Владение и API

`AuthStorageSession` держит SQLite connection и exclusive cooperative lease до
закрытия. SQLite закрывается раньше lease. Второй владелец получает явный Busy;
сырой Executor не передаётся в конструктор и не выдаётся наружу. Каталог, его
операция и immutable object reference восстанавливаются из проверенного Rust
хранилища. Только actual object readback может публиковать SQLite head.

Все команды используют существующий caller-buffer C ABI v1:

| Команда | Назначение |
| --- | --- |
| `server_auth_storage_create` | Только создание нового файла; `path`, `instance[32]`, `owner[16]` |
| `server_auth_storage_open` | Только существующий файл с ожидаемым instance |
| `server_auth_storage_lookup` | Exact `owner + path + instance + mode(create/existing)`; восстановление потерянного open reply |
| `server_auth_storage_call` | Действия внутри живого session handle |
| `server_auth_storage_close` | Освобождение connection/lease без удаления данных |

Действия: `prepare_catalog`, `recover_catalog`, `effect`, `request_read`,
`retry_put`, `object_readback`, `catalog_receipt`. Последнее возвращает metadata
существующего Rust-owned receipt; caller не может изготовить authority.
`object_readback` требует текущий `effect_id`, exact selector и actual bytes.
Поле bytes обязательно, включая явное `null`; Missing никогда не означает commit.

`NexusAuthCatalogStorage` выполняет blocking C/secure-object работу на serial queue.
`prepareCatalog` готовит durable intent; `executeCurrentEffect` исполняет immutable
Put/Read через `NexusImmutableAuthObjects` и передаёт фактический readback Rust.
`reconcile` восстанавливает сохранённый эффект или ту же catalog operation после
потери ответа. `requestRead` и `retryImmutablePut` сохраняют immutable object identity.
`readReceipt` читает metadata, `close` освобождает ресурс. После начала C вызова
cancellation не отбрасывает потенциально committed result. Перед использованием
восстановленного handle единая проверка open/close/deinit требует согласованных
capability, owner state, session и failure fields; невалидный lookup не вызывает Close.
Настоящие closed/failed tombstones закрывают Swift-владельца без обращения к чужому handle.

Owner nonce — process-local idempotency identifier, не credential. Повтор той же
точной open-команды возвращает прежний handle. Изменение path/instance/mode
отклоняется, close оставляет tombstone. Лимит — 64 owner records на процесс, без
удаления старых записей; новый owner при исчерпании получает явный отказ. Общий
лимит живых FFI sessions остаётся 8. Это ограниченный catalog lifecycle.

`readCurrentCatalog()` возвращает список идентификаторов аккаунтов, сохранённый выбор,
ревизию, поколение переключения и признак незавершённого добавления аккаунта. Swift
получает ссылку на объект текущей версии, читает его из хранилища и передаёт байты
Rust. Rust ещё раз сверяет текущую версию в SQLite, проверяет идентификатор объекта,
его хеш и ревизию каталога. При смене версии запрос можно повторить с начала.
Для отсутствующего каталога возвращается ошибка. Подготовленная и ещё не зафиксированная
операция создания каталога сама по себе не делает доступным список аккаунтов.

## Проверки

Существующая обязательная Apple CI ветка вызывает `swift-bridge/run.py`, который
сначала собирает изолированный host archive, затем запускает:

```sh
python3 nexus-migration/server-auth/run.py --catalog-storage-probe \
  --library /absolute/path/to/libnexus_core_ffi.a --ios-typecheck
```

`--ios-typecheck` проверяет Swift 6 для iOS-устройства и симулятора. Девять
групп тестов работают через настоящий C ABI и SQLite. В этих тестах операции
Keychain выполняет тестовый адаптер. Проверки охватывают потерю ответов при
открытии сессии, подготовке и фиксации каталога, повторное чтение и сохранение
объекта, закрытие сессии и перезапуск. Для 12 некорректных ответов поиска
владельца проверено, что другая живая сессия сохраняется. Новая группа проверяет
чтение текущего каталога после потери ответа и повторного открытия базы.
Сборка тестового приложения для macOS 14 проверяет SHA256 архива Rust до и после
компоновки.

Core session, path/coordinator и typed FFI тесты входят в обычные Cargo suites.
Новый модуль FFI разрешён ровно одним source path; effect/dependency/unsafe guards
не расширены. UI, native app target и сервер этим срезом не подключаются.

28 ноября три процесса в iOS Simulator проверили восстановление пустого каталога через
Swift, Rust, SQLite и системный Keychain. Первый процесс добавил и прочитал объект.
Его остановили до фиксации результата в SQLite (`commit_sequence = 0`). Второй процесс
восстановил операцию, дважды прочитал объект и зафиксировал версию 1. Третий прочитал
ту же версию. В двух последних процессах число добавлений равно нулю, SHA256 базы
после второго и третьего процессов совпал. Каталог содержал ноль аккаунтов.

Первоначальная проверка отчёта ожидала 20 байт старого тестового объекта. После
сверки с кодированием пустого каталога в Rust проверен полный объект из 226 байт
по исходным результатам первого запуска. Подготовка операции выполнялась один раз.
Идентификатор запуска `3e9cdc18-3a7e-4fcb-801a-ebd0d9623b71`, SHA256 Swift worker
`93b9ecb4ea5f8a6247f726d57c69048972d2b5384f51fe087701b57426326f16`.
В том запуске SHA256 библиотеки Rust для Simulator был
`a8505794926947197b8696960c72c3b31dfe4651520218f2cfeb113437d36f4b`.

При интеграции обнаружили, что общий флаг SQLite `NOFOLLOW` нарушал создание
старых баз через системный псевдоним родительского пути `/var` на macOS.
Теперь `AuthStorageSession` использует `NOFOLLOW` при создании и повторном открытии
после получения исключительной блокировки. Публичные методы `Executor` сохранили
совместимость с псевдонимами родительского каталога. Оба пути отклоняют ссылку
на сам файл базы. Это изменение выполнено после указанного запуска в Simulator.

## Границы перед production routing

- Trusted private parent 0700, файлы 0600 и согласованное отсутствие rename/replace
  всеми участниками обязательны. Metadata + NOFOLLOW не устраняют hostile TOCTOU.
- Exclusive lifetime — осознанное ограничение; concurrent auth sessions/extensions
  пока не обещаются. Нет неявного shared→exclusive upgrade.
- Любой rollback journal/WAL/SHM останавливает открытие до SQL. Нет auto-repair,
  удаления или qualified hot-journal recovery; исходные bytes сохраняются.
- Требуются проверка FileProtection и восстановления из резервной копии на физическом
  устройстве, а также проверка путей хранилища основной сборки приложения.
- Нет pending-flow integration, adoption activation, refresh/logout и v1 import.
  Каталог не доказывает готовность аккаунта, orphan objects не означают erasure.
- Явный `close` нужен для проверяемого освобождения. Deinit делает best-effort
  narrow cleanup; доставка при завершении процесса не гарантируется.

## Чтение при запуске независимого host

`NexusAccountCatalogRuntime.inspectExistingStore` открывает существующую базу
по каноническому пути и заранее известному 32-байтовому идентификатору установки.
Идентификатор берётся из доверенной конфигурации установки отдельно от базы.
Параметр `accessGroup` должен соответствовать группе Keychain в подписи host.
Одна проверка при запуске использует случайный owner и освобождает блокировку
до возврата результата. Обычный клиент пока использует прежний credential provider.

Результат сохраняет порядок записей каталога, активный ID, версию каталога
и поколение переключения. При незавершённом добавлении аккаунта первым шагом
становится восстановление операции. Для активного ID требуется отдельная проверка
учётных данных. Если активный аккаунт не выбран, host может показать список.
Пустой Rust-каталог требует проверки остальных источников аккаунтов. Ошибка
открытия, чтения или подтверждения закрытия прерывает запуск этого маршрута.

Сборка независимого исполняемого файла для macOS выполняется с готовым
host-архивом Rust. Для чтения системного Keychain исполняемому файлу нужна
подпись с правом доступа к группе соответствующей установки.

```sh
python3 nexus-migration/server-auth/run.py \
  --library /path/to/libnexus_core_ffi.a \
  --build-account-catalog-host /path/to/nexus-account-catalog
/path/to/nexus-account-catalog "$CATALOG_DATABASE" "$CATALOG_EXPECTED_INSTANCE_HEX" "$CATALOG_ACCESS_GROUP"
```

Второй аргумент содержит 64 строчных шестнадцатеричных знака. При успешном
чтении stdout содержит JSON со списком ID и следующим шагом. При ошибке host
завершается с ненулевым кодом без снимка каталога. Сервер, импорт учётных
данных и создание базы в этом маршруте не участвуют.
