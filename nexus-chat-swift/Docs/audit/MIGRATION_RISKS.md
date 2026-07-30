# Nexus iOS — риски миграции

Дата аудита: 2026-07-18. Актуализировано: 2026-07-26.
Контекст: постепенная миграция Nexus с legacy Flutter-клиента на текущие Swift vertical slices с сохранением пользователей, account state и backend compatibility.

## Главный вывод

Проект уже следует strangler-подходу и содержит compatibility boundaries, но production cutover нельзя выполнять как big-bang. Наиболее опасные зоны — Keychain/account migration, SQLite payload/schema evolution, calls/E2EE ownership, отсутствие remote rollback, неподтверждённые backend semantics и неполная визуальная/поведенческая parity.

## Risk matrix

| ID | Вероятность | Влияние | Риск | Триггер | Митигация/rollback gate |
| --- | --- | --- | --- | --- | --- |
| MR-001 | High | Critical | Git root выше project directory; branch/cleanup может затронуть домашнее дерево | Массовая Git-команда из `nexus-chat-swift` | Изолировать repo/worktree до rewrite; path-scoped diff; запрет destructive cleanup |
| MR-002 | Medium | Critical | Потеря/неверная привязка legacy credentials | Install-over, account switch, изменённые legacy keys | Allowlist-only migration, copy-before-delete, invalid-token fail-closed, multi-account fixtures, rollback copy |
| MR-003 | Medium | Critical | Keychain access group/signing mismatch делает сохранённые сессии недоступными | Новый team/profile/bundle/entitlements | Сохранить bundle/access-group continuity; signed install-over matrix; migration telemetry без секретов |
| MR-004 | Medium | Critical | SQLite schema/payload несовместимы после upgrade/downgrade | Schema >2, изменённый Codable payload, rollback binary | Versioned payload envelope, v1/v2 fixtures, forward-only migration policy, backup/rollback drill |
| MR-005 | Medium | High | Cached chats/messages расходятся с server после destructive mutations | Clear history/delete/leave offline/reconnect | Получить tombstone/cursor contract; transactionally purge by account/chat; reconciliation tests |
| MR-006 | High | Critical | Native slices включены локально без remote kill switch | Production-only regression после rollout | Signed remote manifest до cohort rollout; staged percentages; old route retained; kill-switch drill |
| MR-007 | Medium | Critical | Response/event от старого account применяется после switch | Long request, WS reconnect, call/media operation | Immutable expected-account guards everywhere; per-call owner; cancel tasks; race tests |
| MR-008 | Medium | High | Неполный backend realtime catalog приводит к пропуску неизвестной projection | Offline/reconnect/out-of-order/future scope вне опубликованного event contract | Сохранить durable cursor/receipts/pending-scope CAS и REST invalidation mode; неизвестные scopes не очищать; direct payload projection не включать до versioned backend catalog и signed matrix |
| MR-009 | Medium | Critical | E2EE migration делает ciphertext/state несовместимыми или теряет keys | Core/binary upgrade, device migration, rollback | Flags off; immutable vectors; key backup policy; crypto-erasure tests; independent review |
| MR-010 | Medium | Critical | Calls работают в Simulator, но ломаются в background/locked/network transition | Physical rollout | Signed Android↔iPhone matrix; backend record assertions; cohort flag; old path rollback |
| MR-011 | High | High | Vendored XCFramework не соответствует checked-in source/docs | Manual rebuild or binary replacement | Reproducible build, pinned toolchain/source revision, checksums/SBOM, symbol verification |
| MR-012 | High | High | Figma rewrite ухудшает рабочие backend flows/hit testing | Массовая замена views до parity/tests | Vertical slice flags, deterministic fixtures, screenshot diff, UI tap/swipe tests, preserve old screen |
| MR-013 | High | High | Визуальная копия скрывает отсутствующий backend | Feature exists in Figma but no verified endpoint | Protocol + unavailable production adapter + debug mock + feature flag + backend gap spec |
| MR-014 | Medium | High | Hardcoded strings/geometry ломают RU/EN/Dynamic Type/RTL | Pixel tuning against one screenshot | String Catalog, Figma tokens, accessibility sizes, locale/snapshot matrices |
| MR-015 | Medium | High | SwiftUI timeline деградирует на больших чатах | Large history, media progress, rapid updates | Performance corpus, diff-scoped updates, image downsampling; UICollectionView fallback behind flag |
| MR-016 | High | High | Foreground-only transfers теряются при background/restart | Large media, network switch | Не обещать durability; добавить server Range/ETag contract и unified scheduler перед enablement |
| MR-017 | Medium | High | App version/build continuity конфликтует с backend minimum build | New bundle/version line or rollback | Сохранить monotonic build strategy; staging health/auth smoke; server minimum-version contract |
| MR-018 | Medium | Critical | Push environment mismatch между APNs/Firebase/backend | Debug/Release/TestFlight transition | Environment-specific client config, backend identity confirmation, signed-device token lifecycle tests |
| MR-019 | Medium | High | Старый код удалён до полного parity/rollback proof | Cleanup after partial screen success | Removal checklist per slice: tests, data migration, parity, metrics, cohort, rollback verified |
| MR-020 | High | High | Документы inventory устаревают и дают ложную готовность | Parallel implementation without generated reports | Генерировать target/screen/feature status из manifests/tests; date/evidence on every report |

## Data preservation plan boundaries

### Credentials/accounts

- Никогда не удалять legacy credential до успешной проверки новой записи.
- Импортировать только документированный allowlist keys.
- Не переносить токен между account IDs по email/display name.
- На invalid/expired credential очищать только точный account scope.
- Не логировать token/challenge/full payload.

### SQLite

- Перед rollout сохранить migration fixtures для empty, v1 и v2 databases.
- Проверить chats/messages/drafts/processed events/entity versions по каждому account.
- Stable message identity должен оставаться client-derived и неизменяемым после ack.
- Любая новая payload schema требует version discriminator и backward decode policy.
- Downgrade старого binary после forward migration должен быть либо поддержан, либо явно заблокирован без потери данных.

### Media/E2EE files

- Account-owned paths должны очищаться только после authoritative account/deletion result.
- При замене медиа новый asset нельзя удалять/подменять до server acceptance.
- E2EE key deletion выполняется до удаления ciphertext только в подтверждённом deletion flow.
- Preview/temporary files не должны становиться источником authoritative state.

## Cutover gates per vertical slice

Каждый slice допускается в production только после:

1. Verified backend contract и sanitized fixtures.
2. Stable account/domain IDs и migration tests.
3. Old/new route coexistence без двойного владельца mutations/realtime.
4. Unit + UI regression + snapshot/parity result.
5. Accessibility и performance budgets.
6. Signed remote flag/kill switch.
7. Small cohort telemetry и privacy-safe error metrics.
8. Tested rollback без schema/data loss.
9. Documentation/status matrix update.

## Особые rollback ограничения

- Crypto protocol downgrade нельзя выполнять простым переключением UI flag после отправки несовместимого ciphertext.
- SQLite downgrade опасен после повышения `PRAGMA user_version`; старый binary должен fail closed, а не пересоздавать базу.
- CallKit/PushKit ownership должен оставаться один на процесс; два параллельных runtime нельзя держать ради A/B.
- Realtime direct projection нельзя запускать одновременно со старым authoritative owner без dedupe/version contract.
- Background transfer identifiers должны оставаться стабильными между app versions; переименование session теряет reconnect к system tasks.

## Решение по текущему состоянию

Разрешено продолжать modular vertical-slice implementation и локальную visual work. Production cohort/cutover остаётся заблокирован до закрытия P0/P1 из `CRITICAL_BUGS.md`, появления remote rollback и прохождения install-over/signed-device/backend qualification.
