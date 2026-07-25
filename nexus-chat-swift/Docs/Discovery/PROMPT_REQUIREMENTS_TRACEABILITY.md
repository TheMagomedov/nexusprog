# Nexus Swift Rewrite — Prompt Requirements Traceability

## 1. Purpose and authority

This document is the control map for the 29 prompts numbered 0 through 28 in Nexus_Full_Swift_Rewrite_Prompt_Pack.md and for the standalone copy of Prompt 0 in Nexus_Prompt_0_Discovery_Data_Extraction.md.

It records:

- the required execution order;
- the producer and consumer of every prompt input;
- the evidence and exit gate expected from every prompt;
- global engineering and product invariants;
- unresolved dependency cycles, naming mismatches, and contradictions;
- the missing dedicated registration/authentication vertical slice;
- the mandatory handling of UNKNOWN and ASSUMPTION.

This is a traceability document, not authorization to start production implementation. The original prompt pack remains the source for detailed feature requirements. If this document and the prompt pack appear to disagree, stop and record the disagreement in UNKNOWN_REGISTER.md rather than silently choosing one interpretation.

## 2. Source relationship

- The standalone Prompt 0 is semantically identical to Prompt 0 embedded in the full pack. The only observed difference is a trailing blank line.
- The standalone Prompt 0 starts with “Apply the Global Contract” but does not contain that contract. It MUST be executed only after prepending or otherwise binding the Global Contract from the full pack.
- All prompts use placeholders as contracts. A placeholder is not satisfied merely because a similarly named concept was mentioned in prose; its producer artifact must exist, be versioned, and meet the applicable acceptance gate.

## 3. Traceability states and gate vocabulary

Every artifact and placeholder MUST carry one of these states:

| State | Meaning |
| --- | --- |
| MISSING | No artifact or evidence exists. |
| DRAFT | Initial content exists but has not been verified. |
| PROVISIONAL | Usable only for planning; contains declared UNKNOWN or ASSUMPTION items. |
| VERIFIED | Checked against repository, backend, design, telemetry, or test evidence. |
| ACCEPTED | Owner has approved the artifact and its acceptance criteria. |
| SUPERSEDED | Replaced by a newer version with an explicit link. |

Rules:

1. A prompt may start only when all blocking inputs are at least VERIFIED, unless the prompt explicitly produces a planning-only draft.
2. Production code may not use MISSING inputs.
3. A PROVISIONAL input may be used only for a reversible spike or scaffold, never to claim parity, security, migration safety, or release readiness.
4. An exit gate is not passed by prose alone. It requires the files, tests, measurements, reviews, or product decisions named by the prompt.
5. No next prompt is accepted until the current prompt’s acceptance criteria are confirmed.

## 4. Global invariants

### 4.1 Process and delivery invariants

- GI-001: Do not invent absent facts.
- GI-002: Mark every unknown fact as UNKNOWN.
- GI-003: Mark every working hypothesis as ASSUMPTION.
- GI-004: Create an ADR before changing architecture.
- GI-005: Execute Prompt 0 first and preserve all of its artifacts.
- GI-006: Do not send all implementation prompts to a coding agent at once.
- GI-007: Do not write production code before inventory, architecture decisions, data map, backend contract map, threat model, and migration plan are accepted.
- GI-008: Implement by vertical slices using a strangler migration; no big-bang replacement.
- GI-009: Keep the old implementation until dual-run and parity evidence pass.
- GI-010: Every user-visible vertical slice has a feature flag, remote kill switch where applicable, and rollback path.
- GI-011: Every new production module includes unit, integration, UI, performance, and accessibility coverage proportional to its risk.
- GI-012: Every module has an explicit performance budget.
- GI-013: Every migration remains reversible until rollout completion.
- GI-014: Do not silently change backend contracts.
- GI-015: Do not change product information architecture without explicit product approval.
- GI-016: Preserve existing user data, drafts, message IDs, thread IDs, read state, reactions, and deep links.
- GI-017: When implementation is authorized, return compile-ready code rather than pseudocode.
- GI-018: Do not estimate schedules without team capacity and delivery data.

### 4.2 Architecture and concurrency invariants

- GI-019: New modules use Swift 6 language mode and strict concurrency.
- GI-020: Shared mutable state has documented actor ownership.
- GI-021: UI state changes occur on MainActor; heavy work does not.
- GI-022: Models crossing isolation boundaries conform to Sendable or use a documented safe boundary.
- GI-023: Network, database, AVFoundation, WebKit, cryptography, and file-system logic do not live directly in SwiftUI views.
- GI-024: Do not use unmanaged mutable global singletons or a Service Locator.
- GI-025: Do not launch Task from SwiftUI View.body.
- GI-026: Cancellation propagates from parent operations to child work.
- GI-027: Delegate-based Apple frameworks use actor-safe adapters.
- GI-028: Domain does not depend on UI; UI does not depend on a concrete database.
- GI-029: Network DTOs, persistence records, domain entities, and UI state remain separate types or have explicit mapping boundaries.
- GI-030: Feature modules depend on protocols and are assembled in a composition root.
- GI-031: Module public APIs are minimal, internals remain hidden, and dependency cycles are forbidden.

### 4.3 Identity, data, realtime, and resource invariants

- GI-032: Lists and entities use stable domain IDs; array indexes are not entity IDs.
- GI-033: Operations that can be retried across process or network boundaries have explicit idempotency semantics.
- GI-034: Server events are version-aware, duplicate-safe, and out-of-order safe.
- GI-035: Navigation and taps do not wait for the network.
- GI-036: Progress or gesture updates do not invalidate an entire list every frame.
- GI-037: Large Data, image, audio, and video buffers are not retained in memory without measured need.
- GI-038: A resource arbiter prevents duplicate AVPlayer, WKWebView, camera session, or transfer work for the same resource.
- GI-039: Drafts and migrations survive relaunch and interruption according to their state machines.
- GI-040: Read state never advances from preview, peek, thumbnail prefetch, or non-authoritative visibility.

### 4.4 Design, accessibility, privacy, and platform invariants

- GI-041: Native Liquid Glass is primarily a control-layer treatment, not a surface around every content row.
- GI-042: Glass-on-glass, permanent neon glow, low-contrast critical text, and arbitrary per-row glass are prohibited.
- GI-043: Older supported iOS versions receive one controlled fallback with matching layout geometry and documented visual differences.
- GI-044: Every complex animation has Reduce Motion behavior.
- GI-045: Every transparency treatment has Reduce Transparency and Increase Contrast behavior.
- GI-046: Interactive targets are at least 44 by 44 points.
- GI-047: Components support VoiceOver and Dynamic Type, and convey no essential meaning by color alone.
- GI-048: System Picture in Picture is used; custom out-of-app PiP simulation is prohibited.
- GI-049: The product never claims impossible screenshot prevention.
- GI-050: DRM, paywalls, protected-content rules, and Twitch embed restrictions are not bypassed.
- GI-051: Protected and one-time media never enter general caches, share flows, forwarding, or PiP.
- GI-052: Secrets, signed URLs, keys, and sensitive identifiers are redacted from logs, analytics, and crash reports.

## 5. Mandatory UNKNOWN and ASSUMPTION policy

### 5.1 UNKNOWN

Use UNKNOWN when a fact has not been provided or verified. Every entry MUST include:

- stable ID;
- exact question;
- why the answer matters;
- affected prompts, modules, and acceptance criteria;
- required evidence;
- responsible owner;
- blocking level: architecture, implementation, security, migration, release, or non-blocking;
- target decision date;
- current status and resolution link.

An UNKNOWN MUST NOT be converted into a default implementation choice merely to keep coding moving. Critical UNKNOWN items block production code when they affect authentication, identity, IDs, persistence, backend contracts, encryption, one-time media, retention, data migration, paid entitlements, protected content, or minimum platform support.

### 5.2 ASSUMPTION

Use ASSUMPTION only for a reversible planning hypothesis. Every entry MUST include:

- stable ID;
- assumed statement;
- evidence supporting it;
- owner who can confirm it;
- expiry or decision date;
- affected artifacts and code;
- rollback or replacement plan;
- status after verification.

An ASSUMPTION cannot satisfy an acceptance criterion and cannot be used to issue GO. If an assumption becomes embedded in code, the code MUST remain feature-flagged and reversible until the assumption is VERIFIED.

### 5.3 Required registers

- UNKNOWN_REGISTER.md is authoritative for unresolved facts.
- RISK_REGISTER.md is authoritative for uncertain consequences.
- CONSTRAINTS.md is authoritative for verified limitations.
- ADR_INDEX.md links decisions that resolve architectural alternatives.
- ACCEPTANCE_MATRIX.md links each requirement to implementation, test, metric, reviewer, and status.

## 6. Execution phases

### 6.1 Discovery phases from Prompt 0

1. Product and rewrite scope, including MUST, SHOULD, COULD, and OUT classification.
2. Current repository, targets, dependencies, build, signing, extensions, diagnostics, and architecture.
3. Backend endpoints, realtime events, IDs, retry, idempotency, authorization, privacy, fixtures, and retention.
4. Local data, schema, migrations, caches, drafts, key material, protection, cleanup, and quotas.
5. Design sources, assets, information architecture, states, themes, iPad, RTL, and accessibility.
6. Media formats, capture, processing, transfers, playback, recovery, PiP, and protected policies.
7. Threat model, authentication, encryption, sessions, protected content, legal, and privacy.
8. Measured performance baseline and target device matrix.
9. QA assets, environments, devices, network profiles, known bugs, gates, and owners.

Prompt 0 exits only after its 15 required discovery artifacts exist and all architecture-blocking UNKNOWN items are either resolved or explicitly stop the rewrite.

### 6.2 Master rewrite phases from Prompt 1

| Phase | Scope | Required exit evidence |
| --- | --- | --- |
| 0 | Discovery completion, critical hotfixes, instrumentation, feature flags | Accepted discovery packet, measured baseline, working diagnostics, hotfix verification |
| 1 | Package foundation, domain, networking, persistence, sync, design system, app shell | Accepted ADRs and dependency graph; compiling non-production foundation; data/security/migration gates respected |
| 2 | Chat list, chat navigation, basic text messaging, transfer skeleton | End-to-end flagged slice, parity tests, rollback, no chat-list blockers |
| 3 | Full renderer, composer, attachments, voice, video notes | Functional, media, interruption, performance, and accessibility evidence |
| 4 | Replies, threads, forwarding, stories, profiles, status | Cross-feature identity/privacy/data tests and backend capability verification |
| 5 | Browser, documents, downloads, PiP, scheduling, settings, security, subscriptions | Platform-policy, protected-content, entitlement, and resource-budget evidence |
| 6 | Full parity, dual-run, hardening, staged rollout | Final traceability, migration/rollback rehearsal, no P0/P1 blockers |

### 6.3 Preferred rollout order from Prompt 27

Instrumentation and hotfix → design system → app shell → chat list → basic chat/text → transfer → media → replies/threads → stories → browser/documents → settings → advanced features.

This ordering is preferred, not automatic. The accepted dependency graph and backend readiness determine the actual order.

## 7. Full traceability for Prompts 0–28

### Prompt 0 — Full discovery and data extraction

- Inputs: Global Contract; repository and product access; product, backend, design, security, QA, and operations owners.
- Produces: DISCOVERY_PACKET.md, FEATURE_INVENTORY.md, SCREEN_INVENTORY.md, API_INVENTORY.md, EVENT_CATALOG.md, DATA_MAP.md, MEDIA_PIPELINE_MAP.md, SECURITY_THREAT_MODEL_DRAFT.md, PERFORMANCE_BASELINE.md, KNOWN_BUGS.md, UNKNOWN_REGISTER.md, RISK_REGISTER.md, CONSTRAINTS.md, ACCEPTANCE_MATRIX.md, MIGRATION_DEPENDENCIES.md.
- Consumers: all later prompts.
- Exit gate: nine discovery phases complete; feature priorities assigned; each UNKNOWN has owner, impact, blocking status, and decision date; no production code written.

### Prompt 1 — Master rewrite plan

- Inputs and producers: DISCOVERY_PACKET, FEATURE_INVENTORY, DATA_MAP, API_INVENTORY, KNOWN_BUGS, PERFORMANCE_BASELINE, and CONSTRAINTS from Prompt 0.
- Produces: MASTER_REWRITE_PLAN.md, MODULE_DEPENDENCY_GRAPH.md, FEATURE_TO_MODULE_MATRIX.md, PHASE_GATES.md, FEATURE_FLAG_CATALOG.md, ROLLBACK_MATRIX.md, OWNERSHIP_MAP.md, ADR_INDEX.md, RELEASE_ROADMAP.md.
- Consumers: Prompts 2, 3, 27, and final governance.
- Exit gate: bounded contexts, critical path, backend work, dual-run boundaries, data/rollout gates, tests, metrics, audience, rollback, and exit criteria exist for every phase. No unsupported time estimate.

### Prompt 2 — Current-code audit and replacement map

- Inputs and producers: REPOSITORY_TREE, BUILD_REPORT, CRASH_REPORTS, and KNOWN_BUGS from Prompt 0 evidence; MASTER_REWRITE_PLAN from Prompt 1.
- Produces: CODE_AUDIT.md, FILE_REPLACEMENT_MAP.md, STATE_OWNERSHIP_BUGS.md, CONCURRENCY_AUDIT.md, MEMORY_AUDIT.md, GESTURE_HIT_TEST_AUDIT.md, NETWORK_DUPLICATION_AUDIT.md, MEDIA_RESOURCE_AUDIT.md, HOTFIX_PLAN.md, DO_NOT_MIGRATE_LIST.md.
- Consumers: Prompt 3 and every affected vertical slice.
- Exit gate: every relevant file has path, responsibility, issue, severity, keep/refactor/replace decision, target module, tests, and migration impact; chat-list regression root cause is demonstrated from code rather than guessed.

### Prompt 3 — Modular Swift architecture

- Inputs and producers: MASTER_REWRITE_PLAN and FEATURE_TO_MODULE_MATRIX from Prompt 1; CODE_AUDIT from Prompt 2; API_INVENTORY and DATA_MAP from Prompt 0.
- Produces: package graph, folder tree, public APIs, composition root, actor map, MainActor map, Sendable audit, dependency rules, ADRs, and compile-ready package scaffolds.
- Consumers: Prompts 4, 7–27.
- Exit gate: no cycles, no Service Locator, protocol-driven features, domain/UI/infrastructure boundaries, documented ownership and cancellation, mock environments, measured compile-time budget.
- Restriction: compile-ready scaffolds are non-production until the security and migration prerequisites in GI-007 are accepted.

### Prompt 4 — Offline-first data and realtime sync

- Inputs and producers: DATA_MAP, EVENT_CATALOG, and API_INVENTORY from Prompt 0; MODULE_ARCHITECTURE from Prompt 3; SECURITY_MODEL currently has an unresolved forward dependency described in section 9.
- Produces: schema, repositories, sync actor, event reducer, conflict resolver, draft store, search index, migration framework, integrity tests, and chaos/out-of-order tests.
- Consumers: Prompts 8–22, 26, and 27.
- Exit gate: account scoping, authoritative IDs, optimistic ID reconciliation, duplicate/out-of-order handling, tombstones, draft versioning, resumable crash-safe migrations, logout/revoke behavior, and persistence selection are evidenced by tests and measurements.

### Prompt 5 — Security, privacy, and cryptographic boundaries

- Inputs and producers: SECURITY_THREAT_MODEL_DRAFT, DATA_MAP, MEDIA_PIPELINE_MAP, and FEATURE_INVENTORY from Prompt 0; BACKEND_SECURITY is discovery evidence that must be normalized.
- Produces: threat model, data classification, key hierarchy, file hierarchy, secure lifecycle diagrams, security APIs, incident/rollback plan, penetration-test checklist, and security tests.
- Consumers: Prompts 7, 11, 14, 15, 17, 20, 22, 26, and 28.
- Exit gate: Keychain/Secure Enclave boundaries, rotation/revocation, cleanup, plaintext lifetime, log redaction, cache separation, one-time lease, screen-capture honesty, retention, and incident behavior are reviewed and testable.

### Prompt 6 — Nexus Liquid Black design system

- Inputs and producers: SCREEN_INVENTORY and CONSTRAINTS from Prompt 0; DESIGN_ASSETS, CURRENT_SCREENSHOTS, and LIQUID_GLASS_REFERENCES from verified design evidence.
- Produces: design principles, tokens, component catalog, state catalog, screen application map, native/fallback implementation, preview gallery, snapshot tests, and performance tests.
- Consumers: all UI prompts 7–25.
- Exit gate: content/control layer separation, native availability strategy, fallback geometry, states, accessibility variants, snapshots, and performance budgets are accepted; no glass-on-glass or per-row glass.

### Prompt 7 — App shell, navigation, and state restoration

- Inputs and producers: DESIGN_SYSTEM from Prompt 6; PRODUCT_IA from discovery but not yet a named artifact; ACCOUNT_MODEL and DEEPLINK_CATALOG are unresolved producer gaps.
- Produces: AppCoordinator, AccountCoordinator, TabCoordinator, DeepLinkCoordinator, ModalCoordinator, OverlayHost, GeometryRegistry, NavigationStateStore, route models, restoration behavior, and route UI tests.
- Consumers: every user-visible vertical slice.
- Exit gate: navigation does not wait for network; access/account validation, draft preservation, tab state retention, background accessibility, app lock privacy, scroll restoration, overlay cleanup, and no one-time replay on restore are verified.

### Prompt 8 — Chat list, stories rail, status, and safe swipe

- Inputs and producers: CHAT_LIST_REQUIREMENTS from Prompt 0 inventories; KNOWN_CHAT_LIST_BUGS from Prompts 0 and 2; DESIGN_SYSTEM from Prompt 6; CHAT_REPOSITORY_API from Prompts 3 and 4.
- Produces: ChatListInteractionCoordinator, ChatListStore, ChatThumbnailPipeline, ChatPeekCoordinator, StoriesRailCoordinator, StatusEntryView, DownloadsIndicator, models, states, and UI/performance/accessibility tests.
- Consumers: Prompt 27 parity and Prompt 28.
- Exit gate: no actions visible at launch, one open row maximum, tap always opens, overlays do not block, stable IDs, directional lock, no read from peek, diff-based updates, reset behavior, undo, 500-row performance, and VoiceOver pass.

### Prompt 9 — Chat screen and message renderer

- Inputs and producers: MESSAGE_TYPE_CATALOG from Prompt 0; MESSAGE_SCHEMA from Prompts 0 and 4; THREAD_MODEL provisionally from Prompt 4; TRANSFER_MODEL has a forward dependency on Prompt 11; DESIGN_SYSTEM from Prompt 6; PERFORMANCE_BASELINE from Prompt 0.
- Produces: renderer benchmark decision, ChatScreenCoordinator, MessageListDataSource, MessageLayoutEngine, MessageRendererRegistry, MessageVisibilityTracker, ScrollCoordinator, MessageGeometryRegistry, MessageContextMenuCoordinator, and 1k/10k/100k performance tests.
- Consumers: Prompts 16, 17, 23, 26, 27, and 28.
- Exit gate: chosen SwiftUI/UIKit/hybrid renderer is evidence-based; stable/optimistic IDs, anchors, pagination, live insert/edit/delete, isolated progress, player reuse, geometry bounds, accessibility order, and 60/120 FPS targets pass on the accepted matrix.

### Prompt 10 — Composer and attachment hub

- Inputs and producers: COMPOSER_REQUIREMENTS from Prompt 0; ATTACHMENT_MODULES from Prompt 3 capability map; DESIGN_SYSTEM from Prompt 6; DRAFT_MODEL from Prompt 4.
- Produces: NexusComposer, StableRichTextEditor, ComposerStateMachine, ComposerDraftStore, AttachmentCoordinator, module protocol and gallery/file/location/poll/checklist/contact modules, AttachmentSendBridge.
- Consumers: Prompts 12, 13, 16, 17, 18, 21, and 23.
- Exit gate: selection/cursor stability, draft isolation and recovery, keyboard stability, unified reply/edit/forward state, permissions, module resource ownership, source geometry, Reduce Motion, and Low Power behavior pass.

### Prompt 11 — Message send and unified transfer

- Inputs and producers: TRANSFER_REQUIREMENTS, BACKEND_UPLOAD_PROTOCOL, and DOWNLOAD_PROTOCOL from Prompt 0; MESSAGE_SCHEMA from Prompt 4; FILE_STORE from Prompt 3 with security constraints from Prompt 5.
- Produces: UnifiedTransferCoordinator, UploadManager, DownloadManager, TransferScheduler, TransferDatabase, TransferFileStore, bubble overlay, downloads UI/indicator, and diagnostics.
- Consumers: Prompts 9–15, 17, 18, 22, 24, 26, and 27.
- Exit gate: one transfer key per asset, shared observation, file streaming, checkpoint recovery, deduplication, cancellation semantics before/after server accept, retry without duplicate animation/message, throttled progress, priority fairness, low-power/data policy, and protected-store separation pass.

### Prompt 12 — Voice messages

- Inputs and producers: VOICE_REQUIREMENTS, AUDIO_FORMATS, and MEDIA_SESSION_RULES from Prompt 0; TRANSFER_SYSTEM from Prompt 11.
- Produces: recorder coordinator, segment recorder/composer, draft store, bubble, waveform/scrubber, playback coordinator, global voice player, and preferences.
- Consumers: Prompts 14, 23, 24, 26, and 27.
- Exit gate: pause/resume segments, crash/interruption recovery, seamless final file, efficient waveform, one player owner, route/proximity behavior, listened semantics, accessibility alternatives, and secure one-time policy pass.

### Prompt 13 — Video notes

- Inputs and producers: VIDEO_NOTE_REQUIREMENTS and MEDIA_SESSION_RULES from Prompt 0; CAMERA_PIPELINE must be normalized from media discovery; TRANSFER_SYSTEM from Prompt 11.
- Produces: VideoNoteRecorder, CameraSessionActor, CircularPreview, segment recorder/composer, draft, bubble, playback coordinator, and send animator.
- Consumers: Prompts 14, 23, 24, 26, and 27.
- Exit gate: orientation/mirroring/encoding, pause without black frame, final-frame retention, matched send transition, player reuse, one-time restrictions, immediate camera release, Reduce Motion, and VoiceOver pass.

### Prompt 14 — One-time and disappearing media

- Inputs and producers: ONE_TIME_REQUIREMENTS and EPHEMERAL_REQUIREMENTS from Prompt 0; SECURITY_ARCHITECTURE from Prompt 5; MEDIA_PIPELINE is an unresolved alias of Prompt 0 and Prompt 11 outputs.
- Produces: EphemeralPolicy, LeaseService, SecureFileStore, CryptoStore, protected viewers, capture monitor, consumption/deletion coordinators, client/server state machines, and multi-device tests.
- Consumers: Prompts 15, 22, 26, 27, and 28.
- Exit gate: atomic lease, irreversible start, no replay/seek/speed/PiP/share/forward, separate encrypted cache, bounded plaintext, consume-on-background/interruption, idempotent multi-device deletion, crash safety, and no offline open without lease pass.

### Prompt 15 — Media editor, captions, and sent-message edit

- Inputs and producers: MEDIA_EDITOR_REQUIREMENTS, MESSAGE_EDIT_REQUIREMENTS, and MEDIA_FORMATS from Prompt 0; TRANSFER_SYSTEM from Prompt 11.
- Produces: media draft/editor, stable caption editor, placement control, album editor, processing pipeline, edit coordinator/composer, asset replacement coordinator, and conflict UI.
- Consumers: Prompt 18 and parity/testing prompts.
- Exit gate: caption structure and cursor stability, album rules, text/media conversion, stable message ID and references, upload-before-delete, atomic expected-revision commit, conflict UI, rollback, scroll compensation, E2EE key replacement, and ephemeral edit prohibition pass.

### Prompt 16 — Replies, quotes, threads, and cross-chat reply

- Inputs and producers: REPLY_REQUIREMENTS, THREAD_REQUIREMENTS, and TEXT_SELECTION_REQUIREMENTS from Prompt 0; MESSAGE_SCHEMA from Prompt 4.
- Produces: MessageReference, QuoteFragment, gesture coordinator, reply panel, selection controller, rich reply composer, thread summary/screen, navigation coordinator, and notification resolver.
- Consumers: Prompts 17, 21, 26, 27, and 28.
- Exit gate: directional lock, Unicode/grapheme-safe ranges, immutable quote snapshot, revision/hash validation, cross-chat access control, draft preservation, thread cursor, notification deduplication, deleted placeholders, contextual source loading/highlight, and VoiceOver actions pass.

### Prompt 17 — Flexible and quick forwarding

- Inputs and producers: FORWARD_REQUIREMENTS from Prompt 0; FORWARD_PRIVACY from Prompt 5; MESSAGE_CAPABILITIES must be normalized from inventory/schema/security policy; TRANSFER_SYSTEM from Prompt 11.
- Produces: ForwardDraft, selection mode, picker/panel/preview, attribution/caption controls, quick-forward UI, coordinator/service, and privacy service.
- Consumers: channel UX and parity/testing prompts.
- Exit gate: server-authoritative attribution, privacy-safe snapshots, entity removal with caption, album preservation, E2EE behavior, protected/one-time prohibition, quick/full draft equivalence, partial per-destination failure, idempotency, source invalidation, and draft preservation pass.

### Prompt 18 — Stories

- Inputs and producers: STORY_REQUIREMENTS and STORY_BACKEND from Prompt 0; MEDIA_EDITOR from Prompt 15; DESIGN_SYSTEM from Prompt 6.
- Produces: story store, rail, viewer, playback/reaction coordinators, reply composer, creator/editor/privacy editor, archive, profile grid, and upload coordinator.
- Consumers: profile/chat integration and parity/testing prompts.
- Exit gate: one active player, adjacent prefetch, no black frame, correct progress pausing, finger-following reactions, chat reference replies, mutable privacy, server-authoritative expiry, cache invalidation, resumable upload, accessibility, Reduce Motion, and rail-scroll stability pass.

### Prompt 19 — Profiles, status, contacts, groups, and channels

- Inputs and producers: PROFILE_REQUIREMENTS, STATUS_REQUIREMENTS, CONTACTS_REQUIREMENTS, and GROUPS_CHANNELS_REQUIREMENTS from Prompt 0; DESIGN_SYSTEM from Prompt 6.
- Produces: corresponding coordinators, stores, screens, and tests.
- Consumers: app-shell routing, forwarding, settings, and parity.
- Exit gate: shared media pager, one active profile video, optimistic primary-media rollback, stable media IDs, keyboard-safe status editor, privacy validation, permission states, server-authoritative roles, flat content layers, and control-only glass pass.

### Prompt 20 — Calls, accounts, devices, settings, and subscriptions

- Inputs and producers: CALLS_REQUIREMENTS, ACCOUNT_REQUIREMENTS, SETTINGS_INVENTORY, and SUBSCRIPTION_REQUIREMENTS from Prompt 0; SECURITY_ARCHITECTURE from Prompt 5.
- Produces: SettingsStore, PrivacyCoordinator, DeviceSessionStore, AccountCoordinator, SubscriptionEntitlementStore, settings search/deep links, screens, and tests.
- Consumers: app shell, rollout, and final audit.
- Exit gate: no assumed call engine, account-scoped data/push/drafts, session revoke, backend-authorized device metadata, secure settings, server-source entitlements, restore/gating, unified controls, and no hardcoded rights pass.
- Limitation: this prompt does not define a complete call media engine or a complete registration/authentication slice.

### Prompt 21 — Scheduling, recurring messages, mute, and read receipts

- Inputs and producers: SCHEDULING_REQUIREMENTS, NOTIFICATION_REQUIREMENTS, READ_RECEIPT_REQUIREMENTS, and BACKEND_CAPABILITIES from Prompt 0.
- Produces: scheduled-message service, recurrence engine/UI, notification policy/reason resolver, mute UI, read coordinator, group-read service, and details sheet.
- Consumers: notifications, messaging, parity, and tests.
- Exit gate: backend scheduling, IANA timezone/DST rules, durable idempotency, pause/skip/send-now/edit, server push suppression, multi-device mute, no mute-to-read coupling, authoritative timestamps, preview isolation, privacy, thread awareness, and configurable group limits pass.

### Prompt 22 — Search, downloads, browser, documents, Twitch, and PiP

- Inputs and producers: SEARCH_REQUIREMENTS, BROWSER_REQUIREMENTS, DOCUMENT_REQUIREMENTS, TWITCH_REQUIREMENTS, and PIP_REQUIREMENTS from Prompt 0; TRANSFER_SYSTEM from Prompt 11.
- Produces: SearchCoordinator, BrowserWorkspace/TabStore, QuickViewEngine, DocumentRendererRegistry, TwitchCoordinator, PiPCoordinator, PlaybackRateCoordinator, and ResourceBudget.
- Consumers: performance, testing, rollout, and final audit.
- Exit gate: deduplicated downloads, safe/private browser state, sanitized Quick View without paywall bypass, read-only safe document handling, official Twitch embed, system PiP, protected-content restrictions, resource suspension, source revision handling, restoration, and accessibility pass.

### Prompt 23 — Visual interaction and animation system

- Inputs and producers: DESIGN_SYSTEM from Prompt 6; MESSAGE_RENDERER from Prompt 9; COMPOSER from Prompt 10; MEDIA_MODULES from Prompts 12–15 and 18; PERFORMANCE_TARGETS currently has a forward dependency on Prompt 24.
- Produces: NexusOverlayHost, VisualInteractionCoordinator, GeometryRegistry, SnapshotProvider, send coordinator, deletion queue, dust renderer, motion tokens, visual budget, framework tests, and instrumentation.
- Consumers: Prompt 24 and all animated feature slices.
- Exit gate: one overlay host, explicit ownership/lifecycle/cleanup, stable destination geometry with fallback, bounded snapshots/particles, layout placeholders, scroll-aware overlays, adaptive quality, interruptibility, guaranteed cancellation cleanup, and performance evidence pass.

### Prompt 24 — Performance engineering and resource budgets

- Inputs and producers: PERFORMANCE_BASELINE and DEVICE_MATRIX from Prompt 0; MODULE_ARCHITECTURE from Prompt 3; MEDIA_PIPELINES from Prompts 11–15 and 18; VISUAL_SYSTEM from Prompt 23.
- Produces: quantitative budgets, os_signpost catalog, MetricKit integration, Instruments playbook, debug overlay, automated performance tests, and release blockers.
- Consumers: Prompts 23 after cycle resolution, 26, 27, and 28.
- Exit gate: device-specific budgets exist for latency, FPS, memory, disk, network, battery, GPU, thermal, crashes, hangs, and active resources; tests cover low-power/data, thermal, memory pressure, cancellation, downsampling, disk streaming, and diff updates.

### Prompt 25 — Accessibility, localization, and internationalization

- Inputs and producers: SCREEN_INVENTORY and FEATURE_INVENTORY from Prompt 0; DESIGN_SYSTEM from Prompt 6; SUPPORTED_LANGUAGES has no explicit producer and must be added to discovery.
- Produces: per-screen Accessibility Acceptance Matrix, localization architecture, screenshot tests, and VoiceOver UI tests.
- Consumers: Prompt 26 and final parity.
- Exit gate: alternatives for every complex gesture, focus restoration, modal/background hiding, stable order, no color-only semantics, AX-size layouts, opaque-enough fallback, semantic RTL, non-concatenated localized strings, and language screenshots pass.

### Prompt 26 — Test strategy and quality gates

- Inputs and producers: MODULES from Prompt 3 and implemented slices; ACCEPTANCE_MATRIX and RISK_REGISTER from Prompt 0 and later refinements; PERFORMANCE_TARGETS from Prompt 24; SECURITY_MODEL from Prompt 5.
- Produces: test architecture, CI matrix, fixtures, chaos suite, test reports, and release blockers.
- Consumers: Prompts 27 and 28.
- Exit gate: domain, actor, repository, migration, contract, realtime, offline, multi-device, crypto, transfer, media, snapshot, UI, gesture, accessibility, localization, performance, resource, security, upgrade/downgrade, and rollback tests pass at the required risk level.
- Hard blockers: chats fail to open; invisible overlay; duplicate message; lost draft; one-time replay; protected sharing; migration data loss; baseline 60 FPS failure; memory leak; crash/hang regression; broken critical accessibility flow.

### Prompt 27 — Staged migration, dual-run, and rollout

- Inputs and producers: MASTER_REWRITE_PLAN, MODULE_DEPENDENCY_GRAPH, and FEATURE_FLAGS from Prompt 1; DATA_MIGRATIONS from Prompt 4; TEST_RESULTS from Prompt 26; PERFORMANCE_RESULTS from Prompt 24.
- Produces: rollout stages, cohorts, monitoring dashboards, rollback decision tree, post-release checklist, and old-code deletion gates.
- Consumers: Prompt 28 and release operations.
- Exit gate: old/new ownership, dual-write/shadow-read decisions, parity, metrics, remote kill switches, resumable schema migration, backups, downgrade policy, draft compatibility, canary/TestFlight/staged rollout, monitoring, and rollback without data loss are rehearsed.

### Prompt 28 — Final parity and launch audit

- Inputs and producers: ALL_MODULE_OUTPUTS from Prompts 3–27; FEATURE_INVENTORY and ACCEPTANCE_MATRIX from Prompt 0 with subsequent updates; TEST_REPORTS from Prompt 26; PERFORMANCE_REPORTS from Prompt 24; SECURITY_REPORTS from Prompts 5 and 26; MIGRATION_REPORTS from Prompt 27.
- Produces: FINAL_PARITY_REPORT, LAUNCH_BLOCKERS, GO/NO-GO decision, rollback plan, post-launch monitoring, and old-code removal plan.
- Consumers: release owner and old-code deletion decision.
- Exit gate: every feature traces to module, implementation, backend dependency, tests, metric, accessibility, security, migration, flag, owner, and status; no P0/P1 blocker; privacy declarations, entitlements, background modes, and redaction verified. GO is prohibited when evidence is missing.

## 8. Producer-to-consumer placeholder registry

| Placeholder | Required producer | Primary consumers | Status or normalization required |
| --- | --- | --- | --- |
| DISCOVERY_PACKET | Prompt 0 | Prompt 1 | Named artifact |
| FEATURE_INVENTORY | Prompt 0 | 1, 5, 25, 28 | Named artifact; remains living |
| SCREEN_INVENTORY | Prompt 0 | 6, 25 | Named artifact |
| API_INVENTORY | Prompt 0 | 1, 3, 4 | Named artifact |
| EVENT_CATALOG | Prompt 0 | 4 | Named artifact |
| DATA_MAP | Prompt 0 | 1, 3, 4, 5 | Named artifact |
| MEDIA_PIPELINE_MAP | Prompt 0 | 5; alias used by 14 | Alias MEDIA_PIPELINE must be resolved |
| SECURITY_THREAT_MODEL_DRAFT | Prompt 0 | 5 | Draft only, not final security approval |
| PERFORMANCE_BASELINE | Prompt 0 | 1, 9, 24 | Must be measured, not guessed |
| KNOWN_BUGS | Prompt 0 | 1, 2 | Named artifact |
| UNKNOWN_REGISTER | Prompt 0 | All | Living control register |
| RISK_REGISTER | Prompt 0 | 26 and all gates | Living control register |
| CONSTRAINTS | Prompt 0 | 1, 6 | Named artifact |
| ACCEPTANCE_MATRIX | Prompt 0 | 26, 28 | Living traceability matrix |
| MIGRATION_DEPENDENCIES | Prompt 0 | 1, 27 | Named artifact |
| REPOSITORY_TREE | Prompt 0 evidence | 2 | Create a named snapshot or link from DISCOVERY_PACKET |
| BUILD_REPORT | Prompt 0 evidence | 2 | Missing named artifact |
| CRASH_REPORTS | Prompt 0 evidence | 2 | Must be sanitized and versioned |
| BACKEND_SECURITY | Prompt 0 stages 3 and 7 | 5 | Missing canonical artifact name |
| DESIGN_ASSETS | Prompt 0 stage 5 | 6 | Missing canonical manifest |
| CURRENT_SCREENSHOTS | Prompt 0 stage 5 | 6 | Missing canonical manifest |
| LIQUID_GLASS_REFERENCES | Prompt 0 stage 5 | 6 | Missing canonical manifest and SDK availability |
| MASTER_REWRITE_PLAN | Prompt 1 | 2, 3, 27 | Named artifact |
| MODULE_DEPENDENCY_GRAPH | Prompt 1 | 27 | Named artifact |
| FEATURE_TO_MODULE_MATRIX | Prompt 1 | 3 | Named artifact |
| FEATURE_FLAGS | Prompt 1 | 27 | Canonical name is FEATURE_FLAG_CATALOG |
| CODE_AUDIT | Prompt 2 | 3 | Named artifact |
| MODULE_ARCHITECTURE | Prompt 3 | 4, 24 | Must point to package graph plus accepted ADRs |
| SECURITY_MODEL | Prompt 5 | 4, 26 | Forward dependency for Prompt 4; distinguish draft/final |
| SECURITY_ARCHITECTURE | Prompt 5 | 14, 20 | Alias of accepted security outputs |
| PRODUCT_IA | Prompt 0 stages 1 and 5 | 7 | Missing named accepted artifact |
| ACCOUNT_MODEL | Prompt 4 plus Auth gap slice | 7 | Missing explicit producer |
| DEEPLINK_CATALOG | Prompt 0 or App Shell design | 7 | Missing explicit producer |
| DESIGN_SYSTEM | Prompt 6 | 7–25 | Canonical bundle of Prompt 6 outputs |
| CHAT_LIST_REQUIREMENTS | Prompt 0 inventories | 8 | Must link exact inventory rows |
| KNOWN_CHAT_LIST_BUGS | Prompts 0 and 2 | 8 | Canonical subset of KNOWN_BUGS and audit |
| CHAT_REPOSITORY_API | Prompts 3 and 4 | 8 | Must be versioned public protocol |
| MESSAGE_TYPE_CATALOG | Prompt 0 | 9 | Missing named artifact; derive explicitly |
| MESSAGE_SCHEMA | Prompts 0 and 4 | 9, 11, 16 | Local/domain/server schemas must be distinguished |
| THREAD_MODEL | Prompt 4 | 9 | Do not wait for Prompt 16 to define its own prerequisite |
| TRANSFER_MODEL | Prompt 11 | 9 | Forward dependency; create provisional protocol before renderer |
| COMPOSER_REQUIREMENTS | Prompt 0 | 10 | Must link exact inventory rows |
| ATTACHMENT_MODULES | Prompt 3 | 10 | Capability catalog required |
| DRAFT_MODEL | Prompt 4 | 10 | Versioned account/chat-scoped contract |
| TRANSFER_REQUIREMENTS | Prompt 0 | 11 | Must link exact inventory rows |
| BACKEND_UPLOAD_PROTOCOL | Prompt 0 | 11 | Missing canonical protocol artifact |
| DOWNLOAD_PROTOCOL | Prompt 0 | 11 | Missing canonical protocol artifact |
| FILE_STORE | Prompt 3 constrained by 5 | 11 | Public protocol plus security classes |
| VOICE_REQUIREMENTS | Prompt 0 | 12 | Must link exact inventory rows |
| AUDIO_FORMATS | Prompt 0 | 12 | Part of media contract |
| MEDIA_SESSION_RULES | Prompt 0 | 12, 13 | Missing canonical ownership/routing artifact |
| TRANSFER_SYSTEM | Prompt 11 | 12, 13, 15, 17, 18, 22 | Accepted protocols, not concrete singleton |
| VIDEO_NOTE_REQUIREMENTS | Prompt 0 | 13 | Must link exact inventory rows |
| CAMERA_PIPELINE | Prompt 0 media discovery | 13 | Missing named architecture artifact |
| ONE_TIME_REQUIREMENTS | Prompt 0 | 14 | Must link product and backend semantics |
| EPHEMERAL_REQUIREMENTS | Prompt 0 | 14 | Must distinguish view-once, timed, close-to-delete |
| MEDIA_PIPELINE | Prompt 0 and 11 | 14 | Alias ambiguity must be resolved |
| MEDIA_EDITOR_REQUIREMENTS | Prompt 0 | 15 | Must link exact inventory rows |
| MESSAGE_EDIT_REQUIREMENTS | Prompt 0 | 15 | Must include backend revision capability |
| MEDIA_FORMATS | Prompt 0 | 15 | Canonical format/limit matrix required |
| REPLY_REQUIREMENTS | Prompt 0 | 16 | Must link exact inventory rows |
| THREAD_REQUIREMENTS | Prompt 0 | 16 | Must include server thread/read semantics |
| TEXT_SELECTION_REQUIREMENTS | Prompt 0/design | 16 | Missing explicit producer |
| FORWARD_REQUIREMENTS | Prompt 0 | 17 | Must link exact inventory rows |
| FORWARD_PRIVACY | Prompt 5 | 17 | Explicit policy matrix required |
| MESSAGE_CAPABILITIES | Prompt 0, 4, and 5 | 17 | Missing canonical per-type capability matrix |
| STORY_REQUIREMENTS | Prompt 0 | 18 | Must link exact inventory rows |
| STORY_BACKEND | Prompt 0 | 18 | Missing canonical contract bundle |
| MEDIA_EDITOR | Prompt 15 | 18 | Accepted public API |
| PROFILE_REQUIREMENTS | Prompt 0 | 19 | Must link exact inventory rows |
| STATUS_REQUIREMENTS | Prompt 0 | 19 | Must link exact inventory rows |
| CONTACTS_REQUIREMENTS | Prompt 0 | 19 | Must include permission/privacy behavior |
| GROUPS_CHANNELS_REQUIREMENTS | Prompt 0 | 19 | Must include authoritative roles/moderation |
| CALLS_REQUIREMENTS | Prompt 0 | 20 | Insufficient for a full call engine |
| ACCOUNT_REQUIREMENTS | Prompt 0 plus Auth gap slice | 20 | Missing complete auth/session bootstrap contract |
| SETTINGS_INVENTORY | Prompt 0 | 20 | Missing named artifact |
| SUBSCRIPTION_REQUIREMENTS | Prompt 0 | 20 | Must include source-of-truth and purchase rules |
| SCHEDULING_REQUIREMENTS | Prompt 0 | 21 | Must include server capability and idempotency |
| NOTIFICATION_REQUIREMENTS | Prompt 0 | 21 | Must include push reason model |
| READ_RECEIPT_REQUIREMENTS | Prompt 0 | 21 | Must include privacy/group limits |
| BACKEND_CAPABILITIES | Prompt 0 | 21 | Missing canonical capability matrix |
| SEARCH_REQUIREMENTS | Prompt 0 | 22 | Must link exact inventory rows |
| BROWSER_REQUIREMENTS | Prompt 0 | 22 | Must link privacy/security/product policies |
| DOCUMENT_REQUIREMENTS | Prompt 0 | 22 | Must include formats and macro/script policy |
| TWITCH_REQUIREMENTS | Prompt 0 | 22 | Official embed and backend proxy only |
| PIP_REQUIREMENTS | Prompt 0 | 22 | Must include protected-content capability |
| MESSAGE_RENDERER | Prompt 9 | 23 | Accepted renderer API and geometry contract |
| COMPOSER | Prompt 10 | 23 | Accepted composer and source-geometry API |
| MEDIA_MODULES | Prompts 12–15 and 18 | 23 | Versioned aggregate capability map required |
| PERFORMANCE_TARGETS | Prompt 24 | 23, 26 | Forward dependency for Prompt 23 |
| MEDIA_PIPELINES | Prompts 11–15 and 18 | 24 | Aggregate artifact missing |
| VISUAL_SYSTEM | Prompt 23 | 24 | Accepted framework and instrumentation |
| DEVICE_MATRIX | Prompt 0 | 24 | Must contain exact OS/device/power/data modes |
| SUPPORTED_LANGUAGES | Product discovery | 25 | Not explicitly requested by Prompt 0; add UNKNOWN |
| MODULES | Prompt 3 plus implemented slices | 26 | Versioned module inventory required |
| DATA_MIGRATIONS | Prompt 4 | 27 | Migration plans and executable tests required |
| TEST_RESULTS | Prompt 26 | 27 | CI artifacts, not a narrative summary |
| PERFORMANCE_RESULTS | Prompt 24 and CI | 27 | Device-specific signed-off report |
| ALL_MODULE_OUTPUTS | Prompts 3–27 | 28 | Indexed manifest required |
| TEST_REPORTS | Prompt 26 | 28 | Canonical release report |
| PERFORMANCE_REPORTS | Prompt 24 | 28 | Canonical release report |
| SECURITY_REPORTS | Prompts 5 and 26 | 28 | Review plus test evidence |
| MIGRATION_REPORTS | Prompt 27 | 28 | Rehearsal and rollout evidence |

## 9. Dependency cycles and ordering corrections

### CYCLE-001: Prompt 4 requires SECURITY_MODEL before Prompt 5 produces it

- Risk: persistence, encryption, retention, and account separation may be designed against an unreviewed threat model.
- Required resolution: Prompt 4 may use SECURITY_THREAT_MODEL_DRAFT only to compare reversible persistence options. Final schema, protected stores, key boundaries, and production implementation wait for accepted Prompt 5 outputs. Alternatively execute the security-boundary portion of Prompt 5 before finalizing Prompt 4.

### CYCLE-002: Prompt 9 requires TRANSFER_MODEL before Prompt 11

- Risk: renderer state can incorrectly merge transfer progress, submission, delivery, and read state.
- Required resolution: define and accept a minimal transfer-state protocol and domain model as part of Prompt 4/Prompt 3, then implement it in Prompt 11. Prompt 9 consumes the protocol, not a concrete transfer manager.

### CYCLE-003: Prompt 23 requires PERFORMANCE_TARGETS produced by Prompt 24, while Prompt 24 benchmarks Prompt 23

- Risk: animations are implemented without budgets, while final budgets depend on an already chosen implementation.
- Required resolution: Prompt 0/Phrase 1 provides provisional device-specific visual budgets; Prompt 23 creates measured prototypes; Prompt 24 validates or tightens budgets; Prompt 23 is then finalized.

### ORDER-001: Production-code ban versus Prompt 3 compile-ready scaffolds

- Risk: scaffolding may silently become production architecture before threat and migration decisions.
- Required resolution: mark Prompt 3 output as non-production and reversible until security, data, and migration ADRs are accepted. Compile-ready does not mean release-ready.

### ORDER-002: App shell requires ACCOUNT_MODEL and DEEPLINK_CATALOG without producers

- Required resolution: the missing Auth vertical slice in section 11 produces the account/session bootstrap contract. Product discovery and App Shell design jointly produce a versioned DEEPLINK_CATALOG before Prompt 7 implementation.

## 10. Contradictions and required disposition

| ID | Tension or contradiction | Risk | Required disposition |
| --- | --- | --- | --- |
| CON-001 | “Rewrite everything” versus explicit no-big-bang strangler migration | Data loss and unverifiable parity | The strangler/vertical-slice rule wins. |
| CON-002 | User wording “Light Glass” versus pack’s dark-first “Liquid Black / Liquid Glass”; light mode is optional | Rework and inconsistent brand | Product must decide dark-only, dual theme, or light-first; record ADR/design decision. |
| CON-003 | “Everything in Swift” versus required UIKit, TextKit, AVFoundation, WebKit, possible C/C++ crypto/media | Unrealistic technical constraint | Interpret as a native Swift-owned iOS client with audited framework/dependency boundaries, not a ban on Apple/runtime internals. |
| CON-004 | Native latest Liquid Glass versus unknown minimum iOS/Xcode/SDK | Compile/runtime availability failures | Fix toolchain and deployment matrix in discovery; use availability checks and one fallback. |
| CON-005 | Maximum animation/glass quality versus 60/120 FPS, battery, thermal, Low Power, and old devices | Performance and accessibility regressions | Quantitative budgets and adaptive quality decide; visual ambition is not an override. |
| CON-006 | “Exact once” scheduled occurrence in a distributed system | False guarantee | Specify effectively-once behavior using durable occurrence IDs, idempotent submission, and deduplication. |
| CON-007 | Reuse cloud asset without download while E2EE forwarding requires re-encryption | Crypto/protocol impossibility for some schemes | Backend/crypto capability decides between envelope rewrap and local decrypt/re-encrypt; no assumption. |
| CON-008 | Hide screen recording content versus honest inability to prevent all capture | Misleading security claim | Define best-effort capture-state response and consumption policy; never promise prevention. |
| CON-009 | One active WKWebView versus multi-tab browser and restoration | Lost tab state or excess memory | Define suspend/snapshot/recreate policy and measurable resource budget. |
| CON-010 | “One active player” independently in voice, stories, video, browser, and profile | Competing coordinators and audio-session bugs | Add one app-scoped media resource arbiter injected into feature coordinators. |
| CON-011 | Every module feature-flagged, including low-level packages | Unsafe or meaningless runtime combinations | Flag user-visible composition paths and migrations; foundational protocols remain stable dependencies. |
| CON-012 | Reversible migration and downgrade after destructive schema changes | Data corruption | Define compatibility window, backups, dual-readable schema, and an explicit no-downgrade gate where unavoidable. |
| CON-013 | “Same geometry” native glass/fallback may be possible, but identical rendering is not | Snapshot churn across OS versions | Require geometry parity and approved visual tolerance, not pixel identity across rendering engines. |
| CON-014 | Background recording recovery versus iOS suspension/termination constraints | Lost media or false durability promise | Define best-effort segment checkpoints and explicit interruption states; verify on target OS/device matrix. |
| CON-015 | Sender cannot retain one-time playback key after send versus retry, multi-device, and draft recovery | Broken delivery or weakened one-time semantics | Backend key/lease protocol must explicitly separate upload retry material from recipient playback authority. |
| CON-016 | Information architecture must not change without approval versus “fully redesign everything” | Product-flow drift | Visual redesign may proceed within accepted IA; navigation/flow changes require a product decision. |

## 11. Missing dedicated Auth vertical slice

The original 29 prompts mention NexusAuth, auth security, auth flow, accounts, passkeys, login email, refresh tokens, and active sessions, but none defines a complete implementation vertical slice for registration, login, onboarding, recovery, and session bootstrap. This is a release-blocking traceability gap because the requested rewrite explicitly begins with registration and authorization.

### 11.1 Proposed gap-fill prompt

Add a dedicated prompt after Prompts 3–5 have established architecture, backend contracts, persistence, and security boundaries, and before Prompt 7 App Shell is implemented. This proposed prompt is not one of the original 29 and must not be silently counted as such.

Working ID: AUTH-GAP-01 — Registration, Authentication, Onboarding, and Session Bootstrap.

Required inputs:

- accepted AUTH_PRODUCT_REQUIREMENTS;
- accepted AUTH_BACKEND_CONTRACT covering supported identifiers and challenges;
- ACCOUNT_MODEL and multi-account rules;
- SECURITY_ARCHITECTURE and threat model;
- Keychain/key/device-registration contract;
- DESIGN_SYSTEM;
- PRODUCT_IA and legal/age/terms requirements;
- push device-registration contract;
- migration rules for existing Flutter sessions and credentials;
- rate-limit, anti-abuse, CAPTCHA/device-attestation policy if applicable.

The following remain UNKNOWN until backend/product evidence answers them:

- phone, email, username, invite, SSO, passkey, or mixed registration;
- OTP channels, length, lifetime, resend, retry, and lockout;
- password/cloud-password and recovery rules;
- passkey availability and fallback;
- age, region, terms, and privacy consent;
- account linking and duplicate-account behavior;
- existing-token migration feasibility;
- device trust and attestation;
- banned/blacklisted account UX;
- session bootstrap payload and partial-profile states.

Required outputs:

- AUTH_REQUIREMENTS.md;
- AUTH_FLOW_STATE_MACHINES.md;
- AUTH_API_CONTRACT.md;
- ACCOUNT_MODEL.md;
- SESSION_LIFECYCLE.md;
- AUTH_DATA_CLASSIFICATION.md;
- AUTH_KEYCHAIN_MAP.md;
- AUTH_ERROR_CATALOG.md;
- AUTH_ANALYTICS_REDACTION.md;
- AUTH_MIGRATION_PLAN.md;
- AUTH_ACCEPTANCE_MATRIX.md;
- compile-ready flagged Auth vertical slice and tests, only after all production gates are satisfied.

Minimum states:

- cold unauthenticated launch;
- registration identifier entry;
- challenge request and resend cooldown;
- challenge verification;
- optional password/passkey/additional factor;
- profile bootstrap;
- terms/age/region gates where required;
- authenticated session bootstrap;
- refresh and rotation;
- expired/revoked session;
- recovery;
- add/switch/remove account;
- offline and interrupted flow;
- relaunch restoration without exposing secrets;
- migration from an existing Flutter session, if supported.

Minimum acceptance criteria:

1. Supported registration and login methods exactly match backend capabilities.
2. No credential, OTP, refresh token, signed challenge, or sensitive identifier appears in logs, analytics, screenshots, or crash reports.
3. Tokens and keys use the accepted Keychain/File Protection classes and rotate/revoke correctly.
4. Duplicate challenge and verification requests use documented idempotency and rate-limit behavior.
5. Invalid, expired, reused, throttled, network-failed, banned, and additional-factor states have deterministic UI and recovery.
6. Relaunch, background, interruption, and cancellation preserve only allowed non-secret state.
7. Session bootstrap is account-scoped and cannot mix drafts, cache, push registration, or navigation across accounts.
8. Logout, remote revoke, and account deletion perform verified cleanup.
9. Existing Flutter credentials are migrated only if their format and security policy are verified; otherwise the user is explicitly re-authenticated.
10. Deep links and push routes cannot bypass authentication, account access, terms, or app lock.
11. VoiceOver, Dynamic Type, Reduce Motion, localization, RTL, and 44-point targets pass all critical flows.
12. Unit, API contract, repository, Keychain, concurrency, UI, accessibility, security, migration, relaunch, and multi-account tests pass.
13. Auth is feature-flagged, has a rollback path, and does not remove the old auth path before parity.

Consumers:

- Prompt 7 consumes ACCOUNT_MODEL, authenticated/unauthenticated routes, restoration policy, and session bootstrap.
- Prompt 20 consumes account lifecycle and active-session contracts.
- Prompts 4, 5, 11, 21, 22, and push infrastructure consume account scope and authorization boundaries.
- Prompts 26–28 consume Auth acceptance, test, security, migration, and parity evidence.

## 12. Flutter-to-Swift discovery extension

Because the source client is Flutter, Prompt 0’s generic repository inventory is insufficient by itself. Add these discovery items before any parity claim:

- exact Flutter and Dart versions and flutter doctor output;
- pubspec.yaml, lockfile, dependency graph, flavors, and environment configuration;
- lib tree, routing, state-management, dependency-injection, isolates, and generated code;
- MethodChannel, EventChannel, platform views, native iOS Runner code, and plugin ownership;
- local database/cache plugins, schema versions, encryption, serialization, and real production data sizes;
- Firebase/APNs, deep links, background handlers, analytics, crash reporting, and remote config;
- Dart unit/widget/integration/golden tests and fixture inventory;
- current screen recordings and state-by-state screenshots;
- Android behavior used as a product reference, without expanding the Swift implementation scope;
- a field-level Flutter store → Swift store migration map;
- proof of whether existing authentication tokens and cryptographic material may be migrated.

Required artifact: FLUTTER_SOURCE_INVENTORY.md, consumed by Prompts 1, 2, 4, AUTH-GAP-01, 27, and 28.

## 13. Final release traceability

Before GO, every row in FEATURE_INVENTORY.md MUST link to:

- product priority and owner;
- screen and state;
- target module and implementation;
- backend endpoint/event capability;
- domain ID and persistence ownership;
- security classification and privacy behavior;
- feature flag and rollout cohort;
- unit, integration, UI, accessibility, localization, performance, security, and migration evidence as applicable;
- quantitative metric and accepted target device;
- rollback path;
- current status and unresolved UNKNOWN items.

GO is prohibited when:

- any P0 or P1 blocker remains;
- a critical placeholder is MISSING or merely assumed;
- chats fail to open or an overlay blocks tap;
- messages duplicate, drafts are lost, or transfers fail recovery;
- one-time replay or protected-content forwarding/sharing is possible;
- preview changes read state;
- migration loses data or rollback is unverified;
- baseline frame-rate, memory, crash, or hang gates fail;
- a critical auth, accessibility, privacy, or security flow is broken;
- App Store privacy declarations, entitlements, background modes, or log redaction are incomplete.

Old code may be deleted only after accepted parity, successful staged rollout, rollback-window completion, and an explicit old-code deletion gate from Prompt 27 and Prompt 28.
