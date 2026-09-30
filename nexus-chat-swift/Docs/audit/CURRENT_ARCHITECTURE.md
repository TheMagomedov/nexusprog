# Nexus iOS — текущая архитектура

Дата аудита: 2026-07-18. Актуализировано: 2026-08-11.

## Архитектурный срез

```text
NexusApp (@main)
  → NexusAppComposition.productionAsync
  → NexusAppCoordinator (@MainActor @Observable)
  → NexusAppRootView (SwiftUI shell/routes)
      ├── Feature Stores (@MainActor @Observable)
      ├── Use-case/repository protocols
      ├── Production remote adapters (actors)
      ├── LiveAPIClient (actor)
      ├── NexusDatabase (actor, SQLite)
      ├── KeychainCredentialVault (actor)
      ├── Main realtime/call actors
      └── SwiftUI + isolated UIKit/platform bridges
```

Проект использует собственную модульную layered architecture и ручную dependency injection. TCA/Redux/Coordinator framework не подключён.

## Composition root и navigation ownership

- `NexusApp/NexusApp.swift` — `@main @MainActor`, platform delegates, notification/PushKit integration и выбор composition.
- `NexusAppComposition.productionAsync(rollout: .bundledProduction)` открывает и
  мигрирует SQLite вне MainActor, затем собирает production graph; синхронная
  фабрика сохранена для детерминированных тестов.
- `NexusAppCoordinator` — центральный `@MainActor @Observable` владелец session/app state, store caches, startup/realtime tasks, routing inputs и call runtime.
- `NexusAppRootView` — SwiftUI app shell, auth/startup/lock gates и основные tab/navigation destinations.
- Development preview включается только явным launch argument `--nexus-ui-preview`; обычные Debug/Release routes используют production services.

Маршрутизация частично типизирована tab/destination enums и моделью
coordinator. Последняя product-вкладка, открытый чат и позиция чтения теперь
сохраняются в bounded account-scoped SQLite record. Restore допускается только
для точного authenticated account после app-lock unlock, вне preview и при
отсутствии уже принятого external route. Локальный chat snapshot может открыть
маршрут offline-first, после чего authoritative refresh удаляет исчезнувший
чат и не позволяет устаревшему kind/role расширить права. Search, sheets,
composer overlays и прочий transient state намеренно не восстанавливаются;
значительная часть feature navigation по-прежнему остаётся локальным SwiftUI
state внутри больших экранов.

## State ownership и concurrency

### UI/presentation state

Feature stores помечены `@MainActor` и `@Observable`:

- AuthStore;
- ChatListStore;
- MessagingStore;
- NexusCommunitiesStore;
- ProfileStore;
- NexusStoriesStore;
- NotificationSettingsStore;
- AccountDeletionStore;
- CallHistoryStore.

### Shared mutable resources

Actors используются для сетевого, persistence, security, realtime и transfer-like state:

- LiveAPIClient;
- NexusDatabase;
- KeychainCredentialVault;
- feature remote APIs/repositories;
- PushTokenRegistrationCoordinator;
- CallCoordinator, CallSignalingSession, MainCallRealtimeMonitor;
- WebRTCPeerConnectionFactory;
- E2EE core/state stores;
- OrdinaryMediaResourceService.

Strict concurrency включён как `complete`, warnings относятся к errors. Несколько platform delegate wrappers имеют `@unchecked Sendable`; это локализовано преимущественно вокруг UIKit/CallKit/WebRTC/URLSession delegate APIs и требует continued race testing.

Асинхронные задержки используют `Task.sleep`/actor gates. Синхронные
`DispatchSemaphore.wait` и `DispatchGroup.wait` в production source не
обнаружены. File-backed `Data(contentsOf:)` остаётся внутри actor-isolated
repositories/journals, а не непосредственно в SwiftUI `body`; это не заменяет
профилирование размера и очереди file I/O.

## Networking и authentication

- `NexusHTTPClient` задаёт protocol boundary.
- `LiveAPIClient` — actor, выполняющий URLSession requests и single-flight token refresh.
- `AccountScopedHTTPClient`/expected-account checks предотвращают применение ответа после account switch.
- Auth repository разделяет remote adapter и credential vault.
- Feature modules содержат отдельные production REST adapters.
- DTO decoding реализован вручную и местами поддерживает legacy aliases для нескольких возможных server field names.
- Production base REST/WebSocket/call endpoints определены в app environment; отдельного Staging environment в проекте нет.
- Live URLSession configurations are ephemeral and disable cookies, credential
  storage and URL cache. Authenticated WebSockets validate the configured
  `wss` host/port, reject URL credentials/fragments and refuse every HTTP
  redirect because their bearer is carried as a subprotocol.

Production adapters не подменяются mock-данными. Preview adapters существуют отдельно и подключаются только явным preview mode.

## Realtime

Обычный application WebSocket используется как источник ограниченных
invalidation hints с authoritative REST refresh. SQLite атомарно сохраняет
cursor, causal revision, event receipt и exact `messages(chatID)` pending
scopes до ACK; reconciliation очищает scope только после точного
remote-успеха и cursor+revision CAS. Same-cursor re-require не может
быть снят устаревшим REST request. Replay reset и broad reconcile
сохраняют timeline/draft/outbox. Структурно safe unknown event попадает
в bounded payload-free quarantine и conservative REST invalidation;
malformed, oversized и account-mismatched event остаётся fail-closed.
Неподтверждённый body напрямую в локальную базу не проецируется.

Call signaling вынесен в отдельную actor-based подсистему с одним signaling session, setup recovery, SDP/ICE deduplication и terminal teardown.

Не подтверждены полный server event/version/retention catalog,
session-revocation schema и signed out-of-order/offline/reconnect matrix.

## Persistence

`NexusDatabase` — actor поверх SQLite3:

- WAL mode with checked `SQLITE_CHECKPOINT_TRUNCATE` after account privacy
  purge;
- FULLMUTEX connection;
- verified `secure_delete=ON`, `trusted_schema=OFF`, `mmap_size=0` and
  `cell_size_check=ON`; schemas containing virtual tables fail closed because
  they are outside this secure-delete model;
- account-scoped composite keys;
- tables `chats`, `messages`, `drafts`, `processed_events`, `entity_versions`,
  `realtime_state`, `realtime_quarantine`, `special_media_contexts`,
  `special_media_snapshots`, `ordinary_attachment_accounts` and
  `ordinary_attachment_outbox`, plus `app_navigation_restoration`;
- message client/server identity and version fields;
- schema version 10;
- transaction migrations;
- iOS file protection `completeUntilFirstUserAuthentication`; database and
  attachment directories are explicitly excluded from device backup.
- Process-wide permanent deletion tombstones and reversible logout quarantine
  share the same lock as every account-scoped mutator, so late producers either
  commit before purge and are deleted or cannot recreate the account. A
  bounded logout journal replays interrupted exact-account cleanup after a
  crash; it never authorizes E2EE erasure.

Payloads чатов/сообщений хранятся как encoded BLOB. Миграции сохраняют
immutable `client_id`, добавляют durable ordinary-attachment outbox,
realtime cursor/causal-revision receipts, bounded quarantine и special-media
snapshots. Database отказывается открывать schema version выше
поддерживаемой. `secure_delete`/WAL truncation снижают остаточный
риск после delete, но не являются application-layer encryption.

`app_navigation_restoration` хранит не более одной bounded canonical записи на
account: schema/payload version, monotonic timestamp, product tab, optional
chat ID и server/client message anchor. Codec отклоняет search, control
characters, oversized/expired/future records и account mismatch; codec и
SQLite cache API одинаково применяют shared exact 160-byte account-ID policy,
а диагностика редактирует account/chat/anchor identifiers. Table-level
structural CHECK пока допускает 1...512 bytes: raw/старые строки 161...512 не
читаются и не записываются public API, но могут физически оставаться до purge
или отдельной schema migration. SQLite применяет timestamp CAS,
а coordinator-owned persistence lane присоединяет даже non-cooperative write
перед logout/deletion purge, поэтому отменённый view task не может воскресить
route metadata после очистки.

Локальные настройки профиля/notifications используют account-aware UserDefaults caches там, где это предусмотрено feature repository. Media files управляются отдельными services, а не непосредственно Views.

## Security

- Credentials и account state хранятся в `KeychainCredentialVault` actor.
- Keychain accessibility — ThisDeviceOnly/AfterFirstUnlock для соответствующих секретов.
- Есть bounded allowlisted non-destructive migration отдельных legacy Flutter
  credential keys. Nil-service rows получают bounded persistent references;
  exact-account legacy cleanup изменяет/удаляет каждую выбранную строку по её
  reference, без nil-service wildcard query.
  Перед auth bootstrap отдельный targeted repair удаляет только структурно
  читаемые pre-policy native rows/pointers/tokens с недопустимым account ID,
  сохраняя валидные аккаунты. Malformed/ambiguous container завершается
  fail-closed без service-wide purge. Startup preparation всегда выполняет
  `repair → migration`, повторяет полную пару не более одного раза при
  non-cancellation error и не запускает migration после неуспешного repair;
  Auth bootstrap повторно проверяет repair до чтения credentials.
- E2EE local state имеет отдельный Keychain-backed storage key и native Rust C ABI boundary.
- Secret chat plaintext send закрыт fail-closed.
- Account deletion cleanup journal восстанавливает незавершённую локальную очистку после подтверждённого server deletion.
- Explicit logout and authoritative `401/session_revoked` cleanup use a
  distinct durable marker, await store/push/realtime/call teardown and remain
  privacy-blocked on ambiguous Keychain or partial-purge failures.
- Privacy shield/app lock gates присутствуют.

E2EE production activation выключена до server capability, provenance/security review и cross-platform interoperability evidence.

## Localization boundary

`NexusLocalization` owns the current Auth String Catalog and deterministic
RU/EN lookup. `NexusLocaleSession` resolves a guest language before sign-in,
then synchronously activates the exact account-scoped preference. An opaque
account generation rejects late callbacks from a previous A→B transition;
invalid identifiers use the shared account-ID policy and session diagnostics
redact account/generation values. The Release resource gate confirms exactly
80 compiled English and 80 Russian Auth entries. This architecture is not yet
product-wide: most shell/chat/calls/settings/stories copy remains outside the
catalog.

## UI technology

Основной UI — SwiftUI:

- app shell/navigation;
- auth;
- chat list;
- chat timeline;
- composer;
- communities;
- profile/settings;
- stories;
- call UI.

UIKit/platform bridges используются для:

- app/notification delegates;
- camera preview;
- RTC video tracks;
- QuickLook;
- AVFoundation capture/playback;
- CallKit/PushKit.

Inline video, video notes and MP4-backed GIFs use a stable playback session.
Off-screen or inactive-scene media pauses and detaches its `AVPlayerItem`, then
reattaches at the exact finite resume time. Audible media never auto-resumes;
silent loops also require visibility, an active scene, a settled poster and
Reduce Motion disabled. Inline/full-screen handoff retains one player owner.

Chat timeline сейчас реализован через SwiftUI `ScrollView` + `LazyVStack`, а не
`UICollectionView`. O(n) install/index algorithms имеют deterministic
10k-message regressions, но signed-device Instruments/frame-time/energy gate,
подтверждающий целевой объём и 120 Hz, отсутствует.

## Feature flags

`NexusNativeRollout.bundledProduction` задаёт локальный manifest и переводит реализованные native slices на production services. Signed remote kill switch отсутствует, что прямо отражено состоянием `remoteKillSwitch: .unavailable(...)`.

Отдельный package target `NexusRollout` имеет статус **CLIENT PHASE A
IMPLEMENTED / RELEASE-INACTIVE; PRODUCTION UNAVAILABLE; CB-003 OPEN**:
strict signed-envelope parsing, пустой production key registry, two-stage
verified→accepted trust, restrictive route lattice, time/replay state,
protected file LKG и ThisDeviceOnly Keychain watermark. Target не опубликован
как library product, не является зависимостью `NexusAppFeature`/Messaging и не
входит в Xcode/Release artifact. Он пока не имеет fetch layer, production key,
safe fallback или runtime consumer wiring. Accepted token/state/resolver также
module-internal: будущая активация требует central generation/lease owner,
который повторно проверяет expiry/revocation на каждой admission boundary.

Локальное evidence этой границы: 42/42 RemoteRollout tests, release gate 2
positive/41 negative, host macOS и explicit arm64 iOS Simulator/iPhoneOS SDK
SwiftPM Release compiles; canonical Release iOS Simulator app artifact scan не
нашёл rollout markers. Grep/mutation checks являются defense-in-depth;
решающими остаются tests и реально собранный artifact. iPhoneOS cross-compile
не является signed-device runtime/file-protection evidence.

Activation также блокируют: один generation/lease owner с current-token check;
невозможность caller выбрать clock/context/policy; единая cross-process
cache↔Keychain transaction; logout replay watermark/tombstone; устранение
path-TOCTOU через `openat` family; `UInt64` max/version epoch и emergency
`issued_at`; long-offline trusted-time re-anchor; high-entropy binding/HMAC;
production key/HSM/fetch/safe fallback, typed transitions и device/staging
drill. Эти внешние/runtime части не реализованы и здесь не заявляются.

Это значит, что rollback на уровне shipped binary/local manifest возможен только через release/configuration path; экстренно отключить проблемную native функцию сервером пока нельзя.

## Сильные стороны

- Чёткие package boundaries и направленный dependency graph.
- Swift 6 strict concurrency.
- Actor ownership критичных ресурсов.
- Account-scoped network/persistence guards.
- Stable identifiers и optimistic identity в messaging.
- Fail-closed подход к неподтверждённым backend/crypto contracts.
- Production и explicit preview composition разделены.
- Локальная SQLite persistence и Keychain migration уже реализованы.

## Архитектурные ограничения

- Coordinator и несколько feature Views/remote adapters слишком велики.
- UI navigation state частично распределён по локальным Bool/sheet states.
- Нет единого durable upload/download scheduler.
- Durable client realtime replay state exists, but the complete authoritative
  server event/retention/high-water contract and device reconnect matrix are
  still unqualified.
- Нет remote feature flag/kill-switch provider.
- Нет UI/snapshot/performance harness для доказательства архитектурных решений.
- DesignSystem имеет unit test target, но не полный component snapshot/AX
  matrix.
- Production/Staging/Mock environments не оформлены отдельными build configurations.
