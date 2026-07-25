# Nexus Native Rewrite — ADR Index

Status: ACTIVE  
Rule: architecture changes require an ADR before implementation becomes
production-authoritative

## 1. Existing ADRs

| ID | Decision | Status | File | Primary consequences |
| --- | --- | --- | --- | --- |
| ADR-0001 | Side-by-side native strangler rewrite | Accepted for development, not rollout | ../Architecture/ADR-0001-native-strangler.md | Flutter remains canonical; typed legacy/shadow/canary/native paths; no destructive migration before parity |
| ADR-0002 | Swift package boundaries and actor ownership | Accepted for foundation | ../Architecture/ADR-0002-swift-modules-and-concurrency.md | Swift 6 strict concurrency; protocol boundaries; composition root; small initial target set |
| ADR-0003 | Versioned SQLite behind repositories | Provisional; blocked by U-006/U-009 | ../Architecture/ADR-0003-persistence.md | WAL, account scope, tombstones, resumable migration; direct SQLite versus GRDB remains open |
| ADR-0004 | System-first Liquid Glass control layer | Accepted | ../Architecture/ADR-0004-liquid-glass.md | Flat content, glass controls, iOS 26 native path, older-OS fallback, accessibility/performance budget |

AUTH_VERTICAL_SLICE.md is a feature architecture contract, not currently an ADR.
Its durable account/session and Keychain decisions require the proposed ADRs
below before production activation.

## 2. Required proposed ADRs

| Proposed ID | Decision required | Inputs/blockers | Must exist before |
| --- | --- | --- | --- |
| ADR-0005 | Native minimum OS, device eligibility, iPad/landscape support, availability policy | U-001, installed-base/product evidence | App target and design-system freeze |
| ADR-0006 | Theme policy: dark-first, dual theme, or light-first | U-002, U-011, accessibility review | Visual acceptance/component freeze |
| ADR-0007 | Account/session model, Auth state machine, Keychain classes, Flutter credential migration, logout/revoke cleanup | AUTH_VERTICAL_SLICE, U-003, U-007, U-015 | native_auth_v1 canary |
| ADR-0008 | Typed REST contract/version/error/idempotency policy | U-003/U-005, captured fixtures | Native network writes |
| ADR-0009 | Realtime envelope, ordering, replay, acknowledgement, reducer ownership | U-004/U-005 | Native realtime activation |
| ADR-0010 | Persistence production implementation, encryption-at-rest boundary, backup/downgrade compatibility | ADR-0003, U-006/U-007/U-009 | Schema freeze and user migration |
| ADR-0011 | Offline-first sync, outbox, tombstones, conflict resolution, draft versioning | ADR-0008/0009/0010 | Basic messaging canary |
| ADR-0012 | Typed feature flags, cohort assignment, remote kill switch, safe transition boundaries | U-014, Feature Flag Catalog | External cohort |
| ADR-0013 | Navigation/deep-link/push-route model and account/access validation | Product IA, schemes/domains, Auth model | App Shell canary |
| ADR-0014 | App-wide media resource arbiter and audio-session policy | R-008, media/call requirements | Voice/video/story/call canary |
| ADR-0015 | Unified transfer identity, scheduler, background session, file/checkpoint lifecycle | U-003/U-005, upload/download fixtures | Media send/download canary |
| ADR-0016 | Message renderer choice from SwiftUI/UIKit/hybrid benchmark | U-006/U-013, device matrix | Full renderer implementation |
| ADR-0017 | Protected/one-time lease, key hierarchy, cache and capture policy | U-008/U-009, threat model | Ephemeral feature activation |
| ADR-0018 | Visual overlay ownership, morph/snapshot/dust budgets and cleanup | ADR-0004, performance targets | Advanced animation activation |
| ADR-0019 | Browser/document/Twitch/PiP resource and protected-content policy | Security/legal/product inputs | Workspace canary |
| ADR-0020 | Backend scheduling, occurrence idempotency, timezone/DST semantics | U-005, backend fixtures | Scheduling canary |
| ADR-0021 | RTC/call engine, signaling, CallKit/VoIP, audio/video resource ownership | U-010, backend/security review | Calls implementation/canary |
| ADR-0022 | Entitlement and purchase path, restore, region/store policy | R-014, U-015, business/legal | Subscription canary |
| ADR-0023 | Observability, MetricKit, log/analytics/crash redaction and retention | U-013/U-015 | External telemetry |
| ADR-0024 | Migration compatibility window, dual-read/write exceptions, rollback and old-code deletion | U-007/U-014, migration rehearsal | TestFlight data migration |

Proposed numbers reserve an index only; their files do not yet exist. An ADR is
not accepted until its actual file contains context, alternatives, decision,
consequences, security, migration, rollback, tests, and approval evidence.

## 3. ADR dependency order

1. ADR-0005/0006 settle platform and visual eligibility.
2. ADR-0007/0008/0009 establish identity and contracts.
3. ADR-0010/0011 establish data and sync.
4. ADR-0012/0013 establish controlled activation and navigation.
5. ADR-0014/0015/0016 establish media resources, transfer, and renderer.
6. ADR-0017–0022 govern security-sensitive and advanced features.
7. ADR-0023/0024 govern operations, migration, and deletion.

Independent ADRs may be drafted in parallel, but acceptance cannot bypass their
input dependencies.

## 4. When a new ADR is mandatory

Create a new ADR before:

- adding or splitting a public Swift target;
- changing data/event/account ownership;
- changing a stable domain ID or backend contract;
- choosing a concrete database, crypto, RTC, transfer, browser, or media engine;
- introducing a mutable app-wide coordinator;
- changing minimum OS, navigation IA, theme policy, entitlement source, payment
  path, privacy/retention policy, or background capability;
- adding a dual-write path or destructive migration;
- weakening a security/accessibility/performance invariant;
- removing a rollback path or old implementation.

Implementation detail within an accepted boundary may use a short design note
instead, but cannot contradict the ADR.

## 5. ADR status vocabulary

- PROPOSED: alternatives and evidence are still being gathered.
- PROVISIONAL: selected for reversible development; blocked for production by
  named UNKNOWN/risk.
- ACCEPTED FOR FOUNDATION: safe for non-user-authoritative infrastructure.
- ACCEPTED: authoritative for its declared scope.
- SUPERSEDED: replaced by a linked ADR with migration consequences.
- REJECTED: retained as decision history.

ASSUMPTION never equals ACCEPTED.

## 6. ADR acceptance checklist

- Problem and decision scope are explicit.
- At least credible alternatives and “do nothing” are evaluated.
- UNKNOWN/ASSUMPTION/risk IDs are linked.
- Module, data, event, actor, resource, and account ownership are defined.
- Backend/platform/security/privacy/accessibility/performance impacts are
  recorded.
- Migration, rollout, rollback, observability, and deletion consequences are
  recorded.
- Compile/test/benchmark or fixture evidence supports the decision.
- Required owners from OWNERSHIP_MAP.md approve.

