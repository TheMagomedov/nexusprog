# Nexus iOS — текущая архитектура

Дата аудита: 2026-07-18. Актуализировано: 2026-07-26.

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

Маршрутизация частично типизирована tab/destination enums и моделью coordinator. При этом значительная часть feature navigation/sheets остаётся локальным SwiftUI state внутри больших экранов.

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

Асинхронные задержки используют `Task.sleep`/actor gates. Синхронные `DispatchSemaphore.wait` и `DispatchGroup.wait` в production source не обнаружены. Три `Data(contentsOf:)` вызова относятся к file URLs внутри actor-isolated repositories/journals; они не находятся непосредственно в SwiftUI `body`, но размер/очередь file I/O всё равно должны профилироваться.

## Networking и authentication

- `NexusHTTPClient` задаёт protocol boundary.
- `LiveAPIClient` — actor, выполняющий URLSession requests и single-flight token refresh.
- `AccountScopedHTTPClient`/expected-account checks предотвращают применение ответа после account switch.
- Auth repository разделяет remote adapter и credential vault.
- Feature modules содержат отдельные production REST adapters.
- DTO decoding реализован вручную и местами поддерживает legacy aliases для нескольких возможных server field names.
- Production base REST/WebSocket/call endpoints определены в app environment; отдельного Staging environment в проекте нет.

Production adapters не подменяются mock-данными. Preview adapters существуют отдельно и подключаются только явным preview mode.

## Realtime

Обычный application WebSocket используется как источник ограниченных
invalidation hints с authoritative REST refresh. SQLite атомарно сохраняет
cursor, event receipt и pending scopes до ACK; reconciliation очищает scope
только после точного remote-успеха и cursor CAS. Replay reset сохраняет
draft/outbox и удаляет только server-owned message projection. Неподтверждённый
body напрямую в локальную базу не проецируется.

Call signaling вынесен в отдельную actor-based подсистему с одним signaling session, setup recovery, SDP/ICE deduplication и terminal teardown.

Не подтверждены полный server event/version/retention catalog,
session-revocation schema и signed out-of-order/offline/reconnect matrix.

## Persistence

`NexusDatabase` — actor поверх SQLite3:

- WAL mode;
- FULLMUTEX connection;
- account-scoped composite keys;
- tables `chats`, `messages`, `drafts`, `processed_events`, `entity_versions`,
  `realtime_state`, `special_media_contexts`, `special_media_snapshots`;
- message client/server identity and version fields;
- schema version 6;
- transaction migrations;
- iOS file protection `completeUntilFirstUserAuthentication`.

Payloads чатов/сообщений хранятся как encoded BLOB. Миграции сохраняют
immutable `client_id`, добавляют realtime cursor receipts и bounded
special-media snapshots. Database отказывается открывать schema version выше
поддерживаемой.

Локальные настройки профиля/notifications используют account-aware UserDefaults caches там, где это предусмотрено feature repository. Media files управляются отдельными services, а не непосредственно Views.

## Security

- Credentials и account state хранятся в `KeychainCredentialVault` actor.
- Keychain accessibility — ThisDeviceOnly/AfterFirstUnlock для соответствующих секретов.
- Есть allowlisted non-destructive migration отдельных legacy Flutter credential keys.
- E2EE local state имеет отдельный Keychain-backed storage key и native Rust C ABI boundary.
- Secret chat plaintext send закрыт fail-closed.
- Account deletion cleanup journal восстанавливает незавершённую локальную очистку после подтверждённого server deletion.
- Privacy shield/app lock gates присутствуют.

E2EE production activation выключена до server capability, provenance/security review и cross-platform interoperability evidence.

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

Chat timeline сейчас реализован через SwiftUI `ScrollView` + `LazyVStack`, а не `UICollectionView`. Для больших историй отсутствуют зафиксированные benchmark/snapshot/performance gates, подтверждающие, что текущий путь выдерживает целевой объём и 120 Hz.

## Feature flags

`NexusNativeRollout.bundledProduction` задаёт локальный manifest и переводит реализованные native slices на production services. Signed remote kill switch отсутствует, что прямо отражено состоянием `remoteKillSwitch: .unavailable(...)`.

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
- Нет подтверждённого durable realtime replay protocol.
- Нет remote feature flag/kill-switch provider.
- Нет UI/snapshot/performance harness для доказательства архитектурных решений.
- DesignSystem не имеет собственного test target.
- Production/Staging/Mock environments не оформлены отдельными build configurations.
