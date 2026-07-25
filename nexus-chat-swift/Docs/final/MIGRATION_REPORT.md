# Migration report

Snapshot: 2026-07-19.

## Status

`MIGRATION_QUALIFICATION_REQUIRED`.

No destructive Flutter-data removal was performed as part of the native UI work. The legacy implementation must remain available until parity, migration and rollback gates pass.

## Implemented safeguards

- Allowlisted, non-destructive legacy credential import into the native Keychain boundary.
- Invalid/obsolete migrated credentials fail closed to authentication.
- Account-scoped SQLite schema with transactional migrations and refusal to open a future unsupported schema.
- Stable chat/message/client identifiers and account-scoped drafts/cache.
- Account-deletion cleanup journal for crash-safe continuation after confirmed server deletion.
- Native/preview service composition is explicit; preview mode requires a launch argument and is not a Release fallback.
- Provisional typed feature-flag and rollback matrices exist.

## Unverified migration claims

- Full upgrade from every supported installed Flutter release.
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

Master plan: [MASTER_REWRITE_PLAN.md](../Migration/MASTER_REWRITE_PLAN.md).
