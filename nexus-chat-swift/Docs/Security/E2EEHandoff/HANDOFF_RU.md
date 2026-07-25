# Nexus Chat: handoff E2EE для iOS

Версия пакета: `0.2.0-rc1`. Протокол: `nexus-e2ee-v1`. Нативное ABI: `2` (`vodozemac_olm_v1`). Минимальная версия iOS: `13.0`.

Этот пакет нужен отдельному iOS-разработчику для переноса уже реализованного E2EE из актуального Android/Flutter-клиента, сборки той же Rust-библиотеки на Mac и доказуемой проверки совместимости. Пакет не включает секреты, `.env`, Firebase/APNs-ключи, provisioning profiles, сертификаты, keystore, готовые `.so`, `.a`, `.xcframework`, IPA/APK или другие build outputs.

## Текущее безопасное состояние

- Production API: `https://api.nexus-corp.ru/api`.
- WebSocket: `wss://api.nexus-corp.ru/ws/`.
- Использовать raw IP вместо домена запрещено: это ломает TLS/маршрутизацию и создаёт риск обхода правильной конфигурации.
- `GET /public/capabilities` сейчас является источником истины. Пока `secretChats.enabled=false`, клиент обязан показывать E2EE как недоступное и не должен обходить gate.
- В клиенте `SecretChatPipeline.clientBuildReady=false`. Значение нельзя менять только потому, что XCFramework собрался или CocoaPods завершился без ошибки.
- E2EE предназначено только для платного secret-чата один-на-один. Подписка проверяется при создании secret-чата. Историю и локальные ключи нельзя удалять только из-за окончания подписки.
- Сервер хранит только публичные device bundles, opaque ciphertext envelopes и integrity metadata. Приватные ключи, session keys, plaintext и report opening сервер не получает до добровольной жалобы на выбранные сообщения.

## Что копировать и что не перезаписывать

1. Распаковать ZIP в отдельную папку и проверить соседний файл `.sha256`.
2. Сверить содержимое с `PACKAGE-CONTENTS.sha256` и `PACKAGE_MANIFEST.json`.
3. Скопировать каталог `native/nexus_e2ee_core_v2` целиком в корень Flutter-проекта. Не использовать старый `v1`, чужой бинарник или незалоченные зависимости.
4. Скопировать E2EE Dart-модули из `lib/services` и аккуратно слить их с актуальной iOS-веткой. Не заменять целиком расходящиеся `auth_service.dart`, `secure_storage_service.dart` или `chat_screen.dart`: точки интеграции перечислены ниже.
5. В собственном `ios/Podfile` слить только:
   - `platform :ios, '13.0'`;
   - `pod 'NexusE2EECore', :path => '.'` внутри `target 'Runner' do` до `flutter_install_all_ios_pods`;
   - deployment target `13.0` в `post_install`.
6. Положить `ios/NexusE2EECore.podspec` в iOS-папку. Он удерживает два C ABI symbol через linker flags.
7. Не заменять существующие Bundle ID, Team, Signing, entitlements, Firebase или APNs-настройки шаблонными файлами из другого проекта.

## Firebase и APNs

Если Firebase/APNs у iOS-разработчика уже настроены и входящий звонок/уведомление приходит, ничего переустанавливать не нужно. Оставить его действующие:

- `GoogleService-Info.plist`;
- Push Notifications capability;
- Background Modes → Remote notifications;
- `aps-environment` entitlement;
- APNs Auth Key (`.p8`), сертификаты и provisioning profiles.

Пакет намеренно не содержит эти файлы. Их нельзя пересылать обратно, добавлять в ZIP, логировать или коммитить. Для E2EE push должен быть только сигналом пробуждения: без plaintext, chat id, message id и sender id. После `e2ee_wake` клиент делает авторизованный fetch.

## Требования к Mac

- macOS с актуальным Xcode и Command Line Tools;
- stable Rust `1.88` или новее через `rustup`;
- CocoaPods;
- Flutter/Dart, совместимый с Dart `^3.11.4`;
- зависимости Flutter не ниже референсных: `ffi ^2.2.0`, `flutter_secure_storage ^9.2.2`, `dio ^5.4.0`, `crypto ^3.0.6`, `path_provider ^2.1.2`, `shared_preferences ^2.2.2`;
- `cargo-audit` для проверки `Cargo.lock`.

## Воспроизводимая сборка XCFramework

Работать только из проверенного source package:

```bash
cd nexus_chat
rustc --version
cargo --version
cargo test --manifest-path native/nexus_e2ee_core_v2/Cargo.toml --locked
cargo audit --file native/nexus_e2ee_core_v2/Cargo.lock
bash native/nexus_e2ee_core_v2/scripts/build_ios_xcframework.sh
```

Скрипт собирает:

- arm64 iPhone/iPad device (`aarch64-apple-ios`);
- arm64 Apple Silicon simulator (`aarch64-apple-ios-sim`);
- x86_64 Intel simulator (`x86_64-apple-ios`);
- итоговый `ios/NexusE2EECore.xcframework`.

Проверить slices и symbols:

```bash
find ios/NexusE2EECore.xcframework -name libnexus_e2ee_core.a -print -exec lipo -info {} \;
cd ios
pod install --repo-update
cd ..
flutter clean
flutter pub get
flutter build ios --release --no-codesign
nm -gU build/ios/iphoneos/Runner.app/Runner | grep -E '_nexus_e2ee_(call|string_free)$'
```

Ожидаются ровно два публичных C ABI entrypoint:

- `nexus_e2ee_call`;
- `nexus_e2ee_string_free`.

Перед передачей результата записать SHA-256 исходного ZIP, собранного XCFramework (удобно упаковать его отдельно через `ditto -c -k --sequesterRsrc --keepParent`) и финального iOS build. Готовый XCFramework не добавлять обратно в source handoff.

## Контракт native core

- Crate: `nexus_e2ee_core 0.2.0`.
- `api_version=2`, `algorithm=vodozemac_olm_v1`, `vodozemac=0.10.0`.
- Каждый вызов получает JSON UTF-8 и отдельный 32-byte storage key.
- Максимальный JSON request: 2 MiB; plaintext envelope: 128 KiB; local verified cache record: 512 KiB; максимум 100 one-time keys.
- Поддерживаемые операции: `version`, `create_account`, `export_unpublished_keys`, `mark_keys_published`, `verify_key_object`, `outbound_encrypt`, `inbound_decrypt`, `session_encrypt`, `session_decrypt`, `seal_local_cache`, `open_local_cache`, `verify_disclosure`.
- Ответ имеет форму `{"ok":true,"result":{...}}` либо `{"ok":false,"error":{"code":"..."}}`.
- Pickles и local cache шифруются storage key. Storage key хранится в iOS Keychain с `first_unlock_this_device` и не должен мигрировать на другое устройство.
- Запросы, ответы, pickle, storage key, plaintext, report opening и полный exception нельзя печатать в логи.

## API-протокол

Все пути ниже относительны к `https://api.nexus-corp.ru/api` и используют обычный Nexus Bearer access token текущей session. Токен никогда не передаётся в URL.

| Назначение | Метод и путь |
|---|---|
| Capabilities/gate | `GET /public/capabilities` |
| Создать платный 1:1 secret chat | `POST /chats/` с `type=secret` и `participant_ids=[peer_uuid]` |
| Опубликовать текущий signed device bundle | `PUT /prekeys/devices/current/bundle` |
| Получить текущий device | `GET /prekeys/devices/current` |
| Явно tombstone/reset текущего device | `DELETE /prekeys/devices/current` |
| Активные devices участников | `GET /prekeys/chats/{chat_id}/devices` |
| Историческая identity для старого envelope | `GET /prekeys/chats/{chat_id}/devices/{device_id}` |
| Атомарно claim OTK других devices | `POST /prekeys/chats/{chat_id}/bundles/claim` |
| Отправить exact fanout | `POST /e2ee/messages` |
| Получить envelopes текущего device | `GET /e2ee/messages?chat_id={id}&limit=100&before={message_id}` |
| Получить один envelope | `GET /e2ee/messages/{message_id}` |
| Жалоба с выбранным disclosure | `POST /chats/{chat_id}/report` |

Критичные правила:

- Device bundle использует `protocol=nexus-e2ee-v1`; registration id `1..16380`; максимум 100 OTK за upload и 10 активных devices на пользователя.
- Тихая смена identity на том же server device запрещена (`409`). Reset выполняется только явным действием пользователя; сервер tombstone-ит старую identity и сохраняет её для проверки истории/жалоб.
- Fanout содержит ровно по одному envelope для каждого активного device обоих участников, включая device отправителя. Неточный, дублированный или неполный набор отклоняется.
- `sealed_payload` — base64, максимум 128 KiB decoded на envelope; максимум 32 envelopes/2 MiB decoded fanout.
- `content_commitment` — canonical padded Base64 ровно 32 bytes. `ciphertext_hash` — lowercase SHA-256 decoded ciphertext.
- `client_temp_id` обеспечивает idempotency. Повтор с другим fanout обязан вернуть conflict, а retry использует сохранённый ciphertext-only outbox, не новый ratchet step.
- `e2ee_envelope_available` из WebSocket — только повод fetch/verify. Push `e2ee_wake` не несёт message metadata.
- Для secret chat запрещён fallback на обычный `/messages` даже при ошибке crypto/network.

Минимальные формы запросов (UUID и crypto values заменены placeholders, это не рабочие секреты):

```json
{
  "protocol": "nexus-e2ee-v1",
  "registration_id": 1234,
  "curve25519_identity_key": "base64-public-key",
  "ed25519_identity_key": "base64-public-key",
  "signed_prekey_id": 1,
  "signed_prekey": "base64-public-key",
  "signed_prekey_signature": "base64-signature",
  "one_time_prekeys": [
    {"key_id": 2, "public_key": "base64-public-key", "signature": "base64-signature"}
  ]
}
```

```json
{
  "chat_id": "chat-uuid",
  "client_temp_id": "stable-random-id",
  "envelopes": [
    {
      "recipient_device_id": "device-uuid",
      "envelope_type": "prekey",
      "sealed_payload": "base64-ciphertext",
      "content_commitment": "canonical-padded-base64-32-bytes"
    }
  ],
  "ttl_seconds": null
}
```

Для verified report `disclosed_messages` строится только из уже проверенного local record:

```json
{
  "reported_user_id": "reported-user-uuid",
  "reason": "user-selected reason",
  "message_ids": ["message-uuid"],
  "disclosed_messages": [
    {
      "message_id": "message-uuid",
      "sender_id": "reported-user-uuid",
      "server_envelope_id": "server-envelope-uuid",
      "recipient_device_id": "reporter-device-uuid",
      "ciphertext_hash": "lowercase-sha256-hex",
      "content_commitment": "canonical-padded-base64-32-bytes",
      "chat_id": "chat-uuid",
      "envelope_id": "original-client-temp-id",
      "sender_device_id": "sender-device-uuid",
      "envelope_type": "message",
      "body_b64": "canonical-padded-base64-verified-plaintext",
      "report_opening_b64": "canonical-padded-base64-32-bytes"
    }
  ]
}
```

Нельзя собирать disclosure из UI text или повторно сериализованного сообщения: только exact `body_b64`, opening и metadata, полученные после native verification.

## Обязательный порядок receive gate

До показа или сохранения plaintext выполнить строго по порядку:

1. Проверить Ed25519 signature signed key/OTK.
2. Сравнить Curve25519+Ed25519 identity с локальным TOFU pin. Любое изменение — fail closed.
3. Проверить server device ownership и при необходимости получить tombstoned identity через historical endpoint.
4. Проверить SHA-256 decoded ciphertext.
5. Расшифровать Rust core.
6. Сравнить все inner/outer metadata: chat, sender user/device, recipient device, client temp id и envelope type.
7. Проверить `content_commitment` и только затем построить report disclosure.
8. Stage encrypted verified cache.
9. Надёжно записать advanced account/session pickle.
10. Commit processed cursor и только после этого отдать plaintext UI.

Если любой шаг не прошёл, нельзя отображать plaintext, двигать cursor/ratchet, записывать verified cache или повторять сообщение через обычный API.

## Точки интеграции в расходящейся iOS-ветке

- FFI на iOS открывается через `DynamicLibrary.process()`, поэтому symbols должны остаться в Runner.
- Включить `SecretChatPipeline` только для `chat.type == secret`; send/fetch обычного чата не менять.
- WebSocket event `e2ee_envelope_available` вызывает `fetchVerifiedMessage`/`fetchVerifiedMessages`, но не показывает server payload напрямую.
- Хранить account/session pickles и peer identity pins через `E2eeSecureStateStore`; Keychain option — `first_unlock_this_device`.
- Verified plaintext cache остаётся зашифрованным. Outbox содержит только ciphertext fanout.
- При logout, удалении сохранённого аккаунта и delete-account сначала удалить Keychain storage key (`wipeLocalE2eeUser`/`deleteLocalUserState`), затем файловые remnants. После crash между шагами remnants должны быть криптографически недоступны.
- На смену identity не показывать сообщение и не делать auto-trust. Нужен отдельный пользовательский warning/reset flow.
- Жалоба отправляет только явно выбранные пользователем сообщения и только после локальной cryptographic verification.

## Cross-platform test vector

Machine-readable данные лежат в `INTEROP_VECTORS.json`. Главный commitment vector:

- plaintext UTF-8: `{"attachments":[],"text":"test"}`;
- opening: bytes `00..1f`;
- ожидаемый canonical commitment: `6yFduTnksW+q/RvSLdJG2qbn7kRXJrUl5J3vCv7YfnE=`.

Изменение хотя бы одного byte plaintext/opening либо одного metadata field обязано дать reject. Ciphertext vector не фиксирован, потому что создание account, OTK и nonce использует CSPRNG; двусторонний deterministic assertion выполняется тестом поведения Rust core.

## Обязательная матрица Android ↔ iOS

Флаг нельзя включать, пока все пункты не пройдены на реальном Android и реальном iPhone (simulator допустим только как дополнительная проверка).

1. **Build/ABI:** `cargo test --locked`, `cargo audit`, три XCFramework slices, оба symbols в Runner, release build без crash.
2. **Android → iOS:** новый secret chat, publish/claim bundles, первое prekey message, подтверждённый plaintext только после receive gate.
3. **iOS → Android:** ответ через ratcheted normal message; Unicode/emoji и пустые/граничные payloads.
4. **Restart/offline:** kill process до/после persistence, повторный запуск, offline queue/retry тем же `client_temp_id`; ни duplicate, ни rollback, ни потеря ratchet.
5. **Multi-device fanout:** exact envelope каждому активному device, включая sender device; missing/duplicate device отклоняется.
6. **Tamper:** изменённые ciphertext, hash, signed key, inner/outer metadata, commitment, opening, replay и wrong storage key дают fail closed без plaintext/cache/cursor advance.
7. **Identity change:** подмена identity того же device блокируется; явный reset создаёт новый device; старая переписка проверяется через historical identity и не становится auto-trusted.
8. **Report:** пользователь выбирает только сообщения нарушителя; server response имеет `plaintext_verified=true` и `verification_level=server_envelope_content_commitment_verified`; forged body/opening/metadata отвергаются; невыбранная переписка не раскрывается.
9. **Logout/account removal/delete-account:** Keychain E2EE key удалён; после cold restart старые pickle/cache не расшифровываются; server session/device корректно revoked/tombstoned.
10. **Subscription:** без Plus создание secret chat получает `403 subscription_required`; с Plus создаётся; окончание подписки не стирает историю/keys и не превращает secret chat в plaintext.
11. **Push/background:** существующий Firebase/APNs продолжает работать; notification generic; после wake выполняется fetch+verify; plaintext не попадает в payload/logs.
12. **No fallback/logging:** crypto/API error не отправляет plaintext через `/messages`; diagnostic logs не содержат token, key, pickle, ciphertext URL, plaintext или report opening.

Для каждого пункта сохранить: модель/OS устройств, Flutter/Xcode/Rust versions, commit/source package SHA-256, Android `.so` hashes, XCFramework SHA-256, результат и redacted evidence. Тестовые access tokens в отчёт не вставлять.

## Условие включения flags

Только после подписанного отчёта о прохождении всей матрицы:

1. В обоих проверенных Android/iOS client builds из одного protocol source выставить `SecretChatPipeline.clientBuildReady=true`.
2. Передать владельцу backend hashes и test report. Только владелец production включает `SECRET_CHATS_ENABLED=true` и проверяет `GET /public/capabilities`.
3. Сначала ограниченный staged rollout, затем monitoring ошибок `identity_changed`, `envelope_mismatch`, `ciphertext_hash_mismatch`, `decrypt_failed` без sensitive payloads.

iOS-разработчик не должен самостоятельно менять backend flag, production compose или включать E2EE в одной платформе раньше другой.

## Что вернуть владельцу проекта

- отдельный XCFramework archive и его SHA-256;
- Xcode/Rust/Flutter/CocoaPods versions;
- вывод проверки slices/symbols без секретов;
- заполненную Android↔iOS test matrix;
- список сделанных merge points;
- подтверждение, что существующие Firebase/APNs настройки сохранены;
- подтверждение, что `.env`, `.p8`, `.mobileprovision`, certificate/private key, Google plist и tokens не попали в артефакты/логи.
