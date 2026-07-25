# Nexus E2EE core: iOS interop package

Source-only копия зафиксированного cross-platform core. Здесь нет Swift-кода,
готового XCFramework, private keys, provisioning profiles или runtime tokens.

| Поле | Значение |
|---|---|
| Backend protocol | `nexus-e2ee-v1` |
| Crate/version | `nexus_e2ee_core 0.2.0` |
| Native ABI | `2` |
| Algorithm | `vodozemac_olm_v1` |
| Minimum iOS | `13.0` |
| Public C symbols | `nexus_e2ee_call`, `nexus_e2ee_string_free` |

Состав:

- `INTEROP_VECTORS.json` — report commitment и список обязательных behavior tests;
- `native/nexus_e2ee_core_v2/interop_vectors/android_ios_v2.json` — полный
  Android ↔ iOS identity/ratchet/negative vector;
- `native/nexus_e2ee_core_v2/include/nexus_e2ee.h` — C ABI contract;
- Rust source, locked dependencies и воспроизводимый iOS build script.

Собирать только на доверенном Mac по `native/nexus_e2ee_core_v2/IOS_BUILD.md`.
Build script запускает locked Rust tests, проверяет device/simulator
архитектуры и exported symbols, атомарно создаёт XCFramework и формирует
`IOS_RELEASE_SHA256.txt`.

Storage key имеет длину 32 bytes, создаётся и хранится только в защищённом
хранилище конкретного устройства и не синхронизируется. Нельзя логировать ABI
request/response, key, account/session pickle, plaintext, ciphertext или report
opening.

Feature остаётся выключенной, пока на реальных Android и iPhone не пройдены оба
направления обмена, restart/offline retry того же ciphertext, multi-device,
tamper, identity change, replay, logout/delete crypto erase и selected-message
report disclosure. Plaintext fallback запрещён.
