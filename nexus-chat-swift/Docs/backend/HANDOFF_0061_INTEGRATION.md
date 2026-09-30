# Backend handoff 0061 — iOS integration record

Date: 2026-08-15  
Contract ID: `nexus-native-backend-delta/1`  
Contract version: `1`  
Deployment status: `implemented_not_deployed`

## Source identity

The supplied archive
`NexusChat_Backend_iOS_Handoff_0061_20260812.zip` has SHA-256
`711167a6d46d005981d341caae9c9d7a8bfd55dbfcb0af1f7ce7e09e2a56cab7`.
All 552 entries in its `SHA256SUMS.txt` verified. The normalized client-side
snapshot lives at
[`backend-contract-20260812/normalized/`](../../../backend-contract-20260812/normalized/).

The archive does not identify a Git commit, immutable OCI digest, staging or
production environment, applied migration receipt, or signed device matrix.
Its own acceptance status says `implemented_not_deployed`. It is therefore
source-contract evidence, not deployment evidence.

## Client integration completed

| Area | iOS behavior |
| --- | --- |
| Contract identity | Every REST request, including refresh, sends `X-Nexus-Contract-ID: nexus-native-backend-delta/1`; response identity is bounded and diagnostic while deployment remains unproven. |
| Main WebSocket | Production URL is `/api/ws`; `connected` is accepted only for protocol `2`, `catalog-v1`, the required capabilities and this contract ID. Lost durable-operation ACKs use the account-bound `/ws/operation-status` lookup. |
| Authentication | Verify-code outcomes use the actual 0061 status routes; a business `403` after successful token refresh no longer logs out a valid session. |
| Profile | `/users/me/qr` accepts the actual bounded `image/png` response; username, animated-avatar and billing aliases match 0061. |
| Messages | A successful send no longer invents or requires absent `sequence`; server ID, client temp ID and authoritative timeline projection are the commit identity. Mutations that require `Idempotency-Key` send one. Ambiguous sends reconcile by client temp ID before another mutation/upload. |
| Calls | `/calls/start` carries one exact operation ID in header and body and can recover through `/calls/operations/{id}`. TURN is required for production peer setup and ICE uses the server-journaled REST route. |
| Account deletion | Canonical `*_seconds`, status and machine-error fields are decoded; only bounded `code_sent`/`deleted` success receipts are accepted. Ambiguous failures never trigger local teardown. |
| Push enrollment | Normal push sends explicit `capabilities: []`; normal APNs/FCM enrollment and PushKit enrollment are source-gated off pending privacy/deployment/device evidence. VoIP `device_name` is the stable install identity, not a hard-coded model name. |
| Error envelopes | Canonical nested errors are decoded additively while all legacy FastAPI `detail` forms remain supported. A body `retryable` flag never overrides the HTTP retry allowlist. |

## Deliberately closed capabilities

- E2EE activation and marketing remain blocked by all existing release gates.
- Normal push and PushKit enrollment remain disabled. Server-side purge/disable
  evidence is still required for bindings created by earlier builds.
- Remote rollout remains unavailable.
- Resumable/background uploads and an exactly-once media claim remain
  unavailable because 0061 has no durable upload-key receipt/status protocol.
- No backend image is built or deployed from this archive. Its SBOM and binary
  provenance are not sufficient for a production artifact.

## Backend/release blockers still open

1. Publish immutable environment evidence: server Git commit, per-service OCI
   digests/attestations, OpenAPI and event-catalog hashes, migration `0061`
   receipt, secret-free config identity and rollback record.
2. Fix and qualify push payload privacy/ownership on signed devices. Current
   normal push uses `recipient_user_id` while the shipped parser contract had
   `account_id`; VoIP must be account-bound before CallKit. Plaintext alerts
   and delivery secrets need an approved versioned contract.
3. Add durable account-deletion operation/receipt semantics. The current
   backend can commit deletion and later return an ambiguous error during
   post-commit notification work.
4. Add idempotent upload receipt/status or resumable init/chunk/commit/abort.
   Re-uploading after a lost message ACK changes the attachment URL and can
   conflict with the already committed `client_temp_id` payload hash.
5. Qualify calls with authenticated TURN, signed iPhone/Android/Web matrices,
   call-socket revocation races and reproducible WebRTC provenance.
6. Correct backend operation-ID validation to use exact UTF-8 byte bounds and
   reject trim/control aliases symmetrically on start and lookup.
7. Provide per-image SBOMs, digest-pinned base images, hash-locked transitive
   dependencies and source/build/signature provenance for native `.so` files.

## Local verification

The canonical commands are:

```sh
swift test --package-path nexus-chat-swift --no-parallel
nexus-chat-swift/scripts/verify_native_release.sh --scope boundary --allow-untracked-inputs
nexus-chat-swift/scripts/verify_native_release.sh --scope swift --allow-untracked-inputs
```

Passing them verifies this client tree only. It does not close any external
deployment, provider, security-review or signed-device blocker above.
