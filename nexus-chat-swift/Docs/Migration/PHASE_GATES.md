# Nexus Native Rewrite — Phase Gates

Status: PROVISIONAL  
Rule: a gate passes only on evidence, not on implementation claims

## 1. Gate decision record

Every gate review MUST record:

- gate ID and reviewed artifact versions;
- declared release scope and excluded features;
- evidence links for functional, contract, data, security, accessibility,
  localization, performance, migration, rollback, and operations;
- all open UNKNOWN, ASSUMPTION, risk, and bug IDs;
- named Product, iOS, Backend, Security, QA, Design, and Release approvals as
  applicable;
- decision: PASS, CONDITIONAL, or FAIL;
- conditions that prohibit cohort expansion;
- rollback owner and tested procedure.

CONDITIONAL never authorizes production activation of a conditionally blocked
feature. It may authorize reversible work on unrelated slices.

## 2. Universal gate invariants

All phase gates require:

1. No secrets in source, resources, logs, analytics, crash reports, or fixtures.
2. No unowned shared mutable state or unreviewed actor-isolation warning.
3. Stable domain IDs; no array-index identity.
4. Explicit account, data, event, navigation, overlay, transfer, and media
   resource ownership.
5. Cancellation and teardown on navigation, background, account switch, logout,
   revoke, and feature disable.
6. VoiceOver, Dynamic Type, Reduce Motion, Reduce Transparency, high contrast,
   and 44-point targets for critical flows.
7. Quantitative performance/resource results on the approved device matrix.
8. Typed feature flag, dependency checks, remote disable path, and rollback.
9. Accepted migration compatibility and integrity evidence for any touched data.
10. No unresolved UNKNOWN that blocks the activated architecture or feature.

## 3. Gate G0 — Discovery and containment

Required evidence:

- DISCOVERY_PACKET reaches accepted Discovery exit.
- APNs key B-001/R-001 is revoked/rotated, removed from repositories/artifacts,
  and secret-scanning CI is active.
- The Flutter toolchain is pinned and its build/tests are reproducible, or a
  named owner accepts a documented parity limitation. ASSUMPTION is not enough
  for release.
- Product priorities identify MUST, SHOULD, COULD, and OUT.
- U-001 minimum OS and U-002 theme policy are resolved.
- Authoritative Auth/basic chat/message API fixtures and realtime envelope
  evidence exist for foundation work.
- Production-representative data volumes and target devices are supplied or
  persistence remains provisional.
- Figma/reference assets and visual acceptance owner are identified.
- Staging, accounts, seeded data, CI/signing/flag-provider ownership have plans
  and blockers recorded.
- Flutter source, storage, auth, deep-link, and migration inventory exists.

FAIL conditions:

- Exposed secret is not contained.
- Production code is proposed using invented backend/security/data contracts.
- Legacy files would be overwritten or destructive migration is planned.

G0 authorizes:

- Reversible native scaffolds, mocks, captured-fixture contract tests, and
  benchmark prototypes only.

## 4. Gate G1 — Foundation readiness

Required evidence:

- ADR-0001 through ADR-0004 are reflected in code boundaries.
- Swift 6 complete concurrency checking passes for new targets.
- Package graph is acyclic and composition root has no Service Locator.
- Domain/DTO/persistence/UI models are separated.
- Typed API client works against accepted fixtures.
- Account/session, stable ID, event envelope, draft, transfer-state, route, and
  resource-lease protocols are reviewed.
- Persistence choice remains replaceable; schema/migrations have integrity and
  crash-resume tests against representative volume.
- Normal and protected file stores are physically/logically separated.
- Design tokens and native/fallback components pass snapshots, accessibility,
  and an initial glass/resource budget.
- Diagnostics/signposts redact sensitive values.
- Migration readers are copy-only and do not delete legacy state.

FAIL conditions:

- U-003/U-004 contracts are replaced by permissive guessing.
- Tokens/keys are stored outside the approved secure boundary.
- A UI view performs network, database, file, crypto, AVFoundation, or WebKit
  work directly.
- A package or runtime ownership cycle exists.

G1 authorizes:

- The flagged Auth/App Shell/Chat List/basic text vertical slice in staging and
  internal builds.

## 5. Gate G2 — Core vertical slice parity

Required evidence:

- Auth registration, login, profile setup, session restore/refresh/revoke,
  Keychain migration, and rollback tests pass.
- Transport failure does not log out a valid session; invalid/revoked
  credentials do.
- Account switch cannot mix tokens, chats, drafts, overlays, push state, or
  routes.
- Chat rows start closed, one row opens at most, vertical scrolling wins after
  directional lock, and tap always opens the intended chat.
- Invisible overlays cannot intercept chat taps.
- Peek/prefetch does not advance read state.
- Basic text pagination, optimistic send, acknowledgement, retry, duplicate and
  out-of-order handling pass.
- Draft survives navigation/background/relaunch and remains account/chat scoped.
- Deep links validate auth, account, access, app lock, and route availability.
- Core flow passes localization/accessibility and target-device latency/FPS/
  memory gates.
- Remote kill switch and core rollback rehearsal succeed without credential,
  draft, message, or read-state loss.

Hard blockers:

- Any chat does not open.
- Duplicate message or lost draft.
- Auth/account isolation leak.
- Migration deletes the only usable credential.
- Overlay blocks tap or UI hangs.

G2 authorizes:

- Controlled internal/TestFlight core cohort and work on renderer/transfer/media.

## 6. Gate G3 — Renderer, transfer, and media readiness

Required evidence:

- SwiftUI, UICollectionView, and hybrid renderer benchmark is documented; the
  selected implementation passes 1k/10k/100k tests on target devices.
- Inserts, edits, deletes, reactions, transfer progress, and pagination preserve
  scroll anchors without whole-list invalidation.
- Persistent outbox/transfer checkpoints survive kill/relaunch/background and
  do not create duplicate bubbles/uploads.
- Upload progress is distinct from server submission, delivery, and read.
- Cancel/retry semantics before and after server acceptance are verified.
- File streaming, checksums, resume, Range/ETag/signed URL behavior and
  deduplication match backend fixtures.
- Voice/video-note pause, resume, interruption, route change, crash recovery,
  final composition, and upload pass on real devices.
- One resource arbiter prevents duplicate players, camera sessions, audio
  sessions, PiP, and transfers.
- Low Power, Low Data, thermal, memory pressure, VoiceOver, and Reduce Motion
  behavior pass.
- Per-slice rollback drains/reconciles server-accepted work without duplication.

Hard blockers:

- Transfer or recording cannot recover.
- Duplicate player/camera/transfer ownership.
- Memory leak, baseline FPS failure, crash, hang, or thermal runaway.
- Full-resolution list decode or unbounded cache.

G3 authorizes:

- Canary expansion for individually passing media slices and advanced
  messaging development.

## 7. Gate G4 — Advanced messaging and social readiness

Required evidence:

- Replies, quotes, threads, forwarding, message revisions, and reactions
  preserve stable source IDs and access rules.
- Unicode/grapheme ranges, immutable quote snapshots, revision conflict, source
  loading/highlight, and notification reasons pass.
- Protected and one-time content cannot forward, save, share, seek, replay,
  speed-change, enter general cache, or enter PiP.
- Atomic one-time lease/device claim and multi-device consumed/delete tests pass.
- Crash/background/interruption never grants a second one-time view.
- Story expiry/privacy/viewers/reply references and resumable upload pass.
- Story/profile media use resource leases and never create multiple active
  players.
- Contacts permission/privacy and group/channel role/moderation decisions are
  backend-authoritative.
- Rollback is fail-closed for protected features and preserves message/story/
  profile identity for ordinary features.

Hard blockers:

- One-time replay or protected-content leak.
- Broken reply/thread source link or changed message ID after edit.
- Client-inferred role/privacy permission.
- Multiple story/profile players or unreleased camera.

G4 authorizes:

- Canary expansion for each passing advanced/social slice.

## 8. Gate G5 — Workspace, operations, calls, settings, and entitlement readiness

Required evidence:

- Search respects account/privacy scope and local/server source labels.
- Downloads deduplicate tasks and distinguish history clearing from file
  deletion.
- Quick View sanitizes content and never bypasses paywalls/access controls.
- Documents are read-only unless separately approved and never run macros or
  scripts.
- Twitch uses official embed/API paths only.
- PiP uses AVPictureInPictureController and stops on protected/revoked access.
- Inactive browser/document tabs suspend within the accepted resource budget.
- Scheduler uses durable occurrence IDs, documented IANA timezone/DST behavior,
  and effectively-once deduplication.
- Mute does not mark read; preview does not read; notification reasons and exact
  readers are server-authoritative and privacy-aware.
- Active-device revoke, privacy settings, and account cleanup pass multi-device
  tests.
- Backend entitlements are the sole rights source; purchase path has product/
  legal approval.
- Calls pass only after U-010 resolves the RTC/signaling owner and CallKit/
  background/audio/network tests pass.

Hard blockers:

- Paywall/DRM/protected-content bypass.
- Document script execution.
- Duplicate scheduled occurrence.
- Hardcoded entitlement.
- Calls enabled while U-010 is unresolved.

G5 authorizes:

- Individually passing slices to join the declared release candidate.

## 9. Gate G6 — Launch readiness

Required evidence:

- Every MUST feature maps to module, implementation, backend dependency, tests,
  metric, accessibility, security, migration, flag, owner, status, and rollback.
- All declared release-scope gates G2–G5 pass.
- CI matrix and sanitized fixtures are reproducible.
- Real-device performance, crash, hang, memory, battery, network, GPU, and
  thermal reports pass accepted targets.
- Threat model/security review and privacy manifests are current.
- Entitlements, signing, associated domains, push/VoIP, background modes, and
  App Store declarations are justified and verified.
- Database/Keychain/files/settings/drafts migration rehearsal passes with
  backups, interruption, resume, downgrade/compatibility behavior, and rollback.
- Canary and staged-cohort dashboards, alerts, flag provider, and kill switches
  work under U-014’s accepted resolution.
- No P0/P1 launch blocker is open.

GO is prohibited when evidence is MISSING, DRAFT, or based only on ASSUMPTION.

## 10. Gate G7 — Old-code deletion

G7 occurs after launch and is intentionally separate from G6.

Required evidence:

- General-availability stability and data-integrity monitoring meet the accepted
  observation criteria.
- Rollback window is explicitly closed by Product, iOS, Backend, Security, QA,
  and Release.
- No active cohort requires the Flutter path or legacy-readable data.
- Support/export/legal requirements for old data are complete.
- Legacy credential/draft/file cleanup is idempotent, tested, and separately
  approved.
- Repository history remains available as audit evidence; secret removal is
  handled through approved security procedures.

Until G7 passes, old code and rollback-compatible legacy data MUST remain.

