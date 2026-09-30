# Security report

Snapshot: 2026-08-11.

## Status

`SECURITY_SIGN_OFF_NOT_GRANTED`.

## Stop-ship credential findings

1. The discovery audit found an APNs `.p8` private key in a local handoff directory. Its contents were not read or copied, and the ignored local copy was removed on 2026-07-26. Treat it as exposed: revoke/rotate it, remove any remaining handoff/backup/artifact copies and complete a history/artifact scan before release.
2. A Figma access credential was supplied in the conversation. It was not copied into source, reports, fixtures or command logs. Because it crossed a chat boundary, rotate/revoke it and use OAuth or an approved secret store for future access.

Neither replacement credential may be placed in the app bundle, source tree, prompt, fixture, log or build artifact.

Provider-side revocation/rotation evidence has not been supplied to this
workspace. Repository scans and local containment therefore do not close
either incident.

## Native release source review

The canonical Swift/Xcode release boundary was reviewed for hidden network
destinations, bearer forwarding, secret material and executable Flutter build
inputs. No intentional backdoor, hidden remote-command path or committed
private key was found in that boundary. This is a source/configuration audit,
not a proof that no vulnerability exists and not a substitute for signed
archive, device, backend or supply-chain qualification.

The historical `nexus-chat-flutter/` client is frozen and forbidden from build,
signing or distribution. Its legacy attachment downloader can forward a bearer
to an arbitrary HTTP(S) attachment origin; that risk is contained only because
the tree is outside the release boundary. It MUST NOT be reactivated. Physical
source removal remains a separate Gate G7 archival/rollback decision so audit
history and already-shipped data migration are not destroyed prematurely.

## Implemented security boundaries

- Tokens use an actor-owned Keychain vault with a shared 160-byte account-ID
  admission policy, account/generation checks and single-flight refresh.
- Bounded allowlisted legacy Flutter credential import is non-destructive and
  enumerates nil-service rows with bounded persistent references; subsequent
  exact-account cleanup mutates each selected row by its reference rather than
  a nil-service wildcard. Auth bootstrap
  first runs an idempotent targeted repair for structurally readable
  pre-policy native owners: it removes only each invalid row, its exact token
  keys and affected active pointer while preserving valid accounts. Malformed
  or ambiguous containers and backing faults fail closed to explicit profile
  recovery without service-wide Keychain deletion. Startup runs the ordered
  `repair → migration` pair at most twice for non-cancellation faults and never
  admits migration after a failed repair; Auth bootstrap rechecks repair before
  reading any active/pending credential.
- Network and persistence work is account-scoped; stale responses after account switch are rejected.
- Authenticated REST/WS sessions are ephemeral, have no shared cookie,
  credential or URL cache, and file-backed request replays revalidate the exact
  regular non-symlink file and byte count.
- Call and main-realtime WebSocket endpoints require a configured `wss` origin
  without URL credentials or fragments. Because the bearer is carried in the
  WebSocket subprotocol, the production delegate rejects every HTTP redirect
  before Foundation can replay the handshake to another URL.
- SQLite data is account-keyed and uses verified iOS file protection. The
  database directory is excluded from backup; every connection verifies
  `secure_delete=ON`, `trusted_schema=OFF`, `mmap_size=0` and
  `cell_size_check=ON`, and account purge requires a successful WAL
  `TRUNCATE` checkpoint after app-owned attachment cleanup.
- SQLite v10 keeps at most one bounded navigation-restoration BLOB per account.
  Both codec and cache admission enforce the shared exact 160-byte account-ID
  policy.
  Restore requires the exact authenticated account, an unlocked app, no
  preview and no competing external/selected route; stale, malformed,
  oversized and expired records are rejected and identifier diagnostics are
  redacted. A coordinator persistence barrier is joined before logout/deletion
  purge so a non-cooperative late write cannot recreate route metadata.
- Ordinary attachment files/outbox records survive relaunch and retry under an
  opaque account/chat/client identity; bounded cleanup never follows symlinks
  or removes foreign files.
- Regular background push, notification taps and foreground presentation are
  separate account/session-scoped paths. Untrusted payloads never directly
  install message state, and stale-account payloads fail closed.
- Authenticated call REST routes are bound to an immutable account owner;
  delivery ACK retry is bounded and a transient peer disconnect requires
  authoritative terminal recovery before ending a call.
- Production service gaps fail closed; Debug fixtures cannot silently become Release success.
- Remote rollout canonical status: **CLIENT PHASE A IMPLEMENTED /
  RELEASE-INACTIVE; PRODUCTION UNAVAILABLE; CB-003 OPEN**. Phase A находится в
  отдельном, не связанном с приложением `NexusRollout` target. Public envelope
  verifier использует пустой key registry;
  caller-selected verifier/cache/watermark construction и trust-token minting
  module-internal. Accepted token/state/resolver также internal, чтобы Phase A
  не экспортировала сохраняемую authority после expiry/revocation. Strict parser,
  accepted-token lattice, replay/time state и
  protected LKG не дают production authority сами по себе. Release gate
  mutation-тестами блокирует app dependency/import, test signing material,
  fetch/origin/command/logging path, pre-acceptance route, runtime factory,
  artifact marker и positive readiness claim. Локально прошли 42/42 tests,
  gate 2 positive/41 negative, macOS + explicit arm64 Simulator/iPhoneOS SDK
  Release compiles и canonical Release app artifact scan. Grep/mutation gate —
  defense-in-depth; tests и artifact решающие. iPhoneOS compile не является
  signed-device runtime/file-protection evidence.
- Secret-chat plaintext sending is denied when E2EE requirements are not met.
  E2EE activation and marketing authority are source-owned and remain false
  while Messaging integration, authenticated backend evidence, physical
  cross-platform interoperability and independent cryptographic
  review/provenance are open. Caller-provided readiness and server
  `enabled=true` cannot override this gate.
- Operational E2EE core/backend/send/receive/state entry points reject before
  C ABI, HTTP, Keychain or plaintext-display side effects. Only the version
  health probe, public capability read and key-first local crypto-erasure stay
  available while blocked.
- Account deletion has a cleanup journal for interrupted local cleanup.
- User logout and authoritative session revocation use a separate bounded
  durable intent, process-wide exact-account write quarantine and awaited
  producer/push/realtime/call barriers. Partial purge, Keychain cancellation or
  journal-finalization failure keeps the app privacy-blocked; the quarantine is
  released only after local purge, credential transition and marker removal.
  This reusable logout boundary deliberately does not erase E2EE keys.
- Call access tokens, delivery secrets, SDP, ICE and full push payloads are treated as non-loggable.
- Bot web/Mini App hosting uses nonpersistent web data, injects no Nexus
  bearer/credential, accepts only bounded canonical DNS-name HTTPS allowlists,
  rejects every IP literal/alternate numeric form and credential challenge,
  and admits only same-allowlist non-download HTML/XHTML main-frame responses.
  The production adapter remains unavailable because string validation cannot
  pin DNS answers or constrain arbitrary JavaScript/subresource destinations.
- The Figma handoff exporter validates the exact API origin before adding a
  credential, strips credentials from asset requests, refuses API redirects,
  bounds downloads and redacts failure URLs.
- App lock/privacy shield and an app-owned privacy manifest are present. The
  manifest declares the app's local `systemUptime` timer use as `35F9.1`; the
  release gate validates every bundled manifest and requires the app, Firebase
  Messaging and WebRTC manifests to be present.

## Unclosed security gates

- Independent cryptographic review and Android↔iOS E2EE golden-vector/interoperability evidence.
- Authenticated, account-bound E2EE backend conformance and server-device
  cleanup are unverified. In particular, remote `resetCurrentDevice` remains
  blocked; only local key-first wipe is currently a qualified cleanup boundary.
- SQLite message/chat/draft payloads are not encrypted by an application-owned
  database key. Sandbox and iOS Data Protection mitigate local exposure, but
  at-rest encryption/key lifecycle and migration remain an explicit design
  and review item; secure-delete/checkpoint hardening does not change that and
  the product MUST NOT claim encrypted local storage.
- The local residue regression scans active database/WAL/SHM files; it cannot
  prove erasure from APFS snapshots, unallocated storage, host backups or
  forensic images.
- Navigation codec/cache APIs reject account IDs above the shared 160-byte
  policy, while the SQLite v10 table's structural CHECK still permits up to
  512 bytes. Raw/old 161...512-byte rows are non-activatable through public
  APIs but can remain until exact-account purge or a reviewed schema migration.
- Real-device Data Protection inspection before first unlock/while locked,
  including database, WAL/SHM, attachment outbox and temporary multipart files.
  CoreSimulator does not expose reliable `NSFileProtection` readback, so its
  bootstrap uses best-effort protection setting while preserving strict
  backup/directory/symlink checks; this exception is not device evidence.
- Push/VoIP killed-state, CallKit, notification-redaction and account-switch race matrix.
- Sentinel scans of logs, crash payloads, support exports and final archive.
- WKWebView DNS-rebinding/JavaScript-subresource isolation and hostile document
  corpus. Main-frame redirect, MIME/download and credential-auth policy now has
  deterministic local coverage, but that does not qualify production Mini App
  networking.
- Complete multi-account cache/browser/media/draft/call isolation suite.
- Signed archive entitlement/privacy-manifest/dependency/SBOM review.
- WebRTC upstream revision, reproducible build recipe, SBOM and signature; a
  pinned local XCFramework hash alone is insufficient provenance.
- Asset provenance/legal review for the Community UI Kit export.
- Approved remote feature-disable path and incident-response rehearsal. Наличие
  изолированных Phase A primitives не является работающим kill switch: нет
  единого generation/lease owner/current-token check, caller-independent
  clock/context/policy, cross-process cache↔Keychain transaction, logout replay
  watermark/tombstone, `openat`-family TOCTOU hardening, `UInt64` epoch и
  emergency `issued_at` policy, long-offline re-anchor, high-entropy
  binding/HMAC, production key/HSM/fetch/safe fallback, typed consumer
  transitions, staging drill или signed-device evidence. Backend support,
  production key и operational kill switch не подтверждены.

The full draft threat register is in [SECURITY_THREAT_MODEL_DRAFT.md](../Discovery/SECURITY_THREAT_MODEL_DRAFT.md).
