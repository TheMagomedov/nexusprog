# Bot conversations, bot profile and Mini App launch

Дата аудита: 2026-07-19  
Figma nodes: `6865:14622` (`Chats - Bot`), `6865:14645`
(`Chats - Bot - Info`)  
Итоговый статус: **MISSING** для bot identity/start/Mini App contract;
**UNKNOWN** для совместимости generic profile/message routes с bot accounts.

Этот документ описывает отсутствующую server capability. Он не объявляет
предложенные операции существующими и не назначает им URL, event names или
wire field names. Они должны появиться в новом versioned backend handoff и
OpenAPI до включения production UI.

## 1. Название функции

Нативный bot conversation lifecycle:

- достоверная идентификация bot account и его verification state;
- экран первого открытия с server-owned greeting и действием Start;
- идемпотентная активация диалога;
- bot profile с username/about и поддерживаемыми действиями;
- безопасный запуск Nexus Mini App, если bot действительно его предоставляет;
- обычная история сообщений после активации через подтверждённый messaging
  transport.

## 2. User story

Пользователь открывает подтверждённый Nexus bot, видит его достоверные имя,
аватар, verification state и описание, один раз активирует его через Start,
после чего получает обычную server-authoritative историю. Если bot публикует
Mini App, пользователь открывает её только через короткоживущую привязанную к
аккаунту launch session, а не через произвольный URL из bio/message.

## 3. Client UI, показанный Figma

`6865:14622` требует как минимум:

- toolbar с bot title, avatar, subtype `bot` и verified badge;
- greeting card с media, заголовком и описанием capabilities;
- состояние `not started`;
- нижнее primary action `Start` вместо обычного composer.

`6865:14645` требует как минимум:

- expanded profile header с avatar, title, subtype и verified badge;
- mute, search, block и more actions;
- username и about;
- условное действие `Open App`;
- Preview/Media/Links/GIFs projections.

Telegram/Wallet branding и содержимое reference asset не являются Nexus
production data. Они должны быть заменены Nexus fixtures/данными с подтверждённой
лицензией; визуальный frame не даёт права утверждать наличие backend capability.

## 4. Current missing capability

Подтверждённый backend snapshot
`backend-contract-20260715/normalized/openapi.json` не содержит:

- bot routes;
- bot schemas;
- bot-start operation;
- bot metadata/verification contract;
- bot command catalog;
- Mini App manifest или launch-session contract.

`ChatCreate.type` является свободной строкой, но документация подтверждает
только `personal`, `group`, `channel` и `closed`. Свободная строка не является
доказательством поддержки `bot`.

Ответы `GET /chats/` и `GET /chats/{chat_id}` в OpenAPI имеют пустую response
schema, поэтому из них нельзя вывести bot-specific fields. `UserResponse` не
содержит `is_bot`, verification, greeting или Mini App metadata.

Native Swift также не имеет подтверждённой bot-модели:

- `Sources/NexusDomain/ChatModels.swift`: `ChatKind` содержит personal,
  secret, group, channel, saved и unknown, но не bot;
- `Sources/NexusChatList/ChatListRepository.swift`: неизвестный wire kind,
  включая потенциальный `bot`, безопасно становится `.unknown`;
- `Sources/NexusDomain/UserProfile.swift` и
  `Sources/NexusProfile/ProfileWire.swift` не несут bot/verification/Mini App
  authority;
- `Sources/NexusCore/FeatureFlags.swift` не содержит отдельного production bot
  feature flag.

Flutter не доказывает серверный контракт. Он лишь эвристически распознаёт
`participant['is_bot']`, `participant['isBot']` или `role == 'bot'` для
ограничений read receipts и one-time recorder:

- `nexus-chat-flutter/lib/screens/chat_screen.dart`;
- `nexus-chat-flutter/lib/screens/chat_screen_unified_recorder.dart`.

Отдельных bot services/start/manifest routes в Flutter-клиенте не найдено.

## 5. Authentication

Точный contract отсутствует. До его публикации production client не должен
делать bot-specific запросы.

Требование к будущему контракту: все персонализированные bot/start/launch
операции используют обычную account-scoped Bearer session и обязательные Nexus
build/version/platform headers. Mini App credential не должен быть access или
refresh token пользователя.

## 6. Authorization

Backend обязан проверять:

- доступ пользователя к bot и связанному chat;
- block/restriction/age/region/entitlement policy;
- что bot активен и разрешён в текущем environment;
- что запрошенный Mini App принадлежит этому bot;
- что redirect/origin входит в server-owned allowlist;
- что launch session принадлежит текущим account, session, bot и app.

Verification badge является только server-owned claim. Клиент не должен
выводить badge по локальному списку usernames, avatar или URL.

## 7. Endpoint list

**UNASSIGNED — endpoints не существуют в переданном OpenAPI.**

Backend owner должен опубликовать versioned paths для следующих семантических
операций, не обязательно как отдельный endpoint для каждой строки:

1. Получить bot descriptor и conversation activation state.
2. Идемпотентно активировать bot conversation (`Start`).
3. Получить bot profile projections, если generic profile/chat response не
   расширяется typed bot fields.
4. Создать короткоживущую Mini App launch session.
5. Получить поддерживаемые bot commands/capabilities, только если это входит в
   продуктовый scope Nexus.

Нельзя подключать клиент к догаданным `/bots`, `/start`, `/web-app` или иным
путям до их появления в OpenAPI/handoff.

## 8. HTTP methods

**UNASSIGNED.** Семантика будущего контракта должна быть следующей:

- descriptor/profile read — safe, cacheable read;
- Start — mutating, authenticated, idempotent operation;
- Mini App launch — mutating operation, создающая одноразовый/короткоживущий
  credential и потому не cacheable.

Конкретные methods и paths определяет backend owner и фиксирует в OpenAPI.

## 9. Request schema

Wire schema отсутствует. Логически backend должен получать только:

- стабильный opaque bot/chat identifier, назначенный server;
- stable client operation identifier для Start;
- optional Mini App identifier только из ранее полученного descriptor;
- минимальный launch context, выбранный из закрытого enum;
- client build/version/platform из стандартных headers.

Клиент не должен отправлять display name, verified flag, executable URL,
permissions или bot ownership как собственную authority.

## 10. Response schema

Wire schema отсутствует. Для рендера Figma состояний server-authoritative
projection должна однозначно предоставлять:

- stable bot ID и stable chat ID;
- display name, username, avatar/media references;
- явный `isBot` discriminator;
- явный server verification state, а не один Boolean без provenance/version;
- activation state (`notStarted`, `active`, terminal/unavailable equivalent);
- short greeting/title/about с локализацией или localization policy;
- supported actions/capabilities;
- optional Mini App descriptor без reusable user credential;
- version/revision для reconciliation;
- server timestamps/expiry, где они нужны;
- после Start — authoritative activation result и тот же stable chat identity.

Все wire field names, enum raw values и nullable rules остаются
**UNASSIGNED** до backend handoff.

## 11. Error schema

Нужно использовать общий Nexus error envelope, но bot-specific codes в
контракте сейчас отсутствуют. Backend должен различать как минимум:

- bot/app not found или больше недоступен;
- user not authorized / blocked / restricted;
- feature disabled;
- bot already active как идемпотентный success либо явно документированный
  non-error replay;
- stale descriptor/version;
- invalid/expired Mini App launch session;
- rate limited с authoritative retry delay;
- unsupported client build.

До публикации точных codes production adapter обязан показывать unavailable,
а не разбирать error message по тексту.

## 12. Idempotency

Start должен быть идемпотентен для пары account + bot/chat + stable client
operation ID. Повтор после timeout не должен создавать второй chat, второй
subscription или повторно исполнять welcome-side effect.

Точный idempotency transport **UNASSIGNED**. Нельзя автоматически использовать
`Idempotency-Key`: текущий backend не имеет универсальной гарантии этого header.
Нельзя подменять Start отправкой текстового сообщения `/start` через
`POST /messages/`.

Mini App launch credential должен быть одноразовым либо иметь строго короткий
TTL и replay policy, заданный server.

## 13. Pagination

Descriptor и Start pagination не требуют. Preview/Media/Links/GIFs должны
использовать существующий подтверждённый message/search contract только после
того, как backend owner подтвердит, что bot chat является обычным доступным
chat и фильтры корректно сохраняют access/privacy.

Если нужен отдельный bot projection, cursor/order/limit остаются
**UNASSIGNED**; клиент не должен склеивать непроверенные generic endpoints.

## 14. Versioning

Требуются:

- versioned OpenAPI schema;
- tolerant decoding неизвестных capability values;
- monotonic bot descriptor revision или эквивалентный cache validator;
- documented minimum client build для Mini App/security changes;
- migration rule для уже существующих bot chats.

## 15. Database tables

Физические table names **UNASSIGNED**. Backend должен обеспечить устойчивые
relations/invariants для:

- bot identity и owner/service principal;
- bot-to-chat binding;
- per-user activation state;
- verification claim и audit trail;
- optional Mini App manifest/origin allowlist;
- launch-session nonce/hash/expiry/use state.

Никакой из этих logical records не подтверждён текущим handoff.

## 16. Indexes

Physical indexes **UNASSIGNED**. Acceptance-level требования:

- unique bot identity;
- unique active conversation/activation на account + bot там, где продукт
  предполагает один direct bot chat;
- unique stable Start operation ID в idempotency scope;
- indexed launch-session hash/nonce с expiry cleanup;
- indexed verified bot username только если username uniqueness является
  server rule.

## 17. WebSocket events

В `WEBSOCKET_PROTOCOL.md` нет bot-specific events. **Новые event names не
назначаются этим документом.**

Backend может использовать существующий generic message/chat invalidation
transport после Start только если новый handoff подтверждает:

- activation ordering относительно welcome message;
- duplicate/reconnect behavior;
- version/sequence semantics;
- REST reconciliation source;
- что client ack не трактуется как persistent replay cursor.

Если нужен отдельный lifecycle event, его имя/payload/ordering должен назначить
backend owner и добавить в `WEBSOCKET_PROTOCOL.md`.

## 18. Push events

Bot-specific push contract не подтверждён. Обычные сообщения могут использовать
существующую push-модель только после подтверждения, что bot messages являются
обычными message records с теми же privacy/mute/access правилами.

Mini App credential, launch URL, access token и private bot payload нельзя
передавать в notification body.

## 19. Media storage

Greeting/avatar/preview media должны быть Nexus-owned или лицензированными
assets и использовать подтверждённый signed-media pipeline. Нельзя сохранять
reference Wallet/Telegram assets как production content.

Server должен задавать MIME, dimensions, byte limits, expiry/refresh и protected
content policy. Клиент не должен декодировать executable HTML как media.

## 20. Encryption

Bot conversation нельзя автоматически считать E2EE: текущий closed-chat
protocol рассчитан на user device fanout и не содержит bot/service-device
semantics. Backend должен явно объявить transport/security class bot chat.

Mini App launch credential:

- не равен пользовательскому Bearer/refresh token;
- подписан или server-redeemable;
- привязан к account/session/bot/app/origin;
- содержит nonce и expiry;
- маскируется в логах;
- не сохраняется в обычном message/cache storage.

## 21. Rate limiting

Точные значения **UNASSIGNED**. Нужны отдельные server limits для:

- descriptor/profile reads;
- Start attempts и idempotency replays;
- Mini App launch sessions;
- bot command/message traffic.

Ответ должен содержать стандартный machine-readable retry delay. Клиент не
должен придумывать local retry window как server truth.

## 22. Observability

Backend должен измерять без утечки содержимого:

- Start requested/succeeded/idempotent replay/rejected;
- bot descriptor/version failures;
- launch session issued/redeemed/expired/replayed;
- origin/signature/authorization rejection;
- generic message reconciliation after activation.

Не логировать Bearer/refresh/launch credential, Mini App user payload,
message content или signed media URL.

## 23. Migration

До server migration bot-like personal chats остаются обычными/unknown chats без
verified badge, Start и Open App.

Backend migration должен:

1. Выбрать server-owned bot identities и доказуемо связать существующие chat.
2. Не классифицировать bot по username/title/avatar эвристике.
3. Создать activation state без повторной отправки welcome side effects.
4. Выпустить descriptor revisions.
5. Предусмотреть rollback, при котором обычная история остаётся доступной, но
   bot-only actions закрываются.

## 24. Security requirements

- Start/Open App скрыты или честно unavailable без server capability.
- Нельзя превращать bio/message URL в executable Mini App entry point.
- WKWebView открывается только после проверки server-owned manifest/origin.
- Использовать isolated non-persistent website data store, если продуктовая
  модель не требует проверенной persistent session.
- Запретить arbitrary navigation, custom scheme escalation и universal-link
  impersonation.
- CSP/frame/redirect/download/clipboard/camera/microphone policies задаются
  явно и запрашивают permission после user action.
- Verified badge и bot ownership проверяются server-side.
- Block/mute должны применять существующую server policy только после
  подтверждённого bot-to-user/chat mapping.
- Bot не получает E2EE keys, contacts, files, location или microphone access
  без отдельной подтверждённой capability и явного consent.

## 25. Backend unit tests

Минимальный набор:

- bot discriminator/verification нельзя выставить обычному user без authority;
- Start создаёт максимум одну activation/conversation;
- тот же operation ID возвращает тот же authoritative result;
- другой payload с тем же operation ID отклоняется;
- blocked/restricted/disabled bot не активируется;
- Mini App manifest ownership/origin binding;
- launch credential TTL, one-time/replay и cross-account rejection;
- secrets/redacted fields отсутствуют в logs;
- descriptor version update и rollback.

## 26. Integration tests

- новый пользователь: descriptor → Start → welcome/history reconciliation;
- повторный Start после success и после simulated timeout;
- два устройства одного account начинают одновременно;
- reconnect/out-of-order generic chat/message invalidations;
- bot block/mute/search при подтверждённой mapping;
- Mini App launch/redeem, expired/replayed/wrong-origin/wrong-account;
- disabled/deleted bot и stale client build;
- existing pre-migration bot conversation;
- production configuration не подменяет отсутствующий backend mock-данными.

## 27. Acceptance criteria

Capability может сменить `MISSING` на `EXISTS_AND_VERIFIED` только когда:

1. Bot routes и typed schemas присутствуют в versioned OpenAPI/handoff.
2. Bot event contract либо явное отсутствие новых events зафиксировано в
   `WEBSOCKET_PROTOCOL.md`.
3. Chat/user response содержит server-owned bot и verification authority.
4. Start имеет документированную idempotency/race/retry semantics.
5. Mini App имеет origin-bound short-lived launch contract либо действие
   `Open App` явно не поддерживается.
6. Security/privacy/rate-limit/error contracts опубликованы.
7. Staging integration tests проходят с реальным bot fixture.
8. Native Release adapter не использует mock или username heuristics.
9. Figma `not started`, active, unavailable и error states проверены screenshot
   tests с Nexus assets.

## 28. Client feature flag removal condition

Сейчас отдельного bot feature flag в `NexusFeature` нет. До выполнения критериев
выше Release не должен показывать Start/Open App или verified badge из
эвристических данных.

Если bot UI будет разрабатываться до готовности server, он может существовать
только как детерминированный Debug/Demo/Test fixture за отдельным выключенным
по умолчанию flag. Удалить gate или перевести его в production можно только после
появления live adapter, contract fixtures, integration tests и explicit review
backend/security owners.

## Production client policy до закрытия gap

- Не добавлять `bot` в wire model как подтверждённый kind без server contract.
- Не выводить verified badge по имени/username.
- Не отправлять `/start` как обычное сообщение.
- Не возвращать fake Start success.
- Не открывать arbitrary URL по кнопке Open App.
- Обычные `GET /messages/{chat_id}`/`POST /messages/` разрешены только для chat,
  который backend уже авторизовал как поддерживаемый generic chat; это не
  подтверждает bot lifecycle.
- При отсутствии capability показывать локализованный unavailable state или
  скрывать действие; Debug fixtures никогда не входят в Release DI.

## Реализованная client boundary — 2026-07-19

Клиентская часть Figma states `6865:14622`, `6865:14645`, `6967:27162`,
`6967:27243`, `6967:28977`, `6971:30793`, `6972:31055` и `6967:28396`
реализована в `NexusMessaging` за безопасной service boundary:

- `BotExperienceService` задаёт descriptor, Start, command/action и application
  launch capabilities;
- `ProductionBotExperienceService` не выполняет догаданных запросов и для
  каждой отсутствующей capability возвращает typed `unavailable`;
- детерминированный adapter и fixtures компилируются только под `#if DEBUG`;
- `BotWebSecurityPolicy` требует HTTPS, exact server-owned allowed host,
  запрещает credentials, non-443 explicit ports, localhost/private targets и
  off-allowlist redirects;
- web renderer использует nonpersistent `WKWebsiteDataStore`, не получает
  Nexus access/refresh token и блокирует popup/новые frame navigations;
- stable bot/action/media IDs обязательны; title/username не используются как
  identity или verification authority.

До появления подтверждённого server handoff production route остаётся
feature-gated. Это готовая client integration boundary, а не работающая
server capability.

## Evidence commands

Проверка выполнялась по локальному snapshot без сетевых запросов:

```sh
jq -r '.paths | keys[]' backend-contract-20260715/normalized/openapi.json
jq -r '.components.schemas | keys[]' backend-contract-20260715/normalized/openapi.json
rg -n -i 'bot|mini.?app|web.?app|start_parameter|is_bot' \
  backend-contract-20260715/normalized
rg -n 'enum ChatKind|private func kind' \
  nexus-chat-swift/Sources/NexusDomain/ChatModels.swift \
  nexus-chat-swift/Sources/NexusChatList/ChatListRepository.swift
```

Результат backend audit: bot-specific path/schema — `0`; упоминание
`{"type":"personal"...}` в README не подтверждает bot type. Figma evidence
зафиксировано в `docs/figma/FIGMA_SCREEN_MATRIX.md` и reference PNG handoff.
