# Nexus: полная передача серверной части и план подключения клиентов

Дата аудита: **22 октября 2026**. Версия документа: **2 — расширенное техническое задание**.
Получатели: backend, platform/SRE, разработчики Rust-ядра, iOS и QA.
Проверенный исходный checkpoint P9: `39409bbc4d04c991e3d32dbc05bc663d2e53c873`.
Срез исходников для расширения документа: **`7859da4ca08b72a46af5907a623e0928d3b955f3`**, включая ограниченную квалификацию P10. Документ самодостаточен для передачи требований: ссылки на репозиторий служат дополнительными источниками; карта 239 функций и реестр 300 исторических HTTP-операций включены ниже.

Документ описывает сервер, необходимый для сохранения всех нынешних возможностей Nexus и их подключения к сети. Он **не утверждает, что сервер, домен, DNS, сертификаты, доставка сообщений или звонки уже настроены**. Проверки доменов и развёртывания в рамках этого документа не выполнялись. P10 переключает чтение t4/t7 на Rust в local preview с ограниченной проверкой приложения: [результаты и ограничения](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/PHASE10_VERIFICATION.md). Native ingress, кодеки, остальные индексы и отправщик сохранены; это не готовая независимая очередь или весь собственный клиент.

Все **239 ID** исходной карты сохранены и перечислены в приложении. Наличие строки означает обязательство проверить сценарий, а не готовность сервера. Дополнительно нужно учитывать найденные вложенные меню, ошибки, платформенные ограничения и новые функции: 239 крупных сценариев не являются исчерпывающим списком каждой ветви кода.

## Как пользоваться документом

1. Backend-разработчик начинает с краткого задания и комплекта сдачи **B27**, затем читает B00–B08 и берёт вертикальный этап B31.7/B22.
2. Для каждой функции находит строку приложения: разделы, пакет серверной приёмки и исходные критерии UI.
3. Уточняет предложенную схему в OpenAPI/event catalog и согласует совместимость с клиентом **до** изменения wire-формата.
4. Передаёт очищенные от секретов доказательства запуска по B23. Только после этого клиентская команда включает соответствующую возможность в staging.
5. Production включается отдельно. Offline preview, демонстрационные аккаунты и пользовательские локальные данные не смешиваются с реальной сессией.

Статусы в документе:

| Метка | Значение |
| --- | --- |
| **ПРОВЕРЕНО ЛОКАЛЬНО** | Есть конкретный результат проверки исходников/host/Simulator с указанной границей |
| **ЕСТЬ В ИСХОДНИКАХ** | Найдена реализация или схема; runtime/deploy этим не доказаны |
| **ИСТОРИЧЕСКИЙ КОНТРАКТ** | Сохранённый документ/снимок прежней интеграции, требующий сверки |
| **ТРЕБУЕТСЯ** | Обязательное целевое поведение для подключения функции |
| **ПРЕДЛОЖЕНО** | Проект структуры/API/инфраструктуры; реализация и утверждение ещё нужны |
| **НЕ ПОДКЛЮЧЕНО** | Нельзя выдавать локальное действие за серверный успех |

Имена предлагаемых endpoint-ов и JSON ниже — проект, если рядом прямо не указано «есть в исходниках». Ни один пример не является токеном, рабочей учётной записью или разрешением на изменение production.

## Навигация по полному ТЗ

Для начала работы: **[что сделать и что передать](#b27)** → [сообщения, лента и медиа](#b28) → [звонки и уведомления](#b29) → [аккаунты и настройки](#b30) → [порядок сдачи](#b31).

| Раздел | Содержание |
| --- | --- |
| [B00](#b00) | Продуктовые правила и граница задачи |
| [B01](#b01) | Что действительно есть сейчас |
| [B02](#b02) | Владение данными и целевая архитектура |
| [B03](#b03) | Окружения, домены, DNS, TLS и публичные ссылки |
| [B04](#b04) | Пакет контракта и совместимость |
| [B05](#b05) | Данные сервера, транзакции и миграции |
| [B06](#b06) | Общий API, типы, ошибки и ограничения |
| [B07](#b07) | Авторизация, профиль, устройства и жизненный цикл сессии |
| [B08](#b08) | История, синхронизация, курсоры и локальное восстановление |
| [B09](#b09) | Реальная очередь, отправка и подтверждения |
| [B10](#b10) | Лента, комментарии и пересылка |
| [B11](#b11) | Группы, каналы, роли и темы |
| [B12](#b12) | Медиа, uploads, downloads, библиотеки и удаление |
| [B13](#b13) | Звонки: signaling, TURN/WebRTC, группы и системный экран |
| [B14](#b14) | Истории, статусы и присутствие |
| [B15](#b15) | Настройки, приватность, поиск и локализация |
| [B16](#b16) | Уведомления: что конкретно сделать backend-разработчику |
| [B17](#b17) | Безопасность, E2EE и удаление аккаунта |
| [B18](#b18) | Модерация, административные функции и защита от злоупотреблений |
| [B19](#b19) | Бесплатные возможности, платежи и дополнительные сервисы |
| [B20](#b20) | Эксплуатация, сборка, наблюдаемость и восстановление |
| [B21](#b21) | Операции: исходные routes и проект новых контрактов |
| [B22](#b22) | Порядок реализации и включения |
| [B23](#b23) | Приёмка и то, что backend-разработчик обязан передать |
| [B24](#b24) | Полное покрытие 239 функций |
| [B25](#b25) | Решения, которые backend-команда фиксирует в своей реализации |
| [B26](#b26) | Источники и проверяемость документа |
| [B27](#b27) | Практическое задание серверному разработчику и комплект для подключения |
| [B28](#b28) | Сообщения, синхронизация, очередь, сообщества, лента и медиа: подробные контракты |
| [B29](#b29) | Исполнимая спецификация звонков, уведомлений и эксплуатации |
| [B30](#b30) | Подробная спецификация аккаунта, приватности, историй и настроек |
| [B31](#b31) | Полная программа сдачи, тестовые данные и последовательность подключения |
| [B32](#b32) | Решения при инцидентах, сохранность данных и передача ответственности |
| [B33](#b33) | Полный реестр исторических HTTP-операций для сверки |

<a id="b00"></a>
## B00. Продуктовые правила и граница задачи

Сохранить текущие экраны, геометрию, анимацию вкладок, пузырьки сообщений, комментарии, редакторы, меню, языки, тёмную/светлую тему и доступность. Сервер подключается через модель/репозиторий и не должен требовать переделки утверждённого вида приложения.

Пользовательская политика Nexus: перечисленные обычные функции предоставляются бесплатно. Сервер не должен возвращать требование платной подписки для emoji-статуса, оформления, реакций, пользовательских emoji, качества историй и других возможностей, которые решено открыть. Бесплатность не отменяет владение чужими данными, членство в закрытом канале, блокировку, срок действия ссылки, системное разрешение камеры или подтверждение доставки. Защита от спама и технические ограничения должны иметь самостоятельные причины и понятные ошибки, не замаскированный paywall.

AI-кнопки и персонажи, ранее убранные из дизайна, сервером обратно не добавляются. Брендинг пользовательских экранов — Nexus. Существующие LICENSE, notices, происхождение зависимостей и архивные доказательства сохраняются; изменение языка реализации или названия не является основанием удалить их.

Коммерческие операции, подарки с реальной стоимостью, платежи, кошелёк и покупки не включать фиктивными ответами. Если функция остаётся `disabled_by_design`, показать честное недоступное состояние. Возможный будущий Nexus Premium — отдельное продуктовое решение, без отъёма уже обещанных бесплатных функций.

<a id="b01"></a>
## B01. Что действительно есть сейчас

| Область | Найденный факт | Практическая граница |
| --- | --- | --- |
| Лента | `nexus-core/src/feed/document/`, `storage/document.rs`, `RustFeedRepository.swift`: собственные локальные правила, сохранение, черновики, комментарии, media ownership | Локальный Rust-документ не является серверной лентой и не даёт публичную ссылку |
| Сложные черновики | P8: committed-чтение точных значений из NXJ1 с durable ACK; native-транзакция остаётся входом изменений | Нет полного собственного редактора/IME/всех codecs; thread runtime в проверенном срезе равен нулю |
| История/очередь | P9: журнал реальных committed-изменений 48 native-таблиц → отдельная Rust NXH1 | На этапе P9 чтение и отправка оставались в прежнем runtime; это проверенное зеркало, не самостоятельный sender. Текущее ограниченное чтение P10 описано следующей строкой |
| Чтение истории P10 | Реальные t4/t7 reads из полного Rust snapshot; enqueue/delete/restart, оба сбоя, отсутствие/возврат базы, сохранность 16 строк и 7 media-файлов проверены | Eligible local preview; cap 128 MiB decoded bytes/1M rows, не RSS-гарантия; большие аккаунты/внешний writer в real UI ещё не квалифицированы; очередь и sender native |
| Проверки P9 | Реальные enqueue/delete и restart, injected failure до/после apply, отсутствие acknowledged Rust-файла, raw parity | Offline-очередь не означает доставку в сеть. 488 исходных, 545 после enqueue и 561 после recovery — сырые записи, а не количество сообщений |
| Сохранность P9 | 15 исходных строк истории и 7 локальных media-файлов сохранили байты/hash; один экран группы сохранил геометрию | Не доказательство всех экранов, всех аккаунтов, аппаратных сбоев и всех вариантов медиа |
| Независимая модель сообщений | `storage/messaging.rs`, `messaging/history.rs`: NXM1, draft→history/outbox в локальной транзакции, idempotency и состояния попыток | Изолированная модель не получает автоматически реальные NXJ1/NXH1 записи и не запускает действующую отправку |
| Сеть Swift | Сохранены `AuthRemoteAPI`, `LiveMessagingRemoteAPI`, `StoriesRemoteAPI`, `CommunitiesRemoteAPI`, `LiveAPIClient` | Наличие адаптера не доказывает подключение текущей native-сборки к серверу |
| Push | `NexusBackendReleasePolicy` содержит два production enrollment-флага `false` | APNs/VoIP включаются только вместе с реальными credentials, privacy и device-проверками |
| E2EE | Есть отдельный исторический Rust E2EE v2 пакет | Он не является доказательством принятого production E2EE или подключения нынешнего core |
| Полный перенос | Реестр содержит 239 функций; независимость приложения и разрешение удалить прежние исходники — `false` | Этот документ не повышает эти статусы |

Источники проверки: [P10](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/PHASE10_VERIFICATION.md), [P9](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/PHASE9_VERIFICATION.md), [P8](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/PHASE8_VERIFICATION.md), [граница P9](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/PHASE9_BOUNDARY.md), [следующий срез](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/PHASE10_READINESS.md), [машинный реестр](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/independence-status.json).

### Сохранённые серверные материалы

В `backend-contract-20260812/normalized/openapi.json` действительно **249 paths / 300 HTTP operations**. SHA256: `6afaeafb463abe8c8fc35b573a02c8d763581d8f1ba72030fbb18dc833b66db0`. В JSON нет поля `servers`. Это статический снимок, а не проверка доступности.

Исторические идентификаторы, совпадающие с `NexusBackendContract.swift`: `nexus-native-backend-delta/1`, contract version `1`, основной WS protocol `2`, event catalog `catalog-v1`. Старые материалы указывают migration head `0061_nexus_party_birthday`; фактический head работающей БД **не установлен этим аудитом**.

В `AppEnvironment.production` записаны REST `https://api.nexus-corp.ru/api`, WS `wss://api.nexus-corp.ru/api/ws` и signaling `wss://api.nexus-corp.ru/api/calls/signal`. Они являются **значениями в коде**, а не подтверждением владения доменом, актуального DNS или исправного TLS. Сентябрьский `docs/backend/NEXUS_BACKEND_FINAL_RELEASE_HANDOFF_RU_2026-09-02.md` и августовский acceptance status использовать как перечень старых требований, не как сегодняшние результаты. Старое сообщение о TLS-сбое тоже не является текущим измерением.

<a id="b02"></a>
## B02. Владение данными и целевая архитектура

**ПРЕДЛОЖЕНО:** модульный сервер с единым versioned контрактом; выбор языка, фреймворка, облака и оркестрации фиксируется отдельно. Предпочтение собственного Rust-кода не доказывает наличие уже работающего Rust-сервера. Не переписывать неизвестный сервер вслепую: сначала получить его репозиторий, commit, миграции и образ.

| Слой | Владеет | Не должен делать |
| --- | --- | --- |
| UI iOS | Отображение, клавиатура, анимация, permissions, выбор/запись/воспроизведение | Назначать server ID, подтверждать доставку по факту нажатия |
| Rust клиента | Локальное хранилище, intent/outbox, проекции, синхронизация, локальные состояния и idempotency | Доверять переданным клиентом полномочиям вместо сервера |
| Сервер домена | Авторитетные права, события, идентичности, revisions, членство, конечные результаты операций | Переписывать локальный черновик без revision-проверки |
| Серверные workers | Durable outbox, обработка медиа, push, индексы, удаление, расписание | Терять задачу после commit или выдавать provider ACK за прочтение |
| Object storage/CDN | Версионированные media objects и производные | Давать постоянный публичный доступ к закрытому вложению |
| Realtime gateway | Авторизация соединения, replay, backpressure | Быть единственным местом хранения сообщения или операции |
| TURN/SFU | Медиа звонков и ограниченные room credentials | Заменять историю сообщений, identity или журнал разрешений |

Границы аккаунта, устройства, сессии и окружения обязательны во всех ключах и очередях. `accountID`, `actorID`, native source epoch и серверный user ID — разные понятия; нельзя связывать их по совпавшей строке. Нужна явная проверяемая привязка после входа.

NXJ1/NXH1/NXM1 — **локальные форматы миграции/хранения**. Не публиковать native row bytes, table IDs и локальные 4 GiB/32 MiB лимиты как публичный API. Wire DTO должен быть независимым, версионированным и иметь собственные согласованные ограничения. Не сериализовать целую локальную БД на сервер при первом входе.

Preview остаётся отдельным namespace без сетевой отправки. Перенос заметки/черновика из demo в реальный аккаунт возможен только отдельным действием с явным назначением, новыми client IDs и без автоматической отправки старой очереди.

<a id="b03"></a>
## B03. Окружения, домены, DNS, TLS и публичные ссылки

Требуются независимые `development`, `staging`, `production`: отдельные БД, buckets, ключи, queues, push credentials и тестовые пользователи. Production данные не копируются в staging без утверждённой процедуры обезличивания. Для каждого окружения передать environment ID и точные origins, а не «тот же сервер, другой токен».

**Предлагаемая таблица, все значения заполняет владелец инфраструктуры:**

| Назначение | Шаблон, не настроенный адрес | Что проверить |
| --- | --- | --- |
| REST | `https://api.<подтверждённый-домен>/<base>` | DNS A/AAAA, SNI, certificate chain/SAN, health, readiness, лимиты |
| Основной WS | `wss://api.<домен>/<base>/ws` | Upgrade, timeout proxy/LB, ping/pong, auth, reconnect, replay |
| Call signaling | Отдельный согласованный WSS path/origin | Аутентификация комнаты, ограничения размеров SDP/ICE, reconnect |
| Media | `https://media.<домен>` | Закрытый origin, подписи, range requests, cache invalidation |
| Публичные ссылки | `https://app.<домен>/...` | Profile/post/comment/invite маршруты, privacy, web fallback |
| TURN | `turn.<домен>` | Публичные адреса, UDP/TCP/TLS, relay-port range, credentials |
| Почта OTP | Подтверждённый sending domain | SPF/DKIM/DMARC, bounce/complaint, реальная доставка |
| Admin/metrics | Непубличный административный origin | SSO/MFA, роли, аудит, ограниченный ingress |

Домен выбирает владелец проекта. До подтверждения нельзя менять AppEnvironment, регистрировать DNS, выпускать production-сертификаты или утверждать, что домен уже куплен. После выбора: предоставить записи DNS и TTL, настроить TLS renewal, проверить IPv4/IPv6, корпоративную сеть, mobile network и провал renewal. Raw IP не является заменой hostname при TLS/SNI.

**Требование проекта:** HTTPS/WSS, согласованная TLS policy, без отключения проверки сертификата или ATS в релизе. TLS защищает транспорт, но не делает содержимое сообщений E2EE; [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446.html) описывает TLS 1.3.

Для Universal Links: определить bundle/team identity и allowlist путей, разместить корректный `/.well-known/apple-app-site-association` на каждом участвующем host; AASA не обслуживается через redirect. Проверить реальный установленный build и web fallback. Это соответствует [Apple TN3155](https://developer.apple.com/documentation/technotes/tn3155-debugging-universal-links).

Публичная ссылка на закрытый пост не должна раскрывать текст/превью до проверки доступа. Invite-токен имеет срок/лимит/отзыв; login QR — одноразовый challenge, привязанный к попытке и устройству, с подтверждением на доверенном устройстве. Декоративный текущий QR с `N` остаётся визуальным контрактом; его локальный payload не превращается сам по себе в вход в аккаунт.

<a id="b04"></a>
## B04. Пакет контракта и совместимость

Сервер возвращает клиентской команде OpenAPI с **именованными** request/success/error схемами; catalogue WS events/operations; JSON fixtures; error catalog; capabilities/limits; правила пагинации/истечения; правила idempotency; таблицу backward compatibility; версии клиента и сервера. Каждый файл имеет checksum, контракт — стабильный ID/version.

Для старых Swift adapters нужен явный compatibility layer или согласованная миграция. Не менять `/api` на `/v1` глобальной заменой: относительные paths, WS handshake, auth и подписанные URL должны проверяться отдельно. Новый проект контракта условно называется `nexus-server/1`; это **предложение**, не уже существующий negotiated ID.

Обязательное обновление приложения должно иметь понятную причину, диапазон build, URL и восстановимый экран. Несовместимый контракт не должен приводить к потере локальных данных. Возможности объявляются по доменам: `enabled`, `unsupported`, `temporarily_unavailable` с reason/version. Флаг не заменяет клиентский адаптер, разрешения пользователя или device-приёмку.

Добавление optional поля совместимо только если все активные decoders действительно его выдерживают. Изменение типа/семантики поля, порядка курсора, auth ownership или event durability — versioned breaking change. Для enum неизвестное значение не превращать в известный успех; сохранять безопасное fallback-представление или потребовать обновление.

<a id="b05"></a>
## B05. Данные сервера, транзакции и миграции

**Предложенная модель:** identity/users/devices/sessions; chats/members/roles/topics; messages/message revisions/reactions/read cursors; command receipts; durable events/server outbox; media/upload sessions/references; feed/posts/comments/votes/collections; stories/views/privacy; calls/participants/events; reports/moderation/audit; preferences; deletion jobs/tombstones. Это логические сущности, не готовая схема БД.

PostgreSQL — возможная основная транзакционная БД; cache/Redis допустимы для ускорения и presence, но не как единственный источник сообщений, receipts или истории replay. Выбор движка подтвердить эксплуатационной моделью. Обязательны уникальные scoped constraints, version checks, foreign-key/эквивалентная целостность и индексы по фактическим запросам.

В одной серверной транзакции: проверить auth/права/revision; проверить или создать idempotency receipt; записать доменную мутацию; назначить последовательность; добавить durable event и задачи outbox. После commit разрешено отвечать `accepted`; публикация WS/push выполняется из durable outbox. Crash между commit и отправкой ответа не должен создавать повтор при retry.

Миграции: versioned forward script, backup до опасного изменения, dry run на копии, backfill с checkpoint, совместимый expand/contract rollout, readiness при schema mismatch, отдельный план восстановления. Нельзя применять destructive migration при старом активном клиенте без согласованного окна/проекции. Все удаления данных должны иметь отдельный смысл retention/privacy, а не быть способом «починить открытие».

<a id="b06"></a>
## B06. Общий API, типы, ошибки и ограничения

Идентификаторы сущностей в JSON — строки с фиксированной схемой; текущие message/chat/sender routes требуют UUID в обозначенных DTO. JSON wire типы нельзя выводить из локальных Rust моделей. В текущем WS protocol v2 `cursor`/`sequence` — неотрицательные **JSON integers Int64**, а не строки; если оба переданы, значения равны. Для чисел больше 2^53 нужен lossless encoder/decoder на каждом backend/JS/proxy hop; нельзя округлять их через floating-point. Проект новых pagination/snapshot tokens использует opaque strings и отдельные поля, не меняет тип существующего WS cursor. Новые revision/counter поля могут быть decimal strings только в новой явно согласованной схеме. UTC timestamps имеют явно заданные единицы, precision и допустимый диапазон; клиентские часы не задают порядок server events. Строка emoji/имя и машинный ID имеют разные правила. Размер текста указывается в UTF-8 bytes/Unicode scalars/UTF-16 units — эти единицы не взаимозаменяемы.

**Предложенный общий результат операции:**

```json
{
  "contract": "nexus-server/1",
  "operation_id": "op-example",
  "status": "accepted",
  "resource_id": "message-example",
  "revision": "7",
  "server_cursor": "opaque-cursor",
  "trace_id": "safe-trace-example"
}
```

Поля/имена согласовать с сохранённым `client_temp_id` и существующими receipts; пример не заменяет текущий wire contract. `opaque-cursor` здесь — иллюстрация нового DTO, не допустимое значение нынешнего WS v2. Точные текущие message/call receipts приведены в B28/B29. `accepted` означает durable commit сервера. Отдельные `delivered`/`read` имеют другую причину и событие. HTTP 202 требует status lookup; тело 200/201 обязано подтверждать ожидаемую сущность/владельца/operation, а не только иметь успешный код.

**Предложенная ошибка:** `code`, безопасное `message`, `retryable`, `trace_id`, optional `retry_after_ms`, `field_errors`, `current_revision`, `operation_status`. Никаких bearer tokens, SDP, ICE, email-кодов, SQL или приватного текста в сообщении ошибки.

| Класс | Семантика клиента |
| --- | --- |
| `unauthenticated` / 401 | Один согласованный refresh; нельзя бесконечно повторять или переносить старую операцию в новый аккаунт |
| `forbidden` / 403 | Недостаточно прав/блокировка/privacy; не считать обязательным logout |
| `not_found` / 404 | Только отсутствие в авторизованной области; не доказательство, что неизвестная отправка не была принята |
| `conflict` / 409 | Тот же key с другим payload, stale revision, другое состояние; вернуть согласованный конфликт |
| `gone` / 410 | Истёкшая ссылка/удалённая сущность, если не раскрывает приватное существование |
| `validation_failed` / 422 | Поля/лимиты; не стирать черновик |
| `rate_limited` / 429 | Retry-after, scoped лимит, bounded backoff; не ложный paywall |
| 5xx / timeout / disconnect | Исход мутации может быть неизвестен: reconcile по стабильному ключу перед повтором |
| `cursor_expired` / `reset_required` | Согласованный snapshot+tail reset без потери локального outbox |
| `unsupported_contract` | Остановить зависимую возможность и сохранить локальные данные |

Все лимиты перечислить в контракте: текст, entities, подписи, вложения/альбом, файл/часть upload, posts/comments, recipients, range/page/frame, max operation batch, TTL и retention. Нельзя просто скопировать локальные FFI limits: текущий Swift HTTP client по умолчанию ограничивает JSON 16 MiB, realtime frame 128 KiB и batch 64; это обнаруженные клиентские пределы, не утверждённые параметры нового сервера.

<a id="b07"></a>
## B07. Авторизация, профиль, устройства и жизненный цикл сессии

Текущий сценарий — email OTP с отдельным профилем. Сервер хранит challenge ID, нормализованный адрес, purpose, expiry, attempt counter и одноразовое потребление. OTP не писать в логи/аналитику; resend имеет задержку и не позволяет перебирать существование аккаунтов. Для существующего пользователя успешная проверка даёт полную сессию и согласованный `/users/me`; новый пользователь сначала получает registration credential, затем завершает `/set-profile`. После полной выдачи сессии «код принят, профиль отсутствует» не считается завершённым входом. Нынешний `/verify-code` посылает email+code без challenge_id; отдельный wire challenge ID требует обновления клиента. Точные DTO и гонки — B30.1–B30.2.

Access/refresh tokens: короткоживущий access, безопасное хранение серверной refresh-семьи, rotation, replay/reuse policy, отзыв устройства и всех сессий. Конкретные TTL и алгоритм подписи — согласуемые параметры, не придуманные в клиенте значения. При параллельном refresh нужен один определённый результат; запоздалый ответ старой account/session generation не меняет текущую сессию.

Logout: сначала барьер сохранения и остановки локальных tasks/outbox для этой сессии, затем согласованный revoke/unregister. Offline logout не должен удалять несохранённый пользовательский контент «для чистоты». Credential deletion failure не равно успешному выходу; повтор должен быть возможен. На сервере revoke должен запрещать новые REST/WS/upload grants и push-binding этого устройства; для активных каналов и уже выданных call/media credentials зафиксировать закрытие/revalidation/expiry и максимальное окно отзыва (B29).

Профиль: user ID отдельно от username и display name; уникальность/смена username, история фото и privacy с revision. Контакты: согласованный lookup/import с consent и минимизацией раскрытия адресной книги; block/report/rename local alias не смешивать с server display name. Preview адресную книгу не загружает.

Двухэтапная проверка/passkeys/login QR — отдельные схемы enroll/verify/revoke/recovery и независимая security-приёмка. Не связывать «локальная биометрия открыла приложение» с успешной серверной аутентификацией.

<a id="b08"></a>
## B08. История, синхронизация, курсоры и локальное восстановление

Требуются initial snapshot и ordered tail с общим watermark. Snapshot привязан к account/device/schema/scope и одному согласованному состоянию, выдаётся страницами. После последней страницы применить события строго после watermark. Нельзя собирать страницы разных revisions и объявлять их одной историей.

История: by-ID, before/after/around-anchor, направление, stable tie-breaker, темы/namespace, альбомы/groups, deleted tombstones, edits, pins, reactions, read cursors, tag/search projections. Вставка нового сообщения или rekey временного ID не должна менять уже просмотренную страницу так, чтобы терялись/дублировались сообщения. Границы дыр/недоступных диапазонов должны быть отличимы от пустой истории.

Проект новых page/snapshot cursors: opaque token, связанный с фильтром, порядком, account/scope, revision/epoch и expiry; `next=null` означает завершение конкретного набора. Пустая промежуточная страница не может бесконечно повторять тот же next token. Совместимость старых endpoints сохраняется отдельно: `/messages/{chat_id}` использует `before` как UUID message ID, `/community/topics/{topic_id}/messages` — date-time; exact window требует UUID first/last message в `older_cursor/newer_cursor` и возрастающий `(created_at,id)` порядок. WS v2 cursor/sequence остаются JSON Int64 по B06/B28. Нельзя сортировать Base64 raw keys как native history order; внутренний P10 read provider решает локальную задачу независимо от wire cursor.

Realtime: durable event ID, cursor, type/schema version, authenticated owner scope, resource/revision и payload либо полные known reconciliation targets. ACK подтверждает только непрерывный локально durable применённый префикс своего account stream; connected head, HTTP success и operation ACK его не продвигают. Duplicate безопасен; gap требует replay. Неизвестное имя события можно подтвердить **только** при заранее объявленном `invalidate_only` fallback с валидными известными targets: в одной локальной транзакции сохранить bounded quarantine metadata, pending REST reconciliation и cursor, не применяя unknown payload как domain state. Unknown без полного fallback, malformed known event и противоречивые metadata блокируют ACK через проблемное событие и требуют documented recovery/reset. Current client отправляет `event_ack`, исторический OpenAPI указывает `client_ack`; backend должен формально устранить это расхождение и проверить scope обоих вариантов. Presence/typing — ephemeral с TTL и не продвигают durable cursor. Детальные fixtures и reset/CAS правила — B28.

При expired cursor: получить reset reason и согласованный snapshot. Сохранить unsent intents, drafts, media references и receipt lookup; не очищать приложение и не пересылать неизвестные старые операции. Задержанные события прежней сессии игнорируются по generation/owner.

Синхронизируемые черновики — отдельная политика. Локальная позиция ввода/scroll может остаться device-local; текстовый draft между устройствами требует revision/conflict и запрета очищать новую версию старым ack. Секретные/эфемерные данные не загружать в облачный draft по умолчанию.

Серверные требования к snapshot/tail не являются заявлением о готовности atomic Rust sync/outbox. Текущий P10 перенос чтения локальной истории не подключает собственный backend и не переводит реальный sender в Rust. Включение каждого нового server adapter требует отдельной приёмки с сохранением локальных drafts, outbox и media.

<a id="b09"></a>
## B09. Реальная очередь, отправка и подтверждения

Перед включением отправки клиент должен завершить следующие после P10 срезы: один атомарный Rust command, который сохраняет immutable composer snapshot, ожидаемый draft witness, history/outbox и operation ID; совместимая native projection получает свой receipt; ровно один sender owner. Независимые успешные записи NXJ1 и NXH1 не образуют атомарную отправку.

**Серверная последовательность:**

1. Получить стабильный `operation_id`/`client_message_id`, chat/thread, content, media IDs, reply/forward/source, schedule и silent flags.
2. По серверной сессии определить владельца; повторно проверить членство, privacy, slow mode и доступ к media. Клиентский `actorID` не выдаёт права.
3. Уникальный key в области аккаунта + canonical payload hash: первый запрос выполняет транзакцию, повтор с теми же байтами возвращает тот же результат, другой payload даёт conflict.
4. Commit message + ID mapping + operation receipt + event/outbox. Только теперь `accepted`.
5. Потерянный ответ восстанавливается authoritative operation lookup. Нельзя после timeout генерировать новый client ID и повторять отправку вслепую.
6. Получатель durable-принимает сообщение, позже явно читает: разные события `delivered` и `read` с описанными multi-device правилами.

Предложенные состояния: `queued → sending → accepted`; definite rejection → `retryable`; unknown outcome → `awaiting_reconciliation`; cancellation допустима только там, где известно, что сервер не принял операцию. Для уже принятого сообщения используется отдельное удаление/отзыв. Текущие Rust модели именно различают неизвестный исход и retryable; сервер обязан предоставить достаточно доказательств для reconciliation.

Operation lookup должен быть линейризуемым относительно принятия данного ключа либо возвращать проверяемый barrier/epoch и состояние `pending/accepted/rejected/unknown`. Eventually-consistent 404 не разрешает повтор. Retention dedup receipts обязан покрывать допустимый offline/retry horizon; при истечении безопаснее отдельное согласование, чем дубликат.

Проверить каждый producer: обычный текст, reply, edit, forward, albums, file/voice/video, scheduled, silent, resend, share extension, бот/inline, secret mode. При ошибке подготовки media или серверном отказе сохранить draft/intent. Пересланные сообщения и комментарии не должны изменять текст источника или подменять его автора.

<a id="b10"></a>
## B10. Лента, комментарии и пересылка

Локальные правила Feed уже есть в Rust и должны сохраниться. Сервер добавляет авторитетные posts/comments/votes/reactions/subscriptions/moderation, а не заменяет текущие UX-сценарии упрощённым списком. Режимы «Для вас» и «Подписки» имеют разные запросы и независимые reading positions.

Сущности: post ID/revision/type/author/community/category/tags/body/entities/ordered attachments/poll/visibility/status; comment ID/post/parent/quote/revision/author/body/media/deleted marker; user reactions, bookmarks/collections, follows, interests, hide/block, accepted answer. На каждую мутацию — idempotency + owner/role check + event.

Пагинация рекомендаций требует стабильного feed session/ranking version; cursor не пересчитывается из offset после каждой новой публикации. Новые посты приходят отдельным watermark/banner и не прыгают в середину текущего scroll. Interests не должны навсегда скрывать остальные темы, если текущая продуктовая логика обещает только ранжирование.

Комментарии: пагинация около точного comment ID, reply/quote, редактирование, tombstone вместо разрушения anchors, реакции, фото/voice, drafts по post ID. Отправка комментария атомарно сохраняет сообщение/attachment references и освобождает только ожидаемую ревизию черновика. Не принимать авторство «официального Nexus» только по display name; официальный канал — серверная identity/роль.

Пересылка содержит тип `feed_post`/`feed_comment`, origin ID, revision, author identity, optional quote, snapshot текста и media references с правами. Право читать исходник проверяется при пересылке и открытии исходной ссылки; скачивание копии проверяется по разрешённому reference целевого сообщения и принятой policy. Запрет пересылки либо разрешённая immutable copy для закрытого источника выбирается явно (B28.5.5). Отзыв доступа/удаление даёт устойчивую недоступную карточку, а не crash или раскрытие закрытого источника. Text fallback сохраняет смысл, но не становится доказательством официального автора. Public URL и deep link должны открывать именно комментарий, если он был источником.

Лайки/reactions — идемпотентное «установить/снять», не ненадёжный счётчик `+1` на каждый retry. При optimistic UI вернуть canonical count и user state с revision. Анимация, blur, размеры кнопок, scroll и расположение composer остаются клиентскими; сервер не управляет геометрией.

<a id="b11"></a>
## B11. Группы, каналы, роли и темы

Модель членства: owner/admin/member/limited/banned + явные permissions, revision, effective time. Проверять права в **каждой** мутации и выдаче media; скрытая кнопка не является защитой. Передача владения, последний owner, удаление/выход, ban/unban и racing admin changes имеют транзакционные правила.

Группы: создание, приглашения, join requests, срок/лимит использования invite, профиль/аватар, slow mode, видимость прошлой истории, auto-delete, topics, pinned threads, moderation. Счётчик uses обновляется атомарно с присоединением; revoke прекращает новые входы, не скрывает уже принятый результат.

Каналы: public/private identity, subscriber state, rights to post/edit/schedule, views/reactions, linked discussion group, channel story permissions. Комментарий к channel post и Feed comment — разные пространства ID, даже если UI одинаков. Статистика не должна раскрывать приватного зрителя вопреки privacy-политике.

Boost/платные права из сохранённого интерфейса не превращаются в обязательную оплату. Функциональные разрешения оформляются capabilities/roles бесплатно в пределах политики Nexus; реальные платежи остаются отдельным закрытым доменом B19.

<a id="b12"></a>
## B12. Медиа, uploads, downloads, библиотеки и удаление

Upload lifecycle: `created → uploading → uploaded → validated → attached`; отдельно `aborted/rejected/expired`. Создание upload имеет idempotency key, owner, expected size/hash/type, expiration. Части имеют offsets/номера, checksum и повторяемый receipt. Complete атомарно проверяет все части; status позволяет восстановить потерянный ответ; abort не удаляет чужой или уже используемый объект.

Не использовать обычный retry `POST /files/upload` как доказанно идемпотентный resumable protocol. Сохранённый foreground endpoint — только исходная точка. Нужны отдельные согласованные create/status/part/complete/abort операции с OpenAPI, лимитами и тестами.

Media object: независимый ID, владелец, immutable content version/hash, mime/size/dimensions/duration, варианты preview/transcode, processing status и references. Сервер проверяет реальный format, размер и разрешение; вредоносный/неподдерживаемый файл получает отказ, а не бесконечный spinner. URL fetch для preview не должен позволять SSRF во внутренние адреса; архивы/документы требуют ресурсных ограничений.

Частный download авторизуется по текущему праву доступа. Краткоживущие signed URLs не логировать; redirect/CDN host allowlist и range/ETag integrity нужны для resume. Expired URL обновляется через авторизованный API. E2EE attachment требует отдельного ciphertext/ключевого контракта: серверный hash plain файла нельзя навязать такому режиму.

References/GC: сохранённый draft/outbox/message/feed/story удерживает media; удаление одного сообщения не уничтожает файл у другого законного reference. Незавершённые uploads очищаются по утверждённому retention, не по случайному локальному таймеру. MediaBox/cache cleanup клиента и удаление серверного оригинала — разные операции.

Покрыть фото/альбомы/видео/voice/circular video/audio/files/PDF/contact/location/live-location/polls/tasks. Для polling/tasks определить versioned content и собственные атомарные действия, а не прятать всё в произвольный текст. Live location имеет owner, stop/expiry/update ordering и право доступа; после окончания не продолжать фоновую отправку.

Стикеры/GIF/custom emoji: catalog version, pack ownership/licensing, files/variants, favorites/recent sync, search cursor, unavailable asset fallback. Поставщик и attribution подтверждаются отдельно; не переносить исторический внешний provider key или лицензию без проверки. Local assets продолжают работать offline.

<a id="b13"></a>
## B13. Звонки: signaling, TURN/WebRTC, группы и системный экран

Backend должен реализовать **три разных части**: авторитетную call state machine; сигнализацию/доставку входящего вызова; медиаинфраструктуру. Успешный REST `start` не означает, что телефон зазвонил или появился звук.

### Команды и состояния

Сущность call: `call_id`, caller, target/chat, participants/devices, type, room/version, creator operation ID, sequence/revision, timestamps, terminal reason. Предлагаемые состояния: `created → ringing → accepted → connecting → active → ended`; ветви `declined`, `busy`, `cancelled`, `missed`, `failed`. Для каждого перехода указать actor, expected revision, timeout и terminal precedence. Это проект доменной модели, а не существующие wire enums: текущий answer ожидает `status=active`, что ещё не доказывает наличие media. Точные поля и ограничения — B29.1–B29.3.

Команды: create/start; fetch/status/by-operation; invite; accept; decline; cancel; leave/end; participant update; reconnect/renew ticket; scheduled create/edit/cancel/join; group permissions; recording start/stop только при явном согласии. Каждая важная команда имеет operation ID и стабильный receipt. Повтор accept после потерянного ответа не создаёт вторую комнату. Поздний push не оживляет завершённый call.

Входящий вызов на нескольких устройствах: сервер назначает одно выигравшее acceptance, отправляет остальным answered-elsewhere; simultaneous accept/end и caller cancel должны сходиться к одной terminal revision. Отказ одного устройства и отказ всего пользователя — явно разные действия, если продукт их различает.

### Signaling

Отдельная авторизованная WSS-сессия с call/participant/device binding. События: offer/answer, trickle ICE, participant joined/left, media-state, reconnect, terminal state. Определить sequence, generation/ICE restart, duplicate handling, max frame/rate, TTL и resync после gap. SDP/ICE — чувствительные данные; не писать их в обычные access/error logs и не отправлять через message push.

Сервер выдаёт краткоживущие room/TURN credentials после проверки членства и call state. Токен одной комнаты не позволяет войти в другую. Logout/revoke/end запрещает новые grants; для уже выданных credentials фиксируются реальный механизм kick/revalidation/expiry и максимальная задержка отзыва (B29.3). Долговременный TURN shared secret никогда не встраивается в приложение.

### Медиаинфраструктура

Развернуть STUN/TURN и проверить relay-only соединение, UDP-blocked fallback, NAT/IPv6/mobile handover. TURN нужен именно для relay, когда прямой путь недоступен; базовый протокол описан в [RFC 8656](https://www.rfc-editor.org/rfc/rfc8656.html). Signaling и media path не являются одним транспортом; обзор стека — [RFC 8825](https://www.rfc-editor.org/rfc/rfc8825.html).

Для групп выбрать SFU/совместимый media service, его pinned version, origin и лицензии; не предполагать наличие уже настроенного поставщика. Предоставить публичные адреса/порты, relay range, NAT mapping, certificate renewal, лимиты rooms/participants/битрейта и нагрузочные результаты. Media worker без постоянного состояния call не может сам решать права moderator/recording.

Камера/mute/route/Bluetooth/speaker/headset/экран регулируются клиентом и permissions; сервер синхронизирует participant state, права и ограничения. Screen sharing требует отдельного трека/lifecycle и системной возможности, а не кнопки, которая возвращает фиктивный успех. Запись звонка: уведомление всем, согласие/права, state transition, storage ownership, retention и доступ к результату.

### Что передать клиенту

Call API + event catalog; fixtures для каждого перехода; TURN credential endpoint/схема срока; room token schema; reconnect protocol; missed-call policy; PushKit payload; provider receipts; тестовые peers; diagnostics без SDP/ключей. История звонков возвращает canonical call ID, участников, направления, timestamps/duration/reason и cursor; delete local history не завершает чужой активный звонок.

**Приёмка A-CALL:** два физических устройства; incoming на заблокированном экране, background/terminated app, одновременный ответ, отказ, missed/cancel, Bluetooth, переключение Wi-Fi↔cellular, relay-only, UDP-blocked, reconnect, network loss, duplicate push, expired ticket, group join/leave/moderation/recording. Отдельно audio/video/screen share. Simulator и mock SDP не заменяют эти проверки.

<a id="b14"></a>
## B14. Истории, статусы и присутствие

История имеет author/channel identity, ordered media, created/expiry, audience rule/revision, interaction regions, archive/profile flags. Целевой полный набор команд: publish/edit/delete/archive/repost/reply/react/view; события обновляют viewer без смены локальной позиции и без повторного воспроизведения одного item. Нынешний `/stories/` — bounded список без передаваемого cursor; close_friends и text publishing не включены автоматически. Точные операции и границы audience — B30.6.

Audience вычисляется сервером на чтении и media access; block/privacy change прекращает новый доступ. View receipt идемпотентен в согласованной области user/device/story; viewer list проверяет права автора и режим приватности. Stealth/качество/прочие открытые функции не требуют Premium, но privacy semantics должны быть однозначными.

Ответ на story создаёт обычный message с typed source и тем же outbox/reconciliation контрактом B09. Story deletion/expiry оставляет безопасный placeholder, не ломает историю чата. Repost/forward проверяет разрешение и rights to media; локальное сохранение не разрешает повторно публиковать закрытое содержимое без права.

Emoji/status: значение, optional expiry, revision и capability; бесплатная установка/снятие, синхронизация своих устройств, отсутствие поддельного verified badge. Presence/last-seen/typing имеют privacy, TTL и ephemeral lifecycle; нельзя выводить точный online по скрытым push receipts. Два demo-status/story остаются тестовыми данными, не реальной активностью официального аккаунта.

<a id="b15"></a>
## B15. Настройки, приватность, поиск и локализация

Разделить **account-synced** (профиль, блокировки, privacy, mute, cloud folders, выбранные preference) и **device-local** (биометрия, разрешения ОС, объём cache, конкретный audio route, scroll/keyboard state по выбранной политике). Сервер не имитирует успешное включение разрешения микрофона/камеры. Системный passcode и биометрические данные остаются на устройстве; отдельный исторический app-lock PIN отправляется verify endpoint по HTTPS, не должен храниться открыто или логироваться. Его device-local замена требует миграции, описанной в B30.8.

Privacy: last seen/photo/phone/email/calls/invites/forwards/stories/read visibility; allow/deny exceptions, blocked peers, effective revision. Операции взаимоисключающих правил должны возвращать canonical rule, а не комбинацию, которую UI не способен показать. Проверить применение прав в search, download, link resolver, events и push, а не только в профиле.

Notification preferences account/chat/channel + per-device enrollment: mute-until, sound, preview, mentions, quiet hours, time zone. Изменение preference синхронизируется, но permission ОС остаётся локальным. Server push отправляется только допустимому устройству и учитывает logout/session generation.

Search: отдельные области messages, chats, public users/groups/channels, feed authors/topics/posts, media links. Целевой расширенный запрос содержит scope, query, filters, cursor/limit; ответ — typed hits, safe highlights, source IDs/revisions и next cursor. Текущий глобальный `/search` передаёт query/type/file/link/date/limit без cursor; новый pagination adapter нужен отдельно (B30.7). Membership/visibility проверяется перед выдачей и при переходе. Индекс не должен показывать уже удалённый закрытый текст после revoke; исправить stale-index race либо вернуть только разрешённый результат.

Языки: native offline catalogue сохраняется. Server stores BCP47 preference/locale при необходимости, отдаёт machine error code и локализуемые параметры. Не отдавать непереводимый технический текст вместо UI error key. RTL, plural forms, часовой пояс, Unicode поиска/username, emoji/entities и accessibility label покрываются клиентскими regression tests. «Все языки» требует конкретного перечня поддержанных локализаций, fallback и completeness report, а не пустых строк для неизвестной locale.

<a id="b16"></a>
## B16. Уведомления: что конкретно сделать backend-разработчику

### Регистрация устройства

Целевая registration model: idempotent register/update/unregister binding, authenticated account/session, stable installation/device ID, platform, token type (`fcm`/`apns`/`voip` по принятой версии), token, topic/bundle/environment, locale, preference version. **Текущий ordinary iOS adapter принимает FCM token для пути FCM→APNs; raw APNs token в него подставлять нельзя.** Прямой APNs — новая согласованная версия; PushKit имеет отдельную регистрацию. Точные текущие bodies и scoped DELETE — B29.4. Токен не является user ID. При смене пользователя на одном устройстве старый binding отзывается до доставки новой сессии; поздний provider response не возвращает его.

Сервер хранит status/token generation/last provider error; invalid token деактивирует только нужную версию. Не включать клиентскую регистрацию в production, пока `NexusBackendReleasePolicy` и реальные entitlement/build/device доказательства не изменены согласованно.

### Обычный message push

После commit сообщения durable server outbox создаёт задачу. Worker проверяет актуальные membership/privacy/mute/session, строит минимальный payload, отправляет provider и сохраняет receipt/retry classification. Предпочтение проекта — минимальный payload для авторизованной синхронизации: тип события, account/event/entity IDs в совместимой форме (B29.5); без message text, secret URL, OTP или auth credentials. Если продукт требует preview, нужна отдельная явно принятая privacy схема, respecting lock-screen preference; нельзя незаметно вернуть старый plaintext payload.

APNs provider authentication требует выделенных серверных credentials; настройка токенов и их срока описана [Apple](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns). Регистрация устройства и выбор окружения проверяются на подписанной сборке, а не по simulator token. Передать клиентской команде topic/environment, безопасные trace IDs и результаты provider responses, но не приватный signing key.

Событие `push sent`/provider accepted не означает delivered/read приложения. Открытие push запускает авторизованную синхронизацию и проверяет доступ; stale/deleted object ведёт в безопасный экран. Collapse/retry policy не должна навсегда скрыть новый непрочитанный диалог. Badge вычисляется по согласованной версии unread state.

### VoIP push

Только для реального incoming call: минимальные call ID/generation/expiry/тип/безопасная caller projection. Клиент выполняет системный incoming lifecycle и авторизованное восстановление состояния согласованно, без обязательного сетевого fetch перед CallKit report; для приложений на iOS 13 SDK и новее Apple связывает обработку VoIP PushKit с CallKit: [документация](https://developer.apple.com/documentation/pushkit/responding-to-voip-notifications-from-pushkit). Не использовать VoIP push для фонового обновления ленты.

Сервер прекращает новые jobs после cancel/end, задаёт короткий expiry и согласует с клиентом duplicate/terminal reconciliation. Уже принятый provider push нельзя гарантированно отозвать: поздний incoming должен корректно завершиться по canonical call state, не возрождать вызов. Повторное приглашение уже ответившего устройства и утечка long-lived call secret исключаются принятой моделью B29. При невозможности доставить push call state/timeout завершается согласованно; отсутствие push не означает, что вызов принят.

### Приёмка A-PUSH

Проверить signed physical iPhone: foreground/background/locked/terminated, denied permission, mute/quiet hours, token rotation, reinstall/new installation, account switch, logout, expired credentials, invalid token, 429/5xx, duplicate provider callback, offline→online, expired/deleted source. Для VoIP отдельно busy/answered elsewhere/caller cancel before delivery и системный экран. Для Android, если он включается, нужны отдельные FCM/device/Doze результаты; iOS evidence на него не переносится.

<a id="b17"></a>
## B17. Безопасность, E2EE и удаление аккаунта

Серверный principal извлекается из проверенной сессии. Все resource IDs, upload IDs, cursors, operation keys и object URLs проверяются на owner/scope; пользовательская строка роли не авторизует admin. Cross-account tests обязательны для REST, WS, workers, object storage, search и call tickets. Rate limits накладываются на account/device/IP/target с защитой от enumeration и без публикации чувствительных логов.

TLS, encrypted storage и E2EE — разные свойства. Для secret chats/E2EE нужны versioned device keys/prekeys, атомарное получение одноразового prekey, verified identity/device change, key rotation/revoke, ciphertext/media format, replay protection и multi-device история. Не проектировать собственную криптографию в этом документе: взять отдельно проверенный протокол/реализацию с учётом лицензий и интероперабельности. Исторический E2EE v2 пакет остаётся исходным материалом; до независимой приёмки capability закрыта. Никакого silent plaintext fallback при crypto error.

Удаление аккаунта: recent-auth/challenge, attempts/expiry, idempotent confirm, durable deletion job и terminal receipt. Повтор после исчезновения user row должен возвращать согласованный завершённый результат, а не навечно невозможный login. Сразу отозвать sessions/tokens; далее удалить/обезличить доменные references по утверждённой политике, обновить search/CDN/events и применить deletion ledger при восстановлении backup. Shared groups/messages требуют описанного авторства/tombstone, чтобы не повредить другим участникам данные. Текущий клиент принимает только HTTP 200 + `status=deleted`; асинхронный 202/job и already-deleted ответы требуют согласованного обновления. Commit отключения аккаунта отличается от physical purge, а lost-response recovery проектируется отдельно (B30.8).

Retention сроков сообщений, media, logs, IP, calls, stories, uploads, receipts и backups задаётся владельцем продукта и инфраструктуры в versioned policy. Этот документ не устанавливает юридические сроки. Logs redacted, доступ операторов минимален и аудируется; secrets хранятся в secret manager/KMS с rotation. Независимые лицензии, notices и SBOM остаются частью поставки.

<a id="b18"></a>
## B18. Модерация, административные функции и защита от злоупотреблений

Reports для user/chat/post/comment/story/media: тип, объект, причина, безопасный контекст, reporter, operation ID. Повторная отправка не создаёт спам-кейсы; receipt показывает принятие обращения, а не уже вынесенное решение.

Moderation case: `open → investigating → decided → appealed → closed`; решение имеет actor, scope, version, reason, effected resources и audit event. Роли moderator/community admin/global admin различны. Обжалование, уведомление автора, отмена ошибочного решения и повторная индексация должны быть частью модели.

Admin UI/API: scoped MFA/SSO, read-only support по умолчанию, отдельные destructive permissions, approvals для чувствительных действий, immutable audit без message plaintext. Доступ «всё бесплатно» не выдаёт администраторские права и не выключает блокировку спама/вредоносных файлов. Тестовая официальная identity не может стать backdoor в production.

Боты/mini apps получают отдельные OAuth-like scopes/подпись launch context/expiry и sandbox; внешние ссылки/HTML не исполняют команды native-клиента. Пока контракт не принят, показывать честную недоступность. Быстрые ответы/команды и scheduling не должны обходить те же права, лимиты и outbox.

<a id="b19"></a>
## B19. Бесплатные возможности, платежи и дополнительные сервисы

Реализовать capability model без subscription check для уже открытых функций Nexus. Список entitlement IDs нужно сверить с нынешним интерфейсом; одинаковая функция в чате, канале, Feed и истории не должна иметь разные скрытые paywall. Технический лимит описывает ресурс/злоупотребление и не меняет обещанную бесплатность.

Реальные деньги, подарки/кошелёк, purchase receipts, комиссионные операции и коммерческое media — отдельный домен, сейчас не включаемый этим заданием автоматически. Если его будут делать: double-entry/эквивалентная денежная целостность, idempotency, verify server notifications, refund/revoke, currency/minor units, reconciliation и platform policy review. Не конвертировать исторические Stars/платные статусы в выдуманный успешный платёж.

Перевод/транскрипция и внешние сервисы: server capability, согласие/передача данных, provider timeout/cancel/quota, статус задачи и retry без повторной тарификации запроса. Их появление не возвращает удалённую AI-кнопку. При отсутствии сервиса сохраняется исходный текст/аудио и честная ошибка, а не сгенерированный «успех».

<a id="b20"></a>
## B20. Эксплуатация, сборка, наблюдаемость и восстановление

Передать backend Git repository/commit, reproducible build, lockfiles, SBOM, image digests, миграции, IaC и environment-specific конфигурацию. Выбор облака/оркестрации делает backend/platform-команда и фиксирует в ADR; не требуется выдумывать Kubernetes или переписывать всю инфраструктуру ради названия стека.

Readiness проверяет schema/ключевые зависимости и не публикует секреты. Liveness не должен перезапускать процесс при каждой краткой недоступности внешнего provider. Graceful shutdown: остановить новые claims, завершить/вернуть lease, сохранить queue/checkpoint, закрыть WS с reconnect hint. Workers используют leases/fencing/idempotency и имеют DLQ/poison handling.

Метрики: latency/errors по операциям; durable outbox lag; accepted→event lag; oldest pending/unknown operations; replay gaps/resets; upload/transcode queue; push outcomes; call setup/relay usage/packet loss; media orphan backlog; DB contention; storage growth; delete jobs. Labels не содержат email/token/message text/SDP/signed URL. Trace ID связывает request/commit/event/worker без раскрытия содержимого.

SLO и capacity фиксируются числами **после выбора нагрузки**, не заявляются измеренными: concurrent users/WS/calls, message rate, media throughput, p95/p99, max recovery lag, RPO/RTO, retention и budget. Нужны realistic payload distributions и длительный soak. Малый demo fixture не доказывает масштабирование.

Backup/PITR: encrypted copies, restore drill на отдельном окружении, проверка checksum/внешних media references, receipt/event continuity и deletion ledger. Restore должен учитывать уже подтверждённые операции; нельзя откатить dedup ledger и повторно принять старую оплату/сообщение. Disaster runbook включает недоступность primary DB, потерю cache, storage outage, revoked provider keys и повреждённую миграцию.

CI: unit/domain/property tests, contract fixtures и generated clients, migration from empty/previous DB, concurrency/fault injection, dependency/security/license audit, production-like staging integration. Deploy canary/rollback versioned; откат binary не равен откату irreversible schema. Любое включение сервиса оставляет immutable sanitized run record.

<a id="b21"></a>
## B21. Операции: исходные routes и проект новых контрактов

### Существующие строки в Swift — только совместимость исходников

Относительные paths ниже взяты из сохранённых adapters. Методы и схемы перед включением сверить с OpenAPI 0061 и реальным backend; это не проверенные production endpoints.

| Адаптер | Paths, найденные в исходниках | Что проверить при подключении |
| --- | --- | --- |
| AuthRemoteAPI | `/send-code`, `/verify-code`, `/set-profile`, `/users/me`, `/users/logout` | OTP profile recovery, rotation, owner, errors и отмену |
| LiveMessagingRemoteAPI | `/messages/`, `/messages/{id}`, `/messages/window/{id}`, `/messages/search`, `/chats/{id}/read`, `/messages/{id}/forward`, `/reactions/{id}` | В разных методах path параметр означает chat ID или message ID; не объединять их по строке маршрута |
| CommunitiesRemoteAPI | `/contacts/`, `/users/search`, `/users/{id}`, `/users/{id}/profile-photos` и community operations в том же файле | Contact privacy, роли, invite, поиск, join и scope |
| StoriesRemoteAPI | `/stories/`, `/stories/users/{id}`, `/stories/{id}/view`, `/reaction`, `/reply`, `/views`, `/stories/me/archive` | Относительные суффиксы, owner, pagination, media lifecycle |
| Media adapters | `/files/upload` | Foreground upload не доказывает resumable/idempotent protocol |
| NotificationSettingsAPI | `/users/me/notification-settings` | Серверная настройка не заменяет permission ОС |
| AccountDeletionAPI | `/users/me/account/deletion/request`, `/confirm` | Durable terminal receipt, повтор после удаления, запрет legacy fallback |

### Требуемая семантическая таблица операций

Ниже **проект**, endpoint names/methods утверждаются в версии контракта. Для всех mutations действуют B05/B06/B09: auth, idempotency, expected revision, event и проверяемый receipt.

| Область/команды | Обязательный запрос | Обязательный ответ/состояние |
| --- | --- | --- |
| Health/readiness/capabilities | Client contract/build/platform/environment | Совместимость, capability versions, limits; readiness без секретов |
| Auth send/verify/resend | Email/purpose/challenge/code/device context | Challenge expiry/retry, session/profile либо typed error |
| Session refresh/revoke/list | Refresh family/session/device/operation | Новая generation или terminal revoke receipt |
| Profile get/update/photo | User identity, expected revision, allowed fields/media | Canonical profile/revision/visibility |
| Contacts/search/block/report | Scope/query/target/reason/cursor | Разрешённые identities, relationship revision/report receipt |
| Chat list/create/update/folder | Chat kind/members/filters/expected revision | Stable chat/folder IDs, ownership/membership и next cursor |
| History page/window/by-ID | Chat/thread/anchor/direction/cursor/limit | Ordered records, revisions/tombstones, boundaries/next/snapshot |
| Message send/lookup | Stable client ID, content/media/reply/schedule, payload hash | Accepted mapping или authoritative pending/rejected/unknown |
| Message edit/delete/forward | Source ID/revision/target/scope/content/operation | Canonical revision/tombstone/forward provenance/receipt |
| Reactions/read/pins | Resource/reaction desired state/read cursor/revision | Idempotent aggregate + own state; canonical monotonic read state |
| Sync snapshot/tail/ack | Device/account/cursor/scope/version | Consistent snapshot/replay/reset reason и durable metadata |
| Draft sync, если включён | Chat/topic/device/revision/content | Canonical revision/conflict; не очищать новый draft старой командой |
| Upload create/status/part/complete/abort | Idempotency/size/hash/mime/offset/owner | Upload ID, next offset/checksum/status, final media ID |
| Download/renew/reference | Media version + authorized context/range | Scoped expiring location/ETag/size или revoked/processing error |
| Feed page/search/interests | Mode/session/cursor/query/topics/author | Stable post IDs/ranking session/next/new watermark |
| Post publish/edit/delete | Draft revision/body/entities/media/type/audience | Post ID/revision/status/event или сохранённая ошибка |
| Comment send/reply/edit/delete | Post/comment/parent/source revision/body/media | Comment ID/revision/tombstone и anchor |
| Feed reaction/vote/bookmark/follow | Resource + desired state/choice/collection | Canonical own state/aggregate/revision |
| Feed forward/link resolve | Origin type/ID/revision/target/rights | Typed snapshot + allowed media references + точный source route |
| Group/channel create/settings | Kind/profile/privacy/members/expected revision | Canonical group/channel/permissions |
| Members/admin/owner transfer | Target/role/permissions/expected version | Membership revision/audit/permission invalidation |
| Invite/join/request/approve | Invite ID/token/target/operation | Accepted/pending/revoked/expired без duplicate membership |
| Topic/archive/auto-delete | Chat/topic/policy/revision | Versioned policy/topic + affected events |
| Call start/status/action | Call/operation/participants/expected revision | Canonical state + scoped ticket, never fake active media |
| Call signaling/reconnect | Call/device/generation/sequence/SDP or ICE | Authorized relay/event or resync; bounded ephemeral data |
| Group call/schedule/record | Role/schedule/consent/track permissions | Participant/recording state + audit и storage owner |
| Story publish/archive/delete | Media/audience/expiry/operation | Story ID/revision/lifecycle |
| Story view/react/reply/repost | Story version/viewer/desired state/source | Privacy-aware receipt, message mapping для reply |
| Status/presence | Value/expiry/revision или ephemeral heartbeat | Canonical status, privacy-filtered TTL presence |
| Preferences/privacy | Expected revision/scoped patch | Canonical rules/revision; permission conflicts явные |
| Search global/scoped | Query/kind/filters/cursor | Authorized typed hits/highlights/next cursor |
| Push binding/settings | Device/session/token version/platform/topic | Idempotent binding/revoke receipt без token в логах |
| Account deletion | Recent auth/challenge/operation | Проект: durable job ID/status/terminal receipt; текущая совместимая форма HTTP200 + status=deleted описана в B30.8 |
| Reports/moderation/appeal | Scope/resource/reason/decision/role/revision | Case status, audit ID, effect events и appeal receipt |
| Bot/mini app/catalogue | Verified actor/scope/expiry/operation | Ограниченный grant/result или unsupported capability |
| Translate/transcribe task | Source media/text ID/consent/locale/operation | Job/status/result/error с cancel и idempotency |

Endpoint без named schema, error states и приёмки не считается реализованной операцией. Из старых 300 HTTP операций составить diff: retain/replace/deprecate/proposed и client binding. Их наличие не отменяет новые Feed/forward/outbox требования.

<a id="b22"></a>
## B22. Порядок реализации и включения

| Этап | Сделать | Выходной результат и запрет преждевременного включения |
| --- | --- | --- |
| 0. Зафиксировать основу | Backend repo/commit/image/schema, diff 0061, новый contract pack, fixture/acceptance | Нет неизвестного «сервер где-то работает»; production не трогать |
| 1. Инфраструктура | Staging origins/DNS/TLS/DB/storage/queue/secrets/mail/metrics/backup | Readiness, восстановление, sanitized deploy receipt |
| 2. Identity | OTP/profile/session rotation/devices/revoke/account switch | Реальные staging users; preview остаётся изолированным |
| 3. Read-only data | Chats/history/profile/media metadata, snapshot/tail | Два клиента читают одно состояние; локальные drafts не теряются |
| 4. Mutations/outbox | Atomic command/receipt/id mapping/reconcile, single sender fence | Только после клиентского Rust ownership gate; offline draft не очищается по timeout |
| 5. Media | Resumable upload/status/attach/download/GC | Voice/video/files после полного lifecycle и потерянных ответов |
| 6. Feed/social | Posts/comments/reactions/votes/forward/groups/channels/topics/search | Все локальные меню имеют согласованный результат/ошибку и source links |
| 7. Notifications | Message push + privacy + lifecycle, потом VoIP | Только signed physical-device evidence, flags включаются отдельным изменением |
| 8. Calls | State/signaling/TURN/1:1, затем SFU/group/screen/recording | Реальный звук/видео на разных сетях, terminal convergence |
| 9. Остальные domains | Stories/status/preferences/moderation/extended capabilities | Отдельные acceptance packs; коммерческие/crypto функции не включаются по флагу без gate |
| 10. Production | Capacity, DR, release artifact, rollout, rollback и alert ownership | Частичное canary включение, сохранённая возможность остановить отправку без удаления данных |

На каждом этапе одновременно поставляются server contract, fixtures, клиентский adapter diff и acceptance record. Серверный разработчик может реализовывать domains параллельно, но порядок подключения клиента сохраняет зависимости. До реальной синхронизации не выдавать local preview за аккаунт с сервера.

<a id="b23"></a>
## B23. Приёмка и то, что backend-разработчик обязан передать

### Общий пакет A-CORE — для каждой серверной функции

Положительный сценарий; отсутствие авторизации; другой аккаунт/роль; malformed/oversized input; duplicate same key; same key/different payload; stale revision; concurrent mutation; server crash до/после commit; потерянный ответ; reconnect/restart; отмена; revoked session; privacy change; idempotent final receipt; сохранность локального draft/outbox/media. Проверить пустой набор, длинный набор и границы pagination. `200 OK` без правильного durable результата не проходит приёмку.

### Доменные пакеты

| ID пакета | Обязательные дополнительные проверки |
| --- | --- |
| A-INFRA | DNS/TLS/WSS всех origins, renewal, readiness/schema mismatch, rollback, restore, environment isolation |
| A-AUTH | OTP expiry/resend/race/attempt cap, immediate profile, refresh family race, offline restore, revoke всех каналов |
| A-SYNC | Snapshot+tail без gaps, duplicates/out-of-order, cursor expiry, unknown event, multi-device convergence, unread/read monotonicity |
| A-SEND | Stable ID до/после reboot, lost ACK reconciliation, no duplicate sends, cancel/unknown states, single sender owner, atomic draft consumption |
| A-FEED | Все режимы/фильтры/anchors, draft conflicts, comment tombstones, desired-state reactions/votes, exact forward source и media rights |
| A-COMMUNITY | Role matrix, last owner/transfer race, invites limit/revoke, join approvals, topic scopes и linked discussions |
| A-MEDIA | Resume/checksum/duplicate part/complete conflict, lost receipt, cancellation, corrupt file, revoked URLs, shared references/GC |
| A-CALL | Физические устройства, state races, CallKit/PushKit, relay-only/UDP-blocked, handover/reconnect, group rights/record consent |
| A-STORY | Expiry/archive/audience change, view privacy, reply/repost/source deletion, status timer и duplicate view |
| A-SETTINGS | Local/account separation, privacy cross-path matrix, notifications и locale fallback, conflict/revoke |
| A-PUSH | Token/session lifecycle, provider failure/retry, denied permission/mute/foreground/background/locked и stale source |
| A-SECURITY | Cross-account REST/WS/storage/workers, no sensitive logs, key/revoke/device change, deletion job/restore-ledger |
| A-ADMIN | Scoped roles, case lifecycle/appeal, immutable audit, no self-granted admin, anti-abuse и безопасное отключение |
| A-EXTENDED | Unsupported capabilities честные; free features без subscription gate; provider retry/cancel; real payments/E2EE закрыты до отдельной приёмки |
| A-UI | Сохранённый визуальный контракт, local-only state, accessibility/RTL/Reduce Motion, navigation/permissions, не ложный server success |

Сценарии, которые по своей сути только UI/local, требуют A-UI и проверки отсутствия ненужного сетевого вызова. Это не пропущенная серверная работа. Для `disabled_by_design` — подтверждение, что сервер не включает функцию обходным путём; для `historical_only` — совместимость архива без возвращения старого интерфейса.

### Передаваемый пакет

Backend должен подготовить и передать:

- Репозиторий/branch/commit, images с digest, migration head до/после, deployment UTC и environment ID.
- Заполненную таблицу origins и DNS/TLS/TURN/CDN/mail/Apple provider конфигурации **без секретов**; отдельно секреты через согласованное защищённое хранилище.
- OpenAPI/event/error/capabilities/limits catalogs с hash и compatibility diff к 0061.
- Request/response/error/event fixtures для всех accepted операций; таблицу 239 ID с фактическими test IDs и результатами, не только номерами разделов.
- Backend unit/integration/concurrency/fault/load reports и точные параметры среды; signed-device отчёты push/calls.
- Instructions to deploy/migrate/rollback/restore/rotate/revoke, owners/on-call, dashboards и alert thresholds.
- Известные ограничения: что выключено, что ещё не реализовано, что не проверено; не скрывать их за `success: true`.
- Тестовые аккаунты/данные и рабочую процедуру создания новых fixture без выдачи production tokens в Git.

Каждый run record: UTC, environment, backend commit/digest, schema/contract hashes, client build/hash, device/OS, scenario ID, ожидаемый/фактический результат, sanitized trace IDs, screenshots только без личных данных, отклонения и ответственный. Документ, написанный раньше теста, не заменяет run record.

### Критерий завершения серверной передачи

Все строки приложения имеют реализованную операцию либо явную local-only/disabled границу; все accepted server domains прошли A-CORE и свой пакет; клиенты согласовали DTO/ошибки/cursors; staging действительно развёрнут; production rollout и rollback воспроизводимы. Включение сети не требует изменения дизайна и не стирает локальные данные. Полная независимость самого клиента — отдельная цель, она не достигается фактом готового backend.

<a id="b24"></a>
## B24. Полное покрытие 239 функций

Ниже исходные ID, названия и критерии из трёх неизменённых каталогов. Каждая строка связана с разделами задания и серверным пакетом приёмки. Исходный статус относится к обнаруженному клиентскому сценарию: `local_implemented`, `source_present_unverified`, `backend_pending`, `disabled_by_design`, `historical_only`; он не является server deployment status.

В таблице сохранены исходные критерии без повышения готовности. Для любой серверной части дополнительно обязателен A-CORE; для UI/local-only части — A-UI и отсутствие лишней сетевой зависимости. Точный target и список доказательств сохраняются в исходных catalogue JSON и coverage JSON рядом. При изменении каталогов coverage должен быть пересобран и снова проверен на 239 уникальных ID.

### AUTH — 15 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **AUTH-001** Приветствие, вход и регистрация по email | `source_present_unverified`; нужен доменный контракт | [B07](#b07); A-CORE, A-AUTH | 1. Собственный экран сохраняет текущую типографику, иллюстративные элементы, порядок шагов и переключение вход/регистрация.<br>2. Переход назад и повторный вход в форму не смешивают режимы; наличие исходника не считается доступным live-сценарием beta. |
| **AUTH-002** Нормализация email и код подтверждения | `source_present_unverified`; нужен доменный контракт | [B07](#b07); A-CORE, A-AUTH | 1. Email нормализуется и валидируется до запроса; допустимый код обрабатывается без потери ведущих нулей.<br>2. Некорректные значения дают локальную понятную ошибку, не запускают запрос и не очищают соседние поля. |
| **AUTH-003** Запрос OTP и повторная отправка | `source_present_unverified`; нужен доменный контракт | [B07](#b07); A-CORE, A-AUTH | 1. Запрос использует выбранный режим и серверный контракт; успех показывает состояние отправленного кода.<br>2. Серверный cooldown и ограничение повторов не обходятся быстрыми нажатиями, сменой экрана или конкурентными задачами. |
| **AUTH-004** Подтверждение кода и состояния ошибок | `source_present_unverified`; нужен доменный контракт | [B07](#b07); A-CORE, A-AUTH | 1. Неверный/истёкший код, отсутствующий аккаунт, занятый email, блокировка и временный сбой различимы.<br>2. Успешный OTP переводит только в подтверждённое сервером состояние; ошибка не даёт доступ к чужому или demo-аккаунту. |
| **AUTH-005** Смена email и перезапуск регистрации | `source_present_unverified`; нужен доменный контракт | [B07](#b07); A-CORE, A-AUTH | 1. Возврат к email отменяет прежний challenge; поздний ответ не восстанавливает старый шаг.<br>2. Перезапуск завершает/очищает соответствующий незавершённый сценарий по текущим правилам и сохраняет понятный путь назад. |
| **AUTH-006** Имя пользователя и отображаемое имя | `source_present_unverified`; нужен доменный контракт | [B07](#b07); A-CORE, A-AUTH | 1. Новый пользователь заполняет валидные username и displayName; занятое имя не закрывает шаг.<br>2. После подтверждённого профиля отображаются данные этого пользователя, не fixture-профиль. |
| **AUTH-007** Восстановление профиля после принятого OTP | `source_present_unverified`; нужен доменный контракт | [B07](#b07); A-CORE, A-AUTH | 1. Если сервер принял OTP и credentials сохранены, но загрузка профиля не завершилась, открывается sessionRecovery.<br>2. Повтор запрашивает профиль и не пересылает уже принятый OTP; таймаут не уничтожает рабочую сессию. |
| **AUTH-008** Восстановление сохранённой сессии и offline-профиля | `source_present_unverified`; нужен доменный контракт | [B07](#b07); A-CORE, A-AUTH | 1. При запуске различаются signedOut, незавершённый challenge/profile setup, authenticated и допустимый offline-профиль.<br>2. Временная сеть/бизнес-ошибка не очищает credentials; подтверждённая ошибка авторизации приводит к контролируемому выходу. |
| **AUTH-009** Безопасное хранение credentials и идентичности устройства | `source_present_unverified`; нужен доменный контракт | [B07](#b07); A-CORE, A-AUTH | 1. Токены сохраняются через защищённый платформенный адаптер и не попадают в описание UI или логи.<br>2. Идентичность устройства устойчива в разрешённом scope; ошибка безопасного хранилища не объявляется успешной авторизацией. |
| **AUTH-010** Выход с барьером сохранения и ошибкой удаления | `source_present_unverified`; нужен доменный контракт | [B07](#b07); A-CORE, A-AUTH | 1. Перед сменой владельца отзываются старые задачи и заканчивается согласованная запись локальных данных.<br>2. Если удалить credentials не удалось, UI сообщает ошибку и не подтверждает ложный успешный выход. |
| **AUTH-011** Отмена конкурентных операций авторизации | `source_present_unverified`; нужен доменный контракт | [B07](#b07); A-CORE, A-AUTH | 1. Двойное нажатие не создаёт два активных запроса; отменённый или устаревший ответ не меняет новый шаг.<br>2. Смена challenge/session generation изолирует таймеры, notice и загрузку профиля. |
| **AUTH-012** Доступность и локализация авторизации | `source_present_unverified`; нужен доменный контракт | [B07](#b07), [B15](#b15); A-CORE, A-AUTH, A-UI | 1. RU/EN показывают понятный шаг, подписи, ошибки и состояние занятости; клавиатура не перекрывает основную кнопку.<br>2. VoiceOver читает поля и сообщения, Dynamic Type сохраняет доступ к отправке/назад, Reduce Motion убирает необязательное движение. |
| **AUTH-013** Запрет реального входа в offline TestFlight | `disabled_by_design`; сохранить выключение до отдельного gate | [B02](#b02), [B07](#b07); A-CORE, A-AUTH, A-UI | 1. Сборка NEXUS_LOCAL_PREVIEW остаётся локальной независимо от launch arguments и не запускает AuthRemoteAPI.<br>2. Ни fixture-профиль, ни флаг персонализации не считаются подтверждённой учётной записью Nexus. |
| **AUTH-014** Шлюз после входа до подключения транспорта | `backend_pending`; нужен доменный контракт | [B02](#b02), [B07](#b07); A-CORE, A-AUTH, A-UI | 1. Успешная Nexus email-сессия не создаёт Telegram/MTProto account и не передаёт токены в старый транспорт.<br>2. Пока независимый серверный адаптер отсутствует, показывается честный экран недоступного транспорта с разрешённым выходом. |
| **AUTH-015** Обязательное обновление и отзыв серверной сессии | `source_present_unverified`; нужен доменный контракт | [B04](#b04), [B07](#b07); A-CORE, A-AUTH, A-SECURITY | 1. Подтверждённое требование обновления/инвалидация отзывает доступ и текущие операции без показа старого аккаунта.<br>2. В offline preview автоматическая проверка обновлений не активируется. |

### NAV — 15 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **NAV-001** Четыре вкладки и сохранение текущего визуального языка | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. Сохраняется порядок Feed → Calls → Chats → Settings при включённой вкладке звонков; настройка showCallsTab, размеры, материалы, safe area и выбранные состояния остаются эквивалентны эталону.<br>2. Переключение и возврат сохраняют собственные состояния экранов; переписывание ядра не заменяет текущий интерфейс унифицированным Rust-рендерером. |
| **NAV-002** Повторный выбор Feed и стабильная геометрия | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. Повторный выбор Feed возвращает к началу без гонки восстановления scroll anchor.<br>2. Отступы слева/справа и положение compose-кнопки не скачут после возврата и повторного выбора. |
| **NAV-003** Поиск, ограниченный текущей вкладкой Feed | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. Нативная кнопка поиска в Feed открывает отдельную Feed-проекцию, а не общий поиск чатов.<br>2. Закрытие сохраняет основную ленту, обновляет общие мутации и не теряет черновики. |
| **NAV-004** Нативные sheets и pushed-экраны SwiftUI | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. Закрытие корректно работает и для sheet-компоновки, и для источника пересылки, размещённого в стеке.<br>2. UIKit-owned presented controller закрывается через системный путь с completion; собственная навигация не теряет исходный стек. |
| **NAV-005** Возврат, отмена и безопасный жизненный цикл пересылки | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. Выход из выбора чата/темы/обзора возвращает в исходный Feed/source screen без фантомных окон.<br>2. Устаревшая подготовка чата, смена сессии, повторное нажатие и уход со вкладки не завершают чужую операцию. |
| **NAV-006** Глобальное оформление и передача темы в собственные модули | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. Изменение темы, языка, шрифта и Reduce Motion доходит до основной ленты, поиска, sheets и обсуждения.<br>2. Каждый новый экран получает актуальное оформление; нет двойного масштабирования шрифта или перетягивания единственного wallpaper view. |
| **NAV-007** Анимация оригинального значка Feed | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. Сохраняются три карточки, компактный размер, тема/tint и согласованные начало/конец анимации при выборе.<br>2. При Reduce Motion виден статический значок; анимация не меняет размер tab bar и контентные inset. |
| **NAV-008** Доступные подтверждения и основные действия | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. VoiceOver получает заголовок, содержание, действия и disabled-состояние подтверждений без изменения внешнего дизайна.<br>2. Кнопки закрытия/сохранения/отправки имеют понятные подписи; действие доступно не только через координату или жест. |
| **NAV-009** Клавиатура, safe area и крупный текст | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. При появлении клавиатуры поле и send-кнопка видимы; скрытие клавиатуры и прокрутка не зависают и не теряют ввод.<br>2. Портрет/ландшафт, iPad и accessibility text size сохраняют доступ к меню, режимам, Close и публикации. |
| **NAV-010** Изолированный offline bootstrap и постоянные demo-данные | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. Запуск beta открывает локальный интерфейс без входа и хранит данные в Application Support/nexus-testflight-preview-v1.<br>2. Повторный запуск не перезаписывает пользовательские локальные изменения fixture seed и не мигрирует старую клиентскую БД. |
| **NAV-011** Demo-истории и локальная персонализация без подмены аккаунта | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. Локальные истории Anna и явно обозначенного demo-канала добавляются, не заменяя существующее содержимое.<br>2. Показ sample-истории или Premium-compatible UI flag не считается серверной публикацией или приобретённым правом. |
| **NAV-012** Отключённые сетевые и фоновые службы offline beta | `disabled_by_design`; сохранить выключение до отдельного gate | [B02](#b02), [B16](#b16); A-CORE, A-UI, A-PUSH | 1. Нет реальной email-авторизации, транспорта сообщений, live calls, APNs/PushKit, analytics startup, StoreKit и automatic updates.<br>2. Загрузка старых экранов не включает отключённую службу; сетевое подключение вводится отдельными проверяемыми этапами. |
| **NAV-013** Системные разрешения по действию пользователя | `local_implemented`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. Фото, камера и микрофон запрашиваются в ответ на соответствующее действие; отказ даёт понятный безопасный результат.<br>2. Отказ/отмена выбора не удаляют текст и ранее выбранные вложения и не включают серверную передачу. |
| **NAV-014** Внутренние ссылки и границы внешних переходов | `local_implemented`; нужен доменный контракт | [B03](#b03); A-CORE, A-UI, A-SECURITY | 1. Строгий внутренний парсер отклоняет неверную схему, повторяющиеся/лишние параметры и чужой scope.<br>2. Открытие ссылки не запускает авторизацию, отправку или удаление и не раскрывает файлы другого аккаунта. |
| **NAV-015** Платформенный релиз: app-only beta и сохранение sandbox | `source_present_unverified`; локальный UI; сохранить границу | [B00](#b00), [B02](#b02); A-UI | 1. В текущей preview-сборке нет extensions, App Groups, APNs, Siri/iCloud entitlement; установка обновляет binary, не стирает sandbox.<br>2. Новая независимая сборка отдельно проверяет подписи, privacy manifest, ресурсы и миграцию данных; исходники/CI не заменяют запуск на устройстве. |

### CHAT — 29 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **CHAT-001** Список локальных демонстрационных чатов и открытие беседы | `local_implemented`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. При автономном запуске видны сохранённые диалоги; открытие «Анна · Демо» и возврат сохраняют выбранную вкладку.<br>2. Сохранить текущие строки списка, аватары, отступы, меню и нативную анимацию перехода; наличие теста в evidence не означает новый прогон. |
| **CHAT-002** История сообщений, группировка пузырей и переход к сообщению | `source_present_unverified`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. История сохраняет порядок, даты, авторов, подписи и визуальную группировку личной беседы, группы и канала.<br>2. Переход к цитируемому сообщению и возврат восстанавливают позицию; большая история подгружается порциями без загрузки всех медиа в память. |
| **CHAT-003** Закрепление, архив, прочитано/непрочитано и массовый выбор в списке | `source_present_unverified`; нужен доменный контракт | [B08](#b08), [B11](#b11); A-CORE, A-SYNC, A-COMMUNITY | 1. Проверить одиночный свайп и массовое действие на выбранных беседах, отмену и сохранение результата после перезапуска.<br>2. Локальные отметки отделены от подтверждения сервером; недоступная синхронизация не обозначается как завершённая. |
| **CHAT-004** Папки и фильтры списка чатов | `source_present_unverified`; нужен доменный контракт | [B08](#b08), [B11](#b11); A-CORE, A-SYNC, A-COMMUNITY | 1. Создание, изменение состава, переименование, порядок и удаление папки не удаляют сами беседы.<br>2. Переключение папок сохраняет выбранный фильтр и позицию; счётчики соответствуют доступной локальной истории. |
| **CHAT-005** Совместное использование папки по приглашению | `backend_pending`; нужен доменный контракт | [B08](#b08), [B11](#b11); A-CORE, A-SYNC, A-COMMUNITY | 1. Создание и открытие ссылки на папку требуют собственного серверного контракта доступа и согласия на присоединение.<br>2. В автономном режиме не выдавать рабочую публичную ссылку и не имитировать вступление. |
| **CHAT-006** Поиск по доступным чатам и сообщениям | `source_present_unverified`; нужен доменный контракт | [B08](#b08), [B15](#b15); A-CORE, A-SYNC, A-SETTINGS | 1. Поиск по локальным текстам, людям и текущей беседе открывает точное совпадение; очистка запроса возвращает прежнее состояние.<br>2. Проверить пустой запрос, отсутствие результатов, RU/EN, отмену и независимость поиска Feed от поиска чатов. |
| **CHAT-007** Глобальный поиск пользователей, публичных групп и каналов | `backend_pending`; нужен доменный контракт | [B08](#b08), [B15](#b15); A-CORE, A-SYNC, A-SETTINGS | 1. Удалённые результаты и разрешение имени пользователя приходят только из собственного сервиса, с пагинацией и обработкой удаления/переименования.<br>2. При недоступном сервере локальные результаты остаются полезными, а удалённый раздел не обещает найденные данные. |
| **CHAT-008** Отправка и получение обычных сообщений, доставка и прочтение | `backend_pending`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. Два реальных клиента обмениваются сообщениями; повтор запроса и переподключение не создают дубликатов.<br>2. Очередь, ошибка, доставлено и прочитано различаются; offline preview не выдаёт локальную запись за доставку собеседнику. |
| **CHAT-009** Ответ, цитирование фрагмента и переход к исходному сообщению | `source_present_unverified`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. Ответ на текст и медиа показывает автора и выбранную цитату; отмена ответа не стирает набранный текст.<br>2. Переход открывает исходное сообщение либо понятное состояние «недоступно»; серверная доставка ответа относится к CHAT-008. |
| **CHAT-010** Пересылка обычных сообщений и выбор адресата | `backend_pending`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. Выбор одного или нескольких допустимых адресатов сохраняет порядок сообщений и настройки подписи/автора; отмена не отправляет.<br>2. Защита от копирования, права получателя и подтверждение отправки соблюдаются; не путать этот маршрут с локальным Feed forward. |
| **CHAT-011** Локальная пересылка публикации/комментария Feed в нативный чат | `local_implemented`; нужен доменный контракт | [B10](#b10), [B09](#b09); A-CORE, A-FEED, A-SEND | 1. Явное подтверждение создаёт локальную карточку источника, заметку и принадлежащие аккаунту фото/видео/аудио; отмена не пишет сообщения.<br>2. Черновик адресата не изменяется; недоступный источник, чужой аккаунт, запрещённый адресат и secret chat отклоняются; сетевой enqueue не вызывается. |
| **CHAT-012** Возврат из карточки к публикации или точному комментарию Feed | `local_implemented`; нужен доменный контракт | [B10](#b10), [B09](#b09); A-CORE, A-FEED, A-SEND | 1. Нажатие ссылки открывает точный источник в том же аккаунте, а Close возвращает в исходный чат.<br>2. Черновик комментария сохраняется; удалённый либо чужой источник открывает состояние недоступности без утечки данных. |
| **CHAT-013** Контекстное меню: выбор, копирование, системная отправка и ссылки | `source_present_unverified`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. Долгое нажатие открывает действия для конкретного сообщения; выделение части текста, копирование и системная отправка используют фактический контент.<br>2. Copy protection и ephemeral ограничения сохраняются; локальный идентификатор не превращается в вымышленную публичную ссылку. |
| **CHAT-014** Редактирование и удаление сообщений | `backend_pending`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. Редактирование текста/подписи/разрешённого медиа сохраняет id, метку изменения и историю ответа; отмена возвращает исходное.<br>2. Удаление для себя и для всех различается, проверяет роль/срок и требует реального серверного подтверждения. |
| **CHAT-015** Закреплённые сообщения и навигация по ним | `backend_pending`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. Закрепление и снятие учитывают права; переход из панели открывает нужное сообщение без потери позиции.<br>2. При удалении/изменении закреплённого сообщения панель обновляется; offline UI не имитирует серверное закрепление. |
| **CHAT-016** Реакции на сообщения и список отреагировавших | `backend_pending`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. Добавление, замена и снятие реакции синхронизируют один голос пользователя и корректный счётчик между клиентами.<br>2. Разрешённый набор реакций, платные реакции и недоступный сервер обрабатываются явно; локальный UI не фабрикует чужие реакции. |
| **CHAT-017** Избранное / сообщения самому себе | `source_present_unverified`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. Чат с собой имеет отдельную историю и черновик; локальное сохранение можно открыть после перезапуска.<br>2. Облачная доступность между устройствами и разделение по источникам принимаются только после интеграции синхронизации. |
| **CHAT-018** Сохранение черновика, языка ввода и позиции истории | `local_implemented`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. Выход из беседы, переход к источнику Feed и возврат не изменяют текст, reply/edit контекст и выбранный язык ввода.<br>2. После фона/перезапуска восстановить сохранённый черновик и позицию для той же беседы и темы; не переносить их в другой аккаунт. |
| **CHAT-019** Пустая беседа с квадратной карточкой Nexus | `local_implemented`; нужен доменный контракт | [B02](#b02), [B08](#b08); A-CORE, A-UI, A-SYNC | 1. Сохранить округлённую квадратную карточку с центральными NEXUS и RU/EN приглашением начать беседу, без маскота и пустой области под него.<br>2. При клавиатуре, малой высоте и крупном тексте карточка вмещается; пользовательские/business introductions не подменяются стандартной. |
| **CHAT-020** Фон, возврат в приложение и память длинной истории | `source_present_unverified`; нужен доменный контракт | [B02](#b02), [B08](#b08); A-CORE, A-UI, A-SYNC | 1. При уходе в фон сохранить draft/scroll и завершить либо приостановить запись согласно состоянию; при возврате не сбрасывать выбранную беседу.<br>2. Прогнать длинную историю и многократное открытие/закрытие: невидимые анимации останавливаются, подписки и медиа освобождаются; текущий аудит не является memory benchmark. |
| **CHAT-021** Настройки уведомлений, звука и mute отдельной беседы | `source_present_unverified`; нужен доменный контракт | [B15](#b15), [B16](#b16); A-CORE, A-SETTINGS, A-PUSH | 1. Локальные выбранные mute/sound/preview значения сохраняются и отображаются последовательно в списке и профиле.<br>2. Реальные push и межустройственная синхронизация проверяются отдельно; текущая TestFlight preview не регистрирует APNs. |
| **CHAT-022** Блокировка, жалоба, удаление и очистка беседы | `backend_pending`; нужен доменный контракт | [B17](#b17), [B18](#b18); A-CORE, A-SECURITY, A-ADMIN | 1. У каждого разрушительного действия есть точная область и подтверждение; отмена сохраняет историю и контакты.<br>2. Блокировка/жалоба/удаление для всех подтверждаются сервером, с понятной ошибкой и без автоматической повторной жалобы. |
| **CHAT-023** Секретная беседа, ключи и эфемерная история | `backend_pending`; нужен доменный контракт | [B17](#b17), [B09](#b09); A-CORE, A-SECURITY, A-SEND | 1. Создание защищённой сессии и сравнение ключей требуют отдельно спроектированного протокола; не заявлять защиту по наличию экрана.<br>2. TTL, очистка ключей, блокировка preview/screenshot и отсутствие обычной пересылки проверяются сквозными сценариями на двух устройствах. |
| **CHAT-024** Боты, inline-результаты, mini apps и быстрые ответы | `backend_pending`; нужен доменный контракт | [B18](#b18), [B19](#b19); A-CORE, A-EXTENDED | 1. Inline-поиск, кнопки бота, открытие приложения и разрешения используют собственный API и подтверждённую идентичность источника.<br>2. Доступ к контактам, оплатам и внешним ссылкам не наследуется из видимой кнопки; offline preview не имитирует ответ бота. |
| **CHAT-025** Перевод текста и расшифровка речи | `backend_pending`; нужен доменный контракт | [B18](#b18), [B19](#b19); A-CORE, A-EXTENDED | 1. Перевод и транскрипция показывают действительный результат с языком, ошибкой и отменой запроса.<br>2. Пока сервис не подключён, не выдавать исходный текст/заглушку за перевод и не обещать расшифровку; offline packs интерфейса — отдельная возможность. |
| **CHAT-026** Изоляция offline preview от реального транспорта | `disabled_by_design`; сохранить выключение до отдельного gate | [B02](#b02), [B08](#b08); A-CORE, A-UI, A-SYNC | 1. Preview никогда не открывает прежний MTProto transport, не посылает push registration и не использует реальные аккаунты для демонстрационных данных.<br>2. Новая реализация различает local-only и connected mode; отсутствие backend остаётся явной границей, а не скрытым успехом. |
| **CHAT-027** Новая личная беседа и выбор контакта | `source_present_unverified`; нужен доменный контракт | [B07](#b07), [B15](#b15); A-CORE, A-AUTH, A-SETTINGS | 1. Открыть новый диалог через compose/contact selector, найти доступного локального собеседника и вернуться без создания пустых дубликатов.<br>2. Разрешение удалённого пользователя и первая фактическая доставка требуют backend; отмена выбора не изменяет текущий чат или draft. |
| **CHAT-028** Профиль собеседника и действия с контактом | `source_present_unverified`; нужен доменный контракт | [B07](#b07), [B15](#b15); A-CORE, A-AUTH, A-SETTINGS | 1. Открыть профиль из заголовка, просмотреть доступные данные/общие материалы, добавить или удалить контакт с понятной областью изменения.<br>2. Системная адресная книга и серверный контакт различаются; permission denial, скрытый номер и недоступный профиль не раскрывают отсутствующие данные. |
| **CHAT-029** Индивидуальная тема и обои беседы | `source_present_unverified`; нужен доменный контракт | [B15](#b15); A-CORE, A-UI, A-SETTINGS | 1. Предпросмотр темы/обоев сохраняет читаемость текущих пузырей и composer в Light/Dark; отмена не заменяет выбранное оформление.<br>2. Локальная персонализация отделена от серверной установки для обоих собеседников; выбор/сброс не подтверждают удалённое изменение без API. |

### COMPOSER — 12 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **COMPOSER-001** Компактный многострочный ввод и клавиатура | `source_present_unverified`; локальный UI; сохранить границу | [B02](#b02), [B09](#b09), [B12](#b12); A-UI, A-SEND, A-MEDIA | 1. Сохранить текущий внешний вид нативного composer: поле около 40 pt, согласованные 44 pt touch targets, attach/emoji/mic/send, плавный рост строк.<br>2. Проверить RU/EN, emoji, IME, selection, аппаратную клавиатуру, поворот, safe area, Dynamic Type и VoiceOver без потери текста. |
| **COMPOSER-002** Форматирование и бесплатные локальные возможности | `local_implemented`; нужен доменный контракт | [B00](#b00), [B12](#b12), [B19](#b19); A-CORE, A-UI, A-MEDIA, A-EXTENDED | 1. Bold/italic/underline/strike/code/link/quote и поддерживаемое rich content сохраняют диапазоны Unicode и доступны без покупки в собственном local fixture.<br>2. Политика бесплатных базовых функций не выдаёт подписку реальным сторонним аккаунтам и не снимает права адресата или реальные платёжные условия. |
| **COMPOSER-003** Emoji, стикеры, GIF и пользовательские emoji | `source_present_unverified`; нужен доменный контракт | [B00](#b00), [B12](#b12), [B19](#b19); A-CORE, A-UI, A-MEDIA, A-EXTENDED | 1. Переключение text/emoji/sticker/GIF сохраняет draft; доступные локальные элементы вставляются и корректно отображаются.<br>2. Поиск, загрузка и синхронизация каталога требуют сервиса; не удалять пользовательские стикеры вместе с запрещёнными системными маскотами. |
| **COMPOSER-004** Подсказки упоминаний, hashtags и команд | `source_present_unverified`; нужен доменный контракт | [B09](#b09), [B15](#b15), [B18](#b18); A-CORE, A-SEND, A-SETTINGS, A-EXTENDED | 1. Выбор локальной подсказки вставляет правильный entity, учитывая курсор и частично введённое слово.<br>2. Удалённые имена/команды не появляются из вымышленных данных; отмена поиска не стирает введённое. |
| **COMPOSER-005** Панели reply, forward, edit и предпросмотр ссылки | `source_present_unverified`; нужен доменный контракт | [B02](#b02), [B09](#b09), [B12](#b12); A-CORE, A-SEND, A-MEDIA | 1. Переход между режимами сохраняет текст и точный источник; cancel панели отменяет только соответствующий режим.<br>2. Удалённый источник и недоступное link preview не ломают отправку обычного текста; сетевой preview не маскируется под локально проверенный. |
| **COMPOSER-006** Долгое нажатие Send, визуальные эффекты и rich preview | `source_present_unverified`; нужен доменный контракт | [B00](#b00), [B12](#b12), [B19](#b19); A-CORE, A-UI, A-MEDIA, A-EXTENDED | 1. Preview соответствует реально подготовленному тексту/медиа и выбранному эффекту; dismiss не очищает draft.<br>2. В local fixture визуальные эффекты не требуют покупки; применение в удалённом сообщении проверяется только вместе с реальной отправкой. |
| **COMPOSER-007** Тихая и отложенная отправка | `backend_pending`; нужен доменный контракт | [B09](#b09); A-CORE, A-SEND | 1. Дата/часовой пояс, отправка сейчас, изменение и отмена расписания согласуются между клиентами и сервером.<br>2. При отсутствии сервера не обещать фоновую доставку; draft остаётся доступным после закрытия picker. |
| **COMPOSER-008** Права отправки, slow mode, блокировки и реальные платежи | `source_present_unverified`; нужен доменный контракт | [B09](#b09), [B11](#b11), [B19](#b19); A-CORE, A-SEND, A-COMMUNITY, A-EXTENDED | 1. Недоступные text/photo/video/file/poll действия объясняют конкретное ограничение адресата; slow mode имеет корректный срок.<br>2. Бесплатная локальная персонализация не отменяет permissions, business/Stars/paid-message условия реального аккаунта; платёж не выполняется без явного согласия. |
| **COMPOSER-009** Rich text: статьи, формулы и расширенный редактор | `source_present_unverified`; локальный UI; сохранить границу | [B02](#b02), [B09](#b09), [B12](#b12); A-UI, A-SEND, A-MEDIA | 1. Расширенный текст, формула и вложения возвращаются в исходный composer без потери структуры и Unicode.<br>2. Preview и итоговый payload совпадают; неподдерживаемые элементы дают явную совместимость/ошибку, а не молча исчезают. |
| **COMPOSER-010** Вставка фото, GIF, видео и sticker data из буфера | `source_present_unverified`; нужен доменный контракт | [B02](#b02), [B09](#b09), [B12](#b12); A-CORE, A-UI, A-SEND, A-MEDIA | 1. Вставка показывает фактическое вложение и допускает отмену; медиа импортируется в собственное account-scoped хранилище.<br>2. Ограничить размер/тип и обработать отказ системного paste permission; чужие файловые пути не принимаются как доверенные. |
| **COMPOSER-011** Отсутствие AI-кнопок и зарезервированного места | `disabled_by_design`; сохранить выключение до отдельного gate | [B00](#b00), [B12](#b12), [B19](#b19); A-UI, A-MEDIA, A-EXTENDED | 1. В обычном, расширенном, caption и reply composer нет AI-кнопки, скрытой hit area или пустого места под неё.<br>2. Удаление AI не меняет доступность форматирования, сохранение draft и расположение оставшихся действий. |
| **COMPOSER-012** Независимые черновики по беседе и теме | `local_implemented`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. Текст, reply, selection и вложения одной беседы не переносятся в другую; смена аккаунта изолирует draft.<br>2. Отмена picker/forward и закрытие источника не очищают draft; сохранение при background выполняется атомарно. |

### MEDIA — 18 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **MEDIA-001** Выбор фото и видео из системной медиатеки | `source_present_unverified`; локальный UI; сохранить границу | [B12](#b12); A-UI, A-MEDIA | 1. Выбрать одно/несколько фото и видео, получить limited Photos access, отменить и вернуться с тем же draft.<br>2. Порядок, ориентация, подпись и реальные media permissions сохраняются; выбор не означает удалённую отправку. |
| **MEDIA-002** Камера: фото и видео | `source_present_unverified`; локальный UI; сохранить границу | [B12](#b12); A-UI, A-MEDIA | 1. Разрешить/запретить камеру, сменить камеру, снять/переснять материал и подтвердить только выбранный результат.<br>2. Запись корректно завершается при фоне/прерывании; камера не включается при простом открытии беседы. |
| **MEDIA-003** Редактирование медиа: crop, поворот, подпись, рисунок и стикеры | `source_present_unverified`; локальный UI; сохранить границу | [B12](#b12); A-UI, A-MEDIA | 1. Crop/rotate/mirror/drawing/caption и undo/redo дают соответствующий preview и экспорт; отмена сохраняет исходник.<br>2. Сохранить оригинал и метаданные отдельно; экспорт больших изображений/видео ограничивает память и допускает отмену. |
| **MEDIA-004** Файлы, системный document picker и сканирование в PDF | `source_present_unverified`; нужен доменный контракт | [B12](#b12); A-CORE, A-MEDIA | 1. Выбор локального файла или скан нескольких страниц создаёт доступный preview/PDF с правильным именем и порядком страниц.<br>2. Security-scoped доступ закрывается после импорта; недоступный iCloud-файл, отказ камеры и превышение размера не теряют draft. |
| **MEDIA-005** Музыка и аудиофайлы как вложения | `source_present_unverified`; нужен доменный контракт | [B12](#b12); A-CORE, A-MEDIA | 1. Аудиофайл импортируется с реальным MIME/длительностью; play/pause/seek работают для полного локального ресурса.<br>2. Системная библиотека и DRM/недоступный файл не обходятся; отправка файла требует CHAT-008. |
| **MEDIA-006** Запись голосового сообщения с preview, паузой и обрезкой | `source_present_unverified`; нужен доменный контракт | [B12](#b12); A-CORE, A-MEDIA | 1. Удержание/lock, pause/resume, прослушивание, trim, discard и send используют один согласованный draft записи.<br>2. Отказ микрофона, interruption, background и закрытие экрана не оставляют активную скрытую запись; send не выдаёт локальный файл за доставку. |
| **MEDIA-007** Круглые видеосообщения | `source_present_unverified`; нужен доменный контракт | [B12](#b12); A-CORE, A-MEDIA | 1. Переключение voice/video, запись, cancel, preview и отправка сохраняют правильные длительность/ориентацию.<br>2. Проверить permissions, interruption и ограничения адресата; реальную удалённую доставку принимать только вместе с CHAT-008. |
| **MEDIA-008** Фотогалерея: открытие, zoom, перелистывание и закрытие | `source_present_unverified`; локальный UI; сохранить границу | [B12](#b12); A-UI, A-MEDIA | 1. Открыть принадлежащее аккаунту локальное фото, pinch/double-tap zoom, перейти к соседнему и закрыть в исходную позицию истории.<br>2. Защищённые/удалённые ресурсы обрабатываются явно; галерея не декодирует одновременно весь альбом в полном разрешении. |
| **MEDIA-009** Видео: playback, seek, скорость, качество и picture-in-picture | `source_present_unverified`; локальный UI; сохранить границу | [B12](#b12); A-UI, A-MEDIA | 1. Локальное видео запускается, останавливается, перематывается и закрывается без потери состояния; PiP возвращает в правильное сообщение.<br>2. Сетевой streaming/quality не объявляется доступным offline; audio session и память освобождаются при окончательном закрытии. |
| **MEDIA-010** Голосовые/музыка: playlist и управление с системного плеера | `source_present_unverified`; локальный UI; сохранить границу | [B12](#b12); A-UI, A-MEDIA | 1. Play/pause/seek/следующий элемент и системные remote controls управляют текущим локальным ресурсом, а не другой беседой.<br>2. Проверить headphones/interruption/background и возврат в приложение; download и серверные play-count/read states не фабрикуются. |
| **MEDIA-011** Сохранение и системный share медиа | `source_present_unverified`; локальный UI; сохранить границу | [B12](#b12); A-UI, A-MEDIA | 1. Экспорт передаёт реальные принадлежащие аккаунту байты и корректный MIME/имя; отмена системного share не удаляет источник.<br>2. Учитывать copy protection, ephemeral media, Photos permission и отсутствие полного файла; не экспортировать чужой private path. |
| **MEDIA-012** Медиакэш, загрузка, отмена и очистка | `source_present_unverified`; нужен доменный контракт | [B12](#b12); A-CORE, A-MEDIA | 1. Локально завершённый ресурс доступен offline; неполный не отображается как готовый, повтор загрузки не создаёт дубликаты.<br>2. Очистка освобождает кэш, не уничтожая пользовательский оригинал/draft; проверять квоты, отмену и восстановление после нехватки места. |
| **MEDIA-013** Общие фото, видео, файлы, музыка и ссылки в профиле беседы | `source_present_unverified`; нужен доменный контракт | [B12](#b12); A-CORE, A-MEDIA | 1. Каждая вкладка показывает только соответствующие сообщения выбранной беседы; нажатие открывает ресурс и точный контекст.<br>2. Фильтры, сортировка и пагинация корректны после удаления/импорта; пустые состояния не содержат маскотов. |
| **MEDIA-014** Отправка контакта и геопозиции, live location | `backend_pending`; нужен доменный контракт | [B12](#b12), [B09](#b09); A-CORE, A-MEDIA, A-SEND | 1. Выбор контакта/координат показывает точный payload и требует явного подтверждения; можно отказаться от permissions.<br>2. Live location требует собственного сервера, времени действия, stop и фоновой политики; offline не показывает вымышленное обновление адресату. |
| **MEDIA-015** Нативные опросы и викторины в сообщениях | `backend_pending`; нужен доменный контракт | [B12](#b12), [B09](#b09); A-CORE, A-MEDIA, A-SEND | 1. Вопрос, варианты, quiz/correct answer, сроки и разрешённые настройки валидируются; голос/отмена/закрытие синхронизируются между клиентами.<br>2. Не путать native poll с работающим локальным Feed poll; отсутствие сервера не создаёт чужие голоса или итоговые результаты. |
| **MEDIA-016** Нативные списки задач в сообщениях | `backend_pending`; нужен доменный контракт | [B12](#b12), [B09](#b09); A-CORE, A-MEDIA, A-SEND | 1. Создание/добавление/редактирование/отметка задач сохраняют авторство и права участника; конфликт обновлений разрешается предсказуемо.<br>2. Маршрут присутствует в исходниках, но local end-to-end не подтверждён; server/premium условия не обходятся чужой подпиской. |
| **MEDIA-017** Просмотр один раз, таймер медиа и защита от копирования | `backend_pending`; нужен доменный контракт | [B12](#b12), [B17](#b17); A-CORE, A-MEDIA, A-SECURITY | 1. Эфемерный ресурс открывается по разрешённому сценарию, истекает и очищает локальный доступ после просмотра/TTL.<br>2. Повторный запуск, пересылка, export и screen capture не обходят политику; отдельная серверная/криптографическая проверка обязательна. |
| **MEDIA-018** Платные медиа, подарки и коммерческие вложения | `backend_pending`; нужен доменный контракт | [B12](#b12), [B19](#b19); A-CORE, A-MEDIA, A-EXTENDED | 1. Коммерческое действие показывает действительную цену/получателя и требует подтверждённого платежа до предоставления доступа.<br>2. В preview нет StoreKit покупки и выдуманного владения; бесплатные локальные UI возможности не дают платный чужой контент. |

### GROUP — 10 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **GROUP-001** Открытие группового чата и отображение участников | `source_present_unverified`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Открыть настоящую локальную/серверную сущность группы и проверить авторов, участников, права и навигацию с сохранением draft.<br>2. Текущий «Команда Nexus · Демо» создаётся как TelegramUser, а не TelegramGroup/групповой канал; этот fixture не доказывает паритет группового чата. |
| **GROUP-002** Создание группы и выбор участников | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Выбрать участников, имя и аватар, подтвердить создание и получить один серверный group id при повторе запроса.<br>2. Отмена не создаёт группу; недоступный сервер/недостаточные права не завершаются фиктивным успехом. |
| **GROUP-003** Профиль группы: имя, описание и изображение | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Уполномоченный участник меняет имя/описание/аватар; все клиенты видят подтверждённое значение.<br>2. Пустое/слишком длинное значение, failed upload и отсутствие роли сохраняют исходные данные и дают понятный отказ. |
| **GROUP-004** Участники, администраторы, приглашение и исключение | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Добавление, удаление, назначение/снятие администратора и ограничения работают в пределах прав текущего участника.<br>2. Отображать реальные роли и результат сервера; повтор действия и изменение роли во время запроса не повышают полномочия. |
| **GROUP-005** Разрешения группы, slow mode и видимость истории | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Настройки отправки текстов/медиа, ограничения участников, slow mode и история для новых членов применяются одинаково у всех клиентов.<br>2. Нельзя обходить запрещённую операцию через альтернативный composer или пересылку; ошибки не сбрасывают остальные настройки. |
| **GROUP-006** Пригласительные ссылки и запросы на вступление | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Создать, скопировать, отозвать ссылку; принять/отклонить конкретный join request с актуальным сроком и лимитом.<br>2. Открытие отозванной/истёкшей ссылки и повторное принятие не создают участие; offline не выпускает рабочие ссылки. |
| **GROUP-007** Темы форума и навигация по веткам | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Создать/переименовать/закрыть/закрепить разрешённую тему, открыть её историю и сохранить отдельный draft/scroll.<br>2. Удаление, права администратора и unread по темам синхронизируются; обычная группа не получает темы без подтверждения изменения типа. |
| **GROUP-008** Автоудаление и очистка истории группы | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Выбранный TTL влияет только на определённую политикой область и сохраняется после перезапуска; участникам виден срок.<br>2. Очистка/TTL учитывают права и серверный clock, не удаляют чужую историю по ошибке и не обещают удаление при offline. |
| **GROUP-009** Выход, удаление группы и общая модерация | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Выход участника отличается от удаления владельцем; подтверждение называет точную группу и последствия.<br>2. Отмена сохраняет участие, повторный запрос идемпотентен; жалобы/блокировки/админские действия требуют собственного сервиса. |
| **GROUP-010** Статистика, boosts и дополнительные серверные настройки | `backend_pending`; нужен доменный контракт | [B11](#b11), [B19](#b19); A-CORE, A-COMMUNITY, A-EXTENDED | 1. Счётчики статистики, boost-права и доступные реакции основаны на серверных данных и роли пользователя.<br>2. Наличие исходного экрана не означает готовность в Nexus; offline не подставляет вымышленные показатели или оплаты. |

### CHANNEL — 9 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **CHANNEL-001** Официальный локальный демонстрационный канал Nexus | `local_implemented`; нужен доменный контракт | [B02](#b02), [B11](#b11); A-CORE, A-UI, A-COMMUNITY | 1. Локальный канал содержит собственную приветственную публикацию и доступную демоисторию; повторный запуск не дублирует их.<br>2. Сохранить маркировку демонстрационного происхождения; verified UI у fixture не является серверной верификацией реального канала. |
| **CHANNEL-002** Создание публичного/частного канала | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Создание канала с названием/описанием и выбором видимости возвращает действительный id и права владельца.<br>2. Занятое имя, отмена, отсутствие сети и повтор запроса не создают несколько каналов либо ложный успех. |
| **CHANNEL-003** Публикации, редактирование и запланированные посты | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Администратор с правом post/edit публикует текст/альбом/опрос, изменяет или удаляет его и управляет расписанием.<br>2. Подписчик не получает редактор отправки без права; просмотры и доставка публикации не фабрикуются offline. |
| **CHANNEL-004** Подписка, отписка и уведомления канала | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Вступление/выход и mute синхронизируют членство и список бесед; закрытый канал требует действительного приглашения.<br>2. Offline browsing локальной истории не подразумевает подписку на сервере или работающие push. |
| **CHANNEL-005** Профиль, публичная ссылка, администраторы и права | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Имя, описание, username, изображение и роли обновляются только авторизованным пользователем и отражаются на другом клиенте.<br>2. Публичная ссылка разрешается собственным сервисом; запрет forwarding/copy и права публикации применяются не только в UI. |
| **CHANNEL-006** Связанная группа обсуждений и комментарии к посту | `backend_pending`; нужен доменный контракт | [B11](#b11), [B10](#b10), [B09](#b09); A-CORE, A-COMMUNITY, A-FEED, A-SEND | 1. Связать разрешённую группу, открыть комментарии конкретной публикации и вернуться к ней с сохранённым draft.<br>2. Членство, ограничения и id ветки проверяются сервером; native channel comments не следует считать реализованными локальными Feed comments. |
| **CHANNEL-007** Просмотры, статистика и разрешённые реакции | `backend_pending`; нужен доменный контракт | [B11](#b11); A-CORE, A-COMMUNITY | 1. Просмотры/реакции/статистика соответствуют реальным данным с доступом по роли и без двойного учёта повторов.<br>2. В preview отсутствие статистики не заменяется декоративными числами; анимация реакции сама по себе не подтверждает голос. |
| **CHANNEL-008** Доходы, Stars, предложения публикаций и коммерческие настройки | `backend_pending`; нужен доменный контракт | [B11](#b11), [B19](#b19); A-CORE, A-COMMUNITY, A-EXTENDED | 1. Денежные балансы, оплаченные предложения и действия имеют отдельный серверный/payment контракт и подтверждённые права.<br>2. Offline preview не покупает, не выводит средства и не создаёт владение; видимые upstream маршруты не считаются работающим Nexus бизнесом. |
| **CHANNEL-009** Истории от имени канала и права публикации | `backend_pending`; нужен доменный контракт | [B11](#b11), [B14](#b14); A-CORE, A-COMMUNITY, A-STORY | 1. Публикация/редактирование/удаление от имени канала проверяет отдельные story rights и отображает правильного автора.<br>2. Локальная демоистория канала остаётся fixture; публикация нового содержимого и boost/server eligibility требуют backend. |

### FEED — 54 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **FEED-001** Режимы «Для вас» и «Подписки» | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Переключение режимов сохраняет текущий вид компактного переключателя; подписки включают выбранных авторов и сообщества.<br>2. Состав и порядок определяются локальными данными; отсутствие серверной рекомендательной модели не выдаётся за персонализацию сервера. |
| **FEED-002** Категории и интересы | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Категории «Технологии», «Дизайн», «Жизнь», «Вопросы» фильтруют публикации и имеют доступное состояние выбора.<br>2. Интересы сохраняются после перезапуска и влияют на локальную выдачу, сохраняя возможность открыть другие категории. |
| **FEED-003** Текстовый поиск публикаций | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Поиск сопоставляет заголовок, текст, автора и темы; очистка возвращает соответствующую выдачу.<br>2. Запоздалый результат предыдущего запроса не заменяет новый; поиск не меняет независимую позицию основной ленты. |
| **FEED-004** Поиск по теме и автору; начальные подсказки | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Выбор темы или автора задаёт явный фильтр по идентификатору; его можно снять.<br>2. Пустой поиск показывает локальные темы, авторов и историю, без фиктивных результатов сетевого поиска. |
| **FEED-005** Недавние поисковые запросы | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Сохраняются не более 20 недавних запросов текущего аккаунта; повтор не создаёт дубликат.<br>2. Выбор повторяет запрос, очистка удаляет историю и переживает перезапуск. |
| **FEED-006** Постраничная загрузка и устойчивые идентификаторы | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Догрузка сохраняет порядок и не дублирует идентификаторы.<br>2. Курсор другого аккаунта или запроса отклоняется; конец списка и ошибка отличаются визуально. |
| **FEED-007** Позиция чтения отдельно для каждого режима | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. После переключения режимов и перезапуска восстанавливается доступный пост своего режима.<br>2. Скрытый, удалённый или исключённый запросом якорь сбрасывается; далёкий допустимый якорь не теряется из-за произвольного лимита страницы. |
| **FEED-008** Баннер новых публикаций и обновление | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Поступившие данные не сдвигают читаемый список без действия пользователя.<br>2. Нажатие баннера применяет новые публикации и обновляет счётчик; повторный выбор вкладки предсказуемо возвращает к началу. |
| **FEED-009** Компактная карточка и раскрытие публикации | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Сохраняются автор, контекст сообщества, категория, время, краткий текст и действия в текущей визуальной иерархии.<br>2. Длинный текст раскрывается без изменения идентификатора поста; пустой необязательный заголовок не оставляет пустую строку. |
| **FEED-010** Реакции на публикацию | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Поддерживаются ❤️, 👍, 🔥, 😂, 😮; у текущего пользователя одна выбранная реакция, доступна смена и снятие.<br>2. Счётчики и совместимость старого heart/isLiked сохраняются; успешная анимация возникает после записи, VoiceOver сообщает выбор и число. |
| **FEED-011** Закладки публикаций | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Добавление и снятие закладки синхронно отражается в карточке и библиотеке.<br>2. Закладка сохраняется после перезапуска в пределах аккаунта. |
| **FEED-012** Коллекции сохранённых публикаций | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Можно создать, переименовать и удалить коллекцию, добавить или убрать пост.<br>2. Обложки, количество и пустое состояние соответствуют содержимому; удаление коллекции не удаляет публикацию. |
| **FEED-013** Автор и сообщество; подписки | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Страница показывает автора либо сообщество и все доступные локальные публикации соответствующего источника.<br>2. Подписка на автора и подписка на сообщество независимы и сразу меняют режим «Подписки». |
| **FEED-014** Скрытие, «Неинтересно» и блокировка автора | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Действия исключают соответствующие публикации из выдачи и сохраняются после перезапуска.<br>2. В интересах можно восстановить скрытые посты, сбросить «Неинтересно» и разблокировать автора. |
| **FEED-015** Создание заметки, медиа, вопроса и опроса | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Каждый формат имеет явные требования; вопрос требует заголовок, медиа — вложение, опрос — валидные варианты.<br>2. Необязательный заголовок обычного поста можно не добавлять; успешная локальная публикация появляется в выдаче и очищает свой черновик. |
| **FEED-016** Редактор текста, форматирование и предпросмотр | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Жирный, курсив, зачёркивание, цитата, список, код и ссылка применяются к выделению, сохраняя остальной текст.<br>2. Предпросмотр показывает фактический текст и вложения; изменение формата не создаёт пустой опрос и не теряет введённый. |
| **FEED-017** Темы и параметры публикации | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Можно выбрать категорию и до пяти непустых тем длиной до 32 символов.<br>2. Заголовок до 140 и текст до 8000 символов проверяются при записи; ошибки не закрывают форму и не теряют ввод. |
| **FEED-018** Постоянный черновик публикации | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Закрытие, смена экрана и перезапуск сохраняют текст, формат, темы, опрос и вложения.<br>2. При ошибке сохранения пользователь остаётся в редакторе; поздний autosave не воскрешает уже опубликованный черновик. |
| **FEED-019** Редактирование и удаление собственного поста | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Автор может менять заголовок, текст, темы и порядок/состав вложений; чужой пост изменить или удалить нельзя.<br>2. После подтверждённого удаления пост исключается из выдач и коллекций; недоступный источник нельзя переслать. |
| **FEED-020** Импорт фото и порядок вложений | `local_implemented`; нужен доменный контракт | [B10](#b10), [B12](#b12); A-CORE, A-FEED, A-MEDIA | 1. Пользователь выбирает фото, видит превью, меняет порядок и удаляет вложения; максимум шесть вложений публикации.<br>2. Файлы копируются в хранилище аккаунта; JPEG/PNG до 12 МБ и общий локальный лимит проверяются, исходный picker URL не сохраняется. |
| **FEED-021** Полноэкранные фотографии | `local_implemented`; нужен доменный контракт | [B10](#b10), [B12](#b12); A-CORE, A-FEED, A-MEDIA | 1. Открывается выбранное фото, доступны листание, подпись, номер страницы, увеличение и возврат.<br>2. Масштаб ограничен; доступные действия увеличения и переключения работают без жестов. |
| **FEED-022** Локальные видео и аудиовложения публикации | `local_implemented`; нужен доменный контракт | [B10](#b10), [B12](#b12); A-CORE, A-FEED, A-MEDIA | 1. MP4/MOV и M4A/MP3/WAV проходят проверку содержимого, размера до 64 МБ и длительности до десяти минут.<br>2. Воспроизведение использует собственный локальный файл; неизвестная waveform не изображается как измеренная. |
| **FEED-023** Опросы и смена голоса | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. При публикации вопрос непустой, вариантов от 2 до 10 без повторов, каждый до 100 символов; вопрос до 300.<br>2. Выбор одного варианта, смена и снятие голоса сохраняют корректные локальные счётчики; черновик не содержит заранее выбранного голоса. |
| **FEED-024** Обсуждение со свёрнутым исходным постом | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Экран открывает нужный пост и комментарии; исходный пост можно раскрыть и свернуть без сброса позиции.<br>2. Вложенный экран-источник имеет доступную кнопку закрытия; обычная sheet сохраняет текущий вариант панели. |
| **FEED-025** Группировка комментариев, даты и время | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Соседние комментарии одного автора в один календарный день с интервалом не более пяти минут группируются без перестановки исходного массива.<br>2. Смена автора/дня, обратная дата и удалённая запись разрывают группу; время и отметка изменения не перекрывают текст. |
| **FEED-026** Текстовый комментарий и атомарная отправка | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Непустой комментарий до 2000 символов создаётся один раз под стабильным ID; повтор операции не дублирует его.<br>2. Запись комментария и очистка отправленного черновика атомарны; ошибка не очищает ввод. |
| **FEED-027** Ответ с цитатой и переход к источнику | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Ответ доступен свайпом и явным пунктом меню; превью цитаты можно отменить.<br>2. Цитата хранит автора и снимок текста из того же поста; нажатие прокручивает к исходному комментарию и временно выделяет его. |
| **FEED-028** Реакции на комментарии | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Набор пяти реакций, переключение и снятие аналогичны публикации; удалённая запись не принимает новые реакции.<br>2. Выбор, счётчик и состояние ожидания записи доступны VoiceOver; ошибка не показывает успешное сохранение. |
| **FEED-029** Редактирование собственного комментария | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Изменить текст может только автор; сохраняются ID, дата создания, вложения и ссылки ответов.<br>2. Успешное изменение получает editedAt и видимую отметку; ошибка оставляет редактор с введённым текстом. |
| **FEED-030** Удаление комментария с устойчивой заглушкой | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Удаление требует подтверждения и права автора; остаётся запись с тем же ID и deletedAt.<br>2. Ссылки/цитаты остаются разрешимыми; удалённый текст и ненужные вложения не выдаются как действующий комментарий. |
| **FEED-031** Принятие ответа на вопрос | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Автор вопроса либо разрешённая роль может принять один ответ и снять отметку.<br>2. Операция для обычного поста, чужого вопроса без прав или недоступного комментария отклоняется. |
| **FEED-032** Черновик комментария отдельно для каждого поста | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Текст, ответ, фото, стикер или голос восстанавливаются у своего поста; не более 20 сохранённых черновиков.<br>2. Устаревшее сохранение после успешной отправки не восстанавливает отправленный черновик; черновик другого поста не изменяется. |
| **FEED-033** Безопасное закрытие и пересылка при незавершённом комментарии | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Перед закрытием или переходом в пересылку сохраняется текущий черновик и позиция; повторное нажатие не запускает второй переход.<br>2. Ошибка сохранения предлагает повтор или явно выбранный выход без последних изменений; автоматического молчаливого удаления нет. |
| **FEED-034** Позиция чтения и баннер новых комментариев | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Для каждого поста сохраняется допустимый comment ID и восстанавливается при возврате.<br>2. Новые чужие комментарии показывают баннер, не сдвигая читаемый список; собственная успешная отправка переводит к своему комментарию без ложного баннера. |
| **FEED-035** Фото в комментариях | `local_implemented`; нужен доменный контракт | [B10](#b10), [B12](#b12); A-CORE, A-FEED, A-MEDIA | 1. Можно приложить до четырёх фото, открыть превью и удалить выбранное до отправки.<br>2. Нельзя смешать фотографии со стикером или голосом; отмена импорта сохраняет остальной черновик. |
| **FEED-036** Локальные стикеры и emoji-панель комментария | `local_implemented`; нужен доменный контракт | [B10](#b10), [B12](#b12); A-CORE, A-FEED, A-MEDIA | 1. Панель позволяет вставить emoji или выбрать один из восьми локальных стикеров с постоянным ID; выбранный стикер можно убрать.<br>2. Локальные изображения не выдаются за серверный каталог; смена панели не теряет текст или ответ. |
| **FEED-037** Запись, отмена и воспроизведение голосового комментария | `local_implemented`; нужен доменный контракт | [B10](#b10), [B12](#b12); A-CORE, A-FEED, A-MEDIA | 1. Микрофон запрашивается по действию; запись до двух минут можно остановить, прослушать и удалить или отменить.<br>2. Моно AAC до 4 МБ и waveform до 96 отсчётов проверяются; фон/прерывание/ошибка не отправляют запись автоматически. |
| **FEED-038** Контекстные действия и доступный эквивалент жестов | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Для комментария доступны ответ, реакция, пересылка, копирование и разрешённые собственные действия.<br>2. Действия не доступны во время защищённого перехода/отзыва сессии; свайп и долгое нажатие имеют доступную альтернативу. |
| **FEED-039** Структурированный снимок для пересылки | `local_implemented`; нужен доменный контракт | [B10](#b10), [B09](#b09), [B03](#b03); A-CORE, A-FEED, A-SEND | 1. Снимок публикации или комментария содержит источник, автора, контекст поста, фактический текст, цитату и вложения.<br>2. Незавершённый черновик никогда не входит в payload; изменение источника после выбора требует повторной проверки. |
| **FEED-040** Нативный выбор получателя и просмотр перед пересылкой | `local_implemented`; нужен доменный контракт | [B10](#b10), [B09](#b09), [B03](#b03); A-CORE, A-FEED, A-SEND | 1. Выбирается доступный для записи чат и при необходимости тема форума; перед записью есть обзор и необязательное сообщение.<br>2. Отмена на любом шаге ничего не отправляет; запись возможна только по явному Send в актуальной сессии. |
| **FEED-041** Локальная пересылка с оригинальными вложениями | `local_implemented`; нужен доменный контракт | [B10](#b10), [B09](#b09), [B03](#b03); A-CORE, A-FEED, A-SEND | 1. Карточка источника и принадлежащие аккаунту байты фото/видео/аудио записываются в изолированный локальный чат; стикер преобразуется в изображение.<br>2. Существующий черновик получателя сохраняется; локальная вставка не выдаётся за сетевую доставку и не создаёт сетевую очередь. |
| **FEED-042** Открытие пересланного поста или точного комментария | `local_implemented`; нужен доменный контракт | [B10](#b10), [B09](#b09), [B03](#b03); A-CORE, A-FEED, A-SEND | 1. Внутренняя ссылка разрешается только для своего account scope; открывает правильный пост и при наличии comment ID выделяет нужный комментарий.<br>2. Закрытие возвращает в исходный чат с сохранённым черновиком комментария; внешние, неоднозначные, чужие или удалённые источники отклоняются. |
| **FEED-043** Совместимый текстовый маршрут пересылки | `source_present_unverified`; нужен доменный контракт | [B10](#b10), [B09](#b09), [B03](#b03); A-CORE, A-FEED, A-SEND | 1. Если используется старый String callback, выдерживается лимит и текущий состав черновика получателя, исходный текст не перезаписывается.<br>2. Текстовый маршрут не заявляет перенос бинарных вложений и не отправляет сообщение сам. |
| **FEED-044** Жалоба и локальный журнал | `local_implemented`; нужен доменный контракт | [B10](#b10), [B18](#b18); A-CORE, A-FEED, A-ADMIN | 1. Можно выбрать причину и комментарий до 1000 символов; повторная открытая жалоба на тот же пост ограничена.<br>2. UI ясно сообщает о локальном журнале, не о доставке в поддержку; запись ошибки не закрывает форму. |
| **FEED-045** Модерация, решение и обжалование | `local_implemented`; нужен доменный контракт | [B10](#b10), [B18](#b18); A-CORE, A-FEED, A-ADMIN | 1. Разрешённый модератор видит жалобу, оставляет обязательное обоснование и принимает допустимое решение.<br>2. Автор/заявитель видят только разрешённые записи; обжалование сохраняется один раз, восстановление не отменяет удаление самим автором. |
| **FEED-046** Кураторские подборки | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Роль с подходящей областью может установить и снять кураторскую отметку.<br>2. Пользователь без соответствующего разрешения не меняет подборку обходом UI. |
| **FEED-047** Роли и область полномочий | `local_implemented`; нужен доменный контракт | [B10](#b10), [B18](#b18); A-CORE, A-FEED, A-ADMIN | 1. Редактор, владелец, куратор, модератор и администратор ограничены сообществом/категорией; проверка проводится в репозитории.<br>2. Выдача/отзыв сохраняются; владелец назначается конкретному сообществу, локальная demo-роль не переносится на реальный аккаунт. |
| **FEED-048** Изоляция аккаунтов, миграция данных и атомарная запись | `local_implemented`; нужен доменный контракт | [B10](#b10), [B07](#b07), [B17](#b17); A-CORE, A-FEED, A-AUTH, A-SECURITY | 1. Аккаунты не читают чужие посты, черновики, предпочтения и медиа; старые Codable-снимки открываются с безопасными defaults.<br>2. При отказе файловой записи прежние данные остаются согласованными; успешная запись переживает перезапуск. |
| **FEED-049** Принадлежность медиа, квоты и очистка сирот | `local_implemented`; нужен доменный контракт | [B10](#b10), [B12](#b12); A-CORE, A-FEED, A-MEDIA | 1. Нельзя прочитать произвольный внешний путь или файл другого аккаунта через FeedMedia.<br>2. Неиспользуемые вложения освобождаются без удаления файлов, на которые ещё ссылается пост/черновик; лимиты 256 МБ медиа и 64 МБ манифеста имеют понятную ошибку. |
| **FEED-050** Отзыв сессии, очереди мутаций и запоздалые результаты | `local_implemented`; нужен доменный контракт | [B10](#b10), [B07](#b07), [B17](#b17); A-CORE, A-FEED, A-AUTH, A-SECURITY | 1. После отзыва сессии новые действия блокируются и старые задачи не обновляют UI другого владельца.<br>2. Последовательные мутации и проекция поиска отражают один канонический снимок без потери более нового черновика. |
| **FEED-051** Ошибки, пустые состояния и повтор | `local_implemented`; нужен доменный контракт | [B10](#b10); A-CORE, A-FEED | 1. Пустая выдача, загрузка, локальное уведомление и ошибка различимы и локализованы.<br>2. Повтор не создаёт дубликаты; вторичные формы сохраняют ввод при ошибке, недоступный репозиторий не подменяется фиктивным успехом. |
| **FEED-052** Обсуждение следует реальному оформлению чатов | `local_implemented`; нужен доменный контракт | [B10](#b10), [B02](#b02); A-CORE, A-UI, A-FEED | 1. Сохраняются текущие входящие/исходящие цвета, шрифт, скругление, обои, компактная панель и положение своих сообщений справа.<br>2. Отдельный экран не забирает wallpaper view у чата; короткое время располагается в строке только при достаточном месте, длинный текст имеет отдельный footer. |
| **FEED-053** Доступность, крупный шрифт и Reduce Motion | `local_implemented`; нужен доменный контракт | [B10](#b10), [B02](#b02); A-CORE, A-UI, A-FEED | 1. Контролы имеют подписи, выбранные состояния, счётчики и действия без жестов; крупный шрифт перестраивает панели без скрытых действий.<br>2. Системное и внутриприложенное снижение движения отключает лишние анимации; клавиатура скрывается без зависания и потери черновика. |
| **FEED-054** Серверная лента и публичные ссылки | `backend_pending`; нужен доменный контракт | [B10](#b10), [B03](#b03), [B08](#b08); A-CORE, A-FEED, A-SYNC | 1. До появления адаптера отсутствие сервера явно отражается статусом; локальные account-scoped ссылки не обещают открытие на другом устройстве.<br>2. Для включения сети нужны реальные ID/права, пагинация, идемпотентные мутации, загрузка медиа и подтверждённые публичные ссылки. |

### CALL — 9 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **CALL-001** Вкладка звонков, история и фильтр пропущенных | `source_present_unverified`; нужен доменный контракт | [B13](#b13), [B16](#b16); A-CORE, A-CALL, A-PUSH | 1. Сохранить визуальный вид вкладки, состояния all/missed, пустое состояние без маскота и переход к контакту.<br>2. Записи истории отображают реальные сохранённые события; доступность вкладки не является доказательством состоявшегося звонка. |
| **CALL-002** Исходящий личный аудио- и видеозвонок | `backend_pending`; нужен доменный контракт | [B13](#b13), [B16](#b16); A-CORE, A-CALL, A-PUSH | 1. Два клиента проходят outgoing/ringing/connected/ended; cancel, busy, timeout и отказ показываются точно.<br>2. Без backend не запускать фиктивный connected state; отдельно требуются signaling, media transport, NAT traversal и авторизация. |
| **CALL-003** Входящий звонок, ответ, отклонение и системный экран | `backend_pending`; нужен доменный контракт | [B13](#b13), [B16](#b16); A-CORE, A-CALL, A-PUSH | 1. Входящий вызов достоверно доставляется на активное/фоновое устройство, принимается или отклоняется один раз и согласуется на двух сторонах.<br>2. CallKit/PushKit интеграция и entitlement проверяются отдельно; текущий offline TestFlight не регистрирует входящие VoIP push. |
| **CALL-004** Управление активным звонком: mute, маршрут, камера | `backend_pending`; нужен доменный контракт | [B13](#b13), [B16](#b16); A-CORE, A-CALL, A-PUSH | 1. Mute, speaker/headset, video on/off, pause и смена камеры меняют действительные аудио/видеопотоки.<br>2. Проверить permission denial, Bluetooth, interruption, background и hang up без оставшейся активной камеры/микрофона. |
| **CALL-005** Групповые аудио- и видеозвонки | `backend_pending`; нужен доменный контракт | [B13](#b13), [B16](#b16); A-CORE, A-CALL, A-PUSH | 1. Создание/вход/приглашение/выход с несколькими участниками синхронизируют список, активного говорящего и завершение.<br>2. Роли ведущего и права приглашения проверяются backend; локальный список не заменяет многопользовательский media session. |
| **CALL-006** Групповые права: поднятая рука, mute участников и запись | `backend_pending`; нужен доменный контракт | [B13](#b13), [B16](#b16); A-CORE, A-CALL, A-PUSH | 1. Raise/lower hand, запрет речи и запись доступны правильной роли и видимы участникам с действительными состояниями.<br>2. Запись требует явного уведомления/разрешения и реального артефакта; не показывать запись, если поток не записывается. |
| **CALL-007** Запланированные звонки и приглашение по ссылке | `backend_pending`; нужен доменный контракт | [B13](#b13), [B16](#b16); A-CORE, A-CALL, A-PUSH | 1. Расписание и invite link приводят в конкретную разрешённую сессию с корректным временем, отменой и истечением.<br>2. Offline не создаёт действительную ссылку или напоминание о несуществующей серверной сессии. |
| **CALL-008** Демонстрация экрана | `backend_pending`; нужен доменный контракт | [B13](#b13), [B16](#b16); A-CORE, A-CALL, A-PUSH | 1. Системное согласие запускает фактическую трансляцию выбранного экрана, остановка и disconnect прекращают захват.<br>2. Нужен собственный ReplayKit/extension deployment и media route; offline TestFlight без extensions не считать рабочей демонстрацией. |
| **CALL-009** Редактирование/очистка истории и повторный набор | `source_present_unverified`; нужен доменный контракт | [B13](#b13), [B16](#b16); A-CORE, A-CALL, A-PUSH | 1. Выбор и очистка затрагивают только указанную историю с подтверждением; отмена сохраняет записи.<br>2. Повторный набор обращается к правильному собеседнику/типу вызова; удаление истории не завершает чужую активную сессию. |

### STORY — 12 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **STORY-001** Две собственные локальные демонстрационные истории | `local_implemented`; нужен доменный контракт | [B02](#b02), [B14](#b14); A-CORE, A-UI, A-STORY | 1. Истории Анны и официального демоканала открываются из локальных ресурсов без сети и без замены уже существующего содержимого.<br>2. После повторного запуска нет дубликатов; демо не изображает реальную публикацию или аудиторию. |
| **STORY-002** Просмотр, перелистывание, пауза и закрытие | `source_present_unverified`; локальный UI; сохранить границу | [B02](#b02), [B14](#b14); A-UI, A-STORY | 1. Tap/swipe/long press/close управляют текущей историей и возвращают в правильный экран без смены вкладки.<br>2. Проверить autoplay progression, звук, keyboard shortcuts, safe area, VoiceOver и Reduce Motion; удалённый media resource не заменять фиктивным. |
| **STORY-003** Создание и редактирование фото- или видеоистории | `backend_pending`; нужен доменный контракт | [B14](#b14), [B12](#b12); A-CORE, A-STORY, A-MEDIA | 1. Camera/library, crop/drawing/text/sticker/music/cover и draft сохраняют исходники; cancel не публикует.<br>2. Публикация/обновление требует реального upload и server id; созданный локально preview не становится успешно опубликованной историей. |
| **STORY-004** Аудитория, срок действия и privacy истории | `backend_pending`; нужен доменный контракт | [B14](#b14), [B12](#b12); A-CORE, A-STORY, A-MEDIA | 1. Выбор аудитории, включений/исключений и срока ограничивает фактическое чтение на других аккаунтах.<br>2. Изменение privacy проверяется backend; локальный переключатель без enforce не называется защитой доступа. |
| **STORY-005** Ответ на историю текстом, стикером, медиа или голосом | `backend_pending`; нужен доменный контракт | [B14](#b14), [B09](#b09), [B12](#b12); A-CORE, A-STORY, A-SEND, A-MEDIA | 1. Ответ сохраняет связь с конкретной историей и автором; draft, reply media и cancel изолированы между историями.<br>2. Доставка и paid-message ограничения используют реальные chat API; offline не очищает draft после фиктивного успеха. |
| **STORY-006** Реакции, лайк и взаимодействия с областями истории | `backend_pending`; нужен доменный контракт | [B14](#b14), [B12](#b12); A-CORE, A-STORY, A-MEDIA | 1. Лайк/реакция и media-area action привязаны к нужной истории, синхронизируются и допускают корректную отмену.<br>2. Счётчики/платные реакции и действия внешних областей не подделываются; соблюдаются права и подтверждение перехода. |
| **STORY-007** Просмотры и список зрителей | `backend_pending`; нужен доменный контракт | [B14](#b14), [B12](#b12); A-CORE, A-STORY, A-MEDIA | 1. Владелец получает реальные просмотры/реакции с допустимой политикой доступа и пагинацией.<br>2. В offline preview список не заполняется выдуманными людьми; screen presence не является доказательством серверного просмотра. |
| **STORY-008** Архив, сохранение в профиль и удаление | `backend_pending`; нужен доменный контракт | [B14](#b14), [B12](#b12); A-CORE, A-STORY, A-MEDIA | 1. Архив/профиль/удаление отражают собственную историю и права; подтверждение удаления не затрагивает соседние истории.<br>2. Срок жизни, закрепление и удаление согласованы с сервером; локальные fixture-ресурсы не подтверждают работающий cloud archive. |
| **STORY-009** Пересылка, repost, ссылка и сохранение истории | `backend_pending`; нужен доменный контракт | [B14](#b14), [B09](#b09), [B12](#b12); A-CORE, A-STORY, A-SEND, A-MEDIA | 1. Разрешённое содержимое пересылается/сохраняется с правильным источником; repost не теряет авторство и контекст.<br>2. Частная/защищённая история не экспортируется обходным путём; public link и repost publication требуют действительного сервера. |
| **STORY-010** Меню автора/чужой истории, жалоба и скрытие | `backend_pending`; нужен доменный контракт | [B14](#b14), [B12](#b12); A-CORE, A-STORY, A-MEDIA | 1. Меню показывает только допустимые edit/delete/report/mute действия для владельца, администратора и зрителя.<br>2. Скрытие подписок сохраняется, жалоба требует явного выбора причины; offline не показывает отправленную жалобу без сервера. |
| **STORY-011** Stealth, повышенное качество и платные story-действия | `backend_pending`; нужен доменный контракт | [B14](#b14), [B19](#b19); A-CORE, A-STORY, A-EXTENDED | 1. Серверные режимы приватности, качество и платежи доступны только при действительной поддержке/праве, без выдуманной подписки.<br>2. Локальные бесплатные визуальные возможности не обещают серверный stealth, облачное качество или реальный перевод Stars. |
| **STORY-012** Фокус, фон и освобождение ресурсов просмотра | `source_present_unverified`; локальный UI; сохранить границу | [B02](#b02), [B14](#b14); A-UI, A-STORY | 1. При потере фокуса, появлении другого экрана и фоне приостанавливать требуемые media/timers; возврат сохраняет текущую историю.<br>2. Повторное открытие/закрытие длинной последовательности не оставляет звук, listeners и декодированные кадры; нужен отдельный memory/runtime прогон. |

### SETTINGS — 28 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **SETTINGS-001** Основная страница настроек и локальная идентичность | `local_implemented`; нужен доменный контракт | [B07](#b07), [B15](#b15); A-CORE, A-AUTH, A-SETTINGS | 1. Сохраняются группы, иконки, заголовки и текущая визуальная иерархия Settings.<br>2. Локальный профиль явно отличается от настоящего Nexus-аккаунта; номер/переключение Telegram-аккаунтов не подставляются вместо email. |
| **SETTINGS-002** Редактирование профиля: границы локального и сетевого | `source_present_unverified`; нужен доменный контракт | [B07](#b07), [B15](#b15); A-CORE, A-AUTH, A-SETTINGS | 1. Экран редактирования сохраняет имя, описание и доступные поля, но не обещает изменение Nexus-аккаунта через fixture peer.<br>2. Для реального сохранения имени/avatar/bio/birthday требуется собственный контракт и подтверждённый ответ; без него состояние не выдаётся за синхронизированное. |
| **SETTINGS-003** Светлая/тёмная тема и акцент | `local_implemented`; локальный UI; сохранить границу | [B15](#b15); A-UI, A-SETTINGS | 1. Выбранное локальное оформление применяется к вкладкам, поиску, Feed и sheets без перезапуска.<br>2. После перезапуска восстанавливается выбранная встроенная тема/акцент; недоступные облачные темы не считаются загруженными. |
| **SETTINGS-004** Автоматическая ночная тема | `source_present_unverified`; локальный UI; сохранить границу | [B15](#b15); A-UI, A-SETTINGS | 1. Сохранённый режим автоночи и параметры корректно меняют локальную тему при наступлении условия.<br>2. Ручной и системный режимы не конфликтуют; сценарии времени/яркости должны быть заново проверены на устройстве. |
| **SETTINGS-005** Размер текста и геометрия пузырьков | `local_implemented`; локальный UI; сохранить границу | [B15](#b15); A-UI, A-SETTINGS | 1. Размер текста и скругление сохраняются и отображаются в предпросмотре, чате и обсуждении Feed.<br>2. Шрифт масштабируется один раз; крупные размеры не перекрывают время, кнопки или содержимое. |
| **SETTINGS-006** Обои и предпросмотр оформления | `source_present_unverified`; локальный UI; сохранить границу | [B15](#b15); A-UI, A-SETTINGS | 1. Пользователь может предварительно посмотреть выбранные доступные локальные обои и применить их.<br>2. Обсуждение получает отдельный renderer того же оформления; удалённые каталоги и загрузка облачных обоев требуют отдельного адаптера. |
| **SETTINGS-007** Альтернативные значки приложения | `source_present_unverified`; локальный UI; сохранить границу | [B15](#b15); A-UI, A-SETTINGS | 1. Выбор поддерживаемого значка выполняется через платформенный API с обратной связью об ошибке.<br>2. Основной и все двенадцать альтернативных значков содержат корректные iPhone/iPad ресурсы, в том числе 152/167; выбор переживает перезапуск. |
| **SETTINGS-008** Энергосбережение и снижение движения | `source_present_unverified`; локальный UI; сохранить границу | [B15](#b15); A-UI, A-SETTINGS | 1. Системное и нативное снижение движения отражается в Feed, обсуждении и анимации вкладки.<br>2. Остальные настройки энергосбережения сохраняются; их действие на видео/stickers нужно подтвердить отдельными платформенными сценариями. |
| **SETTINGS-009** Язык нативного интерфейса без сети | `local_implemented`; локальный UI; сохранить границу | [B15](#b15); A-UI, A-SETTINGS | 1. Каталог English и 49 включённых переводов открывается без ожидания сети; можно найти, выбрать и сохранить язык.<br>2. Неполные plural families и отсутствующие/несовместимые строки получают безопасный English fallback; список не содержит недоставленных pack-файлов. |
| **SETTINGS-010** Язык Feed/Auth и предпочтения аккаунта | `local_implemented`; нужен доменный контракт | [B15](#b15); A-CORE, A-SETTINGS | 1. RU/EN синхронно меняются в Feed, поиске и вторичных формах; иной нативный язык даёт English, не старый случайный язык.<br>2. Гостевой и аккаунтный выбор сохраняются раздельно; запоздалое обновление прошлого аккаунта не меняет текущий. |
| **SETTINGS-011** Поиск по настройкам | `local_implemented`; локальный UI; сохранить границу | [B15](#b15); A-UI, A-SETTINGS | 1. Поиск с синонимами и нормализацией открывает нужный экран и позволяет вернуться.<br>2. В локальном режиме исключены недоступные маршруты добавления аккаунта, logout/change number/login email/delete account и devices; поиск не обходит ограничения основного меню. |
| **SETTINGS-012** Бесплатный локальный emoji-статус | `local_implemented`; нужен доменный контракт | [B00](#b00), [B15](#b15), [B19](#b19); A-CORE, A-SETTINGS, A-EXTENDED | 1. В точном изолированном fixture можно выбрать/снять один из трёх локальных статусов и сохранить его после перезапуска.<br>2. Изменение не создаёт сетевой account request и не выдаёт реальные collectible-права. |
| **SETTINGS-013** Бесплатные локальные цвета профиля и имени | `local_implemented`; нужен доменный контракт | [B00](#b00), [B15](#b15), [B19](#b19); A-CORE, A-SETTINGS, A-EXTENDED | 1. Доступные preset-цвета применяются и сохраняются локально без платёжного окна.<br>2. Флаг возможностей распространяется только на fixture; права реального аккаунта и collectible ownership не фабрикуются. |
| **SETTINGS-014** Бесплатное форматирование, emoji и эффекты в fixture | `local_implemented`; нужен доменный контракт | [B00](#b00), [B15](#b15), [B19](#b19); A-CORE, A-SETTINGS, A-EXTENDED | 1. Текущий локальный composer не блокирует богатое форматирование, emoji и эффекты подпиской.<br>2. Разрешения получателя и реальные платёжные условия не отключаются вне точного fixture; серверные функции не считаются реализованными из-за снятого UI gate. |
| **SETTINGS-015** Информационный Nexus Premium без покупки | `local_implemented`; нужен доменный контракт | [B00](#b00), [B15](#b15), [B19](#b19); A-CORE, A-SETTINGS, A-EXTENDED | 1. Экран доступно объясняет будущие дополнительные функции и не показывает активные цены или покупку в local preview.<br>2. Переход и возврат не запускают StoreKit и не меняют реальные права аккаунта. |
| **SETTINGS-016** Отсутствие Business, AI и системных маскотов | `disabled_by_design`; сохранить выключение до отдельного gate | [B00](#b00), [B15](#b15), [B19](#b19); A-CORE, A-SETTINGS, A-EXTENDED | 1. В основных настройках отсутствует Business, в composer нет AI-входов; удалённые системные утки/Nix не возвращаются.<br>2. Функциональные иконки, пользовательские stickers и тексты сохраняются; оригинальные нейтральные векторные анимации сохраняют семантику прогресса/успеха. |
| **SETTINGS-017** Справка, FAQ и советы: честная заглушка | `backend_pending`; нужен доменный контракт | [B00](#b00), [B15](#b15), [B19](#b19); A-CORE, A-SETTINGS, A-EXTENDED | 1. Все три входа показывают понятное сообщение о недоступной поддержке Nexus и локальном режиме.<br>2. Они не открывают чужую поддержку и не подтверждают отправку обращения. |
| **SETTINGS-018** Устройства и управление сессиями | `backend_pending`; нужен доменный контракт | [B07](#b07), [B15](#b15); A-CORE, A-AUTH, A-SETTINGS | 1. В preview Devices показывает ограничение, а не вымышленные устройства Nexus.<br>2. После подключения сервера нужны список реальных сессий и подтверждённый отзыв выбранной; код старого UI не считается готовым Nexus-контрактом. |
| **SETTINGS-019** Уведомления и звуки | `source_present_unverified`; нужен доменный контракт | [B15](#b15), [B16](#b16); A-CORE, A-SETTINGS, A-PUSH | 1. Сохраняется иерархия настроек категорий/звуков/исключений с понятным системным статусом разрешения.<br>2. Пока APNs и сервер не подключены, настройки не обещают доставку уведомлений; отдельный сценарий должен подтвердить локальную часть. |
| **SETTINGS-020** Приватность: видимость, блокировки и разрешения получателей | `backend_pending`; нужен доменный контракт | [B15](#b15), [B17](#b17); A-CORE, A-SETTINGS, A-SECURITY | 1. Собственный контракт должен поддержать соответствующие области: видимость номера/статуса/аватара/bio, пересылки, приглашения, звонки и сообщения.<br>2. UI подтверждает изменение только после сервера и сохраняет исключения; унаследованное наличие экранов не считается работающей Nexus-приватностью. |
| **SETTINGS-021** Код-пароль и биометрическая блокировка | `source_present_unverified`; локальный UI; сохранить границу | [B15](#b15), [B17](#b17); A-UI, A-SETTINGS, A-SECURITY | 1. Нативные code/biometry controls требуют проверки локального lock/unlock, background и безопасного восстановления.<br>2. Перед live-доступом новая политика app lock должна быть связана с собственной сессией; текущий transport gate не обходится. |
| **SETTINGS-022** Двухэтапная проверка, passkeys, email и удаление аккаунта | `backend_pending`; нужен доменный контракт | [B15](#b15), [B17](#b17); A-CORE, A-SETTINGS, A-SECURITY | 1. Каждый чувствительный маршрут требует отдельного Nexus-контракта, проверки текущего владельца и подтверждения результата.<br>2. Недоступные маршруты не открываются обходом через поиск; локальный UI не меняет удалённый аккаунт. |
| **SETTINGS-023** Автоудаление сообщений и неактивного аккаунта | `backend_pending`; нужен доменный контракт | [B15](#b15), [B17](#b17); A-CORE, A-SETTINGS, A-SECURITY | 1. Будущая реализация различает локальную очистку, таймер сообщений и серверное удаление аккаунта.<br>2. Изменение таймера без подтверждённого серверного сохранения не отображается как действующая политика. |
| **SETTINGS-024** Данные и хранилище: объём, очистка, автозагрузка | `source_present_unverified`; нужен доменный контракт | [B15](#b15), [B12](#b12); A-CORE, A-SETTINGS, A-MEDIA | 1. Экран сохраняет группы storage/network usage, cellular/Wi-Fi, autosave и background download.<br>2. Очистка локального кэша не удаляет нужные черновики/собственные файлы; сетевые счётчики и загрузки не выдумываются в offline preview. |
| **SETTINGS-025** Воспроизведение, запись и параметры клавиатуры | `source_present_unverified`; локальный UI; сохранить границу | [B15](#b15), [B12](#b12); A-UI, A-SETTINGS, A-MEDIA | 1. Параметры pause music on recording, raise to listen, save edited photos, следующее медиа по нажатию и Cmd-Enter сохраняются раздельно.<br>2. Действие каждого параметра проверяется на соответствующем платформенном сценарии, а не только по состоянию переключателя. |
| **SETTINGS-026** Прокси и сетевые настройки | `backend_pending`; нужен доменный контракт | [B03](#b03), [B15](#b15); A-CORE, A-SETTINGS, A-INFRA | 1. Существующий экран прокси не подключает MTProto к Nexus и не снимает offline-изоляцию.<br>2. Для будущего собственного транспорта поддерживаемые типы/валидация/ошибки соединения определяются явно. |
| **SETTINGS-027** Быстрые переходы: избранное, звонки и папки | `source_present_unverified`; локальный UI; сохранить границу | [B15](#b15); A-UI, A-SETTINGS | 1. Из Settings доступны текущие нативные назначения Saved Messages, Recent Calls и Chat Folders с корректным возвратом.<br>2. Переход не выдаёт локальные данные за синхронизированные; доменная реализация этих сущностей входит в отдельную карту чатов/звонков. |
| **SETTINGS-028** Облачные темы, перевод/транскрипция, покупки и дополнительные сервисы | `backend_pending`; нужен доменный контракт | [B00](#b00), [B15](#b15), [B19](#b19); A-CORE, A-SETTINGS, A-EXTENDED | 1. Сервисные элементы не признаются работающими по одному наличию старого UI; у каждого есть собственный контракт и статус готовности.<br>2. StoreKit, облачное хранение и серверная транскрипция остаются неактивны в offline beta; будущий UI не имитирует успешный ответ. |

### QR — 5 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **QR-001** Профильная QR-карточка с оригинальным N | `local_implemented`; локальный UI; сохранить границу | [B03](#b03), [B07](#b07); A-UI, A-AUTH | 1. В центре кода сразу виден исходный векторный N, без пустого первого кадра или внешнего логотипа.<br>2. Сканируемая геометрия, контекст профиля и доступная кнопка Close сохраняются в светлом/тёмном оформлении. |
| **QR-002** Оформление QR и экспорт изображения | `local_implemented`; локальный UI; сохранить границу | [B03](#b03), [B07](#b07); A-UI, A-AUTH | 1. Сохраняются текущие выбор оформления/фон, предпросмотр и системный share/export.<br>2. Экспорт содержит статический N и тот же payload; анимация не делает изображение пустым и не портит код. |
| **QR-003** Явный локальный payload QR | `local_implemented`; локальный UI; сохранить границу | [B03](#b03), [B07](#b07); A-UI, A-AUTH | 1. QR fixture кодирует nexus-telegram-preview://local-profile/<peerId>, а не публичную Telegram-ссылку.<br>2. Пользователь не получает обещания открытия этого локального peer на другом устройстве или входа в реальный аккаунт. |
| **QR-004** Сканирование и серверные профильные/входные QR | `backend_pending`; нужен доменный контракт | [B03](#b03), [B07](#b07); A-CORE, A-AUTH, A-UI | 1. Наличие Scan UI не считается рабочей авторизацией Nexus; камера и отказ разрешения должны проверяться отдельно.<br>2. Публичный профиль, добавление устройства и login QR требуют серверного протокола, сроков действия и проверки назначения. |
| **QR-005** Доступность и статический режим QR | `local_implemented`; локальный UI; сохранить границу | [B03](#b03), [B07](#b07); A-UI, A-AUTH | 1. VoiceOver находит Close и действия карточки; при Reduce Motion код остаётся полностью видимым.<br>2. Статический export совпадает по смыслу с текущим экраном, без зависимости от проигранного кадра анимации. |

### PLATFORM — 23 сценариев

| ID и сценарий | Исходный статус / роль backend | Разделы и пакеты | Исходные критерии сохранения |
| --- | --- | --- | --- |
| **PLATFORM-001** Транзакционная локальная база нативной оболочки: Postbox | `local_implemented`; нужен доменный контракт | [B02](#b02), [B08](#b08), [B12](#b12), [B20](#b20); A-CORE, A-SYNC, A-MEDIA, A-INFRA | 1. Сообщения, peers, состояния и индексы нативной оболочки читаются из текущего аккаунтного Postbox; подтверждённая локальная запись доступна после перезапуска.<br>2. Перенос в собственную БД сохраняет согласованность идентификаторов и связанных записей: пакет сообщений либо фиксируется целиком, либо не считается сохранённым. Локальная запись не означает сетевую доставку. |
| **PLATFORM-002** Сохранённое состояние чата и темы форума независимо от содержимого истории | `local_implemented`; нужен доменный контракт | [B02](#b02), [B08](#b08), [B12](#b12), [B20](#b20); A-CORE, A-SYNC, A-MEDIA, A-INFRA | 1. Черновик и интерфейсное состояние адресуются правильным peer/thread; открытие другой темы не заменяет состояние первой.<br>2. Локальная вставка пересланного материала не переписывает compose state получателя; независимый storage сохраняет этот контракт при восстановлении процесса. |
| **PLATFORM-003** Версии БД, upgrade и обработка невозможного открытия | `source_present_unverified`; нужен доменный контракт | [B02](#b02), [B08](#b08), [B12](#b12), [B20](#b20); A-CORE, A-SYNC, A-MEDIA, A-INFRA | 1. До миграции определяется версия каждого формата; неподдерживаемый новый формат не трактуется как пустая новая БД.<br>2. Сбой миграции/декодирования не должен незаметно уничтожать исходные данные. Унаследованные removeDatabaseOnError/upgrade ветви требуют отдельной проверки, новый Rust-переход имеет резервную копию и проверяемый откат. |
| **PLATFORM-004** MediaBox: устойчивые локальные ресурсы и производные представления | `local_implemented`; нужен доменный контракт | [B02](#b02), [B08](#b08), [B12](#b12), [B20](#b20); A-CORE, A-SYNC, A-MEDIA, A-INFRA | 1. Оригинал, preview и cached representation адресуются стабильным resource ID; завершённый файл не смешивается с частично записанным.<br>2. При копировании Feed-вложения в нативный локальный чат проверяются доступность полного файла и фактический размер; удалённый URL не подменяет принадлежащие аккаунту байты. |
| **PLATFORM-005** Кэш: учёт объёма, удержание используемых ресурсов и очистка | `source_present_unverified`; нужен доменный контракт | [B02](#b02), [B08](#b08), [B12](#b12), [B20](#b20); A-CORE, A-SYNC, A-MEDIA, A-INFRA | 1. Очистка различает оригинал, производный и короткоживущий ресурс; ресурс, удерживаемый активным потребителем, не удаляется как свободный.<br>2. Показанный объём соответствует файлам; low-space/частичная ошибка очистки возвращает понятный результат и не считается удалением серверного сообщения. Полный сценарий очистки build 259 здесь не заявлен проверенным. |
| **PLATFORM-006** Единый изолированный namespace preview и исключение из backup | `local_implemented`; нужен доменный контракт | [B02](#b02), [B08](#b08), [B12](#b12), [B20](#b20); A-CORE, A-SYNC, A-MEDIA, A-INFRA | 1. Native database и shared Feed находятся ниже Application Support/nexus-testflight-preview-v1; запуск preview не читает и не очищает старую клиентскую БД.<br>2. Preview-root помечен isExcludedFromBackup. При переносе в Rust решение о backup задаётся явно, не смешивая локальную demo-идентичность с реальными аккаунтами. |
| **PLATFORM-007** Идемпотентный seed и сохранение пользовательских изменений fixture | `local_implemented`; нужен доменный контракт | [B02](#b02), [B08](#b08), [B12](#b12), [B20](#b20); A-CORE, A-SYNC, A-MEDIA, A-INFRA | 1. Создание demo-peers/постов/историй повторяемо: перезапуск не дублирует исходные записи.<br>2. Миграция fixture заменяет только распознанную нетронутую исходную копию и сохраняет пользовательские правки, вложения и новые сообщения. |
| **PLATFORM-008** Раздельное владение Nexus-сессией и аккаунтом нативной оболочки | `local_implemented`; нужен доменный контракт | [B07](#b07), [B17](#b17); A-CORE, A-AUTH, A-SECURITY | 1. Bridge передаёт UI только профиль и непрозрачный session generation; credentials не экспортируются в Postbox, Telegram account manager или MTProto.<br>2. Тестовый peer с ID fixture не считается подтверждённым Nexus account; запросы локального forward дополнительно проверяют точный режим/владельца. |
| **PLATFORM-009** Завершение сессии как барьер активных задач и I/O | `local_implemented`; нужен доменный контракт | [B07](#b07), [B17](#b17); A-CORE, A-AUTH, A-SECURITY | 1. Отзыв сессии синхронно запрещает новые действия; результаты старого поколения не обновляют нового владельца.<br>2. Перед удалением credentials/сменой владельца ожидается завершение нужного storage barrier; отменённые media/share задачи не возобновляются в другой сессии. |
| **PLATFORM-010** Keychain для credentials: ошибки не равны отсутствию данных | `source_present_unverified`; нужен доменный контракт | [B07](#b07), [B17](#b17); A-CORE, A-AUTH, A-SECURITY | 1. Read/write/delete различают not found, недоступный Keychain и повреждённый payload; ошибка не превращается в ложный logout или новую пустую учётную запись.<br>2. Сохраняется device-only класс AfterFirstUnlockThisDeviceOnly и адресация service/account. Этот модуль включён в bridge, но live-auth в build 259 выключен и его рабочая сессия не утверждается. |
| **PLATFORM-011** Миграция прежних credentials без потери исходных записей | `source_present_unverified`; нужен доменный контракт | [B07](#b07), [B17](#b17); A-CORE, A-AUTH, A-SECURITY | 1. Миграция сначала строит валидный план, сохраняет источник при неудаче и отмечает completion только после требуемых записей.<br>2. Изменение legacy-row адресуется persistent reference, не широким запросом по неоднозначному service; нечитаемое native-состояние не перезаписывается legacy-копией. Preview 259 не запускает live-миграцию автоматически. |
| **PLATFORM-012** Шифрование локальных данных и сквозное шифрование — разные границы | `source_present_unverified`; нужен доменный контракт | [B17](#b17); A-CORE, A-SECURITY | 1. Наличие SQLCipher/ValueBoxEncryptionParameters не объявляется доказательством E2EE или шифрования всех файлов: Feed JSON и media имеют собственный файловый формат.<br>2. Для собственной Rust-БД отдельно фиксируются охват шифрования, источник/жизненный цикл ключа и поведение до первого unlock; тест должен проверять реальные артефакты, а не импорт криптобиблиотеки. |
| **PLATFORM-013** Существующий Rust E2EE v2: отдельная неподключённая реализация | `historical_only`; только историческая совместимость | [B17](#b17); A-CORE, A-SECURITY | 1. Catalogue не приписывает build 259 Rust E2EE: NexusBridge не связывает NexusE2EE/NexusE2EECoreC, а clientBuildReady и marketingClaimAuthorized равны false.<br>2. До повторного использования требуются messaging integration, authenticated backend contract, физическая межплатформенная совместимость и независимый review/provenance; операции account/session/ratchet/cache из библиотеки не заменяют эти проверки. |
| **PLATFORM-014** Синхронизация, outbox и подтверждения доставки Nexus | `backend_pending`; нужен доменный контракт | [B08](#b08), [B09](#b09); A-CORE, A-SYNC, A-SEND | 1. Унаследованные pending-message/state managers не считаются адаптером Nexus: local forward записывает без pending-send flag и enqueue API.<br>2. Будущая собственная очередь различает local committed, queued, sent, acknowledged и failed; перезапуск/повтор не дублируют сообщения, серверный cursor и ID сверяются с контрактом. |
| **PLATFORM-015** Отсечение старого сетевого транспорта в preview | `disabled_by_design`; сохранить выключение до отдельного gate | [B02](#b02); A-CORE, A-UI, A-SECURITY | 1. isLocalOfflinePreview принудительно запрещает context network access, keep connection и worker/background download connections.<br>2. Повторное открытие экрана или background lifecycle не запускают MTProto; новое Rust-ядро сохраняет offline-capability boundary независимо от UI. |
| **PLATFORM-016** APNs/PushKit и фоновая доставка в build 259 отключены | `disabled_by_design`; сохранить выключение до отдельного gate | [B16](#b16); A-CORE, A-PUSH | 1. Preview не регистрирует APNs/PushKit и не запрашивает соответствующий entitlement; наличие кода уведомлений не означает доставку push.<br>2. До включения нужны собственная регистрация устройства, безопасный payload, отзыв токена и политика background delivery; приглашение звонка не имитируется локальным успешным статусом. |
| **PLATFORM-017** Фоновые задачи, истечение системного времени и локальная запись | `source_present_unverified`; нужен доменный контракт | [B02](#b02), [B08](#b08), [B12](#b12), [B20](#b20); A-CORE, A-SYNC, A-MEDIA, A-INFRA | 1. Унаследованный lifecycle использует системные background task/foreground callbacks; каждый task должен завершаться и обрабатывать expiration без бесконечного удержания процесса.<br>2. В preview uploadInBackround отключён; уход в фон прекращает незавершённую запись комментария без автоматической отправки. Перезапуск после системного завершения требует отдельного device-сценария. |
| **PLATFORM-018** Матрица системных разрешений и восстановление после Settings | `source_present_unverified`; нужен доменный контракт | [B02](#b02), [B15](#b15); A-CORE, A-UI | 1. Camera/microphone/photos/contacts/location имеют отдельные статусы not determined, denied/restricted, allowed и limited где поддерживается; возвращение из системных Settings обновляет доступность.<br>2. Наличие usage description или разрешения location не означает включённую серверную геопередачу; пользовательский отказ не меняет аккаунт и не очищает несвязанные данные. |
| **PLATFORM-019** Изоляция адресной книги в локальном fixture | `disabled_by_design`; сохранить выключение до отдельного gate | [B02](#b02); A-CORE, A-UI, A-SECURITY | 1. Точный preview-account получает importableContacts = .single([:]); локальная оболочка не импортирует личную адресную книгу в demo-данные.<br>2. Пустой результат является явным завершённым snapshot, а не бесконечным permission-pending ожиданием, блокирующим первый переход истории. |
| **PLATFORM-020** App-only preview: extensions, совместные контейнеры и Watch не обещаны | `disabled_by_design`; сохранить выключение до отдельного gate | [B02](#b02); A-CORE, A-UI, A-SECURITY | 1. Текущая preview-конфигурация отключает extensions и не запрашивает App Groups/Siri/iCloud; присутствие их исходников не означает доступность пользователю.<br>2. Отправка через системный share sheet основного приложения не путается с отдельной Share Extension. Widget/Notification Service/Intents/Broadcast/Watch требуют собственной упаковки и отдельного scope данных перед включением. |
| **PLATFORM-021** iPad: поддерживаемое семейство, адаптивный стек и ориентации | `source_present_unverified`; нужен доменный контракт | [B02](#b02), [B15](#b15); A-CORE, A-UI | 1. Сборка заявляет iphone/ipad и содержит требуемые icon resources; исходный navigation поддерживает compact/regular, split stack и ограничения ориентации.<br>2. Паритет требует отдельных iPad size-class/rotation/keyboard сценариев: сборка и наличие split-кода не считаются их UI-подтверждением. Не теряются selected peer, detail route и draft при изменении размеров. |
| **PLATFORM-022** Privacy manifest и состав встроенных SDK | `local_implemented`; нужен доменный контракт | [B17](#b17), [B20](#b20); A-CORE, A-SECURITY, A-INFRA | 1. Preview пакует app, пять framework и три SDK resource-bundle manifests; декларации относятся к текущему offline-составу, а не к будущему сетевому продукту.<br>2. Добавление Rust-библиотеки, analytics, общих контейнеров или нового API сопровождается фактической сверкой required-reason/collection declarations; отсутствие tracking не выводится только из имени библиотеки. |
| **PLATFORM-023** Удаление аккаунта и очистка legacy-данных требуют подтверждённой серверной границы | `source_present_unverified`; нужен доменный контракт | [B17](#b17); A-CORE, A-SECURITY | 1. Существующие purger-утилиты не считаются работающим удалением Nexus account в offline build 259; destructive cleanup допускается только после авторитетного подтверждения соответствующего сценария.<br>2. Обычный logout/установка preview не запускают широкую очистку старого Flutter sandbox. Будущая операция отдельно учитывает БД, media, preferences, Keychain и незавершённый журнал. |

<a id="b25"></a>
## B25. Решения, которые backend-команда фиксирует в своей реализации

Это список обязательных выходных решений, а не анкета, блокирующая начало работы. Разработчик выбирает реализацию, фиксирует ADR/контракт и передаёт согласованный результат клиентской команде.

| Решение | Что записать в handoff |
| --- | --- |
| Реальный server runtime и ownership | Repository/commit/language/framework, владельцы доменов, какие старые routes сохранены |
| Домены и окружения | Подтверждённые origins, DNS zone/records, TLS renewal, staging separation |
| Сроки и лимиты | OTP/session/operation/event/media/story/delete retention и max payloads; почему их хватает для offline/retry |
| Wire IDs и revisions | Отдельные client/server/native IDs, conversion, stable identity/rekey и schema evolution |
| Синхронизация | Cursor scope/expiry/reset, snapshot watermark, unknown-event policy, server ordering |
| Reconciliation | Authoritative negative receipt/barrier, retention dedup keys, unknown outcome recovery |
| Медиа | Upload protocol, storage/CDN, scanner/transcode, private URL policy, references/GC |
| Звонки | Signaling schema, TURN/SFU/provider/version, codecs/interoperability, terminal arbitration |
| Push | Topics/environments, enrollment lifecycle, privacy payload, provider retry/receipt |
| Privacy/E2EE | Видимость по domains, encryption boundary, independent review и rollout gates |
| Бесплатность | Точный перечень открытых capabilities, отсутствие скрытой зависимости от subscription |
| Эксплуатация | Численные SLO/capacity/RPO/RTO, backups, rollback, on-call и incident drills |

Неизвестное значение остаётся явно `not configured`/`not verified`, пока не появится артефакт проверки. Backend-команда может выполнять код, схемы, fixtures и unit tests до выдачи DNS/provider доступов; production enablement ждёт реальной инфраструктуры и приёмки.

<a id="b26"></a>
## B26. Источники и проверяемость документа

Локальные источники, прочитанные при подготовке:

- [FEATURE_MAP.md](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/FEATURE_MAP.md), три файла `catalogue/{messaging,experience,platform}.json`, [реестр независимости](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/independence-status.json).
- [P9 runtime qualification](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/PHASE9_VERIFICATION.md), [P10 readiness](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/PHASE10_READINESS.md), [draft contract](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/MESSAGING_DRAFT_CONTRACT.md), [storage contract](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/STORAGE_CONTRACT.md).
- `nexus-core/src/feed/document/`, `nexus-core/src/storage/{document,messaging,native_journal,native_history}.rs`, `nexus-core/src/messaging/{draft,history}.rs`, `nexus-core/src/outbox.rs`, `nexus-core-ffi/src/engine.rs`.
- `nexus-chat-swift/Sources/NexusFeed/RustFeedRepository.swift`; `NexusCore/AppEnvironment.swift`; `NexusNetworking/{LiveAPIClient,RealtimeModels,NexusBackendContract,NexusBackendReleasePolicy}.swift`.
- `NexusAuth/AuthRemoteAPI.swift`, `NexusMessaging/LiveMessagingRemoteAPI.swift`, `NexusCommunities/CommunitiesRemoteAPI.swift`, `NexusStories/StoriesRemoteAPI.swift`, `NexusSettings/{AccountDeletionAPI,NotificationSettingsAPI}.swift` внутри `nexus-chat-swift/Sources/`.
- Сохранённые `backend-contract-20260812/normalized/{openapi.json,IOS_BACKEND_ACCEPTANCE_STATUS.md}`, старый `docs/backend/NEXUS_BACKEND_FINAL_RELEASE_HANDOFF_RU_2026-09-02.md` и `nexus-chat-swift/Docs/backend/BACKEND_ASSUMPTIONS.md` — только исторические источники, без переноса статусов deploy.

Официальные технические источники для инфраструктурных требований приведены рядом с соответствующими пунктами B03/B13/B16. Они не подтверждают работоспособность инфраструктуры Nexus.

Основные первичные источники для backend-разработчика:

- [Apple: сервер удалённых уведомлений](https://developer.apple.com/documentation/usernotifications/setting-up-a-remote-notification-server) и [соединение с APNs по токену](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns) — требования к provider-части B16; фактические ключи, topics и окружения должны пройти отдельную приёмку.
- [Apple: обработка VoIP-уведомлений PushKit](https://developer.apple.com/documentation/pushkit/responding-to-voip-notifications-from-pushkit) — ограничения пути входящего звонка B13/B16 и его согласование с CallKit на клиенте.
- [RFC 8656: TURN](https://www.rfc-editor.org/rfc/rfc8656.html) и [RFC 8825: обзор WebRTC](https://www.rfc-editor.org/rfc/rfc8825.html) — основа требований к relay, signaling и медиасоединению B13. Конкретная схема signaling Nexus остаётся предлагаемым контрактом до согласования и проверки обеих реализаций.

Эти ссылки задают внешние требования к предлагаемой серверной реализации. Проверенный локальный результат миграции и ещё не выполненное подключение сервера перечислены отдельно в B01/B22.

Машинная карта рядом: [NEXUS_BACKEND_HANDOFF_COVERAGE.json](https://github.com/TheMagomedov/nexusprog/blob/7859da4ca08b72a46af5907a623e0928d3b955f3/nexus-migration/NEXUS_BACKEND_HANDOFF_COVERAGE.json). Она содержит все ID, исходные критерии, target/evidence и hashes каталогов. Проверка этой карты подтверждает полноту **сопоставления**, но не выполнение серверных функций. Реальные test IDs и run records backend-команда добавляет отдельным acceptance-пакетом, сохраняя исходные статусы и доказательства.

<a id="b27"></a>
## B27. Практическое задание серверному разработчику и комплект для подключения

### B27.1. Какой результат нужен от вас

Нужен сервер, к которому мы сможем подключить существующий интерфейс Nexus через собственные репозитории и Rust-ядро: вход, сообщения и их история, лента, комментарии и пересылка, медиа, группы и каналы, истории и статусы, звонки, уведомления, профиль и настройки. Конкретный язык сервера, облако и способ развёртывания выбирает серверная команда. Важны проверяемые контракты и результат на устройствах. Домен и инфраструктурные значения заполните самостоятельно в передаваемом пакете; их отсутствие в этом документе не мешает начать реализацию.

**Что требуется передать клиентской команде:** работающий staging; неизменяемый снимок его контракта; безопасные тестовые данные; таблицу совместимости; отчёт о реальных проверках; инструкцию эксплуатации. «Ручка отвечает 200» и видеозапись одного удачного действия недостаточны: после перезапуска, потери ответа, повторного запроса и смены устройства данные должны сходиться к одному результату.

Работу сдавать вертикальными частями. Например, для сообщения нужны одновременно авторизация, проверка участника, upload при вложении, durable commit, receipt lookup, чтение истории, realtime и сценарий повторного запроса. Отдельно реализованный POST без восстановления неизвестного результата не считается законченной отправкой.

### B27.2. Обязательные выходные артефакты

Следующая структура — **ПРЕДЛОЖЕННЫЙ формат сдачи**, а не существующие серверные файлы:

```text
nexus-server-handoff/
  README_RU.md
  manifest.json
  SHA256SUMS
  environments/staging.json
  environments/production-template.json
  contracts/openapi.json
  contracts/events.json
  contracts/errors.json
  contracts/capabilities.json
  contracts/limits.json
  contracts/retention.json
  contracts/compatibility.csv
  contracts/permission-matrix.csv
  fixtures/rest/
  fixtures/realtime/
  fixtures/push/
  fixtures/calls/
  fixtures/faults/
  acceptance/feature-results.json
  acceptance/run-records/
  operations/deploy.md
  operations/migrate.md
  operations/rollback.md
  operations/restore.md
  operations/rotate-and-revoke.md
  operations/incidents.md
  operations/capacity-and-costs.md
  security/threat-model.md
  security/data-retention-and-deletion.md
  KNOWN_GAPS.md
```

В `README_RU.md` дать команды для запуска тестовой среды, создания пользователей, запуска проверок и получения актуальных origins. В `manifest.json` — commit, image digest, schema head, contract ID/hash, время сборки и применённые флаги. Секретов, пользовательских баз, реальных push-токенов и приватных сообщений в архиве быть не должно. Доступы передаются отдельным защищённым каналом по согласованной процедуре; этот файл не просит пересылать ключи в чат или добавлять их в Git.

Каждый fixture содержит описание сценария, method/path/headers без credentials, request body, expected status/headers/body, ожидаемые события и состояния до/после. Времена и UUID фиксированные, чтобы тест можно было повторить. Двоичные fixtures имеют checksum и описание лицензии/происхождения. Файл с HTTP-ответом без ожидаемого состояния БД/receipt/event не доказывает идемпотентность.

Пример **метаданных сдачи**, не HTTP API:

```json
{
  "handoff_schema_version": 1,
  "environment": "staging",
  "backend_commit": "REPLACE_WITH_IMMUTABLE_COMMIT",
  "image_digest": "REPLACE_WITH_SHA256_IMAGE_DIGEST",
  "migration_head": "REPLACE_WITH_ACTUAL_HEAD",
  "contract_id": "nexus-native-backend-delta/1",
  "contract_status": "requires_compatibility_verification",
  "source_baseline": "7859da4ca08b72a46af5907a623e0928d3b955f3",
  "client_runtime_scope": "local_preview_not_server_qualified",
  "server_deployment_verified": false,
  "accepted_feature_ids": [],
  "known_gaps_file": "KNOWN_GAPS.md"
}
```

Поля-заглушки заменяются фактическими значениями перед приёмкой. `server_deployment_verified` можно менять только вместе с run records. `accepted_feature_ids` заполняется результатами проверок, а не списком реализованных методов.

### B27.3. Обязательная сверка 300 исторических HTTP-операций

Снимок содержит 249 paths, 300 операций и 167 schemas. Для **каждой** операции составить строку:

| Колонка | Что указать |
| --- | --- |
| Historical method/path/operationId | Точная строка из сохранённого OpenAPI; завершающий `/` тоже сверяется |
| Consumer | Конкретный adapter/DTO в клиенте либо `no_current_binding` |
| Decision | `retain`, `versioned_replace`, `deprecate`, `not_in_product` |
| Actual endpoint | Метод/path/base и версия, подтверждённые staging |
| Input/output schema | `$ref`, required/optional, enum, timestamp/ID types |
| Errors and replay | Коды, HTTP status, idempotency identity, lookup, retry policy |
| Permission and scope | Кто читает/меняет, account/chat/thread/device границы |
| Event consequences | Какие события появляются после commit, какие проекции меняются |
| Client action | `none`, `adapter_change`, `new_domain`, `not_enabled` |
| Evidence | Fixture IDs, test run и commit; иначе `not_verified` |

Отдельно добавить отсутствующие операции новой ленты и остальных новых доменов; они не входят автоматически в старые 300. Не считать историческую OpenAPI полной спецификацией всех текущих UI-сценариев. Если старый и новый контракт противоречат друг другу, сначала зафиксировать решение в compatibility diff, затем изменить обе реализации и проверить старую версию клиента.

Нельзя менять тип `cursor`, формат даты, семантику 404, required-поля, область idempotency или имя WS ACK под тем же контрактом только потому, что новая схема удобнее. Например, `cursor` в текущем основном WS — JSON integer Int64, а UUID/строковый pagination token другого endpoint имеет другую семантику. Детальная сверка — B28–B30.

### B27.4. Общие транспортные правила, которые клиент уже ожидает

**ЕСТЬ В ИСХОДНИКАХ:** `NexusBackendContract.swift`, `HTTPTypes.swift`, `RealtimeModels.swift`, `LiveAPIClient.swift`; исторический OpenAPI содержит `x-nexus-contract` и `x-nexus-native-client-headers`. Это свидетельство требований клиента, не работающего сервера.

| Элемент | Фактическое значение/ожидание | Требование к серверу |
| --- | --- | --- |
| Contract header | `X-Nexus-Contract-ID: nexus-native-backend-delta/1` | Сверить поддержку и возвращаемый header; не рекламировать несовместимую реализацию |
| Trace header | `X-Nexus-Trace-Id` | Безопасная корреляция; клиентский тип принимает 8–128 ASCII символов `[A-Za-z0-9._:-]` |
| WS protocol/catalog | `2`, `catalog-v1` | Проверяемый `connected`, затем разрешение команд; не считать TCP/WebSocket connect готовностью домена |
| REST origins | Paths адаптеров относительны к base `/api` в текущем source config | Не добавлять `/api` дважды; не терять base при reverse proxy/redirect |
| App metadata | `X-Nexus-App-Build`, `X-Nexus-App-Version`, `X-Nexus-Client-Platform` описаны в историческом контракте | Метаданные не являются аутентификацией и не выдают права |
| Auth replay | Текущий `APIRequest` обычно разрешает один auth retry, отдельные операции могут запретить | Проверять истёкший bearer до выполнения мутации; повтор не создаёт второе сообщение/звонок |
| Account-scoped request | Клиент имеет `expectedAccountID` и session generation | Сервер всё равно определяет владельца по проверенной сессии; поле клиента не доверенное право |

Access token не передавать как часть обычного логируемого URL. Если существующий WS handshake требует особого способа авторизации, описать его точно, добавить redaction на proxy/application logs и проверить rotation/reconnect. Не подменять существующий протокол новым «примером токена» из этого ТЗ.

### B27.5. Бюджеты payload и таблица лимитов

Ниже **фактические защитные пределы сохранённого клиента**, а не обещанная продуктовая квота и не предел Rust storage. Сервер должен отдавать данные так, чтобы они декодировались в этих пределах, либо выпускать согласованную новую версию клиента до повышения лимита.

| Ограничение | Значение в исходниках |
| --- | --- |
| REST JSON response, default | 16 MiB; настройка транспорта ограничена сверху 64 MiB |
| Основной WS frame | 128 KiB |
| Число элементов batch | 64; одновременно действует общий размер frame |
| Event name | 64 UTF-8 bytes |
| Event ID / WS trace ID | До 256 UTF-8 bytes в соответствующем parser; REST trace имеет более строгий отдельный тип |
| Scope count / scope name | 32 / 64 bytes |
| Capability count / name | 32 / 64 bytes |
| Advertised contract count / ID | 16 / 128 bytes |
| Operation ID | 128 bytes |
| Operation payload / result | По 64 KiB; envelope также должен помещаться в frame |
| Error code / message parser limit | 128 bytes / 2 KiB; это предел чтения, а не разрешение раскрывать секреты |

В `limits.json` сервер передаёт **численные согласованные** значения для текста/подписи/entities, длины username/tags, media bytes/длительности/размеров, числа вложений, post/comment, числа реакций/вариантов опроса, page size и byte cap, batch size, числа участников звонка, частоты команд и сроков хранения. Для каждого значения указать единицу, область действия, источник настройки, поведение ровно на границе и код отказа. Запись `unlimited` не заменяет инженерный предел безопасности. Бесплатная функция может иметь технический лимит, но не требование оплатить его снятие.

Размер страницы ограничивается и числом элементов, и итоговыми байтами с envelope. Одна большая сущность не должна создавать бесконечное повторение той же страницы: вернуть документированный доступ к её отдельным частям/медиа или явный отказ совместимости. Текст, entities, media references и safe placeholders должны сохранять смысл. Если batch разбивается, cursor продвигается только по фактически переданному непрерывному префиксу.

### B27.6. Совместимость кодирования и ошибок

Для каждой schema указать: UTF-8; допустимость пустого значения; различие missing/null/empty; ID encoding; range чисел; timestamp precision; timezone; порядок массивов; неизвестные enum; максимальную глубину вложения. Не использовать floating-point для целочисленного порядка и IDs. При клиенте на JavaScript отдельно доказать отсутствие потерь больших целых; это не повод незаметно заменить нынешний WS Int64 строкой.

Text entities требуют фиксированной единицы offsets и length. При тестах использовать кириллицу, RTL, combining marks, surrogate pairs и составные emoji. Нельзя нормализовать body после вычисления entities без пересчёта offsets. Search normalization, username uniqueness и отображаемый текст — отдельные правила. Если операция подписывает/hash-ирует payload, определить canonical representation; порядок JSON keys сам по себе не должен создавать новый пользовательский intent.

**Предложенный безопасный error fixture; точный envelope нужно совместить с текущим decoder:**

```json
{
  "error": {
    "code": "revision_conflict",
    "retryable": false,
    "trace_id": "fixture-conflict-0001",
    "details": {
      "resource_kind": "feed_post",
      "resource_id": "fixture-post-001",
      "expected_revision": "7",
      "current_revision": "8"
    }
  }
}
```

`details` проходит allowlist. В исторической `ValidationError` есть необязательные поля `input` и `ctx`: нельзя автоматически возвращать в них OTP, пароль, текст приватного сообщения, токен или ключ. Backend обязан редактировать ошибки валидации и логи framework/middleware, а не только собственные `throw`. Для `Retry-After` определить поддержанный формат, верхнюю границу и тест clock skew. Не превращать permission/conflict в повторяемый 500.

### B27.7. Полномочия и сохранность между доменами

Следующие инварианты проверяются на REST, realtime, workers, download, search, push и публичных ссылках. Одной проверки в UI недостаточно.

| Событие | Обязательные последствия | Что не допускается |
| --- | --- | --- |
| Участника удалили из закрытой группы | Новые history/media/search/link reads учитывают revoke; live stream не продолжает раскрывать содержимое | Вызов старой ссылки как обход прав |
| Пользователь заблокировал автора | Применяется согласованная политика messages/calls/feed/stories/invites; свои устройства получают invalidation | Разные правила в push и в API |
| Удалён исходный post/comment/story | Forward/reply остаются адресуемыми, с безопасным tombstone по правилам snapshot | Crash, потеря unrelated chat history, выдача удалённого media без права |
| Истёк upload ticket | Чтение статуса/перевыдача по owner; повтор complete с прежним key восстанавливает результат | Новый объект и двойная отправка после timeout |
| Logout/revoke device | Закрытие разрешённых каналов/новых claims, отзыв регистрации push и scoped tickets по срокам | Фоновая задача старого аккаунта отправляется от нового |
| Изменились privacy/audience | Правило действует и на индекс, CDN origin, списки viewers, fanout и входящий звонок | Устаревший индекс раскрывает скрытое значение |
| Удаление аккаунта | Durable lifecycle, token revoke, jobs, tombstones и запрет восстановления удалённых персональных данных из backup | Немедленный `deleted` без выполненной семантики контрактного ответа |
| Отключена доменная capability | Сохраняются уже созданные drafts/outbox/receipts; reads/status доступны по согласованной политике | Потеря текста и автоматическая новая отправка при возврате флага |

Отзыв signed URL не гарантируется одним удалением записи в БД. Выбрать механизм: короткий TTL с честно описанным остаточным окном, запрос с повторной авторизацией, CDN purge/deny или иной проверяемый вариант. Уже скачанные законным получателем байты нельзя «забрать» обещанием в API; отдельно определить поведение сохранённой пересылки и media reference. Это должно быть продуктовым контрактом, а не случайным свойством bucket.

### B27.8. Ограничения, которые нельзя решать одним backend-флагом

Переход локальной native истории к полностью собственному Rust runtime не завершён. Сервер не должен ожидать выгрузку NXJ1/NXH1 и не может переключить их authority удалённой настройкой. Привязку реального аккаунта, atomic draft consumption, single sender ownership, миграцию media и новое wire mapping выполняет клиентская команда с отдельными проверками.

Включение productionMessagePushEnrollment/productionVoIPPushEnrollment в текущем source закрыто. Backend не обходит эти gates фальшивым capability response. UI язык/размеры/анимация, iOS permissions, CallKit и audio routing, offline drafts и scroll находятся на клиенте. Сервер предоставляет состояние и возможности, но не подменяет системные согласия и не переоформляет интерфейс.

Все требования по E2EE, платежам/кошельку, сторонним ботам/mini apps, записи звонков и внешним провайдерам имеют отдельные границы готовности из B17/B19. Их отсутствие не маскировать успехом. Сдача обычного бесплатного сообщения и звонка не подтверждает эти дополнительные режимы.

<a id="b28"></a>
## B28. Сообщения, синхронизация, очередь, сообщества, лента и медиа: подробные контракты

Дата сверки: 22 октября 2026. Основание: сохранённые исходники клиента, Rust-модели, OpenAPI 0061 и локальные контрактные тесты. Это техническое задание backend-разработчику, **не подтверждение работы сервера**. Статусы и доказательства всех 239 функций из основной карты сохраняются; таблицы ниже расширяют требования к их серверным зависимостям и не сокращают карту до перечисленных здесь сценариев.

**Обозначения:** «Сейчас в клиенте» — реально прочитанный adapter/codec; «Исторический OpenAPI» — сохранённая схема, не проверка deployment; «Требование» — необходимый результат; «Проект» — предлагаемые новые поля, названия команд и события, которые требуется согласовать и включить в следующую версию контракта. Псевдонимы команд ниже не выдаются за действующие HTTP routes.

### B28.1. Сначала устранить расхождения контрактов

Эта таблица обязательна для backend/client kick-off: без решений по ней даже одинаковые на вид JSON могут не пройти текущий декодер.

| Место | Обнаруженное точное поведение | Требуемое решение |
| --- | --- | --- |
| WS cursor | `RealtimeWireValue.nonnegativeInteger` принимает JSON integer в диапазоне `Int64`, не строку, `null`, Bool или дробь. `cursor` и `sequence`, если есть оба, равны. | Общая рекомендация opaque cursor относится к **новой пагинации/snapshot tokens**. В текущем WS v2 оставить числовой `cursor`; переход к строке требует новой версии decoder/contract. В JS не округлять большие значения через Number; либо typed lossless JSON, либо согласованный новый протокол. |
| History before | `/messages/{chat_id}` в OpenAPI: `before` — UUID message ID. `/community/topics/{topic_id}/messages`: `before` — date-time. | Не подставлять единый opaque token/миллисекунды во все существующие параметры. Новый page token добавлять версионированно; покрыть одинаковые timestamps в topics. |
| History window | `MessagingMessageWindow` требует порядок `(created_at,id)` по возрастанию; `older_cursor` равен ID первого сообщения при `has_older=true`, `newer_cursor` — последнего при `has_newer=true`; иначе соответствующий cursor отсутствует/null. | Нельзя вернуть descending order или opaque cursors в этот старый endpoint. Новый формат — отдельный negotiated adapter. |
| Event ACK | `x-nexus-websocket-events` исторического OpenAPI пишет `client_ack`; текущий `RealtimeEventAcknowledgement` отправляет `event_ack` с `event_id,cursor`. | Зафиксировать каноническое имя. На переходе сервер принимает оба с одинаковой семантикой, fixtures отдельно проверяют оба; новый клиент не следует переключать без теста. |
| Unknown durable event | Основное правило «не перескакивать неизвестный event» имеет уточнение в client delta §6: валидный `invalidate_only` с полными известными `reconciliation_targets` может быть durable сохранён вместе с pending reconciliation/quarantine, затем ACK. | Не требовать бесконечного replay безопасного нового события; malformed/непокрытый fallback блокирует продвижение. Подробно B28.4. |
| Каталог событий | Расширение `x-nexus-websocket-events` содержит 13 записей, включая control, security/profile/moderation; это **не полный каталог** messages/feed/calls. | Передать полный отдельный каталог с version/hash; наличие строки `catalog-v1` само по себе не закрывает покрытие. |
| Message receipt lookup | `/messages/by-client-temp-id` возвращает положительный минимальный receipt; 404 намеренно объединяет missing/foreign/inaccessible. Swift после `nil` может идти в POST. | Backend обязан обеспечить authoritative lookup + атомарный дедуп по сохранённому key; HTTP 404 не является доказательством отмены/непринятия и не разрешает новый logical key. Нужен новый typed lookup для Rust sender. |
| Message response schema | У ряда старых операций OpenAPI response — `{}`; текущий codec при этом требует точную identity и в window — точную форму. | Заменить незаданные response schemas именованными DTO, положить валидные и отрицательные fixtures. «200 с произвольным object» неприемлемо. |
| IDs | Message window/receipt требуют UUID для message/chat/sender. Feed local IDs могут быть другими строками. | Не превращать любой Feed post/comment в message UUID и не генерировать UUID из title. Сделать scoped mapping, сохранив исходные IDs. |
| Feed model | `FeedRepository` не определяет сетевые routes; storageMode только local/unavailable. Production Rust Feed document хранит Swift-совместимые camelCase поля, отдельные Rust domain модели используют snake_case. | Ни snapshot JSON, ни FFI command нельзя автоматически объявлять wire API. Нужен явный versioned server adapter и field mapping. |
| Feed reaction | Swift/raw document `thumbsUp`; Rust typed domain `thumbs_up`. Аналогично Feed `forYou`, `photoCarousel` и wire snake_case. | Согласовать wire enum; adapter явно переводит значения, неизвестное значение не silently превращать в heart/text. |
| Feed источник | `nexus-feed://source?scope=...&post=...&comment=...` использует SHA-256 scope локального аккаунта. | Это локальная ссылка, не cross-account authorization и не public share URL. Для получателя другого аккаунта нужен server-resolved origin. |
| Admin promotion | `CommunityAccessPolicy.allows(.promoteToAdmin)` сейчас всегда false: сервер не предоставил authoritative список назначаемых permissions. | Вернуть permission catalog + grantable permissions + constraints; только после adapter/UI теста включать действие, а не подставлять все права. |
| Rich documents | `LiveMessagingRemoteAPI` описывает contact/location/poll/checklist как receive-only strict renderers; typed send остаётся fail-closed. | Наличие renderer не выдавать за готовую отправку. Добавить schema, capability и negative tests перед включением. |
| Upload | Текущий POST `/files/upload` возвращает `url`, затем URL вкладывается в message. Это не resumable upload. | Для Rust outbox нужен независимый upload session/status/finalize/media reference protocol; plain retry multipart не обеспечивает exactly-once mutation. |
| Ограничения | MessageSend attachments≤20, topic/scheduled-direct≤10, scheduled-channel≤20; тексты обычного сообщения≤16384, scheduled-channel≤12000 в старой схеме. | Не объявлять один лимит для всех случаев. Передать manifest лимитов с единицами и version; изменение клиента согласовать отдельно. |

**Сервер не меняет внешний вид:** цвета, размеры, blur, переключение вкладок, анимация и положение composer остаются локальными. Для прежнего дизайна нужны полные данные и предсказуемые состояния, а не серверная HTML-разметка или UI-инструкции.

### B28.2. Реальные операции старого message adapter: что должен понимать совместимый backend

Все пути относительны к настроенному API base, а не к корню домена. Источник authenticated actor — сессия. `account_id`, `sender_id`, `is_mine`, `role` из входящего клиента не являются разрешением.

| Метод и путь, сейчас в исходниках | Вход | Ответ, который нужен клиенту | Особенность |
| --- | --- | --- | --- |
| `GET /messages/{chat_id}` | UUID chat; `limit` 1…200; optional `before` | Timeline page + данные actions по сообщению | Endpoint с path ID здесь означает **chat**, не message. |
| `POST /messages/` | JSON `chat_id`, `text`, `client_temp_id`, optional `reply_to`; header `Idempotency-Key` равен client temp ID | Авторитетное message ID, owner/chat/sender, временная метка, content, optional nonnegative sequence | Повтор одной отправки возвращает то же logical message. |
| `GET /messages/by-client-temp-id` | `chat_id`, `client_temp_id` | Минимальный committed receipt; 404 scoped | Это lookup операции, не fetch контента. |
| `GET /messages/window/{message_id}` | UUID message; `before_limit`/`after_limit` 0…100 | `chat_id,target_message_id,messages,has_older,has_newer,older_cursor,newer_cursor` | Exact anchor. Для commit reconciliation запрашивается окно 0/0. |
| `PATCH /messages/{message_id}` | `{ "text": string }`, Idempotency-Key | 200/201/204 | Нужна новая revision-precondition для race-safe edit. |
| `DELETE /messages/{message_id}` | `for_everyone` bool, Idempotency-Key | 200/204 | Local hide и global deletion — разные эффекты/получатели. |
| `POST /messages/{message_id}/forward` | `{ "to_chat_id": UUID }`, Idempotency-Key | Полный receipt **в целевом чате** | Сейчас `client_temp_id` не вложен в body: сервер должен привязать header key к target receipt; Feed origin этим endpoint ещё не описан. |
| `POST /reactions/{message_id}` | `{ "reaction": string }`, Idempotency-Key | 200/201 | Swift требует непустую строку ≤50 Unicode scalars. |
| `DELETE /reactions/{message_id}` | Idempotency-Key | 200/204 | Снятие собственной реакции; не обнулять всех. |
| `POST /chats/{chat_id}/read` | `{ "message_id": string }`, Idempotency-Key | 200/204 | В будущем вернуть canonical monotonic read state и revision. |
| `GET /messages/search` | chat ID, `q` 2…200 Unicode scalars, limit≤200 | Сообщения того же доступного чата | `before` есть в исторической схеме, текущая функция его не передаёт. |
| `POST/DELETE /messages/{message_id}/pin` | Idempotency-Key | 200/201/204 | Secret scope запрещён; сервер проверяет permissions повторно. |
| `GET /chats/` | Авторизованный запрос | Forward targets со membership/kind/role/write ability | Target account должен совпадать с текущим аккаунтом отправителя. |
| `POST /files/upload` | multipart field `file`, header `attachment-upload-{client_temp_id}` | `{ "url": string }` | Затем отдельный POST message; тело upload ещё не окончательное message acceptance. |

#### B28.2.1. Пример имеющегося текстового контракта

Это форма текущего запроса, без выдуманного нового endpoint:

```http
POST /messages/
Content-Type: application/json
X-Nexus-Contract-ID: nexus-native-backend-delta/1
Idempotency-Key: msg-fixture-000001
```

```json
{
  "chat_id": "11111111-1111-4111-8111-111111111111",
  "text": "Тестовое сообщение Nexus",
  "client_temp_id": "msg-fixture-000001",
  "reply_to": "22222222-2222-4222-8222-222222222222"
}
```

После потерянного ответа lookup должен вернуть **все** обязательные ключи receipt:

```json
{
  "committed": true,
  "deleted": false,
  "status": "committed",
  "id": "33333333-3333-4333-8333-333333333333",
  "chat_id": "11111111-1111-4111-8111-111111111111",
  "sender_id": "44444444-4444-4444-8444-444444444444",
  "client_temp_id": "msg-fixture-000001",
  "created_at": "2026-10-22T08:00:00.000Z"
}
```

`created_at` может быть null, но сам ключ обязателен. Остальные ключи должны иметь перечисленные типы. Точные допустимые `status` в `MessagingContracts.swift`: `committed` и `deleted`; `deleted` должен быть равен `(status == "deleted")`. Положительный receipt читается отдельно от содержимого: exact window 0/0 должен выдать одно сообщение с теми же chat/sender/message/client IDs. Если message уже удалено, возвращается terminal committed-deleted receipt: клиент **не отправляет повторно**. Если receipt есть, а window пока 404, это projection lag/reconciliation, не разрешение на новый POST.

**Обязательная доработка для новых операций:** сейчас `edit/delete/reaction/read/pin` создают UUID на один вызов метода, стабильный для повторов этого APIRequest; они ещё не являются доказанно устойчивым operation ID через crash приложения. Новый Rust sender должен сохранять key и immutable payload до отправки. Backend не должен путать transport replay с новым пользовательским действием.

#### B28.2.2. Rich message content, которое необходимо формализовать

Проект новой именованной `MessageContent` discriminated union: `type` + version + schema конкретного типа. Не использовать незаданный `attachments: object[]` как окончательный контракт.

| Вариант | Минимальные данные | Критерий неизменности UX |
| --- | --- | --- |
| text | text, entities, link previews с состоянием обработки | Сохраняются переносы, emoji, выделения и скрытые spoilers; offsets имеют явно выбранную UTF-16/Unicode единицу. |
| photo/video/album | ordered media IDs, album ID, dimensions, preview, caption, placement, duration | Одна логическая отправка/альбом, правильный порядок и пропорции. |
| voice | media ID, duration_ms, waveform + нормализация/диапазон | Форма волны и длительность не пропадают при ACK/replay. |
| circular video | media ID, circle flag/shape, poster, duration | Не превращается в обычный прямоугольный файл. |
| audio/file | immutable media reference, original filename, mime, bytes, optional performer/title | Download/share работают после обновления signed URL. |
| sticker/custom emoji | catalog/document IDs, revision, format, dimensions, asset variants | Отсутствующий asset даёт fallback; не требуется оплаченный tier. |
| GIF | server-validated selection token/document ID, attribution, preview/playback | Нельзя прикрепить произвольный внешний URL вместо проверенного provider object. |
| contact | согласованные vCard/phone fields, consent, displayed identity | Чужой user ID не считается подтверждённым контактом по одному номеру. |
| location | lat/lon, accuracy, optional place ID/title/address | Согласованные градусы/метры и диапазоны; отсутствующее место не выглядит как координаты 0,0. |
| live location | session ID, actor, update revision, expires_at, stopped_at | Поздний update после stop не возрождает трансляцию. |
| poll/quiz | poll ID, question, options with stable IDs, allowed vote mode, closed state | Голосование отдельной мутацией; repeated option IDs отклоняются. |
| checklist/task | list ID/version, item IDs/text/completion/assignee, actor permissions | Конкурентное переключение пункта не перезаписывает другие пункты. |
| service | typed reason, actor/target IDs, timestamp | Клиент локализует текст; сервер не подсовывает произвольное «официальное» сообщение. |
| forward | origin type/id/revision/author + server-authorized snapshot | Источник и отправитель различимы; источник может стать недоступен. |
| deleted/expired | identity, deletion/expiry revision, safe reason | Tombstone сохраняет anchor/reply reference и не возвращает удалённый контент. |

Для secret/E2EE нет plaintext fallback. Сначала отдельная подтверждённая версия crypto/content protocol; незнакомый encrypted payload не отправляется через ordinary endpoint.

### B28.3. Durable command journal и очередь: backend-обязательства

#### B28.3.1. Идентичность и жизненный цикл

**Проект общего command envelope:** `operation_id:string`, `command:string`, `schema_version:integer`, `client_message_id?:string`, `resource_scope:object`, `expected_revision?:decimal-string`, `payload:typed object`. Auth actor/server account в envelope клиента необязателен и не является доверенным. `payload_hash` вычисляет/проверяет сервер по определённому canonical encoding; не доверять присланному digest без сравнения content. Текущие body/header поля должны переводиться совместимым adapter.

Идемпотентность имеет область `(authenticated_account, operation_id)`; request type, target и canonical payload входят в неизменяемый binding. Один key нельзя переиспользовать для другого chat, другого media, edit вместо send или текста после редактирования composer. REST и WS, если оба принимают одну команду, должны обращаться к **одному** журналу. Два разных транспорта не создают две отправки.

| Серверное состояние операции, проект | Что это доказывает | Действие клиента |
| --- | --- | --- |
| `pending` | Команда принята к обработке, terminal result ещё нет | Не добавлять новый key; status lookup с backoff. |
| `accepted` | Транзакция домена + receipt + события durable commit | Применить mapping/local echo; доставку/прочтение ждать отдельно. |
| `rejected` + permanent reason | Именно этот неизменяемый payload не принят | Показать причину, сохранить intent/draft; изменение пользователя — новая операция. |
| `rejected` + retryable | Определённо не принят, повтор **того же key** разрешён по контракту | Повторить после Retry-After/capacity recovery. |
| `unknown` | Авторитетного доказательства результата пока нет | `awaiting_reconciliation`; не «ошибка = повтор с новым UUID». |
| `not_found` with authoritative negative proof | В заданном epoch/barrier/key scope нет commit, команда ещё может быть безопасно повторена тем же key | Backend обязан определить этот proof; обычный 404 без barrier им не является. |
| `receipt_expired` | История дедупа старше разрешённого retry horizon | Не создавать дубль автоматически; отдельное восстановление/новое явно подтверждённое действие. |
| `accepted_then_deleted` | Сообщение было создано, позже удалено | Завершить reconciliation terminal state; никогда не воскрешать retry. |

`pending`, `unknown`, `receipt_expired`, negative proof — **проект нового lookup**, текущий общий WS ACK поддерживает только accepted/duplicate/rejected, REST resolver отдельно pending/processing. Новые значения должны появиться и в Rust/Swift decoder до использования.

#### B28.3.2. Серверная транзакция отправки

1. Связать с authenticated session/device/account; проверить revoked/limited, chat kind, effective permissions, blocks/privacy, topic, slow mode, schedule и медиадоступ.
2. Захватить/проверить command journal row по уникальному key. Конкурентные одинаковые запросы ожидают один результат; отличающиеся payload возвращают `operation_id_reused_with_different_payload`.
3. Проверить reply target принадлежит допустимому chat/thread и не раскрывает закрытый источник. Правила reply на tombstone задаются явно.
4. Для forward проверить источник и target независимо; client displayName не подтверждает происхождение.
5. Для media проверить upload owner, terminal validated state, content version и все ссылки. Не «доделать потом» message, обещавший уже доступный media без processing status.
6. В одной транзакции вставить message, immutable client↔server ID mapping, revision/order, receipts и server events/outbox. Оригинальный `client_message_id` остаётся привязанным после edit/delete.
7. Commit. Только затем отправить ACK/HTTP success; event, push и fanout worker могут повторяться идемпотентно.
8. Chat last message/unread/search projections имеют известную causal watermark. Их временный lag не должен заставлять клиент пересылать исходную команду.

Один принятый message может иметь несколько авторизованных device deliveries. Dedup key нельзя задавать device ID вместо account scope без решения multi-device повторов одной операции. Receipt обязателен и для отправителя на его других устройствах.

#### B28.3.3. Schedule, cancel, edit и ordering

- Отложенное сообщение существует как отдельная durable scheduled entity с author, target, immutable payload, schedule revision, UTC deadline. Клиентский таймер не единственный исполнитель.
- Cancel и publish конкурируют атомарно: либо отмена завершена до publish, либо результат возвращает уже созданный message ID. «200 cancelled» и одновременная новая публикация недопустимы.
- Server перезапуск в deadline не теряет schedule и не публикует дважды. Финальный message получает stable key от scheduled entity, а не новый UUID от worker retry.
- Edit отправляется с `expected_revision`; конфликт возвращает текущую revision и доступный canonical document. Старый ответ не затирает новое локальное редактирование.
- Read state монотонный в области chat/topic: delayed read на message 50 не уменьшает read-through 80. Mark unread — отдельная пользовательская отметка, не обратная операция transport read.
- Silent send влияет на notification policy; не означает «не доставлять» и не меняет durable history.
- По одному разговору server order задаётся сервером. `created_at` от устройства не задаёт порядок и не может вернуть message в прошлое.
- Logout/account switch при unknown outcome останавливает worker прежней session generation; старый результат не пишется в базу нового аккаунта. Receipt остаётся доступным правильному аккаунту после повторного входа в рамках согласованного retention.

#### B28.3.4. Retention и cancel semantics, которые backend обязан указать числами

Backend передаёт утверждённые значения: максимальный offline horizon, dedup receipt retention, replay retention, scheduled max horizon, upload TTL, draft media retention, edit/delete window, tombstone retention, status poll interval/backoff ceiling. Эти значения согласованы друг с другом: нельзя хранить unsent intent 30 дней, а dedup receipt 1 день и обещать безопасный автоматический retry. Число 14 дней встречается в историческом handoff replay; оно **не является подтверждённой текущей настройкой сервера**.

### B28.4. WS v2, reconnect и history snapshot

#### B28.4.1. Точная совместимая handshake-форма

Пример соответствует типам текущего parser; это не снятый frame живого сервера:

```json
{
  "event": "connected",
  "protocol_version": 2,
  "event_catalog_version": "catalog-v1",
  "contract_ids": ["nexus-native-backend-delta/1"],
  "capabilities": ["operation_ack", "event_cursor", "replay"],
  "cursor": 1200,
  "resume_from": 1100
}
```

Текущий gate требует все три capabilities и этот contract/catalog; несовпадение не должно незаметно пропускать application mutations. Server head `cursor` в connected — диагностика, **не local applied cursor**. Клиент отправляет `{"event":"resume","cursor":1100}` после чтения собственного durable checkpoint. Не брать resume value из локального wall clock.

Точный operation frame текущего `RealtimeDurableOperation` формируется так: body содержит поля операции; transport добавляет `event`, `operation_id`, `idempotency_key`, причём оба ID одинаковы. Допустимые operation names: `message`, `message_edit`, `message_delete`, `read`, `reaction`, `forward`, `message_pin`, `message_unpin`. Подробные payload schemas этих восьми вариантов backend обязан передать; Swift transport сам их не угадывает.

```json
{
  "event": "operation_ack",
  "operation": "message",
  "operation_id": "msg-fixture-000001",
  "status": "accepted",
  "retryable": false,
  "server_ts": "2026-10-22T08:00:00.000Z",
  "trace_id": "fixture-trace",
  "result": {"message_id": "33333333-3333-4333-8333-333333333333"}
}
```

Успешная запись байтов в socket, HTTP2 delivery, push provider success, ACK одного device и прочтение пользователем — пять разных фактов. `operation_ack` не продвигает event cursor. Если ACK потерян, `/ws/operation-status?operation_id=...` должен вернуть тот же outcome, pending/processing либо account-scoped not-found; не раскрывать чужую операцию.

#### B28.4.2. Replay завершение и атомарность клиента

Текущий control frame:

```json
{
  "event": "replay_complete",
  "from_cursor": 1100,
  "next_cursor": 1160,
  "latest_cursor": 1200,
  "has_more": true,
  "reset_required": false
}
```

При `has_more=true` next строго больше from; latest≥next. Сервер не отправляет пустую страницу с тем же next и has_more=true. Применение страницы и ACK разрешены только после durable commit непрерывного доставленного префикса. Для seq с пропусками необходимо заранее определить semantics: серверная account sequence не должна пропускать невидимые другим recipients номера без предоставленного continuation proof/range; клиент не может угадать, gap это или фильтр.

ACK содержит событие фактически сохранённого префикса:

```json
{"event":"event_ack","event_id":"evt-fixture-1160","cursor":1160}
```

Transaction на клиенте сохраняет domain change либо durable invalidation, event receipt, pending scopes и checkpoint вместе. Crash до commit → replay; crash после commit до ACK → duplicate, без второй реакции/непрочитанного/сообщения. Backend не требует ACK отдельного message как доказательства user-read.

#### B28.4.2а. Scope ACK и готовые envelope fixtures

ACK применяется только к authenticated account/event stream текущего socket и checkpoint активной session generation. Поля account не добавляются в существующий `event_ack` frame: scope берётся из handshake/auth connection. Сервер сверяет, что этот event ID был доставлен именно этому account и что cursor соответствует ему. Скопированный ACK другого аккаунта, event ID с чужим cursor и ACK выше фактически доставленного head не могут подтвердить произвольный диапазон. Если durable ACK хранится server-side per-device, сервер документирует device binding и не удаляет replay для A2 только потому, что A1 подтвердил события. Применение на A1 не является чтением пользователем на A2.

Фикстура совместимой exact window 0/0; все идентификаторы и контент синтетические:

```json
{
  "chat_id": "11111111-1111-4111-8111-111111111111",
  "target_message_id": "33333333-3333-4333-8333-333333333333",
  "messages": [{
    "id": "33333333-3333-4333-8333-333333333333",
    "chat_id": "11111111-1111-4111-8111-111111111111",
    "sender_id": "44444444-4444-4444-8444-444444444444",
    "client_temp_id": "msg-fixture-000001",
    "created_at": "2026-10-22T08:00:00.000Z",
    "text": "Тестовое сообщение Nexus",
    "is_mine": true,
    "is_e2ee": false
  }],
  "has_older": false,
  "has_newer": false,
  "older_cursor": null,
  "newer_cursor": null
}
```

Это fixture для decoder, не ответ обнаруженного работающего сервера. Для anchor 0/0 наличие более ранних/поздних messages выражается has_older/has_newer и cursor самого anchor; client не требует false всегда. Для общего окна допустимы ≤before+after+1 уникальных message, anchor присутствует ровно один раз. Нельзя отдавать empty messages с 200 в этой схеме вместо authorized 404.

Пример terminal lookup после удаления: те же identity/client key, `committed:true,deleted:true,status:"deleted",created_at:null`. Новая отправка запрещена, даже если history window 404. Фикстуры из B28.2.1 и этого пункта должны прогоняться прямо через `MessageCommitReceiptCodec` и `MessageHistoryWindowCodec`, не только JSON Schema validator.

Transport ACK выше с `result:{message_id}` показывает минимальную **форму envelope**, не достаточный receipt для полной domain reconciliation. Для production `result` обязан содержать согласованный typed result либо reference на авторитетный receipt; до проверки target/owner/client mapping UI не считает произвольный message ID доказательством принятия своей команды.

Пример reset control текущего parser:

```json
{
  "event": "replay_reset_required",
  "reason": "retention_expired",
  "requested_cursor": 100,
  "oldest_cursor": 1000,
  "latest_cursor": 1200,
  "scope": ["chats", "messages", "unread"]
}
```

Причина здесь — fixture enum, не обещание текущего backend exact spelling. Unknown bounded reason сохраняется диагностически; missing/invalid scope не заменяется wipe-all. Дополнительные scopes Feed должны быть согласованы и поддержаны adapter/reconciler до публикации сервером.

Минимальные отрицательные fixtures транспортного parser (каждая отдельный frame):

```json
{"event":"message_edited","event_id":"evt-bad-1","cursor":"1160"}
```

```json
{"event":"message_edited","event_id":"evt-bad-2","cursor":true}
```

```json
{"event":"message_edited","event_id":"evt-bad-3","cursor":1160,"sequence":1161}
```

Ни одно из этих сообщений нельзя ACK как успешное. Отдельно тестируется integer 9007199254740993 без округления и без экспоненциальной записи на каждом JSON/queue/proxy hop; сервер не вправе ограничить тест только Swift decoder. При границе Int64 нужен protocol upgrade/epoch migration до переполнения; изменение числового типа на string без версии не допускается.

#### B28.4.3. Durable событие и full catalog

**Проект event-specific schema**, совместимый с envelope текущего WS и расширяющий его:

```json
{
  "event": "message_edited",
  "event_schema_version": 1,
  "event_id": "evt-fixture-1160",
  "account_id": "44444444-4444-4444-8444-444444444444",
  "cursor": 1160,
  "sequence": 1160,
  "chat_id": "11111111-1111-4111-8111-111111111111",
  "message_id": "33333333-3333-4333-8333-333333333333",
  "resource_revision": "7",
  "operation_id": "edit-fixture-000002",
  "reconciliation_targets": [
    {"scope":"messages","chat_id":"11111111-1111-4111-8111-111111111111"},
    {"scope":"chats","chat_id":"11111111-1111-4111-8111-111111111111"}
  ]
}
```

`resource_revision`, `operation_id` и целевые named schemas здесь требуют согласования. `account_id` — владелец потока recipient; actor может быть другим пользователем и хранится отдельно. Один event ID при replay не меняет event name/schema/cursor/targets. Для нескольких recipients определить уникальность ID и собственный cursor каждого account; нельзя предполагать одинаковый cursor у всех участников.

| Семейство событий, требуемый каталог; имена — проект, если не объявлены текущим контрактом | Authorized recipients | Минимальная семантика |
| --- | --- | --- |
| `message`, `message_edited`, `message_deleted` | Участники по visibility + другие devices отправителя | Message/chat/topic, revision, safe payload либо exact invalidation; deletion scope. |
| `message_delivery_changed`, `message_read_changed` | Разрешённые отправитель/участники | Receipt aggregate/device semantics, monotonic through ID/order; без раскрытия hidden readers. |
| `message_reaction_changed`, `message_pin_changed` | Читающие этот source | Canonical aggregate revision и собственная реакция recipient отдельно. |
| `chat_changed`, `chat_membership_changed`, `chat_permission_changed` | Затронутые account/читающие участники | Смена прав имеет revision и invalidates cached actions/media. |
| `topic_changed`, `scheduled_message_changed` | Имеющие доступ к topic/schedule | Closed/archived/moved states; target mapping после публикации. |
| `feed_post_changed`, `feed_comment_changed` | Видящие source или owner изменяемых prefs | Post/comment IDs, revision/tombstone, exact counters/invalidation. |
| `feed_reaction_changed`, `feed_poll_changed` | Разрешённые читатели | Versioned aggregate/own state, закрытие опроса и снятие выбора. |
| `feed_preferences_changed`, `feed_collection_changed` | Только account owner devices | Bookmarks/follows/interests/hidden/collections; без утечки личного списка. |
| `feed_role_changed`, `feed_moderation_changed` | Раздельные role holders, subject, reporter | Отдельные public effect и private case state; report evidence не всем читателям. |
| `media_processing_changed`, `media_access_changed` | Владельцы upload и разрешённых references | Processing/ready/rejected/revoked + revision; не everlasting signed URL. |
| `gif_library_changed`, `sticker_library_changed` | Только library owner devices | Сейчас parser знает `library` = gifs/stickers и integer `revision`; это hint, затем REST snapshot. |
| typing/presence/recording activity | Члены с разрешённой visibility | Ephemeral TTL; не влияет на durable cursor/unread. |

Каждая строка каталога требует request/producer, required fields/types, max size, target scopes, ordering domain, retry/dedup, authorized recipients, minimum client build, unknown-version fallback, retention, redaction, fixture. Не выпускать событие, пока каталог и клиент не могут его обработать.

#### B28.4.4. Безопасные неизвестные события и malformed frames

- **Known event с неизвестным необязательным полем:** дополнительное поле сохраняется/игнорируется по schema compatibility; не теряется обязательный content.
- **Unknown name с заявленным catalog fallback `invalidate_only`:** только если `reconciliation_targets` валидны, известны и полностью покрывают эффект. Клиент durable сохраняет bounded metadata/quarantine, pending REST reconciliation и cursor; ACK допустим, но незнакомый payload не становится domain state.
- **Unknown name без полного безопасного fallback:** не ACK поверх него, остановить продвижение, diagnostic incident и документированный reset/recovery. Нельзя выдать произвольный skip cursor.
- **Known event с плохим UUID/account/cursor/targets:** отказ всей соответствующей durable batch boundary; более позднее событие не допускает cumulative ACK через повреждённое.
- **Unsupported contract/catalog:** не переименовывать события для прохождения parser; negotiated update либо сохранение локального состояния до совместимого build.

#### B28.4.5. Snapshot + tail: обязательный протокол нового сервера

**Проект** start snapshot result: `snapshot_id:string`, `snapshot_schema_version:int`, `account_id:ID`, `scope:typed scope`, `watermark:WS cursor type`, `page_token:opaque string|null`, `expires_at:UTC`, `capabilities_revision:decimal-string`. Все страницы одного snapshot имеют тот же ID/schema/watermark/owner. Возобновление допустимо до expiry; не смешивать страницы разных snapshots после нового логина.

History page: `items:[Message]`, `next_page_token:null|string`, `has_older:bool`, `has_newer:bool`, `range_start/end`, `gaps:[typed range]`, `as_of_cursor`. `gaps` различает не загружено/потеря прав/retention/deleted; пустая страница не означает «все данные удалены». Concrete schema диапазонов и generation должен быть согласован.

Reconciliation GET возвращает `X-Nexus-As-Of-Cursor` либо equivalent body field. Снимать pending invalidation можно только если response watermark покрывает triggering cursor и клиентский scope generation не изменился за запрос. Новый event для chat A во время fetch chat A не теряется; fetch chat B не очищает A.

При reset сервер отдаёт причину и scopes. Клиент строит shadow snapshot, сверяет IDs/revisions/count/checksum по scope, атомарно переключает server projection, затем tail после watermark. **Не удаляются:** локальные drafts, outbox immutable intents, неизвестные outcomes, локальные media references и пользовательские reading positions. Отсутствие source в новом snapshot не очищает unsent comment автоматически; он остаётся восстанавливаемым с ошибкой доступа.

### B28.5. Лента: полный серверный набор под существующие действия

#### B28.5.1. Разделить три уровня данных

1. **Общий контент:** posts/comments/polls/media/community identity/revisions/moderation public effect. Авторитетен сервер; private авторство/права не принимаются из snapshot пользователя.
2. **Account preferences:** bookmarks, own reactions/votes, followed authors/communities, interests, hidden/not-interested, blocked authors, collections. Синхронизируются только между устройствами владельца.
3. **Device/local state:** scroll anchors по режиму, незавершённая форма, caret/selection, media import progress, player position. Cloud drafts/reading — отдельная явно утверждённая capability; отсутствие сервера не обнуляет local state.

Не отправлять весь account snapshot как «обновление ленты»: это позволило бы клиенту перезаписать чужие posts, counters, роли и audit. Нужны typed команды на конкретные поля.

#### B28.5.2. Все FeedAction и обязательные серверные зависимости

Названия в первом столбце — реальные действия Swift. Семантические команды во втором столбце — **проект**; route names и DTO закрепляются в контракте.

| Текущий action/метод | Требуемая команда/чтение | Правило и результат |
| --- | --- | --- |
| `page`, `post`, `loadSnapshot` | feed.page / post.get / preferences.snapshot | Независимые forYou/subscriptions; exact post; snapshot только account-scoped. |
| `publish` | post.publish | Draft snapshot + stable ID + ordered media + author/community capability; receipt с revision. |
| `updatePost` | post.edit | title/body/tags/media с expected revision; не silently менять kind/poll. |
| `deleteOwnPost` | post.delete | Own author; tombstone, освобождение references по policy, event; сохранение pending drafts отдельно. |
| `setLike`, `setReaction` | post.reaction.set | Целевое состояние, не toggle; heart/like alias согласованы, не считать дважды. |
| `setCommentReaction` | comment.reaction.set | Комментарий принадлежит post, не deleted; canonical selected+counts. |
| `addComment`, `submitComment` | comment.publish | Text/photo/voice/sticker/reply, stable ID, source context; draft witness only client. |
| `editComment`, `deleteOwnComment` | comment.edit / comment.delete | Own author + expected revision; quote/anchors сохраняются на tombstone. |
| `vote` | poll.vote.set | `option_id` либо null для снятия; option принадлежит poll, closed check; atomic aggregate. |
| `acceptAnswer` | question.answer.set | Post type question, author или scoped moderator; выбранный живой comment из этого post либо null. |
| `setSaved` | bookmark.set | Только own preference; снятие из saved не меняет source. |
| `setFollowing`, `setFollowingCommunity` | follow.author.set / follow.community.set | Own preference + target visibility; membership подписки/группы не смешивается с Feed follow. |
| `setHidden`, `setNotInterested` | feed.preference.set | hide и ranking negative signal раздельны; обратимость; не удаляет source всем. |
| `setBlocked` | feed.author.block.set | Уточнить scope: Feed-only hidden author или global user block; не создавать глобальный block по одной UX-кнопке без решения. |
| `setInterests` | feed.interests.replace/patch | Canonical known categories; влияние на rank, не исчезновение всех иных тем. |
| `createCollection`, `renameCollection`, `deleteCollection` | collection.create / rename / delete | Account ownership, stable ID, revision, bounded name; удаление папки не удаляет source posts. |
| `setCollectionPost` | collection.membership.set | Только owned collection + visible post; inclusion сохраняет post в saved как сейчас; исключение не обязано снимать глобальный saved. |
| `setCuratorPick` | curator.selection.set | Scoped curator/owner/admin, revision, audit. |
| `report`, `resolveReport`, `appealReport` | report.create / decide / appeal | Reporter-only case, scoped moderator, current decision revision, safe public effect отдельно. |
| `grantRole`, `revokeRole` | feed.role.grant / revoke | Только administrator по scope; owner требует community; audit, запрет privilege escalation. |
| `rememberSearch`, `clearRecentSearches` | Local; optional preferences search-history sync | Не отправлять тексты поисковых запросов на сервер только ради local recents. |
| `setModeScrollAnchor`, `setCommentScrollAnchor` | Local; optional reading-state sync | Anchor связан с mode/post/query; не сбрасывать при новой странице. |
| `saveDraft`, `loadCommentDraft`, `saveCommentDraft` | Local durable; optional draft sync | Revision conflict; server acknowledgement старой публикации не стирает новую редакцию. |
| `importPhoto`, `importVoice`, `importMedia`, `mediaURL`, `discardUnreferencedMedia` | Upload/media/download reference subsystem | Local import — не публикация; файл удерживается до подтверждённого переноса references. |

#### B28.5.3. Проект wire DTO и типы

Новые canonical поля ниже — проект, не прямой сериализованный Swift `FeedPost`:

| DTO | Поля |
| --- | --- |
| `FeedPost` | `post_id:ID`, `revision:decimal-string`, `kind:enum`, `author:VerifiedActor`, `community_id:ID\|null`, `category:enum`, `title:string`, `body:RichText`, `tags:string[]`, `media:MediaRef[]` ordered, `poll:Poll\|null`, `created_at:UTC`, `edited_at:UTC\|null`, `deleted_at:UTC\|null`, `visibility:typed policy`, `moderation_state:enum`, `accepted_answer_id:ID\|null`, `is_curator_pick:bool`, `counters:CounterSnapshot`, `viewer:PostViewerState` |
| `FeedComment` | `comment_id:ID`, `post_id:ID`, `revision:decimal-string`, `author`, `body`, `media[]`, `voice:VoiceRef\|null`, `sticker:StickerRef\|null`, `reply_to_comment_id:ID\|null`, `quote:ImmutableQuote\|null`, `created_at/edited_at/deleted_at`, `reactions`, `viewer` |
| `VerifiedActor` | `actor_id:ID`, `kind:user/channel`, `display_name`, `avatar:MediaRef\|null`, `verification:server enum\|null`; displayed text не право. |
| `RichText` | `text:string`, `entities:typed array`, `encoding_version:int`; offsets/length указаны в контракте; URL/mention имеют собственный type. |
| `CounterSnapshot` | counts nonnegative safe integers или decimal strings по единому контракту, `revision`, `as_of_cursor`; comment count считает только доступные живые комментарии по policy. |
| `PostViewerState` | `reaction:enum\|null`, `saved:bool`, `following_author/community:bool`, `hidden/not_interested:bool`, `allowed_actions:string[]`, `permissions_revision` |
| `Poll` | stable poll/option IDs, `question`, `options[{id,text,count}]`, `selected_option_id`, `closed_at`, `revision`, `results_visibility`; агрегаты не показывают чужой тайный выбор. |
| `ImmutableQuote` | source comment ID/revision, snapshot author label/text + safe unavailable state; не произвольный local file path. |

Enums текущего UI: kinds text/photoCarousel/question/poll; categories technology/design/life/questions; reactions heart/thumbsUp/fire/laugh/wow; media photo/video/audio. Новое wire snake_case допускается только с явным mapping. Unknown kind/reaction/category сохраняется как unknown с безопасной карточкой/недоступным действием, не ломает загрузку других records.

**Важный объем данных:** текущий local FeedPost содержит все comments и вычисляет commentCount из массива. Server pagination не должна притворяться полной коллекцией: требуется adapter с отдельным canonical total/loaded range. Иначе после первой страницы UI ошибочно покажет 20 вместо 500 комментариев и удалит unseen comments при очередном snapshot merge.

#### B28.5.4. Пагинация, ранжирование, поиск и счётчики

- `feed_session_id`, `ranking_version`, `snapshot_watermark`, `query_fingerprint` связаны с cursor и account. Query включает mode/search/author/tag/category/savedOnly/collection/curatorPicksOnly. Cursor другой query/account отвергается typed error.
- Rank фиксируется на срок browsing session. New content — новый watermark/banner; не менять ID/порядок уже отданных items под текущим scroll без явного refresh.
- `next=null` означает конец конкретного query snapshot. New likes/interests не должны выдавать бесконечный повтор одной страницы.
- Search результаты содержат source kind/id/revision/highlight; backend определяет язык/tokenization/diacritics, не возвращает hidden private content через count/snippet.
- Optimistic count уточняется canonical revision: delayed response rev7 не откатывает rev8. Повтор `set heart` оставляет +1, а не +2; смена heart→fire атомарно меняет обе суммы.
- Для large counters выбрать lossless сериализацию; нельзя на одной странице отдавать число, а на другой строку без tagged schema.
- Реклама/платный ranking не являются частью этого задания. «Для вас» может начинаться с понятного детерминированного ranking, сохраняя interests/follow/hidden semantics.

#### B28.5.5. Пересылка поста и комментария в обычный чат

Требуется отдельная typed server command, **проект** `feed.forward`:

```json
{
  "operation_id": "forward-fixture-000001",
  "target_chat_id": "11111111-1111-4111-8111-111111111111",
  "client_message_id": "forward-fixture-000001",
  "source": {
    "kind": "feed_comment",
    "post_id": "post-fixture-01",
    "comment_id": "comment-fixture-02",
    "expected_revision": "3"
  },
  "include_author": true,
  "commentary": null
}
```

Сервер читает canonical source и формирует snapshot; клиентский текст/author не может заменить доказательство источника. Исторический message forward endpoint покрывает message→message, не эту новую source union. Результат: accepted mapping на **chat message**, `origin:{kind,id,post_id,revision,author,source_access_state}`, ordered media references и public/deep-link target, если разрешён.

Обязательные случаи:

1. Text/photo carousel/poll/question post → один logical forward; poll snapshot не даёт голосовать в копии без source permission.
2. Comment text/photo/voice/sticker/quote → корректный автор комментария, post context и exact comment anchor.
3. Multi-recipient forward → parent batch operation с per-target child operation IDs/results. Один недоступный target не должен заставлять повторно отправить в уже успешные targets. Решение all-or-nothing или partial подтверждается contract; предпочтение здесь — явный per-target result.
4. Source edited между preview и send → conflict/current revision либо documented snapshot policy; нельзя silently подписывать старый текст новой revision.
5. Source deleted/revoked → typed unavailable/tombstone; cache/full-text fallback не обходит доступ.
6. Source закрыт для получателя → заранее утверждённая policy: запрет пересылки либо разрешённый immutable copy с private origin; никакого случайного раскрытия приватного preview по URL.
7. Download forwarded media проверяет reference целевого message и действующие права, а не membership отправителя в исходнике.
8. Copy link проверяет доступ отдельно от forward. Удалённый post/comment даёт устойчивый экран unavailable; source URL не запускает mutation.
9. В demo/local mode текущие `nexus-feed://` ссылки продолжают работать внутри account. Их нельзя отправлять другому пользователю как доказанно рабочий серверный deep link.

### B28.6. Группы, каналы, темы: разрешения и атомарность

#### B28.6.1. Existing adapter bodies

Существующие запросы нужно поддержать через compatibility layer либо заменить после обновления client binding:

- Create `POST /chats/`: `type,title,participant_ids,description,is_public,requires_approval`.
- Edit `PATCH /chats/{id}`: `title,description,is_public,requires_approval`.
- Notification preference `PATCH /chats/{id}/notifications`: `enabled:bool` — личная настройка account, не mute всех членов.
- Join `POST /chats/{id}/join`; join-code `POST /chats/join-by-code` с `code:string`.
- Invite create `POST /chats/{id}/invites`: `expires_hours:int,max_uses:int`; fetch и revoke по code. Значение 0/unlimited должно иметь утверждённую семантику, не предположение backend.
- Join decision `POST /chats/{id}/join-requests/{user}`: `action` равен `approve` или `reject`; request revision добавляется в новую схему.
- Add member `POST /chats/{id}/members`: `user_id`.
- Edit member `PATCH /chats/{id}/members/{user}`: `role,custom_title,permissions:{string:bool}`; нужен строгий allowlist keys.
- Remove `DELETE /chats/{id}/members/{user}` и delete community `DELETE /chats/{id}?for_everyone=bool` имеют разные ownership effects.
- Topic list/create/history/send находятся в `/community/...`; topic ID не должен заменять chat ID в старом `/messages/{chat_id}`.

#### B28.6.2. Минимальная server permission matrix

Это обязательный authorization baseline с местами для явной политики, а не «всем всё разрешено». Бесплатность не снимает принадлежность данных и роль администратора.

| Операция | Обычный участник | Admin с выданным правом | Owner | Не участник / banned |
| --- | --- | --- | --- | --- |
| Читать private history/media | Только доступный период/темы | Тот же visibility scope | Тот же privacy policy | Запрет; public preview отдельно |
| Отправить в группу | `can_send_messages` и не restricted/slow-mode blocked | По effective permissions | По effective policy | Запрет |
| Публиковать в канал | По умолчанию нет | `can_post_messages` | Да | Нет |
| Редактировать своё message | Разрешённый window/kind | Свои + отдельно `can_edit_messages` для канала | По явно заданной policy | Нет |
| Удалить своё/чужое всем | Свои при разрешении | `can_delete_messages` для чужих | Да в scope | Нет |
| Pin/unpin | По chat policy | `can_pin_messages` | Да | Нет |
| Изменить название/описание | Нет | Сейчас клиент проверяет `can_change_info` | Да | Нет |
| Создать invite/add/review request | По policy; client admin path пока требует роль | `can_invite_users` | Да | Join собственным request, без grant |
| Назначить admin | Нет | Только explicit `can_promote_members` и subset grantable rights, если продуктом разрешено | Да после подтверждённого permission catalog | Нет |
| Снять admin | Нет | Только если явно разрешено policy | Да, кроме protected owner | Нет |
| Remove member | Нет | Только разрешённые lower-role targets | Да, кроме self/последнего owner по отдельному flow | Нет |
| Передать ownership | Нет | Нет | Recent auth + target accepted + CAS | Нет |
| Удалить community всем | Нет | Нет | Да + separate destructive command | Нет |
| Настроить own notification | Да | Да | Да | Только существующая personal preference, не разрешение читать |
| Создать/закрыть topic | По policy | `can_manage_topics` | Да | Нет |
| Экспорт/статистика | Только публичные агрегаты, если разрешено | Scope-specific capability | Scope-specific capability | Без private данные |

`can_post_messages`, `can_delete_messages`, `can_manage_topics` и прочие новые keys — **проект каталога**, за исключением двух точных keys уже использованных client (`can_change_info`, `can_invite_users`). Backend должен вернуть `effective_permissions`, `grantable_permissions`, `permissions_revision`, `role_revision` и ограничения assignment; client не должен сам дописывать права.

Для Feed отдельные roles editor/owner/curator/moderator/administrator с community/category scope. Feed owner локально удовлетворяет не-admin roles внутри scope; administrator удовлетворяет все. Правила server grants надо явно перенести, включая запрет owner без community и scoped administrator. Self-selected client roles игнорируются.

#### B28.6.3. Races, которые нельзя оставлять «как получится»

- Два join по invite с последним доступным use → только один увеличивает membership/use, другой получает истёкший/исчерпанный invite без phantom membership.
- Revoke invite и join → один согласованный transaction order; принятый join не исчезает из lookup.
- Admin понижен одновременно с delete/approve → решение по авторитетной версии прав в момент commit; invalidated capabilities рассылаются devices.
- Owner удаляет account/выходит → либо ownership transfer, либо explicit community closure; не остаётся community без ответственного owner случайно.
- Linked discussion channel post ↔ group thread имеют immutable mapping. Feed comment ID не подставляется вместо discussion message ID.
- Topic archive/close → уже набранный draft сохраняется, send получает typed closed state; reopening не меняет topic ID.
- Membership history visibility задаётся effective join revision/time; search/media/forward/notifications соблюдают тот же cutoff.
- Member count/unread/chat list обновляются causally после change; server reset не возвращает revoked chat как активный writable.

### B28.7. Медиа и resumable transfer: конкретное задание

#### B28.7.1. Что есть сейчас и чего не хватает

Старый foreground flow: multipart upload → `{url}` → POST message с attachment URL/type/caption/name/size/width/height/duration/waveform/caption_placement/circle flags. Клиент сохраняет часть отсутствующей metadata локально после receipt. Для нового ядра нужен контракт по immutable media ID: иначе при новом входе или другом устройстве waveform/caption position могут исчезнуть, а временный signed URL стать «идентичностью файла».

**Проект media lifecycle:** upload_created/uploading/uploaded/validating/processing/ready/rejected/expired/aborted. `ready` и `attached` разные оси: готовый объект может иметь несколько references, публикация — отдельная транзакция. Backend не должен держать одну boolean uploaded вместо статусов.

#### B28.7.2. Typed операции

| Семантическая команда, проект | Request fields/types | Result fields/types и гарантии |
| --- | --- | --- |
| upload.create | operation_id, purpose enum, filename string, declared_mime, total_bytes decimal-string/int64 по schema, content_sha256 hex, encrypted bool | upload_id, expires_at, max_part_bytes, accepted_mime/size limits, mode sequential-offset/multipart, status; повтор create тот же ID |
| upload.status | upload_id | owner-bound state, committed ranges/part receipts, total bytes, checksum status; не просто URL |
| upload.part | upload_id, part_number/int64 offset, byte_count, sha256, opaque request body | range/part receipt; тот же part+checksum возвращает тот же результат, другой checksum конфликт |
| upload.complete | operation_id, upload_id, ordered part receipts, expected checksum | media_id/version, validation/processing status или rejected reason; missing range не accepted |
| upload.abort | operation_id, upload_id | terminal status; accepted message references не удаляются |
| media.get/renew | media_id, immutable version, authorized reference context, preferred variant | location с TTL, bytes/mime/ETag/hash/variant/status, allowlisted delivery hosts |
| media.attach | внутри message/post/story transaction | reference_id/resource/version; object owner и rights проверены; не отдельное окно гонки |
| media.delete-reference | resource revision/operation | tombstone reference + policy; физический GC позже после остальных references/retention |

Для ciphertext upload `content_sha256` относится к ciphertext, plaintext hash/keys не передаются автоматически. Filename/MIME тоже могут быть encrypted metadata в таком режиме; отдельный DTO обязателен.

#### B28.7.3. Серверная обработка и delivery

- Verify actual byte count, magic/content type, dimensions/duration и decoding limits. Declared MIME не считается доказательством формата. Нормализация EXIF/orientation не должна менять вид crop без согласованной metadata.
- Оригинал имеет immutable content version; transcode/poster/thumb — отдельные variant IDs/hashes. Новый preview не заменяет full-resolution original.
- Processing jobs идемпотентны по media+variant+pipeline version; повтор queue delivery не создаёт неограниченное число objects. Failure даёт конкретный safe error и retry policy.
- Для большого видео фиксировать available variants/codec/container/bitrate, streaming/range support и readiness. Пока transcode идёт, клиент показывает processing state вместо «успешно отправлено и вечно чёрный плеер».
- Download resume: Range request, Content-Range, ETag/If-Range, known content length, одинаковая immutable версия. Изменился ETag — не дописывать кусок нового файла к старому.
- Истёкший signed URL → авторизованный renew. Права отозваны → denial, а не бесконечный renew loop. URL не логировать и не использовать как permanent message ID.
- CDN/private caching policy соответствует purpose: public avatar, private chat, view-once, secret attachment не смешиваются одной cache key policy.
- Media outside allowed origin не скачивать server-side без SSRF policy. URL GIF/provider проходит отдельную selection capability; не универсальный arbitrary fetch proxy.
- Upload quota/storage/flood limits задаются прозрачными technical limits для всех пользователей; отсутствие Premium не превращается в отсутствие защиты от исчерпания ресурсов.

#### B28.7.4. References и отсутствие потерь

Использующие ресурс сущности: unsent intent/draft, scheduled message, accepted message, forward, Feed post/comment/voice, story, profile photo и library item. Backend хранит reference policy, client держит local file, пока server reconciliation не подтвердил, что все необходимые copies доступны. Не чистить media только потому, что один UI screen закрыт.

При delete source определено, разрешено ли сохранённой пересылке держать собственную копию. При view-once/TTL запрещено случайно сделать бессрочный public CDN URL. Garbage collector использует quarantine/grace interval, query последнего reference, retryable delete job и evidence, а не возраст файла без проверки references. Если commit и GC гоняются, transaction/ref lease должен предотвратить публикацию уже удалённого объекта.

#### B28.7.5. GIF, stickers, emoji libraries

Реальные endpoints adapter: `/gifs/status`, `/gifs/search`, `/gifs/trending`, `/gifs/library`, `/gifs/sync`, `/gifs/favorites`, `/gifs/reselect`; `/stickers/catalog`, `/stickers/installed`, `/stickers/packs/{id}`, install/uninstall, `/stickers/installed/order`, `/stickers/sync`, `/stickers/search`, favorites/recent. Search/trending GIF отправляют chat_id,query/position,limit,locale,country. Отправка GIF в `/messages/` использует `gif_token`, sticker — `sticker_id`, оба с `client_temp_id`.

Требуется: server-validated provider capability scope/expiry, immutable document revision, format/codec metadata, signed asset locations, attribution, pack manifest, installed order, favorite/recent revision, incremental sync/tombstones и полного reset snapshot. GIF reselect получает новый capability вместо повторного использования expired token. Добавление в recent выполняется ровно один раз по successful logical send, не на каждый retry. Удаление pack не уничтожает уже законно отправленный sticker без согласованной unavailable policy.

### B28.8. Набор обязательных fixtures и end-to-end приёмки

Проверки ниже — **задание на server/client integration**, а не заявление, что они уже прошли. Для каждого кейса предоставить: seed manifest, точные HTTP/WS request/response JSON, fault injection step, expected server rows/events, expected client state после restart, redacted trace IDs и machine-readable result. Скриншот UI дополняет проверку state, но не заменяет её.

#### B28.8.1. Общая seed-модель

Минимум два аккаунта A/B и третий C без доступа; у A два устройства A1/A2, у B B1; private chat A-B, group с owner/admin/member/limited/banned, private channel с linked discussion, две темы open/closed; Feed public/private-community posts каждого kind, own/foreign comments с text/photo/voice/sticker/reply, archived/deleted sources; upload ready/processing/rejected/expired. Данные синтетические, никаких настоящих tokens/номеров/фото.

Для больших наборов: одинаковые timestamps, Unicode combining marks/emoji ZWJ/RTL/кириллица, граничные max lengths, более одной страницы, удалённый middle anchor, большое число comments/reactions, два concurrent mutations, file с нулевой длиной/граничным размером/плохим checksum. Performance dataset и budget утверждаются отдельно по целевым устройствам, а не выдаются за unlimited guarantee.

#### B28.8.2. Message/outbox fixtures

| ID | Сценарий | Обязательный результат |
| --- | --- | --- |
| MSG-01 | Text/reply с одним stable key, HTTP retry 5 раз | Один message, один logical event effect, один mapping, consistent receipt. |
| MSG-02 | Тот же key, другой text/chat/media/type | 409/conflict с code; исходный message неизменен. |
| MSG-03 | Commit произошёл, TCP response потерян | Lookup восстанавливает receipt; повтор того же key не создаёт второй message. |
| MSG-04 | Timeout до server commit | Same-key retry либо authoritative pending; не потерян draft. |
| MSG-05 | Commit receipt есть, history projection 404/lag | Клиент остаётся в reconciliation; новый POST с новым ID отсутствует. |
| MSG-06 | Commit был, message удалено до lookup | Terminal committed-deleted; сообщение не возрождается. |
| MSG-07 | Crash клиента после durable enqueue до сети | После restart сохранены payload/media/reply/key, одна отправка. |
| MSG-08 | Crash после server acceptance до local receipt commit | Replay/lookup сводит один local echo к canonical message. |
| MSG-09 | REST и WS одновременно с одним key | Один journal result независимо от транспорта. |
| MSG-10 | Ложный sender/account в body | Server actor из auth; чужие данные не читаются/пишутся. |
| MSG-11 | Переключение аккаунта при pending response | Старый result не попал в новый account; old queue paused/safely scoped. |
| MSG-12 | Ошибки 401 refresh/403/409/422/429/5xx | Разные typed states, no draft loss, retry policy сохранена. |
| MSG-13 | Edit race rev3 и rev3 с двух устройств | Один accepted edit, другой conflict; поздний result не откатил rev4. |
| MSG-14 | Read-through 80 затем delayed 50 | Read state остаётся≥80, unread не увеличился ошибочно. |
| MSG-15 | Pin/reaction/delete repeat | Desired state сохраняется, counter не отрицательный и не увеличен повтором. |
| MSG-16 | Cancel scheduled одновременно с worker publish | Единственный terminal outcome: cancelled либо published с message ID. |
| MSG-17 | Возобновление после истёкшего receipt retention | Нет слепой отправки с новым key; typed recovery required. |
| MSG-18 | Вложения/albums/voice/video-circle/GIF/sticker/forward | Тип, порядок, caption, waveform, provenance одинаковы на A1/A2/B1. |

#### B28.8.3. History/realtime fixtures

| ID | Сценарий | Обязательный результат |
| --- | --- | --- |
| SYN-01 | Initial snapshot + новые события во время всех страниц | Ни потери, ни дублирования на стыке watermark/tail. |
| SYN-02 | Replay duplicate event с тем же metadata | Один domain effect; ACK безопасно повторён. |
| SYN-03 | Event приходит out of order/gap | Buffered/replay по определённой policy; ACK не перескакивает gap. |
| SYN-04 | Один event ID с другим cursor/type/targets | Integrity error, не silent overwrite. |
| SYN-05 | ACK потерян после client commit | Replay duplicate, state не меняется вторично. |
| SYN-06 | Crash до/после local atomic event commit | Checkpoint соответствует persisted projection/pending scopes. |
| SYN-07 | Cursor expired/reset scoped | Новый snapshot, local drafts/outbox/unknown outcomes/media сохранены. |
| SYN-08 | Unknown safe invalidate_only event | Durable quarantine+scope invalidation; затем ACK, REST covers cursor. |
| SYN-09 | Malformed known/unknown unsafe event среди batch | Нет ACK через повреждённый event; documented recovery. |
| SYN-10 | Старый REST response приходит после нового event | CAS/as-of не очищает новое pending invalidation. |
| SYN-11 | Одновременно pending chat A и B, fetched только B | A остаётся pending. |
| SYN-12 | History timestamps одинаковы, insertion между page requests | Stable tie-breaker; все IDs ровно один раз, exact anchor. |
| SYN-13 | Window 0/0, boundaries и deleted target | Exact one message либо authorized unavailable; нет соседней подмены. |
| SYN-14 | Wrong contract/catalog/missing capabilities | Handshake blocked, сохранён outbox, нет application mutation. |
| SYN-15 | Frame >128 KiB, batch>64, bool/fraction/string cursor | Typed rejection без частичного ACK; server limits согласованы. |
| SYN-16 | Revoked session/socket и задержанный old event | Не применяется после generation switch; refresh не воскрешает session. |

#### B28.8.4. Feed/community fixtures

| ID | Сценарий | Обязательный результат |
| --- | --- | --- |
| FED-01 | Publish всех четырёх kinds, retry/crash | Один post с полным content, media order и poll options. |
| FED-02 | Comment text/photo/voice/sticker/reply + restart | Exact author, reply quote, voice waveform/duration, draft witness сохранены. |
| FED-03 | Set heart/fire/remove с повтором и reorder | Canonical own reaction + totals, no double count. |
| FED-04 | Vote→смена option→remove; poll closed race | Один актуальный голос, totals consistent, closed typed error. |
| FED-05 | Edit/delete own/foreign post/comment | Own permitted, foreign denied; tombstone/references безопасны. |
| FED-06 | Accept answer/снять/удалить выбранный comment | Только question owner/scoped moderator; no dangling accepted answer. |
| FED-07 | ForYou/subscriptions/search/saved/collection/category pages | Раздельные query-bound cursors, anchor не сброшен, end корректен. |
| FED-08 | Новые posts/reactions во время scroll | Существующий порядок не скачет; refresh получает новую session. |
| FED-09 | Collections create/rename/delete/inclusion | Личная ownership, source не удалён; inclusion→saved как локальная логика. |
| FED-10 | Hide/notInterested/block/interests на A1/A2 | Own preferences synced; B не получил private state. |
| FED-11 | Forward post/comment в chat + lost ACK | Один target message, exact source/comment anchor, media доступны recipient по policy. |
| FED-12 | Source deleted/private/revoked после forward | Устойчивый unavailable/copy policy, ни crash, ни приватной утечки. |
| FED-13 | Batch forward 3 targets, один отказ | Accepted targets не отправлены вторично; per-target durable outcomes. |
| FED-14 | Post с >1 страницы comments | Full total отдельно от loaded array, нет удаления невидимых comments. |
| FED-15 | Scoped role/curator/report/appeal + revoke race | Права на commit, audit, reports private, public effect безопасен. |
| FED-16 | Demo import / повтор import / foreign account | Детерминированный mapping, no duplicates, fixture content не случайно public. |
| COM-01 | Invite maxUses=1, два join одновременно | Один use/member; второй coherent denial. |
| COM-02 | Join request approve/reject/revoke retry | Один terminal membership, stale decisions конфликтуют. |
| COM-03 | Admin без конкретного права | 403 + effective capabilities, независимо от видимости кнопки. |
| COM-04 | Assign role с неизвестным/невыдаваемым permission | Rejected, no privilege escalation. |
| COM-05 | Transfer ownership/owner logout/delete | Атомарная policy, без бесхозной community. |
| COM-06 | Private history cutoff + search/forward/media | Один и тот же access boundary во всех способах чтения. |
| COM-07 | Topic close/archive/reopen + pending draft | Stable ID, typed rejection, draft не потерян. |
| COM-08 | Channel discussion message и Feed comment с похожим ID | Namespaces не смешаны, открывается правильный source. |

#### B28.8.5. Media fixtures

| ID | Сценарий | Обязательный результат |
| --- | --- | --- |
| MED-01 | Повтор upload create/part/complete | Один upload/media, immutable receipts. |
| MED-02 | Части вне порядка/missing/другая checksum | Политика explicit; complete не проходит с дырой или изменённым part. |
| MED-03 | Потерян complete response | Status возвращает media ID; файл не грузится заново вслепую. |
| MED-04 | Expired upload/URL, renew при доступе и revoked | Resume/renew либо typed denial; без endless retry. |
| MED-05 | Cross-account upload attachment | 403, нельзя прикрепить чужой object угадав ID/URL. |
| MED-06 | GC одновременно с message commit/forward | Ни один accepted reference не указывает на удалённый объект. |
| MED-07 | Remove одного из нескольких references | Другие media остаются доступны по своим правам. |
| MED-08 | Resume download + ETag изменился | Новый файл начинается заново/ошибка; байты не склеены. |
| MED-09 | Malformed media/oversize/processing worker retry | Terminal safe error либо один ready variant, bounded resource use. |
| MED-10 | GIF token истёк/library changed/pack removed | Reselect/refetch/fallback, no fake sent state, attribution сохранена. |
| MED-11 | Multi-device voice/circle/album metadata | UI parity до/после restart и server reload. |
| MED-12 | Private/view-once/ciphertext cache policy | Нет публичного URL/лога секретов/лишнего plaintext hash. |

#### B28.8.6. Доказательство полного покрытия

Backend присылает machine-readable таблицу по **каждому из исходных 239 feature IDs**, не новый список из 80 удобных функций. Поля строки: feature ID; existing acceptance text; client build/adapter; server command/read/events; schema version/hash; permission cases; fixtures; environment; result; evidence path/hash; owner; blocker. Неиспользуемые legacy endpoints помечаются replace/deprecate только с заменой и тестом, а не удаляются из требований. Status «implemented» backend не повышает client parity или независимость всего приложения автоматически.

Переход «сеть подключена» разрешён для конкретной capability после contract fixtures, unit/integration server tests, client decoder/reducer tests, двухустройственного E2E, offline/reconnect/fault tests и visual comparison локального baseline. Начальное включение — по capability/account cohort с rollback flag; rollback не откатывает schema destructive и не выкидывает уже принятые server IDs.

### B28.9. Что backend-разработчик должен вернуть по этим разделам

1. Исправленный OpenAPI с named DTO для message receipt/window/mutations, permission catalog, full Feed/media schemas, operation lookup и всех фактически требуемых response/errors.
2. Полный WS event catalog с JSON Schema, version/hash, recipients/targets/order/fallback/retention; решение `event_ack`/`client_ack` и integer cursor compatibility.
3. Domain/migration схемы journal, mappings, read cursors, membership, Feed entities/preferences, upload/media refs; atomicity constraints и indices под реальную pagination.
4. Manifest лимитов/TTLs с единицами и значения, согласованные с клиентом; отличия от старого API в route/schema diff.
5. Seed + fixtures MSG/SYN/FED/COM/MED, reproducible scripts и redacted traces; отмеченные blocked cases отдельно от passed.
6. Документированные retry/unknown-result/reset/recovery сценарии и operation lookup consistency; runbook poison event и projection lag.
7. Матрица permissions, free capabilities, server-assigned official identities и scopes; без доверия к displayName или client role.
8. Migration/import policy локальных данных: dry-run, deterministic local↔server mappings, media upload status, retry idempotency, demo content decision, no destructive reset.
9. Для каждого server endpoint явная связка с client adapter/декодером или «требуется новый adapter». Запуск route не является доказательством, что текущая native оболочка уже вызывает этот route.
10. Подписанная таблица покрытия всех 239 IDs с evidence; ни одного silent removal, false enabled feature или запроса оплатить ранее бесплатную обычную функцию.

### B28.10. Источники, проверенные для этого дополнения

Пути указаны относительно корня репозитория, чтобы разработчик мог повторить сверку:

- `nexus-migration/NEXUS_BACKEND_HANDOFF_RU.md`, B05–B12, B21–B24 — исходные общие требования и полная feature-карта.
- `nexus-chat-swift/Sources/NexusMessaging/LiveMessagingRemoteAPI.swift` — REST методы, identity/idempotency, ограничения и upload/send flow.
- `nexus-chat-swift/Sources/NexusMessaging/MessagingContracts.swift` — точные enum receipt status и identity guards.
- `nexus-chat-swift/Sources/NexusMessaging/MessageCommitReconciliation.swift` — strict receipt shape, account/context checks, positive receipt→window recovery и deleted terminal outcome.
- `nexus-chat-swift/Sources/NexusMessaging/MessagingMessageWindow.swift` — точная window schema/order/cursors, limits и forbidden contexts.
- `nexus-chat-swift/Sources/NexusNetworking/NexusBackendContract.swift` — contract/protocol/catalog identifiers.
- `nexus-chat-swift/Sources/NexusNetworking/RealtimeModels.swift` — transport types/limits, ACK, operation names/statuses и scalar parsing.
- `nexus-chat-swift/Sources/NexusNetworking/RealtimeOperationStatusResolver.swift` — account-bound `/ws/operation-status`.
- `nexus-chat-swift/Sources/NexusCalls/MainCallRealtimeMonitor.swift` — main WS handshake capabilities; это источник общей realtime сессии, не готовность call media.
- `nexus-chat-swift/Docs/backend/NATIVE_SWIFT_BACKEND_DELTA_2026-08-10.md`, §6 — entity targets, causal REST watermark и unknown invalidate-only recovery; server часть помечена proposed/unverified.
- `nexus-chat-swift/Sources/NexusCommunities/CommunitiesRemoteAPI.swift`, `CommunityModels.swift` — фактические bodies/permissions и blocked admin promotion.
- `nexus-chat-swift/Sources/NexusMessaging/SpecialMediaRemoteAPI.swift` — GIF/sticker/library/token/receipt requirements.
- `nexus-chat-swift/Sources/NexusFeed/FeedRepository.swift`, `FeedModels.swift`, `FeedCoreModels.swift`, `FeedForwardPayload.swift`, `RustFeedRepository.swift` — полный local action surface, presentation enums/media refs и account-scoped source links.
- `nexus-core/src/feed/model.rs`, `feed/document/{mod,actions,drafts,query,helpers}.rs` — typed/domain модели и production document сохранение, rules/roles/cursor/query mapping.
- `backend-contract-20260812/normalized/openapi.json` — исторические schemas/routes и неполное x-nexus-websocket-events extension. Schema SHA-256 из основного handoff; deployment не проверялся.

<a id="b29"></a>
## B29. Исполнимая спецификация звонков, уведомлений и эксплуатации

Этот раздел дополняет B03, B13, B16 и B20 конкретными границами интеграции. **ЕСТЬ В ИСХОДНИКАХ** означает совместимость сохранённого Swift-адаптера, а не доступный production API и не завершённый перенос звонков на новое ядро. Новые поля и операции ниже требуют versioned контракта и соответствующего клиентского адаптера.

### B29.1. Что серверу нельзя перепутать при подключении звонков

| Проверенный факт исходников | Обязательство сервера / ограничение |
| --- | --- |
| `CallRESTContract` описывает `/api/calls/...`; `LiveCallRESTService` снимает ровно один `/api` перед общим HTTP-клиентом | Зафиксировать base URL отдельно от operation path; не получить `/api/api/calls/start` |
| Start отправляет offer в той же операции, которая создаёт call | Нельзя сначала уведомить получателя, а offer сохранить позже: `/setup` должен видеть committed offer |
| Start имеет body `idempotency_key` и заголовок `Idempotency-Key` с одинаковым значением | Разные значения отклонять; ключ scoped к инициатору; совпавший ключ/другой immutable payload — conflict |
| При неизвестном исходе start вызывается `GET /api/calls/operations/{key}`; при 404 возможен повтор первоначального POST с тем же ключом | Lookup читает авторитетное состояние. Даже если первый POST commit произойдёт после 404, уникальный journal key не допускает второй call |
| `CallCoordinator` принимает успешный answer только при `status = active` | Предложенное B13 `accepted → connecting` — доменные фазы, не готовая замена wire-значения. Серверный `active` здесь подтверждает принятие answer, но ещё не наличие звука |
| Call setup возвращает persisted offer/answer/remote ICE и terminal state | После reconnect клиент восстанавливается из snapshot; WS не является единственным хранилищем SDP/terminal state |
| Выделенный signaling использует subprotocols `nexus.auth`, access token; URL содержит build/version/platform | Proxy должен сохранять нужные handshake headers, но исключать их из журналов. Не переносить bearer в query URL |
| Close codes 4001/4002/4006 означают revoked/superseded/update-required | Эти коды останавливают автоматический reconnect текущей генерации. Не использовать их для обычного рестарта gateway |
| `CallSetupSnapshot` сейчас ограничен 256 remote ICE и 32 ICE server entries | Согласовать bounded response; бесконечный ICE append не совместим с клиентом |
| Локальные лимиты SDP 256 KiB и ICE candidate 16 KiB | Это пределы текущего decoder, а не рекомендуемый размер PushKit или всех WS frames. Согласовать меньший рабочий budget и отдельный signaling max frame |
| `LiveCallHistoryService` читает `/calls/history?limit=1…100`, а DELETE очищает историю | В этом адаптере нет полноценного cursor API. Добавление страниц и удаления одного элемента требует нового согласованного DTO; DELETE истории не завершает звонок |

**Проверенные wire-операции:**

| HTTP path (абсолютный) | Тело / ответ | Авторизация и смысл |
| --- | --- | --- |
| `POST /api/calls/start` | `to_user_id`, `call_type` (`audio`/`video`), optional `chat_id`, `offer_sdp`, `offer_type=offer`, `idempotency_key` | Сессия инициатора; атомарно call + offer + receipt + outgoing event |
| `GET /api/calls/operations/{key}` | `CallStartResponse` либо согласованный 404 | Только инициатор и его исходный operation scope; не lookup чужих ключей |
| `GET /api/calls/ice-servers` | `ice_servers: [{urls, username, credential}]`, optional `ttl` | Authenticated; в текущем adapter нужен хотя бы один TURN/TURNS entry с credentials, STUN-only недостаточно |
| `POST /api/calls/{id}/delivered` | `source=ios_callkit`, `displayed=true`, `surface=callkit` | Authenticated; отчёт о presentation, не answer и не media delivery |
| `POST /api/calls/{id}/native-delivered` | `delivery_secret`, `source=ios_pushkit`, `displayed=true`, `surface=callkit` | Узкий bearer capability из входящего вызова, без общего access token |
| `POST /api/calls/{id}/answer` | `sdp`, `type=answer`, `video` → `status`, optional `accepted_at`, `answer_from_user_id`, `answer_sdp` | Authenticated callee; canonical acceptance победителя |
| `POST /api/calls/{id}/ice` | `candidate: {candidate, sdpMid, sdpMLineIndex}` | Участник; имена внутри candidate именно camelCase в текущем Codable |
| `POST /api/calls/{id}/hangup` | `{}` | Участник с правом завершения соответствующего scope |
| `POST /api/calls/{id}/reject` | `{}` | Authenticated callee; продуктовая семантика «весь пользователь или одно устройство» должна быть закреплена |
| `POST /api/calls/{id}/native-reject` | `delivery_secret` | Только допустимое действие capability; не универсальный доступ к `/setup` или `/answer` |
| `GET /api/calls/{id}/setup` | `status`, `terminal`, offer/answer, remote ICE, `ice_servers` | Только участник; terminal не превращается обратно в ringing |

Для текущего delta-contract ответ start должен включать `call_id`, `to_user_id`, `call_type`, `started_at`, `expires_at`, `revision >= 1`, `idempotent`, `trace_id`; `status` сохраняется в DTO. Идентичность peer/media сверяется с запросом. `trace_id` — непустая безопасная строка до 256 UTF-8 bytes. Клиент имеет совместимые date aliases; сервер должен выбрать **один** канонический формат дат и тестировать его, а не отправлять случайную смесь секунд, миллисекунд и ISO8601.

Пример **проверенных имён полей**, значения синтетические; SDP placeholder не является валидным WebRTC offer:

```json
{
  "to_user_id": "user-demo-b",
  "call_type": "audio",
  "chat_id": "chat-demo-ab",
  "offer_sdp": "<valid-device-generated-offer-required>",
  "offer_type": "offer",
  "idempotency_key": "demo-call-operation-001"
}
```

Пример совместимого typed receipt, не доказательство работающего endpoint:

```json
{
  "call_id": "call-demo-001",
  "status": "initiated",
  "to_user_id": "user-demo-b",
  "call_type": "audio",
  "started_at": "2026-10-22T09:00:00Z",
  "expires_at": "2026-10-22T09:00:40Z",
  "revision": 1,
  "idempotent": false,
  "trace_id": "demo-call-start-trace"
}
```

40 секунд в примере — иллюстрация, **не утверждённый ringing timeout**. Backend передаёт отдельную таблицу TTL и fixture на expiry boundary.

### B29.2. Автомат состояний и гонки, которые надо реализовать на сервере

**ТРЕБУЕТСЯ:** отдельные измерения: (1) серверный lifecycle звонка; (2) состояние приглашения конкретного устройства; (3) фактическая media connection; (4) присутствие в групповой комнате. Одно `active=true` не заменяет их все. Клиентское `connectedAt` не создаётся по APNs ACK или REST 200.

| Ситуация | Единственный допустимый серверный результат | Что проверяет тест |
| --- | --- | --- |
| Два одинаковых start одновременно | Один call ID, один сохранённый offer, один логический incoming fanout | Уникальность на уровне durable storage, а не process mutex |
| Start с тем же ключом и другим peer/video/offer | Conflict без нового вызова | Не перезаписать payload уже принятой операции |
| Два устройства отвечают одновременно | Один победитель, все остальные получают canonical answered-elsewhere | Транзакционная CAS/блокировка; проигравший не получает права отправлять media |
| Caller cancel и callee answer одновременно | Результат определяется порядком commit и записанной revision | После terminal commit поздний answer не возрождает звонок; если answer победил, cancel становится end |
| Reject приходит после уже committed answer другого устройства | Не отменяет успешный разговор автоматически от устаревшего устройства | Разделены device-dismiss, account-reject, participant-leave и room-end |
| Сработал ringing deadline и пришёл answer | Проверка server time в той же транзакции | Не принимать answer по клиентским часам после окончательного timeout |
| Incoming получен WS и PushKit | Один call ID / один системный incoming lifecycle | Повторы delivery receipt не дублируют историю и missed count |
| Push пришёл после cancel/expiry | Получить terminal snapshot; корректно завершить локальный lifecycle | Нет нового invite/re-ringing и нет повторного звонка от recovery |
| Клиент потерял ответ на answer/hangup | Повтор converges к сохранённому результату | Idempotent действие или operation receipt; setup позволяет узнать истину |
| Пользователь вышел/его устройство отозвано | Новая авторизация setup/signaling/tickets запрещена; active participant закрывается по политике | Старый socket и delayed worker не вступают в новый account namespace |
| SFU worker перезапущен | Зафиксированный reconnect либо terminal reason | Перезапуск не порождает второй room и ложный успешный connected |
| Один участник покинул group call | Остальные продолжают, если room не завершён модератором | Leave и end-for-everyone — разные разрешения/команды |
| Модератор удалил участника | Больше нельзя publish/subscribe/renew в этой комнате | Проверить не только UI, но media service и новые tickets |

**ПРЕДЛОЖЕНО для нового контракта:** `call_revision`, `invitation_generation`, `participant_id`, `device_id`, `media_session_generation`, `operation_id` и explicit terminal reason. Текущий `CallSetupSnapshot` не декодирует все эти поля; добавление на сервере само по себе не включает их защиту в клиенте. Нужны схемы, fixtures и синхронный переход адаптера.

Для каждого terminal reason определить текст UI, запись call history, missed badge, notification policy, возможность повторить новый вызов. `busy`, `declined`, `network_failed`, `permission_denied`, `answered_elsewhere`, `expired`, `revoked` не должны все превращаться в «пропущенный». Часть причин локальная; backend не угадывает отказ микрофона по отсутствию RTP.

### B29.3. Signaling, reconnect и защита room credentials

В текущем outbound JSON `event` принимает `offer`, `answer`, `ice`, `hangup`, `reject`; общие поля `to`, `call_id`. SDP-пакет содержит `sdp`, `type`, `video`; ICE — объект `candidate`. Inbound понимает `call_handled_elsewhere` с `action=accepted/declined`, `call_timeout`, terminal status. Таблица события должна фиксировать отправителя, адресата, область и допустимые phases, а не только перечислять названия.

Сервер обязан **сам** вычислить проверенного отправителя; `to` и `call_id` не разрешают отправлять произвольный offer любому пользователю. До relay проверяются участник, session/device binding, block/privacy, статус звонка, размер, лимит ICE/SDP и поколение negotiation. Нельзя доверять присланному `from` или роли модератора.

Требуемый recovery-порядок: восстановить авторизацию нужной account generation → получить setup → закончить terminal вызов либо восстановить текущее offer/answer → применить допустимый remote ICE → подключить signaling → выполнить ICE restart при необходимости по согласованному negotiation protocol. Порядок snapshot/stream должен исключать промежуток потери terminal event; сервер предоставляет sequence/watermark либо повторный authoritative setup после подписки. **Это требование нового надёжного контракта; наличие такого watermark в нынешнем `CallSetupSnapshot` не подтверждено.**

Предусмотреть offer collision/renegotiation, ICE до remote description, повтор candidates, отложенные candidates предыдущего ICE generation, reconnect storm и superseded socket. SDP/ICE может содержать сетевую информацию: redact body и `Sec-WebSocket-Protocol` в LB, APM и crash breadcrumbs. Ограничивать очередь и время жизни, сохранять terminal command при backpressure, не переигрывать старый offer после завершения.

TURN credentials: короткий срок, clock-skew policy, отдельный server-side secret, ротация без внезапного массового разрыва. Возвращать реальный credential lifetime; обновление должно укладываться в сессию. TURN allocation или выданный SFU token не всегда отзывается простым удалением строки в БД: документировать stop-allocation/kick/revalidation/expiry механизм и **максимальную задержку отзыва**. Для SFU проверять publish/subscribe grants, room scope, user/device, generation и expiry на серверной стороне media service; join token нельзя использовать как общий API token.

Сетевой акт сдачи: реальные публичные адреса, proxy routes, IPv4/IPv6, TURN UDP/TCP/TLS и relay ports, NAT mapping, health probes, ingress/egress firewall, лимиты concurrent allocations, room/track/participant limits. Проверить direct-path и forced-relay, blocked UDP, packet loss/jitter, Wi-Fi→cellular, потерю одного gateway, истечение credentials во время звонка. Наличие открытого TCP-порта без двустороннего звука/видео не является приёмкой.

### B29.4. Уведомления: совместимость FCM, APNs и PushKit

**Критическая развилка по исходникам:** `LivePushTokenRemoteAPI` реализует **FCM token lifecycle** и прямо указывает, что старый backend не принимает raw APNs token в этом endpoint. Для совместимости ordinary push идёт по пути **FCM → APNs → iOS**, а VoIP — отдельная PushKit-регистрация. Прямая регистрация ordinary APNs возможна как новый versioned контракт вместе с клиентскими изменениями. Нельзя отправить raw APNs token в существующий FCM endpoint и считать push подключённым.

| Текущий относительный route | Проверенное тело | Что ещё необходимо уточнить сервером |
| --- | --- | --- |
| `POST /users/me/push-token` | `token`, `device_name`, `device_type=ios`, `capabilities=[]` | FCM project/provider, привязка к session/installation; backend не должен приписывать неподтверждённые capabilities |
| `DELETE /users/me/push-token` | Без JSON body, authenticated | Каким образом сессия однозначно выбирает установку; запрет удалить все устройства аккаунта вместо текущего |
| `POST /users/me/voip-token` | `token`, `device_name`, `device_type=ios` | APNs environment/topic и session/device binding берутся из проверенной конфигурации, не угадываются из token |
| `DELETE /users/me/voip-token` | Без JSON body, authenticated | Идемпотентный отзыв именно старой account/device generation |

В общем API encoder применяется snake_case; указанные wire-имена соответствуют этому пути. `device_name` не является доверенным уникальным device ID. Если серверу недостаточно информации сессии для scoped DELETE, это **интеграционный пробел**, который исправляется добавлением installation ID/registration ID и согласованным новым endpoint/контрактом. Молчаливое удаление всех токенов пользователя неприемлемо.

Оба `productionMessagePushEnrollmentEnabled` и `productionVoIPPushEnrollmentEnabled` сейчас `false`. Их включение — отдельное клиентское изменение после подтверждения сервера, подписанной сборки, entitlement и физических устройств. Этот документ не меняет флаги.

**ПРЕДЛОЖЕНО — серверная модель registration:** `registration_id`, account ID, authenticated session/device ID, installation ID, provider, encrypted token, environment, topic/application ID, generation, locale, enabled/invalid/revoked, timestamps, last safe provider reason. Unique binding запрещает случайный fanout прежнему аккаунту после смены пользователя. Не использовать глобальный hash token как единственный owner proof.

Порядок обработки push job: claim с fencing lease → прочитать актуальную сессию/registration generation → проверить visibility/mute/privacy → сформировать payload → проверить byte budget → отправить provider → записать attempt outcome → bounded retry или terminal result. Изменение mute/block между enqueue и worker означает повторную проверку. Logout/revoke между отправкой и provider ACK не гарантирует отзыв уже отправленного уведомления, поэтому payload минимален, а tap/дозагрузка всегда заново авторизованы.

### B29.5. Payload и routing без утечек и ложного успеха

Текущий `NexusPushPayloadParser` понимает `account_id`, `event_id`, `event`, `notification_reason`, `chat_id`, `message_id`, `thread_root_message_id`, `reply_to_message_id`, `call_id`. Он допускает исторические aliases/wrappers; новый сервер должен выбрать один канонический набор. Для сообщений признаны в том числе `message_created`, `thread_reply`, `reply_mention`; новые feed/story route types требуют нового клиентского route adapter. Сейчас `NexusAppRoute` перечисляет chat/profile/callHistory/invite; готовый универсальный маршрут `feed_post` в нём **не подтверждён**.

Пример синтетического **проектного FCM HTTP v1 envelope**, custom routing keys соответствуют parser. Локализованный текст и permissions согласовать отдельно:

```json
{
  "message": {
    "token": "<FCM-registration-token-from-secure-store>",
    "data": {
      "account_id": "account-demo-b",
      "event_id": "event-demo-001",
      "event": "message_created",
      "chat_id": "chat-demo-ab",
      "message_id": "message-demo-001"
    },
    "apns": {
      "headers": { "apns-push-type": "alert" },
      "payload": {
        "aps": {
          "alert": { "title": "Nexus", "body": "Новое сообщение" }
        }
      }
    }
  }
}
```

Это общий текст без содержимого сообщения. Язык берётся из согласованной device preference или локализации приложения. Badge и sound добавлять только по реальным unread/preference правилам. `event_id` не выдаёт право читать сообщение. На tap: сравнить account → восстановить auth → синхронизировать object → проверить доступ → открыть существующий экран; не показывать содержимое чужого аккаунта, пока пользователь только смотрит push.

Для background-only update выбрать отдельную схему `aps`/headers. Нельзя считать silent push гарантированным планировщиком или единственным способом получения новых сообщений: replay выполняется также при foreground/reconnect. Push не содержит весь snapshot и не заменяет ordered sync.

PushKit `IncomingCallPayload` требует `call_id`, `from_user_id` (есть alias `caller_id`), `call_type`/`video`, `expires_at`; optional `delivery_secret`. Offer может отсутствовать: он запрашивается в `/setup`. Пример **custom-полей для согласования provider envelope**:

```json
{
  "call_id": "call-demo-001",
  "from_user_id": "user-demo-a",
  "call_type": "audio",
  "expires_at": "2026-10-22T09:00:40Z",
  "delivery_secret": "<short-lived-call-device-scoped-capability>"
}
```

`delivery_secret` разрешает только native-delivered/native-reject конкретного call/device/поколения и срока; он не заменяет access token, не даёт setup/history/answer и не логируется. Проверить replay/expiry/revoke/bruteforce. В текущем `IncomingCallPayload` нет полноценного account/generation DTO: backend и клиент должны отдельно доказать корректность multi-account delivery, а не считать добавление неизвестного JSON поля достаточным.

Apple указывает пределы APNs payload: ordinary — 4096 bytes, VoIP — 5120 bytes; custom fields находятся рядом с `aps`. Это provider limits, не допустимый SDP transport. [Apple: payload](https://developer.apple.com/documentation/usernotifications/generating-a-remote-notification). Для VoIP Apple рекомендует expiration 0 или несколько секунд и требует CallKit для приложений, собранных iOS 13 SDK или новее; после initial push дальнейшие изменения вызова передаются по установленному соединению. [Apple: PushKit](https://developer.apple.com/documentation/pushkit/responding-to-voip-notifications-from-pushkit).

**Не ставить обязательный сетевой fetch перед отчётом о входящем в CallKit:** системный lifecycle и авторизованное восстановление выполняются согласованно; при terminal snapshot уже показанный вызов корректно завершается. Сервер не может обещать абсолютное отсутствие позднего incoming только удалением pending job: provider уже мог принять уведомление. Нужны короткий срок, call identity, terminal reconciliation и клиентская platform-проверка.

### B29.6. Ошибки provider: таблица действий worker

Классифицировать **provider + status + reason/details**, а не только HTTP status. Следующая таблица — требуемая worker policy; сверить точные коды с выбранным SDK и закрепить fixtures.

| Сигнал | Действие | Чего не делать |
| --- | --- | --- |
| Provider accepted | Сохранить receipt attempt, завершить эту provider-задачу | Не поставить message delivered/read и не объявить incoming displayed |
| Timeout после отправки | Неизвестный исход; bounded retry/coalescing по стабильной задаче | Не создавать новое доменное сообщение или новый call |
| FCM `UNREGISTERED` | Отключить только registration generation, отправленную этим attempt | Не удалить новый токен, который успел заменить старый |
| FCM `INVALID_ARGUMENT` | Разобрать details: payload/format/provider token error имеют разные причины | Не инвалидировать все устройства из-за ошибочного JSON worker |
| FCM `SENDER_ID_MISMATCH` / provider auth error | Остановить неверную конфигурацию, alert оператору | Не бесконечно повторять с теми же credentials |
| FCM `QUOTA_EXCEEDED`, `UNAVAILABLE`, `INTERNAL` | Retry-After и provider backoff с jitter, ограничение скорости/срока | Не retry-loop и не вечный повтор просроченного звонка |
| APNs malformed payload / слишком большой payload / topic/environment mismatch | Исправление контракта или конфигурации; безопасный DLQ/alert | Не рандомно менять environment token и не подрезать JSON |
| APNs invalidated device-token reason | Отключить соответствующую версию binding согласно provider response | Не трактовать provider error как logout пользователя |
| APNs 429/временный 5xx | Bounded retry с учётом срока и актуальной регистрации | Не отправлять просроченное call invitation |
| Revoked сессия, muted chat, исчезнувшее право, истёк call | Задача становится suppressed/expired с safe reason | Не отменять серверный message commit и не выдавать paid-required |

Особенности ошибок FCM и retry взяты из [официальной таблицы FCM](https://firebase.google.com/docs/cloud-messaging/error-codes). Реестр APNs reason/SDK mappings включить в исходники сервера с контрактными тестами, а не хранить только в runbook. Provider error body может содержать token или payload: сохранить очищенный reason/trace, не весь ответ.

### B29.7. Physical-device и end-to-end пакет приёмки

Для каждого теста сохранить: client build/commit и signature environment; backend commit/image digest/schema; contract hash; два анонимных account labels; registration generation; network profile; trace ID; ожидаемое/фактическое; время; pass/fail. Секреты, raw device tokens, SDP, адреса из ICE и тексты переписки удалить из отчёта.

| ID проверки | Действие | Условие приёмки |
| --- | --- | --- |
| CALL-E2E-01 | A звонит B; A/B — два физических телефона | Системный incoming, answer, двусторонний звук, согласованное завершение и history |
| CALL-E2E-02 | Видео, камера flip/mute, speaker/Bluetooth | UI и реальный track/audio route соответствуют; нет ложного connected при отсутствии media |
| CALL-E2E-03 | Один аккаунт B на двух устройствах, одновременный answer | Один winner; второй прекращает incoming; одна логическая history entry |
| CALL-E2E-04 | Cancel до задержанного PushKit, timeout на границе | Не возрождается завершённый call; системный lifecycle корректно закрывается |
| CALL-E2E-05 | Сеть без UDP; forced TURN; Wi-Fi→cellular | Реально проверен relay/fallback/reconnect; не только successful handshake |
| CALL-E2E-06 | Kill signaling worker / краткий разрыв сети | Recovery или ясная terminal причина; history не дублируется |
| CALL-E2E-07 | Group join/leave/kick, screen sharing/recording если capability заявлена | Проверены grants, настоящий media track, consent и артефакт записи; иначе capability выключена |
| PUSH-E2E-01 | Message в foreground/background/locked/terminated | Подтверждены правила presentation и tap, один message после sync, badge согласован |
| PUSH-E2E-02 | Reinstall/token rotation/account switch/logout | Старое устройство/generation не получает новый приватный routing/content |
| PUSH-E2E-03 | Mute/quiet hours/deny permission/read on other device | Нет ложных гарантий доставки; unread исправляется sync; настройки соблюдены |
| PUSH-E2E-04 | Provider timeout/429/invalid token/expired credential | Очередь не теряет сообщение, bounded retries и alerts работают |
| PUSH-E2E-05 | Tap удалённого message/private invite/недоступного feed source | Безопасный экран, нет IDOR/чужих данных; исходный draft сохранён |
| PUSH-E2E-06 | Повтор одинакового payload и старой account generation | Нет повторной навигации/лишнего incoming/применения к новому аккаунту |

Background, OS-terminated и пользовательский force-quit фиксируются **как разные условия**; не обещать одинаковую доставку без измерения на поддерживаемых OS. Focus/Do Not Disturb и системные permissions могут менять presentation. Успешная sandbox-проверка не заменяет проверку подписанной TestFlight-сборки с правильным production push environment.

### B29.8. Сдача домена и инфраструктуры без изменения дизайна клиента

Backend-команда возвращает единую environment manifest. В нём нет private keys:

```json
{
  "environment_id": "staging-example",
  "api_base_url": "https://api.example.invalid/api",
  "realtime_url": "wss://api.example.invalid/api/ws",
  "call_signaling_url": "wss://api.example.invalid/api/calls/signal",
  "public_link_origin": "https://app.example.invalid",
  "media_origin": "https://media.example.invalid",
  "contract_version": "<agreed-version>",
  "event_catalog_sha256": "<sha256>",
  "openapi_sha256": "<sha256>",
  "backend_commit": "<git-commit>",
  "container_image_digest": "<immutable-digest>",
  "database_schema_version": "<actual-migration-head>",
  "push_provider": "<fcm-or-versioned-direct-apns>",
  "push_environment": "<sandbox-or-production>",
  "push_topic": "<signed-client-bundle-topic>",
  "capabilities_manifest_url": "<agreed-authenticated-or-public-safe-url>"
}
```

`.invalid` — специально нерабочие примеры. Это **предлагаемый артефакт передачи**, не существующий runtime `/config` endpoint. Значения исходного `AppEnvironment.production` не подставлять автоматически в новый server setup.

К manifest приложить: DNS record set/TTL; TLS chain/renewal owner и alert; proxy max-body/max-frame/timeouts; точные allowed origins; mapping public routes→AASA/app entitlement/web fallback; media authorization/cache/Range policy; TURN/SFU network map; email-domain verification; private admin/metrics access procedure. Секреты передать владельцу через выделенное secret storage, никогда не вставлять их в этот файл или `.env.example`.

Для закрытого media CDN: выдача URL только после авторизации и с bounded expiry; после revoke server запрещает новые выдачи. Уже выданная signed URL обычно живёт до expiry, если нет отдельной CDN invalidation или проверки access token на каждом fetch. Документировать **максимальное окно доступа**, механизм cache purge и невозможность отозвать уже скачанные байты. Тестировать revoke во время Range request, истечение URL при догрузке и повторную авторизованную выдачу без порчи файла.

### B29.9. Метрики, SLO и аварийные упражнения

Каждая метрика имеет owner, единицы, окно, источник, threshold и runbook. Не использовать реальные user IDs/operation IDs/call IDs в labels высокой кардинальности; для расследований — ограниченные sanitized traces. Включить отдельно API success, durable commit, WS apply, provider accept, device presentation, media connected: они измеряют разные результаты.

| Метрика | Что измерить | Реакция |
| --- | --- | --- |
| `operation_commit_latency` p50/p95/p99 | Только успешный durable commit, отдельно validation/429/errors | Разделить DB contention, auth и storage; не скрывать timeout в success |
| `domain_outbox_oldest_age` + retry/DLQ depth | От commit до успешной публикации event/job | Alert на oldest age; безопасный replay без второй доменной мутации |
| `realtime_gap/reset_rate` и reconnect time | Непрерывность событий и восстановление | Проверить retention, gateway draining, broker lag |
| `call_start_to_presented` / `answer_to_media` | Раздельные этапы вызова с device evidence | Разделить provider задержку, setup API, ICE/TURN и permission |
| TURN allocation failures, relay egress, SFU packet loss | По региону/network profile/media type | Capacity/egress alarm и предсказуемый отказ при нехватке ресурса |
| Push accepted/rejected/suppressed/expired | По provider/environment/reason | Выявить неверные credentials и протухшие binding; не считать delivery |
| Upload/transcode oldest age и corruption failures | До playable/available media | Recovery job, карантин повреждённого asset, исходник не теряется |
| Deletion backlog/restore-ledger lag | Удаление из объектов/индексов/backups policy | Не допускать повторного раскрытия после восстановления |
| Backup age, restore duration, schema drift | Реально выполненный restore на отдельном окружении | Остановить опасный rollout, если recovery не доказан |

**ПРЕДЛОЖЕНИЕ начального профиля нагрузки, подлежит утверждению и измерению:** серверная команда выбирает три уровня (обычный, пиковый, аварийный) для concurrent REST/WS/users/calls, сообщения/сек, upload bytes/sec, крупнейший chat/member fanout, feed scroll QPS и media distributions. Для каждого записывает целевые p95/p99 и допускаемые ошибки. Незаполненные поля не считаются «бесконечным лимитом». Не выдавать шаблонные числа за достигнутую ёмкость.

Durability objective для уже accepted user mutations — не терять подтверждённое в пределах заявленной модели отказов. Backend обязан назвать модель: потеря процесса/узла/зоны/региона, storage replication/quorum и возможность RPO>0. Если disaster restore может откатить уже acknowledged операции, описать обнаружение, fencing старого epoch, receipts reconciliation и восстановление; не запускать старую очередь вслепую. RTO измерять от объявления сбоя до безопасного чтения/отправки, а не до старта контейнера.

Обязательные упражнения перед production:

1. Убить process после DB commit до HTTP response; тот же operation ID возвращает тот же результат.
2. Остановить event broker/worker на время; domain commit сохранён, восстановление догоняет события без потери/повтора эффекта.
3. Сбросить cache; сообщения/receipts/разрешения остаются корректны, cold start не открывает чужие данные.
4. Перезапустить WS nodes с graceful drain; reconnect/replay проходит без full logout и потери unsent.
5. Отозвать provider credentials; возникают safe alerts и bounded backlog, а не бесконечный retry или фиктивная delivery.
6. Отключить object storage/transcode; уже сохранённый текст и draft не пропадают, upload state восстанавливается.
7. Выполнить backup→restore с media references/deletion ledger/idempotency receipts; сверить логические counts/checksums и запрещённые повторные эффекты.
8. Развернуть предыдущий client с новым server и предыдущий server с новым client в разрешённой compatibility matrix; destructive schema rollback не подменять binary rollback.
9. Проверить новый/просроченный сертификат, неверный hostname, IPv6 и неправильный origin; release client fail-closed, ATS/TLS verification не отключается.
10. Искусственно перегрузить fanout/TURN/upload; получить явный retryable overload без потери accepted данных и без ресурсоёмкого бесконечного reconnect storm.

В результате backend отдаёт manifests, конфигурацию без секретов, schema/fixtures, dashboard/runbook links, отчёты каждого упражнения, список непринятых возможностей и человека, ответственного за каждую. Только после этого возможности последовательно включаются в staging-клиенте. «Все кнопки возвращают 200» не является критерием готовности.

### B29.10. Источники совместимости раздела

Пути относительно корня репозитория, проверены 22 октября 2026:

- `nexus-chat-swift/Sources/NexusCalls/CallWireContracts.swift` — REST paths, Codable, start receipts, setup limits.
- `nexus-chat-swift/Sources/NexusCalls/LiveCallRESTService.swift` — lookup/retry, account binding, typed receipt validation, TURN check.
- `nexus-chat-swift/Sources/NexusCalls/CallModels.swift` — IncomingCallPayload, SDP/ICE limits, server status.
- `nexus-chat-swift/Sources/NexusCalls/CallCoordinator.swift` — answer требует server `active`, expiry/recovery.
- `nexus-chat-swift/Sources/NexusCalls/CallSignaling.swift` и `URLSessionCallSignalingTransport.swift` — subprotocol, JSON и close codes.
- `nexus-chat-swift/Sources/NexusCalls/CallHistory.swift` — limit-only history adapter и clear.
- `nexus-chat-swift/Sources/NexusCalls/NexusCallRuntime.swift` — VoIP token register/unregister и account/session lifecycle.
- `nexus-chat-swift/Sources/NexusAppFeature/NexusNotifications.swift` — FCM token contract, parser и доступные маршруты.
- `nexus-chat-swift/Sources/NexusNetworking/NexusBackendReleasePolicy.swift` — закрытые production enrollment gates.

<a id="b30"></a>
## B30. Подробная спецификация аккаунта, приватности, историй и настроек

Этот раздел дополняет B07, B14, B15 и B17. **«Текущий адаптер» ниже означает проверенный исходный Swift-контракт, а не подключённый production.** Требования с пометкой **«новая версия»** необходимо сначала внести в OpenAPI/каталог событий и клиент; добавление поля на сервере само по себе не переключает поведение приложения.

### B30.1. Вход: точные операции и обязательные результаты

Общий `NexusJSON.encoder()` преобразует обычные Swift-имена в `snake_case`. Поэтому `deviceName` в исходнике — `device_name` в JSON. Не брать названия свойств класса буквально без проверки CodingKeys и encoder.

| Операция текущего адаптера | Запрос | Что ожидает клиент | Задача backend |
| --- | --- | --- | --- |
| `POST /send-code` | `email`, `is_login` | HTTP 200; числовой положительный `ttl`, если присутствует. При отсутствующих metadata клиент использует 300 секунд и ограничивает отображаемое TTL диапазоном 30–3600 | Вернуть определённую JSON-схему, не полагаться на терпимость декодера. Хранить challenge/expiry/attempts на сервере; не принимать TTL клиента за срок действия |
| `POST /verify-code` | `email`, `code`, `device_name`, `device_type` | HTTP 200; `is_new`, optional `user_id`; для нового пользователя `temp_token`, для существующего `access_token`, `refresh_token` | Явно вернуть `is_new`, не заставлять угадывать режим по наличию refresh. Создание сессии и профиль должны быть согласованы |
| `POST /set-profile` | `temp_token`, `username`, `display_name`, `device_name`, `device_type`; тот же temporary token в Authorization | HTTP 200, токен-пара и optional `user_id`; 409 означает занятое имя | Привязать registration token к одному аккаунту и purpose. Запретить менять чужой профиль через переданный ID |
| `GET /users/me` | Bearer-сессия | Профиль с валидным строковым `id`; username/display/avatar/другие поля | Свежевыданный токен должен читать именно созданный аккаунт. Ответ не зависит от случайно отставшей read replica |
| `POST /refresh-token` | `refresh_token` | Новые `access_token`, `refresh_token` | Атомарная смена поколения; документированные reuse/retry/revoke semantics |
| `POST /users/logout` | Текущая сессия | Success; текущий адаптер также допускает 401/404 для уже отсутствующей сессии | Идемпотентно отзывать именно эту сессию и её device bindings; не удалять аккаунт |

Текущий `/verify-code` маппит HTTP 400 в неверный/истёкший код, 403 — blocked, 404 — account not found, 409 — already registered. Это **совместимость существующего клиента**, не указание раскрывать существование аккаунта любому неаутентифицированному запросу. Для унифицированной anti-enumeration-схемы потребуется согласованный клиентский контракт и проверка UX, а не произвольная перестановка кодов сервером.

**Challenge ID:** нынешний login-adapter не отправляет `challenge_id` при проверке OTP. Сервер может хранить challenge внутри, но нельзя сделать новое поле обязательным без обновления клиента. **Предложение новой версии:** явные `challenge_id`, `purpose`, `expires_at`, `resend_after_seconds`, `attempts_remaining` с непрозрачным одноразовым идентификатором; после resend строго определить, какой код действителен. Отдельные challenge нужны для входа, удаления и sensitive re-auth: код одного назначения не принимается другим endpoint.

Последовательность, которую нужно доказать на staging:

1. Новый пользователь запрашивает код → подтверждает → получает только registration credential → заполняет профиль → получает полную сессию → читает `/users/me` → создаёт WS-соединение. Registration credential не имеет доступа к истории, контактам или файлам.
2. Существующий пользователь подтверждает OTP → получает полную сессию → читает тот же immutable account ID → получает список устройств и начальный snapshot. Другая почта/username из позднего ответа не подменяет identity.
3. `GET /users/me` сразу после verify/set-profile обязан быть согласованным. В текущем клиенте для этого запроса отключён автоматический refresh, чтобы временная ошибка чтения не отозвала только что полученный credential. Сервер должен исправить первопричину eventual consistency, а не просить бесконечно повторять refresh.
4. Потеря HTTP-ответа после успешной проверки кода не должна создавать второй аккаунт или бесконечно расходовать OTP. **Новая версия:** безопасная процедура resume/idempotency для verify/set-profile с ограниченным доказательством владения попыткой. Не отдавать токены из общедоступного lookup по email/operation ID.
5. Повтор запроса set-profile с тем же registration attempt и тем же payload возвращает согласованный результат; другое имя/payload после commit — отдельная мутация либо conflict. Если старый temporary credential уже потреблён, нужен безопасный путь восстановления, а не повторная регистрация.

### B30.2. Сессии, refresh и гонки устройств

В исходниках есть `GET /users/me/sessions?current_device_name=...`, `DELETE /users/me/sessions/{session_id}` и `POST /users/me/sessions/revoke-others?current_device_name=...`. **Название устройства — отображаемая строка, не идентичность и не право исключить себя из revoke.** Сервер определяет current session по проверенному credential; совпадающие названия двух iPhone не объединяют их.

| Ситуация | Обязательное серверное поведение | Проверяемый результат |
| --- | --- | --- |
| Два одновременных refresh одного поколения | Атомарно выбрать результат; определить безопасный ограниченный retry либо reuse rejection. Не выпускать две независимые активные семьи | Один account/session и определённое новое поколение; нет случайного logout всех устройств |
| Ответ refresh потерялся после rotation | Документировать восстановление без бесконечного grace для украденного токена | Клиент не пересоздаёт account и не теряет локальный outbox |
| Logout одновременно с refresh | Revoke старше выдачи по авторитетной транзакционной последовательности; revoked generation нельзя оживить поздним refresh | После logout старые REST/WS/upload/call credentials не возобновляют доступ |
| A сменился на B пока идёт запрос A | Owner проверяется на backend; клиент игнорирует поздний ответ A | Ничего из A не сохраняется в namespace B; поздний 401 A не разлогинивает B |
| Один пользователь отзывает другое устройство | Terminal event получает отозванная сессия; остальные получают только invalidation каталога | Сессии, не включённые в revoke, продолжают работать |
| Перевыпущенный push token пришёл после logout | Binding сохраняется только для действующего поколения сессии/установки | Старому владельцу больше не уходят уведомления на это устройство |
| Восстановленная из backup старая сессия | Проверка актуального server session generation до replay команд | Устаревший токен не оживает и не отправляет старую очередь |

Историческая схема уже разделяет события `new_session_created`, `session_directory_changed` и `session_revoked`. Первое предупреждает ранее существовавшие сессии о новом входе, второе обновляет список устройств и **не означает выход**, третье адресовано только отозванной сессии. Обязательные тела из снимка OpenAPI:

- `new_session_created`: `event_id`, `user_id`, `session_id`, `device_label`, `device_type`, `login_method`, `created_at`.
- `session_directory_changed`: `event_id`, `session_id`, `revoked_at`; `change="revoked"`.
- `session_revoked`: `event_id`, `session_id`, `reason`, `revoked_at`.

Для отправки этих событий также нужен envelope/порядок согласованного WS-протокола, а не отдельный несовместимый сокет. Блокировка refresh на сеть/5xx не является доказательством отзыва credential. Revoke обязан работать и при временной недоступности realtime: следующий REST/WS handshake проверяет актуальную серверную сессию.

При выборе refresh-стратегии security-команда фиксирует rotation/replay detection и область прав токена; рекомендации по этим свойствам доступны в [RFC 9700](https://www.rfc-editor.org/rfc/rfc9700.html). Это ориентир для проектирования, а не утверждение, что нынешний Nexus реализует полный OAuth-протокол.

### B30.3. Профиль, контакты и область видимости

| Контракт найден в исходниках | Уточнение для реализации |
| --- | --- |
| `PATCH /users/me` с `username`, `display_name`, `bio` или `status` | Возвращать canonical профиль. Для имени — нормализация и уникальность независимо от регистра по утверждённой policy; отображаемое имя не обязано быть уникальным |
| `POST /files/avatar` | Авторизованный upload; новая фотография становится видна только после сохранённого media object и обновления профиля |
| `GET /users/me/profile-photos`, `POST /users/me/profile-photos/{id}/current`, `DELETE /users/me/profile-photos/{id}` | Владелец определяется сессией. Удаление текущего фото возвращает однозначное новое current/empty, не оставляет ссылку на исчезнувший object |
| `GET /contacts/`, `POST /contacts/` с `user_id` | Контакт — связь владельца с другим immutable user ID; повтор add не создаёт дубль |
| `PATCH /contacts/{id}` с `local_name`, `DELETE /contacts/{id}` | Локальное название контакта принадлежит вызывающему аккаунту и не меняет чужой display name |
| `POST`/`DELETE /users/{id}/block`, `GET /users/me/blocked` | Повтор безопасен; события инвалидируют связанные policy projections |
| `POST /users/{id}/report` с `reason` | Receipt жалобы не объявляется окончательным модераторским решением |

`POST /contacts/sync` есть в историческом OpenAPI; наличие route не подтверждает, что текущая ветвь приложения автоматически синхронизирует адресную книгу. Перед подключением зафиксировать consent, scope импорта, batch limits, удаления, формат номеров/email, допустимый lookup и срок хранения. Простой hash телефонного номера/email не считать доказательством анонимности; справочник нельзя выдавать через массовый enumeration endpoint.

**Требуемая модель проекции профиля:** owner, contact, non-contact, blocked viewer, group co-member и public viewer могут получать разные поля. Backend составляет view DTO по текущим правам и не отдаёт полный объект «на всякий случай». Тот же фильтр обязателен для search, forwarded attribution, story viewer, push caller summary и URL preview. Отсутствующее скрытое поле не заменяется данными из прежнего более широкого ответа.

### B30.4. Приватность: текущие ключи, конфликты и немедленный отзыв

Текущий `GET/PUT /users/me/privacy` использует категории `last_seen`, `profile_photo`, `bio`, `status`, `calls`, `groups`, `read_receipts`; значения `everyone`, `contacts`, `nobody`, но для `groups` текущий UI допускает только `everyone`/`contacts`. Дополнительные Bool: `block_unknown`, `hide_my_online`. **Исключения allow/deny, phone/email/forward visibility и расширенная story policy — целевое расширение, а не подтверждённые поля этого DTO.**

Текущий PUT может содержать изменение лишь одного поля. Сервер обязан трактовать его как частичную мутацию сохранённых настроек, не сбрасывая отсутствующие поля. `null`, отсутствие, пустая строка и явное default должны иметь отдельно описанный смысл. Получать скрытый last seen через наличие typing, точное время delivery или поисковый preview нельзя.

**Предложение новой версии:** `revision`/`expected_revision` для profile/privacy/notification preferences. При 409 вернуть текущий canonical state и конфликтующие keys; UI сохраняет пользовательский ввод для повторного выбора. Для независимых keys возможна merge-policy, но одновременный `reset` и частичное изменение должны иметь однозначный порядок. Текущий DTO revision не отправляет, поэтому нельзя внезапно требовать этот параметр. До обновления клиента сервер сохраняет существующую patch-семантику и документированное last-committed правило.

| Изменение прав | Что пересчитать сразу | Что не считать достаточным |
| --- | --- | --- |
| Пользователь заблокировал другого | Возможность новых личных сообщений/вызовов/приглашений согласно policy; profile/presence/story access; pending notifications | Скрыть кнопку только на одном устройстве |
| Удаление из контактов при audience=contacts | Profile/photo/story/calls visibility для затронутого viewer, подписки на presence | Оставить право из старого membership cache |
| Запрет чтения истории/выход из закрытой группы | Новые history/search/media/link accesses, WS подписки, forward source permission | Удалить из списка участников, но оставить signed download на неопределённый срок |
| Mute/quiet hours | Новые push jobs проверяют актуальную preference revision | Подготовленный несколько минут назад payload без повторной policy-проверки |
| Скрытие read receipts | Перестать отправлять персональные receipts запрещённым получателям, сохранить собственный unread state | Возвращать точные прочтения через другой REST endpoint |
| Срок действия истории закончился | Active lists, public links, новые media grants и interactions | Убрать карточку только из одной ленты |

Уже просмотренные/скачанные байты нельзя гарантированно отозвать с чужого устройства. Требование — прекратить новый серверный доступ, обновить клиентскую проекцию и выполнить заявленную expiry/deletion policy; не обещать стирание чужих скриншотов или всех внешних копий. Для signed URL зафиксировать короткий TTL либо gateway-check, который действительно поддерживает необходимую скорость отзыва.

### B30.5. Уведомления и персональные настройки: wire-совместимость

Текущий `GET/PUT /users/me/notification-settings` возвращает **все четыре обязательных Bool**: `messages`, `calls`, `channels`, `mentions`. Клиент требует HTTP 200, непустой JSON и максимум 16 KiB. Значения `0`, `1`, `"true"`, `null` и отсутствие поля не заменяют Bool. Отдельного `master` в wire нет: общий переключатель вычисляется локально.

Пример совместимой формы ответа:

```json
{"messages":true,"calls":true,"channels":false,"mentions":true}
```

Расширения `mute_until`, `quiet_hours`, `preview_policy`, `timezone`, `per_chat_overrides`, `revision` проектируются отдельной версией. Для quiet hours определить поведение при DST, смене часового пояса, ночном диапазоне через полночь и ручном mute. Приоритеты предложенной policy: security/служебный сценарий с отдельными правилами → право на событие → зарегистрированная действующая сессия → category → chat override → quiet hours → разрешение доставки конкретному устройству. Не заставлять локальный OS permission зависеть от серверного boolean: это разные состояния.

Настройки оформления, язык, размер текста, темы, звуки, папки и autoplay разделить по ownership в manifest. Для каждого ключа передать: `account`/`device`, default, valid values, nullable semantics, revision policy, event invalidation, minimum client version и правила восстановления. Server JSON не должен менять утверждённую геометрию или навязывать неизвестный компонент. Если key не поддержан клиентом, хранить его без потери либо отклонить согласованно; не превращать missing key в «сброс всех настроек».

### B30.6. Истории, emoji-статусы и видимость активности

| Найденная операция | Совместимость и задача backend |
| --- | --- |
| `GET /stories/?limit=...` | **Сейчас bounded список**: Swift принимает параметр cursor в методе, но не передаёт его в HTTP. Пагинация требует новой версии adapter, а не обещания, что cursor уже работает |
| `GET /stories/users/{user_id}` | Группа историй владельца с server-enforced audience/expiry |
| `POST /stories/` | Body: `media_url`, `media_type`, `caption`, `background_color`, `duration_seconds`, `expires_in_hours`, `audience`, `include_user_ids`, `exclude_user_ids`, optional `channel_id`; HTTP 200/201 с объектом story |
| `POST /stories/{id}/view` | Уникальный просмотр по принятой модели, без роста счётчика при повторной доставке |
| `POST`/`DELETE /stories/{id}/reaction` | Установка `emoji`/удаление возвращает актуальный story, HTTP 200 |
| `POST /stories/{id}/reply` | Текущий body только `text`, максимум 1000 Unicode scalars на клиенте. Новый durable client operation ID и связь с chat message требуют расширения |
| `DELETE /stories/{id}` | HTTP 200/204; удалённая история больше не доступна через старую подписку/preview |
| `GET /stories/me/archive?days=...&limit=...` | Собственный архив; текущий клиент допускает days 1–365, limit 1–300 |
| `GET /stories/{id}/views?limit=...` | Только разрешённому владельцу/админу; текущий limit 1–500 |

Сохранённый `StoryCreate` допускает `audience="contacts"|"global"`, caption до 512, duration 3–30 секунд, expires 1–48 часов и include/exclude массивы до 200. Это **пределы сохранённого контракта**, не обещание, что другие качества/сроки навсегда запрещены. Изменение лимитов синхронизировать с validation клиента, а бесплатность функций не подменять бесконечными размерами.

Текущий `StoryAudienceDraft` отклоняет `close_friends`. `selected` кодируется через `contacts` + `include_user_ids`, а channel/everyone через `global`. Сервер обязан письменно зафиксировать, являются include IDs расширением или ограничением базовой аудитории, какой приоритет у exclude и блокировки, разрешено ли включать non-contact. **Без этой таблицы нельзя утверждать, что selected audience приватна.** Новый явный `audience_mode="selected"|"close_friends"` — только после versioned внедрения.

Text-story capability в модели по умолчанию fail-closed. Публикация текста, редактор стикеров/ссылок, repost/edit/archive/pin и stealth требуют отдельных typed DTO/проверок, если их нет в текущих routes. Их наличие в целевой карте не означает, что старый `/stories/` уже реализует все действия.

Для каждого story сервер хранит canonical owner/channel, publish/expiry timestamps, audience revision, media readiness, moderation state и monotonic revision. Publish допускается после готовности media; expired/delete запрещает новые interactions. Времена вычисляет сервер, не доверяя часам телефона. Archive не означает автоматическую публичность после expiry. Concurrent view/react/delete должны возвращать определённый итог, не восстанавливать удалённый item поздней реакцией.

**Предлагаемые состояния emoji-статуса:** `unset`, `active(value, expires_at, revision)`, `expired`. Бесплатные статусы синхронизируются между своими устройствами; custom emoji media имеет проверенные format/size/owner. Текущий `PATCH /users/me` со строкой `status` нельзя считать полноценным контрактом custom emoji + expiry: нужные поля/события и defaults сначала согласовать. Official/verified badge назначается только доверенным серверным администратором, а демонстрационный официальный канал не даёт реальных привилегий.

### B30.7. Поиск, локализация и QR без скрытых сетевых зависимостей

Текущий authenticated `GET /search` передаёт `q`, `type`, `only_files`, `only_links`, `limit`, optional ISO-8601 `date_from`/`date_to`; limit ограничен 1–100. Отдельный `GET /users/search?q=...&limit=...` существует для поиска пользователей. В этих адаптерах **нет общего search cursor**: глобальную пагинацию/ранжирование и feed search подключать новым согласованным контрактом.

Требования к поисковому worker: индексирование через durable outbox; retries без дублей; delete/revoke tombstones; version check, чтобы старый indexing job не восстановил удалённое содержимое; фильтрация доступа непосредственно перед выдачей. Ответ содержит только безопасные поля, source ID и допустимый контекст. Message hit не превращается в ChatSummary без авторизованного разрешения диалога. Highlights — текст/typed offsets, не произвольный HTML. Backend передаёт данные с Unicode/emoji/RTL, короткими запросами, смешанным регистром и удалением между поиском и открытием.

Текущий `GET /users/me/qr` принимает PNG либо JSON-wrapper, ограничен 3 MiB; JSON-ссылка должна содержать immutable ID именно текущего аккаунта. Нынешняя canonical custom-ссылка — `nexus://user/{id}`. Разрешены также `nexus://profile/{id}` и HTTPS profile/user route на зафиксированном в исходниках host. **Новый домен требует обновить allowlist/Associated Domains клиентской сборки**, а не только DNS. Картинка с N — оформление; авторизацию по QR нельзя вывести из наличия красивой картинки.

Публичный profile QR, ссылка приглашения, ссылка на post/comment и login QR — разные типы с разными правами. Login QR требует одноразового challenge, краткого срока, проверки обоих устройств, явного подтверждения активной сессией и защиты от повторного использования. Нельзя вкладывать постоянный refresh/access token в общую profile-ссылку. QR scanner не выполняет произвольный URL как команду удаления/платежа/входа.

Для языков backend предоставляет каталог поддержанных locale/системных текстов и машиночитаемые error codes. Offline перевод интерфейса остаётся в приложении. Если выбран server-driven translations bundle, нужна версия, целостность, fallback, полнота plural forms и запрет исполняемого содержимого; он не заменяет локальные critical flows входа/сохранения/ошибок. Параметры ошибки не включают неэкранированный HTML и приватный текст. Не обещать «все языки», пока не согласован конечный список локализаций и completeness report.

### B30.8. App lock, 2FA, passkeys и удаление аккаунта

**App lock:** в исходниках есть `GET/PUT /users/me/app-lock`, `POST /users/me/app-lock/verify`, `POST /users/me/app-lock/disable`; PUT посылает `pin`, `pin_length`, verify/disable — `pin` по HTTPS. Это отдельный исторический **серверный app-lock PIN**. Он не является системным iPhone passcode или биометрией. Нельзя обещать, что текущая схема вообще не передаёт app-lock PIN серверу. Сервер не пишет его в логи/аналитику, хранит только защищённый verifier, ограничивает попытки и не отдаёт PIN обратно. Если целевая схема исключительно device-local, нужна отдельная миграция и клиентское изменение; нельзя просто убрать endpoint и открыть приложение при ошибке.

**2FA:** найденные `POST /users/2fa/generate` и `/users/2fa/enable` означают только setup-часть. Generate возвращает `secret`, `provisioning_uri`; enable посылает `user_id`, `secret`, `code` и требует совпадение с authenticated user. Нужны отдельно описанные verify-on-login, disable/recovery, смена устройства, recent-auth, replay и потеря второго фактора. Backend не считает поле `user_id` разрешением включить фактор чужому аккаунту. Setup secret не попадает в logs/URL analytics; новая версия предпочтительно связывает setup с серверной сессией и идентификатором попытки.

**Passkeys:** маршруты `/passkeys/.../options` и `/verify`, включая `/passkeys/native/...`, присутствуют в историческом OpenAPI. Для приёмки требуются согласованные RP ID/origin/Associated Domains, одноразовый challenge, проверка подписи и ownership credential, регистрация/вход/список/отзыв, восстановление без обхода MFA. Не заменять эту проверку local biometric success. Использовать проверенную реализацию WebAuthn и зафиксировать поддержанный профиль требований из [W3C WebAuthn](https://www.w3.org/TR/webauthn-3/), включая challenge и проверку Relying Party; наличие route не подтверждает interoperable passkeys.

**Удаление — точная граница текущего клиента:**

```json
{"confirmation":"DELETE"}
```

Это body `POST /users/me/account/deletion/request`. Ответ HTTP 200 содержит `challenge_id`, optional `expires_in`, `resend_after`, `max_attempts`. Текущий клиент ограничивает код шестью ASCII цифрами, challenge ID — 16–128 bytes, окно — до 300 секунд, resend по умолчанию 60 секунд, attempts — до 5. Сервер независимо применяет ограничения; не полагаться на локальный таймер.

```json
{"confirmation":"DELETE","challenge_id":"deletion-example-0001","code":"123456"}
```

Это **синтетический пример формы**, не рабочий код. Body отправляется `POST /users/me/account/deletion/confirm`. Текущий адаптер признаёт подтверждение только при **HTTP 200 и `{"status":"deleted"}`**. Он не понимает `202 {job_id:...}` как завершение. Даже `account_deleted` в 4xx не запускает teardown: production-конфигурация разрешённых already-completed статусов сейчас пуста.

Серверу необходимо определить две границы:

1. **Account disabled/deletion committed:** после подтверждения аккаунт больше не может входить/отправлять, все сессии и capabilities отозваны, durable deletion job и безопасный повторный receipt записаны. Это должно быть неотменяемым по принятой product policy состоянием, прежде чем текущему клиенту вернуть `status=deleted`.
2. **Purge completed:** фоновые удаления/обезличивание media, индексов, очередей, profile links, backups по retention; зафиксировать полный отчёт без частных данных. Отдельный job-status контракт, если нужен пользователю, требует новой версии. Нельзя назвать физическое удаление всех backup выполненным в момент приёма задания.

При потере confirm-ответа с одновременным отзывом access token пользователь не должен застрять в вечном «401». **Предложение новой версии:** одноцелевой deletion receipt/recovery mechanism, привязанный к операции и доказательству владения; либо заранее согласованная idempotent confirm-процедура. Не открывать публичный status lookup по чужому user ID. Восстановление backup обязано применить deletion ledger до открытия трафика. Сохранённые у других участников сообщения требуют заранее определённого tombstone/авторства, а не каскадного разрушения их истории.

### B30.9. Приёмочные сценарии этой части

Каждый результат сдаётся с backend commit/image digest, schema version, contract hash, test ID, synthetic account/device IDs, безопасными trace IDs и ожидаемым/фактическим состоянием. Токены, OTP, реальные адреса, PIN и private content в пакет не включать.

| Test ID | Подготовка/действие | Критерий сдачи |
| --- | --- | --- |
| AUTH-01 | Новый и существующий пользователь проходят OTP независимо | Не перепутаны registration/full credentials; один immutable account; `/users/me` сразу согласован |
| AUTH-02 | Неверный/истёкший/повторный OTP, resend, параллельная проверка | Attempts/TTL/purpose enforced; нет двух аккаунтов/сессий от одной потреблённой попытки сверх оговорённой модели |
| AUTH-03 | Потеря ответа verify/set-profile после commit | Документированный безопасный resume; нет повторной регистрации/вечного pending |
| AUTH-04 | 20 параллельных запросов получают 401; refresh timeout/replay | Согласованное поколение; сеть не считается logout; нет двойной отправки пользовательских команд |
| AUTH-05 | Logout/revoke одновременно с refresh/WS reconnect | Отозванная generation не оживает; остальные устройства остаются в сети |
| AUTH-06 | Два устройства с одинаковым device_name | Session IDs независимы; revoke-others оставляет действительно текущую сессию |
| PRIV-01 | Contact→non-contact→blocked, открытые viewers/ссылки/search | Все каналы нового доступа применяют новую policy; stale cache не раскрывает поля |
| PRIV-02 | Два устройства меняют разные keys, потом reset конфликтует с edit | Согласованный canonical state; отсутствие ключа не сбрасывает чужое изменение |
| PREF-01 | Четыре Bool; malformed/null/частичный response; новый неизвестный key | Поддержанная форма декодируется; invalid response не притворяется «всё включено» |
| STORY-01 | Contacts/global/selected, include∩exclude, blocked viewer | Точная утверждённая audience truth-table; selected не становится неожиданно публичным |
| STORY-02 | Expiry/delete одновременно с view/react/reply | Нет воскресшего item/завышенного счётчика/потери сохранённого reply; source placeholder корректен |
| STORY-03 | Ответ на story потерян после commit, повтор с другого транспорта | Одна chat-message сущность по новой idempotency-схеме; текущий text-only контракт явно обновлён |
| SEARCH-01 | Удаление сообщения и revoke группы во время индексации/поиска | Stale worker не возвращает удалённый текст и private metadata |
| QR-01 | QR профиля A возвращает ID B, неизвестный host, login challenge replay | Wrong-owner/неподдержанные ссылки отклоняются; profile QR не авторизует вход |
| SEC-01 | TOTP/passkey setup повторён/истёк/принадлежит другому аккаунту | Нет обхода account scope; security flow не объявлен готовым по одному setup endpoint |
| DEL-01 | Неверный/истёкший deletion challenge, превышение attempts | Нет удаления; клиентские данные не очищены от обычной ошибки |
| DEL-02 | Confirm commit, ответ потерян, token revoked | Безопасный повтор/receipt работает согласно принятой версии; не 202 с ложным `deleted` |
| DEL-03 | Backup восстановлен после удаления | Ledger применён до трафика; аккаунт, push binding, media grants не восстановились |

### B30.10. Что backend-разработчик передаёт по этой области

- Auth sequence fixtures для нового/существующего/blocked аккаунта, schema токенов без живых токенов, TTL/rate-limit policy, refresh/revoke race report и процедура recovery.
- Таблицу privacy truth-table с principal/relationship/object/operation/effective rule, включая contacts, stories, call eligibility, search и media. Отдельно правила при уже скачанных байтах.
- Manifest account/device preferences с current/default/nullable/revision/version; полный список language codes и проверка fallback. Стабильные error codes и примеры на русском/английском без серверных stack traces.
- Истории: точные supported actions, audience precedence, limits, expiry/archive rules, viewer privacy и связь replies с chat outbox. Полный active-list pagination contract, когда bounded список заменяется страницами.
- Deletion state machine и доказательства idempotency, revoke, purge, backup restoration; отдельное обозначение commit и physical purge. Список несовместимых ответов, которые клиент ещё не принимает.
- Матрицу совместимости текущего клиента и новой серверной версии. Любой новый challenge/revision/cursor/receipt сначала получает fixtures и согласованную client implementation, затем rollout capability.

Источники этого раздела: `NexusAuth/AuthRemoteAPI.swift`, `AuthRepository.swift`; `NexusNetworking/LiveAPIClient.swift`, `HTTPTypes.swift`, `NexusBackendContract.swift`; `NexusProfile/ProfileRemoteAPI.swift`, `ProfileWire.swift`, `ProfileModels.swift`; `NexusSettings/AccountDeletionAPI.swift`, `AccountDeletionModels.swift`, `NotificationSettingsAPI.swift`, `NotificationSettingsModels.swift`; `NexusCommunities/CommunitiesRemoteAPI.swift`; `NexusStories/StoriesRemoteAPI.swift`, `StoryModels.swift`; `NexusChatList/GlobalSearch.swift` внутри `nexus-chat-swift/Sources/`; исторический `backend-contract-20260812/normalized/openapi.json`.

<a id="b31"></a>
## B31. Полная программа сдачи, тестовые данные и последовательность подключения

### B31.1. Что означает «работает» для конкретной функции

Для каждого ID из B24 backend заполняет проверяемую цепочку: пользовательское действие → операция → разрешение → транзакция/receipt → событие → чтение обновлённого состояния → повторное открытие на другом устройстве. Для локальной функции вместо ненужного endpoint указывается `local_only` и проверяется отсутствие сетевой зависимости. Исходный `baselineStatus` не менять на `complete` только потому, что появился backend-код.

Рекомендуемые статусы **новой серверной приёмки**, отдельно от исходного каталога: `not_started`, `contract_ready`, `implemented_not_deployed`, `staging_verified`, `device_verified`, `production_qualified`, `local_only`, `disabled_by_design`. Для каждого — дата, scope и evidence. `production_qualified` ограничен конкретным immutable deployment и клиентской версией; он не переносится автоматически на следующую миграцию.

**Предложенный run record** для acceptance-пакета, не API:

```json
{
  "schema_version": 1,
  "run_id": "fixture-run-0001",
  "scenario_id": "SEND-LOST-RESPONSE-001",
  "feature_ids": [],
  "environment": "staging",
  "backend_commit": "REPLACE_WITH_COMMIT",
  "image_digest": "REPLACE_WITH_DIGEST",
  "schema_head": "REPLACE_WITH_HEAD",
  "contract_sha256": "REPLACE_WITH_HASH",
  "client_build": "REPLACE_WITH_BUILD",
  "device_scope": "REPLACE_WITH_DEVICE_AND_OS",
  "started_at": "2026-10-22T09:00:00Z",
  "outcome": "not_run",
  "expected": "one committed message and one stable operation receipt",
  "observed": null,
  "evidence_refs": [],
  "known_limitations": []
}
```

Backend заменяет placeholders и заполняет `feature_ids` реальными ID из B24. Тест, пропущенный из-за отсутствия APNs credentials/второго устройства, получает `not_run` с причиной, а не pass. Секреты в этот record не включаются.

### B31.2. Воспроизводимый набор тестовых пользователей и сущностей

Создать отдельные staging fixtures; ни один из этих пользователей не является production-аккаунтом или подтверждённым официальным каналом. У каждой сущности стабильный fixture key, серверный ID возвращается seed-процедурой. Seed идемпотентен в своём test namespace и не удаляет чужие данные.

| Fixture | Назначение |
| --- | --- |
| Пользователь A, два устройства A1/A2 | Сходимость своих устройств, refresh race, duplicate accept, drafts, delivered/read |
| Пользователь B, два устройства B1/B2 | Получатель, offline/reconnect, push/VoIP, multi-device winner |
| Пользователь C | Неучастник закрытых областей, block/privacy и отрицательные проверки |
| Администратор D | Модерация, делегированные права, передача владельца |
| Отозванная сессия A-old | Задержанные запросы/WS/push/upload после revoke |
| Два изолированных окружения с похожими ID | Проверка запрета смешивания tokens, cursors, media и очередей |
| Диалог A↔B | Plaintext baseline, attachments, reply/forward, read/unread, schedule |
| Закрытая группа + несколько тем | Role matrix, topic drafts, membership revoke, older history policy |
| Публичный канал + обсуждение | Авторство канала, пост/комментарий, linked source, подписки |
| Закрытый канал | Invite, request-to-join, forward restrictions, protected media |
| Тестовая лента | Note/photo/question, accepted answer, reactions, bookmarks, interests, author filters |
| Медиа-набор | Малый/большой файл, фото/альбом/видео/voice, corrupt/checksum mismatch, неподдержанный MIME |
| Истории и статусы | Действующие/истёкшие/архивные, разные аудитории, view/repost/reply |
| Звонки | Завершённый/пропущенный/отменённый, active fixture через реальный старт, group room |

Добавить данные с одинаковым timestamp, удалённым anchor, изменённой revision, недоступным источником, длинным Unicode и несколькими страницами. Сценарий пагинации обязательно проходит как минимум три страницы и границы limit−1/limit/limit+1, а не только список из двух сообщений. Объём нагрузочного набора задаётся отдельно под утверждённые capacity цели; не запускать его на пользовательском production без отдельного плана.

Медиаданные fixture создаются для теста, имеют разрешённое происхождение, не содержат личные контакты/голос реальных пользователей без согласия. Очистка namespace сохраняет evidence IDs и не затрагивает соседние runs.

### B31.3. Сценарии, без которых нельзя включать реальные сообщения

| Test ID | Действия/сбой | Проверяемый результат |
| --- | --- | --- |
| SEND-001 | Отправить текст A→B, затем перезапустить оба клиента | Один server message ID, неизменённый текст/entities, история доступна обоим |
| SEND-002 | Повторить тот же client key после потери HTTP-ответа | Прежний receipt/resource ID, новый message/event intent не создаётся |
| SEND-003 | Тот же key и другой payload | Явный conflict; исходное сообщение не переписывается |
| SEND-004 | Сбой backend после domain commit, до publication | Ответ восстанавливается lookup; durable outbox позже публикует событие |
| SEND-005 | Сбой до commit | Нет частичного сообщения/ссылки/receipt с ложным accepted |
| SEND-006 | Два конкурентных sender-claim на один intent | Только один доменный результат; поздний worker не перезаписывает новый owner |
| SEND-007 | Неизвестный результат, затем пользователь нажимает повтор | Lookup/reconciliation до нового действия; стабильный key сохраняется |
| SEND-008 | Пока старая отправка завершается, введён новый draft | ACK старого intent не очищает новый текст/выделение/вложения |
| SEND-009 | Logout A и login B во время upload/refresh | Старый intent остаётся принадлежать A; B не отправляет/не получает его |
| SEND-010 | Доставить события дважды и в обратном порядке | Local projection не создаёт дубли, gap восстанавливается, unread не скачет |
| SEND-011 | Отозвать членство одновременно с отправкой | Серверный порядок даёт однозначный accepted или rejected; запрещённый поздний write не проходит |
| SEND-012 | Принятое сообщение отменяют локально | Не удаляется незаметно только из outbox; отдельный delete/revoke имеет собственный receipt |
| SEND-013 | Scheduled send, затем редактирование/отмена возле срока | Срабатывает один согласованный результат и terminal version; поздний worker не отправляет отменённое |
| SEND-014 | Forward post/comment/album в другой чат | Origin identity/anchor/media rights сохраняются; target draft не меняется |
| SEND-015 | Receipt lookup временно недоступен/отстал | Unknown остаётся unknown; replica lag не объявляется доказанным отсутствием |
| SEND-016 | Размер payload/page превышает клиентский предел | Явный bounded ответ/согласованный fetch; нет silent truncation и бесконечного retry |

Для каждой строки нужны assertions серверного состояния и клиентского отображения. Повторный HTTP-ответ с 201 сам по себе не доказывает, что в БД ровно одно сообщение. Проверить количество domain entities, связь original key→ID, event identity, media refs и отображение получателя после полного restart.

### B31.4. История, синхронизация и offline

| Test ID | Проверка |
| --- | --- |
| SYNC-001 | Snapshot из нескольких страниц + конкурентный новый post/message: ни gap, ни duplicate после tail от watermark |
| SYNC-002 | Disconnect до ACK и после локального commit: replay безопасен, cursor не опережает durable state |
| SYNC-003 | События разных chat/topic scopes: reconciliation одной области не подтверждает другую |
| SYNC-004 | Expired cursor: новый snapshot сохраняет local drafts/outbox/unknown operations/media ownership |
| SYNC-005 | Unknown event: разрешённый invalidate-only проходит через durable quarantine/pending scopes; небезопасный unknown не ACK-ается |
| SYNC-006 | Пустая page, удалённый anchor, одинаковые timestamps, rekey temp→server: стабильный порядок, нет пропусков/дублей, явный deleted-anchor fallback |
| SYNC-007 | Изменение privacy/роли между страницами: не выдаётся запрещённый контент из stale snapshot |
| SYNC-008 | Offline отправка → закрытие процесса → reconnect: ни потерянного intent, ни повторного нового key |
| SYNC-009 | Backpressure медленного клиента: bounded buffers, reconnect/replay, корректный resume |
| SYNC-010 | Восстановление backup: согласованное расширение epoch/reset, сохранение дедупликации/удалений; нынешний WS Int64 нельзя переосмыслить без новой версии |
| SYNC-011 | Чтение на A1, доставка на A2: defined aggregate read policy, read не откатывается старым событием |
| SYNC-012 | Rate limit/retry storm нескольких устройств: backoff с jitter, сохранённый pending state, управляемая нагрузка |

Проверки больших историй должны учитывать ограничение текущего P10 local preview (B01). Ни успешный server pagination load test, ни маленький UI fixture не снимают клиентский cap/rehydration performance gap. Расширение этой границы требует отдельной клиентской квалификации.

### B31.5. Лента и комментарии: сквозная матрица

| Группа | Минимальные проверки |
| --- | --- |
| Чтение | Для вас/Подписки, интересы, категория, автор, поиск, сохранённое, empty/loading/error/retry; разные cursors и anchors |
| Ранжирование | Новые записи не переставляют видимую страницу; изменение интересов создаёт определённую новую session; скрытые темы не исчезают вопреки текущей политике |
| Публикация | Note/photo/question, validation, Unicode, attachments, optional title/tags по текущей модели, lost response/reopen |
| Редактирование | Старая revision отклоняется; полученный ответ не затирает новый черновик; delete race возвращает tombstone |
| Комментарии | Send/reply/quote/edit/delete, pagination around comment, attachments/voice по capability, source deletion, correct count |
| Реакции | Desired-state add/remove, double tap, ответ на старую операцию после новой, duplicate events, canonical count и own state |
| Опрос/ответ | Один акт голосования по rules, изменение/отмена если разрешены, закрытие, accepted answer только с правом |
| Сохранённое | Bookmark/collection sync на A1/A2, удалённый источник, rename/remove collection без потери других записей |
| Подписки | Follow/unfollow, автора заблокировали/удалили, приватность изменилась, получение новых постов |
| Пересылка | Post и точный comment с identity и source link, native chat получателя, reply/album/media, запрет protected source |
| Статусы автора | Official identity из server ID/роль, имя пользователя не выдаёт verified; fixture label не становится production badge |
| Права/модерация | Неавтор не редактирует, удалённый участник не читает закрытое, report/hide/block действуют на все поверхности |

Анимация like, blur при scroll, размер Feed icon, положение плюса при повторном выборе вкладки, шрифт/цвет/composer — client regression suite. Backend не присылает произвольные layout-команды. При подключении сравниваются стабильные ID/порядок/высота контента и переходы loading/empty, чтобы новые данные не ломали уже утверждённый вид.

### B31.6. Media, security и права: обязательные провалы

| Test ID | Проверка и обязательный исход |
| --- | --- |
| MEDIA-001 | Повтор части и complete после lost response: один итоговый immutable object, checksum совпадает |
| MEDIA-002 | Чужой upload ID/media ID: отказ без раскрытия закрытого owner/размера/имени |
| MEDIA-003 | Прерванный upload: status/resume; draft удерживает bytes/reference, очистка не обгоняет отправку |
| MEDIA-004 | MIME/header mismatch, corrupt image, oversized archive/video: bounded validation error и завершённый job status |
| MEDIA-005 | GC против attach: объект либо атомарно удержан, либо attach отклонён с восстановимым состоянием, не битая ссылка |
| MEDIA-006 | Один файл в двух разрешённых сообщениях: delete одного не удаляет второе reference |
| MEDIA-007 | Download range/ETag/version: resume не склеивает разные версии содержимого |
| MEDIA-008 | Signed URL expired/revoked: документированный renewal/deny, проверка остаточного TTL окна |
| SEC-001 | Token A + IDs B по каждому домену: нет неразрешённого чтения/мутации; публичные и разрешённые участнику операции проходят согласно permission matrix |
| SEC-002 | В revoked session проверены REST, WS, upload, link resolver, call ticket и push-binding |
| SEC-003 | Логи reverse proxy/framework/workers/provider errors/crash reports не содержат secrets/plaintext |
| SEC-004 | Account deletion + restore backup: deletion ledger повторно применяется, данные не возвращаются в search/media/notifications |
| SEC-005 | Контракт с неизвестной required version: fail closed, local draft/history не очищаются |
| SEC-006 | Для одинаковых principal/action/scope policy соблюдается на REST/WS/worker; администратор имеет отдельные аудируемые полномочия/лимиты, транспорт не создаёт обход |

Для E2EE создать отдельный пакет проверки криптографических протоколов и устройств; обычный TLS/media upload тест к нему не относится. Для moderation проверить полномочия оператора, audit и appeal. Для платежей не запускать реальные списания в общей тестовой матрице и не объявлять capability доступной без отдельной приёмки.

### B31.7. План внедрения, по которому можно заводить задачи

| Этап | Backend делает | Клиентская команда делает | Условие перехода |
| --- | --- | --- | --- |
| S0. Инвентаризация | Фиксирует commit/schema, routes diff, environment ID, владельцев | Фиксирует текущий UI/data baseline и adapters | Нет неразрешённых противоречий у первого подключаемого домена |
| S1. Контракт и staging | Auth/profile/health, schemas/errors, seeds, release manifest | Contract fixtures/decoding, account-bound session; preview остаётся отдельным | Вход/revoke/refresh проверены, нет secrets в Git |
| S2. Чтение и sync | Chats/history/snapshot/replay/lookup/permissions | Реальные модели/проекции без server writes, безопасный reset | Multi-device reads и восстановление проходят A-SYNC |
| S3. Сообщения | Atomic send/receipts/events/dedup/media refs | Завершает собственную atomic draft→outbox и одного sender owner | Lost response и restart дают ровно один результат |
| S4. Медиа | Resumable uploads, processing, download/GC/privacy | Durable upload/download, cache ownership, retry | Attachment проходит до получателя и после restart |
| S5. Группы/каналы/лента | Roles/topics/comments/reactions/forward/interests | Связывает прежний UI с версионированными repositories | Все соответствующие ID B24 и A-FEED/A-COMMUNITY закрыты |
| S6. Истории/настройки | Audience/status/preferences/search/account lifecycle | Account/device state mapping, locale/permissions | Multi-device/privacy tests, старый UI сохранён |
| S7. Push | Согласованный FCM→APNs или versioned direct APNs, отдельный VoIP lifecycle (B29) | Signed build, локальная обработка и source-controlled gates | Реальные устройства и provider credentials квалифицированы |
| S8. Звонки | Call state/signaling/TURN/SFU/races/metrics | CallKit/audio/video/group tracks, permissions | Device/network matrix B29 проходит |
| S9. Эксплуатация | Load/restore/rotation/rollback, alerts/on-call | Canary routing и release checks | Signed joint acceptance, известных скрытых gaps нет |

Это зависимости работ, а не обещание календарных сроков. Backend может параллельно готовить calls/push/media после фиксации auth/IDs/events, но не объявляет их включёнными до проверки связанного клиента. Старый клиентский код удаляется по отдельной карте независимости после полного переноса и сохранности данных; серверная сдача не является разрешением удалить его сейчас.

### B31.8. Когда серверная часть считается переданной

- [ ] Получен immutable server commit/image/schema/contract manifest.
- [ ] Заполнены origins и provider конфигурация без секретов; staging изолирован.
- [ ] Для всех 300 исторических операций есть decision и compatibility diff; новые domains включены отдельно.
- [ ] Для всех 239 feature ID есть server/local/disabled mapping и реальные test IDs либо честный gap.
- [ ] Отправка, lookup, receipt retention, reset и повторные команды проверены под сбоями.
- [ ] Feed post/comment forwarding сохраняет identity, права, media и точный anchor.
- [ ] Upload/download/GC не теряют вложения, права действуют на CDN/search/events.
- [ ] Push и звонки проверены на физических устройствах в разрешённых режимах.
- [ ] Локальные данные не выгружаются и не удаляются автоматически при login/миграции.
- [ ] Бесплатные обещанные capabilities не имеют subscription gate.
- [ ] Секреты/персональные данные отсутствуют в передаваемом архиве и логах evidence.
- [ ] Restore/rollback/revoke проведены, а не только описаны.
- [ ] KNOWN_GAPS содержит все неподключённые и непроверенные режимы.
- [ ] Клиент и backend согласовали включение каждого домена; факт deployment не подменяет согласование wire/UI.

Чекбоксы выше намеренно не отмечены: это задание и критерии будущей приёмки. Сейчас подготовлен документ, сервер по нему в рамках этой работы не развёрнут и не проверен.

<a id="b32"></a>
## B32. Решения при инцидентах, сохранность данных и передача ответственности

### B32.1. Неизвестный результат, отставшая replica и восстановление БД

Идемпотентность нельзя строить только на cache TTL. Ключ принятой мутации и canonical receipt хранятся достаточно долго, чтобы покрыть разрешённые offline retries, задержанные workers, обновление клиента и backup restore. Точные сроки серверная команда фиксирует в retention catalog. Для распознавания старых ключей после удаления подробного receipt выбрать сохраняемый terminal tombstone либо закрываемый сервером namespace/epoch с проверяемой границей допустимых команд. Один истёкший cache TTL не позволяет отличить старый ключ от нового; UUID не несёт автоматически такого доказательства. После истечения dedup срока старый key нельзя автоматически трактовать как новую операцию без отдельной политики; клиент должен получить безопасный terminal/expired результат либо пройти согласованный recovery.

Operation lookup, разрешающий повторить send, должен иметь нужную согласованность относительно commit. Чтение с отставшей replica может вернуть «нет сообщения» после его успешного принятия primary. Поэтому для отрицательного доказательства выбрать primary/quorum/barrier или эквивалентный проверяемый механизм и описать scope/epoch. Обычный 404 из privacy-filtered endpoint не является универсальным доказательством отсутствия операции.

Disaster restore может потерять подтверждённые после backup данные, если RPO не равен нулю. Не обещать сохранность всех accepted операций одной фразой «есть бэкапы». Команда фиксирует фактический RPO, способ сохранения receipts/commit log, восстановление deletion ledger и процедуру reconciliation после смены epoch. Если операция могла быть принята и затем утрачена аварией, не заставлять клиент молча отправить её заново как новую. Нужны явный incident status и согласованная политика восстановления.

### B32.2. Задания workers и временные внешние сбои

Каждая задача upload processing, fanout, push, scheduled send, deletion, search indexing и recording имеет durable job ID, владельца scope, lease/fencing token, attempt count, next retry, terminal state и redacted reason. Queue delivery может повториться; исполнение проверяет domain revision и idempotency. Отсутствие queue message после dequeue не доказывает выполнение.

| Сбой | Требуемая реакция | Запрещённое упрощение |
| --- | --- | --- |
| Realtime gateway недоступен | Domain commit/receipt сохранены; публикация повторяется, клиент делает REST/replay | Потерять событие из памяти процесса |
| Push provider недоступен | Retry по классу ошибки и TTL, metrics/DLQ; сообщения читаются через sync | Считать сообщение недоставленным/удалить его по push error |
| Storage недоступен | Сохранить upload/job state, корректная retryable ошибка | Ответить complete без объекта |
| Transcoder умер | Lease reclaim, idempotent output version, finite failed state | Бесконечный processing без диагностики |
| Search отстаёт | Privacy check на выдаче, lag observable; точное чтение остаётся возможно | Раскрыть старый закрытый текст |
| TURN/SFU перегружен | Явный call failure/retry/status, circuit breaker по новой сессии | Подтвердить active без media path |
| Cache потерян | Восстановить из authoritative данных, не сбросить dedup/права | Принять прежний key как новый |
| Worker старой версии проснулся после deploy | Schema/version/fencing проверки, drain/quarantine несовместимых jobs | Перезаписать более новую revision |

DLQ имеет оператора, уведомление, просмотр redacted причины и безопасный replay. Повтор из DLQ не меняет operation key. Для задач с privacy/delete требованием определить конечный срок и escalation; бесконечный retry не считается удалением.

### B32.3. Измерения, которые нужно принести вместе с кодом

Числа SLO выбираются и утверждаются серверной командой под ожидаемую аудиторию. В отчёте указать workload: concurrent sessions/WS, messages/sec, fanout размера группы/канала, media распределение, активные calls/participants, ratio relay и длительность нагрузки. Для каждого percentile указать точные start/end точки: HTTP accepted, получатель durable-applied, UI displayed, provider accepted или media connected — разные измерения.

Нужны p50/p95/p99 и error rate по доменам, число timeout/unknown outcomes, oldest outbox/job age, replication lag, event publication lag, snapshot/reset latency, upload completion и processing latency, call ring/setup/media latency, TURN/SFU saturation, push acceptance/expiry. Отчёт должен показывать и нормальную работу, и degraded сеть/provider outage. Метрики без account/message/phone/email labels; нужны ограниченные operation/result/region/version labels.

Не считать локальный «send tapped» доказательством delivery latency, а APNs provider ACK — временем появления на экране. Для end-to-end измерений применить синтетические устройства с разрешёнными фикстурами и безопасными correlation IDs. Clock skew измерить/компенсировать или использовать монотонные интервалы внутри процесса.

### B32.4. Обязательные эксплуатационные тренировки

1. Перезапуск API/WS/worker во время отправки, upload и звонка; graceful drain и повторное подключение.
2. Потеря cache/queue connectivity; нет потери domain records/receipts, backlog контролируемо разгружается.
3. Отказ primary БД и восстановление на отдельной среде; проверка referential integrity, events, media refs и deletion ledger.
4. Истечение/rotation сертификата, ключа push, TURN credentials, mail provider secret; ограниченные выданные tokens и план отката.
5. Schema migration с предыдущего deployment; старый клиент ещё работает, несовместимый новый fail-closed.
6. Canary rollback: новые commands приостановлены только в затронутом домене, reads/receipts/recovery не отключены случайно.
7. Приватность: удалить участника/аккаунт при queued fanout/push/URL issuance; поздний worker повторно проверяет права.
8. Рост неизвестных исходов/ошибок: alert уходит назначенному владельцу, incident record содержит область и способ восстановления.

Каждая тренировка даёт дату, environment, версии, fault point, ожидание, факт, время восстановления, потерянные/сохранённые объекты и план исправлений. `RTO=…` без реального restore drill остаётся целевым, а не измеренным значением.

### B32.5. Кто отвечает за границы интеграции

| Область | Backend/platform | Клиент Rust/iOS | Совместная приёмка |
| --- | --- | --- | --- |
| Identity/права | Auth, sessions, роли, privacy, authoritative IDs | Keychain, session generation, account isolation | Login/revoke/switch на нескольких устройствах |
| Данные | Commit/receipts/events/retention/backup | Atomic local store, migrations, drafts/outbox | Нет дублей/потерь при сбоях |
| История/лента | Stable pages, source identity, revisions | Модели, UI anchors/scroll, caching | Исходный вид и новый контент совместимы |
| Push | Provider project, token binding, dispatch, privacy | Signed app, parser, routing, gates | Реальные телефоны/окружения/токены |
| Звонки | State/signaling/relay/SFU/credentials | CallKit, permissions, tracks/audio | Network/device matrix и terminal races |
| Домен/links | DNS/TLS/AASA/web fallback/resolver | Entitlements/router/auth boundary | Установка, tap, login, точный source anchor |
| Безопасность | Server audit/admin/abuse/data lifecycle | Local storage/keys/biometrics | Threat model и независимые review по нужным domains |
| Выпуск | Deployment manifest, flags, rollback, on-call | Build/contract support, app gates | Подписанный результат staging и план production |

Backend-разработчик не обязан угадывать частную геометрию UI или native storage format. Клиентская команда не должна угадывать endpoint/TTL/status из наблюдения одного успешного ответа. Все такие границы фиксируются в контракте и fixtures, затем меняются согласованно.

<a id="b33"></a>
## B33. Полный реестр исторических HTTP-операций для сверки

Ниже автоматически перечислены **300 операций / 249 paths** из `backend-contract-20260812/normalized/openapi.json`. Это **ИСТОРИЧЕСКИЙ КОНТРАКТ**, не список работающих endpoints. SHA256 снимка указан в B01. Paths приведены относительно API base; не добавлять `/api` дважды. Наличие admin/subscription/payment/AI/другой исторической операции не отменяет продуктовые ограничения B00/B19 и не включает её в текущий UI.

У **198 операций** по крайней мере один успешный ответ не имеет заполненной JSON schema в этом снимке. Поэтому генерации клиента из этого файла недостаточно: сверить каждый DTO, дополнить обязательные поля/ошибки/fixtures и оформить новую версию по B27.3. В таблице отмечено только тело запроса и формы успешных ответов; path/query/header-параметры, auth, permissions и ошибки сверяются по полному контракту и B28–B30.

Колонка «тело» с `—` означает отсутствие requestBody в исторической схеме, а не отсутствие query/path параметров. `не описана` означает пробел schema, а не пустой успешный результат. Все перечисленные операции пока имеют статус серверной проверки `not_verified_by_this_document`.

| № | Метод и path | operationId | Тело | Успешные ответы |
| --- | --- | --- | --- | --- |
| 1 | `GET /admin/reports` | `list_user_reports_admin_reports_get` | — | 200: не описана |
| 2 | `PATCH /admin/reports/{report_id}` | `review_user_report_admin_reports__report_id__patch` | ReportReviewRequest | 200: не описана |
| 3 | `GET /admin/subscriptions` | `list_manual_subscriptions_admin_subscriptions_get` | — | 200: не описана |
| 4 | `POST /admin/subscriptions/grant` | `grant_manual_subscription_admin_subscriptions_grant_post` | ManualSubscriptionGrantRequest | 200: не описана |
| 5 | `POST /admin/subscriptions/{subscription_id}/revoke` | `revoke_manual_subscription_admin_subscriptions__subscription_id__revoke_post` | ManualSubscriptionRevokeRequest | 200: не описана |
| 6 | `GET /auth/csrf` | `web_auth_csrf_auth_csrf_get` | — | 200: не описана |
| 7 | `POST /auth/logout` | `web_cookie_logout_auth_logout_post` | — | 200: не описана |
| 8 | `POST /billing/apple/restore` | `restore_apple_purchase_billing_apple_restore_post` | AppleVerifyRequest | 200: object |
| 9 | `POST /billing/apple/verify` | `verify_apple_purchase_billing_apple_verify_post` | AppleVerifyRequest | 200: object |
| 10 | `POST /billing/channel-access/checkout` | `create_channel_access_checkout_billing_channel_access_checkout_post` | ChannelAccessCheckoutRequest | 200: object |
| 11 | `GET /billing/channel-access/status` | `get_channel_access_payment_status_billing_channel_access_status_get` | — | 200: object |
| 12 | `GET /billing/google/account-binding` | `get_google_account_binding_billing_google_account_binding_get` | — | 200: object |
| 13 | `POST /billing/google/verify` | `verify_google_purchase_billing_google_verify_post` | GoogleVerifyRequest | 200: object |
| 14 | `GET /billing/products` | `get_billing_products_billing_products_get` | — | 200: object |
| 15 | `POST /billing/web/checkout` | `create_web_checkout_billing_web_checkout_post` | WebCheckoutRequest | 200: object |
| 16 | `POST /billing/web/handoff` | `create_web_checkout_handoff_billing_web_handoff_post` | WebCheckoutRequest | 200: object |
| 17 | `POST /billing/web/handoff/redeem` | `redeem_web_checkout_handoff_billing_web_handoff_redeem_post` | WebCheckoutHandoffRedeemRequest | 200: object |
| 18 | `GET /billing/web/options` | `get_web_billing_options_billing_web_options_get` | — | 200: object |
| 19 | `GET /billing/web/status` | `get_web_payment_status_billing_web_status_get` | — | 200: object |
| 20 | `POST /billing/yookassa/webhook` | `handle_yookassa_webhook_billing_yookassa_webhook_post` | — | 200: object |
| 21 | `GET /business` | `business_snapshot_business_get` | — | 200: не описана |
| 22 | `DELETE /business/customers/{chat_id}/labels/{label_id}` | `unassign_customer_label_business_customers__chat_id__labels__label_id__delete` | — | 200: не описана |
| 23 | `PUT /business/customers/{chat_id}/labels/{label_id}` | `assign_customer_label_business_customers__chat_id__labels__label_id__put` | — | 200: не описана |
| 24 | `POST /business/labels` | `create_label_business_labels_post` | LabelBody | 201: не описана |
| 25 | `DELETE /business/labels/{label_id}` | `delete_label_business_labels__label_id__delete` | — | 200: не описана |
| 26 | `PATCH /business/labels/{label_id}` | `update_label_business_labels__label_id__patch` | LabelPatch | 200: не описана |
| 27 | `POST /business/quick-replies` | `create_quick_reply_business_quick_replies_post` | QuickReplyBody | 201: не описана |
| 28 | `DELETE /business/quick-replies/{reply_id}` | `delete_quick_reply_business_quick_replies__reply_id__delete` | — | 200: не описана |
| 29 | `PATCH /business/quick-replies/{reply_id}` | `update_quick_reply_business_quick_replies__reply_id__patch` | QuickReplyPatch | 200: не описана |
| 30 | `PATCH /business/settings` | `update_business_settings_business_settings_patch` | SettingsPatch | 200: не описана |
| 31 | `POST /calls/collaboration/handoff` | `create_handoff_calls_collaboration_handoff_post` | HandoffCreateRequest | 201: HandoffCreateResponse |
| 32 | `POST /calls/collaboration/handoff/redeem` | `redeem_handoff_calls_collaboration_handoff_redeem_post` | HandoffRedeemRequest | 200: HandoffRedeemResponse |
| 33 | `POST /calls/collaboration/link-access` | `access_call_link_calls_collaboration_link_access_post` | CallLinkAccessRequest | 200: CallLinkAccessResponse |
| 34 | `GET /calls/collaboration/links` | `list_call_links_calls_collaboration_links_get` | — | 200: array<CallLinkSummaryResponse> |
| 35 | `POST /calls/collaboration/links` | `create_call_link_calls_collaboration_links_post` | CallLinkCreateRequest | 201: CallLinkCreatedResponse |
| 36 | `DELETE /calls/collaboration/links/{link_id}` | `revoke_call_link_calls_collaboration_links__link_id__delete` | — | 200: не описана |
| 37 | `POST /calls/collaboration/rooms/access` | `access_group_call_room_calls_collaboration_rooms_access_post` | CallRoomAccessRequest | 200: CallLinkAccessResponse |
| 38 | `POST /calls/collaboration/rooms/{room_id}/end` | `end_call_room_calls_collaboration_rooms__room_id__end_post` | — | 200: не описана |
| 39 | `GET /calls/collaboration/rooms/{room_id}/waiting` | `list_waiting_room_calls_collaboration_rooms__room_id__waiting_get` | — | 200: не описана |
| 40 | `POST /calls/collaboration/rooms/{room_id}/waiting/{entry_id}/decision` | `decide_waiting_room_calls_collaboration_rooms__room_id__waiting__entry_id__decision_post` | WaitingDecisionRequest | 200: не описана |
| 41 | `GET /calls/debug/{user_id}` | `get_call_debug_for_user_calls_debug__user_id__get` | — | 200: не описана |
| 42 | `POST /calls/group-room-token` | `group_room_token_calls_group_room_token_post` | GroupCallTokenRequest | 200: не описана |
| 43 | `DELETE /calls/history` | `clear_call_history_calls_history_delete` | — | 200: не описана |
| 44 | `GET /calls/history` | `get_call_history_calls_history_get` | — | 200: не описана |
| 45 | `DELETE /calls/history/{call_id}` | `delete_call_history_item_calls_history__call_id__delete` | — | 200: не описана |
| 46 | `GET /calls/ice-servers` | `ice_servers_calls_ice_servers_get` | — | 200: не описана |
| 47 | `GET /calls/operations/{client_operation_id}` | `get_call_start_operation_calls_operations__client_operation_id__get` | — | 200: CallStartReceipt |
| 48 | `GET /calls/ringing` | `get_ringing_calls_calls_ringing_get` | — | 200: не описана |
| 49 | `POST /calls/start` | `start_call_calls_start_post` | CallStartRequest | 200: CallStartReceipt |
| 50 | `POST /calls/{call_id}/answer` | `submit_call_answer_calls__call_id__answer_post` | CallAnswerRequest | 200: не описана |
| 51 | `GET /calls/{call_id}/debug` | `get_call_debug_for_call_calls__call_id__debug_get` | — | 200: не описана |
| 52 | `POST /calls/{call_id}/delivered` | `acknowledge_incoming_call_delivery_calls__call_id__delivered_post` | — | 200: не описана |
| 53 | `POST /calls/{call_id}/hangup` | `hangup_call_calls__call_id__hangup_post` | — | 200: не описана |
| 54 | `POST /calls/{call_id}/ice` | `submit_call_ice_candidate_calls__call_id__ice_post` | CallIceCandidateRequest | 200: не описана |
| 55 | `POST /calls/{call_id}/native-delivered` | `acknowledge_incoming_call_delivery_native_calls__call_id__native_delivered_post` | — | 200: не описана |
| 56 | `POST /calls/{call_id}/native-reject` | `reject_incoming_call_native_calls__call_id__native_reject_post` | — | 200: не описана |
| 57 | `POST /calls/{call_id}/reject` | `reject_call_calls__call_id__reject_post` | — | 200: не описана |
| 58 | `GET /calls/{call_id}/setup` | `get_call_setup_calls__call_id__setup_get` | — | 200: не описана |
| 59 | `GET /chat-folders` | `get_my_chat_folders_chat_folders_get` | — | 200: не описана |
| 60 | `PUT /chat-folders/order` | `order_my_chat_folders_chat_folders_order_put` | FolderOrderRequest | 200: не описана |
| 61 | `PUT /chat-folders/selection` | `select_my_chat_folder_chat_folders_selection_put` | FolderSelectionRequest | 200: не описана |
| 62 | `DELETE /chat-folders/{folder_id}` | `delete_my_chat_folder_chat_folders__folder_id__delete` | FolderDeleteRequest | 200: не описана |
| 63 | `PUT /chat-folders/{folder_id}` | `upsert_my_chat_folder_chat_folders__folder_id__put` | FolderUpsertRequest | 200: не описана |
| 64 | `GET /chats/` | `get_chats_chats__get` | — | 200: не описана |
| 65 | `POST /chats/` | `create_chat_chats__post` | ChatCreate | 201: не описана |
| 66 | `POST /chats/autopost` | `publish_autopost_chats_autopost_post` | BusinessPostCreate | 201: не описана |
| 67 | `GET /chats/by-user/{peer_id}` | `get_personal_chat_by_user_chats_by_user__peer_id__get` | — | 200: не описана |
| 68 | `GET /chats/invite-preview/{code}` | `preview_invite_chats_invite_preview__code__get` | — | 200: не описана |
| 69 | `POST /chats/join-by-code` | `join_by_code_chats_join_by_code_post` | object | 200: не описана |
| 70 | `GET /chats/message-requests` | `list_message_requests_chats_message_requests_get` | — | 200: не описана |
| 71 | `POST /chats/message-requests` | `create_message_request_chats_message_requests_post` | object | 201: не описана |
| 72 | `POST /chats/message-requests/{request_id}` | `decide_message_request_chats_message_requests__request_id__post` | object | 200: не описана |
| 73 | `GET /chats/public/{slug}` | `get_public_channel_page_chats_public__slug__get` | — | 200: не описана |
| 74 | `GET /chats/saved` | `get_saved_chat_chats_saved_get` | — | 200: не описана |
| 75 | `GET /chats/search/channels` | `search_channels_chats_search_channels_get` | — | 200: не описана |
| 76 | `GET /chats/search/groups` | `search_groups_chats_search_groups_get` | — | 200: не описана |
| 77 | `GET /chats/unread/total` | `get_total_unread_chats_unread_total_get` | — | 200: не описана |
| 78 | `DELETE /chats/{chat_id}` | `delete_chat_chats__chat_id__delete` | — | 200: не описана |
| 79 | `GET /chats/{chat_id}` | `get_chat_chats__chat_id__get` | — | 200: не описана |
| 80 | `PATCH /chats/{chat_id}` | `patch_chat_chats__chat_id__patch` | object | 200: не описана |
| 81 | `GET /chats/{chat_id}/analytics` | `get_channel_analytics_chats__chat_id__analytics_get` | — | 200: не описана |
| 82 | `DELETE /chats/{chat_id}/autopost-token` | `revoke_autopost_token_chats__chat_id__autopost_token_delete` | — | 204: без body/schema |
| 83 | `POST /chats/{chat_id}/autopost-token` | `issue_autopost_token_chats__chat_id__autopost_token_post` | — | 201: не описана |
| 84 | `POST /chats/{chat_id}/broadcasts` | `create_broadcast_post_chats__chat_id__broadcasts_post` | BusinessPostCreate | 201: не описана |
| 85 | `GET /chats/{chat_id}/business-tools` | `get_business_tools_chats__chat_id__business_tools_get` | — | 200: не описана |
| 86 | `PATCH /chats/{chat_id}/business-tools` | `update_business_tools_chats__chat_id__business_tools_patch` | BusinessToolsUpdate | 200: не описана |
| 87 | `DELETE /chats/{chat_id}/history/all` | `clear_history_for_everyone_chats__chat_id__history_all_delete` | — | 200: не описана |
| 88 | `DELETE /chats/{chat_id}/history/me` | `clear_history_for_me_chats__chat_id__history_me_delete` | — | 200: не описана |
| 89 | `GET /chats/{chat_id}/invites` | `list_invites_chats__chat_id__invites_get` | — | 200: не описана |
| 90 | `POST /chats/{chat_id}/invites` | `create_invite_chats__chat_id__invites_post` | object / null | 201: не описана |
| 91 | `DELETE /chats/{chat_id}/invites/{code}` | `revoke_invite_chats__chat_id__invites__code__delete` | — | 204: без body/schema |
| 92 | `POST /chats/{chat_id}/join` | `join_chat_chats__chat_id__join_post` | — | 200: не описана |
| 93 | `GET /chats/{chat_id}/join-requests` | `list_join_requests_chats__chat_id__join_requests_get` | — | 200: не описана |
| 94 | `POST /chats/{chat_id}/join-requests/{user_id}` | `decide_join_request_chats__chat_id__join_requests__user_id__post` | object | 200: не описана |
| 95 | `GET /chats/{chat_id}/members` | `get_members_chats__chat_id__members_get` | — | 200: не описана |
| 96 | `POST /chats/{chat_id}/members` | `add_member_chats__chat_id__members_post` | object | 201: не описана |
| 97 | `DELETE /chats/{chat_id}/members/{user_id}` | `kick_member_chats__chat_id__members__user_id__delete` | — | 200: не описана |
| 98 | `PATCH /chats/{chat_id}/members/{user_id}` | `update_member_chats__chat_id__members__user_id__patch` | object | 200: не описана |
| 99 | `POST /chats/{chat_id}/messages/{message_id}/report` | `report_message_chats__chat_id__messages__message_id__report_post` | MessageReportRequest | 201: не описана |
| 100 | `PATCH /chats/{chat_id}/notifications` | `set_chat_notifications_chats__chat_id__notifications_patch` | object | 200: не описана |
| 101 | `DELETE /chats/{chat_id}/paid-access/{user_id}` | `revoke_paid_channel_access_chats__chat_id__paid_access__user_id__delete` | — | 204: без body/schema |
| 102 | `POST /chats/{chat_id}/paid-access/{user_id}` | `grant_paid_channel_access_chats__chat_id__paid_access__user_id__post` | — | 201: не описана |
| 103 | `POST /chats/{chat_id}/read` | `mark_as_read_chats__chat_id__read_post` | object | 200: не описана |
| 104 | `POST /chats/{chat_id}/report` | `report_chat_chats__chat_id__report_post` | ChatReportRequest | 200: не описана |
| 105 | `GET /chats/{chat_id}/scheduled-posts` | `list_scheduled_posts_chats__chat_id__scheduled_posts_get` | — | 200: не описана |
| 106 | `POST /chats/{chat_id}/scheduled-posts` | `create_scheduled_post_chats__chat_id__scheduled_posts_post` | ScheduledPostCreate | 201: не описана |
| 107 | `DELETE /chats/{chat_id}/scheduled-posts/{post_id}` | `delete_scheduled_post_chats__chat_id__scheduled_posts__post_id__delete` | — | 204: без body/schema |
| 108 | `GET /chats/{chat_id}/theme` | `get_chat_theme_chats__chat_id__theme_get` | — | 200: ChatThemeResponse |
| 109 | `PUT /chats/{chat_id}/theme` | `update_chat_theme_chats__chat_id__theme_put` | ChatThemeUpdateRequest | 200: ChatThemeResponse |
| 110 | `POST /chats/{chat_id}/unread` | `mark_as_unread_chats__chat_id__unread_post` | — | 200: не описана |
| 111 | `GET /community/chats/{chat_id}/events` | `list_events_community_chats__chat_id__events_get` | — | 200: array<EventResponse> |
| 112 | `GET /community/chats/{chat_id}/polls` | `list_polls_community_chats__chat_id__polls_get` | — | 200: array<PollResponse> |
| 113 | `GET /community/chats/{chat_id}/publications` | `list_publications_community_chats__chat_id__publications_get` | — | 200: array<PublicationResponse> |
| 114 | `GET /community/chats/{chat_id}/settings` | `get_community_settings_community_chats__chat_id__settings_get` | — | 200: CommunitySettingsResponse |
| 115 | `PATCH /community/chats/{chat_id}/settings` | `update_community_settings_community_chats__chat_id__settings_patch` | CommunitySettingsPatch | 200: CommunitySettingsResponse |
| 116 | `GET /community/chats/{chat_id}/topics` | `list_topics_community_chats__chat_id__topics_get` | — | 200: array<TopicResponse> |
| 117 | `POST /community/chats/{chat_id}/topics` | `create_topic_community_chats__chat_id__topics_post` | TopicCreateRequest | 201: TopicResponse |
| 118 | `POST /community/events` | `create_event_community_events_post` | EventCreateRequest | 201: EventResponse |
| 119 | `GET /community/events/{event_id}` | `get_event_community_events__event_id__get` | — | 200: EventResponse |
| 120 | `PATCH /community/events/{event_id}` | `update_event_community_events__event_id__patch` | EventPatchRequest | 200: EventResponse |
| 121 | `PUT /community/events/{event_id}/rsvp` | `set_event_rsvp_community_events__event_id__rsvp_put` | EventRsvpRequest | 200: EventResponse |
| 122 | `POST /community/polls` | `create_poll_community_polls_post` | PollCreateRequest | 201: PollResponse |
| 123 | `GET /community/polls/{poll_id}` | `get_poll_community_polls__poll_id__get` | — | 200: PollResponse |
| 124 | `POST /community/polls/{poll_id}/close` | `close_poll_community_polls__poll_id__close_post` | — | 200: PollResponse |
| 125 | `PUT /community/polls/{poll_id}/vote` | `vote_poll_community_polls__poll_id__vote_put` | PollVoteRequest | 200: PollResponse |
| 126 | `POST /community/publications` | `submit_publication_community_publications_post` | PublicationSubmitRequest | 201: PublicationResponse |
| 127 | `POST /community/publications/{publication_id}/cancel` | `cancel_publication_community_publications__publication_id__cancel_post` | — | 200: PublicationResponse |
| 128 | `POST /community/publications/{publication_id}/decision` | `decide_publication_community_publications__publication_id__decision_post` | PublicationDecisionRequest | 200: PublicationResponse |
| 129 | `PATCH /community/topics/{topic_id}` | `update_topic_community_topics__topic_id__patch` | TopicPatchRequest | 200: TopicResponse |
| 130 | `GET /community/topics/{topic_id}/messages` | `list_topic_messages_community_topics__topic_id__messages_get` | — | 200: array<MessageResponse> |
| 131 | `POST /community/topics/{topic_id}/messages` | `create_topic_message_community_topics__topic_id__messages_post` | TopicMessageCreateRequest | 201: MessageResponse |
| 132 | `GET /contacts/` | `get_contacts_contacts__get` | — | 200: array<ContactSyncResponse> |
| 133 | `POST /contacts/` | `add_contact_contacts__post` | ContactAddRequest | 201: ContactSyncResponse |
| 134 | `POST /contacts/sync` | `sync_contacts_contacts_sync_post` | ContactSyncRequest | 200: array<ContactSyncResponse> |
| 135 | `DELETE /contacts/{contact_user_id}` | `delete_contact_contacts__contact_user_id__delete` | — | 204: без body/schema |
| 136 | `PATCH /contacts/{contact_user_id}` | `update_contact_contacts__contact_user_id__patch` | ContactUpdateRequest | 200: ContactSyncResponse |
| 137 | `GET /drafts` | `sync_my_drafts_drafts_get` | — | 200: не описана |
| 138 | `DELETE /drafts/{chat_id}` | `delete_my_chat_draft_drafts__chat_id__delete` | DraftDeleteRequest | 200: не описана |
| 139 | `GET /drafts/{chat_id}` | `get_my_chat_draft_drafts__chat_id__get` | — | 200: не описана |
| 140 | `PUT /drafts/{chat_id}` | `save_my_chat_draft_drafts__chat_id__put` | DraftMutationRequest | 200: не описана |
| 141 | `POST /e2ee/media/blob` | `read_e2ee_blind_blob_e2ee_media_blob_post` | E2EEBlindBlobReadRequest | 200: не описана |
| 142 | `PUT /e2ee/media/blobs/{blob_id}` | `upload_e2ee_blind_blob_e2ee_media_blobs__blob_id__put` | — | 200: E2EEBlindBlobReference |
| 143 | `POST /e2ee/media/document` | `resolve_e2ee_media_document_e2ee_media_document_post` | E2EEMediaDocumentRequest | 200: MediaDocumentResponse |
| 144 | `GET /e2ee/messages` | `get_encrypted_messages_e2ee_messages_get` | — | 200: не описана |
| 145 | `POST /e2ee/messages` | `send_encrypted_message_e2ee_messages_post` | E2EEMessageSend | 201: не описана |
| 146 | `GET /e2ee/messages/{message_id}` | `get_encrypted_message_e2ee_messages__message_id__get` | — | 200: не описана |
| 147 | `POST /e2ee/notification-targets/resolve` | `resolve_notification_target_e2ee_notification_targets_resolve_post` | E2EENotificationTargetResolveRequest | 200: E2EENotificationTargetResponse |
| 148 | `POST /files/avatar` | `upload_avatar_files_avatar_post` | Body_upload_avatar_files_avatar_post | 200: не описана |
| 149 | `POST /files/media-url/refresh` | `refresh_media_url_files_media_url_refresh_post` | object | 200: не описана |
| 150 | `GET /files/media/{filename}` | `get_signed_media_files_media__filename__get` | — | 200: не описана |
| 151 | `HEAD /files/media/{filename}` | `head_signed_media_files_media__filename__head` | — | 200: не описана |
| 152 | `POST /files/upload` | `upload_media_files_upload_post` | Body_upload_media_files_upload_post | 200: не описана |
| 153 | `PUT /gifs/favorites` | `favorite_gif_gifs_favorites_put` | GifFavoriteCreate | 200: GifSearchItem |
| 154 | `DELETE /gifs/favorites/{library_id}` | `unfavorite_gif_gifs_favorites__library_id__delete` | — | 204: без body/schema |
| 155 | `GET /gifs/library` | `gif_library_gifs_library_get` | — | 200: GifSearchResponse |
| 156 | `GET /gifs/preview/{token}` | `proxy_gif_preview_gifs_preview__token__get` | — | 200: не описана |
| 157 | `DELETE /gifs/recent/{library_id}` | `remove_recent_gif_gifs_recent__library_id__delete` | — | 204: без body/schema |
| 158 | `POST /gifs/reselect` | `reselect_gif_gifs_reselect_post` | GifReselectRequest | 200: GifSearchItem |
| 159 | `POST /gifs/search` | `search_gifs_gifs_search_post` | GifSearchRequest | 200: GifSearchResponse |
| 160 | `GET /gifs/status` | `gif_status_gifs_status_get` | — | 200: GifSearchResponse |
| 161 | `GET /gifs/sync` | `gif_library_sync_gifs_sync_get` | — | 200: GifLibrarySyncResponse |
| 162 | `POST /gifs/trending` | `trending_gifs_gifs_trending_post` | GifTrendingRequest | 200: GifSearchResponse |
| 163 | `GET /health` | `health_health_get` | — | 200: не описана |
| 164 | `GET /health/live` | `health_live_health_live_get` | — | 200: не описана |
| 165 | `GET /health/ready` | `health_ready_health_ready_get` | — | 200: не описана |
| 166 | `POST /invites/join/{token}` | `join_by_link_invites_join__token__post` | — | 200: не описана |
| 167 | `POST /invites/{chat_id}/invite-link` | `create_invite_link_invites__chat_id__invite_link_post` | — | 200: InviteCreateResponse |
| 168 | `POST /link-previews/resolve` | `resolve_link_preview_link_previews_resolve_post` | LinkPreviewRequest | 200: LinkPreviewResponse |
| 169 | `GET /media/documents/{document_id}` | `get_media_document_media_documents__document_id__get` | — | 200: MediaDocumentResponse |
| 170 | `GET /messages/` | `get_messages_messages__get` | — | 200: не описана |
| 171 | `POST /messages/` | `send_message_messages__post` | MessageSend | 200: не описана |
| 172 | `GET /messages/by-client-temp-id` | `get_own_committed_message_by_client_temp_id_messages_by_client_temp_id_get` | — | 200: не описана |
| 173 | `GET /messages/locate/{message_id}` | `locate_message_messages_locate__message_id__get` | — | 200: не описана |
| 174 | `GET /messages/search` | `search_messages_messages_search_get` | — | 200: не описана |
| 175 | `GET /messages/window/{message_id}` | `get_message_history_window_messages_window__message_id__get` | — | 200: не описана |
| 176 | `GET /messages/{chat_id}` | `get_messages_by_path_messages__chat_id__get` | — | 200: не описана |
| 177 | `DELETE /messages/{message_id}` | `delete_message_messages__message_id__delete` | — | 200: не описана |
| 178 | `PATCH /messages/{message_id}` | `edit_message_messages__message_id__patch` | object | 200: не описана |
| 179 | `GET /messages/{message_id}/ai-jobs/{job_id}` | `get_message_ai_job_messages__message_id__ai_jobs__job_id__get` | — | 200: MessageAIJobResponse |
| 180 | `GET /messages/{message_id}/edit-history` | `get_message_edit_history_messages__message_id__edit_history_get` | — | 200: не описана |
| 181 | `POST /messages/{message_id}/forward` | `forward_message_messages__message_id__forward_post` | object | 200: не описана |
| 182 | `DELETE /messages/{message_id}/pin` | `unpin_message_messages__message_id__pin_delete` | — | 200: не описана |
| 183 | `POST /messages/{message_id}/pin` | `pin_message_messages__message_id__pin_post` | — | 200: не описана |
| 184 | `POST /messages/{message_id}/transcription` | `start_transcription_messages__message_id__transcription_post` | TranscriptionStartRequest | 200: без body/schema; 202: MessageAIJobResponse |
| 185 | `POST /messages/{message_id}/translation` | `start_translation_messages__message_id__translation_post` | TranslationStartRequest | 200: без body/schema; 202: MessageAIJobResponse |
| 186 | `POST /messages/{message_id}/view` | `mark_message_viewed_messages__message_id__view_post` | — | 200: не описана |
| 187 | `GET /passkeys` | `list_passkeys_passkeys_get` | — | 200: PasskeyCredentialListResponse |
| 188 | `POST /passkeys/authentication/options` | `authentication_options_passkeys_authentication_options_post` | — | 200: не описана |
| 189 | `POST /passkeys/authentication/verify` | `authentication_verify_passkeys_authentication_verify_post` | PasskeyAuthenticationVerifyRequest | 200: не описана |
| 190 | `POST /passkeys/native/authentication/options` | `native_authentication_options_passkeys_native_authentication_options_post` | NativePasskeyOptionsRequest | 200: не описана |
| 191 | `POST /passkeys/native/authentication/verify` | `native_authentication_verify_passkeys_native_authentication_verify_post` | NativePasskeyAuthenticationVerifyRequest | 200: NativePasskeyAuthenticationResponse |
| 192 | `POST /passkeys/native/registration/options` | `native_registration_options_passkeys_native_registration_options_post` | NativePasskeyOptionsRequest | 200: не описана |
| 193 | `POST /passkeys/native/registration/verify` | `native_registration_verify_passkeys_native_registration_verify_post` | NativePasskeyRegistrationVerifyRequest | 200: PasskeyCredentialResponse |
| 194 | `POST /passkeys/registration/options` | `registration_options_passkeys_registration_options_post` | — | 200: не описана |
| 195 | `POST /passkeys/registration/verify` | `registration_verify_passkeys_registration_verify_post` | PasskeyRegistrationVerifyRequest | 200: PasskeyCredentialResponse |
| 196 | `DELETE /passkeys/{credential_record_id}` | `revoke_passkey_passkeys__credential_record_id__delete` | — | 200: PasskeyRevokeResponse |
| 197 | `POST /prekeys/chats/{chat_id}/bundles/claim` | `claim_chat_device_bundles_prekeys_chats__chat_id__bundles_claim_post` | — | 200: не описана |
| 198 | `GET /prekeys/chats/{chat_id}/devices` | `list_chat_devices_prekeys_chats__chat_id__devices_get` | — | 200: не описана |
| 199 | `GET /prekeys/chats/{chat_id}/devices/{device_id}` | `historical_chat_device_prekeys_chats__chat_id__devices__device_id__get` | — | 200: не описана |
| 200 | `DELETE /prekeys/devices/current` | `reset_current_device_prekeys_devices_current_delete` | — | 204: без body/schema |
| 201 | `GET /prekeys/devices/current` | `current_device_bundle_prekeys_devices_current_get` | — | 200: не описана |
| 202 | `PUT /prekeys/devices/current/bundle` | `publish_device_bundle_prekeys_devices_current_bundle_put` | DeviceBundlePublish | 200: не описана |
| 203 | `GET /public/capabilities` | `public_capabilities_public_capabilities_get` | — | 200: не описана |
| 204 | `GET /public/firebase-messaging-config.js` | `firebase_messaging_config_js_public_firebase_messaging_config_js_get` | — | 200: не описана |
| 205 | `GET /public/firebase-web-config` | `firebase_web_config_public_firebase_web_config_get` | — | 200: не описана |
| 206 | `POST /qr-login/approve` | `approve_qr_login_qr_login_approve_post` | QrLoginApproveRequest | 200: не описана |
| 207 | `POST /qr-login/poll` | `poll_qr_login_qr_login_poll_post` | QrLoginPollRequest | 200: не описана |
| 208 | `POST /qr-login/start` | `start_qr_login_qr_login_start_post` | QrLoginStartRequest | 200: не описана |
| 209 | `DELETE /reactions/{message_id}` | `remove_reaction_reactions__message_id__delete` | — | 200: не описана |
| 210 | `POST /reactions/{message_id}` | `add_reaction_reactions__message_id__post` | ReactionCreate | 200: не описана |
| 211 | `POST /refresh-token` | `refresh_token_refresh_token_post` | RefreshTokenRequest / null | 200: не описана |
| 212 | `GET /reply-reminders` | `list_reply_reminders_reply_reminders_get` | — | 200: ReplyReminderListResponse |
| 213 | `POST /reply-reminders` | `create_message_reply_reminder_reply_reminders_post` | ReplyReminderCreate | 201: ReplyReminderResponse |
| 214 | `DELETE /reply-reminders/{reminder_id}` | `dismiss_message_reply_reminder_reply_reminders__reminder_id__delete` | — | 200: ReplyReminderResponse |
| 215 | `GET /scheduled-messages` | `list_scheduled_messages_scheduled_messages_get` | — | 200: ScheduledDirectMessageListResponse |
| 216 | `POST /scheduled-messages` | `schedule_direct_message_scheduled_messages_post` | ScheduledDirectMessageCreate | 201: ScheduledDirectMessageResponse |
| 217 | `DELETE /scheduled-messages/{scheduled_message_id}` | `cancel_scheduled_message_scheduled_messages__scheduled_message_id__delete` | — | 200: ScheduledDirectMessageResponse |
| 218 | `GET /search` | `global_search_search_get` | — | 200: не описана |
| 219 | `POST /send-code` | `send_verification_code_send_code_post` | SendCodeRequest | 200: не описана |
| 220 | `POST /set-profile` | `set_profile_set_profile_post` | SetProfileRequest | 200: не описана |
| 221 | `GET /stickers/catalog` | `sticker_catalog_stickers_catalog_get` | — | 200: array<StickerPackResponse> |
| 222 | `GET /stickers/favorites` | `favorite_stickers_stickers_favorites_get` | — | 200: array<StickerResponse> |
| 223 | `DELETE /stickers/favorites/{sticker_id}` | `unfavorite_sticker_stickers_favorites__sticker_id__delete` | — | 204: без body/schema |
| 224 | `PUT /stickers/favorites/{sticker_id}` | `favorite_sticker_stickers_favorites__sticker_id__put` | — | 204: без body/schema |
| 225 | `GET /stickers/installed` | `installed_sticker_packs_stickers_installed_get` | — | 200: array<StickerPackResponse> |
| 226 | `PUT /stickers/installed/order` | `reorder_installed_sticker_packs_stickers_installed_order_put` | StickerInstalledOrderRequest | 204: без body/schema |
| 227 | `GET /stickers/mine` | `authored_sticker_packs_stickers_mine_get` | — | 200: array<StickerPackResponse> |
| 228 | `GET /stickers/pack/{pack_id}` | `get_stickers_by_pack_stickers_pack__pack_id__get` | — | 200: array<StickerResponse> |
| 229 | `GET /stickers/packs` | `get_sticker_packs_stickers_packs_get` | — | 200: array<StickerPackResponse> |
| 230 | `POST /stickers/packs` | `create_sticker_pack_stickers_packs_post` | StickerPackCreate | 201: StickerPackResponse |
| 231 | `DELETE /stickers/packs/{pack_id}` | `archive_sticker_pack_stickers_packs__pack_id__delete` | — | 204: без body/schema |
| 232 | `GET /stickers/packs/{pack_id}` | `sticker_pack_detail_stickers_packs__pack_id__get` | — | 200: StickerPackDetailResponse |
| 233 | `PATCH /stickers/packs/{pack_id}` | `update_sticker_pack_stickers_packs__pack_id__patch` | StickerPackUpdate | 200: StickerPackResponse |
| 234 | `DELETE /stickers/packs/{pack_id}/install` | `uninstall_sticker_pack_stickers_packs__pack_id__install_delete` | — | 204: без body/schema |
| 235 | `POST /stickers/packs/{pack_id}/install` | `install_sticker_pack_stickers_packs__pack_id__install_post` | — | 204: без body/schema |
| 236 | `POST /stickers/packs/{pack_id}/publish` | `publish_sticker_pack_stickers_packs__pack_id__publish_post` | — | 200: StickerPackResponse |
| 237 | `POST /stickers/packs/{pack_id}/stickers` | `add_sticker_stickers_packs__pack_id__stickers_post` | StickerCreate | 201: StickerResponse |
| 238 | `PUT /stickers/packs/{pack_id}/stickers/order` | `reorder_stickers_stickers_packs__pack_id__stickers_order_put` | StickerReorderRequest | 204: без body/schema |
| 239 | `DELETE /stickers/packs/{pack_id}/stickers/{sticker_id}` | `delete_sticker_stickers_packs__pack_id__stickers__sticker_id__delete` | — | 204: без body/schema |
| 240 | `PATCH /stickers/packs/{pack_id}/stickers/{sticker_id}` | `update_sticker_stickers_packs__pack_id__stickers__sticker_id__patch` | StickerUpdate | 200: StickerResponse |
| 241 | `POST /stickers/packs/{pack_id}/unpublish` | `unpublish_sticker_pack_stickers_packs__pack_id__unpublish_post` | — | 200: StickerPackResponse |
| 242 | `DELETE /stickers/recent` | `clear_recent_stickers_stickers_recent_delete` | — | 204: без body/schema |
| 243 | `GET /stickers/recent` | `recent_stickers_stickers_recent_get` | — | 200: array<StickerResponse> |
| 244 | `DELETE /stickers/recent/{sticker_id}` | `delete_recent_sticker_stickers_recent__sticker_id__delete` | — | 204: без body/schema |
| 245 | `GET /stickers/search` | `search_stickers_stickers_search_get` | — | 200: StickerSearchResponse |
| 246 | `GET /stickers/state` | `sticker_library_sync_stickers_state_get` | — | 200: StickerSyncResponse |
| 247 | `GET /stickers/sync` | `sticker_library_sync_stickers_sync_get` | — | 200: StickerSyncResponse |
| 248 | `GET /stories/` | `get_stories_feed_stories__get` | — | 200: array<StoryGroupResponse> |
| 249 | `POST /stories/` | `create_story_stories__post` | StoryCreate | 200: StoryItemResponse |
| 250 | `GET /stories/me/archive` | `get_my_story_archive_stories_me_archive_get` | — | 200: array<StoryItemResponse> |
| 251 | `GET /stories/news-channel` | `get_news_story_channel_stories_news_channel_get` | — | 200: StoryChannelResponse |
| 252 | `GET /stories/users/{user_id}` | `get_user_stories_stories_users__user_id__get` | — | 200: StoryGroupResponse |
| 253 | `DELETE /stories/{story_id}` | `delete_story_stories__story_id__delete` | — | 200: не описана |
| 254 | `DELETE /stories/{story_id}/reaction` | `delete_story_reaction_stories__story_id__reaction_delete` | — | 200: StoryItemResponse |
| 255 | `POST /stories/{story_id}/reaction` | `set_story_reaction_stories__story_id__reaction_post` | StoryReactionCreate | 200: StoryItemResponse |
| 256 | `GET /stories/{story_id}/reactions` | `get_story_reactions_stories__story_id__reactions_get` | — | 200: array<StoryReactionResponse> |
| 257 | `POST /stories/{story_id}/reply` | `reply_to_story_stories__story_id__reply_post` | StoryReplyCreate | 200: не описана |
| 258 | `POST /stories/{story_id}/view` | `mark_story_viewed_stories__story_id__view_post` | — | 200: не описана |
| 259 | `GET /stories/{story_id}/views` | `get_story_views_stories__story_id__views_get` | — | 200: array<UserResponse> |
| 260 | `POST /users/2fa/enable` | `enable_2fa_users_2fa_enable_post` | TOTPEnableRequest | 200: не описана |
| 261 | `POST /users/2fa/generate` | `generate_2fa_users_2fa_generate_post` | — | 200: TOTPGenerateResponse |
| 262 | `GET /users/find` | `find_user_users_find_get` | — | 200: не описана |
| 263 | `POST /users/logout` | `logout_users_logout_post` | — | 200: не описана |
| 264 | `GET /users/me` | `get_me_users_me_get` | — | 200: UserResponse |
| 265 | `PATCH /users/me` | `update_me_users_me_patch` | UserUpdate | 200: UserResponse |
| 266 | `DELETE /users/me/account` | `delete_my_account_legacy_users_me_account_delete` | — | 200: не описана |
| 267 | `POST /users/me/account/deletion/confirm` | `confirm_account_deletion_users_me_account_deletion_confirm_post` | AccountDeletionConfirmRequest | 200: не описана |
| 268 | `POST /users/me/account/deletion/request` | `request_account_deletion_users_me_account_deletion_request_post` | AccountDeletionRequest | 200: не описана |
| 269 | `GET /users/me/app-lock` | `get_app_lock_status_users_me_app_lock_get` | — | 200: не описана |
| 270 | `PUT /users/me/app-lock` | `set_app_lock_users_me_app_lock_put` | AppLockSetRequest | 200: не описана |
| 271 | `POST /users/me/app-lock/disable` | `disable_app_lock_users_me_app_lock_disable_post` | AppLockPinRequest | 200: не описана |
| 272 | `POST /users/me/app-lock/verify` | `verify_app_lock_users_me_app_lock_verify_post` | AppLockPinRequest | 200: не описана |
| 273 | `GET /users/me/blocked` | `get_blocked_users_users_me_blocked_get` | — | 200: не описана |
| 274 | `GET /users/me/entitlements` | `get_my_entitlements_users_me_entitlements_get` | — | 200: не описана |
| 275 | `GET /users/me/moderation-reports` | `list_my_moderation_reports_users_me_moderation_reports_get` | — | 200: не описана |
| 276 | `POST /users/me/moderation-reports/{report_id}/appeal` | `appeal_my_moderation_report_users_me_moderation_reports__report_id__appeal_post` | ModerationReportAppealRequest | 200: не описана |
| 277 | `GET /users/me/notification-settings` | `get_my_notification_settings_users_me_notification_settings_get` | — | 200: не описана |
| 278 | `PUT /users/me/notification-settings` | `update_my_notification_settings_users_me_notification_settings_put` | NotificationSettingsRequest | 200: не описана |
| 279 | `GET /users/me/privacy` | `get_my_privacy_users_me_privacy_get` | — | 200: не описана |
| 280 | `PUT /users/me/privacy` | `update_my_privacy_users_me_privacy_put` | PrivacySettingsRequest | 200: не описана |
| 281 | `GET /users/me/profile-photos` | `get_my_profile_photos_users_me_profile_photos_get` | — | 200: не описана |
| 282 | `DELETE /users/me/profile-photos/{photo_id}` | `delete_profile_photo_users_me_profile_photos__photo_id__delete` | — | 200: не описана |
| 283 | `POST /users/me/profile-photos/{photo_id}/current` | `set_current_profile_photo_users_me_profile_photos__photo_id__current_post` | — | 200: не описана |
| 284 | `DELETE /users/me/push-token` | `unregister_push_token_users_me_push_token_delete` | — | 200: не описана |
| 285 | `POST /users/me/push-token` | `register_push_token_users_me_push_token_post` | PushTokenRequest | 200: не описана |
| 286 | `GET /users/me/qr` | `get_my_qr_users_me_qr_get` | — | 200: не описана |
| 287 | `GET /users/me/sessions` | `get_my_sessions_users_me_sessions_get` | — | 200: не описана |
| 288 | `POST /users/me/sessions/revoke-others` | `revoke_other_sessions_users_me_sessions_revoke_others_post` | — | 200: не описана |
| 289 | `DELETE /users/me/sessions/{session_id}` | `revoke_my_session_users_me_sessions__session_id__delete` | — | 200: не описана |
| 290 | `DELETE /users/me/voip-token` | `unregister_voip_push_token_users_me_voip_token_delete` | — | 200: не описана |
| 291 | `POST /users/me/voip-token` | `register_voip_push_token_users_me_voip_token_post` | VoipTokenRequest | 200: не описана |
| 292 | `GET /users/search` | `search_users_users_search_get` | — | 200: не описана |
| 293 | `GET /users/{user_id}` | `get_user_by_id_users__user_id__get` | — | 200: не описана |
| 294 | `DELETE /users/{user_id}/block` | `unblock_user_users__user_id__block_delete` | — | 200: не описана |
| 295 | `POST /users/{user_id}/block` | `block_user_users__user_id__block_post` | — | 200: не описана |
| 296 | `GET /users/{user_id}/profile-photos` | `get_user_profile_photos_users__user_id__profile_photos_get` | — | 200: не описана |
| 297 | `POST /users/{user_id}/report` | `report_user_users__user_id__report_post` | ReportUserRequest | 200: не описана |
| 298 | `GET /users/{user_id}/status` | `get_user_status_users__user_id__status_get` | — | 200: не описана |
| 299 | `POST /verify-code` | `verify_code_verify_code_post` | CodeVerifyRequest | 200: не описана |
| 300 | `GET /ws/operation-status` | `get_ws_operation_status_ws_operation_status_get` | — | 200: не описана |

Backend должен вернуть decision и test IDs для каждой строки, а новые операции новой ленты/синхронизации добавить отдельным списком. Ни один source endpoint не объявляется удалённым или заменённым этим документом.
