# Публикация текстового комментария в серверной ленте

Ответ на `POST /feed/commands` с принятым `comment.publish` содержит `MutationResult.id` и `revision`. Клиент запрашивает `GET /feed/posts/{post_id}/comments/{id}` с текущей авторизацией. После подтверждения автора, текста и адресата ответа клиент может очистить отправленную версию черновика. Новый черновик того же обсуждения сохраняется. [Контракт Feed](../server-contracts-20261028/source/docs/IOS_FEED_IMPLEMENTATION_20261023.md)

Если процесс завершился до получения ответа на POST, клиент запрашивает `GET /operations/status` по исходному `operation_id`. В действующем контракте статус `accepted` подтверждает операцию, а схема `OperationReferences` не предоставляет UUID комментария. В этом случае интерфейс сообщает, что операция принята и идентификатор пока недоступен. Клиент сохраняет черновик и запись операции, блокирует повторную отправку и оставляет точное чтение комментария до получения его UUID. [Схемы MutationResult, OperationReceiptStatus и OperationReferences](../server-contracts-20261028/source/contracts/openapi.json)

## Что проверено

1 декабря 2026 года оба сценария прошли на симуляторе iPhone 17 Pro с iOS 26.5. Отдельная оболочка `com.nexus.qa.commentpublication` использовала обычный SwiftUI-композер, SQLite, Rust и авторизованный URLSession с фикстурой на `127.0.0.1`. Продукт для этого прогона — `3b2e684`. Оба сценария проверили подписи VoiceOver при открытии и закрытии панели эмодзи.

| Сценарий | HTTP | POST публикации | Результат после перезапуска |
| --- | ---: | ---: | --- |
| Получен UUID | 20 | 1 | Одно точное чтение. Комментарий виден, следующий черновик восстановлен, очередь пуста. |
| Потерян ответ на POST | 16 | 1 | Один запрос статуса. Сохранены исходный черновик и одна принятая операция с неизвестным UUID комментария. |

Обе проверки SQLite вернули `ok`. SHA-256 сводного протокола `FINAL_FEED_PUBLICATION_GUI.json` — `0b856966c7ac1520f0f27c7b1574eda78cdb1b54496733dbcfbaa6d4471d0684`.

## Повтор на macOS

Из корня репозитория выполните команды для загруженного arm64-симулятора. Переменная `QA_UDID` содержит его UUID. Для каждого запуска используйте новый каталог результатов.

```sh
python3 nexus-migration/feed-publication-ui/runner.py build .local/feed-publication/build
python3 nexus-migration/feed-publication-ui/runner.py test --device "$QA_UDID" --build .local/feed-publication/build --output .local/feed-publication/known --scenario known --prepare-tests
python3 nexus-migration/feed-publication-ui/runner.py test --device "$QA_UDID" --build .local/feed-publication/build --output .local/feed-publication/lost --scenario lost
```

В каждом каталоге результатов появятся `Result.xcresult`, журнал HTTP-запросов и проверенное состояние SQLite. Сценарий `lost` завершает процесс QA-оболочки после принятия команды фикстурой.
