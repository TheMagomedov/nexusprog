# Подписанный архив самостоятельного Nexus для iOS

Команды выполняются из корня репозитория на macOS. Проверенная сборка использовала Xcode 26.5 (17F42), готовые SwiftPM checkouts из `Package.resolved`, локальный профиль App Store `Nexus Chat` и сертификат Apple Distribution с доступным в Keychain ключом. Статический `NexusE2EECore.xcframework` должен соответствовать `Cargo.lock` выбранной ревизии. [Подготовка Rust-библиотеки](../../nexus-chat-swift/Native/E2EE/nexus_e2ee_core_v2/IOS_BUILD.md)

Задайте `NEXUS_PROFILE` как путь к установленному `.mobileprovision`, `NEXUS_SOURCE_PACKAGES` как абсолютный путь к подготовленному каталогу `SourcePackages`, `NEXUS_ARCHIVE` как новый локальный путь с расширением `.xcarchive`. Следующая команда выбирает установленную identity по SHA-1 открытого сертификата из `DeveloperCertificates` профиля. При неоднозначном выборе она завершится с ошибкой.

```sh
export NEXUS_PROFILE
NEXUS_SIGNING_ID=$(python3 - <<'PY'
import hashlib, os, plistlib, re, subprocess

profile = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", os.environ["NEXUS_PROFILE"]]))
valid = subprocess.check_output(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
installed = set(re.findall(r'^\s*\d+\) ([A-Fa-f0-9]{40})\s+"', valid, re.MULTILINE))
allowed = {hashlib.sha1(cert).hexdigest().upper() for cert in profile["DeveloperCertificates"]}
matched = allowed.intersection(fingerprint.upper() for fingerprint in installed)
if profile["Name"] != "Nexus Chat" or len(matched) != 1:
    raise SystemExit("Проверьте профиль и доступную signing identity")
print(matched.pop())
PY
) && xcodebuild -project nexus-chat-swift/Nexus.xcodeproj -scheme Nexus \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath .local/CombinedRelease -clonedSourcePackagesDirPath "$NEXUS_SOURCE_PACKAGES" \
  -disableAutomaticPackageResolution -skipPackageUpdates -jobs 2 COMPILER_INDEX_STORE_ENABLE=NO \
  DEVELOPMENT_TEAM=5X26MR9G79 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$NEXUS_SIGNING_ID" \
  'PROVISIONING_PROFILE_SPECIFIER=$(NEXUS_ARCHIVE_PROFILE_$(PRODUCT_NAME:identifier))' \
  'NEXUS_ARCHIVE_PROFILE_Nexus=Nexus Chat' -archivePath "$NEXUS_ARCHIVE" archive
```

`PRODUCT_NAME` задаёт профиль только для приложения `Nexus`. Для ресурсных пакетов SwiftPM выражение разворачивается в пустое значение. Версия и сборка поступают из `project.pbxproj`.

## Проверка готового архива

Для кандидата `1.1.0 (260)` запустите команду ниже из checkout с соответствующими ресурсами и `Cargo.lock`. Требуются Python 3.11+, инструменты Xcode и `openssl cms`. Проверка читает `.xcarchive` и печатает JSON с открытыми метаданными, количествами и SHA-256. В обеих копиях `Info.plist` версия и сборка должны совпасть с переданными значениями.

```sh
python3 nexus-migration/independent-app-archive/verify.py "$NEXUS_ARCHIVE" --version 1.1.0 --build 260
```

| Проверено 1 декабря 2026 года | Архив исходной ревизии `89597f2`, `1.0.249 (256)` |
| --- | --- |
| Подпись | `com.nexuscorp.chat`, Apple Distribution, Team `5X26MR9G79`, профиль `Nexus Chat`. Профиль и сертификат действительны до 4 июня 2027, 09:18 UTC. APNs `production`, `beta-reports-active=true`, отладка запрещена, одна группа Keychain для этого приложения. |
| Устройства и ссылки | iOS 17.0+, iPhone и iPad. Nexus и WebRTC собраны для iPhoneOS arm64. Схемы `nexus` и `nexuschat`. Universal Links подписаны для `app.nexus-corp.ru`, `nexus-corp.ru`, `www.nexus-corp.ru`. Расширений 0. |
| Ресурсы | 20 вариантов основной иконки и по 19 для каждой из 12 альтернатив, всего 248. Проверены размеры из исходных каталогов, включая iPad 152×152, 167×167 и 1024×1024 для магазина. В поставке 0 файлов шрифтов и 16 privacy manifests. |
| Код и символы | SHA-256 исполняемого Nexus `7c7b19e2b1e73d7d44de056ff6916a1036cf8ab526720352fc6588c68df35588`. dSYM приложения совпал по UUID и содержит `nexus_e2ee_call` и `nexus_e2ee_string_free`. В бинарнике есть маркер `curve25519-dalek-5.1.0`. Архив содержит dSYM только приложения. |
| Привязка к backend | Бинарник содержит адреса REST, WS и signaling из `AppEnvironment.production`, идентификатор `nexus-native-backend-delta/1` и оба заголовка контракта. Локальные журналы от 1 декабря для публичных readiness и config зафиксировали таймаут TLS. [Контракт backend](../NEXUS_BACKEND_HANDOFF_RU.md) |

Последняя сохранённая квитанция Xcode для `com.nexuscorp.chat` фиксирует отправку `1.1.0 (259)` 8 октября 2026 года в 16:33:12 UTC. Обработка Apple в этой квитанции ожидалась. `260` выбран как следующий локальный кандидат. Текущий максимум в App Store Connect и доступность для тестировщиков требуют отдельного подтверждения. Для архива `256` подтверждена локальная сборка. Сведений об отправке этой сборки и запуске на физическом iPhone нет. [История TestFlight](../../telegram-integration/TESTFLIGHT.md)
