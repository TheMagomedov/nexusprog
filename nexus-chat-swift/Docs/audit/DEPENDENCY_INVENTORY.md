# Nexus iOS — инвентаризация зависимостей

Дата аудита: 2026-07-18.

## Итог

Удалённых SwiftPM-зависимостей в `Package.swift` нет. Проект использует системные Apple frameworks, две локальные XCFramework-зависимости и собственное Rust E2EE-ядро. CocoaPods/Carthage не используются; `Package.resolved` отсутствует, что ожидаемо при отсутствии remote packages.

## Внутренние Swift-модули

Foundation layer:

- NexusCore;
- NexusDomain;
- NexusSecurity;
- NexusNetworking;
- NexusPersistence;
- NexusDesignSystem.

Feature layer:

- NexusAuth;
- NexusChatList;
- NexusMessaging;
- NexusE2EE;
- NexusSettings;
- NexusCalls;
- NexusCommunities;
- NexusProfile;
- NexusStories;
- NexusAppFeature.

Полный dependency graph определён в `Package.swift`; циклических target dependencies в manifest нет.

## Локальные binary dependencies

| Target | Source | Поддерживаемые slices | Лицензия/происхождение |
| --- | --- | --- | --- |
| NexusE2EECoreC | `Vendor/NexusE2EECore.xcframework` | iOS arm64; Simulator arm64/x86_64 | Rust source присутствует в `Native/E2EE/nexus_e2ee_core_v2`; Cargo package заявляет Apache-2.0. Отдельного license-файла рядом с XCFramework не найдено. |
| WebRTC | `Vendor/WebRTC.xcframework` | iOS device/simulator, macOS, Mac Catalyst | License-файл присутствует в vendor tree; точная upstream version не зафиксирована в `Package.swift`. |

Binary targets подключаются локальными путями, поэтому SwiftPM checksum/registry verification не применяется. Для release нужны независимые provenance, SBOM и reproducible-build доказательства.

## Rust E2EE dependencies

`Native/E2EE/nexus_e2ee_core_v2/Cargo.lock` фиксирует Rust dependency graph. Прямые зависимости `Cargo.toml`:

| Crate | Version/constraint |
| --- | --- |
| base64 | 0.22.1 |
| chacha20poly1305 | =0.10.1 |
| hex | 0.4.3 |
| rand | 0.8.5 |
| serde | 1.0.219 |
| serde_json | 1.0.140 |
| sha2 | 0.10.9 |
| subtle | 2.6.1 |
| thiserror | 2.0.18 |
| vodozemac | =0.10.0 |
| zeroize | 1.8.2 |

Текущий iOS build script/documentation имеет Flutter-era naming/path assumptions и не публикует результат прямо в `Vendor/NexusE2EECore.xcframework`, который потребляет Swift package. Это разрывает воспроизводимую цепочку source → shipped XCFramework.

## Системные Apple frameworks

Подтверждённые imports/linkage по исходникам:

| Область | Frameworks/API families |
| --- | --- |
| UI | SwiftUI, Observation, UIKit/AppKit conditionals |
| Media | AVFoundation, AVKit, AVFAudio, PhotosUI, QuickLook, UniformTypeIdentifiers |
| Calls/push | CallKit, PushKit, UserNotifications |
| Security | Security, LocalAuthentication, CryptoKit |
| Persistence | SQLite3, Foundation file APIs |
| Network | URLSession, URLSessionWebSocketTask, Network |
| Rendering/utility | CoreImage, CoreGraphics, ImageIO |

Эти зависимости не требуют package lock, но их availability и privacy/entitlement requirements должны проверяться по deployment target и shipped SDK.

## Firebase state

`NexusApp.swift` содержит условную интеграцию:

```swift
#if canImport(FirebaseCore) && canImport(FirebaseMessaging)
```

Однако Firebase SDK отсутствует в `Package.swift`, а `GoogleService-Info.plist` не входит в app target. Поэтому в текущем dependency graph код FCM не компилируется в активную ветку и приложение не может получить реальный Firebase Messaging registration token. Raw APNs token намеренно не подменяет FCM token.

## Dependency management gaps

| ID | Пробел | Риск |
| --- | --- | --- |
| DEP-001 | Нет зафиксированной upstream version/commit для vendored WebRTC | Нельзя воспроизводимо сопоставить binary с исходником/CVE advisory |
| DEP-002 | E2EE build script не выводит artifact в потребляемый Package.swift путь | Source и shipped binary могут разойтись |
| DEP-003 | Нет SBOM/dependency audit job | Security/license regressions обнаруживаются вручную |
| DEP-004 | Нет checksum/signature manifest для всех shipped binary artifacts | Ослаблена supply-chain проверка |
| DEP-005 | Firebase Messaging dependency/config отсутствуют | Production push registration fail-closed |
| DEP-006 | Нет автоматической проверки licenses/PrivacyInfo вложенных frameworks | App Store/privacy риск |

## Не найдено

- CocoaPods;
- Carthage;
- remote SwiftPM packages;
- npm/frontend runtime dependency;
- backend SDK generated client;
- crash reporting SDK;
- analytics SDK;
- remote feature-flag SDK.

