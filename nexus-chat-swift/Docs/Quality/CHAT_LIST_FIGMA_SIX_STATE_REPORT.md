# Chat List — Six-State Figma Implementation Report

Updated: 2026-07-19

Source: structured local handoff
`Telegram-iOS-UI-Kit-Figma-Export-2026-07-19/source/file-full.json` and the six
exported reference frames. The implementation is native SwiftUI, not a
screenshot-backed surface.

## Coverage

| Figma node | State | Native implementation | Status |
|---|---|---|---|
| `6896:22425` | Stories + Archived | 101 pt expanded story slot, 51 pt folder rail, real archive projection, pinned rows | `VISUAL_REVIEW_REQUIRED` |
| `6929:28569` | Edit | compact story title, stable-ID selection, 74 pt Liquid Glass Read/Archive/Delete toolbar | `VISUAL_REVIEW_REQUIRED` |
| `6916:25064` | With Tabs | 52 pt title bar, 51 pt folders region, 78 pt backend chat rows | `VISUAL_REVIEW_REQUIRED` |
| `6929:26749` | Contextual Menu | native context menu, verified actions, Figma action order, native row lift | `VISUAL_REVIEW_REQUIRED` |
| `6929:29043` | Search | dedicated bottom search destination, 79/32/52/49/68 pt regions, real recent/global results | `VISUAL_REVIEW_REQUIRED` |
| `6929:29611` | Archived Chats | independent archive scope, compact stories, back/menu orbs, server-backed rows | `VISUAL_REVIEW_REQUIRED` |

Reference images are stored under
`artifacts/visual/chat-list/<node>/light/reference.png`. No `actual.png`, diff,
or parity `PASS` was manufactured: deterministic iPhone capture and image diff
remain part of the parent release run.

## Interaction regressions

- Main rows use stable backend `ChatID`; array indexes are never routes.
- SwiftUI native `swipeActions` start closed and are attached only to chat
  rows, not the story rail or archive entry.
- Native disclosure allows one row at a time and closes during list scrolling.
- Ordinary tap routes to the correct chat when edit mode is off.
- Edit selection is transient view state and never mutates `ChatSummary`.
- Apps and indexed Media search remain disabled because no verified endpoint
  exists; production never returns mock success.

## Confirmed backend-driven behavior

- Inbox/archive list, archive preview, folders derived from current Nexus chat
  kinds, unread state, pin/mute/archive/read mutations, global chat/community/
  user/message search, avatars, and chat deletion availability use existing
  repositories and contracts.
- The archive summary aggregates real archived titles, previews, and unread
  counts.
- Search recents are a truthful projection of the latest loaded chats; no
  invented people or Telegram fixtures are shown.

## Remaining contract gaps

1. Full contextual chat peek requires a small recent-message preview payload;
   `NexusChatList` currently owns summaries only. The native menu therefore
   lifts the real row instead of inventing conversation messages.
2. User-created folder names/order and Add-to-Folder require folder CRUD and
   membership contracts. Existing Nexus product filters remain functional.
3. Clear Search Recents requires a server/local-history contract; the visible
   affordance fails closed.
4. Apps search and indexed Media search require dedicated endpoints.
5. Story rings on individual chat avatars require per-chat story state; rings
   are not inferred from unrelated unread-message data.

These are backend/data gaps, not hidden production mocks.
