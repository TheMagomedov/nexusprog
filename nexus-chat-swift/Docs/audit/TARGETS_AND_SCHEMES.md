# Nexus iOS — targets, schemes и build-конфигурации

Дата аудита: 2026-07-18. Актуализировано: 2026-08-11.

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

App target напрямую линкует `NexusAppFeature` локального Swift package и exact
Firebase Apple SDK `12.14.0` продукты `FirebaseCore`/`FirebaseMessaging`.
Транзитивный remote graph фиксируется workspace `Package.resolved`. Entry point
находится в `NexusApp/NexusApp.swift`.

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
| NexusMascot | DesignSystem | Nexi resources/runtime bridge |
| NexusAuth | Core, Domain, Networking, Security, DesignSystem, Localization | Auth vertical slice |
| NexusChatList | Core, Domain, Networking, Persistence, DesignSystem, Mascot | Chat list/search/management |
| NexusMessaging | Core, Domain, Networking, Persistence, DesignSystem, Mascot | Timeline/composer/media |
| NexusE2EE | Core, Networking | `NexusE2EECoreC` на iOS |
| NexusSettings | Core, Domain, Networking, DesignSystem | Notifications/deletion contracts |
| NexusCalls | Core, Domain, Networking, Security, DesignSystem, Mascot | `WebRTC` на iOS |
| NexusCommunities | Core, Networking, DesignSystem, Mascot | Contacts/groups/channels |
| NexusProfile | Core, Domain, Networking, DesignSystem, Settings | Profile/settings UI and services |
| NexusStories | Networking, DesignSystem | Stories/statuses |
| NexusAppFeature | Core, Domain, Networking, Security, Persistence, DesignSystem, Auth, Localization, ChatList, Messaging, E2EE, Settings, Calls, Communities, Profile, Stories | Composition root/app shell |

Manifest публикует 17 library products. Ещё два Swift source targets являются
internal boundaries:

- `NexusLocalization` → Domain + processed `Localizable.xcstrings`; входит в
  Auth/AppFeature graph, но не публикуется отдельным product;
- `NexusRollout` → Core; **CLIENT PHASE A IMPLEMENTED / RELEASE-INACTIVE;
  PRODUCTION UNAVAILABLE; CB-003 OPEN**. Он не является app dependency,
  library product или частью Release artifact.

Итого: 19 Swift source targets плюс 2 binary targets.

### Binary targets

- `NexusE2EECoreC` → `Vendor/NexusE2EECore.xcframework`;
- `WebRTC` → `Vendor/WebRTC.xcframework`.

### Package products/schemes

Manifest публикует 17 library products:

`NexusAppFeature`, `NexusAuth`, `NexusCalls`, `NexusChatList`,
`NexusCommunities`, `NexusCore`, `NexusDesignSystem`, `NexusDomain`,
`NexusE2EE`, `NexusMascot`, `NexusMessaging`, `NexusNetworking`,
`NexusPersistence`, `NexusProfile`, `NexusSecurity`, `NexusSettings`,
`NexusStories`.

Xcode генерирует package schemes из этого manifest; единственная вручную
поддерживаемая shared app scheme — `Nexus`. Internal `NexusLocalization` и
release-inactive `NexusRollout` нельзя интерпретировать как shipped product по
наличию автоматически обнаруженного target/scheme.

## Test topology

Объявлено 19 SwiftPM test targets:

- NexusCoreTests;
- NexusRolloutTests;
- NexusDomainTests;
- NexusNetworkingTests;
- NexusSecurityTests;
- NexusPersistenceTests;
- NexusDesignSystemTests;
- NexusMascotTests;
- NexusLocalizationTests;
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

App project содержит `NexusUITests`; отдельного snapshot target и
детерминированного performance-budget target пока нет. Текущий изменяемый
suite total публикует Native Swift CI, а не этот документ.

## App metadata/capabilities

`Info.plist` объявляет URL schemes `nexus`/`nexuschat`, usage descriptions для camera, microphone, location, photos и Face ID, а также background modes audio, remote-notification и voip.

Entitlements разделены по конфигурации:

- Debug APNs environment: development;
- Release APNs environment: production;
- associated domains для Nexus web domains;
- app-specific Keychain access group.

Наличие entitlement не доказывает provisioned physical-device работу.

## Verification status

Артефакт `Docs/Quality/NATIVE_BUILD_REPORT.md` сохраняет датированные build
baseline. Текущая release-проверка выполняется через
`scripts/verify_native_release.sh` и `.github/workflows/native-swift-ci.yml`.

Датированная проверка 2026-07-19 (не current-tree total): `plutil -lint` и `xcodebuild -list`
подтвердили валидный project с targets `Nexus` и `NexusUITests`. Targeted
Simulator run `NexusChatListSmokeUITests` завершился `TEST SUCCEEDED` (1 PASS,
1 честный SKIP, 0 failures).

## Конфигурационные пробелы

- Нет Staging/Demo Xcode configuration.
- `NexusUITests` покрывает основные smoke/gesture/motion paths, но полного
  snapshot/accessibility/performance regression набора ещё нет.
- App scheme не запускает package tests.
- Native CI связывает boundary/secret checks, Swift tests + Release app build и
  Rust audit; UI/snapshot/performance/SBOM gates ещё не входят в hosted workflow.
- Нет отдельного signing/distribution validation workflow в репозитории.
