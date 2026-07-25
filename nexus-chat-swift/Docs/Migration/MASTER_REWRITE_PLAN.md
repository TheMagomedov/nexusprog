# Nexus Native Swift Master Rewrite Plan

Status: PROVISIONAL — planning is authorized; production activation and rollout are not  
Snapshot date: 2026-07-15  
Scope: Apple client only

## 1. Authority and inputs

This plan implements the strangler strategy from ADR-0001 and the prompt-pack
Master Plan. It consumes:

- ../Discovery/DISCOVERY_PACKET.md
- ../Discovery/CONSTRAINTS.md
- ../Discovery/KNOWN_BUGS.md
- ../Discovery/PERFORMANCE_BASELINE.md
- ../Discovery/RISK_REGISTER.md
- ../Discovery/UNKNOWN_REGISTER.md
- ../Discovery/PROMPT_REQUIREMENTS_TRACEABILITY.md
- ../Architecture/ADR-0001-native-strangler.md
- ../Architecture/ADR-0002-swift-modules-and-concurrency.md
- ../Architecture/ADR-0003-persistence.md
- ../Architecture/ADR-0004-liquid-glass.md
- ../Architecture/AUTH_VERTICAL_SLICE.md

The current Discovery Packet is IN_PROGRESS. Therefore this document is a
controlled plan, not proof that any feature has backend parity or production
approval.

## 2. Verified starting point

- The Flutter client remains the canonical executable specification and MUST
  remain unchanged until native parity and rollback are proven.
- The native client is isolated under nexus-chat-swift and uses Swift 6 strict
  concurrency.
- The installed toolchain is Xcode 26.5 and Swift 6.3.2.
- The legacy deployment target is iOS 13.0; the native minimum OS is UNKNOWN
  under U-001.
- The repository demonstrates a broad product surface, but file presence does
  not prove end-to-end backend support.
- REST, realtime, and call-signaling addresses are client-derived. Schemas,
  versions, idempotency, rate limits, and fixtures remain UNKNOWN under
  U-003–U-005.
- The legacy build and test baseline is not reproducible because the recorded
  Flutter SDK path is missing.
- APNs private-key exposure B-001/R-001 is a Phase 0 stop-ship issue.
- Persistence ADR-0003 is provisional and blocked for production by U-006 and
  U-009.
- Native Auth has a dedicated vertical-slice contract, but its client-derived
  API shapes require authoritative fixtures.

## 3. Program objectives

1. Preserve existing accounts, credentials where safely migratable, drafts,
   message and thread identity, read state, reactions, deep links, and files.
2. Deliver a native Swift client through independently releasable vertical
   slices, never through a big-bang replacement.
3. Make data, event, media-resource, and navigation ownership explicit.
4. Establish offline-first, duplicate-safe, out-of-order-safe behavior before
   enabling native realtime or durable send.
5. Use Nexus Liquid Black with system-first Liquid Glass on the control layer
   and an accessible fallback on the approved older OS range.
6. Require measured functional, security, accessibility, migration, and
   performance evidence before each cohort expansion.
7. Preserve a tested rollback path until the old-code deletion gate is
   explicitly accepted.

## 4. Non-goals

- Rewriting web or Android in Swift. Product scope remains UNKNOWN under U-016.
- Replacing audited codecs, RTC, cryptography, or Apple frameworks merely to
  claim “all Swift.”
- Inventing backend features, event semantics, E2EE, StoreKit, or legal policy.
- Changing information architecture without product approval.
- Deleting the Flutter implementation during the first native rollout.
- Assigning dates or duration without team-capacity evidence.

## 5. Bounded contexts and workstreams

| Workstream | Logical bounded contexts | Primary evidence |
| --- | --- | --- |
| Program control | Discovery, flags, diagnostics, quality gates, release | Prompt 0 artifacts, flags, dashboards, gate records |
| Foundation | Core, Domain, Concurrency, Logging, Feature Flags, Testing Support | ADR-0002, package graph, compile and concurrency checks |
| Contracts | Networking DTOs, API contracts, realtime envelopes, push contracts | Versioned fixtures and contract tests |
| Data | Persistence, repositories, sync, drafts, search index, migrations | ADR-0003, integrity and chaos tests |
| Security | Keychain, session, crypto boundaries, protected stores, redaction | Threat model, key map, security tests |
| Experience foundation | Design system, accessibility, motion, app shell, navigation | ADR-0004, snapshots, route tests |
| Identity | Registration, login, refresh, multi-account, app lock, active sessions | AUTH_VERTICAL_SLICE and backend fixtures |
| Messaging | Chat list, chat, renderer, composer, replies, threads, reactions | Parity fixtures, UI and performance tests |
| Transfer and media | Upload/download, attachments, voice, video notes, editor, ephemeral | Durable state machines, resource budgets, interruption tests |
| Social | Stories, profile, status, contacts, groups, channels | Privacy/role contracts and end-to-end tests |
| Workspace | Search, downloads, browser, Quick View, documents, Twitch, playback, PiP | Security policy, restoration, resource tests |
| Operations | Scheduling, notifications, read receipts, settings, entitlements | Backend-authoritative policy and multi-device tests |
| Communications | Calls and group calls | RTC contract and engine decision; blocked by U-010 |

The package topology starts small per ADR-0002. A logical bounded context does
not become a separate Swift target until its public API is stable and the split
does not introduce cycles or unjustified compile cost.

## 6. Critical path

1. Contain B-001 and restore a reproducible legacy baseline for parity.
2. Resolve minimum OS/theme policy and obtain authoritative API/event fixtures.
3. Accept foundation, account identity, persistence, security, and migration
   boundaries.
4. Build the flagged Auth → App Shell → Chat List → Basic Text vertical path.
5. Add durable outbox/transfer before advanced composer and media activation.
6. Add advanced messaging and social slices only after stable message identity,
   sync, and resource arbitration.
7. Add workspace, scheduling, calls, settings, and entitlements only when their
   backend/platform policy gates pass.
8. Run dual-read/shadow comparison, migration rehearsal, performance hardening,
   canary, staged rollout, and final parity audit.

Parallel work is permitted only when teams do not create competing ownership of
the same data, event stream, media resource, navigation route, or migration.

## 7. Phase plan

### Phase 0 — Discovery completion, containment, and instrumentation

Entry:

- Existing repository and prompt pack are available.

Work:

- Rotate/revoke and remove the exposed APNs credential; add secret-scanning.
- Restore a pinned Flutter toolchain and reproducible build/test baseline.
- Capture sanitized API and realtime fixtures, build/crash/hang evidence, and
  production-representative data-volume evidence.
- Assign product priorities and owners.
- Resolve U-001 and U-002 or explicitly block affected implementation.
- Establish typed feature-flag semantics, diagnostics, signposts, and baseline
  dashboards.
- Create the Flutter source/storage/auth migration inventory.

Backend/release dependencies:

- U-003–U-005, U-012, U-014, and the APNs rotation owner.

Migration:

- Read-only inventory. No destructive migration and no deletion of legacy
  Keychain, UserDefaults, JSON, database, or files.

Quality evidence:

- Reproducible legacy build/tests, sanitized fixtures, secret scan, baseline
  measurements, accepted Discovery exit record.

Audience:

- Developers and CI only.

Rollback:

- No user-facing native path exists. Revert instrumentation configuration while
  preserving captured evidence.

Exit:

- Gate G0 in PHASE_GATES.md passes. All architecture-blocking UNKNOWN entries
  have answers and owners; B-001 is contained.

### Phase 1 — Reversible native foundation

Entry:

- G0 passes.

Work:

- Establish Swift 6 packages, protocols, composition root, typed flags,
  diagnostics, networking fixture harness, security boundary, provisional
  SQLite repository boundary, and system-first design system.
- Define account/session model, route model, ID model, event envelope, draft
  model, minimal transfer model, and resource-arbiter protocols.
- Implement non-production App Shell and Auth scaffolds against mocks and
  captured fixtures.
- Create migration readers that do not delete or mutate legacy state.

Backend dependencies:

- Contract fixtures for Auth and basic chats/messages.

Migration:

- Shadow/read-only probes and exportable integrity reports. Native writes remain
  isolated from legacy state.

Quality evidence:

- Compile-ready packages; strict-concurrency clean build; unit/contract/
  migration-read tests; design snapshots; accessibility checks; initial
  performance instrumentation.

Flags/audience:

- Internal foundation switches only; developers and CI.

Rollback:

- Disable native composition and delete only disposable native test stores.
  Legacy state remains authoritative.

Exit:

- Gate G1 passes. ADRs and public contracts are accepted for the first vertical
  slice; no production data migration has occurred.

### Phase 2 — Auth, App Shell, Chat List, and basic text vertical slice

Entry:

- G1 passes; staging and seeded accounts exist under U-012.

Work:

- Implement Auth/registration/session bootstrap and one-time Keychain migration.
- Implement account-aware App Shell, deep links, app lock, and state restoration.
- Implement Chat List, search/archive basics, safe row interaction, open-chat
  navigation, paged text messages, text composer, durable draft, and basic send.
- Implement native data ownership only for the flagged cohort and preserve
  legacy-readable credentials during the rollback window.

Backend dependencies:

- Auth fixtures and errors; chat/message pagination; send idempotency; basic
  realtime envelope and read semantics.

Migration:

- Copy-verify-commit credential migration; shadow comparison for chat/message
  reads; no destructive legacy cleanup.

Quality evidence:

- Auth state-machine tests; every chat-list regression test; text-message
  duplicate/out-of-order tests; draft relaunch; deep-link/account validation;
  VoiceOver/Dynamic Type; oldest-device tap/FPS/memory evidence.

Flags/audience:

- native_auth_v1, native_app_shell_v1, native_chat_list_v1,
  native_basic_messaging_v1. Internal dogfood, then approved TestFlight cohort.

Rollback:

- Route launches back to the legacy build/path; retain verified legacy
  credentials and drafts; stop native event ownership; reconcile native outbox
  before fallback.

Exit:

- Gate G2 passes. Chats always open, no swipe actions appear without a gesture,
  no overlay blocks tap, no duplicate text message or lost draft is observed,
  and rollback is rehearsed.

### Phase 3 — Renderer, composer, transfer, attachments, voice, and video notes

Entry:

- G2 passes; stable message identity and send idempotency are accepted.

Work:

- Benchmark and select SwiftUI, UICollectionView, or hybrid renderer.
- Implement full composer, unified transfer, downloads, attachments, voice,
  video notes, media editor basics, and app-wide media-resource arbitration.
- Persist outbox and transfer checkpoints; isolate progress from delivery/read.

Backend dependencies:

- Upload sessions, range/ETag/resume, signed-URL refresh, media processing,
  asset identity, revision, and delete semantics.

Migration:

- Native drafts/transfers use versioned stores. Any legacy import is copy-first,
  idempotent, and independently rollback-tested.

Quality evidence:

- 1k/10k/100k renderer tests; background/relaunch/interruption transfers;
  recorder pause/resume/crash recovery; route/audio-session tests; memory,
  battery, thermal, accessibility, and Low Power/Data evidence.

Flags/audience:

- Renderer, composer, transfer, attachment, voice, and video-note flags expand
  independently after dependency validation.

Rollback:

- Stop new native sends; drain or reconcile accepted server messages; retain
  local source files/checkpoints; fall back per slice without duplicating
  bubbles or uploads.

Exit:

- Gate G3 passes. Transfer and recording recovery, player/camera ownership, and
  target performance are proven.

### Phase 4 — Advanced messaging and social

Entry:

- G3 passes; message revision/reference and privacy capabilities are verified.

Work:

- Replies, exact quotes, threads, reactions, flexible forwarding, advanced
  media editing, one-time/disappearing media, stories, profiles, status,
  contacts, groups, channels, roles, and moderation-supported surfaces.

Backend dependencies:

- Thread/read cursors, revision/hash validation, forwarding attribution,
  protected-content policy, atomic one-time lease/device claim, story expiry/
  privacy, authoritative roles.

Migration:

- Preserve message IDs, references, reaction state, thread links, privacy
  metadata, story IDs, and protected-store isolation.

Quality evidence:

- Multi-device and chaos tests; Unicode quote ranges; source navigation;
  protected forward/share denial; one-time crash/background behavior; one
  active story/profile player; privacy and role tests.

Flags/audience:

- Each advanced context remains independently disabled unless its backend and
  security gates pass.

Rollback:

- Fail closed for protected/ephemeral features. Other slices revert to legacy
  reads after event ownership and pending operations are reconciled.

Exit:

- Gate G4 passes. No one-time replay, protected-content leak, lost source link,
  or privacy/role inference remains.

### Phase 5 — Workspace, operations, calls, settings, and subscriptions

Entry:

- G4 passes for dependencies used by each selected slice.

Work:

- Global/local search, downloads, browser/Quick View, documents, Twitch,
  playback speed, system PiP, scheduling, mute, read details, settings/privacy,
  active devices, subscriptions, calls, and group calls.

Backend/platform dependencies:

- Search, browser, scheduling and notification contracts; device-session
  revoke; backend entitlements; approved payment policy; RTC engine/signaling;
  platform entitlement/background-mode review.

Migration:

- Restore workspace/settings state only where schemas and privacy allow.
  Backend remains authority for entitlements, sessions, schedules, reads, and
  privacy.

Quality evidence:

- Paywall/protected-content tests; document macro/script denial; system PiP;
  browser/resource suspension; DST/idempotent scheduling; multi-device mute/
  reads; revoke; entitlement; call interruption/network tests.

Flags/audience:

- Slice-specific canaries. Calls remain off while U-010 is unresolved.

Rollback:

- Disable individual workspace/operations slices; preserve backend state;
  restore source navigation; terminate protected PiP/playback on revoke.

Exit:

- Gate G5 passes for every enabled slice; unresolved slices remain disabled and
  explicitly OUT of the release cohort.

### Phase 6 — Full parity, hardening, and staged rollout

Entry:

- G2–G5 pass for the declared release scope.

Work:

- Trace every MUST feature; run dual-read/shadow checks and migration rehearsal;
  close performance/security/accessibility gaps; validate App Store privacy,
  entitlements, signing, background modes, monitoring, remote kill switches,
  staged cohorts, rollback, and old-code deletion prerequisites.

Migration:

- Backup, resumable schema steps, compatibility window, integrity reports,
  downgrade behavior, and rollback without data loss.

Quality evidence:

- Complete CI matrix, contract and chaos tests, real-device performance,
  security review, accessibility matrix, migration/rollback rehearsal, and
  P0/P1 triage.

Flags/audience:

- Internal → controlled TestFlight → approved staged App Store cohorts → general
  availability. Exact provider/cohort configuration is UNKNOWN under U-014.

Rollback:

- Remote kill switch and release rollback decision tree; no old-code deletion
  during the rollback window.

Exit:

- Gate G6 and final GO pass. Old-code deletion is a later explicit gate, not a
  side effect of launch.

## 8. Data and event ownership policy

Every vertical slice MUST declare:

- authoritative data store and account scope;
- read owner and write owner in legacy, shadow, canary, and native modes;
- event ingestion and acknowledgement owner;
- dual-write necessity and deduplication key;
- migration version and integrity check;
- rollback reader compatibility;
- cleanup owner and deletion gate.

Two clients MUST NOT concurrently own the same mutable local draft or outbox.
Shadow paths may observe and compare, but may not create reads, notifications,
uploads, messages, or irreversible one-time consumption.

## 9. Global stop conditions

Stop cohort expansion when any of the following occurs:

- B-001 is unresolved or any secret appears in source/logs/artifacts.
- Authoritative contract fixtures are absent for the activated slice.
- Chat tap, navigation, auth, app lock, or account isolation regresses.
- Duplicate message/schedule/transfer, lost draft, migration loss, or rollback
  failure occurs.
- One-time replay or protected sharing/forward/PiP becomes possible.
- Preview advances read state.
- Target performance, crash, hang, memory, accessibility, or privacy gates fail.
- Remote flag, monitoring, signing, entitlement, or staging infrastructure is
  unavailable.

## 10. Plan acceptance

This plan becomes ACCEPTED only when Product, iOS Architecture, Backend,
Security, QA, Design, and Release owners are named in OWNERSHIP_MAP.md and
approve the scope, dependencies, phase gates, flags, rollback matrix, and
release roadmap. Owner identities are currently UNKNOWN.

