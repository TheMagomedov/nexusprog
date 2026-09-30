# Nexus iOS — инвентаризация зависимостей

Дата аудита: 2026-07-18. Актуализировано: 2026-08-11.

## Итог

Основной `Package.swift` не содержит удалённых SwiftPM-зависимостей и использует
системные Apple frameworks, две локальные XCFramework-зависимости и собственное
Rust E2EE-ядро. Нативный Xcode app target отдельно фиксирует Firebase Apple SDK
`12.14.0` в workspace `Package.resolved`. CocoaPods/Carthage не используются.

## Внутренние Swift-модули

Foundation/data layer:

- NexusCore;
- NexusDomain;
- NexusSecurity;
- NexusNetworking;
- NexusPersistence.

Shared UI/support layer:

- NexusDesignSystem;
- NexusMascot;
- NexusLocalization.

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

Отдельный `NexusRollout` source target — release-inactive Phase A boundary. Он
не опубликован как library product, не является app dependency и не входит в
Release artifact. Всего manifest объявляет 17 public library products, 19
Swift source targets, 2 local binary targets и 19 test targets.

Полный dependency graph определён в `Package.swift`; циклических target dependencies в manifest нет.

## Локальные binary dependencies

| Target | Source | Поддерживаемые slices | Лицензия/происхождение |
| --- | --- | --- | --- |
| NexusE2EECoreC | `Vendor/NexusE2EECore.xcframework` | iOS arm64; Simulator arm64/x86_64 | Rust source и locked native build pipeline присутствуют в `Native/E2EE/nexus_e2ee_core_v2`; Cargo package заявляет Apache-2.0. Отдельного license-файла рядом с XCFramework не найдено. |
| WebRTC | `Vendor/WebRTC.xcframework` | iOS device/simulator, macOS, Mac Catalyst | License и full-tree SHA-256 manifest присутствуют; observed build metadata записана в `Vendor/WEBRTC_PROVENANCE.md`, но точная upstream revision/build recipe не переданы. |

Binary targets подключаются локальными путями, поэтому SwiftPM checksum/registry
verification не применяется. Release verifier проверяет committed E2EE manifest
и полный WebRTC tree, включая symlink topology. Эти проверки обнаруживают
изменение bytes, но не заменяют независимые provenance, SBOM, signature и
reproducible-build доказательства.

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

Native iOS build script сначала запускает locked host tests, затем собирает
`aarch64-apple-ios`, `aarch64-apple-ios-sim` и `x86_64-apple-ios`, объединяет
две Simulator libraries, проверяет архитектуры и C ABI link probes, создаёт
module maps и XCFramework во временном staged path. Только после полного
успеха он заменяет `Vendor/NexusE2EECore.xcframework` и публикует per-file
SHA-256 manifest; failed publication восстанавливает предыдущий artifact.
Это закрывает прежний Flutter-era output-path разрыв, но не доказывает
independent clean-room reproducibility, toolchain/source provenance, SBOM,
signature/attestation или physical Android↔iPhone interoperability.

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

App target теперь связывает exact Firebase Apple SDK `12.14.0`
(`FirebaseCore`, `FirebaseMessaging`), фиксирует транзитивные revisions в
workspace `Package.resolved` и включает native `GoogleService-Info.plist`.
Поэтому production build компилирует реальную FCM-ветку. Авторитетность
Firebase project и доставка токена остаются обязательной signed-device
проверкой; raw APNs token намеренно не подменяет FCM token.

## Dependency management gaps

| ID | Пробел | Риск |
| --- | --- | --- |
| DEP-001 | Нет зафиксированной upstream version/commit для vendored WebRTC | Нельзя воспроизводимо сопоставить binary с исходником/CVE advisory |
| DEP-002 | Native E2EE pipeline публикует staged Vendor artifact и hash manifest, но toolchain/container и независимое воспроизведение не зафиксированы | Локальная source→artifact цепочка проверяема, однако независимое происхождение и byte/ABI reproducibility ещё нельзя доказать |
| DEP-003 | Автоматический Rust dependency audit добавлен; Swift SBOM/license/CVE scan ещё отсутствует | Часть Swift supply-chain regressions всё ещё обнаруживается вручную |
| DEP-004 | E2EE и WebRTC закреплены checksum manifests, но не имеют внешней подписи/attestation и полного SBOM | Нельзя независимо доказать источник и состав shipped binaries |
| DEP-005 | Firebase dependency/config linked; environment authority и device delivery не квалифицированы | Ошибочный Firebase project может собрать app, но не доставить production push |
| DEP-006 | Release gate проверяет наличие и plist-валидность app/Firebase/WebRTC и всех bundled PrivacyInfo, но license coverage и App Store data-purpose mapping не автоматизированы | Legal/SBOM/data-declaration пробел остаётся, хотя прежний manifest-lint пробел закрыт |

## Не найдено

- CocoaPods;
- Carthage;
- remote SwiftPM packages other than the exact Firebase Apple SDK graph;
- npm/frontend runtime dependency;
- backend SDK generated client;
- crash reporting SDK;
- analytics SDK;
- remote feature-flag SDK.
