# Nexus iOS — критические дефекты и release blockers

Дата аудита: 2026-07-18. Актуализировано: 2026-07-26.

## Интерпретация

Этот документ перечисляет подтверждённые открытые блокеры текущего Swift-клиента. Некоторые являются отсутствующим внешним контрактом или qualification evidence, а не crash в исходниках. Read-only аудит не воспроизводил новый P0 crash и не выполнял live destructive operations.

## Открытые блокеры

| ID | Severity | Состояние | Подтверждённая проблема | Пользовательский/релизный эффект | Условие закрытия |
| --- | --- | --- | --- | --- | --- |
| CB-001 | P0 Security | LOCAL COPY REMOVED / EXTERNAL ROTATION OPEN | Игнорируемая локальная `.p8` копия удалена 2026-07-26 без чтения содержимого; native CI теперь блокирует tracked private-key material. Backup/artifact/history copies и Apple-side revocation не подтверждены | Возможна компрометация push identity; локальное удаление и сборка не нейтрализуют уже раскрытый ключ | Rotation/revocation через incident process, сканирование копий/history/artifacts и подтверждение environment owner |
| CB-002 | P1 Push | INTEGRATED / DEVICE EVIDENCE OPEN | Firebase Messaging SDK `12.14.0`, exact client config и production FCM branch подключены в native app target; authority проекта, APNs linkage и доставка ещё не подтверждены signed-device тестом | Симуляторная сборка доказывает client integration, но не production token/delivery/tap lifecycle | Matching backend project/APNs config и signed-device end-to-end registration/delivery/tap test |
| CB-003 | P1 Rollout | OPEN | Signed remote feature flags/kill switches отсутствуют, production routes управляются bundled manifest | Нельзя оперативно отключить дефектный native slice без новой версии приложения | Signed/versioned remote manifest, expiry/cache/fallback, emergency rollback drills |
| CB-004 | P1 Crypto | FAIL_CLOSED | E2EE code/core присутствуют, но server capability/production activation выключены и cross-platform review не завершён | Нельзя заявлять production E2EE/secret-chat parity | Provenance, independent security review, authoritative capability, Android↔iPhone vectors/device tests |
| CB-005 | P1 Calls | NOT QUALIFIED | 1:1 CallKit/PushKit/WebRTC runtime реализован, но signed physical Android↔iPhone matrix не завершена | Answer/ICE/background/timeout/network recovery нельзя считать production-correct на устройстве | Полная audio/video/reject/cancel/timeout/locked/background/duplicate/expiry/network-change matrix с backend record evidence |
| CB-006 | P1 Account isolation | OPEN | Long-lived call REST boundary не имеет immutable per-call account ownership для authenticated routes | Account switch race способен направить authenticated call operation через неверный account context | Версионированный contract owner field, сохранение unauthenticated delivery-secret semantics, race tests |
| CB-007 | P1 Realtime/data consistency | CLIENT BOUNDARY IMPLEMENTED / BACKEND CATALOG OPEN | Client сохраняет cursor, receipts и pending REST scopes в SQLite, применяет cursor CAS, безопасный replay reset и ACK только после durable commit; WebSocket payload остаётся invalidation hint | Поддержанные события переживают reconnect без доверия payload, но полнота server event/version/retention/session-revocation catalog ещё не доказана | Authoritative backend catalog/retention schema и signed offline/duplicate/out-of-order/reconnect integration matrix |
| CB-008 | P1 Data deletion | OPEN | После успешного `history/me`/`history/all` не определены cache/tombstone/cursor invalidation semantics | Старая локальная timeline может появиться снова или считаться окончательно удалённой без доказательства | Authoritative server result + local purge/version rules + install-over/offline tests |
| CB-009 | P1 Account deletion | NOT QUALIFIED | Two-step request/confirm и cleanup journal реализованы, но signed-device end-to-end cleanup evidence открыта | Нельзя подтвердить полное удаление session/push/E2EE/local account state на реальном устройстве | Expiry/resend/attempt/rate/race tests и server evidence revocation/anonymization/retention |
| CB-010 | P1 Structured messaging | FAIL_CLOSED | Contact/location/poll/checklist отправка не имеет authoritative typed DTO/error/idempotency contract | Cards доступны только receive-only; production action нельзя безопасно включить | Sanitized fixtures, exact request/response/errors, idempotency tests, then client adapter/UI enablement |
| CB-011 | P1 Transfers | OPEN capability gap | Нет background/resumable unified transfer; Range/ETag/partial semantics не подтверждены | Большие uploads/downloads не гарантированно переживают background/restart/network change | Backend renewal/range/version contract + background URLSession scheduler + restart tests |
| CB-012 | P1 Distribution | NOT VERIFIED | Signed physical-device install, archive/TestFlight, entitlements и install-over/rollback gates не завершены | Simulator/unsigned build не является production release evidence | Signed archive/TestFlight/device matrix, entitlement validation, install-over and rollback results |
| CB-013 | P1 Quality/parity | OPEN | Нет UI/snapshot/performance/accessibility CI и полного Figma reference/actual/diff результата | Регрессии чатов, hit testing, layout и accessibility не блокируют merge/release автоматически | Deterministic UI suites, snapshot/parity pipeline, performance budgets, accessibility audit |
| CB-014 | P1 Privacy/legal | REVIEW REQUIRED | `PrivacyInfo.xcprivacy` существует, но legal/backend validation retention/purpose/App Store label не завершена | Возможна неверная privacy declaration или неполное покрытие dependency data use | Approved privacy inventory, dependency manifests, App Store label/legal sign-off |

## Не считать подтверждёнными дефектами

- Sandbox failure текущего `xcodebuild -list` вызван запретом записи в user module cache и недоступным CoreSimulatorService; он не доказывает ошибку проекта.
- Отсутствие одного Figma parity result не доказывает runtime crash, но блокирует заявление «1:1».
- Наличие `@unchecked Sendable` само по себе не доказывает race; требуется review инвариантов и stress testing.

## Regression gates перед release

Минимум должны блокировать release:

1. Fresh launch: ни одна swipe action panel не открыта; tap каждой строки открывает правильный stable chat ID.
2. Auth code flow: переход на confirmation, cooldown/resend, success, duplicate account и rate-limit cases.
3. Account switch во время REST/WebSocket/call/media operations.
4. Offline → reconnect с duplicate/out-of-order events.
5. Install-over с legacy Keychain и SQLite schema v1/v2.
6. Android↔physical iPhone call matrix.
7. Push registration/delivery/tap routing на signed build.
8. Account deletion cleanup и recovery journal.
9. No-secrets scan и binary provenance validation.
