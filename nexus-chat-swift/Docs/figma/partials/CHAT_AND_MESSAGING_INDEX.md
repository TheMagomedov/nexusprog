# Chat and messaging Figma index

Источник: локальный структурированный handoff `raw/file.json` и `index/*.json`. Ни один узел не восстановлен по скриншоту. Полная машинная запись находится в `CHAT_AND_MESSAGING_INDEX.json`.

## Production-sized frames

Все перечисленные frame — прямые дети page, поэтому `section = null`; размер каждого — `402 × 874`.

| Page | Node | Exact name | Scope |
|---|---|---|---|
| `6016:11367` General | `6801:17401` | Chats - Stories | expanded stories/folders chat list |
| `6016:11367` General | `6806:19022` | Chats - Stories | compact stories/folders chat list |
| `6420:5304` Chat List Examples | `6896:22425` | Chats - Stories and Archived Chats | stories + archive |
| `6420:5304` Chat List Examples | `6929:28569` | Chats - Edit | edit state |
| `6420:5304` Chat List Examples | `6916:25064` | Chats - With Tabs | tabs state |
| `6420:5304` Chat List Examples | `6929:26749` | Chats - Contextual Menu | contextual menu state |
| `6420:5304` Chat List Examples | `6929:29043` | Chats - Search | search + keyboard + folders |
| `6420:5304` Chat List Examples | `6929:29611` | Chats - Archived Chats | archived list |
| `6016:11367` General | `6802:19987` | Chats - Personal | personal conversation; idle write bar |
| `6016:11367` General | `6842:10336` | Chats - Personal | distinct same-name node; Channels write bar variant |
| `6016:11367` General | `6865:17384` | Chats - Personal | distinct same-name node; idle write bar |
| `6016:11367` General | `6965:20347` | Chats - Group | group conversation |
| `6421:5305` Chat Examples | `6967:17466` | Chats - Secret Chat | secret conversation |
| `6421:5305` Chat Examples | `6972:31153` | Channel - Join | channel join state |
| `6421:5305` Chat Examples | `6972:31561` | Channel - Default | channel default state |
| `6421:5305` Chat Examples | `6973:36421` | Write Bar - Idle | composer idle |
| `6421:5305` Chat Examples | `7016:16003` | Write Bar - Attach  | attachment sheet |
| `6421:5305` Chat Examples | `7016:16345` | Write Bar - Attach - Stacked | stacked attachment sheet |
| `6421:5305` Chat Examples | `6974:40673` | Write Bar - Emoji | emoji panel |
| `6421:5305` Chat Examples | `6974:41463` | Write Bar - Emoji - Full | full emoji panel |
| `6421:5305` Chat Examples | `6974:40077` | Write Bar - Video Message | video-message recorder |
| `6421:5305` Chat Examples | `6974:37155` | Write Bar - Typing | keyboard/typing state |

## Exact embedded chat-list nodes

- Expanded rail: `I6896:22455;6794:12798` Stories, `402 × 101`; folder frame `I6896:22455;6799:10308`, `402 × 51`; folder instance `I6896:22455;6799:10313`, component `5:1141`, `370 × 41`.
- Compact rail: `I6806:19050;6794:12953` Stories, `60 × 32`; folder frame `I6806:19050;6799:6043`, `402 × 51`.
- Chat-list search: `I6929:29563;6033:7999`, component `6033:6595`, `318 × 48`; search-screen folders `6929:29584`, component `5:1141`, `378 × 41`.

## Core component sets and exact axes

| Page / section | Component set | Size | Variant axes |
|---|---|---:|---|
| Lists / none | `6027:251` Row - Chats | 442 × 216 | `Type = Default | Group` |
| Lists / none | `6026:2360` _Message | 264 × 300 | `Type = Default | Video Message | Photo | Album | Voice Message | Video | Sticker` |
| Folders / none | `5:1136` _Folder | 103 × 115 | `Selected = True | False` |
| Toolbars / none | `6041:1607` _Story | 348 × 173 | `Type = Default | LIVE | My Story | Watched`; `Expaned = False | True` |
| Sources / none | `6806:18745` Story Outline | 140 × 260 | `Type = Storie | Live Sream` |
| Toolbars / none | `6041:4663` Toobar - Top - Chats | 442 × 265 | `Type = Default | Stories Expanded` |
| Toolbars / none | `6036:3685` _Search - Top | 450 × 230 | `Mode = Light | Dark`; `State = Placeholder | Value | Typing` |
| Messages / none | `6133:11727` Message | 442 × 706 | `Type = Default | Gift | Greeting | Capsule` |
| Messages / none | `6771:7156` Message | 864 × 2301 | `Sender = False | True`; twelve exact `Message Type` values |
| Messages / Messages Type `6784:4578` | `6130:16901` Media Message | 168 × 316 | `Type = Photo | Video` |
| Messages / Messages Type `6784:4578` | `6121:6093` _Voice Message | 308 × 214 | `Lenght = Short | Medium | Large` |
| Messages / Messages Type `6784:4578` | `6123:6217` _File Message | 230 × 246 | `Type = Audio | Default | Media` |
| Messages / Messages Accessories `6785:4615` | `6131:1169` _Message Reply | 199 × 203 | `Type = Default | Media | Video Message` |
| Toolbars / none | `6035:2423` Write Bar | 440 × 648 | `Type = Idle | Typing | Video Message | Voice Message | Channels | Button` |
| Toolbars / none | `6793:20439` _Write Bar | 560 × 82 | `Mode = Light | Dark` |
| Toolbars / none | `6036:778` _Write Bar - Reply | 240 × 428 | `Type = Sticker | Photo | Text Message | Call | Voice Message | Video Message` |

## Message variants

Component set `6771:7156` defines exact axes `Sender` and `Message Type`. The exported component list contains incoming/outgoing pairs for Text, Voice, File, Contact, Media, Message + Caption Above, Message + Caption Bottom, Map, Video, Sticker - Emoji, Poll and Call. Exact component IDs and dimensions for every pair are in the JSON; no unsupported Figma variant was added.

## Hierarchy rule

Screen hierarchy is `Document 0:0 → page → top-level frame`. Component hierarchy is `Document 0:0 → page → optional SECTION → component set → component variant`. The JSON records immediate screen children, selected component IDs, component variant names, dimensions, slots/booleans/text controls, and exact variant axes.
