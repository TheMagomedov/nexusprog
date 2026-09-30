# Nexus iOS — карта репозитория

Дата аудита: 2026-07-18. Актуализировано: 2026-08-11
Область: `nexus-chat-swift`
Режим: карта актуального native source/build boundary.

## Краткий вывод

Текущий release-eligible проект является нативным Swift-клиентом: приложение
собирается из одного Xcode app target и локального Swift package с 17 public
library products, 19 Swift source targets и 19 test targets. Основной UI
написан на SwiftUI, платформенные интеграции используют UIKit/AVFoundation/
CallKit/PushKit/WebRTC. В репозитории также лежат исходники Rust E2EE-ядра и
две локальные XCFramework-зависимости. Замороженный Flutter tree находится за
пределами этого release boundary и сохраняется только по migration/rollback
Gate G7.

## Верхнеуровневая структура

```text
nexus-chat-swift/
├── Nexus.xcodeproj/                 # Xcode app project и shared scheme
├── NexusApp/                        # @main, Info.plist, entitlements, privacy manifest, assets
├── Package.swift                    # 17 public libraries, 19 source + 19 test targets
├── Sources/                         # production Swift package sources
│   ├── NexusAppFeature/
│   ├── NexusAuth/
│   ├── NexusCalls/
│   ├── NexusChatList/
│   ├── NexusCommunities/
│   ├── NexusCore/
│   ├── NexusDesignSystem/
│   ├── NexusDomain/
│   ├── NexusE2EE/
│   ├── NexusLocalization/
│   ├── NexusMascot/
│   ├── NexusMessaging/
│   ├── NexusNetworking/
│   ├── NexusPersistence/
│   ├── NexusProfile/
│   ├── NexusRollout/                # release-inactive, not an app/product dependency
│   ├── NexusSecurity/
│   ├── NexusSettings/
│   └── NexusStories/
├── Tests/                           # Swift package unit/contract tests
├── Native/E2EE/nexus_e2ee_core_v2/ # Rust source, C header и iOS build script
├── Vendor/
│   ├── NexusE2EECore.xcframework
│   └── WebRTC.xcframework
├── Docs/                            # discovery, architecture, migration, security, quality, Figma
├── README.md
├── .build/                          # generated SwiftPM output; не источник
└── .swiftpm/                        # generated SwiftPM metadata; не источник
```

При построении карты исключены `.build`, `.swiftpm`, DerivedData, бинарные payload-файлы XCFramework и медиа-кэши.

## Метрики исходников

| Объект | Значение |
| --- | ---: |
| Swift source targets | 19 |
| Public Swift library products | 17 |
| Package source Swift files | 179 |
| Package source Swift lines | 130 919 |
| Swift package test targets | 19 |
| Test Swift files | 93 |
| Test Swift lines | 50 502 |
| Локальные binary targets | 2 |

File/line counts above are the 2026-08-11 result of
`find Sources -type f -name '*.swift'` and the same `find` rooted at `Tests`,
followed by a file count and `wc -l` sum. They include the internal
`NexusLocalization` and release-inactive `NexusRollout` package targets, and
exclude `NexusApp/`, generated `.build` output, resources and vendored binaries.

Количество Swift-файлов по модулю:

| Module | Files |
| --- | ---: |
| NexusAppFeature | 11 |
| NexusAuth | 7 |
| NexusCalls | 18 |
| NexusChatList | 9 |
| NexusCommunities | 5 |
| NexusCore | 5 |
| NexusDesignSystem | 14 |
| NexusDomain | 7 |
| NexusE2EE | 5 |
| NexusLocalization | 1 |
| NexusMascot | 16 |
| NexusMessaging | 32 |
| NexusNetworking | 8 |
| NexusPersistence | 2 |
| NexusProfile | 11 |
| NexusRollout | 6 |
| NexusSecurity | 5 |
| NexusSettings | 9 |
| NexusStories | 8 |

## Крупнейшие production-файлы

| Файл | Строк | Роль |
| --- | ---: | --- |
| `Sources/NexusMessaging/NexusConversationView.swift` | 13 241 | Экран чата, composer, recorders, media presentation и renderers |
| `Sources/NexusCommunities/NexusCommunitiesView.swift` | 5 967 | Контакты, группы, каналы и административные экраны |
| `Sources/NexusAppFeature/NexusAppCoordinator.swift` | 5 058 | Composition root, session/store lifecycle, cleanup, routing, calls и realtime ownership |
| `Sources/NexusPersistence/NexusDatabase.swift` | 4 530 | SQLite schema/migrations, account cleanup, realtime/outbox/restoration persistence |
| `Sources/NexusChatList/ChatListView.swift` | 3 364 | Список чатов, stories rail, filters/search и строки |
| `Sources/NexusMessaging/MessagingStore.swift` | 2 716 | Timeline/draft/send/outbox presentation state |
| `Sources/NexusProfile/NexusGifts.swift` | 2 489 | Gifts presentation/client boundary |
| `Sources/NexusProfile/ProfileSettingsViews.swift` | 2 322 | Набор экранов профиля и настроек |
| `Sources/NexusStories/NexusStoryViewer.swift` | 2 320 | Story viewer, navigation and presentation lifecycle |
| `Sources/NexusMessaging/LiveMessagingRemoteAPI.swift` | 2 129 | REST-контракты сообщений и медиа |

Размеры подтверждают модульное разделение на уровне package, но несколько feature-файлов остаются внутренними монолитами.

## Конфигурационные артефакты

Найдены:

- `Nexus.xcodeproj/project.pbxproj`;
- `Nexus.xcodeproj/xcshareddata/xcschemes/Nexus.xcscheme`;
- `Package.swift`;
- `NexusApp/Info.plist`;
- Debug/Release entitlements;
- `NexusApp/PrivacyInfo.xcprivacy`;
- `Nexus.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`
  with the exact Firebase Apple SDK graph;
- `Sources/NexusLocalization/Resources/Localizable.xcstrings` with the current
  80-key Auth RU/EN slice;
- workspace `.github/workflows/native-swift-ci.yml`;
- локальные asset catalogs;
- Rust `Cargo.toml` и `Cargo.lock`.

Не найдены:

- `.xcworkspace` отдельного dependency manager (кроме служебного project workspace);
- CocoaPods `Podfile`;
- Tuist/XcodeGen manifest;
- `.xcconfig`;
- SwiftLint/SwiftFormat configuration;
- Fastlane configuration;
- product-wide String Catalog coverage beyond the current 80-key Auth catalog
  (это coverage gap, а не отсутствие `.xcstrings`).

## Документация

Проект содержит discovery/migration/quality документы и ADR. Они остаются
hand-authored snapshots: current test totals и artifact evidence должны
сверяться с `Docs/Quality/NATIVE_BUILD_REPORT.md` и release verifier, а не
выводиться из исторических разделов.

## Граница репозитория

`nexus-chat-swift` является подпапкой workspace Git root
`/Users/amirmagomedov/Desktop/nexus-prog`. Поэтому cleanup, status и commit
операции должны оставаться path-scoped: соседний frozen Flutter tree и
workspace-level manifests имеют отдельные release/migration роли.

## Источники фактов

- `Package.swift`
- `Nexus.xcodeproj/project.pbxproj`
- `Nexus.xcodeproj/xcshareddata/xcschemes/Nexus.xcscheme`
- `NexusApp/`
- `Sources/`
- `Tests/`
- `Native/E2EE/nexus_e2ee_core_v2/`
- `Vendor/`
- `README.md`
