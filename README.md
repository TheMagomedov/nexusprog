<p align="center">
  <img src="nexus-chat-swift/NexusApp/Assets.xcassets/AppIcon.appiconset/Icon-App-60x60@2x.png" width="72" height="72" alt="Логотип Nexus">
</p>

<h1 align="center">Nexus Chat</h1>
<p align="center">iOS-мессенджер с чатами, звонками, лентой и обсуждениями. Интерфейс на Swift, ядро и локальное хранение на Rust.</p>

| Чаты | Лента | Сообщество |
| :---: | :---: | :---: |
| <img src="nexus-migration/visual-baseline/2026-12-02/chats.png" width="200" alt="Список демонстрационных чатов Nexus"> | <img src="nexus-migration/visual-baseline/2026-12-02/feed.png" width="200" alt="Публикации и реакции в тёмной теме"> | <img src="nexus-migration/visual-baseline/2026-12-02/community.png" width="200" alt="Профиль сообщества и его публикации"> |

Экраны локального режима на iPhone 17 Pro. В ленте один и тот же автор или сообщество сохраняет свою аватарку в публикациях, обсуждениях и профиле.

## Разработка на Windows

`main` — общая точка между компьютерами. На ПК удобно редактировать Swift, разрабатывать Rust и запускать тесты ядра. Сборку iOS и проверку интерфейса выполняет Mac. Backend разворачивается отдельно. Для локального просмотра в симуляторе достаточно клиентского репозитория.

В WSL2 с Ubuntu откройте домашний каталог Linux. Для команд ниже нужны Git, Python 3.11+, системный C-компилятор и rustup. Клонируйте репозиторий с полной историей и тегами — они используются при проверке совместимости.

```sh
cd ~
git clone --branch main https://github.com/TheMagomedov/nexusprog.git
cd nexusprog
rustup toolchain install 1.97.0 --profile minimal --component rustfmt,clippy
git switch -c codex/feed-reading
```

Из корня репозитория запустите проверки ядра и интерфейса для Swift.

```sh
python3 nexus-migration/check_boundary.py --pre-fetch
cargo +1.97.0 fetch --manifest-path nexus-core/Cargo.toml --locked
cargo +1.97.0 fetch --manifest-path nexus-core-ffi/Cargo.toml --locked
python3 nexus-migration/check_boundary.py
cargo +1.97.0 test --manifest-path nexus-core/Cargo.toml --locked --offline --all-targets
cargo +1.97.0 test --manifest-path nexus-core-ffi/Cargo.toml --locked --offline --all-targets
```

Отправьте рабочую ветку командой `git push -u origin HEAD` после коммита и объедините готовое изменение с `main`. Если изменились общие Swift-модули нативной сборки, включите обновлённый зафиксированный снимок исходников в тот же запрос на слияние. [Как устроена нативная сборка](telegram-integration/README.md) · [Пример изменения аватарок с тестом и обновлением снимка](https://github.com/TheMagomedov/nexusprog/commit/10119831fe09cedeabc89fb9e49e03aa509ca243)

## Просмотр на Mac

Для обновления и запуска выполните команду из корня настроенной копии на ветке `main`.

```sh
python3 nexus-migration/preview_main.py
```

Она получает версию из GitHub, подготавливает исходники, собирает приложение и открывает его в Simulator. Выбирается iPhone 17 Pro, с приоритетом уже запущенного устройства. Для выбора конкретного устройства передайте `--device UDID`. Приложение устанавливается поверх существующей локальной версии с тем же идентификатором, сохраняя данные симулятора.

<details>
<summary><strong>Первая настройка нового Mac</strong></summary>

Нужны Mac с Apple Silicon, Xcode 26.5 с iOS Simulator, доступный iPhone 17 Pro, Git, Python 3.11+ и rustup. На новом компьютере клонируйте репозиторий с полной историей, затем подготовьте инструменты и зависимости.

```sh
git clone --branch main https://github.com/TheMagomedov/nexusprog.git
cd nexusprog
rustup toolchain install 1.97.0 --profile minimal --target aarch64-apple-ios-sim
python3 nexus-migration/check_boundary.py --pre-fetch
cargo +1.97.0 fetch --manifest-path nexus-core/Cargo.toml --locked
cargo +1.97.0 fetch --manifest-path nexus-core-ffi/Cargo.toml --locked
python3 nexus-migration/preview_main.py
```

При первом запуске скачиваются нативные зависимости и создаётся кэш сборки. [Подробности сборки и режима просмотра](telegram-integration/README.md)

</details>

## Где что лежит

| Задача | Исходники и документация |
| --- | --- |
| Работа над лентой, комментариями и экранами | [Swift-модули](nexus-chat-swift/Sources) · [Модуль ленты](nexus-chat-swift/Sources/NexusFeed) |
| Хранение, история, черновики и очередь | [Ядро Rust](nexus-core) · [Интерфейс для Swift](nexus-core-ffi) |
| Проверка переноса функций | [Карта функций](nexus-migration/FEATURE_MAP.md) · [Состояние независимой реализации](nexus-migration/INDEPENDENCE.md) |
| Контракт с отдельным сервером | [Требования к backend](nexus-migration/NEXUS_BACKEND_HANDOFF_RU.md) |
| Проверка публикации и пересылки | [Публикация постов](nexus-migration/PHASE30_VERIFICATION.md) · [Пересылка в чат](nexus-migration/PHASE31_VERIFICATION.md) |
| Сборка для тестировщиков | [Инструкция для TestFlight](telegram-integration/TESTFLIGHT.md) |

Текущий iOS-клиент сочетает собственные модули Nexus с закреплённой нативной основой. Перенос на Rust продолжается. Локальный режим показывает интерфейс и работает с данными устройства. Доставку между аккаунтами, звонки и push проверяют отдельно на подключённом стенде.

[Лицензия](LICENSE) · [Происхождение компонентов iOS](telegram-integration/PROVENANCE.md) · [Происхождение компонентов Rust](nexus-core/PROVENANCE.md)
