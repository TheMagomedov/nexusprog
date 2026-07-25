# Nexus iOS — карта репозитория

Дата аудита: 2026-07-18  
Область: `nexus-chat-swift`  
Режим: read-only анализ исходников и конфигурации; Swift/UI в рамках аудита не менялись.

## Краткий вывод

Текущий проект уже является нативным Swift-клиентом, а не Flutter-проектом: приложение собирается из одного Xcode app target и локального Swift package с 16 библиотечными модулями. Основной UI написан на SwiftUI, платформенные интеграции используют UIKit/AVFoundation/CallKit/PushKit/WebRTC. В репозитории также лежат исходники Rust E2EE-ядра и две локальные XCFramework-зависимости.

## Верхнеуровневая структура

```text
nexus-chat-swift/
├── Nexus.xcodeproj/                 # Xcode app project и shared scheme
├── NexusApp/                        # @main, Info.plist, entitlements, privacy manifest, assets
├── Package.swift                    # 16 Swift library targets + 15 test targets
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
│   ├── NexusMessaging/
│   ├── NexusNetworking/
│   ├── NexusPersistence/
│   ├── NexusProfile/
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
| Production Swift modules | 16 |
| Production Swift files | 118 |
| Production Swift lines | 55 852 |
| Swift package test targets | 15 |
| Test Swift files | 30 |
| Test Swift lines | 14 563 |
| Локальные binary targets | 2 |

Количество Swift-файлов по модулю:

| Module | Files |
| --- | ---: |
| NexusAppFeature | 8 |
| NexusAuth | 6 |
| NexusCalls | 18 |
| NexusChatList | 8 |
| NexusCommunities | 4 |
| NexusCore | 5 |
| NexusDesignSystem | 9 |
| NexusDomain | 7 |
| NexusE2EE | 5 |
| NexusMessaging | 13 |
| NexusNetworking | 7 |
| NexusPersistence | 2 |
| NexusProfile | 7 |
| NexusSecurity | 4 |
| NexusSettings | 9 |
| NexusStories | 6 |

## Крупнейшие production-файлы

| Файл | Строк | Роль |
| --- | ---: | --- |
| `Sources/NexusMessaging/NexusConversationView.swift` | 4 771 | Экран чата, composer, media presentation и несколько renderers |
| `Sources/NexusCommunities/NexusCommunitiesView.swift` | 3 955 | Контакты, группы, каналы и административные экраны |
| `Sources/NexusAppFeature/NexusAppCoordinator.swift` | 1 845 | Composition root, store lifecycle, routing и realtime ownership |
| `Sources/NexusProfile/ProfileSettingsViews.swift` | 1 824 | Набор экранов профиля и настроек |
| `Sources/NexusCommunities/CommunitiesRemoteAPI.swift` | 1 669 | REST-контракты communities/contacts |
| `Sources/NexusMessaging/LiveMessagingRemoteAPI.swift` | 1 610 | REST-контракты сообщений и медиа |
| `Sources/NexusChatList/ChatListView.swift` | 1 487 | Список чатов, stories rail, filters/search и строки |
| `Sources/NexusCalls/NexusCallRuntime.swift` | 1 447 | PushKit/CallKit runtime и lifecycle |
| `Sources/NexusCalls/CallCoordinator.swift` | 1 324 | Call state machine/signaling orchestration |
| `Sources/NexusMessaging/MessagingStore.swift` | 1 320 | Timeline/draft/send state |

Размеры подтверждают модульное разделение на уровне package, но несколько feature-файлов остаются внутренними монолитами.

## Конфигурационные артефакты

Найдены:

- `Nexus.xcodeproj/project.pbxproj`;
- `Nexus.xcodeproj/xcshareddata/xcschemes/Nexus.xcscheme`;
- `Package.swift`;
- `NexusApp/Info.plist`;
- Debug/Release entitlements;
- `NexusApp/PrivacyInfo.xcprivacy`;
- локальные asset catalogs;
- Rust `Cargo.toml` и `Cargo.lock`.

Не найдены:

- `.xcworkspace` отдельного dependency manager (кроме служебного project workspace);
- CocoaPods `Podfile`;
- `Package.resolved`;
- Tuist/XcodeGen manifest;
- `.xcconfig`;
- SwiftLint/SwiftFormat configuration;
- CI workflow;
- Fastlane configuration;
- String Catalog (`.xcstrings`) или `.strings`/`.stringsdict`.

## Документация

Проект содержит прежние discovery/migration/quality документы и ADR. Их нельзя считать автоматически актуальными: например, `README.md` описывает five-tab shell, тогда как текущий код объявляет четыре основные вкладки — Contacts, Calls, Chats, Settings — и отдельную системную Search destination на iOS 18+.

## Граница репозитория

`nexus-chat-swift` не является самостоятельным Git root: ближайший root расположен выше, в домашнем дереве пользователя. Поэтому любые массовые `git status`, cleanup или branch-операции из этой папки могут затронуть несвязанные файлы. Для миграции нужен изолированный repository/worktree либо строго path-scoped Git workflow.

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

