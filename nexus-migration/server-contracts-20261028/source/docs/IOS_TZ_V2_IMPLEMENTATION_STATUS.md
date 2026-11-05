# ТЗ iOS v2: изменения backend и границы приёмки

Дата: 2026-10-23. Основание: `Nexus_Backend_Полное_ТЗ_v2_2026-10-22.md`.
Это отчёт об исходниках и изолированных проверках, **не акт полного выполнения
ТЗ и не подтверждение публикации на работающем сервере**.

## Ограничения владельца

- AI исключён, включая распознавание/перевод через AI. Отсутствие трёх старых
  AI HTTP-операций — намеренное изменение, не задача восстановления.
- Лента публична только для авторизованных пользователей Nexus. Анонимной
  публикации или доступа по одной ссылке нет.
- Рабочая база пользователей, ключи, `.env`, сертификаты и Docker volumes
  не редактировались. Реализация не опубликована на рабочем сервере. Тесты используют отдельные случайные
  локальные порты и вновь созданные PostgreSQL-базы с синтетическими данными.
- Новые миграции `0069_feed_public` и `0070_sync_snapshots` добавляют только
  новые таблицы. К рабочей БД они **не применены**. Старую историю миграций,
  включая исторические AI-таблицы, не удаляли и не переписывали.

Отдельно 2026-10-23, после ошибки запуска Docker Desktop, владелец разрешил
исправить запуск без обновления backend. Удалён только остановленный старый
`nexus-message-ai`, который пытался монтировать удалённый provider-конфиг;
`docker rm` выполнен без удаления volumes. Запущены семь уже существующих
контейнеров, без compose up/build и без запуска migrate. Все двадцать запущенных
сервисов достигли healthy; Web на app/apex/www и API readiness вернули HTTP 200.
API остался на `nexuschat/nexus-api:release-20260922-voice2`. Это восстановление
прежней установки, не deploy нового ТЗ и не функциональная приёмка звонков.

## Реализованные изменения

| Область | Что добавлено/исправлено | Точная граница |
| --- | --- | --- |
| Обнаружение контрактов | `GET /public/native-integration`, additive `nativeIntegration` | Capability не является доказательством приёмки на iPhone |
| Ошибки | Безопасный 422, без echo input/OTP/валидаторного контекста; опциональный v2 envelope | Не заменяет все исторические HTTPException во всех маршрутах |
| Сообщения | `expected_revision` для HTTP и WS, общая проверка под row lock, неизменный receipt повтора | Revision относится к истории редактирования текста, initial 0 |
| Журнал событий | Общая сериализация standalone и transactional записи; исправлены доказанные lock-order циклы отзыва сессий/E2EE recovery/legacy preferences | Не превращает все старые post-commit publishers в атомарные writers и не гарантирует отсутствие deadlock во всех доменах |
| Истории | Явная selected audience v2, include/exclude/blocked без расширения до contacts | Клиент обязан отправлять версию новой семантики |
| Звонки | setup revision/ICE TTL, короткое APNs expiry, session/token-bound v2 delivery capability | Legacy credential ещё поддерживается; реальный PushKit/CallKit не проверен |
| Личные возможности | Animated avatar, hidden/locked/closed chats не требуют платного плана | Квоты, ACL, E2EE enablement и бизнес-функции не обходятся |
| Operation lookup | Account-scoped `/operations/status`, только метаданные receipt | Отсутствие означает unknown, а не доказательство отсутствия commit |
| Настройки аккаунта | Отдельные privacy-v2 / notification-settings-v2, expected revision, строгие partial updates, durable receipt и invalidation | Default-off до поддержки нового события всеми активными клиентами; quiet hours/profile revision и все legacy cache consumers не покрыты |
| Лента | Публикации, комментарии, цитаты, реакции, опросы, ответы, подписки, коллекции, роли, жалобы | `FEED_ENABLED=false`; точный контракт — отдельный документ |
| Медиа ленты | Canonical registry, owner/scan/type checks, authenticated live-ACL download | Проверки с настоящим AV/storage и устройствами остаются отдельной приёмкой |
| Пересылка ленты | Canonical source → обычный чат, транзакционная копия и receipt | Отдельная операция на получателя; закрытые/E2EE цели не допускаются |
| Страничные snapshots | Materialized core projections, HMAC account/session binding, revalidation | Не полный snapshot+tail всех полей; отдельный default-off flag |
| Подготовка handoff | Сверка 300 старых операций и перечня 239 функций, изолированный OpenAPI export | Наличие route не означает готовность всей функции |
| AI | Runtime-зависимости не восстановлены; удалены оставшиеся неактивные provider-конфиги | Старые миграции/данные и чужие Docker-ресурсы не удалялись |

## Как читать доказательства

`tools/run_isolated_tests.py` использует пустую рабочую директорию, чистое
окружение и запрет сетевых соединений. Пропуски database/device integration
тестов в таком запуске не следует считать успешной проверкой этих сценариев.

`tools/run_disposable_postgres_tests.py` создаёт отдельный кластер, проверяет
точные маркеры/путь/порт, запускает только его и останавливает после тестов.
Проверяются настоящие транзакции, блокировки, rollback, миграции и конкурентные
повторы. Это не восстановление копии production и не тест реальных ключей.

Версионированные экспортированные OpenAPI/compatibility/feature inventory
находятся в `C:/NexusChat/artifacts/ios-tz-v2-20261023/contracts/`.
Используйте последний зафиксированный снимок, не смешивайте хэши разных запусков.
239 строк inventory — перечень требований; `not_evaluated` не означает PASS.

Снимок `contracts/v2-reviewed-20261023`: 340 HTTP-операций, 297 из 300 старых
сохранены с прежними operation ID; отсутствуют только три намеренно удалённые
AI-операции. Добавлены 43 операции. Это проверка поверхности API, не функций
и не полной типизации: полностью структурированные success DTO обнаружены
только у 85 из 297 сохранённых операций.

Контрольный запуск unit/regression (пустое окружение, сеть запрещена): API
1378 passed / 173 skipped; admin 80 passed / 1 skipped. Пропуски включают
opt-in integration tests, их нельзя засчитывать как пройденные. JUnit сохранён
в `artifacts/ios-tz-v2-20261023/verification-final/` (`api-reviewed.xml`,
`admin-unit.xml`). Единственное предупреждение
API относится к устаревающему сочетанию Starlette TestClient/httpx.
Этот checkpoint дополняется отдельными реальными PostgreSQL-прогонами ниже;
их результаты не складываются с unit suite как уникальное общее число.

Объединённый PostgreSQL-прогон: **115 passed**, кластер
`run-c06f8e2ccba24f13853314aedd0141f3`, `result.json` подтверждает exit 0,
synthetic_only=true, stopped=true. Проверены регистрация/refresh и гонки auth,
сессии, журнал/replay, revision сообщений, Feed/media/forward, core snapshots,
настройки v2, resumable lifecycle и пустая/историческая schema bootstrap.
Это отдельные созданные тестовые базы; рабочий Docker PostgreSQL не использован.

После объединённого прогона добавлена узкая обработка гонки повторной
инвалидации snapshot: PostgreSQL `40001` даёт безопасный повторяемый
`503 snapshot_retry_required`, а не необработанный 500. Проверка snapshot
suite: 17 passed на PostgreSQL, `run-849182a4935b4485bca51e4e6b0b0468`, exit 0,
stopped=true. Старая страница при этом не выдаётся; дальнейшее чтение
инвалидированного snapshot возвращает 409. Итоговый unit-прогон выше выполнен
уже после этой правки. Результаты пересекающихся наборов не суммируются.

## Что остаётся открытым

1. Полный причинно-согласованный snapshot+tail всех доменов, поля reactions,
   read/unread, profile/media projections и все legacy writer paths.
2. Публичные realtime-подписки на ленту, единая версия полномочий, доверенные
   avatar/waveform, полная серверная batch-forward orchestration и offline push
   для новой Feed-forward операции. Это не следует маскировать существованием
   CRUD-маршрутов.
3. Общий command protocol с доказуемым never-accepted, expired receipt,
   восстановлением verify/set-profile после потери ответа, terminal deletion
   recovery и восстановлением deletion ledger из резервной копии.
4. Полный privacy truth-table, profile revision и клиентский settings-v2 rollout, quiet hours
   и проверка всех отложенных push jobs по актуальной policy.
5. Монотонная installation generation, окончательный отказ от legacy call
   credential и атомарная гонка отзыва с каждой call action.
6. Миграция восстановленной копии реальной БД, backup/PITR/RPO/RTO drills,
   эксплуатационные лимиты/нагрузка/SLO и image/commit provenance.
7. Согласованные новые DTO и обработка error/cursor/revision на клиентах;
   реальные iPhone/Android, APNs/FCM/CallKit, TURN и E2EE interop acceptance.

Нельзя объявлять все 239 функций production-ready по unit tests. Нельзя
запускать новый образ поверх старой схемы: readiness честно вернёт 503 даже
при выключенных новых функциях. Следующий эксплуатационный шаг требует
отдельного разрешения владельца, подтверждённого backup и staging rehearsal.

Детальные незакрытые контракты регистрации/удаления:
`IOS_AUTH_DELETION_RECOVERY_GAPS.md`. Точные подтверждённые lock-order сценарии
и пределы исправления: `IOS_JOURNAL_LOCK_ORDER_SCOPE.md`.
