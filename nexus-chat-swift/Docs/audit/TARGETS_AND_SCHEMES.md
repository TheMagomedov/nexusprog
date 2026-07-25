# Nexus iOS — targets, schemes и build-конфигурации

Дата аудита: 2026-07-18.

## Xcode app project

| Параметр | Значение |
| --- | --- |
| Project | `Nexus.xcodeproj` |
| Native app target | `Nexus` |
| UI test target | `NexusUITests` |
| Shared scheme | `Nexus` |
| Configurations | Debug, Release |
| Product | `Nexus.app` |
| Bundle identifier | `com.nexuscorp.chat` |
| Marketing version | `1.0.249` |
| Build number | `256` |
| Deployment target | iOS 17.0 |
| Devices | iPhone + iPad (`1,2`) |
| Swift | 6.0 in Xcode settings |
| Strict concurrency | `complete` |
| Warnings as errors | enabled |
| Supported platforms | iPhoneOS + iPhoneSimulator |

App target напрямую линкует продукт `NexusAppFeature` локального Swift package; остальные package-модули подключаются транзитивно. Entry point находится в `NexusApp/NexusApp.swift`.

### Scheme `Nexus`

Shared scheme содержит Build, Run, Profile, Analyze и Archive actions.
`TestAction` запускает `NexusUITests`; SwiftPM unit suite по-прежнему запускается
через `swift test` или отдельные package schemes.

## Swift package

`Package.swift` использует tools version 6.2, Swift language mode 6, `defaultLocalization: "ru"`, платформы iOS 17 и macOS 14.

### Library products/targets

| Target | Прямые внутренние зависимости | Дополнительно |
| --- | --- | --- |
| NexusCore | — | Базовые утилиты/clock |
| NexusDomain | Core | Доменные ID и модели |
| NexusSecurity | Core, Domain | Keychain/security boundaries |
| NexusNetworking | Core, Domain, Security | REST/session/auth refresh |
| NexusPersistence | Core, Domain | SQLite3 |
| NexusDesignSystem | Core, Networking | SwiftUI design primitives/images |
| NexusAuth | Core, Domain, Networking, Security, DesignSystem | Auth vertical slice |
| NexusChatList | Core, Domain, Networking, Persistence, DesignSystem | Chat list/search/management |
| NexusMessaging | Core, Domain, Networking, Persistence, DesignSystem | Timeline/composer/media |
| NexusE2EE | Core, Networking | `NexusE2EECoreC` на iOS |
| NexusSettings | Core, Domain, Networking, DesignSystem | Notifications/deletion contracts |
| NexusCalls | Core, Domain, Networking, Security, DesignSystem | `WebRTC` на iOS |
| NexusCommunities | Core, Networking, DesignSystem | Contacts/groups/channels |
| NexusProfile | Core, Domain, Networking, DesignSystem, Settings | Profile/settings UI and services |
| NexusStories | Networking, DesignSystem | Stories/statuses |
| NexusAppFeature | Все перечисленные feature/foundation modules | Composition root/app shell |

### Binary targets

- `NexusE2EECoreC` → `Vendor/NexusE2EECore.xcframework`;
- `WebRTC` → `Vendor/WebRTC.xcframework`.

### Package schemes

Xcode обнаруживает schemes для всех 16 library products:

`NexusAppFeature`, `NexusAuth`, `NexusCalls`, `NexusChatList`, `NexusCommunities`, `NexusCore`, `NexusDesignSystem`, `NexusDomain`, `NexusE2EE`, `NexusMessaging`, `NexusNetworking`, `NexusPersistence`, `NexusProfile`, `NexusSecurity`, `NexusSettings`, `NexusStories`.

Вместе с app scheme `Nexus` это 17 доступных scheme names.

## Test topology

Объявлено 15 SwiftPM test targets — по одному на каждый модуль, кроме `NexusDesignSystem`:

- NexusCoreTests;
- NexusDomainTests;
- NexusNetworkingTests;
- NexusSecurityTests;
- NexusPersistenceTests;
- NexusAuthTests;
- NexusChatListTests;
- NexusMessagingTests;
- NexusSettingsTests;
- NexusCallsTests;
- NexusE2EETests;
- NexusCommunitiesTests;
- NexusStoriesTests;
- NexusProfileTests;
- NexusAppFeatureTests.

Фактическая test tree содержит 35 Swift-файлов и 15 692 строки. App project
теперь содержит `NexusUITests` с первым deterministic chat-list smoke;
отдельных snapshot и performance test targets нет. `NexusDesignSystem` не
имеет собственного test target.

## App metadata/capabilities

`Info.plist` объявляет URL schemes `nexus`/`nexuschat`, usage descriptions для camera, microphone, location, photos и Face ID, а также background modes audio, remote-notification и voip.

Entitlements разделены по конфигурации:

- Debug APNs environment: development;
- Release APNs environment: production;
- associated domains для Nexus web domains;
- app-specific Keychain access group.

Наличие entitlement не доказывает provisioned physical-device работу.

## Verification status

Артефакт `Docs/Quality/NATIVE_BUILD_REPORT.md` фиксирует baseline от 2026-07-15: 260 package tests, Debug/Release Simulator build и unsigned device build прошли. Этот аудит не перезаписывает baseline.

Повторная проверка 2026-07-19: `plutil -lint` и `xcodebuild -list`
подтвердили валидный project с targets `Nexus` и `NexusUITests`. Targeted
Simulator run `NexusChatListSmokeUITests` завершился `TEST SUCCEEDED` (1 PASS,
1 честный SKIP, 0 failures).

## Конфигурационные пробелы

- Нет Staging/Demo Xcode configuration.
- `NexusUITests` пока покрывает только chat-list launch/tap/scroll smoke;
  полного UI regression набора ещё нет.
- App scheme не запускает package tests.
- Нет CI, который связывает format/lint/build/unit/UI/snapshot gates.
- Нет отдельного signing/distribution validation workflow в репозитории.
