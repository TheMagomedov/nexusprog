# Nexus iOS baseline build report

Дата проверки: 2026-07-18 (Europe/Moscow)

## Область проверки

Проверка выполнена без изменений Swift/UI-кода, без установки приложения и без удаления или сброса данных Simulator. Единственное изменение в репозитории — этот отчёт. Build-артефакты и SwiftPM scratch-каталог вынесены в `/private/tmp`.

Baseline отражает состояние общей рабочей директории на момент запуска команд. Проверка не подтверждает signing/provisioning, запуск на физическом iPhone, сетевую интеграцию с production API или визуальное соответствие макетам.

## Toolchain и destination

- macOS 26.5
- Xcode 26.5 (build 17F42)
- Apple Swift 6.3.2 (`swiftlang-6.3.2.1.108`, `clang-2100.1.1.101`)
- Simulator: iPhone 17 Pro, iOS 26.5, UDID `295D3CD8-9D56-4AF2-B71A-F32BD9BC7A48` (уже был Booted)

Simulator использовался только как build destination. Команды install, launch, uninstall, erase и shutdown не выполнялись.

## Структура проекта

- Xcode project: `Nexus.xcodeproj`
- Standalone workspace: отсутствует. `Nexus.xcodeproj/project.xcworkspace` — внутренний workspace Xcode-проекта, поэтому baseline запускается через `-project Nexus.xcodeproj`.
- App target: `Nexus`
- Основная app scheme: `Nexus`
- Конфигурации: `Debug`, `Release`
- Локальный Swift package: `NexusNative` (`Package.swift` в корне проекта)

Доступные schemes:

- `Nexus`
- `NexusAppFeature`
- `NexusAuth`
- `NexusCalls`
- `NexusChatList`
- `NexusCommunities`
- `NexusCore`
- `NexusDesignSystem`
- `NexusDomain`
- `NexusE2EE`
- `NexusMessaging`
- `NexusNetworking`
- `NexusPersistence`
- `NexusProfile`
- `NexusSecurity`
- `NexusSettings`
- `NexusStories`

SwiftPM test targets:

- `NexusCoreTests`
- `NexusDomainTests`
- `NexusNetworkingTests`
- `NexusSecurityTests`
- `NexusPersistenceTests`
- `NexusAuthTests`
- `NexusChatListTests`
- `NexusMessagingTests`
- `NexusSettingsTests`
- `NexusCallsTests`
- `NexusE2EETests`
- `NexusCommunitiesTests`
- `NexusStoriesTests`
- `NexusProfileTests`
- `NexusAppFeatureTests`

## Команды и результаты

### Инвентаризация

```sh
xcodebuild -project Nexus.xcodeproj -list -json
xcodebuild -version
swift --version
sw_vers -productVersion
xcrun simctl list devices available
```

Результат: успешно; найден один app target, основная scheme `Nexus`, package schemes и уже запущенный iPhone 17 Pro Simulator.

### Debug build для iOS Simulator

```sh
xcodebuild \
  -project Nexus.xcodeproj \
  -scheme Nexus \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,id=295D3CD8-9D56-4AF2-B71A-F32BD9BC7A48' \
  -derivedDataPath /private/tmp/nexus-baseline-build \
  CODE_SIGNING_ALLOWED=NO \
  build
```

Результат: `** BUILD SUCCEEDED **`, exit code 0.

Для отдельной проверки diagnostics сборка повторена в чистом DerivedData-каталоге `/private/tmp/nexus-baseline-warnings`; результат также `** BUILD SUCCEEDED **`.

### SwiftPM tests

```sh
swift test --scratch-path /private/tmp/nexus-baseline-swiftpm
```

Результат: успешно, exit code 0.

- XCTest: 41 test, 0 failures.
- Swift Testing: 329 tests в 31 suite, 0 failures.
- Итого: 370 tests, 0 failures.

Отдельного Xcode test target в списке `Nexus.xcodeproj` нет; доступные package-тесты полностью запущены через `swift test`.

## Diagnostics

### Build warning

Один non-fatal warning от Xcode App Intents metadata processor:

```text
warning: Metadata extraction skipped. No AppIntents.framework dependency found.
```

Это не Swift compiler warning и не ошибка сборки. Если приложение намеренно не использует App Intents, warning информационный; если App Intents должны присутствовать, зависимость и target configuration нужно проверять отдельно.

### Errors

После запуска с нормальным доступом toolchain к системным cache/Simulator-сервисам ошибок сборки и тестов нет.

Первичные команды в ограниченном filesystem sandbox завершались environment-only diagnostics: отсутствовал доступ к CoreSimulatorService, Clang module cache и пользовательским SwiftPM cache-каталогам, из-за чего `xcodebuild -list` возвращал exit 74, а SwiftPM сообщал об invalid manifest/cache permission. Те же команды с разрешённым host-доступом успешно выполнились. Эти sandbox diagnostics не являются дефектами исходного кода или `Package.swift`.

## Итог

- Debug simulator build: PASS.
- SwiftPM test suite: PASS (370/370).
- Compile errors: 0.
- Test failures: 0.
- Product build warnings: 1 informational App Intents metadata warning.
- Исходники приложения, UI и данные Simulator: не изменены.
