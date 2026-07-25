# VS-01 — Chat list → personal conversation → basic text

Дата: 2026-07-18  
Статус: `PLANNED_FROM_AUDITED_CODE`; реализация уже частично существует, но
slice не имеет visual-parity, UI-test, staging и rollout evidence для `PASS`.

Этот документ уточняет первый messaging slice из
`docs/migration/MASTER_REWRITE_PLAN.md`. Он не разрешает удаление старого кода,
миграцию production-данных или расширение feature scope.

## 1. Outcome

Авторизованный пользователь должен:

1. увидеть account-scoped список чатов из cache с последующим authoritative
   refresh;
2. открыть правильный personal chat обычным tap по stable `ChatID`;
3. увидеть cached/paged text timeline;
4. восстановить per-account/per-chat draft;
5. отправить text optimistically с stable `ClientMessageID`;
6. reconciliate server `MessageID` и sequence без duplicate/loss;
7. сохранить доступ к cache/draft при offline и корректно восстановиться через
   REST после reconnect/invalidation.

## 2. Scope boundary

### Included

- app-shell route к вкладке чатов;
- default/compact chat list shell, chat rows, local filters and archive scope;
- safe native swipe/context actions, закрытые по умолчанию;
- open personal conversation;
- cached + remote message history and earlier-page load;
- incoming/outgoing plain text bubbles;
- idle and typing composer;
- local draft, optimistic text send, retry and delivery state;
- REST-authoritative refresh on main WS invalidation;
- loading/empty/offline/error states required by this path;
- Russian/English copy already represented by the current client boundary;
- VoiceOver, Dynamic Type, Reduce Motion and Reduce Transparency acceptance.

### Explicitly not included in VS-01

- story viewer/create/reaction lifecycle; the compact story region in the
  selected Figma screen is an adjacent `nativeStoriesV1` dependency and must
  not submit a view event merely by rendering the list;
- server-synced custom folders (contract unknown);
- group/channel profile/header parity, channel join state and secret send;
- media/voice/video-note send, attachment sheets and durable transfer;
- rich text/entities, emoji/sticker/GIF panel, edit/forward/reply composer;
- non-text bubble parity;
- direct WS payload application, typing presence and persistent replay cursor;
- destructive legacy cleanup.

## 3. Exact Figma contract for VS-01

| Role | Exact Figma node | Exact name / variant | Size | Acceptance use |
|---|---|---|---:|---|
| Default chat-list screen | `6806:19022` | `Chats - Stories` | 402 × 874 | overall safe areas, toolbar/list/tab-bar geometry; compact-story difference must be reported, not masked |
| Default chat toolbar | `6041:3106` | `Type=Default` in set `6041:4663` | 402 × 52 | toolbar baseline |
| Chat list row set | `6027:251` | `Row - Chats` | 442 × 216 showcase | typed source for row props |
| Personal row variant | `6027:160` | `Type=Default` | 402 × 78 | row snapshot |
| Group-style row variant | `6027:252` | `Type=Group` | 402 × 78 | dependency regression even though VS-01 opens personal |
| Chat preview set | `6026:2360` | `_Message` | 264 × 300 showcase | preview state source; VS-01 uses Default text preview |
| Folder/filter set | `5:1136` | `_Folder` | 103 × 115 showcase | selected/unselected local filter geometry only |
| Search control set | `6036:3685` | `_Search - Top` | 450 × 230 showcase | placeholder/value/typing component regression |
| Personal conversation | `6802:19987` | `Chats - Personal` | 402 × 874 | overall conversation geometry |
| Incoming text bubble | `6771:7157` | `Sender=False, Message Type=Text` | 402 × 32 | incoming snapshot |
| Outgoing text bubble | `6786:8283` | `Sender=True, Message Type=Text` | 402 × 32 | outgoing snapshot |
| Write-bar set | `6035:2423` | `Write Bar` | 440 × 648 showcase | source variant set |
| Idle write bar | `6036:2594` | `Type=Idle` | 402 × 74 | empty-draft snapshot |
| Typing write bar | `6036:2606` | `Type=Typing` | 402 × 74 | nonempty-draft/send snapshot |
| Write-bar field set | `6793:20439` | `_Write Bar`, `Mode=Light|Dark` | 560 × 82 showcase | field/background mode snapshots |

No screenshot may be marked parity `PASS` until it has a deterministic Figma
reference, simulator actual, pixel/perceptual diff and recorded result.

## 4. Exact current Swift implementation

| Layer | Files and symbols used by VS-01 | Responsibility |
|---|---|---|
| Composition | `Sources/NexusAppFeature/NexusAppCoordinator.swift`: `chatListStore(for:)`, `messagingStore(for:chat:)`; `Sources/NexusAppFeature/NexusAppRootView.swift`: `NexusAuthenticatedShell.chats()`, `SelectedChatRoute` | one account-scoped composition and navigation owner |
| Feature routes | `Sources/NexusCore/FeatureFlags.swift`: `NexusFeature`, `FeatureRoute`; coordinator `NexusBuildRolloutManifest`, `NexusNativeRollout` | immutable build route selection |
| Domain | `Sources/NexusDomain/ChatModels.swift`: `ChatKind`, `ChatRole`, `ChatSummary`; `MessageModels.swift`: `Message`, `MessageContent`, delivery/media enums | stable IDs and server/local state model |
| Chat list UI | `Sources/NexusChatList/ChatListView.swift`: `ChatListView`, `ChatListRow`, private `ChatListAvatar`, `GlobalSearchRow` | list/search/archive/filter/actions UI |
| Chat list state | `ChatListModels.swift`: scope/filter/presentation/mutation; `ChatListStore.swift`: `ChatListStore` | MainActor presentation state and task cancellation |
| Chat list data | `ChatListRepository.swift`: `ChatListRepository`, `OfflineFirstChatListRepository`, `HTTPChatListRemoteSource`, `ChatListWireDecoder`; `PersonalChatService.swift`: `LivePersonalChatService` | cache-first list and authoritative personal-chat resolution |
| Conversation UI | `Sources/NexusMessaging/NexusConversationView.swift`: `NexusConversationView`, private `MessageBubble`, `NexusMessageBubbleShape`, `DeliveryCheckmarks`, `ConversationDateSeparator`, inline `timeline` and `composer` | text timeline, header and write bar |
| Messaging state | `MessagingStore.swift`: `MessagingStore`, load/connectivity/outbox state | MainActor timeline/draft/send/retry presentation |
| Messaging domain/service | `MessagingContracts.swift`: `MessagingContext`, `MessagingSendPolicy`, guards and repository protocols; `MessagingRepository.swift`: `MessagingRepository`; `LiveMessagingRemoteAPI.swift`: `LiveMessagingRemoteAPI`, `LegacyMessageCodec` | offline-first cache/draft/outbox and verified REST mapping |
| Persistence | `Sources/NexusPersistence/PersistenceProtocols.swift`; `NexusDatabase.swift`: `NexusDatabase` | actor-owned `ChatCache`, `MessageCache`, `ComposerDraftStore` |
| Realtime | `NexusAppCoordinator.synchronizeRealtimeSession`, `handleRealtimeContentHint`, `MainRealtimeReconciliationPlan` | debounced invalidation → REST refresh; no direct payload authority |
| Design | `Sources/NexusDesignSystem/NexusTokens.swift`, `NexusRemoteImage.swift`, `NexusLiquidMaterial.swift` and related primitives | current semantic styles; Figma-token provenance remains to be completed |

Current structural debt inside the slice:

- `NexusConversationView.swift` is one 4,771-line screen with private subviews;
- timeline is `ScrollView + LazyVStack`, not a benchmarked UIKit/hybrid path;
- composer is SwiftUI `TextField`, not TextKit 2;
- no independently snapshot-testable typed Figma row/bubble/write-bar
  components exist;
- no current `#Preview`, snapshot suite or XCUI target exists for this scope.

These facts do not block documentation, but they block a parity/release claim.

## 5. Backend contract and gates

| Operation | Exact contract used | Status | VS-01 policy |
|---|---|---|---|
| Restore authenticated session | existing auth/refresh/account path | EXISTS_AND_VERIFIED | prerequisite; no token logging |
| Load chat list | `GET /chats/` | EXISTS_AND_VERIFIED | remote response is authoritative complete snapshot; cache renders first |
| Personal chat lookup/create | `GET /chats/by-user/{peer}`, `POST /chats/` | EXISTS_AND_VERIFIED | revalidate server identity/access before open from discovery |
| Archive/pin | `PATCH /chats/{id}` | EXISTS_AND_VERIFIED | optimistic UI with rollback |
| Mute | `PATCH /chats/{id}/notifications` | EXISTS_AND_VERIFIED | never marks read |
| Read/unread chat | `POST /chats/{id}/read`, `/unread` | EXISTS_AND_VERIFIED | full-chat visibility only; no peek/prefetch mutation |
| Load timeline | `GET /messages/{chat_id}` | EXISTS_AND_VERIFIED | bounded page/cursor, cache merge by stable IDs |
| Send text | `POST /messages/` with stable `client_temp_id` | EXISTS_AND_VERIFIED | optimistic local row then server receipt reconciliation |
| Read timeline | `POST /chats/{id}/read` | EXISTS_AND_VERIFIED | server authority; avoid eager/prefetch reads |
| Main realtime | message/chat/read events and `sync_required` | EXISTS_AND_VERIFIED | invalidation only; refresh REST; ACK is not replay cursor |
| Persistent WS replay cursor | no server capability | MISSING | durable local state + REST reconciliation is mandatory |
| Draft | account/chat-scoped local DB | CLIENT_ONLY | must survive navigation/background/relaunch |
| Custom server folders | no confirmed API/model | UNKNOWN | do not create fake production CRUD; VS-01 filters remain local projections |
| Staging environment | URL absent from repo/handoff | UNKNOWN | live integration gate cannot pass against a dedicated staging target yet |
| Signed remote kill switch | schema/verification material absent | MISSING for rollout authority | bundled manifest is not remote safety evidence |

## 6. Implementation sequence

Each step keeps build/tests green; no step deletes legacy data.

### VS-01.0 — Baseline and deterministic fixtures

- Freeze one account, chat list, personal timeline, times, avatars, locale and
  light/dark accessibility settings.
- Capture current build/test result and simulator screenshots.
- Add no server mutation in snapshot/preview fixtures.
- Exit: deterministic test data and reference-device configuration recorded.

### VS-01.1 — Chat-list data and identity

- Verify `ChatListWireDecoder` against accepted fixtures.
- Preserve `ChatSummary.chatID` as row identity and route payload.
- Prove cache-first → remote-authoritative replacement and account isolation.
- Prove archive/mute/pin/read rollback and closed-by-default native swipe.
- Exit: no duplicate/wrong row and no cross-account projection.

### VS-01.2 — Chat-list Figma component boundary

- Extract or wrap row/search/folder/toolbar presentation behind typed variants
  sourced from nodes `6027:251`, `6026:2360`, `5:1136`, `6036:3685` and
  `6041:4663`.
- Preserve current store/repository and stable identity.
- Match node `6806:19022`; report compact-story gap explicitly.
- Exit: deterministic snapshots and visual diff for default/loading/empty/
  offline/search/archive states.

### VS-01.3 — Open-chat navigation

- One tap produces exactly one `SelectedChatRoute`.
- Verify ordinary tap is not intercepted by closed swipe/context overlays.
- Preserve chat-list scroll/filter/draft on return.
- Exit: every fixture row opens the expected stable chat ID.

### VS-01.4 — Text timeline and composer

- Keep cache/draft visible while remote refresh runs.
- Map text to exact incoming/outgoing variant IDs.
- Match conversation `6802:19987`, idle `6036:2594` and typing `6036:2606`.
- Ensure keyboard/composer identity does not recreate on message updates.
- Exit: deterministic screenshots, Dynamic Type and Reduce Motion checks.

### VS-01.5 — Send/reconcile/retry

- Create one optimistic `ClientMessageID` and durable queued row.
- Send exact REST body with `client_temp_id`.
- Accept only receipt matching account/chat/client ID with server ID/sequence.
- Recover preparing/submitting rows as queued after relaunch.
- Reconcile duplicates/out-of-order invalidations through REST.
- Exit: no duplicate, lost message or lost draft under retry/relaunch cases.

### VS-01.6 — Gate, canary and rollback rehearsal

- Run unit, contract, snapshot, UI, accessibility, localization and performance
  checks below.
- Exercise remote/local disable at a safe route/send boundary.
- Stop native event ownership only after accepted sends are reconciled.
- Preserve native DB and legacy-readable credentials/data.
- Exit: G2 evidence exists; otherwise keep slice non-release.

## 7. Tests: existing evidence

These test files already exist; they are unit/contract/state evidence, not
visual or XCUI evidence.

| Test file | Existing VS-01 coverage |
|---|---|
| `Tests/NexusAppFeatureTests/NexusShellTabTests.swift` | exactly four product destinations and accessible labels |
| `Tests/NexusAppFeatureTests/MainRealtimeSessionPolicyTests.swift` | manifest fail-closed semantics, realtime enablement and scoped reconciliation |
| `Tests/NexusChatListTests/ChatListVerticalSliceTests.swift` | cached rows on failure, remote replacement/stable order, search, archive, decoder aliases, personal-chat create/conflict |
| `Tests/NexusChatListTests/ChatListPresentationTests.swift` | filter copy, loading/error visibility, unread bounds, kinds, timestamp and community dedupe |
| `Tests/NexusChatListTests/ChatCachePrivacyTests.swift` | authoritative pruning and cache eviction/isolation |
| `Tests/NexusChatListTests/ChatManagementTests.swift` | exact routes, role/secret fail-closed and optimistic rollback |
| `Tests/NexusChatListTests/GlobalSearchTests.swift` | query/account gates, decoding, stale generation and cached fallback |
| `Tests/NexusMessagingTests/NexusMessagingTests.swift` | cached timeline/draft, optimistic send/reconcile, queued retry, guards, exact REST actions and optimistic rollback |
| `Tests/NexusMessagingTests/ConversationPresentationTests.swift` | message grouping and unsupported-kind presentation |
| `Tests/NexusPersistenceTests/NexusPersistenceTests.swift` | underlying account-scoped cache/draft persistence behavior |

## 8. Tests required before VS-01 can pass

The following evidence does not currently exist and is release-blocking:

### Snapshot / visual

- `6806:19022` default, loading, empty, offline, search and archive states;
- `6027:160` and `6027:252` row variants, including muted/pinned/unread/draft;
- `6802:19987` personal conversation with deterministic text timeline;
- `6771:7157` and `6786:8283` text bubbles;
- `6036:2594` and `6036:2606` write bars;
- light/dark, Dynamic Type, Reduce Transparency and high contrast;
- reference/actual/diff/overlay/report artifacts for each accepted state.

### UI regression

- fresh launch has no open swipe action;
- tap on every row opens exactly the intended chat;
- invisible overlay never intercepts a tap;
- only one row can expose actions;
- vertical scroll closes actions and never hangs;
- back preserves list position and per-chat draft;
- keyboard open/close does not jump or replace composer identity;
- send appears once, retry does not duplicate, offline relaunch preserves queue;
- peek/prefetch does not mark read;
- account switch does not mix rows, routes, drafts or timeline.

### Integration / chaos

- accepted staging fixture for auth/chat/message endpoints;
- 401 refresh, 403 role change, 404 deleted chat, 409 race and 429 handling;
- main WS disconnect/duplicate/out-of-order events followed by REST reconcile;
- server acceptance followed by lost response and relaunch;
- cache corruption/malformed row fails closed without dropping valid snapshot.

### Performance / accessibility

- tap response under 100 ms on the approved oldest device;
- sustained 60 fps chat-list and representative timeline scrolling;
- bounded memory for representative and large histories;
- no main-thread I/O/decode stall;
- VoiceOver focus/order/actions, 44 pt targets, Dynamic Type, Reduce Motion,
  Reduce Transparency, contrast and RU/EN localization.

## 9. Feature flags and rollout truth

Use the names that actually exist in `Sources/NexusCore/FeatureFlags.swift`:

| Code case | Raw value | VS-01 role |
|---|---|---|
| `.nativeAuthV1` | `native_auth_v1` | authenticated prerequisite |
| `.nativeAppShellV1` | `native_app_shell_v1` | tab/route owner |
| `.nativeChatListV1` | `native_chat_list_v1` | chat-list owner |
| `.nativeTextMessagingV1` | `native_text_messaging_v1` | timeline/draft/send owner |
| `.nativeStoriesV1` | `native_stories_v1` | adjacent only; not required for VS-01 mutation ownership |

Earlier planning text sometimes says `native_basic_messaging_v1`; that raw value
does not exist in the current enum. Rollout/configuration must use
`native_text_messaging_v1` unless a separate reviewed migration changes code and
config together.

`NexusNativeRollout.bundledProduction` currently routes broad feature scope to
`.native`, while `remoteKillSwitch` is explicitly unavailable. Therefore its
presence is not proof that VS-01 passed canary or rollback gates.

## 10. Rollback

Triggers: wrong chat, blocked tap, duplicate/lost message, lost draft,
cross-account data, crash/hang or failed reconciliation.

1. Stop new native navigation/send at a safe boundary.
2. Reconcile every server-accepted `ClientMessageID` to server ID/sequence.
3. Persist the latest validated draft and queued rows.
4. Stop native realtime invalidation ownership after reconciliation.
5. Dismiss account-scoped overlays/routes and release tasks.
6. Return to the approved legacy path without deleting the native database or
   legacy credentials.
7. Verify the intended account, draft and last accepted message on the return
   path.

Rollback keys remain `RB-SHELL`, `RB-CHATLIST` and `RB-TEXT` from
`docs/migration/ROLLBACK_MATRIX.md`.

## 11. VS-01 completion gate

VS-01 is complete only when:

- all exact Figma references above have measured visual results;
- every critical row/tap/swipe/composer regression UI test passes;
- unit/contract/persistence/realtime tests pass;
- staging integration is available or the release is explicitly blocked;
- no P0/P1 issue remains;
- performance/accessibility/localization evidence passes;
- flag dependency and rollback rehearsals pass;
- no legacy or user data is deleted.

At this documentation snapshot those conditions are **not yet all satisfied**;
the correct state is `IMPLEMENTATION_PRESENT_VISUAL_AND_RELEASE_GATES_OPEN`.
