# Nexus Native Swift Release Roadmap

Status: PROVISIONAL — no dates or duration estimates; cohort infrastructure and
owners are UNKNOWN under U-014

## 1. Release model

The roadmap advances evidence and audience, not a calendar. A stage begins only
after its entry gate passes and may remain limited indefinitely while a blocker
is open. Features not ready for a stage remain disabled or on the verified
legacy path.

Native release follows:

    developer/CI
      → internal foundation preview
      → internal core dogfood
      → controlled TestFlight core canary
      → media and advanced slice canaries
      → full release candidate
      → staged App Store rollout
      → general availability
      → separate old-code deletion gate

## 2. Cohort vocabulary

| Cohort | Purpose | Data authority |
| --- | --- | --- |
| CI/mocks | Deterministic unit, contract, migration, UI, accessibility, and performance checks | Fixtures only |
| Developer | Local integration and diagnostics | Debug/staging only |
| Internal dogfood | Staff workflows and instrumentation | Staging or explicitly approved internal production cohort |
| Internal TestFlight | Signing, push, background, migration, device matrix | Controlled eligible accounts |
| External TestFlight | Real-world canary after all required gates | Explicit account/feature cohort |
| Staged App Store | Controlled production expansion | Native only for eligible flagged slices |
| General availability | Accepted release scope | Native authoritative; rollback remains during window |

Exact cohort eligibility, size, remote provider, dashboards, and alerts are
UNKNOWN and must be resolved under U-014. This document intentionally supplies
no invented percentages or durations.

## 3. Roadmap stages

### R0 — Containment and reproducibility

Entry:

- Current repository available.

Scope:

- APNs key containment, secret scanning, pinned Flutter baseline, discovery,
  product priority, fixtures, baseline instrumentation, ownership assignment.

Audience:

- CI and developers.

Exit:

- Gate G0.

Rollback:

- Revert optional diagnostics configuration; no native user path exists.

### R1 — Native foundation preview

Entry:

- G0 passes.

Scope:

- Swift packages, contract harness, domain/ID/event models, security boundary,
  provisional persistence, feature flags, diagnostics, design system, Auth/App
  Shell scaffolds against fixtures.

Audience:

- CI and developers; internal preview only with non-authoritative data.

Required monitoring:

- Build/concurrency warnings, test determinism, contract mismatches, migration
  integrity, component snapshots, accessibility, compile/resource budgets.

Exit:

- Gate G1.

Rollback:

- Disable native composition; discard only disposable test stores.

### R2 — Core internal dogfood

Entry:

- G1; Auth/basic chat staging contracts and seeded accounts available.

Scope:

- Native Auth/registration/session, App Shell, account switch, Chat List, open
  chat, basic text pagination/send, durable draft, basic realtime.

Audience:

- Internal dogfood with explicit eligible accounts.

Required monitoring:

- Auth success/error/refresh without PII; account isolation; chat tap latency;
  overlay/gesture failures; duplicate sends; draft recovery; realtime gaps;
  crash/hang/memory/FPS.

Exit:

- G2 evidence plus successful RB-AUTH, RB-SHELL, RB-CHATLIST, and RB-TEXT
  rehearsals.

Rollback:

- Core flags to legacy; preserve legacy-readable credentials and reconcile
  native outbox/event cursor.

### R3 — Controlled core TestFlight canary

Entry:

- R2 exit; CI/signing/push/remote flags/dashboards operational.

Scope:

- Same core slice; no automatic inclusion of media or advanced features.

Audience:

- Internal TestFlight, then external TestFlight only after explicit gate review.

Required monitoring:

- Migration success/integrity, session revoke/logout, push/deep links, cold/warm
  launch, tap/send latency, duplicate/lost events, drafts, data volume, battery,
  crash/hang, accessibility reports, support incidents.

Exit:

- Core metrics meet accepted targets across the cohort and rollback remains
  verified. Numeric thresholds are UNKNOWN until U-013/U-014 are resolved.

Rollback:

- Remote kill switches; release rollback if app-level safety is affected.

### R4 — Transfer and media canaries

Entry:

- G2; each selected media slice passes G3.

Scope:

- Renderer, composer, transfer/downloads, attachments, voice, video notes, media
  editor in independent flag cohorts.

Audience:

- Internal dogfood → internal TestFlight → approved external TestFlight per
  slice.

Required monitoring:

- Outbox/transfer recovery, duplicate task/message, throughput, signed URL
  refresh, file integrity, storage, memory, battery, thermal, recorder recovery,
  audio/camera/player lease count, 1k/10k/100k renderer performance.

Exit:

- G3 for every release-scoped slice and successful mapped rollbacks.

Rollback:

- Pause/drain/reconcile transfers; preserve sources/checkpoints/drafts; disable
  only the failing slice.

### R5 — Advanced messaging and social canaries

Entry:

- G3; selected feature contracts/security policies pass G4.

Scope:

- Replies, quotes, threads, reactions, forwarding, one-time/disappearing media,
  stories, profiles, status, contacts, groups, channels.

Audience:

- Separate feature cohorts. Ephemeral media uses a security-approved cohort and
  has no insecure fallback.

Required monitoring:

- Reference integrity, thread cursors, privacy/attribution, one-time lease and
  consumption, protected cache/share/PiP denial, story expiry/privacy, player
  leases, role/moderation authorization.

Exit:

- G4 for every release-scoped slice; no protected/ephemeral exception.

Rollback:

- Ordinary features revert after event reconciliation; protected/ephemeral
  features fail closed.

### R6 — Workspace, operations, settings, entitlement, and calls canaries

Entry:

- Dependencies pass G3/G4; each selected slice passes G5.

Scope:

- Search, downloads, browser, Quick View, documents, Twitch, playback/PiP,
  scheduling, notifications/read details, settings/devices, subscriptions, and
  calls only if U-010 is resolved.

Audience:

- Independent internal/TestFlight cohorts.

Required monitoring:

- Privacy-scoped search, tab/resource memory, sanitization/paywall protection,
  document safety, PiP revoke, schedule deduplication/DST, push reasons, reads,
  device revoke, entitlement source, CallKit/RTC quality and recovery.

Exit:

- G5 for each included slice. A blocked slice remains disabled and is explicitly
  excluded from the candidate.

Rollback:

- Per-slice flags; preserve backend-authoritative schedules/settings/
  entitlements/sessions and stop protected playback/calls safely.

### R7 — Full release candidate and migration rehearsal

Entry:

- G2–G5 pass for the declared MUST release scope.

Scope:

- Full parity trace, real-device matrix, security review, accessibility/
  localization matrix, production-like migration and rollback rehearsal,
  signing/entitlements/privacy/background-mode audit.

Audience:

- Internal TestFlight and approved release-candidate cohort.

Required monitoring:

- All final launch metrics and data-integrity comparisons; no P0/P1 blocker.

Exit:

- Gate G6 GO decision.

Rollback:

- Release decision tree and all feature kill switches tested.

### R8 — Staged App Store rollout

Entry:

- G6 GO; App Store review/metadata/privacy/signing accepted.

Scope:

- Only the declared and passing release scope. Flags remain capable of disabling
  individual slices without corrupting migration state.

Audience:

- Approved staged cohorts, then broader cohorts only after evidence review.

Expansion decision inputs:

- Crash/hang/session health;
- auth and migration integrity;
- chat-open/tap/send/draft health;
- duplicate/lost event and transfer health;
- memory/FPS/battery/thermal/network;
- privacy/security/accessibility/support incidents;
- rollback readiness.

Rollback:

- Feature kill switch for isolated defects; release rollback for app-level,
  migration, auth/account, data, or security defects.

Exit:

- All approved cohorts meet accepted criteria with no P0/P1 blocker.

### R9 — General availability with rollback window

Entry:

- R8 expansion accepted.

Scope:

- Native client authoritative for the declared release scope; unsupported or
  unresolved features remain explicitly disabled/out-of-scope.

Required operations:

- Continue dashboards, alerts, contract drift detection, migration integrity,
  support triage, security review, and rollback readiness.

Exit:

- A separate Gate G7 decision. General availability does not automatically
  authorize legacy deletion.

### R10 — Old-code and compatibility cleanup

Entry:

- G7 passes.

Scope:

- Remove obsolete flags, fallback code, legacy migration readers/data, and
  dual-run instrumentation only through explicit ADRs and tested cleanup.

Audience:

- General availability after cleanup validation.

Rollback:

- Cleanup itself has a backup/integrity plan. Repository audit history remains.

## 4. Release-scope rules

- A product feature is not included merely because a module compiles.
- MUST scope is accepted by Product and traced in FEATURE_TO_MODULE_MATRIX.md.
- A feature blocked by backend, security, legal, migration, or platform evidence
  remains disabled; it does not block unrelated slices unless it is a release
  MUST.
- Excluded features retain explicit status, owner, reason, and later gate.
- Calls remain disabled while U-010 is unresolved.
- Ephemeral media remains disabled while U-008/U-009 are unresolved.
- StoreKit is not introduced without a separate product/legal ADR.

## 5. Monitoring and decision loop

For every canary/staged cohort:

1. Snapshot app version, schema, flags, account eligibility, backend/event
   versions, and target device/OS.
2. Compare accepted metrics and integrity signals to the baseline.
3. Triage P0/P1 immediately; stop expansion while evidence is incomplete.
4. Execute the mapped rollback at a safe state-machine boundary.
5. Preserve sanitized diagnostics and reconcile server/local operations.
6. Record PASS, HOLD, or ROLLBACK with owners and evidence.

Metrics thresholds are deliberately not invented. U-013 and the accepted
Performance Architecture must provide device-specific values.

## 6. App Store and platform checklist

Before R8:

- bundle ID, schemes, versioning, associated domains, deep-link schemes, and
  Keychain compatibility reviewed;
- APNs/VoIP keys, environments, extensions, entitlements, and background modes
  justified and tested on real devices;
- privacy manifest/labels, tracking declarations, export encryption, account
  deletion/export, age/consent, retention, and subscription language approved;
- official Twitch/embed and browser/document policies verified;
- accessibility/localization metadata and support routes complete;
- signing, notarized CI artifacts where applicable, TestFlight groups, remote
  flags, dashboards, alerts, on-call, and support runbooks operational.

## 7. Roadmap acceptance

This roadmap becomes ACCEPTED when named Product, iOS, Backend, Security, QA,
Design, Performance, Legal, Support, and Release owners approve the gate order,
cohort model, metrics source, feature scope, rollback authority, and old-code
deletion separation. Names and infrastructure are currently UNKNOWN.
