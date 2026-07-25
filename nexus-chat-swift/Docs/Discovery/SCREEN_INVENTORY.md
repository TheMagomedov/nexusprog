# Screen and Navigation Inventory

Status: `IN_PROGRESS`  
Snapshot date: 2026-07-15  
Legacy source: `../../../nexus-chat-flutter/lib/screens`

## 1. Scope and evidence

The canonical Flutter tree contains 44 Dart files under `lib/screens`: 34
route-like or major product surfaces, nine `ChatScreen` part files, and one
settings component file. Many additional full-screen experiences live under
`features`, `browser_workspace`, `threads`, `attachments`, and story widgets,
so filename count is not screen count.

`VERIFIED_SOURCE` below means a route/view and its integration points are
visible in source. It does not prove visual approval, backend success, or
production usage. `PARTIAL`, `UNKNOWN`, and `ASSUMPTION` have the meanings in
`FEATURE_INVENTORY.md`.

## 2. Current navigation model

- `main.dart` initializes Firebase/background messaging and optionally Sentry.
- `_AppEntry` acts as a global coordinator for auth routing, account switches,
  reconnect/outbox, calls, push/VoIP, deep links, invite/web-login handoff,
  in-app notifications, and lifecycle cleanup.
- Root selection is imperative: pending code challenge -> code verification;
  authenticated -> main shell; otherwise -> authentication.
- Navigation uses `Navigator` and `MaterialPageRoute` throughout. There is no
  authoritative declarative route graph or typed restoration model.
- `MainScreen` owns five lazily initialized tabs: Calls, Chats, Contacts,
  Groups, Profile. Chats is the initial tab.
- iOS currently embeds a native UIKit `UITabBar` platform view; other targets
  use a custom blurred dock.
- App lock and incoming calls can cover ordinary navigation. Global voice and
  Twitch mini-players, notifications, send transitions, and `NexusSystemHost`
  overlays may also sit above routes.

## 3. Target navigation ownership map

| Current concern | Swift destination | Ownership invariant |
|---|---|---|
| `_AppEntry` auth/session/lifecycle switchboard | `AppCoordinator` plus focused `SessionCoordinator`, `AccountCoordinator`, `CallCoordinator`, `DeepLinkCoordinator` | Presentation routes on `MainActor`; network/storage/call engines remain actor-owned |
| `Navigator`/`MaterialPageRoute` | SwiftUI `NavigationStack` with `AppRoute`/feature route enums | Only coordinators mutate paths; views emit intents |
| Tab index in `ThemeProvider` | `TabCoordinator` and per-tab navigation paths | Tab selection is not theme state |
| Ad-hoc dialogs/bottom sheets | typed `SheetRoute`, `FullScreenRoute`, and alert state | One modal owner; dismiss cleans resources and restores focus |
| Global platform/navigation key | dependency-injected navigation/deep-link coordinators | No global mutable navigation key |
| Global overlay stack | one native `OverlayHost` with typed overlay identity | Bounded z-order, accessibility hiding, deterministic cancellation |

`ASSUMPTION(SI-ASM-001)`: the initial typed route families are `auth`, `shell`,
`chat`, `profile`, `community`, `call`, `settings`, `capture`, and `workspace`.
They are reversible planning names, not an approved information architecture.

## 4. Authentication and onboarding screens

| ID | Flutter file/surface | Current responsibilities and states | Target Swift route/surface | Notes |
|---|---|---|---|---|
| SCR-AUTH-001 | `auth_screen.dart` | Email entry, sign-in mode, code request, loading/error and navigation to registration | `AuthRoute.emailEntry(mode:)` in `NexusAuth` | Consolidate validation and request state in a typed store |
| SCR-AUTH-002 | `register_screen.dart` | Registration email entry/code request flow | Same email-entry component with `.registration` mode unless product demands separate screen | `UNKNOWN`: whether this route is still reachable in production |
| SCR-AUTH-003 | `code_verification_screen.dart` | Pending challenge, code entry, resend/expiry/error, existing-user vs new-profile branch | `AuthRoute.verifyCode(challengeID:)` | Never carry raw token in a route value |
| SCR-AUTH-004 | `profile_setup_screen.dart` | Username/display name/avatar setup after registration | `AuthRoute.profileSetup` | Temporary credential stays in Keychain/auth actor |
| SCR-AUTH-005 | app-root pending challenge | Cold-launch restoration of unexpired code challenge | root `AuthFlowState.verification` | Restoration behavior must be contract-tested |

Required state set for every auth route: idle, validating, submitting, offline,
recoverable server error, rate limited, challenge expired, cancelled, and
success transition. Exact rate-limit/error copy is `UNKNOWN(U-003)`.

## 5. Shell and primary-tab screens

| ID | Flutter file/surface | Current responsibilities | Target Swift route/surface | Notes |
|---|---|---|---|---|
| SCR-SHELL-001 | `main_screen.dart` | Five tabs, lazy state retention, iOS native tab bar/custom fallback | `NexusTabView` in `NexusAppFeature` | System `TabView`; Liquid Glass only in control layer |
| SCR-TAB-001 | `calls_screen.dart` | Call history, empty/loading/content, repeat call, clear history | `CallsRoute.history` | Incoming/active calls are full-screen covers, not nested history routes |
| SCR-TAB-002 | `chats_screen.dart` | Cached/network chats, stories rail, search, swipe/context actions, archive/create/open | `ChatsRoute.list` | Highest-risk interaction/performance screen |
| SCR-TAB-003 | `contacts_screen.dart` | Contact list/search/add/remove/rename/block/message/QR entry | `ContactsRoute.list` | Local device Contacts use must not be inferred from server contacts |
| SCR-TAB-004 | `groups_screen.dart` | Groups/channels split, create/search/join/invite and list actions | `CommunitiesRoute.list(filter:)` | Server roles/capabilities must drive actions |
| SCR-TAB-005 | `settings_screen.dart` + `settings_profile_widgets.dart` | Profile header, account/settings sections, storage, appearance, privacy, notifications, help, logout | `SettingsRoute.root` | Large screen should become composed sections with one settings store |

Each tab requires an independent typed navigation path and restorable selected
tab. Switching accounts must invalidate all five paths or revalidate each route
against the new account before display.

## 6. Chat-list and conversation surfaces

| ID | Flutter file/surface | Current responsibilities and contained flows | Target Swift route/surface | Migration decision |
|---|---|---|---|---|
| SCR-CHAT-001 | `archive_screen.dart` | Archived conversation list and actions | `ChatsRoute.archive` | Candidate canonical archive reference |
| SCR-CHAT-002 | `archived_chats_screen.dart` | Overlapping archived list implementation | no second native route | `UNKNOWN(SI-UNK-001)`: determine reachable canonical behavior before port |
| SCR-CHAT-003 | `chat_screen.dart` | Conversation orchestration, pagination, realtime, composer, selection, permissions, media and overlays | `ChatRoute.conversation(ChatID, anchor:)` | Decompose into store/list/composer/coordinators; never recreate monolith |
| SCR-CHAT-004 | `chat_screen_message_ui.dart` | Message rows, grouping, delivery/read state, reply/thread/reaction surfaces | `MessageRendererRegistry` and message cell views | Renderer technology must be benchmarked for 1k/10k/100k cases |
| SCR-CHAT-005 | `chat_screen_menus.dart` | Context menus, selection actions, delete/pin/forward/reactions | typed message command/menu model | Actions derived from server/domain capabilities |
| SCR-CHAT-006 | `chat_screen_attachment_hub.dart` | Attachment category dock/hub and draft integration | `AttachmentHub` sheet/overlay | Structured categories remain capability-gated |
| SCR-CHAT-007 | `chat_screen_media_actions.dart` | Media open/download/share/forward/edit actions | media capability menu | Protected/one-time denial must occur below UI too |
| SCR-CHAT-008 | `chat_screen_media_preview.dart` | Picked-media preview, album/caption/editor handoff | `MediaDraftRoute.preview` | Preserve composer draft when dismissed/interrupted |
| SCR-CHAT-009 | `chat_screen_message_editing.dart` | Edit entry, media revision/draft/conflict UI | `ChatSheet.messageEditor(MessageID)` | Expected-revision conflict state required |
| SCR-CHAT-010 | `chat_screen_scheduling.dart` | Schedule/reminder/recurrence composer | `ChatSheet.scheduleComposer` | `PARTIAL`: activate only with accepted server capability |
| SCR-CHAT-011 | `chat_screen_unified_recorder.dart` | Voice/video recorder overlay, lock/pause/resume/preview/recovery | `RecorderOverlay` owned by capture coordinator | AV session/camera must release on every exit path |
| SCR-CHAT-012 | `chat_screen_browser_workspace.dart` | Link/document browser workspace launch and restoration | `WorkspaceRoute.source(...)` | WebKit resources belong to workspace actor/coordinator |
| SCR-CHAT-013 | `video_circle_record_screen.dart` | Dedicated video-circle capture surface | `CaptureRoute.videoNote(draftID:)` | Decide whether unified recorder supersedes this route |

### Conversation-owned nested surfaces outside `lib/screens`

| ID | Source area | Surface | Target |
|---|---|---|---|
| SCR-CHAT-014 | `threads/nexus_thread_screen.dart` | Thread root, replies, follow/mute/read and contextual navigation | `ChatRoute.thread(chatID:rootID:)` |
| SCR-CHAT-015 | `features/replies/presentation` and `replies/widgets` | Reply panel, chat picker, text-selection overlay, source highlight | Chat overlays/sheets with one canonical reply domain |
| SCR-CHAT-016 | `attachments/ui` | Gallery/file/location/poll/checklist/contact module UI | typed attachment sheet routes |
| SCR-CHAT-017 | `features/group_read_receipts/presentation` | Reader/unread details, search and paging sheet | `ChatSheet.readReceipts(messageID:)` |
| SCR-CHAT-018 | `features/forwarding/presentation` | Quick-forward panel, destination picker and preview | `ChatSheet.quickForward(draftID:)` |
| SCR-CHAT-019 | `message_editing/presentation` | Rich message edit components/conflict state | canonical message editor sheet |
| SCR-CHAT-020 | `scheduling/presentation` | Schedule controls and summary | canonical schedule sheet |
| SCR-CHAT-021 | `features/ephemeral_media/presentation` | Timer picker and protected viewer | dedicated protected full-screen cover |
| SCR-CHAT-022 | `features/one_time_recorded_notes/presentation` | One-time mode controls, bubbles and protected viewers | dedicated one-time full-screen cover |
| SCR-CHAT-023 | `features/media_editor/presentation` | Media/caption/album editor | `MediaDraftRoute.editor` |

### Required conversation state matrix

Native parity must explicitly cover: initial cache load; initial empty chat;
network refresh; offline cached; offline no cache; pagination start/end/failure;
live insert/edit/delete/reaction/read updates; optimistic queued/submitting/failed
send; retry/cancel; blocked/blocked-by-peer; channel read-only; missing/revoked
message; inaccessible reply/thread source; selection mode; keyboard shown/hidden;
recording; attachment preview; edit conflict; background/foreground; account
switch; app lock; memory pressure; and server capability revocation.

## 7. Profiles, contacts, groups, channels, stories, and QR

| ID | Flutter file/surface | Current responsibilities | Target Swift route/surface | Notes |
|---|---|---|---|---|
| SCR-SOC-001 | `user_profile_screen.dart` | Profile/photos/history, contact/block/report/chat, notifications, story grid/archive, message search and attachment gallery | `ProfileRoute.user(UserID)` with child routes | Split data store from media/story players |
| SCR-SOC-002 | `group_info_screen.dart` | Group metadata, members, roles, invites, add/kick/promote/demote, leave/delete | `CommunityRoute.groupInfo(ChatID)` | Actions capability-driven |
| SCR-SOC-003 | `channel_settings_screen.dart` | Channel title/avatar/description/public/approval/discussion and settings | `CommunityRoute.channelSettings(ChatID)` | Owner/admin authorization required |
| SCR-SOC-004 | `channel_admin_screen.dart` | Subscribers/admins, requests, roles and invite administration | `CommunityRoute.channelAdmin(ChatID)` | Permission changes need conflict/error states |
| SCR-SOC-005 | `qr_profile_screen.dart` | Profile QR, color/style, share and scanner entry | `ProfileRoute.qr(UserID)` / `ScannerRoute.profileOrInvite` | Version and signature rules are `UNKNOWN` |
| SCR-SOC-006 | story rail/viewer under `features/stories` and `widgets/stories` | Story playback, reactions, replies, share, viewers, navigation | `StoryRoute.viewer(collectionID:itemID:)` | One active player, adjacent prefetch |
| SCR-SOC-007 | story creator/editor | Text/photo/video capture/edit/privacy/upload | `StoryRoute.creator(draftID:)` | Separate draft and resumable upload ownership |
| SCR-SOC-008 | story library/archive/profile grid | Archive, timed/permanent profile items, reorder/pin/delete | `StoryRoute.library(ownerID:)` | Canonical model is unresolved |

Profile/community routes must revalidate account, membership, role, blocked
state, entitlement, and object existence when restored or opened from a link.

## 8. Calls

| ID | Flutter file | Current responsibilities | Target Swift presentation | Notes |
|---|---|---|---|---|
| SCR-CALL-001 | `incoming_call_screen.dart` | 1:1 incoming call accept/reject and caller identity | system CallKit UI plus optional validated in-app cover | CallKit action can precede app launch |
| SCR-CALL-002 | `call_screen.dart` | Active 1:1 audio/video, mute/camera/speaker/switch camera, quality/PiP | `CallRoute.active(CallID)` backed by native call coordinator | RTC engine remains `UNKNOWN(U-010)` |
| SCR-CALL-003 | `incoming_group_call_screen.dart` | Incoming group call context and join/reject | `CallRoute.incomingGroup(CallID)` | Push/signaling ordering tests required |
| SCR-CALL-004 | `group_call_screen.dart` | Active group call participants/media/controls | `CallRoute.activeGroup(CallID)` | LiveKit dependency does not prove final engine decision |

All call surfaces need explicit states for permission denial, microphone/camera
interruption, route change, reconnection, participant removal, call ended on
another device, background, lock screen, audio-session conflict, and cold-start
CallKit actions.

## 9. Account, privacy, settings, and support screens

| ID | Flutter file | Current responsibilities | Target Swift route | Notes |
|---|---|---|---|---|
| SCR-SET-001 | `accounts_screen.dart` | List/switch/add/remove up to three accounts | `SettingsRoute.accounts` | Every action coordinates account-scoped teardown/rebind |
| SCR-SET-002 | `active_sessions_screen.dart` | Device sessions, current device, revoke one/others, push status | `SettingsRoute.sessions` | Server metadata authority required |
| SCR-SET-003 | `add_device_screen.dart` | Device-link/add-device handoff | `SettingsRoute.addDevice` | Handshake protocol and production reachability are `UNKNOWN` |
| SCR-SET-004 | `app_lock_screen.dart` | Gate and setup/change/disable lock experiences | `SecurityRoute.appLock(mode:)` | Separate lock UI from secret/session storage |
| SCR-SET-005 | `privacy_screen.dart` | Visibility categories, switches, blocked users and reset | `SettingsRoute.privacy` | Defaults/capabilities backend-derived |
| SCR-SET-006 | `privacy_policy_screen.dart` | Legal/privacy content | `SettingsRoute.privacyPolicy` | Canonical content source/version is `UNKNOWN(U-015)` |
| SCR-SET-007 | `subscription_screen.dart` | Free/Plus/Business presentation, benefits and external checkout | `SettingsRoute.subscription` | Entitlements server-authoritative; no unapproved StoreKit |
| SCR-SET-008 | `chat_theme_screen.dart` | Theme selection/editor/custom wallpaper | `SettingsRoute.chatAppearance` | Product theme decision is `U-002` |
| SCR-SET-009 | `help_screen.dart` | Help/support information/actions | `SettingsRoute.help` | Support channels/content owner are `UNKNOWN` |

Settings root also exposes notification categories, per-chat defaults,
auto-download, auto-PiP, swipe action, double-tap emoji, language, storage/cache
management, profile/status editing, QR, help, privacy policy, and logout. A
native settings search/deep-link surface is a target requirement from Prompt 20
but is not a verified Flutter screen.

## 10. Browser, documents, Twitch, media viewers, and PiP

| ID | Source surface | Current responsibilities | Target Swift route/presentation | Notes |
|---|---|---|---|---|
| SCR-WORK-001 | `browser_workspace/ui/workspace_screen.dart` | Multi-tab web/Quick View/document workspace | `WorkspaceRoute.tabs(accountID:)` | Account-scoped session restoration |
| SCR-WORK-002 | native browser/document platform views | WKWebView, PDFKit/QuickLook/text, search/outline/page state | SwiftUI wrappers over retained native controllers | Direct Swift removes MethodChannel boundary |
| SCR-WORK-003 | Quick View article surface | Sanitized readable content, search/theme/offline | `WorkspaceRoute.quickView(sourceID:)` | Safe browsing and access policy incomplete |
| SCR-WORK-004 | Twitch card/viewer/mini-player | Embedded stream, fullscreen/mini, metadata/OAuth/restore | `TwitchRoute.viewer(source:)` plus global mini-player overlay | Official embed/navigation allowlist only |
| SCR-WORK-005 | standard video/media viewer | Zoom/video controls/rate/rail/download/open/forward | `MediaRoute.viewer(collection:item:)` | Revalidate signed URL/revision before restore |
| SCR-WORK-006 | native video PiP | Start/stop/restore/system PiP | shared `PiPCoordinator` | Protected/one-time sources hard-denied |
| SCR-WORK-007 | global voice mini-player | Now Playing, seek/rate/play/pause and route back to source | global `AudioMiniPlayerOverlay` | One player owner across navigation |

## 11. Web-only screens and scope boundary

| ID | Flutter file | Status | Native iOS treatment |
|---|---|---|---|
| SCR-WEB-001 | `web_qr_login_screen.dart` | `VERIFIED_SOURCE` Flutter web login surface | Do not port as an iOS screen; preserve only mobile QR approval/deep-link behavior if required |
| SCR-WEB-002 | `web_messenger_screen.dart` | `VERIFIED_SOURCE` monolithic responsive desktop messenger | Out of native Swift scope unless a separate macOS/product program approves it |

Deleting Flutter after iOS parity would remove the web client. This remains
blocked by `U-016`.

## 12. Deep-link and external-entry inventory

The source exposes entry concepts for profile/user QR, chat/message/thread,
group/channel invite, web login, incoming/active call, push notification,
active session/device, story, browser/document, and authentication challenge.
The exact URL/push grammar, versioning, precedence, expiry, fallback, and access
matrix are `UNKNOWN(SI-UNK-002)`.

Every native external entry must follow:

1. Parse into a non-secret typed intent.
2. Validate active account/session and object access.
3. Unlock or authenticate without leaking covered content.
4. Load the minimum context without mutating read/view/consume state.
5. Route only after validation; show an explicit unavailable/expired state.
6. Deduplicate cold-start, push, scene, and realtime delivery of the same intent.

One-time/protected media must never auto-open or replay during route restoration.

## 13. Per-screen visual and accessibility contract

The target design is system-first Nexus Liquid Black, not glass on every row.

| Layer | Eligible surfaces | Ineligible/default-flat surfaces |
|---|---|---|
| Control | navigation/tab bars, toolbars, search, composer, menus, sheets, playback controls, primary floating actions | none when Reduce Transparency requires opacity |
| Content | occasional bounded selection/preview treatment | chat rows, message bubbles, settings rows, media, document/article bodies, long lists |

Every route and modal requires: VoiceOver names/hints/traits/actions; logical
focus order and restoration; Dynamic Type through accessibility sizes; 44x44 pt
minimum actions; keyboard/external keyboard behavior where applicable; no
color-only meaning; Reduce Motion alternatives; Reduce Transparency and
Increase Contrast variants; dark/light screenshots after `U-002`; loading,
empty, error, offline, permission-denied and revoked states; and localized RU/EN
copy from a String Catalog rather than concatenated literals.

## 14. Local UNKNOWN and ASSUMPTION findings

| ID | Type | Question/statement | Required owner/evidence | Blocks |
|---|---|---|---|---|
| SI-UNK-001 | `UNKNOWN` | Which archive screen and which duplicated story/reply surfaces are production-canonical? | Flutter owner + reachability traces | Screen parity and test port |
| SI-UNK-002 | `UNKNOWN` | What is the complete deep-link, push-route, invite, QR and restoration catalog? | Backend/mobile/product fixtures | App coordinator and UI tests |
| SI-UNK-003 | `UNKNOWN` | Approved Figma, screenshots, component states, copy and motion references | Design/product (`U-011`) | Visual acceptance |
| SI-UNK-004 | `UNKNOWN` | Supported iPhone/iPad sizes, orientations, Stage Manager, split view, keyboard and pointer behavior | Product/QA | Layout and device matrix |
| SI-UNK-005 | `UNKNOWN` | Which screens/routes are entitlement-, role-, experiment-, or region-gated in production? | Product/backend flags | Route authorization |
| SI-UNK-006 | `UNKNOWN` | Current accessibility defects and approved focus/gesture behavior | Accessibility review + recordings | Per-screen acceptance |
| SI-ASM-001 | `ASSUMPTION` | Route families in section 3 are initial typed boundaries | iOS architecture owner; expires at IA approval | Reversible enum/package naming |
| SI-ASM-002 | `ASSUMPTION` | SwiftUI is default, with UIKit/AppKit controllers retained only for measured list/media/WebKit/system needs | iOS lead; benchmark at message-renderer gate | Renderer implementation |

## 15. Completion gate

This inventory becomes complete only after every reachable route and nested
surface has: approved entry/exit graph; authorization and account rules;
loading/empty/error/offline/revoked states; Figma/screenshot reference; localized
copy; accessibility and motion behavior; data/backend dependencies; target
module/store; analytics/privacy policy; feature flag; UI/snapshot/performance
tests; restoration behavior; and rollback mapping.
