# NexusChat backend release runbook for native iOS integration

This runbook is an operational checklist, not proof that a deployment has
already happened. Replace every `<...>` value with an environment-owned value;
never put credentials, DSNs, push keys or bearer tokens in this document or in
the handoff archive.

## 1. Freeze and identify the candidate

1. Put the backend source in a real Git repository and record the immutable
   commit SHA.
2. Build `nexus-api`, `migrate`, `message-cleaner` and `uploads-init` from the
   same source/image tag.
3. Record the OCI digest, generated OpenAPI SHA-256, Alembic head and SBOM.
4. Run the complete source test suite and retain JUnit reports.

The expected source migration head for this snapshot is
`0061_nexus_party_birthday`. A different database revision must make readiness
fail closed; do not bypass that check.

## 2. Backup and disposable rehearsal

1. Create encrypted PostgreSQL and object-storage backups using the existing
   environment-owned backup jobs.
2. Verify backup freshness and checksums.
3. Restore both backups into an isolated disposable environment.
4. Run `alembic current`, then `alembic upgrade head` using the exact candidate
   image.
5. Run auth, tenant-isolation, message idempotency, media, WebSocket replay,
   push-contract and call-operation acceptance tests against the restored copy.
6. Destroy only the disposable environment after its evidence is retained.

Do not rehearse against production and do not run ad-hoc SQL to stamp a failed
migration as complete.

## 3. Staging gate

1. Deploy the immutable candidate digest to staging.
2. Run the one-shot migration job and require exit code `0`.
3. Require `/health/ready` to return `200` with schema status `ok`.
4. Verify `alembic current` equals the packaged Alembic head.
5. Execute signed iPhone/Android acceptance for push, reconnect/replay, media,
   account switching and calls through TURN.
6. Record the staging environment ID and acceptance timestamps in the release
   manifest.

Do not enable E2EE, PushKit/CallKit rollout or resumable upload merely because
unit tests pass; each has an explicit device/interoperability gate.

## 4. Production rollout

1. Confirm a recent recoverable backup and the approved maintenance window.
2. Apply the same immutable migration image used in rehearsal and staging.
3. Roll out application instances gradually while monitoring readiness, error
   rate, queue age, WebSocket replay/reset rate and push-provider failures.
4. Keep native contract headers additive during the compatibility window.
5. Stop the rollout if readiness fails, schema heads diverge, cross-account
   access is observed or durable queues stop advancing.

## 5. Rollback

- Application-only regression with a compatible schema: roll back the app to
  the last known-good immutable digest; do not downgrade Alembic blindly.
- Migration failure before commit: stop the rollout, preserve logs/evidence and
  use the migration's tested transactional rollback path.
- Irreversible or partially applied migration: isolate writes and restore the
  rehearsed database/object-storage backup as a coordinated recovery. Never
  restore only one side when media/database references must remain consistent.
- Compromised or leaked credentials: revoke and rotate them outside the source
  tree, then rebuild the sanitized handoff; never edit credentials into a ZIP.

After rollback, verify readiness, auth read-after-write, message reconciliation,
WebSocket replay and push/call delivery before reopening traffic.

## 6. Evidence that must remain explicit

- Git repository URL, branch and commit SHA.
- OCI image digest and SBOM/audit hashes.
- Database revision before and after migration.
- Backup/restore drill result.
- JUnit and staging acceptance reports.
- Physical-device matrix for APNs/FCM, PushKit/CallKit, Doze and TURN calls.

If an item is not demonstrated, mark it `OPEN` or `BLOCKED`; never infer it from
container health alone.
