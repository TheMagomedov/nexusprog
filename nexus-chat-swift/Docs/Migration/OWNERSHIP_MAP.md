# Nexus Native Rewrite — Ownership Map

Status: PROVISIONAL — role ownership is defined; individual names are UNKNOWN

## 1. Ownership rules

1. Every artifact, module, backend contract, data store, event stream, migration,
   feature flag, rollout cohort, metric, and rollback has one accountable owner.
2. A committee may review, but accountability cannot be shared ambiguously.
3. Data write ownership and event-ingestion ownership are explicit for every
   legacy, shadow, canary, and native mode.
4. Security, legal, accessibility, and release approval cannot be self-approved
   by the feature implementer.
5. An UNKNOWN owner blocks the corresponding gate; “the team” is not an owner.
6. Ownership transfers require a dated handoff record and updated runbook.
7. On-call/incident ownership is assigned before external TestFlight or App
   Store exposure.

## 2. Required roles

| Role ID | Role | Accountable decisions |
| --- | --- | --- |
| ROLE-PRODUCT | Product owner | Scope, MUST/SHOULD/COULD/OUT, IA, account limits, minimum OS business impact, release scope |
| ROLE-IOS-ARCH | Lead iOS architect | Module graph, Swift/concurrency boundaries, composition, ADR quality |
| ROLE-IOS-FEATURE | Feature iOS owner | Slice implementation, tests, metrics, flag, rollback |
| ROLE-BACKEND | Backend/API owner | REST schemas, errors, idempotency, pagination, authorization, fixtures |
| ROLE-REALTIME | Realtime owner | Event envelope/version/order/replay, cursor and reconciliation semantics |
| ROLE-DATA | Data/persistence owner | Production volumes, schema, migrations, integrity, retention implementation |
| ROLE-SECURITY | Security owner | Threat model, keys, sessions, protected media, secrets, pen-test, incident response |
| ROLE-DESIGN | Product design owner | Figma source, Liquid Black/Glass tokens, visual acceptance, theme policy |
| ROLE-A11Y-L10N | Accessibility/localization owner | Accessibility matrix, languages, RTL, localized acceptance |
| ROLE-QA | QA/test architecture owner | Environments, fixtures, matrix, release blockers, test evidence |
| ROLE-PERF | Performance owner | Baselines, target devices, budgets, Instruments/MetricKit evidence |
| ROLE-RELEASE | Release/DevOps owner | CI, signing, flags, cohorts, dashboards, TestFlight/App Store, rollback execution |
| ROLE-RTC | RTC/calls owner | Media engine, signaling, CallKit, VoIP, audio/video quality and recovery |
| ROLE-LEGAL | Legal/privacy/business owner | Retention, age/consent, export/delete, privacy labels, payment/subscription policy |
| ROLE-SUPPORT | Support/operations owner | User communication, incident intake, migration/support playbooks |

Individual assignments for every role are UNKNOWN. U-014 specifically blocks
Release/DevOps ownership and infrastructure; U-010 blocks RTC ownership.

## 3. Artifact ownership

| Artifact family | Accountable role | Required reviewers | Current status |
| --- | --- | --- | --- |
| Discovery Packet and inventories | ROLE-PRODUCT | iOS, Backend, QA, Design, Security | IN_PROGRESS |
| UNKNOWN/Risk/Constraints registers | ROLE-IOS-ARCH | All affected owners | Active; names UNKNOWN |
| API Inventory and fixtures | ROLE-BACKEND | iOS, QA, Security | Client-derived; not authoritative |
| Event Catalog | ROLE-REALTIME | Backend, iOS, QA | UNKNOWN U-004 |
| Data Map and volumes | ROLE-DATA | Backend, iOS, Security | Partial; U-006 |
| Threat model/key hierarchy | ROLE-SECURITY | Backend, iOS, Legal | Draft/UNKNOWN U-009 |
| Performance baseline/budgets | ROLE-PERF | iOS, QA, Product | Baseline UNKNOWN U-013 |
| Design system/Figma acceptance | ROLE-DESIGN | iOS, A11Y, Product, Perf | Direction accepted; references U-011 |
| Architecture ADRs/module graph | ROLE-IOS-ARCH | Feature, Security, Backend as applicable | Provisional/accepted per ADR |
| Master plan/phase gates | ROLE-IOS-ARCH | Product, Backend, QA, Security, Release | PROVISIONAL |
| Feature flags/cohorts | ROLE-RELEASE | Product, iOS, Security, QA | Provider UNKNOWN U-014 |
| Test strategy/reports | ROLE-QA | Feature, Security, Perf, A11Y | Not yet produced |
| Migration plans/reports | ROLE-DATA | iOS, Security, QA, Release | Policy UNKNOWN U-007 |
| Final parity/GO-NO-GO | ROLE-RELEASE | Product, iOS, Backend, Security, QA, Design | Not started |

## 4. Module and vertical-slice ownership

| Area | Accountable engineering role | Contract/data approver | Independent gate approver |
| --- | --- | --- | --- |
| Core/Domain/Concurrency | ROLE-IOS-ARCH | ROLE-IOS-ARCH | ROLE-QA |
| Networking/Auth interceptor | ROLE-IOS-FEATURE | ROLE-BACKEND + ROLE-SECURITY | ROLE-QA |
| Realtime/sync | ROLE-IOS-FEATURE | ROLE-REALTIME + ROLE-DATA | ROLE-QA |
| Persistence/migrations/FTS | ROLE-DATA | ROLE-SECURITY + ROLE-IOS-ARCH | ROLE-QA + ROLE-RELEASE |
| Security/Keychain/protected stores | ROLE-SECURITY | ROLE-BACKEND where protocol-bound | ROLE-QA |
| Design system/motion | ROLE-DESIGN | ROLE-IOS-ARCH | ROLE-A11Y-L10N + ROLE-PERF |
| Auth/registration/accounts | ROLE-IOS-FEATURE | ROLE-BACKEND + ROLE-SECURITY | ROLE-QA + ROLE-PRODUCT |
| App Shell/navigation/app lock | ROLE-IOS-FEATURE | ROLE-PRODUCT + ROLE-SECURITY | ROLE-QA + ROLE-A11Y-L10N |
| Chat List/basic messaging | ROLE-IOS-FEATURE | ROLE-BACKEND + ROLE-REALTIME | ROLE-QA + ROLE-PERF |
| Renderer/composer | ROLE-IOS-FEATURE | ROLE-IOS-ARCH | ROLE-QA + ROLE-PERF + ROLE-A11Y-L10N |
| Transfer/downloads | ROLE-IOS-FEATURE | ROLE-BACKEND + ROLE-DATA | ROLE-QA + ROLE-PERF |
| Voice/video notes/media editor | ROLE-IOS-FEATURE | ROLE-BACKEND + ROLE-SECURITY | ROLE-QA + ROLE-PERF |
| Ephemeral/protected media | ROLE-SECURITY | ROLE-BACKEND | ROLE-QA; Product cannot waive security |
| Replies/threads/forwarding | ROLE-IOS-FEATURE | ROLE-BACKEND + ROLE-SECURITY | ROLE-QA |
| Stories/profiles/status | ROLE-IOS-FEATURE | ROLE-BACKEND + ROLE-DESIGN | ROLE-QA + ROLE-PERF |
| Contacts/groups/channels | ROLE-IOS-FEATURE | ROLE-BACKEND + ROLE-PRODUCT | ROLE-QA + ROLE-SECURITY |
| Search/browser/documents/Twitch/PiP | ROLE-IOS-FEATURE | ROLE-SECURITY + ROLE-LEGAL | ROLE-QA + ROLE-PERF |
| Scheduling/notifications/read | ROLE-IOS-FEATURE | ROLE-BACKEND + ROLE-REALTIME | ROLE-QA |
| Settings/devices/subscriptions | ROLE-IOS-FEATURE | ROLE-BACKEND + ROLE-LEGAL | ROLE-QA + ROLE-SECURITY |
| Calls/group calls | ROLE-RTC | ROLE-BACKEND + ROLE-SECURITY | ROLE-QA + ROLE-PERF |

The actual individual ROLE-IOS-FEATURE owner may differ by row. Each flag entry
MUST name the person/team before canary.

## 5. Data ownership by rollout mode

| Mode | Read owner | Write owner | Event owner | Migration owner | Rollback owner |
| --- | --- | --- | --- | --- | --- |
| legacy | Flutter/legacy store | Flutter/legacy path | Legacy connection/reducer | ROLE-DATA observes only | ROLE-RELEASE |
| shadow | Legacy remains authoritative; native may compare | Legacy only | Legacy only; native shadow cannot acknowledge side effects | ROLE-DATA creates reports | ROLE-RELEASE |
| canary | Declared native repository for eligible account/slice | Exactly one declared owner | Exactly one declared reducer/ack owner | ROLE-DATA with feature owner | ROLE-RELEASE + feature owner |
| native | Native repository for release scope | Native owner | Native reducer | ROLE-DATA | ROLE-RELEASE |

Dual-write is exceptional. It requires an ADR defining idempotency keys,
ordering, conflict authority, observability, failure handling, and rollback.
“Keep both updated” is not a valid ownership design.

## 6. Decision and approval map

| Decision | Accountable | Must approve or provide evidence |
| --- | --- | --- |
| Native minimum iOS | ROLE-PRODUCT | iOS, analytics/data, Release |
| Dark-first/dual/light policy | ROLE-PRODUCT | Design, A11Y, iOS |
| API/event contract activation | ROLE-BACKEND / ROLE-REALTIME | iOS, QA, Security |
| Persistence production choice | ROLE-DATA | iOS Architecture, Security, QA |
| E2EE/one-time activation | ROLE-SECURITY | Backend, QA; Product cannot override failed gate |
| Renderer choice | ROLE-IOS-ARCH | Performance, QA, A11Y |
| RTC/call engine | ROLE-RTC | Backend, Security, iOS, QA |
| Subscription purchase path | ROLE-PRODUCT | Legal, Backend, Release |
| Canary expansion | ROLE-RELEASE | Product, QA, feature owner, Security where relevant |
| GO/NO-GO | ROLE-RELEASE | Product, iOS, Backend, Security, QA; no P0/P1 waiver |
| Old-code deletion | ROLE-PRODUCT | Release, Data, Security, QA, Support |

## 7. Incident ownership

- Security/secret/protected-content incident: ROLE-SECURITY leads; ROLE-RELEASE
  disables flags/cohorts; Backend revokes server credentials/access.
- Data/migration/duplicate-send incident: ROLE-DATA leads integrity containment;
  feature and Backend owners reconcile; Release stops expansion.
- Crash/hang/performance incident: feature owner plus ROLE-PERF; Release controls
  cohort/rollback.
- Auth/account incident: Auth feature owner plus Security and Backend; account
  mixing is P0.
- Calls incident: ROLE-RTC plus Backend and Release.
- User communication and support recovery: ROLE-SUPPORT with Product/Legal.

Runbooks and named on-call contacts are UNKNOWN and block external rollout.

## 8. Ownership acceptance

Before Gate G1, name the owners for Product, iOS Architecture, Backend,
Realtime, Data, Security, Design, A11Y/Localization, QA, and Performance.

Before any external TestFlight cohort, additionally name Release/DevOps, Legal,
Support, feature-level on-call, and RTC if calls are in scope.

Every assignment MUST include contact path, backup owner, repository/service
scope, escalation path, and acceptance signature. No schedule estimate is
required or implied.

