# Unknown Register

`UNKNOWN` means the repository does not contain authoritative evidence.

| ID | Unknown | Why it matters | Owner needed | Blocks | Deadline |
|---|---|---|---|---|---|
| U-001 | Approved minimum iOS for the native client | Determines navigation APIs, fallback cost, device coverage, and migration eligibility | Product + iOS lead | App target/rollout | Before Phase 1 sign-off |
| U-002 | Dark-first, dual-theme, or light-first product decision | Prompt text says both “Light Glass” and “Liquid Black” | Product/design | Visual sign-off | Before design-system freeze |
| U-003 | Authoritative OpenAPI/JSON schemas and fixtures | Client parsing is permissive and cannot prove contract compatibility | Backend | Networking production readiness | Before live API activation |
| U-004 | WebSocket event catalog, envelope version, ordering and replay rules | Required for idempotent realtime and offline reconciliation | Backend | Sync engine | Before realtime activation |
| U-005 | Stable idempotency contract for message send/uploads/schedules | Needed to prevent duplicate messages and occurrences | Backend | Send/transfer/scheduling | Before those slices |
| U-006 | Production data volumes and cache sizes | Determines persistence choice and performance budgets | Backend/data/analytics | Persistence final choice | Before persistence freeze |
| U-007 | Existing-user migration policy and supported Flutter versions | Determines Keychain/UserDefaults migration matrix and downgrade path | Product/release | Rollout | Before TestFlight migration |
| U-008 | Backend support for one-time atomic lease and device claim | Client-only protection cannot guarantee one view | Backend/security | Ephemeral media | Before feature activation |
| U-009 | E2EE scope, algorithms, key lifecycle, recovery and multi-device protocol | Must not be inferred or invented | Security/backend | Secret chat/protected media | Before crypto implementation |
| U-010 | Call media engine and signaling contract ownership | Current Flutter code mixes WebRTC/LiveKit/native bridges | RTC/backend | Calls | Before native call slice |
| U-011 | Approved Figma flows, brand assets and visual owner | “Beautiful/original” needs objective acceptance references | Product/design | Final UI sign-off | Before component freeze |
| U-012 | Staging URL, test accounts and seeded datasets | Required for integration/UI/performance tests | QA/backend | End-to-end gates | Before Phase 2 exit |
| U-013 | Crash, hang, launch, memory, FPS and latency baselines | “Faster” must be measurable | Mobile/analytics | Performance claims | Before parity sign-off |
| U-014 | CI, signing, TestFlight cohort and remote flag provider | Required for controlled delivery and rollback | Release/DevOps | Rollout | Before canary |
| U-015 | Legal/privacy retention, account export/deletion, age and payment rules | Affects storage, logs, subscription and onboarding | Legal/product | Release | Before production review |
| U-016 | Whether web/Android remain Flutter | “Everything to Swift” can only apply to Apple clients | Product | Program scope | Before old-code deletion |

