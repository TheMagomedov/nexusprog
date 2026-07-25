# Feature-to-Module Matrix

Status: PROVISIONAL — source presence is verified; backend parity and release
scope remain subject to Discovery and product priority approval

## 1. Reading the matrix

- Legacy evidence means the Flutter source exposes the surface. It does not
  prove production backend support.
- Target phase identifies dependency order, not a date.
- Flag names are defined in FEATURE_FLAG_CATALOG.md.
- A row with a blocking UNKNOWN remains disabled regardless of UI completion.
- Cross-cutting security, accessibility, localization, diagnostics, migration,
  and performance requirements apply to every row.

## 2. Identity, shell, and navigation

| Feature | Legacy evidence | Primary modules | Data/backend authority | Flag | Phase | Blocking evidence |
| --- | --- | --- | --- | --- | --- | --- |
| Email-code sign in | Verified source surface | NexusAuth, Accounts, Networking, Security | Auth endpoints; Keychain session | native_auth_v1 | 2 | U-003 fixtures, U-012 staging |
| Email-code registration/profile setup | Verified source surface | NexusAuth, Accounts, Profiles | send/verify/set-profile | native_auth_v1 | 2 | U-003, U-015 legal/age |
| Session bootstrap/refresh/logout | Verified source surface | Accounts, Auth, Security | refresh/me/logout; Keychain | native_auth_v1 | 2 | Rotation/revoke fixtures |
| Flutter Keychain credential migration | Storage verified | Auth, Security, Migration | Legacy generic-password items | native_auth_v1 | 2 | U-007 migration policy |
| Multi-account switch/add/remove | Verified source surface; legacy snapshot count three | Accounts, AppShell, Persistence | Backend sessions; account-scoped stores | native_multi_account_v1 | 2 | Approved count UNKNOWN |
| App lock and private app snapshot | Verified source surface | AppShell, Security, Settings | Local secure policy | native_app_lock_v1 | 2 | Product unlock policy |
| Five-tab shell and restoration | Verified source surface | AppShell, Navigation, FeatureFlags | Local route state | native_app_shell_v1 | 2 | U-001 minimum OS |
| Deep links and push routes | Schemes/domains verified | AppShell, Navigation, Push, Accounts | Access/account validation | native_app_shell_v1 | 2 | Canonical deep-link catalog |

## 3. Chat list and core messaging

| Feature | Legacy evidence | Primary modules | Data/backend authority | Flag | Phase | Blocking evidence |
| --- | --- | --- | --- | --- | --- | --- |
| Chat list/pagination | Verified source surface | ChatList, Persistence, Realtime | Chats API/events | native_chat_list_v1 | 2 | U-003/U-004 |
| Open chat/navigation | Known regression requirement | ChatList, AppShell, Messaging | Stable chat ID/access | native_chat_list_v1 | 2 | B-007 root-cause/parity tests |
| Search/archive/pin/mute row state | Verified source surface | ChatList, Search, Notifications | Server capability per action | native_chat_list_v1 | 2/5 | Contract fixtures |
| Safe swipe/undo/peek without read | Prompt requirement | ChatList, Messaging visibility | Read authority remains full chat | native_chat_list_v1 | 2 | Gesture and read tests |
| Stories rail/My Status | Verified source surface | ChatList, Stories, Status | Story/status APIs | native_stories_v1 | 4 | Story contracts/privacy |
| Basic paged text messages | Verified source surface | Messaging, Persistence, Realtime | Messages API/events | native_basic_messaging_v1 | 2 | U-003–U-005 |
| Optimistic text send/outbox | Partial source behavior | Messaging, Persistence, Networking | Client/server message IDs | native_basic_messaging_v1 | 2 | U-005 idempotency |
| Durable per-chat draft | Fragmented legacy stores | Composer, Persistence, Migration | Account/chat-scoped local store | native_composer_v1 | 2/3 | U-007 compatibility |
| Full message renderer | Many message types in source | Messaging, DesignSystem, MediaResources | Domain message catalog | native_message_renderer_v1 | 3 | Renderer benchmark, U-013 |
| Reactions | Verified source surface | Messaging, Realtime | Reaction endpoints/events | native_reactions_v1 | 4 | Event/idempotency fixtures |
| Read receipts/group read times | Verified source surface | Messaging, Notifications | Server read cursor/timestamp | native_read_receipts_v1 | 5 | Privacy/group limit contract |

## 4. Composer, transfers, and media

| Feature | Legacy evidence | Primary modules | Data/backend authority | Flag | Phase | Blocking evidence |
| --- | --- | --- | --- | --- | --- | --- |
| Rich composer/mentions/formatting | Verified source surface | Composer, Messaging, DesignSystem | Structured entities schema | native_composer_v1 | 3 | Message/entity fixtures |
| Attachment hub | Verified source surface | Composer, Attachments | Module capability/permissions | native_attachments_v1 | 3 | Product module priority |
| Gallery/file/location/contact | Verified source surface | Attachments, Transfer | Upload/file/location/contact APIs | native_attachments_v1 | 3 | Contract/privacy fixtures |
| Poll/checklist | Verified source surface | Attachments, Messaging | Server message capability | native_attachments_v1 | 3 | Capability UNKNOWN |
| Upload/download/resume | Verified partial source | Transfer, Persistence, FileStore | Upload session, Range/ETag | native_transfer_v1 | 3 | U-003/U-005 |
| Downloads manager/source navigation | Verified source surface | Downloads, Transfer, Navigation | Shared transfer task | native_downloads_v1 | 3/5 | Resource/performance tests |
| Voice record/playback | Verified source surface | Voice, Transfer, MediaResources | Audio format/upload/listened state | native_voice_v1 | 3 | Media/audio-session fixtures |
| Video notes | Verified source surface | VideoNotes, Transfer, MediaResources | Camera/encoding/upload contract | native_video_notes_v1 | 3 | Format/device tests |
| Pause/resume/crash draft recovery | Verified source intent | Voice, VideoNotes, FileStore | Segment draft state | respective media flag | 3 | Real-device interruption tests |
| Media editor/captions/albums | Verified source surface | MediaEditor, Composer, Transfer | Structured caption/revision schema | native_media_editor_v1 | 4 | Revision/album contract |
| Edit sent message/media | Verified source surface | MediaEditor, Messaging | Expected revision, atomic commit | native_media_editor_v1 | 4 | Backend revision fixtures |
| One-time/disappearing media | Verified partial source/native bridge | EphemeralMedia, Security, Transfer | Atomic server lease/device claim | native_ephemeral_media_v1 | 4 | U-008/U-009; fail closed |

## 5. Advanced messaging

| Feature | Legacy evidence | Primary modules | Data/backend authority | Flag | Phase | Blocking evidence |
| --- | --- | --- | --- | --- | --- | --- |
| Replies and swipe reply | Verified source surface | Replies, Messaging, Composer | Message reference | native_replies_threads_v1 | 4 | Stable references/gesture tests |
| Exact Unicode quotes | Verified source intent | Replies, TextKit adapter | Server-validated ranges/snapshot | native_replies_threads_v1 | 4 | Quote schema/revision |
| Threads/thread reads | Verified source surface | Threads, Messaging, Realtime | Thread root/sequence/cursor | native_replies_threads_v1 | 4 | Thread contract |
| Cross-chat reply/source navigation | Verified source surface | Replies, Navigation, Security | Access validation/source context | native_replies_threads_v1 | 4 | Privacy/access fixtures |
| Flexible/multi-target forwarding | Verified source surface | Forwarding, Messaging, Transfer | Server attribution/capabilities | native_forwarding_v1 | 4 | Forward privacy contract |
| Quick channel forward | Verified source surface | Forwarding, Channels | Same ForwardDraft service | native_forwarding_v1 | 4 | Channel access/privacy |
| Silent and scheduled send | Verified source surface | Composer, Scheduling | Server policy/scheduler | native_scheduling_v1 | 5 | U-005 and recurrence contract |

## 6. Stories and social

| Feature | Legacy evidence | Primary modules | Data/backend authority | Flag | Phase | Blocking evidence |
| --- | --- | --- | --- | --- | --- | --- |
| Story rail/viewer/reactions/reply | Verified source surface | Stories, MediaResources, Messaging | Story API/events/expiry | native_stories_v1 | 4 | Contract/privacy fixtures |
| Story create/edit/upload/archive | Verified source surface | Stories, MediaEditor, Transfer | Story upload/retention | native_stories_v1 | 4 | Retention and retry semantics |
| Story profile grid/stats/viewers | Verified source surface | Stories, Profiles | Server access/stats | native_stories_v1 | 4 | Privacy limits |
| Profile photos/videos/bio | Verified source surface | Profiles, Transfer, MediaResources | User/profile APIs | native_profiles_status_v1 | 4 | Revision/privacy contract |
| Status text/photo/video/archive | Verified source surface | Status, Profiles, Transfer | Status API/retention/privacy | native_profiles_status_v1 | 4 | Backend limit/retention |
| Contacts/search/QR/invite | Verified source surface | Contacts, Security | Contacts API/device permission | native_contacts_v1 | 4 | Privacy/invite policy |
| Groups/channels/create/search | Verified source surface | Groups, Channels, Messaging | Server-authoritative roles | native_groups_channels_v1 | 4 | Role/moderation fixtures |
| Moderation/admin actions | Partial surface | Groups, Channels, Security | Backend capabilities | native_groups_channels_v1 | 4/5 | Feature inventory priority UNKNOWN |

## 7. Workspace and playback

| Feature | Legacy evidence | Primary modules | Data/backend authority | Flag | Phase | Blocking evidence |
| --- | --- | --- | --- | --- | --- | --- |
| Global/local search and filters | Verified source surface | Search, Persistence | Local FTS and server search | native_search_v1 | 5 | Search/privacy contracts |
| Browser tabs/history/private mode | Verified source surface | Browser, FileStore, MediaResources | WKWebView/local policy | native_workspace_v1 | 5 | U-001, privacy policy |
| Quick View/offline article | Verified source surface | Browser, Security | Sanitized backend/native extraction | native_workspace_v1 | 5 | Paywall/sanitization tests |
| Documents/PDF/Quick Look/tabs | Verified source surface | Documents, Transfer | File revisions/local state | native_workspace_v1 | 5 | Format/security matrix |
| Twitch embed/metadata | Verified source surface | Browser, Playback | Official embed/backend proxy | native_workspace_v1 | 5 | Official integration contract |
| Video/voice playback rates | Verified source surface | Playback, MediaResources | Local per-media preferences | native_playback_v1 | 5 | Pitch/route/PiP tests |
| System PiP/source restoration | Verified source surface | PiP, Playback, Navigation | AVPictureInPictureController | native_pip_v1 | 5 | Protected-access tests |

## 8. Operations, settings, entitlements, and calls

| Feature | Legacy evidence | Primary modules | Data/backend authority | Flag | Phase | Blocking evidence |
| --- | --- | --- | --- | --- | --- | --- |
| Scheduled/recurring messages | Verified source surface | Scheduling, Messaging, Transfer | Backend scheduler/occurrence ID | native_scheduling_v1 | 5 | U-005, DST/recurrence fixtures |
| Mute/reply/mention policy | Verified source surface | Notifications, Push | Server push suppression | native_notifications_v1 | 5 | Reason/exception contract |
| Settings/privacy/blacklist | Verified source surface | Settings, Security | Backend/local policy by setting | native_settings_v1 | 5 | U-015 retention/legal |
| Active devices/revoke | Verified source surface | Accounts, Settings, Security | Session API | native_settings_v1 | 5 | Device/session fixtures |
| Nexus Plus/Business entitlements | Verified source surface | Subscriptions, Accounts | Backend is sole authority | native_subscriptions_v1 | 5 | U-014/U-015 and business policy |
| Website purchase/restore behavior | Existing constraint | Subscriptions, Browser | Approved website/backend | native_subscriptions_v1 | 5 | Store/legal review R-014 |
| Call log and voice/video calls | Verified broad surface | Calls, MediaResources, Accounts | Call API/signaling/RTC engine | native_calls_v1 | 5 | U-010; disabled |
| Group calls | Verified broad surface | Calls, Groups, MediaResources | RTC/backend | native_calls_v1 | 5 | U-010; disabled |

## 9. Cross-cutting capabilities

| Capability | Owning modules | Applies to | Gate |
| --- | --- | --- | --- |
| Feature flags/kill switch | FeatureFlags, AppFeature | Every vertical slice | Provider U-014 |
| Diagnostics/signposts | Diagnostics, Logging | Every critical coordinator | Redaction/security review |
| Accessibility/localization | DesignSystem, Accessibility | Every screen/flow | Per-screen acceptance matrix |
| Resource arbitration | MediaResources | Voice, video, story, profile, browser, calls, PiP | Lease/teardown tests |
| Offline/realtime reconciliation | Persistence, Realtime | Account/chat/message/social state | U-004/U-005 |
| Migration/rollback | Migration readers, repositories | Credentials, settings, drafts, data/files | U-007 |
| Performance budgets | Diagnostics and each module | Every activated slice | U-013/device matrix |
| Security/privacy | Security and injected policy | Every module | Threat model/U-009 where applicable |

## 10. Matrix acceptance

Before a row changes from planned to native canary, it MUST link to:

- an accepted product priority and named owner;
- verified backend capabilities and fixtures;
- stable domain IDs and data/event ownership;
- module public API and tests;
- security/privacy classification;
- accessibility/localization evidence;
- device-specific performance result;
- feature flag and cohort;
- rollback procedure and rehearsal;
- zero unresolved blocking UNKNOWN entries.
