# Feature Inventory

Status: `IN_PROGRESS`  
Snapshot date: 2026-07-15  
Legacy source: `../../../nexus-chat-flutter`  
Target: native Apple client in `../..`

## 1. Evidence and status vocabulary

This inventory is a static source audit. A Dart class, screen, test, endpoint
string, or native bridge proves that a product concept exists in the client; it
does not prove that production backend support or an end-to-end scenario works.

- `VERIFIED_SOURCE`: implementation and integration entry points are visible in
  the canonical Flutter tree.
- `PARTIAL`: substantial code exists, but transport, capability, persistence,
  or end-to-end integration is incomplete or conditional.
- `DISABLED`: the legacy client explicitly prevents use.
- `UNKNOWN`: authoritative product/backend/runtime evidence is absent.
- `ASSUMPTION`: reversible target planning choice; never release evidence.

Product priority, product owner, rollout cohort, and final acceptance owner are
`UNKNOWN` for every row unless supplied later. They must be added to the final
acceptance matrix before a parity or GO claim.

## 2. Audited source boundary

| Item | Verified finding |
|---|---|
| Canonical client | `nexus-chat-flutter`, not the nested `nexus-chat-flutter/nexus_chat` scaffold and not the divergent root `lib` fragments |
| Production Dart | 457 files, approximately 204,707 lines |
| Dart tests | 226 files, approximately 39,796 lines |
| Existing native iOS | 12 Swift files in `ios/Runner`, approximately 10,966 lines |
| App version | `1.0.248+255` in `pubspec.yaml` |
| State ownership | Flutter `StatefulWidget`, Provider `ChangeNotifier`, a minimal Riverpod adapter, singleton services, streams, `ValueNotifier`, and static globals |
| Native rewrite boundary | iPhone/iPad client; `main_web.dart`, `web_messenger_screen.dart`, and `web_qr_login_screen.dart` remain a separate web product decision (`U-016`) |
| Localization | RU/EN ARB files expose only 49 keys each; Russian/user-facing literals remain distributed across at least 163 Dart files |

The Flutter worktree is heavily modified and includes important untracked
architecture code. Git `HEAD` alone is not a valid executable specification.
Discovery and parity fixtures must record a dated working-tree snapshot.

## 3. Authentication, identity, accounts, and sessions

| ID | Legacy capability | Evidence/current maturity | Backend or policy dependency | Swift destination |
|---|---|---|---|---|
| AUTH-001 | Email code sign-in | `VERIFIED_SOURCE`: `/send-code` with `is_login`, pending challenge with expiry, `/verify-code` | Response/error schema is `UNKNOWN` (`U-003`) | `NexusAuth`: `AuthenticationClient` actor, `AuthStore` on `MainActor` |
| AUTH-002 | Email code registration | `VERIFIED_SOURCE`: verification may return a temporary token and route to profile setup | Temporary-token lifetime and retry semantics are `UNKNOWN` | `NexusAuth`: typed registration state machine |
| AUTH-003 | Initial profile setup | `VERIFIED_SOURCE`: username/display name/avatar flow and `/set-profile` | Validation, uniqueness, avatar limits need authoritative fixtures | `NexusAuth` + `NexusDomain.UserProfile` |
| AUTH-004 | Current-profile fetch/edit | `VERIFIED_SOURCE`: `/users/me`, profile PATCH, avatar upload | Field aliases are permissively decoded; canonical schema is `UNKNOWN` | `NexusNetworking` DTOs + profile repository |
| AUTH-005 | Access/refresh token lifecycle | `VERIFIED_SOURCE`: bearer auth, `/refresh-token`, single-flight retry, logout callback | Token expiry/rotation/reuse rules are `UNKNOWN` | `NexusSecurity.TokenVault` + actor-owned refresh coordinator |
| AUTH-006 | Offline cached identity | `VERIFIED_SOURCE`: secure account record plus SharedPreferences profile snapshot | Staleness and retention policy are `UNKNOWN` | Keychain account descriptor + SQLite/UserDefaults non-secret snapshot |
| AUTH-007 | Up to three accounts | `VERIFIED_SOURCE`: add, remove, switch, immediately restore cached snapshot, then reconnect/refresh | Maximum three appears client-enforced; server policy is `UNKNOWN` | `AccountCoordinator`, account-scoped repositories and services |
| AUTH-008 | Logout/revoke cleanup | `VERIFIED_SOURCE`: tokens, realtime, push/VoIP binding, caches, and web cleanup are coordinated | Exact server revoke and retention behavior are `UNKNOWN` | idempotent `SessionTeardownActor` with tested cleanup plan |
| AUTH-009 | App lock | `VERIFIED_SOURCE`: lock gate/setup/service and lifecycle integration | PIN/biometric/remote policy and migration rules are `UNKNOWN` | `LocalAuthentication`, Keychain metadata, privacy-cover coordinator |
| AUTH-010 | Active device sessions | `VERIFIED_SOURCE`: list, current-session metadata, revoke one/others, push binding | Device trust and displayed IP/user-agent authority are `UNKNOWN` | `DeviceSessionStore` + settings route |
| AUTH-011 | QR web login | `VERIFIED_SOURCE` for Flutter web/mobile handoff components | Web ownership and QR handshake contract are `UNKNOWN` | Preserve mobile scanner/approval route only after contract fixtures |

## 4. App shell, navigation, design, and platform behavior

| ID | Legacy capability | Evidence/current maturity | Dependency/gap | Swift destination |
|---|---|---|---|---|
| SHELL-001 | Authenticated/unauthenticated root routing | `VERIFIED_SOURCE`: `_AppEntry` selects auth challenge, main shell, or auth screen | Root restoration rules are implicit | `NexusAppFeature.AppCoordinator` with typed root state |
| SHELL-002 | Five-tab shell | `VERIFIED_SOURCE`: Calls, Chats, Contacts, Groups, Profile; Chats is default | Final information architecture is `UNKNOWN` | SwiftUI `TabView` + typed `TabCoordinator` |
| SHELL-003 | Lazy tab state retention | `VERIFIED_SOURCE`: `LazyIndexedStack` preserves initialized tabs | Memory policy for inactive heavy tabs is not measured | Per-tab navigation paths and lifecycle/resource suspension |
| SHELL-004 | Imperative navigation/modals | `VERIFIED_SOURCE`: widespread `Navigator`/`MaterialPageRoute` | No authoritative deep-link or modal catalog (`UNKNOWN`) | `NavigationStack`, typed `AppRoute`, sheet/full-screen route models |
| SHELL-005 | Global overlays/geometry/arbitration | `VERIFIED_SOURCE`: `NexusSystemHost`, overlay host, geometry registry, scroll/interaction coordinators | Runtime performance evidence is absent | one `OverlayHost`, actor/resource ownership, bounded geometry registry |
| SHELL-006 | Native/fallback glass controls | `VERIFIED_SOURCE`: UIKit platform view uses `UIGlassEffect` on iOS 26 and blur/material fallback earlier | Approved minimum iOS and theme direction are `U-001`/`U-002` | `NexusDesignSystem`, system-first Liquid Glass control layer |
| SHELL-007 | Accessibility environment adaptation | `VERIFIED_SOURCE`: reduce transparency/motion, contrast, thermal and low-power hooks exist | Per-screen audit and runtime coverage are `UNKNOWN` | environment values, accessible fallbacks, test matrix |
| SHELL-008 | RU/EN localization | `PARTIAL`: ARB exists, but most copy is manual or hardcoded | Supported-language/RTL policy is `UNKNOWN` | String Catalog, pluralization, localized accessibility copy |
| SHELL-009 | Deep links and universal links | `VERIFIED_SOURCE`: `nexus`, `nexuschat`, associated domains, invite/call/session routes | Full route grammar and authorization matrix are `UNKNOWN` | `DeepLinkCoordinator` with typed validated intents |
| SHELL-010 | Push/background lifecycle | `VERIFIED_SOURCE`: Firebase messaging, APNs, VoIP, background modes, reconnect/cleanup | Production entitlement/signing fixtures are absent | direct APNs/Firebase delegates, background task and call coordinators |

## 5. Chat discovery, lists, search, and conversation lifecycle

| ID | Legacy capability | Evidence/current maturity | Dependency/gap | Swift destination |
|---|---|---|---|---|
| LIST-001 | Offline-first chat list | `VERIFIED_SOURCE`: cached chats render before network refresh and realtime updates | Ordering/version contract is `UNKNOWN` | `NexusChatList.ChatListStore` backed by repository/sync actor |
| LIST-002 | Personal/group/channel/saved/secret chat kinds | `VERIFIED_SOURCE` in `Chat`; secret behavior is separately disabled | Canonical enum values and unknown-kind behavior need fixtures | tolerant DTO enum -> closed domain enum with `.unknown` |
| LIST-003 | Search chats/users/global results | `VERIFIED_SOURCE`: local and server search paths | Ranking, pagination, privacy and debounce contract are `UNKNOWN` | FTS/local search actor + remote search repository |
| LIST-004 | Archive/unarchive | `VERIFIED_SOURCE`: list actions and two archive screen implementations exist | `archive_screen.dart` vs `archived_chats_screen.dart` ownership is ambiguous | one `ArchiveRoute` and repository operation |
| LIST-005 | Pin, mute, read/unread, hide, soft-delete/undo | `VERIFIED_SOURCE`: swipe/context actions and notification policy integration | Server idempotency/undo window are `UNKNOWN` | `ChatListInteractionCoordinator` + optimistic operation journal |
| LIST-006 | Story/status rail above chats | `VERIFIED_SOURCE`: legacy and newer story implementations coexist | Canonical story model must be selected | `NexusStories.StoryRailStore`, not chat-list-owned media sessions |
| LIST-007 | Public group/channel discovery and join | `VERIFIED_SOURCE` in Groups screen/services | Join approval/invite schemas need fixtures | `NexusCommunities.DiscoveryStore` |
| LIST-008 | Presence, typing, unread and mentions | `VERIFIED_SOURCE`: REST cache plus WebSocket updates | Ordering, TTL and replay semantics are `U-004` | realtime reducer with version/idempotency checks |

## 6. Core messaging and composer

| ID | Legacy capability | Evidence/current maturity | Dependency/gap | Swift destination |
|---|---|---|---|---|
| MSG-001 | Paginated offline-first messages | `VERIFIED_SOURCE`: merge/cache/pagination and up to 1,000 cached messages per chat | Production volumes and cursor contract are `U-006`/`U-003` | `NexusMessaging.MessageRepository`, SQLite pages/tombstones |
| MSG-002 | Optimistic text send | `VERIFIED_SOURCE`: client IDs, pending/failed states, HTTP/WS, durable outbox/retry | Stable idempotency is `U-005` | send actor with client/server ID reconciliation |
| MSG-003 | Delivery/read state | `VERIFIED_SOURCE`: sent/delivered/read events and cursors | Authoritative timestamp, multi-device merge and privacy rules are `UNKNOWN` | monotonic delivery reducer |
| MSG-004 | Typing and presence in conversation | `VERIFIED_SOURCE` | Expiry/throttling/event ordering is `UNKNOWN` | ephemeral realtime state, never durable truth |
| MSG-005 | Drafts | `VERIFIED_SOURCE`: per-account/per-chat composer drafts and advanced feature drafts | Cross-version serialization/migration is `UNKNOWN` | versioned SQLite draft documents |
| MSG-006 | Reply and swipe reply | `VERIFIED_SOURCE`: two overlapping reply package surfaces, immutable reference models, previews and navigation | Canonical model/package must be consolidated | `NexusMessaging.Replies` bounded API |
| MSG-007 | Exact quote and multi-quote rich reply | `VERIFIED_SOURCE`: UTF-16 ranges/entities/hash/rebase code exists | Unicode/server serialization fixtures are `UNKNOWN` | grapheme-safe domain model + server DTO adapter |
| MSG-008 | Cross-chat reply | `PARTIAL`: models, picker and permission validation exist | Server authorization and inaccessible-source behavior need proof | feature-flagged reply coordinator |
| MSG-009 | Threads | `VERIFIED_SOURCE`: summaries, thread screen, drafts, read tracking, follow/mute and endpoints | Complete pagination/event schemas are `UNKNOWN` | `NexusThreads` store/repository/realtime reducer |
| MSG-010 | Message edit | `VERIFIED_SOURCE`: text/media snapshots, revisions, optimistic conflict coordinator, draft recovery | Expected-revision backend semantics need fixtures | `MessageEditCoordinator` with atomic revision repository |
| MSG-011 | Delete and clear history | `VERIFIED_SOURCE`: self/all scopes and optimistic UI | Retention, legal hold, tombstone and undo rules are `UNKNOWN` | explicit delete command DTO + durable tombstones |
| MSG-012 | Pin/unpin | `VERIFIED_SOURCE` | Permission and ordering rules need fixtures | repository command + realtime reducer |
| MSG-013 | Reactions and double-tap reaction | `VERIFIED_SOURCE`: quick/full picker and configurable default emoji | Reaction set, limits and idempotency are `UNKNOWN` | reaction coordinator and optimistic mutation log |
| MSG-014 | Forward and quick multi-recipient forward | `VERIFIED_SOURCE`: attribution/caption/privacy modes, optional comment, per-destination model | Server privacy and partial-failure contract are `UNKNOWN` | `NexusForwarding` coordinator + idempotency key |
| MSG-015 | Silent send | `VERIFIED_SOURCE` in composer/send paths | Server notification semantics need confirmation | send options DTO |
| MSG-016 | Scheduled/reminder/recurring/send-when-online | `PARTIAL`: models, recurrence/time-zone logic, drafts, capability probing and UI exist | Backend `/v1/scheduled-messages`, DST/idempotency behavior not proven | `NexusScheduling`, disabled unless capability is authoritative |
| MSG-017 | Group read-receipt details | `VERIFIED_SOURCE`: capability/policy models, readers/unread paging, search, visible cursor durable outbox | Privacy/limits/version schema are `UNKNOWN` | `NexusReadReceipts` actor/store |
| MSG-018 | Channel read-only and admin-aware composer | `VERIFIED_SOURCE` | Role/permission source of truth needs fixtures | capability policy derived from server role snapshot |
| MSG-019 | Message search and jump/highlight | `VERIFIED_SOURCE` | Search pagination/context contract and FTS parity need tests | local FTS + remote contextual search coordinator |

## 7. Attachments, capture, transfer, and playback

| ID | Legacy capability | Evidence/current maturity | Dependency/gap | Swift destination |
|---|---|---|---|---|
| MEDIA-001 | Gallery photo/video attachments and albums | `VERIFIED_SOURCE`: picker, preview/editor controls, compression, captions, upload | Format/size limits and backend upload protocol need fixtures | PhotosUI + media draft actor + transfer coordinator |
| MEDIA-002 | File/document attachments | `VERIFIED_SOURCE`: picker, upload/download, open/share controls | MIME allowlist, malware result and signed URL rules are `UNKNOWN` | `UIDocumentPicker`, security validator, background transfer |
| MEDIA-003 | Location attachment UI | `PARTIAL`: CoreLocation/MapKit delegate and typed module exist | Structured attachment transport explicitly unavailable | Keep UI behind server capability; direct CoreLocation/MapKit service |
| MEDIA-004 | Poll attachment UI | `PARTIAL`: editor/module exists | Structured transport explicitly unavailable | feature flag until typed API is accepted |
| MEDIA-005 | Checklist attachment UI | `PARTIAL`: editor/module exists | Structured transport explicitly unavailable | feature flag until typed API is accepted |
| MEDIA-006 | Contact attachment UI | `PARTIAL`: contact delegate/module exists | Structured transport explicitly unavailable | Contacts framework + feature flag after privacy/API review |
| MEDIA-007 | Voice messages | `VERIFIED_SOURCE`: unified recorder, segments, pause/resume, waveform, draft recovery, global player, rates/seek | Codec/sample-rate/server constraints need fixtures | AVAudioSession/AVAudioEngine actor + AVPlayer playback coordinator |
| MEDIA-008 | Video notes/circles | `VERIFIED_SOURCE`: capture, segments, camera controls, preview, send/playback transitions | Encoding/orientation/server envelope must be measured | AVFoundation camera/recording actor + circular renderer |
| MEDIA-009 | Standard media gallery/viewer | `VERIFIED_SOURCE`: zoom, rail, download/open/forward, rate and seek | Cache lifetime and signed URL refresh rules are `UNKNOWN` | AVPlayer/ImageIO pipeline with cache boundary |
| MEDIA-010 | Caption placement and media edit | `PARTIAL`: editor and revision architecture exist; some hooks/combinations are disabled | Atomic asset replacement and album rules need backend proof | `NexusMediaEditor` + message revision coordinator |
| MEDIA-011 | Unified upload/download architecture | `PARTIAL`: resumable/background/state-machine code exists, but several defaults are Noop or in-memory and chat integration is uneven | Upload checkpoint API and production ownership are `UNKNOWN` | one actor-owned `UnifiedTransferCoordinator` + SQLite checkpoints |
| MEDIA-012 | Protected/timed/view-once media | `PARTIAL`: encrypted reference, lease/coordinator/viewer/cache boundary and native CryptoKit bridge exist | Atomic server lease/multi-device claim is `U-008`; this cannot be client-only guaranteed | separate `NexusProtectedMedia` store and viewer, disabled until security gate |
| MEDIA-013 | One-time recorded voice/video notes | `PARTIAL`: encrypted upload, lease, first-frame/sample, tombstone and native protected renderer exist | Same lease/key lifecycle blockers as `U-008`/`U-009` | separate one-time state machine and native renderer |
| MEDIA-014 | Secret chats/E2EE | `DISABLED`: `SecretChatService.isAvailable == false`; encryption paths throw unsupported errors | Full E2EE protocol is `U-009` | do not port as a working feature; require separate security program |
| MEDIA-015 | Screen capture/capture-state mitigation | `VERIFIED_SOURCE`: native notifications/shielding and ephemeral consumption policy | Best-effort only; external capture cannot be prevented | native capture monitor with honest UX/telemetry |

Detailed lifecycle and Flutter-to-native mapping are in
`MEDIA_PIPELINE_MAP.md`.

## 8. Stories, profiles, contacts, groups, and channels

| ID | Legacy capability | Evidence/current maturity | Dependency/gap | Swift destination |
|---|---|---|---|---|
| SOCIAL-001 | Story/status rail and viewer | `VERIFIED_SOURCE`: photo/video/text playback, progress, reactions, replies, sharing and viewers | Legacy/new model overlap; expiry/view semantics need fixtures | `NexusStories` repository/store/player coordinator |
| SOCIAL-002 | Story creator/editor | `VERIFIED_SOURCE`: photo/video/text, overlays/animations and audience options | Processing/export fidelity and backend schema are `UNKNOWN` | media editor adapter + resumable story upload |
| SOCIAL-003 | Story privacy/audience | `VERIFIED_SOURCE`: global, contacts, selected users and channel concepts | Server-authoritative privacy mutation contract is `UNKNOWN` | privacy policy DTO + validated audience editor |
| SOCIAL-004 | Story archive/profile library | `VERIFIED_SOURCE`: archive/grid/reorder/pin/delete/viewers | Permanent/timed profile story behavior needs fixtures | profile story library store |
| SOCIAL-005 | User profile and photo history | `VERIFIED_SOURCE`: current/add/delete media, bio/status/local contact name | Limits, moderation and optimistic rollback contract are `UNKNOWN` | `NexusProfiles` store/repository |
| SOCIAL-006 | Contacts | `VERIFIED_SOURCE`: list/search/add/remove/local rename/message/block/QR | Address-book sync behavior is not evidenced; do not assume it | server contacts store; Contacts framework only for explicit attachment access |
| SOCIAL-007 | User QR/share/scan | `VERIFIED_SOURCE`: generated profile QR, share, parse profile/deep-link/invite | Payload version/signature rules are `UNKNOWN` | Core Image QR + VisionKit/AVCapture scanner |
| SOCIAL-008 | Groups | `VERIFIED_SOURCE`: create/search/join/invite, membership and management | Role/permission/invite schemas are `UNKNOWN` | `NexusCommunities` group coordinator |
| SOCIAL-009 | Channels | `VERIFIED_SOURCE`: public/private, subscriber/admin views, settings and discussion group | Server capability matrix is `UNKNOWN` | channel repository and capability policy |
| SOCIAL-010 | Roles/admin titles/permissions | `VERIFIED_SOURCE`: promote/demote/kick/add/custom titles/permission controls | Server authority and concurrency/conflict rules need fixtures | server-derived role snapshot, never locally inferred rights |
| SOCIAL-011 | Join requests and invite links | `VERIFIED_SOURCE`: approval/reject, expiry/revoke/share | Token security/expiry/idempotency need fixtures | typed invite/join-request repositories |
| SOCIAL-012 | Block/report | `VERIFIED_SOURCE` in profiles/privacy | Moderation categories/outcomes are `UNKNOWN` | privacy/moderation clients with redacted diagnostics |

## 9. Calls, notifications, settings, privacy, and entitlements

| ID | Legacy capability | Evidence/current maturity | Dependency/gap | Swift destination |
|---|---|---|---|---|
| CALL-001 | Call history and repeat audio/video call | `VERIFIED_SOURCE` | Call resource/event contract and retention are `UNKNOWN` | `NexusCalls.CallHistoryStore` |
| CALL-002 | 1:1 incoming/active call UI | `VERIFIED_SOURCE`: CallKit/PushKit bridge, signaling, mute/camera/speaker/switch camera and quality UI | Media-engine ownership is `U-010` | native CallKit coordinator + WebRTC engine adapter |
| CALL-003 | Group call UI | `VERIFIED_SOURCE`: incoming and active group routes; LiveKit dependency exists | Whether LiveKit is authoritative is `U-010` | `GroupCallCoordinator` behind RTC protocol |
| CALL-004 | Call PiP/background/audio session | `VERIFIED_SOURCE` hooks | Background and interruption matrix needs runtime proof | CallKit/AVAudioSession lifecycle actor |
| NOTIF-001 | Global notification categories | `VERIFIED_SOURCE`: messages, calls, channels, mentions, replies, followed threads | Server push suppression rules are `UNKNOWN` | `NotificationSettingsStore` |
| NOTIF-002 | Per-chat notification policy | `VERIFIED_SOURCE`: all/mentions/replies/none/custom, mute presets/custom/undo | Multi-device consistency and exact expiry semantics are `UNKNOWN` | account-scoped policy repository + reason resolver |
| NOTIF-003 | Thread follow/mute/deep link/dedupe | `VERIFIED_SOURCE` | Event identity and push payload version are `UNKNOWN` | notification router + durable dedupe IDs |
| SET-001 | Profile/settings editing | `VERIFIED_SOURCE` | Field validation and server error catalog need fixtures | feature stores, typed form state |
| SET-002 | Appearance/chat themes/wallpapers | `VERIFIED_SOURCE`: light/dark, custom themes/wallpapers and editor | Product direction is `U-002`; asset/backup policy is `UNKNOWN` | `NexusDesignSystem` preferences; files outside DB |
| SET-003 | Privacy visibility and blocked users | `VERIFIED_SOURCE`: category controls, blocked list and reset | Exact categories/defaults are backend-derived and need fixtures | `PrivacyCoordinator` |
| SET-004 | Storage sizes/cache clearing | `VERIFIED_SOURCE` | Retention, protected-store exclusions and measurement accuracy need tests | `StorageManagementStore` with per-store policies |
| SET-005 | Auto-download, auto PiP, swipe action, double-tap emoji | `VERIFIED_SOURCE` | Defaults/managed-device policy are `UNKNOWN` | lightweight account-scoped preferences |
| SET-006 | Plus and Business/Creator entitlements | `VERIFIED_SOURCE`: plan/capabilities/limits and subscription screen | Backend remains sole authority; payment/legal rules are `U-015` | `EntitlementStore`; no local rights inference |
| SET-007 | External subscription checkout | `VERIFIED_SOURCE` direction | StoreKit adoption is not authorized | retain approved web route until separate decision |
| SET-008 | Help/privacy policy/update UX | `VERIFIED_SOURCE`; updater is Android-specific | Native support URL/content source and iOS update behavior are `UNKNOWN` | settings routes; App Store/system update conventions |

## 10. Browser, documents, downloads, Twitch, and video PiP

| ID | Legacy capability | Evidence/current maturity | Dependency/gap | Swift destination |
|---|---|---|---|---|
| WORK-001 | In-app multi-tab browser workspace | `VERIFIED_SOURCE`: account-scoped tab/session persistence, web/document/Quick View sources | Cookie/privacy/session retention rules are `UNKNOWN` | `WKWebView` pool + `BrowserWorkspaceStore` |
| WORK-002 | Quick View article extraction | `VERIFIED_SOURCE`: eligibility, extraction, sanitization, search, theme and offline store | Safe browsing defaults to Noop; paywall/access policy requires review | `QuickViewEngine`, strict sanitizer and explicit navigation policy |
| WORK-003 | Documents | `VERIFIED_SOURCE`: PDFKit/QuickLook/text renderers, outline/search/page state and versioned source | MIME/size/checksum/malware policy needs fixtures | `DocumentRendererRegistry` with read-only safe opening |
| WORK-004 | Downloads | `PARTIAL`: browser injects a production document transport; generic manager defaults to memory/Noop | One global ownership/deduplication contract is absent | unified background download actor and SQLite checkpoints |
| WORK-005 | Twitch cards/fullscreen/mini-player | `VERIFIED_SOURCE`: URL parser, metadata, WKWebView embed, OAuth, allowlist and restore | Official API credentials/terms and metadata contract are `UNKNOWN` | retained `WKWebView` player coordinator + Keychain OAuth |
| WORK-006 | Standard video PiP | `VERIFIED_SOURCE`: native AVPictureInPicture plugin, access validation and restore | Source-revision/revocation and device matrix need proof | direct `AVPictureInPictureController` coordinator |
| WORK-007 | Browser video PiP | `VERIFIED_SOURCE` integration bridge | Same resource and access restrictions as standard PiP | shared PiP ownership arbiter |
| WORK-008 | Protected media exclusions | `VERIFIED_SOURCE` policy intent: no PiP/share/forward for protected/one-time assets | Must be security-tested; backend lease remains blocking | hard capability denial at domain and presentation layers |

## 11. Cross-cutting Flutter-to-Swift replacement map

| Flutter/current mechanism | Native replacement | Required ownership rule |
|---|---|---|
| `MaterialApp`, `Navigator`, `MaterialPageRoute` | SwiftUI `App`/`Scene`, `NavigationStack`, typed routes and modal destinations | `MainActor` app/tab/modal/deep-link coordinators |
| `StatefulWidget`, Provider `ChangeNotifier`, minimal Riverpod adapter | Observation `@Observable` presentation stores | UI state on `MainActor`; no I/O in views |
| Singleton services, broadcast streams, `ValueNotifier` | protocol-injected actors, `AsyncStream`/`AsyncSequence` | one mutable owner; structured cancellation |
| Dio/http | `URLSession` async/await client with typed Codable DTOs | networking actor; single-flight refresh and retry policy |
| `web_socket_channel` | `URLSessionWebSocketTask` | realtime actor, heartbeat, typed reducer, durable outbox |
| `flutter_secure_storage` | Security framework Keychain | secrets only; explicit service/access group/accessibility |
| SharedPreferences | `UserDefaults` only for lightweight settings | messages/outbox/drafts/transfers move to versioned SQLite |
| JSON file caches | `FileManager` + atomic protected files and SQLite metadata | account-scoped directories and cleanup |
| `image_picker`/`file_picker` | PhotosUI/PHPicker and `UIDocumentPickerViewController` | security-scoped URLs and explicit copy lifecycle |
| Camera/record/audio/video Flutter plugins | AVFoundation, AVAudioSession, AVPlayer | dedicated actors/coordinators; immediate teardown on cancellation |
| `mobile_scanner` | VisionKit `DataScannerViewController` or AVCapture metadata | authorization-aware scanner route |
| MethodChannels/platform views | direct Swift services and SwiftUI/UIKit wrappers | remove bridge serialization while preserving tested engines |

## 12. Explicit non-parity traps

1. Secret chat/E2EE is not a working legacy feature. Do not market or mark it
   complete because encryption-shaped classes exist.
2. Location, poll, checklist, and contact attachment editors exist, but their
   typed send transport explicitly rejects production sends without a backend
   contract.
3. Generic download and message-transfer abstractions include Noop/in-memory
   defaults. Only injected production paths count as integrated evidence.
4. Scheduling is capability-gated and must remain unavailable when the server
   does not advertise the accepted contract.
5. Safe-browsing behavior is not proven by a Noop policy implementation.
6. New story/reply/media architectures overlap legacy code. A file-for-file
   translation would preserve ambiguity rather than parity.
7. A Swift iOS rewrite does not replace the Flutter web client.

## 13. Local UNKNOWN and ASSUMPTION findings

These refine, but do not replace, `UNKNOWN_REGISTER.md`.

| ID | Type | Statement | Required evidence / owner | Effect |
|---|---|---|---|---|
| FI-UNK-001 | `UNKNOWN` | Which visible features are current production, beta, admin-only, or experiments | Product owner + production feature flags/analytics | Priority and parity scope |
| FI-UNK-002 | `UNKNOWN` | Canonical implementation where legacy/new story, reply, archive and transfer paths overlap | Flutter owners + runtime traces | Replacement map and test selection |
| FI-UNK-003 | `UNKNOWN` | Complete backend capability matrix for structured attachments, schedules, read receipts, edits and protected media | Backend schemas and seeded staging | Feature activation |
| FI-UNK-004 | `UNKNOWN` | Required iPad, landscape, multitasking, external keyboard and pointer behavior | Product/design/QA | Screen and navigation acceptance |
| FI-UNK-005 | `UNKNOWN` | Which 226 tests represent product contracts versus architecture experiments | QA + current production owners | Test-port priority |
| FI-ASM-001 | `ASSUMPTION` | Native delivery is a vertical-slice strangler while Flutter remains rollback reference | Accepted ADR-0001; release owner must confirm | Reversible through per-slice flags |
| FI-ASM-002 | `ASSUMPTION` | Existing Swift package targets remain coarse initially and advanced domains split only after APIs stabilize | ADR-0002 | Package names in this inventory are logical destinations, not permission to create empty targets |

## 14. Inventory completion gate

This artifact becomes `COMPLETE` only when each feature row also links to an
approved priority/owner, authoritative endpoint and realtime capability,
security classification, screen states, persistence owner, feature flag,
unit/integration/UI/accessibility/localization/performance evidence, rollout
cohort, and rollback action. Source presence alone cannot satisfy that gate.
