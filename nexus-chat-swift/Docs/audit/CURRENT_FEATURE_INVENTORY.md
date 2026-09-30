# Nexus iOS — инвентаризация функций

Дата аудита: 2026-07-18. Актуализировано: 2026-08-11.

## Обозначения

| Статус | Значение |
| --- | --- |
| IMPLEMENTED | Production adapter и client flow присутствуют в Swift tree |
| PARTIAL | Реализована ограниченная часть; указан точный пробел |
| FAIL_CLOSED | UI/boundary может существовать, но production action намеренно недоступен |
| CLIENT_VERIFIED | Client boundary покрыта локальными contract/regression tests; backend/device qualification может оставаться открытой |
| RELEASE-INACTIVE | Изолированная реализация не подключена к app graph/artifact |
| PRODUCTION UNAVAILABLE | Production authority/activation отсутствует; blocker открыт |
| CLIENT_ONLY | Backend не требуется; локальное поведение |
| DEBUG_ONLY | Доступно только explicit preview/demo path |
| NOT_FOUND | Реализация в текущем Swift tree не найдена |

Статус не заменяет live-backend, signed-device или Figma parity verification.

## Identity и shell

| Capability | Статус | Подтверждённая граница |
| --- | --- | --- |
| Registration by email/code | IMPLEMENTED | AuthStore/AuthRepository/LiveAuthRemoteAPI |
| Login by email/code | IMPLEMENTED | AuthStore/AuthRepository/credential vault |
| Resend cooldown/rate-limit UI | IMPLEMENTED | AuthStore state machine |
| Token refresh | IMPLEMENTED | LiveAPIClient single-flight refresh |
| Logout | IMPLEMENTED | Auth repository/vault cleanup |
| Multiple stored accounts/account switching | PARTIAL | Vault/account boundaries есть; полный product UX/device race matrix не подтверждён |
| Legacy Flutter credential import | PARTIAL / CLIENT_VERIFIED | Bounded allowlisted non-destructive Keychain migration uses exact legacy-row identity and marks completion only after native writes. Startup preserves `repair → migration` ordering for at most two complete attempts; cancellation is not retried. Targeted bootstrap repair removes only structurally readable invalid pre-policy native owners while preserving valid accounts; malformed/ambiguous state fails closed. Full installed-version/device migration matrix remains open |
| Four-tab shell | IMPLEMENTED | Contacts, Calls, Chats, Settings |
| Deep link/push routing | IMPLEMENTED | App coordinator/notification router; production push token blocker остаётся |
| Protected navigation restoration | PARTIAL / CLIENT_VERIFIED | SQLite v10 restores the last product tab, exact account-owned chat and server/client message reading anchor only after app-lock unlock and only when no external route wins. Codec and persistence API share the exact 160-byte account-ID policy; offline cache is followed by authoritative role/kind/existence reconciliation, with stale-write/logout barriers and focused route/scroll tests. Search, sheets/overlays and a full signed-device lifecycle matrix are not restored/qualified |
| Remote rollout/kill switch | CLIENT PHASE A IMPLEMENTED / RELEASE-INACTIVE; PRODUCTION UNAVAILABLE; CB-003 OPEN | Изолированный target: 42/42 tests, gate 2 positive/41 negative, macOS + explicit arm64 Simulator/iPhoneOS SDK Release compiles и чистый canonical Release app artifact. Нет production key/HSM/fetch/safe fallback, runtime owner/transitions или device/staging drill; это не operational kill switch |

## Chats и discovery

| Capability | Статус | Ограничение |
| --- | --- | --- |
| Offline-first chat list | IMPLEMENTED | SQLite cache + remote refresh |
| All/Unread/Personal/Groups/Channels filters | IMPLEMENTED | Client filtering over authoritative chat models |
| Archive/pin/mute/read mutations | IMPLEMENTED | Optimistic rollback + remote adapters |
| Hide/show chats | IMPLEMENTED | Hidden list защищён device-owner auth |
| Delete/leave chat | IMPLEMENTED | Server-derived role guard + confirmation |
| Clear history | PARTIAL | Mutation есть; authoritative cache/tombstone invalidation contract отсутствует |
| Global messages/groups/channels search | IMPLEMENTED | Audited search routes |
| User search | IMPLEMENTED | Dedicated user search adapter |
| Chat folders | NOT_FOUND | Нет authoritative routes/DTO; локальная несинхронизируемая версия не создана |
| Native row swipe actions | IMPLEMENTED | UI присутствует; release regression UI suite отсутствует |

## Messaging

| Capability | Статус | Ограничение |
| --- | --- | --- |
| Cached timeline/pagination | IMPLEMENTED | SQLite + MessagingStore/repository |
| Per-chat drafts | IMPLEMENTED | ComposerDraftStore |
| Optimistic text send/retry | IMPLEMENTED | Stable client message identity |
| Photo/video/document/voice upload | IMPLEMENTED | `/files/upload` + messages adapter |
| Video notes | PARTIAL | Capture/render paths есть; complete device/backend qualification не найдена |
| Reply | IMPLEMENTED | Reply metadata + optimistic flow |
| Edit/delete | IMPLEMENTED | Server adapters + rollback |
| Reactions | IMPLEMENTED | Server mutation + rendering |
| Read receipts | PARTIAL | Basic read mutation; full participant/time/thread matrix не подтверждена |
| Pin/unpin | IMPLEMENTED | Persisted message actions |
| Forward | IMPLEMENTED | Server-returned target chats |
| Copy/share | IMPLEMENTED | Local/system integration |
| Message search | IMPLEMENTED | Server-backed search |
| Contact/location/poll/checklist receive | IMPLEMENTED | Strict receive-only decoding/rendering |
| Contact/location/poll/checklist typed send | FAIL_CLOSED | Authoritative request/error/idempotency DTOs отсутствуют |
| Secret chat plaintext | FAIL_CLOSED | Plaintext fallback запрещён |
| Threads/topics | PARTIAL | Reply/thread-like metadata exists; полный отдельный thread lifecycle не подтверждён |
| Scheduled/recurring sends | NOT_FOUND | Нет production client/backend scheduler integration |
| Full rich-text composer/entities | NOT_FOUND | Comprehensive TextKit 2 entity pipeline не найден |

## Media и transfers

| Capability | Статус | Ограничение |
| --- | --- | --- |
| Image preview | IMPLEMENTED | Bounded remote image repository |
| AVPlayer video/audio playback | IMPLEMENTED | Playback coordinator/presentation adapters |
| Voice recording/waveform/playback | IMPLEMENTED | NativeVoiceRecorder + messaging UI |
| Video-note capture | PARTIAL | Native recorder есть; device/codec/transition qualification открыта |
| Signed media URL refresh | IMPLEMENTED | Ordinary media resource service |
| Document Quick Look/share | IMPLEMENTED | Foreground bounded download |
| Transfer deduplication | PARTIAL | Resource service limits/dedupe есть в отдельных paths; общего scheduler/store нет |
| Background upload/download | NOT_FOUND | Background URLSession pipeline не найден |
| Resumable/Range transfer | NOT_FOUND | Server contract и client scheduler отсутствуют |
| Full media editor | NOT_FOUND | Crop/draw/text/album atomic editor не найден |
| Picture in Picture | NOT_FOUND | Единого production PiP coordinator не найдено |
| Unified downloads screen | NOT_FOUND | Отдельный feature отсутствует |

## Stories, contacts и communities

| Capability | Статус | Ограничение |
| --- | --- | --- |
| Stories rail/viewer | IMPLEMENTED | Live API/store/viewer |
| Text/image/video story publish | IMPLEMENTED | Media/API flows присутствуют |
| Viewed deduplication | IMPLEMENTED | Store/API boundary |
| Story reactions/replies/delete | IMPLEMENTED | Authorized remote operations |
| Story archive/profile grid/viewer list | NOT_FOUND | Полный lifecycle не найден |
| Contacts search/add | IMPLEMENTED | Communities/user APIs |
| Contact block/unblock/report | IMPLEMENTED | Rollback-capable mutations |
| Open/create personal chat | IMPLEMENTED | Authoritative server chat resolution |
| Groups/channels create/join/leave/delete | IMPLEMENTED | Communities API with role guards |
| Members/admins/invites/join requests | IMPLEMENTED | Remote administration flows |
| Community moderation matrix | PARTIAL | Реализованные operations есть; полный backend policy/abuse suite не подтверждён |

## Profile, settings и privacy

| Capability | Статус | Ограничение |
| --- | --- | --- |
| Profile read/edit | IMPLEMENTED | `/users/me` family/adapters |
| Username/bio/avatar history | IMPLEMENTED | ProfileStore/API |
| Active sessions/revoke | IMPLEMENTED | Sessions API |
| Privacy visibility | IMPLEMENTED | Profile privacy adapters |
| Blocked users/reporting | IMPLEMENTED | Profile/user routes |
| Notification preferences | IMPLEMENTED | Exact four-boolean GET/PUT contract + rollback |
| Appearance preference | CLIENT_ONLY | Local preference/UI |
| Language preference | PARTIAL | Picker и exact guest/account locale session есть; Auth использует один authoritative catalog с 80 полными RU/EN ключами. Shell/chat/calls/settings/stories ещё не переведены целиком в catalog, RTL/product-wide audit открыт |
| Account-owned cache controls | IMPLEMENTED | Profile data ownership manager |
| QR profile | IMPLEMENTED | Local render from profile identity |
| Subscriptions/entitlements view | PARTIAL | Показывает подтверждённое state; full purchase/subscription lifecycle не найден |
| App lock/Face ID | CLIENT_ONLY | LocalAuthentication/preferences |
| Two-step account deletion | IMPLEMENTED | Request/confirm + cleanup journal; signed-device E2E evidence открыта |

## Calls и realtime

| Capability | Статус | Ограничение |
| --- | --- | --- |
| 1:1 audio calls | IMPLEMENTED | REST/signaling/WebRTC/CallKit runtime |
| 1:1 video calls | IMPLEMENTED | Local/remote RTC video surface |
| Incoming PushKit/CallKit | IMPLEMENTED | Runtime present; real signed-device qualification open |
| SDP answer/ICE/setup recovery | IMPLEMENTED | CallCoordinator/signaling adapters |
| Terminal timeout/hangup teardown | IMPLEMENTED | Runtime/main signaling monitors |
| Call history | IMPLEMENTED | LiveCallHistoryService/UI |
| Group calls | NOT_FOUND | No production group-call runtime/UI |
| Main WebSocket invalidation hints | IMPLEMENTED | Bounded hints + authoritative REST refresh; payload не становится UI truth |
| Durable main WebSocket replay/ACK | CLIENT_VERIFIED / BACKEND_QUALIFICATION_OPEN | SQLite cursor/causal revision/receipts/exact chat scopes, cursor+revision CAS, bounded unknown quarantine, non-destructive replay reset и ACK-after-commit покрыты local tests; полный server catalog/reconnect matrix открыты |

## Push, E2EE и security

| Capability | Статус | Ограничение |
| --- | --- | --- |
| APNs registration bridge | IMPLEMENTED | App delegate receives APNs state |
| FCM registration | IMPLEMENTED / DEVICE_QUALIFICATION_OPEN | Firebase Messaging 12.14.0 and client config linked; authoritative project and signed-device delivery still require evidence |
| Push token register/delete API | IMPLEMENTED | Account-scoped coordinator/remote API |
| Native E2EE core/wire/state | IMPLEMENTED | Swift module + Rust XCFramework + tests |
| Production E2EE activation | FAIL_CLOSED | Server capability disabled; review/interop not accepted |
| Keychain credential isolation | IMPLEMENTED | Actor vault, account-scoped records |
| Privacy manifest | IMPLEMENTED | Artifact exists; legal/App Store validation pending |
| Explicit UI preview fixtures | DEBUG_ONLY | Requires `--nexus-ui-preview` |

## Quality capability inventory

| Capability | Статус |
| --- | --- |
| Swift package unit/contract tests | IMPLEMENTED |
| UI test bundle | PARTIAL — targeted Auth/chat/conversation/stories/calls/settings smokes есть; authenticated staging, signed-device и полный current-tree matrix отсутствуют |
| Snapshot tests | NOT_FOUND |
| Figma reference/actual/diff automation | NOT_FOUND |
| CI pipeline | IMPLEMENTED / PARTIAL — required native boundary/secret, Swift test + Release build и Rust audit jobs; UI/snapshot/performance/SBOM jobs открыты |
| SwiftLint/SwiftFormat gate | NOT_FOUND |
| Instruments baseline in repository | PARTIAL — prose baseline exists, reproducible trace artifacts не найдены |
| Accessibility automated audit | PARTIAL — deterministic VoiceOver semantics, 44 pt target, Dynamic Type geometry and Reduce Motion regressions есть; complete device audit отсутствует |
| RU/EN String Catalog | PARTIAL — 80/80 Auth keys have non-empty RU and EN values; remaining product surfaces are outside this catalog |
