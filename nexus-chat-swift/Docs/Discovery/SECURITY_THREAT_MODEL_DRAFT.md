# Security Threat Model — Draft

Status: `DRAFT / SECURITY REVIEW REQUIRED`  
Snapshot: 2026-07-15  
Scope: native iOS rewrite, migration from the installed Flutter application,
Nexus REST/realtime/call services, push, media, browser, and release pipeline.

## Stop-ship finding

An APNs `.p8` private key file is present in a local handoff directory. Its
contents were intentionally not read or copied. The file is ignored by Git, but
gitignore is not a security control; local permissions also allow reads beyond
the owning user.

Required incident actions:

1. Treat the key as exposed and revoke/rotate it in Apple Developer.
2. Remove every copy from repositories, workspaces, chat attachments, backups,
   build artifacts, and handoff archives.
3. Search all branches/tags/history and artifact stores for the private-key
   marker and key metadata without printing secret contents.
4. Put the replacement only in an approved deployment secret manager with
   least-privilege access and audit logs.
5. Reconfigure the authoritative Firebase/APNs environment and run real-device
   regular-push and VoIP-push tests.
6. Add secret scanning and artifact-content gates to CI.

The replacement key must never become an app resource, Swift constant, prompt,
fixture, log line, or repository file.

## Security objectives

- Only an authenticated, authorized account can read or mutate its data.
- Account switching cannot leak tokens, cache rows, notifications, browser
  state, drafts, calls, or media across accounts.
- Message/send/edit/read/schedule operations are idempotent and resistant to
  replay and stale-event overwrite.
- Refresh-token rotation is atomic and race-safe.
- Protected/one-time media fails closed and leaves no reusable plaintext,
  thumbnail, key, URL, notification preview, backup, search index, or log.
- Push, deep links, QR data, WebSocket frames, filenames, documents, and web
  content are treated as untrusted input.
- Secrets and personal content are redacted from logs, metrics, crash reports,
  analytics, task metadata, and support exports.
- Signing, entitlements, dependencies, and release artifacts are reproducible
  and auditable.
- Downgrade/rollback does not corrupt data or weaken security.

## Assets

Highest-value assets include access/refresh/temporary auth tokens; multi-account
metadata; app-lock verifier; APNs/FCM/VoIP tokens; signing and backend service
credentials; message/story/call content and metadata; contacts/profile/privacy
state; drafts and offline commands; media keys and decrypted frames; signed
upload/download URLs; browser cookies/history/bookmarks; document cache; call
SDP/ICE; entitlement state; moderation reports; diagnostics; and migration
state.

Client Firebase configuration identifiers are environment configuration, not a
backend Admin SDK credential. They still require deterministic environment
management. APNs private keys and Firebase service-account JSON are secrets and
must never ship in the client.

## Trust boundaries

1. SwiftUI/UIKit process and isolated actors/services.
2. Keychain/Secure Enclave versus UserDefaults and ordinary files.
3. Protected media namespace versus normal media/browser/document caches.
4. App and extensions/background URLSession/CallKit/PushKit process launches.
5. Device-to-Nexus TLS REST and WebSocket transports.
6. Device-to-object-storage signed upload/download URLs.
7. Device-to-Firebase/APNs and untrusted notification payloads.
8. WKWebView/public internet/Quick View and local document renderers.
9. Backend services, moderation, entitlement, and payment systems.
10. Source control, package registries, CI, signing, archives, TestFlight, and
    operator workstations.

## Threat actors and assumptions

Consider a remote unauthenticated attacker, malicious/compromised account,
abusive group administrator, on-path network attacker, malicious website or
document, compromised dependency, lost/unlocked or jailbroken device,
cross-account user on the same device, malicious notification/deep link, and an
operator or build system with excessive secret access.

iOS sandbox, Keychain, Data Protection, TLS, CryptoKit, APNs, and App Store
signing are trusted only within their documented guarantees. A jailbroken or
fully compromised unlocked device is not made secure by visual obfuscation.
Screenshot prevention is impossible; detection and covering are best-effort.

## STRIDE-oriented threat register

| ID | Category | Threat / failure | Required controls | Release gate |
|---|---|---|---|---|
| T-001 | Spoofing | Stolen/rotated token is reused; parallel 401s corrupt auth state | Keychain, single-flight refresh actor, compare-and-swap auth generation, server revocation, short access-token lifetime | Auth race/replay/session-revoke tests |
| T-002 | Spoofing | QR/deep link/push routes user to attacker-controlled action | Strict typed router, host/scheme/path allowlist, signed nonce with expiry and one-use server claim, no state mutation from URL alone | Cold/warm malicious URL and replay suite |
| T-003 | Tampering | Duplicate/out-of-order realtime event overwrites newer entity | Durable event ID + monotonic version/sequence transaction, gap reconciliation, tombstones | Crash/replay/reorder property tests |
| T-004 | Tampering | Offline command is duplicated after crash/reconnect | Stable idempotency key, encrypted durable outbox, server idempotency receipt | Kill-at-every-boundary chaos test |
| T-005 | Repudiation | Security/mutation action cannot be correlated without logging content | Opaque correlation IDs, server timestamps, actor/device/session IDs, privacy-safe audit events | Audit schema review |
| T-006 | Information disclosure | Raw WebSocket/HTTP/push payload or token appears in logs/Sentry | Central OSLog categories with privacy annotations, denylist/allowlist serializer, Sentry `beforeSend`, release-log tests | Synthetic-secret scan of logs/crash payloads |
| T-007 | Information disclosure | Message text/offline commands remain in UserDefaults | Encrypted account-scoped database/file protection; migrate then remove legacy queue | At-rest inspection while locked |
| T-008 | Information disclosure | Cross-account cache/browser/media/draft leak | Account ID in every storage key/row/task/event; actor teardown and cache purge on switch/logout | Multi-account isolation matrix |
| T-009 | Information disclosure | Protected media enters normal cache, backup, PiP, share sheet, notification, or screenshot | Separate key/file namespace, complete Data Protection, no backup, no shared image cache, PiP/share/export deny, generic notifications, capture response | Residue and revocation suite on real device |
| T-010 | Information disclosure | Signed URL/bearer leaks to storage host or redirect | Isolated ephemeral upload client, HTTPS only, host/redirect policy, header allowlist, short expiry, never persist URL in task description | Redirect/header capture test |
| T-011 | Information disclosure | Quick View/browser accesses intranet or metadata service (SSRF) | Public HTTP(S) validation before and after DNS/redirect, private/link-local/loopback block, cookie/auth separation, process-pool/data-store policy | DNS rebinding/redirect corpus |
| T-012 | Information disclosure | Malicious document exploits parser or retains plaintext | Prefer system QuickLook/PDFKit; MIME/magic/size validation; quarantine; isolated protected document materializer; purge on revoke | Adversarial document corpus |
| T-013 | Denial of service | Oversized JSON/frame/media/document exhausts memory/disk/main thread | Size/depth limits, streaming decode/upload/download, quotas, bounded queues, cancellation/backpressure, off-MainActor work | Fuzz and resource-pressure tests |
| T-014 | Denial of service | Call/PushKit abuse repeatedly launches app/CallKit | Authenticate payload IDs, server rate limits, dedupe, report CallKit promptly, bounded pending actions | Cold-start and flood tests |
| T-015 | Elevation of privilege | Local entitlement or role is forged/stale | Server-authoritative entitlements/permissions, versioned invalidation, fail closed on unknown rights | Permission downgrade/revocation tests |
| T-016 | Elevation of privilege | Client claims one-time media security without atomic backend lease | Feature flag off until server device claim/lease/consume transaction exists | Multi-device adversarial acceptance suite |
| T-017 | Supply chain | Unpinned branch dependency or compromised package/build script | Exact SPM versions/checksums, dependency allowlist/SBOM, review updates, reproducible CI | Dependency policy and clean build |
| T-018 | Secret exposure | Signing/APNs/backend key is copied into source, prompt, logs, or artifact | Secret manager, scoped CI identity, scanner, key rotation, artifact inspection | Zero-secret scan and incident closure |
| T-019 | Migration | Native app loses tokens/data or downgrade reads partially migrated state | Versioned journal, copy-validate before delete, idempotent migration, rollback window, compatibility tests against real prior versions | Upgrade/downgrade matrix |
| T-020 | Privacy | System notification exposes message/protected content while app is killed | Server-side payload redaction; generic protected alert; category allowlist; no signed URL/key/text | Locked-device notification matrix |

## Authentication, session, and app-lock requirements

- Store tokens in a named Keychain service after a one-time legacy migration;
  never store them in UserDefaults, SQLite, logs, or crash context.
- Preserve the current bundle/signing/keychain access group during migration so
  the update can read installed credentials.
- Auth state has a monotonically increasing generation. Refresh commits only if
  account, refresh token, and generation still match.
- Logout/revoke atomically stops sockets, calls, transfers where appropriate,
  notification routing, and account actors before purging account secrets.
- A local app lock protects casual access; it is not server authentication or
  cryptographic proof. Do not retain a plaintext PIN. Define a versioned,
  salted, rate-limited verifier and biometric policy with security review.
- Temporary login challenges have explicit expiry, attempt limits, account
  scope, and deletion on completion/cancel.

## Network and realtime requirements

- ATS/TLS defaults stay enabled; no global arbitrary-load exception.
- Certificate pinning is not introduced casually. If required, define backup
  pins, rotation, telemetry, and recovery before enforcement.
- HTTP expected statuses are explicit. The legacy `status < 600` behavior must
  not turn a 4xx/5xx push-token response into success.
- Decoders cap bytes, nesting, arrays, strings, and attachment metadata.
- Unknown fields can be ignored; missing security identifiers, versions, or
  ownership fail closed.
- Realtime authentication protocol, ack semantics, and resume behavior require
  server contract. Never place tokens in logs, analytics, or URL query strings.
- Outbox and reducer persistence are encrypted/account-scoped and transactionally
  consistent with idempotency/event receipts.

## Protected media and cryptography

Existing native code defines a versioned encrypted-file and lease-envelope
format using CryptoKit primitives. Migration must preserve compatibility long
enough to consume existing in-flight data, but the format and lifecycle need an
independent cryptographic review and golden vectors before reuse.

- Do not invent new cryptography or silently change format constants.
- Use audited Apple primitives and authenticated encryption; bind account,
  message, asset, version, and lease metadata as authenticated data.
- Keep keys in dedicated Keychain services; plaintext only in bounded memory or
  protected temporary files with complete file protection and no backup.
- Purge keys before or atomically with marking consumption; restart cleanup is
  fail closed.
- Never put plaintext/signed URLs/keys in thumbnails, pasteboard, search,
  notifications, Now Playing, PiP, analytics, diagnostics, or ordinary caches.
- Screen recording/mirroring detection closes/obscures protected presentation
  and emits only privacy-safe security metadata.

## Push, calls, and background execution

- Resolve the conflicting Firebase project documentation before token
  migration. Backend Admin SDK and APNs configuration must match the shipped
  plist and bundle.
- Register FCM and VoIP tokens only after authenticated account context exists;
  require 2xx; retry with bounded backoff; remove on logout/account deletion.
- Tokens are opaque secrets: no prefix/tail preview in production logs.
- Push payload routing validates account and IDs and deduplicates against
  WebSocket delivery.
- Preserve durable CallKit action IDs across cold start. Completion is
  at-least-once and idempotent; never substitute CallKit UUID for server call ID.
- Background transfer restoration stores only an opaque transfer ID, not a
  signed URL, token, filename containing PII, or message content.

## Browser, links, and document handling

- Centralize `nexus`, `nexuschat`, and associated-domain routing; reject unknown
  hosts, paths, parameters, encodings, and nested URLs.
- Universal-link ownership must be verified through production AASA files.
- WKWebView uses the minimum required data sharing. Private tabs/cookies and
  account sessions are isolated and destroyed on logout.
- Quick View never sends cookies, Authorization, raw DOM/HTML, or private URLs
  to the server. Sanitized article content is rendered without executable HTML.
- Downloads validate declared and detected type, size, filename, destination,
  and authorization at use time; revocation immediately purges protected data.

## Privacy, telemetry, and local data

The legacy app currently logs token previews, backend response fragments, and
raw/shortened WebSocket payloads. It also stores pending FCM token and queued
WebSocket messages in SharedPreferences. These are migration findings, not
patterns to preserve.

- Define an allowlisted telemetry schema; message text, contact data, email,
  tokens, URLs with queries, SDP/ICE, filenames, push payloads, and keys are
  denied by default.
- Add Sentry/event-sink scrubbing before initialization and automated sentinel
  tests for logs, crash payloads, metrics, and support exports.
- Add an audited `PrivacyInfo.xcprivacy` for app-owned required-reason API usage
  and verify every dependency/extension manifest.
- Establish retention, deletion, backup, diagnostics-consent, and account-export
  policy before production.
- Decide export-compliance declarations for the app's cryptography with legal
  and release owners; do not guess Info.plist values.

## Build, signing, and supply chain

- Start from an immutable snapshot; the legacy worktree is not currently
  reproducible from Git.
- Pin Swift packages to reviewed versions/commits. Do not carry the legacy
  branch-based Flutter plugin package graph into the native app.
- CI runs static analysis, tests, dependency vulnerability/license checks,
  secret scanning, privacy manifest validation, archive entitlement inspection,
  and artifact-content scanning.
- Separate development/staging/production configurations, signing identities,
  Firebase files, API roots, and observability projects.
- Use least-privilege CI signing and short-lived credentials where available;
  archive access is audited.
- Verify the archived app's bundle ID, application identifier, keychain group,
  APNs environment, associated domains, extensions, and background modes.

## Security acceptance evidence

Security sign-off requires, at minimum:

- threat-model review by iOS, backend, security, privacy/legal, and release;
- closed APNs-key incident with rotation evidence;
- authoritative API/event schemas and malformed/replay fixtures;
- Keychain/UserDefaults/file upgrade and downgrade tests from every supported
  Flutter release;
- multi-account isolation and logout/revoke tests;
- log/crash/artifact sentinel scans with zero secret/content hits;
- real-device locked-state Data Protection, push, PushKit, CallKit, background
  transfer, capture, PiP, and protected-media residue tests;
- SSRF/DNS rebinding/redirect and hostile-document corpora;
- dependency/SBOM and archive-entitlement review;
- documented residual risks, incident response, feature flags, staged rollout,
  and rollback exercise.
