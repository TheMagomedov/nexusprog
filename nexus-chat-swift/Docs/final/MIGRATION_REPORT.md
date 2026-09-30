# Migration report

Snapshot: 2026-07-19. Updated: 2026-08-11.

## Status

`MIGRATION_QUALIFICATION_REQUIRED`.

No destructive Flutter-data/source removal was performed as part of the native
UI work. The canonical Release app is Flutter-free, while the frozen legacy
source remains outside its build/sign/distribution boundary until migration,
rollback and archival Gate G7 pass.

## Implemented safeguards

- Bounded allowlisted, non-destructive legacy credential import into the native
  Keychain boundary. Nil-service legacy rows are enumerated with bounded
  persistent references, and exact-account deletion cleanup later mutates each
  selected row by its reference. Native writes complete before the migration marker;
  migration itself does not delete the legacy values retained for rollback.
- Shared 160-byte account-identifier admission applies at backend, native vault,
  migration and cleanup boundaries. Invalid/obsolete migrated credentials fail
  closed before native writes.
- Before auth bootstrap, targeted idempotent repair removes only structurally
  readable invalid pre-policy native account rows, their exact token keys and
  affected active pointer while preserving valid accounts. Malformed JSON,
  duplicate/ambiguous owners, oversized repair identifiers and backing faults
  fail closed without a broad Keychain purge and remain retryable/profile-
  recovery visible.
- Startup preparation always orders `repair → migration`, retries the complete
  pair once after a non-cancellation error, and never runs migration after a
  failed repair. Exhaustion remains fail-closed; Auth bootstrap rechecks repair
  before consuming active or pending credentials.
- Account-scoped SQLite schema with transactional migrations and refusal to open a future unsupported schema.
- SQLite schema v10 stores bounded account-owned tab/chat/message-anchor
  restoration; logout/deletion barriers join pending writes before exact-
  account purge, and both codec/cache admission use the shared exact 160-byte
  account-ID policy. The table-level structural CHECK still accepts up to 512
  bytes, so raw/old 161...512-byte rows require a future schema migration even
  though public APIs cannot activate them.
- Stable chat/message/client identifiers and account-scoped drafts/cache.
- Account-deletion cleanup journal for crash-safe continuation after confirmed server deletion.
- Native/preview service composition is explicit; preview mode requires a launch argument and is not a Release fallback.
- Provisional typed feature-flag and rollback matrices exist.

## Unverified migration claims

- Full upgrade from every supported installed Flutter release.
- Keychain access-group and legacy-row behavior across the full signed-device
  install-over matrix; local client fixtures do not substitute for it.
- Preservation of all credentials, drafts, pending sends, downloads, protected media, notification routes and call state.
- Downgrade compatibility after native schema writes.
- Dual-read/shadow comparison against a reproducible legacy build.
- Account switch/logout/revoke during upload, WebSocket reconnect or active call.
- Signed remote emergency rollback and cohort control.
- Old-code removal and irreversible data cleanup.

## Current rollback status

Rollback documentation exists in [ROLLBACK_MATRIX.md](../Migration/ROLLBACK_MATRIX.md), but a full rollback rehearsal is not recorded. `NexusNativeRollout.bundledProduction` supplies a local manifest; a signed remote kill switch is unavailable. Therefore emergency feature disable cannot be claimed as production-ready.

## Required acceptance

Freeze a secret-free reproducible legacy snapshot, define the supported upgrade/downgrade window, build deterministic old/new data fixtures, test interruption at every migration transaction boundary, verify checksums/ownership, rehearse native→legacy rollback without data loss or duplicate server effects, and retain legacy readers until the release gate explicitly approves deletion.

Source retention/removal criteria are defined by
[LEGACY_FREEZE_POLICY.md](../LEGACY_FREEZE_POLICY.md); a Flutter-free native
Release artifact is evidence for the release boundary, not authorization to
erase the historical tree or already-shipped migration knowledge.

Master plan: [MASTER_REWRITE_PLAN.md](../Migration/MASTER_REWRITE_PLAN.md).
