# Nexus: полная передача серверной части и план подключения клиентов

Дата аудита: **22 октября 2026**. Версия документа: **1, проект реализации**.
Получатели: backend, platform/SRE, разработчики Rust-ядра, iOS и QA.
Проверенный исходный checkpoint P9: `39409bbc4d04c991e3d32dbc05bc663d2e53c873`.

Документ описывает сервер, необходимый для сохранения всех нынешних возможностей Nexus и их подключения к сети. Он **не утверждает, что сервер, домен, DNS, сертификаты, доставка сообщений или звонки уже настроены**. Проверки доменов и развёртывания в рамках этого документа не выполнялись. P10 переключает чтение t4/t7 на Rust в local preview с ограниченной проверкой приложения: [результаты и ограничения](PHASE10_VERIFICATION.md). Native ingress, кодеки, остальные индексы и отправщик сохранены; это не готовая независимая очередь или весь собственный клиент.

Все **239 ID** исходной карты сохранены и перечислены в приложении. Наличие строки означает обязательство проверить сценарий, а не готовность сервера. Дополнительно нужно учитывать найденные вложенные меню, ошибки, платформенные ограничения и новые функции: 239 крупных сценариев не являются исчерпывающим списком каждой ветви кода.

## Как пользоваться документом

1. Backend-разработчик читает разделы B00–B08, затем берёт вертикальный этап из B22.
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
| История/очередь | P9: журнал реальных committed-изменений 48 native-таблиц → отдельная Rust NXH1 | История читается и отправляется прежним runtime; это проверенное зеркало, не самостоятельный sender |
| Чтение истории P10 | Реальные t4/t7 reads из полного Rust snapshot; enqueue/delete/restart, оба сбоя, отсутствие/возврат базы, сохранность 16 строк и 7 media-файлов проверены | Eligible local preview; cap 128 MiB decoded bytes/1M rows, не RSS-гарантия; большие аккаунты/внешний writer в real UI ещё не квалифицированы; очередь и sender native |
| Проверки P9 | Реальные enqueue/delete и restart, injected failure до/после apply, отсутствие acknowledged Rust-файла, raw parity | Offline-очередь не означает доставку в сеть. 488 исходных, 545 после enqueue и 561 после recovery — сырые записи, а не количество сообщений |
| Сохранность P9 | 15 исходных строк истории и 7 локальных media-файлов сохранили байты/hash; один экран группы сохранил геометрию | Не доказательство всех экранов, всех аккаунтов, аппаратных сбоев и всех вариантов медиа |
| Независимая модель сообщений | `storage/messaging.rs`, `messaging/history.rs`: NXM1, draft→history/outbox в локальной транзакции, idempotency и состояния попыток | Изолированная модель не получает автоматически реальные NXJ1/NXH1 записи и не запускает действующую отправку |
| Сеть Swift | Сохранены `AuthRemoteAPI`, `LiveMessagingRemoteAPI`, `StoriesRemoteAPI`, `CommunitiesRemoteAPI`, `LiveAPIClient` | Наличие адаптера не доказывает подключение текущей native-сборки к серверу |
| Push | `NexusBackendReleasePolicy` содержит два production enrollment-флага `false` | APNs/VoIP включаются только вместе с реальными credentials, privacy и device-проверками |
| E2EE | Есть отдельный исторический Rust E2EE v2 пакет | Он не является доказательством принятого production E2EE или подключения нынешнего core |
| Полный перенос | Реестр содержит 239 функций; независимость приложения и разрешение удалить прежние исходники — `false` | Этот документ не повышает эти статусы |

Источники проверки: [P10](PHASE10_VERIFICATION.md), [P9](PHASE9_VERIFICATION.md), [P8](PHASE8_VERIFICATION.md), [граница P9](PHASE9_BOUNDARY.md), [следующий срез](PHASE10_READINESS.md), [машинный реестр](independence-status.json).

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

Идентификаторы в JSON — строки с фиксированной схемой; не передавать 64-битные ID через floating-point. UTC timestamps имеют явно заданные единицы, precision и допустимый диапазон; клиентские локальные часы не задают порядок server events. Строка emoji/имя и машинный ID имеют разные правила валидации. Размер текста уточняется в UTF-8 bytes/Unicode scalars/UTF-16 units — это не взаимозаменяемые ограничения.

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

Поля/имена согласовать с сохранённым `client_temp_id` и существующими receipts; пример не заменяет текущий wire contract. `accepted` означает durable commit сервера. Отдельные `delivered`/`read` имеют другую причину и событие. HTTP 202 требует status lookup; тело 200/201 обязано подтверждать ожидаемую сущность/владельца/operation, а не только иметь успешный код.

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

Текущий сценарий — email OTP с отдельным профилем. Сервер хранит challenge ID, нормализованный адрес, purpose, expiry, attempt counter и одноразовое потребление. OTP не писать в логи/аналитику; resend имеет задержку и не позволяет перебирать существование аккаунтов. Успешная проверка кода атомарно создаёт/восстанавливает identity и даёт согласованный `/users/me`; «код принят, профиль отсутствует» не считается завершённым входом.

Access/refresh tokens: короткоживущий access, безопасное хранение серверной refresh-семьи, rotation, replay/reuse policy, отзыв устройства и всех сессий. Конкретные TTL и алгоритм подписи — согласуемые параметры, не придуманные в клиенте значения. При параллельном refresh нужен один определённый результат; запоздалый ответ старой account/session generation не меняет текущую сессию.

Logout: сначала барьер сохранения и остановки локальных tasks/outbox для этой сессии, затем согласованный revoke/unregister. Offline logout не должен удалять несохранённый пользовательский контент «для чистоты». Credential deletion failure не равно успешному выходу; повтор должен быть возможен. На сервере revoke должен отрезать REST, WS, call tickets, upload permissions и push-binding данного устройства.

Профиль: user ID отдельно от username и display name; уникальность/смена username, история фото и privacy с revision. Контакты: согласованный lookup/import с consent и минимизацией раскрытия адресной книги; block/report/rename local alias не смешивать с server display name. Preview адресную книгу не загружает.

Двухэтапная проверка/passkeys/login QR — отдельные схемы enroll/verify/revoke/recovery и независимая security-приёмка. Не связывать «локальная биометрия открыла приложение» с успешной серверной аутентификацией.

<a id="b08"></a>
## B08. История, синхронизация, курсоры и локальное восстановление

Требуются initial snapshot и ordered tail с общим watermark. Snapshot привязан к account/device/schema/scope и одному согласованному состоянию, выдаётся страницами. После последней страницы применить события строго после watermark. Нельзя собирать страницы разных revisions и объявлять их одной историей.

История: by-ID, before/after/around-anchor, направление, stable tie-breaker, темы/namespace, альбомы/groups, deleted tombstones, edits, pins, reactions, read cursors, tag/search projections. Вставка нового сообщения или rekey временного ID не должна менять уже просмотренную страницу так, чтобы терялись/дублировались сообщения. Границы дыр/недоступных диапазонов должны быть отличимы от пустой истории.

Cursor opaque и связан с фильтром, порядком, областью, revision/epoch и сроком. `next=null` означает завершение конкретного набора, не «сервер временно забыл». Пустая промежуточная страница не допускает цикла с тем же cursor. Нельзя сортировать Base64-encoded raw keys как порядок native history. Внутренний P10 read provider решает локальную задачу отдельно от server cursor.

Realtime: durable event ID, cursor, type/version, owner scope, resource/revision, payload или invalidation. Ack клиента только после локального durable применения **непрерывного** префикса. Duplicate безопасен; gap требует replay; unknown durable event не пропускается cumulative ACK. Presence/typing — ephemeral с TTL и не требуют той же долговечности.

При expired cursor: получить reset reason и согласованный snapshot. Сохранить unsent intents, drafts, media references и receipt lookup; не очищать приложение и не пересылать неизвестные старые операции. Задержанные события прежней сессии игнорируются по generation/owner.

Синхронизируемые черновики — отдельная политика. Локальная позиция ввода/scroll может остаться device-local; текстовый draft между устройствами требует revision/conflict и запрета очищать новую версию старым ack. Секретные/эфемерные данные не загружать в облачный draft по умолчанию.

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

Пересылка содержит тип `feed_post`/`feed_comment`, origin ID, revision, author identity, optional quote, snapshot текста и media references с правами. Право читать исходник проверяется при пересылке, открытии и скачивании. Отзыв доступа/удаление даёт устойчивую недоступную карточку, а не crash или раскрытие закрытого источника. Text fallback сохраняет смысл, но не становится доказательством официального автора. Public URL и deep link должны открывать именно комментарий, если он был источником.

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

Сущность call: `call_id`, caller, target/chat, participants/devices, type, room/version, creator operation ID, sequence/revision, timestamps, terminal reason. Предлагаемые состояния: `created → ringing → accepted → connecting → active → ended`; ветви `declined`, `busy`, `cancelled`, `missed`, `failed`. Для каждого перехода указать actor, expected revision, timeout и terminal precedence.

Команды: create/start; fetch/status/by-operation; invite; accept; decline; cancel; leave/end; participant update; reconnect/renew ticket; scheduled create/edit/cancel/join; group permissions; recording start/stop только при явном согласии. Каждая важная команда имеет operation ID и стабильный receipt. Повтор accept после потерянного ответа не создаёт вторую комнату. Поздний push не оживляет завершённый call.

Входящий вызов на нескольких устройствах: сервер назначает одно выигравшее acceptance, отправляет остальным answered-elsewhere; simultaneous accept/end и caller cancel должны сходиться к одной terminal revision. Отказ одного устройства и отказ всего пользователя — явно разные действия, если продукт их различает.

### Signaling

Отдельная авторизованная WSS-сессия с call/participant/device binding. События: offer/answer, trickle ICE, participant joined/left, media-state, reconnect, terminal state. Определить sequence, generation/ICE restart, duplicate handling, max frame/rate, TTL и resync после gap. SDP/ICE — чувствительные данные; не писать их в обычные access/error logs и не отправлять через message push.

Сервер выдаёт краткоживущие room/TURN credentials после проверки членства и call state. Токен одной комнаты не позволяет войти в другую; logout/revoke/end ограничивает дальнейшее использование. Долговременный TURN shared secret никогда не встраивается в приложение.

### Медиаинфраструктура

Развернуть STUN/TURN и проверить relay-only соединение, UDP-blocked fallback, NAT/IPv6/mobile handover. TURN нужен именно для relay, когда прямой путь недоступен; базовый протокол описан в [RFC 8656](https://www.rfc-editor.org/rfc/rfc8656.html). Signaling и media path не являются одним транспортом; обзор стека — [RFC 8825](https://www.rfc-editor.org/rfc/rfc8825.html).

Для групп выбрать SFU/совместимый media service, его pinned version, origin и лицензии; не предполагать наличие уже настроенного поставщика. Предоставить публичные адреса/порты, relay range, NAT mapping, certificate renewal, лимиты rooms/participants/битрейта и нагрузочные результаты. Media worker без постоянного состояния call не может сам решать права moderator/recording.

Камера/mute/route/Bluetooth/speaker/headset/экран регулируются клиентом и permissions; сервер синхронизирует participant state, права и ограничения. Screen sharing требует отдельного трека/lifecycle и системной возможности, а не кнопки, которая возвращает фиктивный успех. Запись звонка: уведомление всем, согласие/права, state transition, storage ownership, retention и доступ к результату.

### Что передать клиенту

Call API + event catalog; fixtures для каждого перехода; TURN credential endpoint/схема срока; room token schema; reconnect protocol; missed-call policy; PushKit payload; provider receipts; тестовые peers; diagnostics без SDP/ключей. История звонков возвращает canonical call ID, участников, направления, timestamps/duration/reason и cursor; delete local history не завершает чужой активный звонок.

**Приёмка A-CALL:** два физических устройства; incoming на заблокированном экране, background/terminated app, одновременный ответ, отказ, missed/cancel, Bluetooth, переключение Wi-Fi↔cellular, relay-only, UDP-blocked, reconnect, network loss, duplicate push, expired ticket, group join/leave/moderation/recording. Отдельно audio/video/screen share. Simulator и mock SDP не заменяют эти проверки.

<a id="b14"></a>
## B14. Истории, статусы и присутствие

История имеет author/channel identity, ordered media, created/expiry, audience rule/revision, interaction regions, archive/profile flags. Команды publish/edit/delete/archive/repost/reply/react/view; события обновляют viewer без смены локальной позиции и без повторного воспроизведения одного item.

Audience вычисляется сервером на чтении и media access; block/privacy change прекращает новый доступ. View receipt идемпотентен в согласованной области user/device/story; viewer list проверяет права автора и режим приватности. Stealth/качество/прочие открытые функции не требуют Premium, но privacy semantics должны быть однозначными.

Ответ на story создаёт обычный message с typed source и тем же outbox/reconciliation контрактом B09. Story deletion/expiry оставляет безопасный placeholder, не ломает историю чата. Repost/forward проверяет разрешение и rights to media; локальное сохранение не разрешает повторно публиковать закрытое содержимое без права.

Emoji/status: значение, optional expiry, revision и capability; бесплатная установка/снятие, синхронизация своих устройств, отсутствие поддельного verified badge. Presence/last-seen/typing имеют privacy, TTL и ephemeral lifecycle; нельзя выводить точный online по скрытым push receipts. Два demo-status/story остаются тестовыми данными, не реальной активностью официального аккаунта.

<a id="b15"></a>
## B15. Настройки, приватность, поиск и локализация

Разделить **account-synced** (профиль, блокировки, privacy, mute, cloud folders, выбранные preference) и **device-local** (биометрия, разрешения ОС, объём cache, конкретный audio route, scroll/keyboard state по выбранной политике). Сервер не имитирует успешное включение разрешения микрофона/камеры и не знает локальный passcode в открытом виде.

Privacy: last seen/photo/phone/email/calls/invites/forwards/stories/read visibility; allow/deny exceptions, blocked peers, effective revision. Операции взаимоисключающих правил должны возвращать canonical rule, а не комбинацию, которую UI не способен показать. Проверить применение прав в search, download, link resolver, events и push, а не только в профиле.

Notification preferences account/chat/channel + per-device enrollment: mute-until, sound, preview, mentions, quiet hours, time zone. Изменение preference синхронизируется, но permission ОС остаётся локальным. Server push отправляется только допустимому устройству и учитывает logout/session generation.

Search: отдельные области messages, chats, public users/groups/channels, feed authors/topics/posts, media links. Запрос содержит scope, query, filters, cursor/limit; ответ — typed hits, safe highlights, source IDs/revisions и next cursor. Membership/visibility проверяется перед выдачей и при переходе. Индекс не должен показывать уже удалённый закрытый текст после revoke; исправить stale-index race либо вернуть только разрешённый результат.

Языки: native offline catalogue сохраняется. Server stores BCP47 preference/locale при необходимости, отдаёт machine error code и локализуемые параметры. Не отдавать непереводимый технический текст вместо UI error key. RTL, plural forms, часовой пояс, Unicode поиска/username, emoji/entities и accessibility label покрываются клиентскими regression tests. «Все языки» требует конкретного перечня поддержанных локализаций, fallback и completeness report, а не пустых строк для неизвестной locale.

<a id="b16"></a>
## B16. Уведомления: что конкретно сделать backend-разработчику

### Регистрация устройства

Реализовать idempotent register/update/unregister binding: authenticated account/session, stable installation/device ID, platform, token type (`apns`/`voip`/другой согласованный), token, topic/bundle/environment, locale, preference version. Токен не является user ID. При смене пользователя на одном устройстве старый binding отзывается до доставки новой сессии; поздний provider response не возвращает его.

Сервер хранит status/token generation/last provider error; invalid token деактивирует только нужную версию. Не включать клиентскую регистрацию в production, пока `NexusBackendReleasePolicy` и реальные entitlement/build/device доказательства не изменены согласованно.

### Обычный message push

После commit сообщения durable server outbox создаёт задачу. Worker проверяет актуальные membership/privacy/mute/session, строит минимальный payload, отправляет provider и сохраняет receipt/retry classification. Предпочтение проекта — invalidation-only: тип события, opaque resource/cursor/device scope; без message text, secret URL, OTP или auth credentials. Если продукт требует preview, нужна отдельная явно принятая privacy схема, respecting lock-screen preference; нельзя незаметно вернуть старый plaintext payload.

APNs provider authentication требует выделенных серверных credentials; настройка токенов и их срока описана [Apple](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns). Регистрация устройства и выбор окружения проверяются на подписанной сборке, а не по simulator token. Передать клиентской команде topic/environment, безопасные trace IDs и результаты provider responses, но не приватный signing key.

Событие `push sent`/provider accepted не означает delivered/read приложения. Открытие push запускает авторизованную синхронизацию и проверяет доступ; stale/deleted object ведёт в безопасный экран. Collapse/retry policy не должна навсегда скрыть новый непрочитанный диалог. Badge вычисляется по согласованной версии unread state.

### VoIP push

Только для реального incoming call: минимальные call ID/generation/expiry/тип/безопасная caller projection. Клиент сверяет state и сообщает входящий вызов в системный call flow; для приложений на iOS 13 SDK и новее Apple связывает обработку VoIP PushKit с CallKit: [документация](https://developer.apple.com/documentation/pushkit/responding-to-voip-notifications-from-pushkit). Не использовать VoIP push для фонового обновления ленты.

Сервер предотвращает late ringing после cancel/end, duplicate call UI, повторное приглашение уже ответившего устройства и утечку long-lived call secret. При невозможности доставить push call state/timeout завершается согласованно; отсутствие push не означает, что вызов принят.

### Приёмка A-PUSH

Проверить signed physical iPhone: foreground/background/locked/terminated, denied permission, mute/quiet hours, token rotation, reinstall/new installation, account switch, logout, expired credentials, invalid token, 429/5xx, duplicate provider callback, offline→online, expired/deleted source. Для VoIP отдельно busy/answered elsewhere/caller cancel before delivery и системный экран. Для Android, если он включается, нужны отдельные FCM/device/Doze результаты; iOS evidence на него не переносится.

<a id="b17"></a>
## B17. Безопасность, E2EE и удаление аккаунта

Серверный principal извлекается из проверенной сессии. Все resource IDs, upload IDs, cursors, operation keys и object URLs проверяются на owner/scope; пользовательская строка роли не авторизует admin. Cross-account tests обязательны для REST, WS, workers, object storage, search и call tickets. Rate limits накладываются на account/device/IP/target с защитой от enumeration и без публикации чувствительных логов.

TLS, encrypted storage и E2EE — разные свойства. Для secret chats/E2EE нужны versioned device keys/prekeys, атомарное получение одноразового prekey, verified identity/device change, key rotation/revoke, ciphertext/media format, replay protection и multi-device история. Не проектировать собственную криптографию в этом документе: взять отдельно проверенный протокол/реализацию с учётом лицензий и интероперабельности. Исторический E2EE v2 пакет остаётся исходным материалом; до независимой приёмки capability закрыта. Никакого silent plaintext fallback при crypto error.

Удаление аккаунта: recent-auth/challenge, attempts/expiry, idempotent confirm, durable deletion job и terminal receipt. Повтор после исчезновения user row должен возвращать согласованный завершённый результат, а не навечно невозможный login. Сразу отозвать sessions/tokens; далее удалить/обезличить доменные references по утверждённой политике, обновить search/CDN/events и применить deletion ledger при восстановлении backup. Shared groups/messages требуют описанного авторства/tombstone, чтобы не повредить другим участникам данные.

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
| Account deletion | Recent auth/challenge/operation | Durable job ID/status/terminal tombstone receipt |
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

- [FEATURE_MAP.md](FEATURE_MAP.md), три файла `catalogue/{messaging,experience,platform}.json`, [реестр независимости](independence-status.json).
- [P9 runtime qualification](PHASE9_VERIFICATION.md), [P10 readiness](PHASE10_READINESS.md), [draft contract](MESSAGING_DRAFT_CONTRACT.md), [storage contract](STORAGE_CONTRACT.md).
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

Машинная карта рядом: [NEXUS_BACKEND_HANDOFF_COVERAGE.json](NEXUS_BACKEND_HANDOFF_COVERAGE.json). Она содержит все ID, исходные критерии, target/evidence и hashes каталогов. Проверка этой карты подтверждает полноту **сопоставления**, но не выполнение серверных функций. Реальные test IDs и run records backend-команда добавляет отдельным acceptance-пакетом, сохраняя исходные статусы и доказательства.
