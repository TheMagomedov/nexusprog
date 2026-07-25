# Nexus E2EE core for native iOS

Эта папка — source-only копия актуального `nexus_e2ee_core_v2`. Она не содержит готового бинарника, приватных ключей или provisioning данных.

Protocol/API:

- backend protocol: `nexus-e2ee-v1`;
- native core: `nexus_e2ee_core 0.2.0`;
- ABI version: `2`;
- algorithm: `vodozemac_olm_v1`;
- public C symbols: `nexus_e2ee_call`, `nexus_e2ee_string_free`.

Собирать на доверенном Mac:

```bash
cargo test --manifest-path native/nexus_e2ee_core_v2/Cargo.toml --locked
cargo audit --file native/nexus_e2ee_core_v2/Cargo.lock
bash native/nexus_e2ee_core_v2/scripts/build_ios_xcframework.sh
```

Скрипт создаёт device arm64 и simulator arm64/x86_64 slices. Подробности — `native/nexus_e2ee_core_v2/IOS_BUILD.md`.

C ABI принимает через `nexus_e2ee_call` JSON UTF-8 bytes и отдельный 32-byte storage key; ответ освобождается только `nexus_e2ee_string_free`. Storage key должен храниться в защищённом хранилище устройства и не синхронизироваться между устройствами. Нельзя логировать request, response, key, pickle, plaintext, ciphertext или report opening.

`INTEROP_VECTORS.json` обязателен для cross-platform тестов. Feature нельзя включать только по факту успешной сборки XCFramework: сначала пройти Android↔real iPhone send/receive, restart/offline, multi-device, tamper, identity change, replay, logout wipe и selected-message report disclosure.

Текущий closed-chat backend contract описан в `../../README_RU.md`; старые документы с названием `secret` не должны переопределять актуальный `type=closed`.
