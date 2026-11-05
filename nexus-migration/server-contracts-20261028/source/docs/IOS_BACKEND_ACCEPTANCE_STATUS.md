# iOS backend acceptance status

Историческая матрица: **2026-08-12**. Результаты изменения исходников по ТЗ v2
от **2026-10-23** находятся в
[IOS_TZ_V2_IMPLEMENTATION_STATUS.md](IOS_TZ_V2_IMPLEMENTATION_STATUS.md).
Исторические строки ниже не повышаются автоматически до полной приёмки.

Статусы:

- `VERIFIED_SOURCE` — факт подтверждён текущим локальным кодом/контрактом; это не означает deploy.
- `IMPLEMENTED_NOT_DEPLOYED` — реализация и focused tests присутствуют, но нет подписанного staging/production run record.
- `OPEN` — требование отсутствует или покрыто только частично.
- `BLOCKED` — без внешней инфраструктуры, Apple credentials, Mac/iPhone или независимой приёмки закрыть нельзя.

## Provenance

| Поле | Значение |
|---|---|
| Contract ID | `nexus-native-backend-delta/1` |
| Contract version | `1` |
| WS protocol/catalog | `2` / `catalog-v1` |
| Local migration head | `0070_sync_snapshots`; не применён к рабочей БД |
| `0045_chat_join_requests` | файл и revision присутствуют |
| Backend repository URL | `OPEN`: в локальном snapshot нет подтверждаемой git-метаинформации |
| Branch/commit | `OPEN`: не выдумывать |
| OCI image digest | `OPEN`: подтверждённый digest отсутствует |
| Staging environment ID/URL | `OPEN`: подписанная запись отсутствует |
| iOS project/build | `BLOCKED`: handoff не является Xcode-проектом; Windows не подтверждает iOS build |

## Матрица

| Блок | Статус | Source evidence | Что ещё требуется |
|---|---|---|---|
| Contract identity, response headers, OpenAPI extensions | `VERIFIED_SOURCE` | `app/contract_identity.py`, `app/main.py`, `tests/test_contract_identity.py` | Проверить те же значения на staging image/digest |
| Migration chain 0001..0068 | `IMPLEMENTED_NOT_DEPLOYED` | `alembic/versions`, `alembic heads`; `0068_native_refresh_replay.py` существует | Fresh DB, production-like restore, repeat run, failed-migration rollback, drift и backup-restore run records (`BE-MIG-001`) |
| Schema mismatch readiness 503 | `IMPLEMENTED_NOT_DEPLOYED` | `app/services/schema_readiness.py`, `app/main.py`, `tests/test_schema_readiness.py` | Staging image/schema mismatch drill |
| Auth verify/set-profile -> immediate `/users/me` | `IMPLEMENTED_NOT_DEPLOYED` | `app/api/auth.py`, `app/api/users.py`, auth/refresh tests | `BE-AUTH-001..003`, включая 10 000 fresh-token reads и staging evidence |
| Refresh rotation/reuse/session fencing | `IMPLEMENTED_NOT_DEPLOYED` | `tests/test_native_refresh_family.py`, `tests/test_auth_tokens.py` | Конкурентная staging-приёмка и account-switch run record |
| Account/tenant isolation | `OPEN` | bearer-derived owner и scoped lookups реализованы во многих core routes | Полная REST/WS/worker/object-storage cross-account matrix; подтверждение RLS/BYPASSRLS (`BE-TENANT-001`) |
| Единый REST error envelope | `OPEN` | trace/contract response headers реализованы | Убрать смесь string/dict `detail`, добавить stable code/retryable/trace schema во все публичные routes |
| Named success/error schemas во всём OpenAPI | `OPEN` | часть новых routes typed | Устранить оставшиеся `{}`/неописанные responses и negative fixtures |
| Global idempotency journal + transactional outbox | `OPEN` | durable operations/outbox есть для сообщений, WS и части звонков | Единая политика для всех важных mutations и `BE-IDEM-001..002`, `BE-OUTBOX-001` |
| Message send idempotency | `IMPLEMENTED_NOT_DEPLOYED` | `client_temp_id`, payload hash, conflict и lookup; `tests/test_message_http_idempotency.py`, `test_message_commit_lookup.py` | Staging crash/lost-response/sequence acceptance (`BE-MSG-001`) |
| Message reconciliation receipt | `OPEN` | lookup существует и account-scoped | Добавить запрошенные `sequence`, `revision`, `as_of_cursor` либо согласовать текущую урезанную схему |
| Foreground media upload, owner registry, AV hooks, signed URLs, 7-day orphan default | `IMPLEMENTED_NOT_DEPLOYED` | `app/api/files.py`, `app/config.py` (`MEDIA_ORPHAN_RETENTION_SECONDS = 7 * 86400`), media/upload/antivirus tests | Full `BE-MEDIA-001` runtime с реальным scanner/storage; доказать claim/GC lifecycle и фактическое 7-day retention |
| Upload idempotency-key status lookup | `IMPLEMENTED_NOT_DEPLOYED` | `GET /files/resumable/lookup`, HMAC key digest, owner scope, same-key fingerprint conflict; `tests/test_resumable_uploads.py` | Staging lost-response и cross-account acceptance (`BE-MEDIA-002`) |
| Resumable upload | `IMPLEMENTED_NOT_DEPLOYED` | typed create/status/PATCH/complete/abort OpenAPI, exact offset, per-chunk SHA-256 receipts, expiry cleanup, AV/media finalization; `tests/test_resumable_uploads.py`, opt-in `test_resumable_uploads_postgres.py` | Disposable PostgreSQL concurrency run + staging scanner/storage/process-crash acceptance (`BE-MEDIA-002..003`, `NSB-ATT-001..005`) |
| Authenticated media storage diagnostic | `IMPLEMENTED_NOT_DEPLOYED` | bodyless rate-limited `POST /files/diagnostics/probe` performs a server-generated 1 KiB write/fsync/read/hash/delete cycle with guaranteed cleanup and typed path-free response; `tests/test_media_storage_probe.py` | Staging run against the mounted production-like media volume and alert wiring |
| Strict view-once photo/video | `IMPLEMENTED_NOT_DEPLOYED` | Server-readable and opaque E2EE paths share per-recipient receipt + hashed single-use token ledgers; E2EE stores no decryptable metadata/capability; recipient-specific state, 32 MiB memory cap, typed header delivery; `tests/test_view_once_media.py`, `test_e2ee_view_once_media.py`, opt-in `test_view_once_media_postgres.py` | Disposable PostgreSQL race run, staging disconnect-before-byte behavior and native protected-buffer/device UX acceptance |
| Message TTL execution | `IMPLEMENTED_NOT_DEPLOYED` | bounded `MessageSend.ttl_seconds`; shared fail-closed active predicate across history/by-id/search/E2EE/chat preview/media access; remaining-TTL signed URLs; locked cleanup atomically repairs chat/topic projections and unread counts and stages content-free durable `message_deleted` fanout; `test_expiring_messages.py`, `test_message_ttl_media.py`, opt-in `test_expiring_messages_postgres.py` | Run disposable PostgreSQL race fixture and staging clock/worker-restart/reconnect-replay evidence |
| WS v2 cursor/replay/ACK/reset/operation status | `IMPLEMENTED_NOT_DEPLOYED` | `app/api/ws.py`, `tests/test_ws_reliable_delivery.py`, `test_ws_transactional_outbox.py`, `test_ws_operation_status.py` | Retention/Redis-loss/poison/reset staging records (`BE-RT-001..003`, `NSB-RT-001..005`) |
| Push token and VoIP token binding | `IMPLEMENTED_NOT_DEPLOYED` | `app/api/users.py`, push contract tests | Provider-side signed evidence, invalid-token/retry checks (`BE-PUSH-001..002`) |
| Push payload privacy/capability contract | `OPEN` | current message task can contain plaintext title/body/sender/preview; VoIP task can contain `delivery_secret` | Cross-client redesign with versioned invalidation-only payload, durable provider ledger and negative secret-leak fixtures |
| iPhone/Android push, Doze, PushKit/CallKit | `BLOCKED` | исходники не заменяют device run | Apple/Firebase credentials, signed builds и физические устройства (`NSB-PUSH-001..005`, `BE-DEVICE-001`) |
| Call start typed receipt + caller-scoped operation lookup | `IMPLEMENTED_NOT_DEPLOYED` | `app/api/calls.py`, `tests/test_call_postgres_durability.py` | Staging duplicate/crash/convergence acceptance (`BE-CALL-001..002`) |
| Real-call state convergence across REST/WS/PushKit/UI | `BLOCKED` | unit/source evidence частичное | Два реальных телефона, TURN, background/lock/reboot tests (`NSB-CALL-001..004`) |
| Account deletion request/confirm | `OPEN` | two-step routes and hashed challenge exist, but repeat confirm after terminal deletion is not a durable idempotent 200 | Durable deletion job/tombstone, restore-ledger, max-attempt semantics and retention/legal staging evidence |
| Stories/communities runtime | `IMPLEMENTED_NOT_DEPLOYED` | routes/schemas/source tests присутствуют | Signed staging qualification, owner transfer/avatar/privacy gaps (`BE-STORY-001`) |
| E2EE transport/prekeys/ciphertext | `IMPLEMENTED_NOT_DEPLOYED` | `app/api/e2ee.py`, `app/api/prekeys.py`, E2EE tests | Не считать crypto acceptance без independent review и interop/device matrix |
| E2EE production enablement | `BLOCKED` | capability должна оставаться off | Android<->iPhone vectors, OTK atomic claim, tamper/replay/rollback, no-plaintext-fallback (`BE-E2EE-001`, `NSB-E2EE-001..005`) |
| Remote rollout/kill switch | `BLOCKED` | production app graph не подтверждён | Signed endpoints, pre-shipped public key, HSM private key, rotation/revoke/drills (`ROLL-001..008`) |
| Logs/metrics/redaction/dashboards | `OPEN` | privacy-safe trace и отдельные safe logging paths есть | Полный redaction test, sanitized dashboard links и `BE-AUDIT-001` |
| Backup/PITR/restore/RPO/RTO/retention | `OPEN` | source snapshot не доказывает эксплуатацию | Concrete `retention.json`, immutable backups, measured selective/full restore (`BE-RET-001`, `BE-BACKUP-001`) |
| Bots/Mini Apps/Gifts/Wallet/Stars | `OPEN` | полноценные production contracts не подтверждены | Отдельные versioned schemas, ledgers, negative fixtures и rollout |

## Правило приёмки

Наличие route в OpenAPI, focused unit test или успешного 2xx недостаточно для `VERIFIED` deployment acceptance. Каждый внешний run record должен содержать UTC start/end, environment ID, backend commit, OCI digest, migration head, contract/OpenAPI hashes, client build hashes, device/OS, sanitized fixture/trace IDs, результат, отклонения, rollback и подписи ответственных.

До появления такого record этот документ не должен повышать `IMPLEMENTED_NOT_DEPLOYED`, `OPEN` или `BLOCKED` до production-ready.
