# Security report

Snapshot: 2026-07-19.

## Status

`SECURITY_SIGN_OFF_NOT_GRANTED`.

## Stop-ship credential findings

1. The discovery audit found an APNs `.p8` private key in a local handoff directory. Its contents were not read or copied, and the ignored local copy was removed on 2026-07-26. Treat it as exposed: revoke/rotate it, remove any remaining handoff/backup/artifact copies and complete a history/artifact scan before release.
2. A Figma access credential was supplied in the conversation. It was not copied into source, reports, fixtures or command logs. Because it crossed a chat boundary, rotate/revoke it and use OAuth or an approved secret store for future access.

Neither replacement credential may be placed in the app bundle, source tree, prompt, fixture, log or build artifact.

## Implemented security boundaries

- Tokens use an actor-owned Keychain vault with account/generation checks and single-flight refresh.
- Network and persistence work is account-scoped; stale responses after account switch are rejected.
- SQLite data is account-keyed and uses iOS file protection.
- Production service gaps fail closed; Debug fixtures cannot silently become Release success.
- Secret-chat plaintext sending is denied when E2EE requirements are not met.
- E2EE state and keys use a separate storage boundary; production activation remains gated.
- Account deletion has a cleanup journal for interrupted local cleanup.
- Call access tokens, delivery secrets, SDP, ICE and full push payloads are treated as non-loggable.
- Bot web/Mini App hosting uses nonpersistent web data, HTTPS/host validation, no Nexus bearer injection and rejection of private/local targets.
- App lock/privacy shield and an app-owned privacy manifest are present.

## Unclosed security gates

- Independent cryptographic review and Android↔iOS E2EE golden-vector/interoperability evidence.
- Real-device Data Protection inspection before first unlock/while locked.
- Push/VoIP killed-state, CallKit, notification-redaction and account-switch race matrix.
- Sentinel scans of logs, crash payloads, support exports and final archive.
- WKWebView redirect/DNS rebinding corpus and hostile document corpus.
- Complete multi-account cache/browser/media/draft/call isolation suite.
- Signed archive entitlement/privacy-manifest/dependency/SBOM review.
- Asset provenance/legal review for the Community UI Kit export.
- Approved remote feature-disable path and incident-response rehearsal.

The full draft threat register is in [SECURITY_THREAT_MODEL_DRAFT.md](../Discovery/SECURITY_THREAT_MODEL_DRAFT.md).
