# Nexus Module Dependency Graph

Status: PROVISIONAL — logical graph accepted for planning; target splits remain
subject to ADR-0002 and compile-time evidence

## 1. Dependency direction

Dependencies flow downward only:

    NexusApp
      -> Composition / NexusAppFeature
      -> Product feature protocols and implementations
      -> Design, infrastructure, and domain protocols
      -> NexusDomain and NexusCore

Forbidden:

- Domain importing UI, database, transport, AVFoundation, WebKit, or Keychain.
- UI importing a concrete database or transport implementation.
- Infrastructure importing product screens.
- Feature-to-feature implementation imports that create cycles.
- Global Service Locator or mutable singleton ownership.
- Multiple coordinators independently owning the same player, camera, audio
  session, transfer, overlay, route, account, or realtime stream.

## 2. Physical target strategy

ADR-0002 starts with these physical Swift targets:

- NexusCore
- NexusDomain
- NexusNetworking
- NexusSecurity
- NexusPersistence
- NexusDesignSystem
- NexusAuth
- NexusChatList
- NexusMessaging
- NexusAppFeature

ASSUMPTION MDG-A-001: logical contexts listed below remain folders/internal
namespaces inside these targets until their APIs stabilize. A new Swift target
requires an ADR, an acyclic dependency proof, ownership, tests, and compile-time
budget. This prevents dozens of empty packages while preserving the final
bounded-context design.

## 3. Foundation graph

| Logical module | May depend on | Must not depend on |
| --- | --- | --- |
| NexusCore | Apple value/system primitives | Product UI, concrete network/DB |
| NexusDomain | NexusCore | UI, DTOs, DB records, Apple media/web frameworks |
| NexusConcurrency | NexusCore | Product features |
| NexusLogging | NexusCore | Sensitive payloads, product screens |
| NexusFeatureFlags | NexusCore, NexusDomain | Concrete feature implementations |
| NexusDiagnostics | Core, Logging, Domain protocols | Secret material |
| NexusTestingSupport | Core, Domain, public protocols | Production-only global state |

## 4. Infrastructure graph

| Logical module | Dependencies | Owned resources |
| --- | --- | --- |
| NexusNetworking | Core, Domain, Logging | REST transport, typed DTO mapping, auth interceptor |
| NexusRealtime | Core, Domain, Networking, Logging | One account-scoped event connection/reducer input |
| NexusPersistence | Core, Domain, Concurrency, Logging | Actor-owned SQLite repositories, migrations, FTS |
| NexusSecurity | Core, Domain, Logging | Keychain, key hierarchy, redaction, protected policy |
| NexusFileStore | Core, Domain, Security | Normal, protected, temporary, and draft file boundaries |
| NexusImagePipeline | Core, Domain, FileStore | Deduplicated, downsampled thumbnail/image work |
| NexusTransfer | Core, Domain, Networking, Persistence, FileStore, Security | Persistent upload/download scheduler |
| NexusPush | Core, Domain, Networking, Security | Device registration and push route parsing |
| NexusAnalytics | Core, Domain, Logging | Redacted events and metrics only |
| NexusMediaResources | Core, Domain, Concurrency, Diagnostics | Typed leases for player, camera, audio session, PiP |

UNKNOWN MDG-U-001: final direct-SQLite versus GRDB implementation is blocked by
U-006/U-009 and ADR-0003. Consumers depend only on repository protocols.

## 5. Experience-foundation graph

| Logical module | Dependencies |
| --- | --- |
| NexusDesignSystem | Core, Domain |
| NexusMotion | Core, DesignSystem, Diagnostics |
| NexusAccessibility | Core, DesignSystem |
| NexusAppShell | Domain, DesignSystem, FeatureFlags, Diagnostics, Accounts/Auth public APIs |
| NexusNavigation | Domain route models, AppShell protocols |
| NexusOverlayHost | DesignSystem, Motion, Diagnostics; never owns product state |

Liquid Glass remains inside the control-layer design implementation. Product
features consume semantic controls and tokens rather than importing SDK-specific
glass details.

## 6. Product graph

### 6.1 Identity and shell

    NexusAccounts
      -> Domain
      -> Security
      -> Persistence protocols
      -> Networking protocols

    NexusAuth
      -> Accounts
      -> Networking protocols
      -> Security protocols
      -> DesignSystem

    NexusAppShell
      -> Accounts/Auth public state
      -> FeatureFlags
      -> Navigation
      -> DesignSystem

Auth produces authenticated account/session state. App Shell consumes it; App
Shell does not implement refresh, Keychain, or migration logic.

### 6.2 Chat and messaging

    NexusChatList
      -> ChatRepository protocol
      -> ImagePipeline protocol
      -> DesignSystem
      -> AppShell route protocol

    NexusMessaging
      -> MessageRepository protocol
      -> Realtime event protocol
      -> Transfer state protocol
      -> MediaResources protocol
      -> DesignSystem

    NexusComposer
      -> DraftRepository protocol
      -> MessageSubmission protocol
      -> Attachment capability protocols
      -> DesignSystem

    NexusAttachments / Voice / VideoNotes / MediaEditor
      -> Transfer
      -> FileStore
      -> MediaResources
      -> Security policy
      -> Composer extension protocols

Renderer cells never own transfers or players. They observe stable domain state
and acquire short-lived resource leases through protocols.

### 6.3 Advanced messaging

| Logical module | Depends on |
| --- | --- |
| NexusReplies | Messaging references, Composer extension, Navigation |
| NexusThreads | Messaging repositories, Replies references, read cursor |
| NexusForwarding | Messaging capabilities, Transfer, Security policy |
| NexusEphemeralMedia | Security, FileStore, Transfer, MediaResources, Messaging |
| NexusScheduling | Messaging submission, Transfer, Networking |
| NexusNotifications | Accounts, Networking, Push, Messaging reason model |

EphemeralMedia is fail-closed and cannot import a general share/export API.

### 6.4 Social

| Logical module | Depends on |
| --- | --- |
| NexusStories | Transfer, MediaEditor, MediaResources, Profiles references |
| NexusProfiles | Domain repositories, ImagePipeline, MediaResources |
| NexusStatus | Profiles, Transfer, privacy policy |
| NexusContacts | Accounts, Networking, privacy/permission adapter |
| NexusGroups | Messaging capabilities, Contacts, roles contract |
| NexusChannels | Messaging capabilities, Forwarding protocol, roles contract |

Groups and Channels consume server-authoritative roles. They do not infer
permissions from locally guessed account types.

### 6.5 Workspace and operations

| Logical module | Depends on |
| --- | --- |
| NexusSearch | Persistence FTS protocol, Networking search protocol, Security privacy filters |
| NexusDownloads | Transfer public state, Navigation source route |
| NexusBrowser | Networking policy, FileStore, MediaResources, DesignSystem |
| NexusDocuments | FileStore, Transfer, MediaResources, Navigation |
| NexusPlayback | MediaResources, Domain playback preferences |
| NexusPiP | Playback, MediaResources, Security capability |
| NexusSettings | Accounts, Security, Notifications, DesignSystem |
| NexusSubscriptions | Accounts, Networking entitlement source |
| NexusCalls | Accounts, Networking/signaling, MediaResources, CallKit adapter |

UNKNOWN MDG-U-002: Calls cannot be finalized before U-010 chooses the media
engine and signaling ownership.

## 7. Composition root

NexusAppFeature is the only assembly point for concrete implementations. It:

- creates account-scoped dependency containers;
- injects repository and service protocols;
- selects legacy/shadow/canary/native paths from typed flags;
- installs one navigation owner, one overlay host, one realtime owner per
  account, and one app-wide media-resource arbiter;
- tears down account-scoped tasks and overlays on switch/logout/revoke;
- exposes diagnostics without exposing secrets.

No feature may reach back into the composition root at runtime to locate a
dependency.

## 8. Critical dependency chains

1. Contract fixtures → Networking DTOs → Auth/Accounts → App Shell.
2. ID/event contracts → Persistence/Sync → Chat List → Messaging.
3. Message identity/idempotency → Outbox/Transfer → Composer/Media.
4. Security/key/file boundaries → Auth migration and Ephemeral Media.
5. Message references/revisions → Replies/Threads/Forwarding.
6. Media editor + transfer + resource arbiter → Stories/Profile media.
7. Performance targets → Renderer and visual-system acceptance.
8. RTC contract → Calls; no substitute dependency may bypass U-010.

## 9. Cycle-prevention rules

- Cross-feature needs become domain capability protocols, not reverse imports.
- Navigation uses route values and handler protocols, not screen imports.
- Shared UI becomes DesignSystem only after it is product-agnostic.
- Shared mutable media state belongs to NexusMediaResources.
- Transfer progress, server submission, delivery, and read remain separate
  domain states.
- Security capability checks are injected; feature modules cannot query global
  entitlement/privacy state.
- Tests fail the build if forbidden target imports or actor-isolation violations
  appear.

## 10. Graph acceptance

This graph is accepted for a vertical slice only when:

- its public protocols and ownership are documented;
- all input placeholders are VERIFIED;
- there is no target or runtime ownership cycle;
- mocks/fixtures exist;
- cancellation and account teardown are tested;
- compile-time and resource budgets pass;
- the slice is mapped in FEATURE_TO_MODULE_MATRIX.md and its rollback is mapped
  in ROLLBACK_MATRIX.md.

