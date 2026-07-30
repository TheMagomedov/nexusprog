# Nexus iOS — технический долг

Дата аудита: 2026-07-18. Актуализировано: 2026-07-26.
Приоритеты: P0 — немедленная security/data-loss угроза; P1 — release blocker; P2 — высокая стоимость/риск развития; P3 — плановое улучшение.

## Реестр

| ID | Приоритет | Долг | Подтверждение | Рекомендуемое действие |
| --- | --- | --- | --- | --- |
| TD-001 | P2 | Монолитный conversation UI | `NexusConversationView.swift` — 4 771 строк, объединяет timeline, composer, recorders, media presentation и renderers | Разделить по typed renderer registry, composer state machine и platform presentation adapters; сохранить один доменный timeline owner |
| TD-002 | P2 | Монолитный communities UI | `NexusCommunitiesView.swift` — 3 955 строк и много вложенных flows | Выделить routes/view states для contacts, detail, membership и administration без дробления domain ownership |
| TD-003 | P2 | Перегруженный app coordinator | `NexusAppCoordinator.swift` — 1 845 строк, владеет store caches, realtime, startup, calls и routing inputs | Вынести account session scope, route coordinator и lifecycle services; оставить composition root тонким |
| TD-004 | P2 | Крупные REST adapters | `CommunitiesRemoteAPI.swift` — 1 669 строк; `LiveMessagingRemoteAPI.swift` — 1 610 | Разбить по подтверждённым API capabilities/DTO families, не по отдельному endpoint-файлу |
| TD-005 | P1 | Локализация не ресурсная | Нет `.xcstrings`, `.strings`, `.stringsdict`; статический поиск обнаружил около 300 пользовательских строк в Swift | Создать RU/EN String Catalog, извлечь строки, plural/date formatting, добавить locale tests |
| TD-006 | P2 | CI покрывает native build/unit/security, но не весь quality контур | `.github/workflows/native-swift-ci.yml` запускает boundary/secret checks, Swift tests + Release build и Rust audit; snapshot/UI/performance/SBOM gates ещё отсутствуют | Добавить детерминированные snapshot/UI/performance jobs, SBOM и отчёты без ослабления текущего native verifier |
| TD-007 | P1 | Неполные UI/snapshot/visual regression suites | `NexusUITests` содержит первый deterministic chat-list smoke, но snapshot target и full-flow XCUI coverage отсутствуют | Расширить XCUI coverage и добавить per-component/screen snapshots |
| TD-008 | P2 | DesignSystem без test target | `Package.swift` не объявляет NexusDesignSystemTests | Добавить component snapshot/accessibility tests |
| TD-009 | P1 | Нет signed remote rollout/kill switch | `remoteKillSwitch` явно `.unavailable`; production использует bundled manifest | Ввести подписанный/versioned remote manifest с fail-closed cache, expiry и emergency disable |
| TD-010 | P2 | Только production environment | Base REST/realtime/call URLs задаются production environment; Staging/Demo build configurations нет | Создать typed environment configuration без secrets, Staging/Demo schemes и CI smoke |
| TD-011 | P1 | Неполная provenance vendored binaries | Release gate проверяет E2EE manifest и полный WebRTC tree; для WebRTC всё ещё неизвестны upstream revision, patch set, build recipe, SBOM и signature | Получить source/build authority, воспроизводимо пересобрать artifacts и добавить signed attestation/SBOM verification |
| TD-012 | P1 | E2EE build path устарел | Rust iOS build docs/script сохраняют Flutter-era layout и не выводят artifact в `Vendor/NexusE2EECore.xcframework` | Исправить deterministic build pipeline и сравнивать exported symbols/checksums в CI |
| TD-013 | P2 | Нет единой transfer subsystem | Ordinary document/media paths bounded, но foreground-only; общего upload/download scheduler/store нет | Ввести account-scoped transfer actor, background URLSession, dedupe, retry/resume после server contract |
| TD-014 | P1 | Client realtime durability реализована, backend catalog неполон | SQLite хранит cursor/receipts/pending scopes, CAS защищает reconciliation, replay reset сохраняет outbox/drafts; payload по-прежнему только invalidation hint | Получить полный versioned event/retention/session-revocation contract и выполнить signed offline/duplicate/out-of-order/reconnect matrix |
| TD-015 | P2 | Encoded BLOB evolution не формализована | Chats/messages payload хранятся BLOB; SQLite schema version 2 | Версионировать payload envelope, добавить forward/backward fixtures и install-over migration matrix |
| TD-016 | P2 | Частичная navigation state decomposition | Root routes типизированы, но крупные feature Views используют много локальных sheet/overlay state | Ввести feature route enums/coordinators там, где state пересекает lifecycle; не централизовать transient row state |
| TD-017 | P2 | Chat timeline performance не доказана | SwiftUI `ScrollView` + `LazyVStack`; отсутствуют trace/budget regression artifacts | Зафиксировать benchmark corpus; оставить SwiftUI при прохождении budget либо мигрировать hot path на UICollectionView |
| TD-018 | P2 | Документация расходится с кодом | README заявляет five-tab shell, код имеет четыре product tabs; build report одновременно содержит 260 и устаревшее число 235; deletion status в разделах отчёта расходится | Сделать generated inventory/versioned reports и обновлять их одним verification script |
| TD-019 | P1 | Firebase client подключён, production delivery не квалифицирована | Xcode target связывает Firebase Core/Messaging `12.14.0` и exact client plist; project authority, APNs linkage и signed-device delivery evidence отсутствуют | Подтвердить environment owner, ограничение client API key и end-to-end registration/delivery/tap на подписанном устройстве |
| TD-020 | P2 | Нет полного release observability | Crash reporting/analytics/performance SDK и privacy-safe diagnostic pipeline не найдены | Определить privacy-safe metrics/crash strategy и redaction contract до rollout |
| TD-021 | P2 | Platform test coverage не соответствует capabilities | CallKit/PushKit/camera/background modes есть, automated suite в основном package-level | Добавить signed-device lab matrix, interruption/network/account-switch scenarios и evidence retention |
| TD-022 | P2 | Нет автоматической license/privacy проверки | Vendor license coverage и `PrivacyInfo.xcprivacy` проверяются вручную | CI-check licenses, framework privacy manifests и App Store data declarations |

## Дополнительные наблюдения

- В targeted scan production sources не обнаружены `fatalError`, `preconditionFailure`, `assertionFailure`, synchronous semaphore/group waits.
- Единственный принудительный cast в UI — `AVCaptureVideoPreviewLayer` из UIView с переопределённым `layerClass`; это локальный platform pattern, а не подтверждённый crash defect.
- File `Data(contentsOf:)` используется внутри actor-isolated file repositories/journal/state stores, не напрямую в SwiftUI `body`. Это снижает UI coupling, но не заменяет Instruments/File Activity проверку больших файлов.
- `@unchecked Sendable` сосредоточен вокруг platform delegates, WebRTC, URLSession download delegates и SQLite handle. Каждый такой wrapper требует documented synchronization invariant и race tests.

## Порядок погашения

1. Закрыть P0/P1 security, push, remote rollback и release automation.
2. Зафиксировать backend realtime/transfer contracts.
3. Добавить UI/snapshot/visual/performance gates до массового Figma rewrite.
4. Разделять монолиты вертикальными срезами при сохранении stable IDs, account ownership и rollback.
5. Только после parity/tests удалять старые presentation paths.
