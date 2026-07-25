# Bot and Mini App Figma slice — 2026-07-19

## Structured references

Source: `/Users/amirmagomedov/Desktop/Telegram-iOS-UI-Kit-Figma-Export-2026-07-19/source/file-full.json`.

| Node | Figma state | Implemented surface |
|---|---|---|
| `6865:14622` | Chats - Bot | `NexusBotGreetingScreen` |
| `6865:14645` | Chats - Bot - Info | `NexusBotProfileView` |
| `6967:27162` | Bots - Greeting | greeting card and Start write bar |
| `6967:27243` | Bots - Actions | `NexusBotInlineActionGrid` |
| `6967:28977` | Bots - Action Bar | `NexusBotReplyKeyboard` |
| `6971:30793` | Bots - Web | secure browser-style `NexusBotWebApplicationView` |
| `6972:31055` | Bots - Mini App | Mini App-style `NexusBotWebApplicationView` |
| `6967:28396` | Bots - Menu | `NexusBotCommandMenu` |

All reference screens are exactly 402×874. Structured geometry was read from
the export rather than estimated from the rendered PNG. Important recovered
metrics include the 54 pt chat toolbar at y=62, 44 pt toolbar controls, 38 pt
avatar, 84 pt Start write bar, 52 pt primary Start button, 162 pt detached
reply-action surface, 52 pt command rows and 812 pt web/Mini App sheet.

The exact source PNG for every node is preserved under
`artifacts/visual/bots/<node-id>/light/reference.png`.

## Client implementation

- Stable typed bot, action, command, preview and web-application domain models.
- `BotExperienceService` boundary with an explicit production-unavailable
  adapter and a deterministic `#if DEBUG` adapter. Release builds cannot fall
  through to fixture success.
- `@MainActor` presentation store; networking/service work remains outside
  SwiftUI views.
- Greeting/start, expanded bot profile, inline actions, detached reply keyboard
  and command menu implemented as native SwiftUI controls, never screenshots.
- Browser and Mini App surfaces implemented using one `WKWebView` only after a
  descriptor passes validation.
- Nonpersistent web data store, no injected Nexus access/refresh token, no
  credential-bearing URL, no JavaScript popups, exact HTTPS host allowlist,
  main-frame-only navigation, and rejection of local/private targets.
- Stable IDs, 44 pt minimum targets, VoiceOver labels, Dynamic Type and Reduce
  Motion handling are included.
- Telegram/Wallet branding and reference media were not shipped. Nexus-owned
  fallback art and server-provided licensed media are used instead.

Primary implementation files:

- `Sources/NexusMessaging/BotExperienceModels.swift`
- `Sources/NexusMessaging/BotExperienceService.swift`
- `Sources/NexusMessaging/BotExperienceStore.swift`
- `Sources/NexusMessaging/NexusBotExperienceViews.swift`
- `Sources/NexusMessaging/NexusBotWebApplicationView.swift`
- `Tests/NexusMessagingTests/BotExperienceTests.swift`

## Verification

- `swift build --target NexusMessaging`: PASS.
- `swift test --filter BotExperience`: PASS, 7 tests in 2 suites, 0 failures;
  the URL-policy test is parameterized across 8 unsafe URL cases.
- `xcodebuild -scheme NexusMessaging`, Debug, generic iOS Simulator: PASS.
- Full `Nexus` app build is currently blocked in the independently edited
  `Sources/NexusProfile/NexusGifts.swift` by unresolved gift symbols. The bot
  target itself compiles for iOS, including the `WKWebView` branch.
- No pasted Figma token is stored in source, tests, reports or artifacts.

## Visual parity status

Status: `VISUAL_REVIEW_REQUIRED`.

The structured geometry and reference captures are preserved, but these views
are intentionally not wired into the production root while the backend bot
contract is absent. Therefore no deterministic routed Simulator actual/diff is
claimed and no row is marked pixel-parity `PASS`.

## Backend gate

The verified backend handoff contains no bot identity/start/command/Mini App
contract. Production therefore reports typed unavailable states and never
returns mock data. The complete server request is documented in
`Docs/backend/gaps/bot_conversations.md`.
