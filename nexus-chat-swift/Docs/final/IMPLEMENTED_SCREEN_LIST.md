# Implemented screen list

Snapshot: 2026-07-19. Source: [FIGMA_SCREEN_MATRIX_2026-07-19.json](../figma/FIGMA_SCREEN_MATRIX_2026-07-19.json).

`IMPLEMENTED` is semantic client coverage only. Every row remains `VISUAL_REVIEW_REQUIRED`.

## Implemented — 41

| Node | State | Module | Backend note |
|---|---|---|---|
| `6801:13696` | Contacts | NexusCommunities | verified core contacts |
| `6801:17401` | Chats / expanded stories | NexusChatList + NexusStories | verified core |
| `6806:19022` | Chats / stories and folders | NexusChatList + NexusStories | verified core |
| `6802:4522` | Settings root | NexusProfile + NexusSettings | mixed verified/client-only rows |
| `6802:6261` | Settings expanded | NexusProfile | mixed verified/client-only rows |
| `6802:6870` | Settings scrolled | NexusProfile | some wallet/folder rows unavailable |
| `6802:19987` | Personal chat | NexusMessaging | verified core |
| `6842:10336` | Personal/content variant | NexusMessaging | gift action unavailable |
| `6865:17384` | Personal/toolbar variant | NexusMessaging | bot identity unavailable |
| `6802:22938` | Personal information/profile | NexusCommunities | core profile/contact operations verified |
| `6842:11109` | Channel information/profile | NexusCommunities | content subcollections incomplete |
| `6965:20347` | Group chat | NexusMessaging | poll contract not fully confirmed |
| `6965:20376` | Group info | NexusCommunities | media/presence/video-chat incomplete |
| `6896:22425` | Stories + Archive | NexusChatList + NexusStories | bot-folder identity unavailable |
| `6929:28569` | Chat-list edit | NexusChatList | verified actions; bot rows gated |
| `6916:25064` | Chat-list tabs | NexusChatList | fixed local filters |
| `6929:26749` | Chat-list context menu | NexusChatList | Add to Folder unavailable |
| `6929:29043` | Chat-list search | NexusChatList | Apps/indexed Media unavailable |
| `6929:29611` | Archived chats | NexusChatList | archived bot action unavailable |
| `6967:17466` | Secret chat | NexusMessaging + NexusE2EE | E2EE transport exists; release/readiness incomplete |
| `6971:29611` | Video viewer | NexusMessaging | signed media verified; current carousel input is one asset |
| `6971:30148` | Photo viewer | NexusMessaging | signed media verified; current carousel input is one asset |
| `6967:23320` | Incoming context menu | NexusMessaging | verified single-message actions |
| `6967:23898` | Outgoing context menu | NexusMessaging | verified single-message actions |
| `6967:21884` | Message multi-select | NexusMessaging | batch forwarding remains unavailable |
| `6972:31153` | Channel join preview | NexusCommunities + NexusMessaging | join/request contract verified |
| `6972:31561` | Channel subscribed preview | NexusCommunities + NexusMessaging | membership verified; content gaps explicit |
| `6973:36421` | Composer idle | NexusMessaging | text/files verified |
| `7016:16003` | Attachment sheet | NexusMessaging | unsupported typed items gated |
| `7016:16345` | Attachment stacked | NexusMessaging | atomic album contract missing |
| `6974:40673` | Emoji compact | NexusMessaging | Unicode works; GIF/sticker send gated |
| `6974:41463` | Emoji full | NexusMessaging | Unicode works; GIF/custom emoji gated |
| `6974:40077` | Video note | NexusMessaging | send path exists; device qualification pending |
| `6974:37155` | Composer typing | NexusMessaging | text send verified |
| `6974:42603` | Stranger gifts gallery | NexusProfile | backend missing; production unavailable |
| `6975:43555` | Stranger gift detail | NexusProfile | backend missing; production unavailable |
| `6975:43813` | Alternate gift detail | NexusProfile | backend missing; production unavailable |
| `6975:44522` | Own gifts gallery | NexusProfile | backend missing; production unavailable |
| `6975:45744` | Owned gift actions | NexusProfile | backend missing; production unavailable |
| `6975:46653` | Gift crafting | NexusProfile | backend missing; production unavailable |
| `6975:47293` | Gift craft selection | NexusProfile | backend missing; production unavailable |

## Partial — 8

All remaining partial states are Bot/Mini App surfaces and are backend-gated: `6865:14622`, `6865:14645`, `6967:27162`, `6967:27243`, `6967:28977`, `6971:30793`, `6972:31055`, `6967:28396`.

Native typed views exist for these states, but no production bot discriminator/lifecycle/Mini App contract or routed simulator diff exists. Their status therefore remains `PARTIAL`, not `IMPLEMENTED` or parity `PASS`.
