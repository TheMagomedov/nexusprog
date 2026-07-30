import Foundation
import NexusAuth
import NexusChatList
import NexusCalls
import NexusCommunities
import NexusCore
import NexusDesignSystem
import NexusDomain
import NexusE2EE
import NexusMessaging
import NexusNetworking
import NexusPersistence
import NexusProfile
import NexusSecurity
import NexusSettings
import NexusStories
import Observation
#if os(iOS)
import UIKit
#endif

public enum NexusRemoteKillSwitchUnavailableReason: String, Equatable, Sendable {
    /// Backend contract snapshot 2026-07-18 does not define a signed rollout
    /// document, its verification keys, expiry, or cohort semantics (U-014).
    case signedBackendContractNotPublished

    /// Ad-hoc/test manifests are intentionally never treated as remotely
    /// controlled production configuration.
    case localManifest
}

public enum NexusRemoteKillSwitchState: Equatable, Sendable {
    case unavailable(reason: NexusRemoteKillSwitchUnavailableReason)

    public var isAvailable: Bool { false }
}

/// Immutable, app-bundled feature routing. This is deliberately distinct from
/// a remote kill switch: the current backend handoff publishes neither a
/// signed rollout schema nor verification material, so an unsigned or
/// schema-less response must never silently become release authority.
public struct NexusBuildRolloutManifest: Equatable, Sendable {
    public let identifier: String
    public let features: FeatureFlagSnapshot
    public let remoteKillSwitch: NexusRemoteKillSwitchState

    public init(
        identifier: String,
        features: FeatureFlagSnapshot,
        remoteKillSwitch: NexusRemoteKillSwitchState
    ) {
        self.identifier = identifier
        self.features = features
        self.remoteKillSwitch = remoteKillSwitch
    }

    public func route(for feature: NexusFeature) -> FeatureRoute {
        features[feature]
    }
}

public struct NexusNativeRollout: Equatable, Sendable {
    public let manifest: NexusBuildRolloutManifest

    public var nativeAuth: Bool { isEnabled(.nativeAuthV1) }
    public var nativeChatList: Bool { isEnabled(.nativeChatListV1) }
    public var nativeTextMessaging: Bool {
        isEnabled(.nativeTextMessagingV1)
    }
    public var nativeCalls: Bool { isEnabled(.nativeCallsV1) }
    public var nativeSettings: Bool { isEnabled(.nativeSettingsV1) }

    public init(manifest: NexusBuildRolloutManifest) {
        self.manifest = manifest
    }

    public init(
        nativeAuth: Bool,
        nativeChatList: Bool,
        nativeTextMessaging: Bool,
        nativeCalls: Bool,
        nativeSettings: Bool
    ) {
        manifest = NexusBuildRolloutManifest(
            identifier: "local.ad-hoc",
            features: FeatureFlagSnapshot(values: [
                .nativeAuthV1: nativeAuth ? .native : .disabled,
                .nativeChatListV1: nativeChatList ? .native : .disabled,
                .nativeTextMessagingV1:
                    nativeTextMessaging ? .native : .disabled,
                .nativeCallsV1: nativeCalls ? .native : .disabled,
                .nativeSettingsV1: nativeSettings ? .native : .disabled,
            ]),
            remoteKillSwitch: .unavailable(reason: .localManifest)
        )
    }

    public func route(for feature: NexusFeature) -> FeatureRoute {
        manifest.route(for: feature)
    }

    private func isEnabled(_ feature: NexusFeature) -> Bool {
        switch route(for: feature) {
        case .canary, .native:
            true
        case .disabled, .shadow:
            false
        }
    }

    public static let productionClosed = NexusNativeRollout(
        nativeAuth: false,
        nativeChatList: false,
        nativeTextMessaging: false,
        nativeCalls: false,
        nativeSettings: false
    )

    public static let developmentPreview = NexusNativeRollout(
        nativeAuth: true,
        nativeChatList: true,
        nativeTextMessaging: true,
        nativeCalls: true,
        nativeSettings: true
    )

    /// Current production build scope. The name intentionally does not claim
    /// rollout readiness: remote emergency disable remains unavailable until
    /// the backend/release owners publish and sign an authoritative contract.
    public static let bundledProduction = NexusNativeRollout(
        manifest: NexusBuildRolloutManifest(
            identifier: "ios.production.backend-contract-20260718.v1",
            features: FeatureFlagSnapshot(values: [
                .nativeAuthV1: .native,
                .nativeAppShellV1: .native,
                .nativeChatListV1: .native,
                .nativeTextMessagingV1: .native,
                .nativeTransfersV1: .native,
                .nativeMediaV1: .native,
                .nativeAdvancedMessagingV1: .native,
                .nativeStoriesV1: .native,
                .nativeWorkspaceV1: .native,
                .nativeCallsV1: .native,
                .nativeSettingsV1: .native,
                .diagnosticsOverlay: .disabled,
            ]),
            remoteKillSwitch: .unavailable(
                reason: .signedBackendContractNotPublished
            )
        )
    )
}

public enum NexusCompositionError: Error, Equatable, Sendable {
    case rolloutClosed
}

public enum NexusOutgoingCallError: LocalizedError, Equatable, Sendable {
    case unavailable
    case unsupportedConversation

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            "Звонки сейчас недоступны. Проверьте подключение и повторите."
        case .unsupportedConversation:
            "Звонок можно начать только с доступным личным собеседником."
        }
    }
}

public enum NexusE2EECoreStatus: Equatable, Sendable {
    case checking
    case loaded(apiVersion: Int, algorithm: String)
    case rejected
}

enum NexusStartupWarningSource: Equatable, Sendable {
    case credentialMigration
    case callInitialization
    case callSession
    case mainRealtime
    case privacyCleanup
    case cleanupNotice
}

struct NexusStartupWarningState: Equatable, Sendable {
    private(set) var message: String?
    private(set) var source: NexusStartupWarningSource?

    mutating func present(
        _ message: String,
        source: NexusStartupWarningSource,
        onlyWhenEmpty: Bool = false
    ) {
        if onlyWhenEmpty, self.message != nil { return }
        self.message = message
        self.source = source
    }

    mutating func recover(_ source: NexusStartupWarningSource) {
        guard self.source == source else { return }
        message = nil
        self.source = nil
    }

    mutating func dismiss() {
        message = nil
        source = nil
    }
}

enum NexusSessionSynchronizationChannel: Equatable, Sendable {
    case notification
    case call
    case mainRealtime
}

struct NexusSessionSynchronizationAttempt: Equatable, Sendable {
    let channel: NexusSessionSynchronizationChannel
    let generation: UInt64
    let route: AuthRoute

    var accountID: AccountID? {
        guard case let .authenticated(profile) = route else { return nil }
        return AccountID(profile.userID.rawValue)
    }
}

/// `.task(id:)` cancellation is cooperative: an older continuation can still
/// resume after a newer authentication route has already installed its own
/// session. This state makes every continuation prove both its generation and
/// the exact route snapshot before it can mutate shared session state.
struct NexusSessionSynchronizationState: Sendable {
    private var notificationGeneration: UInt64 = 0
    private var callGeneration: UInt64 = 0
    private var mainRealtimeGeneration: UInt64 = 0

    mutating func begin(
        _ channel: NexusSessionSynchronizationChannel,
        route: AuthRoute
    ) -> NexusSessionSynchronizationAttempt {
        let generation: UInt64
        switch channel {
        case .notification:
            notificationGeneration &+= 1
            generation = notificationGeneration
        case .call:
            callGeneration &+= 1
            generation = callGeneration
        case .mainRealtime:
            mainRealtimeGeneration &+= 1
            generation = mainRealtimeGeneration
        }
        return NexusSessionSynchronizationAttempt(
            channel: channel,
            generation: generation,
            route: route
        )
    }

    mutating func invalidateAll() {
        notificationGeneration &+= 1
        callGeneration &+= 1
        mainRealtimeGeneration &+= 1
    }

    func isCurrent(
        _ attempt: NexusSessionSynchronizationAttempt,
        route: AuthRoute
    ) -> Bool {
        guard attempt.route == route else { return false }
        switch attempt.channel {
        case .notification:
            return attempt.generation == notificationGeneration
        case .call:
            return attempt.generation == callGeneration
        case .mainRealtime:
            return attempt.generation == mainRealtimeGeneration
        }
    }

    func authorizes(
        _ attempt: NexusSessionSynchronizationAttempt,
        route: AuthRoute,
        activeAccountID: AccountID?
    ) -> Bool {
        isCurrent(attempt, route: route)
            && attempt.accountID == activeAccountID
    }
}

struct MainRealtimeReplayResetBoundary: Equatable, Sendable {
    let id: UUID
    let accountID: AccountID
    let cursor: Int64
    var synchronizationAttempt: NexusSessionSynchronizationAttempt
}

/// Keeps an optional server cursor bound to the authenticated realtime
/// generation that observed it. A later control frame which omits
/// `latest_cursor` must not erase a usable boundary from the same replay, while
/// a different synchronization generation cannot consume it until authenticated
/// startup has re-established ownership through that account's checkpoint.
struct MainRealtimeReplayResetRegistry: Sendable {
    private var boundaries:
        [AccountID: MainRealtimeReplayResetBoundary] = [:]

    mutating func observe(
        accountID: AccountID,
        cursor: Int64?,
        synchronizationAttempt: NexusSessionSynchronizationAttempt
    ) -> MainRealtimeReplayResetBoundary? {
        if let cursor {
            // A non-nil cursor comes from a concrete server reset control.
            // Even an equal cursor can describe a newer replay generation, so
            // give every such control a distinct identity. Only an omitted
            // cursor is allowed to reuse the current boundary.
            let boundary = MainRealtimeReplayResetBoundary(
                id: UUID(),
                accountID: accountID,
                cursor: cursor,
                synchronizationAttempt: synchronizationAttempt
            )
            boundaries[accountID] = boundary
            return boundary
        }
        guard let current = boundaries[accountID],
              current.synchronizationAttempt == synchronizationAttempt
        else { return nil }
        return current
    }

    mutating func rebindBoundary(
        accountID: AccountID,
        to synchronizationAttempt: NexusSessionSynchronizationAttempt
    ) {
        guard var current = boundaries[accountID] else { return }
        current.synchronizationAttempt = synchronizationAttempt
        boundaries[accountID] = current
    }

    func boundary(
        accountID: AccountID,
        synchronizationAttempt: NexusSessionSynchronizationAttempt
    ) -> MainRealtimeReplayResetBoundary? {
        guard let current = boundaries[accountID],
              current.synchronizationAttempt == synchronizationAttempt
        else { return nil }
        return current
    }

    func contains(accountID: AccountID) -> Bool {
        boundaries[accountID] != nil
    }

    @discardableResult
    mutating func consume(
        accountID: AccountID,
        boundaryID: UUID
    ) -> MainRealtimeReplayResetBoundary? {
        guard let current = boundaries[accountID],
              current.id == boundaryID
        else { return nil }
        boundaries[accountID] = nil
        return current
    }

    mutating func remove(accountID: AccountID) {
        boundaries[accountID] = nil
    }

    mutating func removeAll() {
        boundaries.removeAll()
    }
}

/// Serializes side effects which cannot carry an application-level attempt
/// token themselves. A newer attempt invalidates its predecessor immediately,
/// then waits for the predecessor's in-flight side effect to finish before
/// applying the newest desired state.
@MainActor
final class NexusSessionSynchronizationLane {
    private var tail = Task<Void, Never> {}

    func run(
        _ operation: @escaping @MainActor @Sendable () async -> Void
    ) async {
        let predecessor = tail
        let current = Task { @MainActor in
            await predecessor.value
            await operation()
        }
        tail = current
        await current.value
    }
}

@MainActor
@Observable
public final class NexusAppCoordinator {
    public let authStore: AuthStore
    public let database: NexusDatabase
    public let rollout: NexusNativeRollout
    public private(set) var isPrepared = false
    public private(set) var isPrivacyCleanupBlocked = false
    /// `purgeAllAccounts` installs a process-lifetime database tombstone. A
    /// successful emergency purge therefore remains fail-closed until a fresh
    /// process opens a new database generation.
    public private(set) var requiresProcessRestartAfterEmergencyPurge = false
    public private(set) var startupWarning: String?
    public private(set) var e2eeCoreStatus: NexusE2EECoreStatus = .checking
    public private(set) var profileAppearance: ProfileAppearance = .dark
    public private(set) var profileLanguage: ProfileLanguage = .russian
    public private(set) var pendingAppRoute: PendingNexusAppRoute?
    public private(set) var mandatoryUpdateRequirement:
        MandatoryUpdateRequirement?
    /// Synchronous, fail-closed UI/session boundary installed before logout
    /// awaits push, realtime, call, or credential cleanup.
    public private(set) var isTerminatingSession = false
    private var sessionTerminationID: UUID?

    private let vault: KeychainCredentialVault
    private let client: any NexusHTTPClient
    private let environment: AppEnvironment
    private let specialMediaSnapshots:
        PersistentSpecialMediaSnapshotRepository
    private let mandatoryUpdateRelay: MandatoryUpdateRelay
    private let e2eeStateStore: E2EELocalStateStore
    private let accountDeletionCleanupJournal: AccountDeletionCleanupJournal
    private let accountDeletionEndpoints: AccountDeletionEndpointConfiguration?
    private let pushRegistration: PushTokenRegistrationCoordinator
    private let outgoingCallTargetResolver: LiveOutgoingCallTargetResolver
    private let personalChatService: LivePersonalChatService
    private var routeReplayGuard = NexusRouteReplayGuard()
    private var chatListStores: [AccountID: ChatListStore] = [:]
    private var messagingStores: [ConversationKey: MessagingStore] = [:]
    @ObservationIgnored
    private var messagingStoreAccess: [ConversationKey: UInt64] = [:]
    @ObservationIgnored
    private var messagingStoreAccessCounter: UInt64 = 0
    private static let maximumRetainedMessagingStores = 12
    /// A conversation key alone is not a safe reuse key: chat kind and role
    /// are server-authoritative mutable policy inputs. Keep the exact context
    /// that produced each store so an eligible -> secret/read-only transition
    /// cannot retain plaintext send capabilities in an already-open chat.
    private var messagingStoreContexts:
        [ConversationKey: MessagingContext] = [:]
    private var attachmentUploadLimitProviders:
        [AccountID: ProfileEntitlementAttachmentUploadLimitProvider] = [:]
    private var accountDeletionStores: [AccountID: AccountDeletionStore] = [:]
    private var callHistoryStores: [AccountID: CallHistoryStore] = [:]
    private var communityStores: [CommunityStoreKey: NexusCommunitiesStore] = [:]
    private var profileStores: [AccountID: ProfileStore] = [:]
    private var notificationSettingsStores:
        [AccountID: NotificationSettingsStore] = [:]
    private var storyStores: [AccountID: NexusStoriesStore] = [:]
    #if DEBUG
    private let developmentPreviewMessagePersistence =
        DevelopmentPreviewMessagePersistence()
    #endif
    private var startupWarningState = NexusStartupWarningState()
    private var didPresentMainRealtimeRecoveryNotice = false
    private var realtimeRefreshTasks:
        [MainRealtimeRefreshKey: Task<Void, Never>] = [:]
    private var realtimeRefreshGenerations:
        [MainRealtimeRefreshKey: UUID] = [:]
    private var replayResetRegistry = MainRealtimeReplayResetRegistry()
    private var startupTask: Task<Void, Never>?
    private var e2eeHealthTask: Task<Void, Never>?
    @ObservationIgnored
    private var sessionSynchronizationState =
        NexusSessionSynchronizationState()
    @ObservationIgnored
    private let callSessionSynchronizationLane =
        NexusSessionSynchronizationLane()
    @ObservationIgnored
    private let mainRealtimeSynchronizationLane =
        NexusSessionSynchronizationLane()
    /// Exposed read-only so the SwiftUI shell can isolate simulator preview
    /// state (navigation/app-lock) from a previously installed production app.
    /// Release builds never turn this flag on.
    public private(set) var isDevelopmentPreview = false
    #if os(iOS)
    private let callRuntime: NexusCallRuntime?
    private let callRuntimeInitializationFailed: Bool
    private var callRuntimeAccountID: AccountID?
    private var callRuntimeTargetAccountID: AccountID?
    private let mainRealtime: MainCallRealtimeMonitor
    private var mainRealtimeAccountID: AccountID?
    private var mainRealtimeSynchronizationAttempt:
        NexusSessionSynchronizationAttempt?
    #endif

    init(
        authStore: AuthStore,
        database: NexusDatabase,
        vault: KeychainCredentialVault,
        client: any NexusHTTPClient,
        environment: AppEnvironment,
        e2eeStateStore: E2EELocalStateStore,
        accountDeletionCleanupJournal: AccountDeletionCleanupJournal,
        accountDeletionEndpoints: AccountDeletionEndpointConfiguration?,
        sessionInvalidationRelay: AuthSessionInvalidationRelay,
        mandatoryUpdateRelay: MandatoryUpdateRelay,
        rollout: NexusNativeRollout
    ) {
        self.authStore = authStore
        self.database = database
        self.vault = vault
        self.client = client
        self.environment = environment
        specialMediaSnapshots = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        self.mandatoryUpdateRelay = mandatoryUpdateRelay
        self.e2eeStateStore = e2eeStateStore
        self.accountDeletionCleanupJournal = accountDeletionCleanupJournal
        self.accountDeletionEndpoints = accountDeletionEndpoints
        self.rollout = rollout
        pushRegistration = PushTokenRegistrationCoordinator(
            remote: LivePushTokenRemoteAPI(client: client, vault: vault),
            deviceName: NexusPushInstallIdentity.deviceName()
        )
        outgoingCallTargetResolver = LiveOutgoingCallTargetResolver(
            client: client
        )
        personalChatService = LivePersonalChatService(
            client: client,
            mediaBaseURL: environment.restBaseURL
                .deletingLastPathComponent()
        )
        #if os(iOS)
        mainRealtime = MainCallRealtimeMonitor(
            accessTokenProvider: { sessionID in
                do {
                    guard let credential = try await vault.activeCredential(),
                          credential.accountID.rawValue == sessionID
                    else { return nil }
                    return try CallSensitiveString(
                        credential.tokenPair.accessToken
                    )
                } catch {
                    return nil
                }
            },
            mandatoryUpdateRelay: mandatoryUpdateRelay
        )
        if rollout.nativeCalls {
            do {
                callRuntime = try NexusCallRuntime(
                    client: client,
                    vault: vault,
                    callSignalingURL: environment.callSignalingURL,
                    mandatoryUpdateRelay: mandatoryUpdateRelay
                )
                callRuntimeInitializationFailed = false
            } catch {
                callRuntime = nil
                callRuntimeInitializationFailed = true
            }
        } else {
            callRuntime = nil
            callRuntimeInitializationFailed = false
        }
        #endif
        sessionInvalidationRelay.setHandler { [weak self] invalidation in
            await self?.handleSessionInvalidation(invalidation)
        }
        mandatoryUpdateRelay.setHandler { [weak self] requirement in
            await self?.handleMandatoryUpdate(requirement)
        }
    }

    public func start() {
        if let requirement = mandatoryUpdateRelay.requirement {
            beginMandatoryUpdate(requirement)
            return
        }
        guard !requiresProcessRestartAfterEmergencyPurge else {
            blockPrivacyCleanup(
                "Локальные данные безопасно очищены. Полностью закройте и снова откройте приложение, чтобы продолжить."
            )
            return
        }
        guard startupTask == nil else { return }
        #if DEBUG
        if isDevelopmentPreview {
            isPrepared = true
            verifyNativeE2EECore()
            return
        }
        #endif
        startupTask = Task { [weak self, vault, authStore] in
            do {
                _ = try await vault.migrateLegacyFlutterValuesIfNeeded()
            } catch {
                // A migration failure must not destroy legacy credentials.
                // Authentication can still continue as a clean native login.
                self?.presentStartupWarning(
                    "Не удалось импортировать прежнюю сессию. Войдите снова.",
                    source: .credentialMigration
                )
            }
            guard !Task.isCancelled else { return }
            let resumedConfirmedDeletion = await self?
                .resumePendingDeletionCleanup() ?? false
            guard !Task.isCancelled else { return }
            guard self?.isPrivacyCleanupBlocked != true else {
                self?.startupTask = nil
                return
            }
            self?.isPrepared = true
            if !resumedConfirmedDeletion {
                authStore.start()
            }
            self?.verifyNativeE2EECore()
            #if os(iOS)
            self?.callRuntime?.startPushKit()
            #endif
            self?.startupTask = nil
        }
    }

    public func retryPrivacyCleanup() {
        guard isPrivacyCleanupBlocked else { return }
        guard !requiresProcessRestartAfterEmergencyPurge else {
            blockPrivacyCleanup(
                "Локальные данные безопасно очищены. Полностью закройте и снова откройте приложение, чтобы продолжить."
            )
            return
        }
        startupTask?.cancel()
        startupTask = nil
        isPrivacyCleanupBlocked = false
        dismissStartupWarning()
        start()
    }

    public func cancel() {
        sessionSynchronizationState.invalidateAll()
        let notificationCancellation =
            beginSessionSynchronization(.notification)
        startupTask?.cancel()
        startupTask = nil
        e2eeHealthTask?.cancel()
        e2eeHealthTask = nil
        authStore.cancel()
        for store in chatListStores.values { store.cancel() }
        for store in messagingStores.values { store.cancelAllTasks() }
        for store in accountDeletionStores.values { store.cancel() }
        for store in callHistoryStores.values { store.cancel() }
        for store in communityStores.values { store.cancel() }
        for store in profileStores.values { store.cancel() }
        for store in notificationSettingsStores.values { store.cancel() }
        storyStores.removeAll()
        for task in realtimeRefreshTasks.values { task.cancel() }
        realtimeRefreshTasks.removeAll()
        realtimeRefreshGenerations.removeAll()
        replayResetRegistry.removeAll()
        let pushRegistration = pushRegistration
        Task {
            await pushRegistration.cancel(
                synchronizationSequence: notificationCancellation.generation
            )
        }
        #if os(iOS)
        let runtime = callRuntime
        let realtime = mainRealtime
        mainRealtimeSynchronizationAttempt = nil
        Task {
            await realtime.stop()
            await runtime?.stopAuthenticatedSession(unregisterToken: false)
        }
        #endif
    }

    public func dismissStartupWarning() {
        startupWarningState.dismiss()
        startupWarning = startupWarningState.message
    }

    var startupWarningIsRealtimeRecovery: Bool {
        startupWarningState.source == .mainRealtime
    }

    private func presentStartupWarning(
        _ message: String,
        source: NexusStartupWarningSource,
        onlyWhenEmpty: Bool = false
    ) {
        startupWarningState.present(
            message,
            source: source,
            onlyWhenEmpty: onlyWhenEmpty
        )
        startupWarning = startupWarningState.message
    }

    private func recoverStartupWarning(
        from source: NexusStartupWarningSource
    ) {
        startupWarningState.recover(source)
        startupWarning = startupWarningState.message
    }

    private func beginSessionSynchronization(
        _ channel: NexusSessionSynchronizationChannel
    ) -> NexusSessionSynchronizationAttempt {
        sessionSynchronizationState.begin(channel, route: authStore.route)
    }

    private func isCurrentSessionSynchronization(
        _ attempt: NexusSessionSynchronizationAttempt
    ) -> Bool {
        mandatoryUpdateRequirement == nil
            && !isTerminatingSession
            && sessionSynchronizationState.isCurrent(
                attempt,
                route: authStore.route
            )
    }

    private func presentMainRealtimeRecoveryNotice() {
        guard !didPresentMainRealtimeRecoveryNotice else { return }
        didPresentMainRealtimeRecoveryNotice = true
        presentStartupWarning(
            "Мгновенные обновления подключаются. Чаты продолжают работать.",
            source: .mainRealtime,
            onlyWhenEmpty: true
        )
    }

    #if DEBUG
    public func activateDevelopmentPreview() {
        isDevelopmentPreview = true
        authStore.activateDevelopmentPreview(
            profile: UserProfile(
                userID: UserID("nexus-preview-user"),
                email: "hello@nexus.local",
                username: "nexus",
                displayName: "Nexus Preview",
                avatarURL: nil
            )
        )
    }
    #endif

    public func chatListStore(for userID: UserID) -> ChatListStore {
        let accountID = AccountID(userID.rawValue)
        if let existing = chatListStores[accountID] { return existing }
        let scopedClient = AccountScopedHTTPClient(
            base: client,
            accountID: accountID
        )
        let mediaBaseURL = environment.restBaseURL
            .deletingLastPathComponent()
        let remote: any ChatListRemoteSource
        let globalSearch: (any GlobalSearchRemoteSource)?
        let globalUserSearch: (any GlobalUserSearchRemoteSource)?
        let chatManagement: ChatManagementStore?
        #if DEBUG
        if isDevelopmentPreview {
            remote = DevelopmentPreviewChatSource()
            // Preview data must never masquerade as production search output.
            globalSearch = nil
            globalUserSearch = nil
            chatManagement = nil
        } else {
            remote = HTTPChatListRemoteSource(
                client: scopedClient,
                mediaBaseURL: mediaBaseURL
            )
            globalSearch = LiveGlobalSearchRemoteSource(
                client: scopedClient,
                mediaBaseURL: mediaBaseURL
            )
            globalUserSearch = LiveGlobalUserSearchRemoteSource(
                client: scopedClient,
                mediaBaseURL: mediaBaseURL
            )
            chatManagement = ChatManagementStore(
                accountID: accountID,
                remote: LiveChatManagementRemoteSource(
                    client: scopedClient,
                    mediaBaseURL: mediaBaseURL
                ),
                cache: database
            )
        }
        #else
        remote = HTTPChatListRemoteSource(
            client: scopedClient,
            mediaBaseURL: mediaBaseURL
        )
        globalSearch = LiveGlobalSearchRemoteSource(
            client: scopedClient,
            mediaBaseURL: mediaBaseURL
        )
        globalUserSearch = LiveGlobalUserSearchRemoteSource(
            client: scopedClient,
            mediaBaseURL: mediaBaseURL
        )
        chatManagement = ChatManagementStore(
            accountID: accountID,
            remote: LiveChatManagementRemoteSource(
                client: scopedClient,
                mediaBaseURL: mediaBaseURL
            ),
            cache: database
        )
        #endif
        let repository = OfflineFirstChatListRepository(
            cache: database,
            remote: remote
        )
        let store = ChatListStore(
            accountID: accountID,
            repository: repository,
            globalSearch: globalSearch,
            globalUserSearch: globalUserSearch,
            managementStore: chatManagement
        )
        chatListStores[accountID] = store
        resumePendingRealtimeReconciliation(accountID: accountID)
        return store
    }

    public func messagingStore(
        for userID: UserID,
        chat: ChatSummary
    ) -> MessagingStore {
        let accountID = AccountID(userID.rawValue)
        let chatID = chat.chatID
        let key = ConversationKey(accountID: accountID, chatID: chatID)
        let context = MessagingContext(
            accountID: accountID,
            chatID: chatID,
            currentUserID: userID,
            chatKind: chat.kind,
            role: chat.role
        )
        if let existing = messagingStores[key],
           messagingStoreContexts[key] == context
        {
            touchMessagingStore(key)
            evictInactiveMessagingStores(excluding: key)
            return existing
        }
        if let stale = messagingStores.removeValue(forKey: key) {
            // A destination can retain this exact reference after the
            // server-authoritative kind/role changes. Cancellation is
            // reversible from that caller's point of view; revocation is not.
            stale.revoke()
            messagingStoreContexts.removeValue(forKey: key)
            messagingStoreAccess.removeValue(forKey: key)
        }
        let scopedClient = AccountScopedHTTPClient(
            base: client,
            accountID: accountID
        )
        let mediaBaseURL = environment.restBaseURL
            .deletingLastPathComponent()
        let ordinaryMediaResolver: (any OrdinaryMediaResourceResolving)?
        #if DEBUG
        if isDevelopmentPreview {
            ordinaryMediaResolver = nil
        } else {
            ordinaryMediaResolver = OrdinaryMediaResourceService(
                client: scopedClient,
                mediaBaseURL: mediaBaseURL
            )
        }
        #else
        ordinaryMediaResolver = OrdinaryMediaResourceService(
            client: scopedClient,
            mediaBaseURL: mediaBaseURL
        )
        #endif
        let attachmentUploadLimitProvider:
            any MessagingAttachmentUploadLimitProviding
        #if DEBUG
        if isDevelopmentPreview {
            attachmentUploadLimitProvider =
                FixedMessagingAttachmentUploadLimitProvider(
                    MessagingAttachmentLimits.maximumUploadBytes
                )
        } else {
            attachmentUploadLimitProvider = productionAttachmentLimitProvider(
                for: accountID,
                client: scopedClient
            )
        }
        #else
        attachmentUploadLimitProvider = productionAttachmentLimitProvider(
            for: accountID,
            client: scopedClient
        )
        #endif
        let remote: any MessagingRemoteAPIProtocol
        let specialMediaAPI: (any SpecialMediaRemoteAPI)?
        let messageCache: any MessageCache
        let draftStore: any ComposerDraftStore
        #if DEBUG
        if isDevelopmentPreview {
            remote = DevelopmentPreviewMessagingAPI()
            specialMediaAPI = nil
            messageCache = developmentPreviewMessagePersistence
            draftStore = developmentPreviewMessagePersistence
        } else {
            remote = LiveMessagingRemoteAPI(
                client: scopedClient,
                mediaBaseURL: mediaBaseURL,
                ordinaryMediaResolver: ordinaryMediaResolver,
                attachmentUploadLimitProvider: attachmentUploadLimitProvider
            )
            specialMediaAPI = LiveSpecialMediaRemoteAPI(
                client: scopedClient,
                mediaBaseURL: mediaBaseURL
            )
            messageCache = database
            draftStore = database
        }
        #else
        remote = LiveMessagingRemoteAPI(
            client: scopedClient,
            mediaBaseURL: mediaBaseURL,
            ordinaryMediaResolver: ordinaryMediaResolver,
            attachmentUploadLimitProvider: attachmentUploadLimitProvider
        )
        specialMediaAPI = LiveSpecialMediaRemoteAPI(
            client: scopedClient,
            mediaBaseURL: mediaBaseURL
        )
        messageCache = database
        draftStore = database
        #endif
        let repository = MessagingRepository(
            context: context,
            remote: remote,
            cache: messageCache,
            drafts: draftStore,
            attachmentUploadLimitProvider: attachmentUploadLimitProvider,
            specialMediaRemote: specialMediaAPI
        )
        let senderDirectory: (any MessageSenderDirectory)?
        if chat.kind == .group {
            let communitiesAPI: any NexusCommunitiesAPI
            #if DEBUG
            if isDevelopmentPreview {
                communitiesAPI = DevelopmentPreviewCommunitiesAPI(
                    currentUserID: userID.rawValue
                )
            } else {
                communitiesAPI = LiveNexusCommunitiesAPI(
                    client: scopedClient,
                    mediaBaseURL: environment.restBaseURL
                        .deletingLastPathComponent()
                )
            }
            #else
            communitiesAPI = LiveNexusCommunitiesAPI(
                client: scopedClient,
                mediaBaseURL: environment.restBaseURL
                    .deletingLastPathComponent()
            )
            #endif
            senderDirectory = CommunityMessageSenderDirectoryAdapter(
                api: communitiesAPI,
                communityID: chatID.rawValue
            )
        } else {
            // Channel author identity and direct-chat counterpart identity use
            // different backend semantics. Keep them fail-closed until their
            // explicit contracts are verified instead of projecting members.
            senderDirectory = nil
        }
        let specialMediaConversation = SpecialMediaConversationContext(
            messaging: context,
            isEndToEndEncrypted: chat.kind == .secret
        )
        if specialMediaAPI != nil,
           !specialMediaConversation.allowsPlainSpecialMedia
        {
            let database = database
            Task {
                try? await database.invalidateSpecialMediaContext(
                    accountID: accountID,
                    chatID: chatID
                )
            }
        }
        let store = MessagingStore(
            repository: repository,
            senderDirectory: senderDirectory,
            specialMedia: specialMediaAPI.map {
                SpecialMediaStore(
                    conversation: specialMediaConversation,
                    api: $0,
                    snapshotRepository: specialMediaSnapshots,
                    mediaResolver: ordinaryMediaResolver
                )
            },
            sendPolicy: context.sendPolicy,
            presentationActivationHandler: { [weak self] in
                self?.resumePendingRealtimeReconciliation(
                    accountID: accountID
                )
            }
        )
        messagingStores[key] = store
        messagingStoreContexts[key] = context
        touchMessagingStore(key)
        evictInactiveMessagingStores(excluding: key)
        resumePendingRealtimeReconciliation(accountID: accountID)
        return store
    }

    private func touchMessagingStore(_ key: ConversationKey) {
        messagingStoreAccessCounter &+= 1
        messagingStoreAccess[key] = messagingStoreAccessCounter
    }

    private func evictInactiveMessagingStores(
        excluding protectedKey: ConversationKey
    ) {
        while messagingStores.count > Self.maximumRetainedMessagingStores {
            let candidate = messagingStores.keys
                .filter { key in
                    key != protectedKey
                        && messagingStores[key]?.canEvictFromPresentationCache
                            == true
                }
                .min { lhs, rhs in
                    messagingStoreAccess[lhs, default: 0]
                        < messagingStoreAccess[rhs, default: 0]
                }
            guard let candidate,
                  let evicted = messagingStores.removeValue(
                      forKey: candidate
                  )
            else { break }
            evicted.cancelAllTasks()
            messagingStoreContexts.removeValue(forKey: candidate)
            messagingStoreAccess.removeValue(forKey: candidate)
        }
    }

    /// Revokes a conversation that disappeared from an authoritative complete
    /// chat-list snapshot. Removing it from the coordinator cache is not enough:
    /// a mounted destination can retain the old reference.
    public func revokeMessagingStore(
        for userID: UserID,
        chatID: ChatID
    ) {
        let accountID = AccountID(userID.rawValue)
        let key = ConversationKey(accountID: accountID, chatID: chatID)
        messagingStores.removeValue(forKey: key)?.revoke()
        messagingStoreContexts.removeValue(forKey: key)
        messagingStoreAccess.removeValue(forKey: key)
        let database = database
        Task {
            try? await database.invalidateSpecialMediaContext(
                accountID: accountID,
                chatID: chatID
            )
        }
    }

    private func productionAttachmentLimitProvider(
        for accountID: AccountID,
        client: any NexusHTTPClient
    ) -> ProfileEntitlementAttachmentUploadLimitProvider {
        if let existing = attachmentUploadLimitProviders[accountID] {
            return existing
        }
        let profileAPI = LiveProfileRemoteAPI(
            client: client,
            configuration: ProfileAPIConfiguration(
                mediaBaseURL: environment.restBaseURL
                    .deletingLastPathComponent(),
                displayNameMutation: .backendConfirmed
            )
        )
        let created = ProfileEntitlementAttachmentUploadLimitProvider(
            api: profileAPI
        )
        attachmentUploadLimitProviders[accountID] = created
        return created
    }

    public func accountDeletionStore(
        for profile: UserProfile
    ) -> AccountDeletionStore {
        let accountID = AccountID(profile.userID.rawValue)
        if let existing = accountDeletionStores[accountID] { return existing }
        let scopedClient = AccountScopedHTTPClient(
            base: client,
            accountID: accountID
        )
        let api: any AccountDeletionAPI
        if let accountDeletionEndpoints {
            api = LiveAccountDeletionAPI(
                client: scopedClient,
                endpoints: accountDeletionEndpoints
            )
        } else {
            api = UnavailableAccountDeletionAPI()
        }
        let store = AccountDeletionStore(api: api) { [weak self] receipt in
            self?.scheduleConfirmedDeletion(
                profile: profile,
                receipt: receipt
            )
        }
        accountDeletionStores[accountID] = store
        return store
    }

    public func callHistoryStore(for userID: UserID) -> CallHistoryStore {
        let accountID = AccountID(userID.rawValue)
        if let existing = callHistoryStores[accountID] { return existing }
        let service: any CallHistoryServing
        #if DEBUG
        if isDevelopmentPreview {
            // Deterministic visual fixtures never contact production and
            // intentionally exercise the real empty-history presentation.
            service = DevelopmentPreviewCallHistoryService()
        } else {
            let scopedClient = AccountScopedHTTPClient(
                base: client,
                accountID: accountID
            )
            service = LiveCallHistoryService(
                client: scopedClient,
                mediaBaseURL: environment.restBaseURL
                    .deletingLastPathComponent()
            )
        }
        #else
        let scopedClient = AccountScopedHTTPClient(
            base: client,
            accountID: accountID
        )
        service = LiveCallHistoryService(
            client: scopedClient,
            mediaBaseURL: environment.restBaseURL
                .deletingLastPathComponent()
        )
        #endif
        let store = CallHistoryStore(
            service: service
        )
        callHistoryStores[accountID] = store
        return store
    }

    public func communitiesStore(
        for userID: UserID,
        section: CommunitiesSection
    ) -> NexusCommunitiesStore {
        let accountID = AccountID(userID.rawValue)
        let key = CommunityStoreKey(
            accountID: accountID,
            section: section
        )
        if let existing = communityStores[key] { return existing }
        let scopedClient = AccountScopedHTTPClient(
            base: client,
            accountID: accountID
        )
        let api: any NexusCommunitiesAPI
        #if DEBUG
        if isDevelopmentPreview {
            api = DevelopmentPreviewCommunitiesAPI(
                currentUserID: userID.rawValue
            )
        } else {
            api = LiveNexusCommunitiesAPI(
                client: scopedClient,
                mediaBaseURL: environment.restBaseURL
                    .deletingLastPathComponent()
            )
        }
        #else
        api = LiveNexusCommunitiesAPI(
            client: scopedClient,
            mediaBaseURL: environment.restBaseURL
                .deletingLastPathComponent()
        )
        #endif
        let store = NexusCommunitiesStore(
            currentUserID: userID.rawValue,
            api: api,
            selectedSection: section
        )
        communityStores[key] = store
        resumePendingRealtimeReconciliation(accountID: accountID)
        return store
    }

    public func profileStore(for userID: UserID) -> ProfileStore {
        let accountID = AccountID(userID.rawValue)
        if let existing = profileStores[accountID] { return existing }
        let scopedClient = AccountScopedHTTPClient(
            base: client,
            accountID: accountID
        )
        let api = LiveProfileRemoteAPI(
            client: scopedClient,
            configuration: ProfileAPIConfiguration(
                mediaBaseURL: environment.restBaseURL
                    .deletingLastPathComponent(),
                displayNameMutation: .backendConfirmed
            )
        )
        #if os(iOS)
        let deviceName = UIDevice.current.name
        #else
        let deviceName = Host.current().localizedName ?? "Apple Device"
        #endif
        let store = ProfileStore(
            api: api,
            preferences: UserDefaultsProfilePreferences(),
            dataManager: ProfileDataOwnershipManager(database: database),
            currentDeviceName: deviceName,
            accountID: userID,
            onAppearanceChanged: { [weak self] appearance in
                self?.profileAppearance = appearance
            },
            onLanguageChanged: { [weak self] language in
                self?.profileLanguage = language
            }
        )
        #if DEBUG
        if isDevelopmentPreview {
            store.activateDevelopmentPreview(
                profile: UserProfile(
                    userID: userID,
                    email: "hello@nexus.local",
                    username: "nexus",
                    displayName: "Nexus Preview",
                    isOnline: true,
                    bio: "Безопасное общение без лишнего шума",
                    status: "Доступен"
                )
            )
        }
        #endif
        profileStores[accountID] = store
        resumePendingRealtimeReconciliation(accountID: accountID)
        return store
    }

    public func notificationSettingsStore(
        for userID: UserID
    ) -> NotificationSettingsStore {
        let accountID = AccountID(userID.rawValue)
        if let existing = notificationSettingsStores[accountID] {
            return existing
        }
        let scopedClient = AccountScopedHTTPClient(
            base: client,
            accountID: accountID
        )
        let store = NotificationSettingsStore(
            repository: NotificationSettingsRepository(
                accountID: accountID,
                remote: LiveNotificationSettingsRemoteAPI(
                    client: scopedClient
                ),
                cache: UserDefaultsNotificationSettingsCache()
            )
        )
        notificationSettingsStores[accountID] = store
        resumePendingRealtimeReconciliation(accountID: accountID)
        return store
    }

    public func storiesStore(for userID: UserID) -> NexusStoriesStore {
        let accountID = AccountID(userID.rawValue)
        if let existing = storyStores[accountID] { return existing }
        let api: any NexusStoriesAPI
        #if DEBUG
        if isDevelopmentPreview {
            api = DevelopmentPreviewStoriesAPI(
                currentUserID: userID.rawValue
            )
        } else {
            let scopedClient = AccountScopedHTTPClient(
                base: client,
                accountID: accountID
            )
            api = LiveNexusStoriesAPI(
                client: scopedClient,
                mediaBaseURL: environment.restBaseURL
            )
        }
        #else
        let scopedClient = AccountScopedHTTPClient(
            base: client,
            accountID: accountID
        )
        api = LiveNexusStoriesAPI(
            client: scopedClient,
            mediaBaseURL: environment.restBaseURL
        )
        #endif
        let storyRoute = rollout.route(for: .nativeStoriesV1)
        let store = NexusStoriesStore(
            currentUserID: userID.rawValue,
            api: api,
            publishingCapabilities: StoryPublishingCapabilities(
                allowsTextStories:
                    storyRoute == .native || storyRoute == .canary
            )
        )
        storyStores[accountID] = store
        resumePendingRealtimeReconciliation(accountID: accountID)
        return store
    }

    public var isAccountDeletionContractConfigured: Bool {
        accountDeletionEndpoints != nil
    }

    public var callsEnabled: Bool {
        #if os(iOS)
        rollout.nativeCalls && callRuntime != nil
        #else
        false
        #endif
    }
    public var settingsEnabled: Bool { rollout.nativeSettings }

    #if os(iOS)
    public var activeCallPresentation: NexusCallPresentationModel? {
        callRuntime?.presentation
    }

    public var activeCallVideoTracks: NexusCallVideoTrackBridge? {
        callRuntime?.videoTracks
    }
    #endif

    /// Resolves the other participant from the authoritative chat detail
    /// before asking CallKit to start. A chat identifier is never treated as a
    /// user identifier, and unsupported/group/secret conversations fail
    /// closed instead of placing a call to a guessed recipient.
    public func startCall(
        in chat: ChatSummary,
        currentUserID: UserID,
        video: Bool
    ) async throws {
        #if os(iOS)
        guard rollout.nativeCalls, let callRuntime else {
            throw NexusOutgoingCallError.unavailable
        }
        do {
            let target = try await outgoingCallTargetResolver.resolve(
                chatID: chat.chatID.rawValue,
                currentUserID: currentUserID.rawValue,
                accountID: AccountID(currentUserID.rawValue)
            )
            _ = try await callRuntime.startOutgoing(
                peerID: target.peerID,
                peerLabel: target.displayName,
                chatID: target.chatID,
                video: video
            )
        } catch let error as NexusCallRuntimeError {
            throw error
        } catch {
            throw NexusOutgoingCallError.unsupportedConversation
        }
        #else
        _ = chat
        _ = currentUserID
        _ = video
        throw NexusOutgoingCallError.unavailable
        #endif
    }

    /// Resolves the exact other participant for conversation-level profile
    /// navigation. The chat detail remains authoritative: a chat id is never
    /// reused as a user id and non-personal conversations fail closed.
    public func conversationPeerID(
        in chat: ChatSummary,
        currentUserID: UserID
    ) async throws -> String {
        let target = try await outgoingCallTargetResolver.resolve(
            chatID: chat.chatID.rawValue,
            currentUserID: currentUserID.rawValue,
            accountID: AccountID(currentUserID.rawValue)
        )
        return target.peerID.rawValue
    }

    /// A history row already carries the server-authored peer identifier, so
    /// redial does not reuse a stale call_id and does not invent a chat id.
    public func repeatCall(
        _ record: CallHistoryRecord,
        video: Bool
    ) async throws {
        #if os(iOS)
        guard rollout.nativeCalls, let callRuntime else {
            throw NexusOutgoingCallError.unavailable
        }
        _ = try await callRuntime.startOutgoing(
            peerID: record.peerID,
            peerLabel: record.peerName,
            video: video
        )
        #else
        _ = record
        _ = video
        throw NexusOutgoingCallError.unavailable
        #endif
    }

    /// Contacts are already server-authored user records, so this path may use
    /// their exact user id directly while still rejecting malformed/self calls
    /// inside the Call runtime.
    public func startCall(
        withPeerID peerID: String,
        peerLabel: String? = nil,
        video: Bool
    ) async throws {
        #if os(iOS)
        guard rollout.nativeCalls, let callRuntime else {
            throw NexusOutgoingCallError.unavailable
        }
        _ = try await callRuntime.startOutgoing(
            peerID: peerID,
            peerLabel: peerLabel,
            video: video
        )
        #else
        _ = peerID
        _ = peerLabel
        _ = video
        throw NexusOutgoingCallError.unavailable
        #endif
    }

    /// Opens the exact server-created personal chat for a contact. Conflict
    /// responses are resolved through `/chats/by-user/{id}` by the service;
    /// navigation never uses a locally invented ChatSummary.
    public func personalChat(
        withPeerID peerID: String,
        currentUserID: UserID
    ) async throws -> ChatSummary {
        let accountID = AccountID(currentUserID.rawValue)
        let chat = try await personalChatService.findOrCreate(
            peerID: peerID,
            accountID: accountID
        )
        let store = chatListStore(for: currentUserID)
        if store.scope != .inbox {
            store.selectScope(.inbox)
        } else {
            store.refresh()
        }
        return chat
    }

    /// Keeps the backend FCM binding scoped to the credential that is actually
    /// active in the vault. A raw APNs token never enters this path.
    public func synchronizeNotificationSession() async {
        // Logout owns notification teardown until its exact continuation
        // completes. Route-driven synchronizers must neither consume a newer
        // push sequence nor reopen authentication while that boundary is set.
        guard !isTerminatingSession else { return }
        let attempt = beginSessionSynchronization(.notification)
        guard mandatoryUpdateRequirement == nil else { return }
        guard isCurrentSessionSynchronization(attempt) else { return }
        switch attempt.route {
        case let .authenticated(profile):
            await pushRegistration.updateActiveAccount(
                AccountID(profile.userID.rawValue),
                synchronizationSequence: attempt.generation
            )
            guard isCurrentSessionSynchronization(attempt) else { return }
        case .bootstrapping, .sessionRecovery:
            // The keychain account is still being restored. Do not tear down a
            // registration based on an indeterminate launch route, but do
            // consume this route generation so an older queued account update
            // cannot arrive after the preservation decision.
            await pushRegistration.preserveActiveAccount(
                synchronizationSequence: attempt.generation
            )
            return
        case .email, .code, .profileSetup:
            await pushRegistration.updateActiveAccount(
                nil,
                synchronizationSequence: attempt.generation
            )
            guard isCurrentSessionSynchronization(attempt) else { return }
        }
    }

    public func receiveFCMRegistrationToken(_ token: String?) {
        guard mandatoryUpdateRequirement == nil,
              !isTerminatingSession,
              !isPrivacyCleanupBlocked
        else { return }
        Task { [pushRegistration] in
            await pushRegistration.updateFCMRegistrationToken(token)
        }
    }

    public func receiveRemoteNotification(
        _ userInfo: [AnyHashable: Any],
        openedBySystemTap: Bool
    ) {
        guard mandatoryUpdateRequirement == nil else { return }
        let payload = NexusPushPayloadParser.parse(userInfo)
        guard let route = NexusNotificationRouteParser.route(
            for: payload,
            openedBySystemTap: openedBySystemTap
        ) else { return }
        Task { [weak self, vault] in
            guard let accountID = try? await vault.activeAccountID() else {
                return
            }
            await MainActor.run {
                self?.enqueue(
                    route,
                    source: .notificationTap,
                    accountID: accountID
                )
            }
        }
    }

    public func receiveDeepLink(_ url: URL) {
        guard mandatoryUpdateRequirement == nil else { return }
        guard let route = NexusDeepLinkParser.parse(url) else { return }
        Task { [weak self, vault] in
            let resolved = try? await vault.activeAccountID()
            await MainActor.run {
                self?.enqueue(
                    route,
                    source: .externalDeepLink,
                    accountID: resolved ?? nil
                )
            }
        }
    }

    /// Returns a route only to its owning account. Public external links may be
    /// opened while signed out and bind to the account the user subsequently
    /// authenticates; notification routes are never unbound.
    public func claimPendingRoute(
        id: UUID,
        for accountID: AccountID
    ) -> NexusAppRoute? {
        guard let pendingAppRoute, pendingAppRoute.id == id else { return nil }
        if let owner = pendingAppRoute.accountID, owner != accountID {
            self.pendingAppRoute = nil
            return nil
        }
        if pendingAppRoute.accountID == nil,
           pendingAppRoute.source != .externalDeepLink
        {
            self.pendingAppRoute = nil
            return nil
        }
        return pendingAppRoute.route
    }

    public func completePendingRoute(id: UUID) {
        guard pendingAppRoute?.id == id else { return }
        pendingAppRoute = nil
    }

    public func synchronizeCallSession() async {
        let attempt = beginSessionSynchronization(.call)
        guard mandatoryUpdateRequirement == nil else { return }
        #if DEBUG
        guard !isDevelopmentPreview else { return }
        #endif
        #if os(iOS)
        guard rollout.nativeCalls else { return }
        await callSessionSynchronizationLane.run { [weak self] in
            guard let self,
                  self.isCurrentSessionSynchronization(attempt)
            else { return }
            await self.performCallSessionSynchronization(attempt)
        }
        #else
        _ = attempt
        #endif
    }

    #if os(iOS)
    private func performCallSessionSynchronization(
        _ attempt: NexusSessionSynchronizationAttempt
    ) async {
        guard isCurrentSessionSynchronization(attempt) else { return }
        guard let callRuntime else {
            if callRuntimeInitializationFailed,
               isCurrentSessionSynchronization(attempt)
            {
                presentStartupWarning(
                    "Модуль звонков не прошёл локальную инициализацию и безопасно отключён. Чаты продолжают обновляться.",
                    source: .callInitialization,
                    onlyWhenEmpty: true
                )
            }
            return
        }

        switch attempt.route {
        case .bootstrapping, .sessionRecovery:
            // Preserve the runtime's unknown cold-launch gate while the vault
            // restores a stored account. PushKit may deliver before the remote
            // profile request finishes; treating this as logout drops calls.
            return
        case let .authenticated(profile):
            let accountID = AccountID(profile.userID.rawValue)
            if (callRuntimeAccountID != nil
                && callRuntimeAccountID != accountID)
                || (callRuntimeTargetAccountID != nil
                    && callRuntimeTargetAccountID != accountID)
            {
                await callRuntime.stopAuthenticatedSession(
                    unregisterToken: false
                )
                guard isCurrentSessionSynchronization(attempt) else { return }
                callRuntimeAccountID = nil
                callRuntimeTargetAccountID = nil
            }
            guard isCurrentSessionSynchronization(attempt) else { return }
            // Keep the target visible while `start` is suspended. If this
            // attempt becomes stale, the serialized successor will teardown
            // this exact target before it starts another account.
            callRuntimeTargetAccountID = accountID
            do {
                try await callRuntime.startAuthenticatedSession()
                guard isCurrentSessionSynchronization(attempt) else { return }
                callRuntimeAccountID = accountID
                callRuntimeTargetAccountID = nil
                recoverStartupWarning(from: .callSession)
            } catch {
                guard isCurrentSessionSynchronization(attempt) else { return }
                callRuntimeTargetAccountID = nil
                presentStartupWarning(
                    "Не удалось запустить защищённый канал звонков. Звонки временно отключены.",
                    source: .callSession,
                    onlyWhenEmpty: true
                )
                await callRuntime.stopAuthenticatedSession(
                    unregisterToken: false
                )
                guard isCurrentSessionSynchronization(attempt) else { return }
                callRuntimeAccountID = nil
            }
        case .email, .code, .profileSetup:
            await callRuntime.stopAuthenticatedSession(
                unregisterToken: false
            )
            guard isCurrentSessionSynchronization(attempt) else { return }
            callRuntimeAccountID = nil
            callRuntimeTargetAccountID = nil
            recoverStartupWarning(from: .callSession)
        }
    }
    #endif

    /// Owns the ordinary application WebSocket at the authenticated-session
    /// layer. Its content invalidations do not depend on CallKit/WebRTC being
    /// constructible; call terminal events are forwarded when that runtime is
    /// available.
    public func synchronizeRealtimeSession() async {
        let attempt = beginSessionSynchronization(.mainRealtime)
        guard mandatoryUpdateRequirement == nil else { return }
        #if DEBUG
        guard !isDevelopmentPreview else { return }
        #endif
        #if os(iOS)
        guard MainRealtimeSessionPolicy.isEnabled(for: rollout) else { return }
        await mainRealtimeSynchronizationLane.run { [weak self] in
            guard let self,
                  self.isCurrentSessionSynchronization(attempt)
            else { return }
            await self.performRealtimeSessionSynchronization(attempt)
        }
        #else
        _ = attempt
        #endif
    }

    #if os(iOS)
    private func performRealtimeSessionSynchronization(
        _ attempt: NexusSessionSynchronizationAttempt
    ) async {
        guard isCurrentSessionSynchronization(attempt) else { return }
        switch attempt.route {
        case .bootstrapping, .sessionRecovery:
            return
        case let .authenticated(profile):
            let accountID = AccountID(profile.userID.rawValue)
            if mainRealtimeAccountID != accountID {
                await mainRealtime.stop()
                guard isCurrentSessionSynchronization(attempt) else { return }
                mainRealtimeAccountID = nil
                mainRealtimeSynchronizationAttempt = nil
                replayResetRegistry.removeAll()
                didPresentMainRealtimeRecoveryNotice = false
            }
            do {
                let activeCredential = try await vault.activeCredential()
                guard isCurrentSessionSynchronization(attempt) else { return }
                guard let credential = activeCredential,
                      credential.accountID == accountID
                else {
                    await mainRealtime.stop()
                    guard isCurrentSessionSynchronization(attempt) else {
                        return
                    }
                    mainRealtimeAccountID = nil
                    mainRealtimeSynchronizationAttempt = nil
                    replayResetRegistry.remove(accountID: accountID)
                    recoverStartupWarning(from: .mainRealtime)
                    return
                }
                let realtimeCheckpoint = try await database
                    .realtimeCheckpoint(accountID: accountID)
                guard isCurrentSessionSynchronization(attempt) else { return }
                if replayResetRegistry.contains(accountID: accountID) {
                    // The atomic SQLite completion can win immediately before
                    // this checkpoint read while its transport handoff is
                    // queued behind this synchronization lane. Preserve and
                    // rebind that in-flight boundary even when the durable
                    // marker is already empty; `start` is a no-op for an
                    // existing same-account socket and cannot unblock it.
                    replayResetRegistry.rebindBoundary(
                        accountID: accountID,
                        to: attempt
                    )
                }
                mainRealtimeSynchronizationAttempt = attempt
                await mainRealtime.setConnectionStateHandler {
                    [weak self] state in
                    await self?.handleMainRealtimeConnectionState(
                        state,
                        accountID: accountID,
                        synchronizationAttempt: attempt
                    )
                }
                guard isCurrentSessionSynchronization(attempt) else { return }
                await mainRealtime.setContentHintHandler {
                    [weak self] hint in
                    guard let self,
                          await self.isAuthorizedMainRealtimeCallback(
                              attempt,
                              accountID: accountID
                          )
                    else { return }
                    await self.handleRealtimeContentHint(hint)
                }
                guard isCurrentSessionSynchronization(attempt) else { return }
                await mainRealtime.setDurableEventCommitHandler {
                    [weak self] event in
                    guard let self else { throw CancellationError() }
                    return try await self.commitMainRealtimeEvent(
                        event,
                        accountID: accountID,
                        synchronizationAttempt: attempt
                    )
                }
                guard isCurrentSessionSynchronization(attempt) else { return }
                await mainRealtime.setControlHandler {
                    [weak self] control in
                    await self?.handleMainRealtimeControl(
                        control,
                        accountID: accountID,
                        synchronizationAttempt: attempt
                    )
                }
                guard isCurrentSessionSynchronization(attempt) else { return }
                if let callRuntime {
                    await mainRealtime.setCallInboundHandler {
                        [weak self, weak callRuntime] event in
                        guard let self,
                              await self.isAuthorizedMainRealtimeCallback(
                                  attempt,
                                  accountID: accountID
                              )
                        else { return }
                        await callRuntime?.receiveMainRealtimeCallEvent(event)
                    }
                } else {
                    await mainRealtime.setCallInboundHandler { _ in }
                }
                guard isCurrentSessionSynchronization(attempt) else { return }
                mainRealtimeAccountID = accountID
                let metadata = ClientMetadata.current()
                try await mainRealtime.start(
                    baseURL: environment.realtimeURL,
                    build: metadata.build,
                    version: metadata.version,
                    sessionID: accountID.rawValue,
                    accessToken: try CallSensitiveString(
                        credential.tokenPair.accessToken
                    ),
                    cursor: realtimeCheckpoint.appliedCursor
                )
                guard isCurrentSessionSynchronization(attempt) else { return }
                if !realtimeCheckpoint.pendingReconciliationScopes.isEmpty {
                    schedulePendingRealtimeReconciliation(
                        scopes: realtimeCheckpoint
                            .pendingReconciliationScopes,
                        accountID: accountID
                    )
                }
                // A raw URLSession WebSocket open is not protocol readiness.
                // The warning is cleared only by the validated-v2 handshake
                // callback in `handleMainRealtimeConnectionState`.
            } catch {
                guard isCurrentSessionSynchronization(attempt) else { return }
                // `start` has already installed a bounded reconnect loop. Make
                // the degraded initial state visible without disabling chats.
                presentMainRealtimeRecoveryNotice()
            }
        case .email, .code, .profileSetup:
            await mainRealtime.stop()
            guard isCurrentSessionSynchronization(attempt) else { return }
            mainRealtimeAccountID = nil
            mainRealtimeSynchronizationAttempt = nil
            replayResetRegistry.removeAll()
            didPresentMainRealtimeRecoveryNotice = false
            recoverStartupWarning(from: .mainRealtime)
        }
    }
    #endif

    @discardableResult
    private func beginMandatoryUpdate(
        _ requirement: MandatoryUpdateRequirement
    ) -> Bool {
        guard mandatoryUpdateRequirement == nil else { return false }
        mandatoryUpdateRequirement = requirement
        pendingAppRoute = nil
        // Cancels every locally owned retry/outbox/reconciliation task. The
        // shared networking relay independently blocks any late or newly
        // created request before credentials and request bodies are touched.
        cancel()
        return true
    }

    private func handleMandatoryUpdate(
        _ requirement: MandatoryUpdateRequirement
    ) async {
        guard beginMandatoryUpdate(requirement) else { return }
        // Do not let the relay return to the rejected request until every
        // application-owned background retry source has observed cancellation.
        let notificationCancellation =
            beginSessionSynchronization(.notification)
        await pushRegistration.cancel(
            synchronizationSequence: notificationCancellation.generation
        )
        #if os(iOS)
        await mainRealtime.stop()
        await callRuntime?.stopAuthenticatedSession(unregisterToken: false)
        #endif
    }

    #if os(iOS)
    private func isAuthorizedMainRealtimeCallback(
        _ attempt: NexusSessionSynchronizationAttempt,
        accountID: AccountID
    ) -> Bool {
        mandatoryUpdateRequirement == nil
            && !isTerminatingSession
            && mainRealtimeAccountID == accountID
            && sessionSynchronizationState.authorizes(
                attempt,
                route: authStore.route,
                activeAccountID: accountID
            )
    }

    private func handleMainRealtimeConnectionState(
        _ state: MainRealtimeConnectionState,
        accountID: AccountID,
        synchronizationAttempt: NexusSessionSynchronizationAttempt
    ) async {
        guard isAuthorizedMainRealtimeCallback(
            synchronizationAttempt,
            accountID: accountID
        ) else { return }

        switch state {
        case .connected:
            // The monitor emitted this only after a valid protocol-v2
            // `connected` frame and required capability negotiation.
            // Exact-source recovery prevents realtime readiness from clearing
            // a migration, privacy-cleanup, authentication, or call warning.
            recoverStartupWarning(from: .mainRealtime)
        case .recovering:
            presentMainRealtimeRecoveryNotice()
        case .sessionRevoked:
            await handleRealtimeSessionRevocation(
                sessionID: accountID.rawValue
            )
        }
    }

    /// Turns a durable WS event into a persistent REST-reconciliation marker
    /// and cursor in one SQLite transaction. Unknown payload/event schemas are
    /// deliberately not ACKed: handoff 0035 does not publish a complete
    /// inbound event catalog, and silently advancing would make loss durable.
    private func commitMainRealtimeEvent(
        _ event: RealtimeDurableEvent,
        accountID: AccountID,
        synchronizationAttempt: NexusSessionSynchronizationAttempt
    ) async throws -> RealtimeEventCommitOutcome {
        guard isAuthorizedMainRealtimeCallback(
            synchronizationAttempt,
            accountID: accountID
        ),
              let hint = MainRealtimeContentHintParser.parse(
                  frame: event.payload,
                  sessionID: accountID.rawValue
              ).first
        else { throw RealtimeProtocolError.invalidEvent }

        let plan = MainRealtimeReconciliationPlan(hint: hint)
        var scopes = plan.pendingScopeNames
        if plan.invalidatesSession { scopes.insert("sessions") }
        guard !scopes.isEmpty else {
            throw RealtimeProtocolError.invalidEvent
        }
        let applied = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID(event.metadata.eventID),
            cursor: event.metadata.cursor,
            pendingReconciliationScopes: scopes
        )
        guard isAuthorizedMainRealtimeCallback(
            synchronizationAttempt,
            accountID: accountID
        ) else { throw CancellationError() }
        return applied ? .applied : .duplicate
    }

    private func handleMainRealtimeControl(
        _ control: RealtimeServerControl,
        accountID: AccountID,
        synchronizationAttempt: NexusSessionSynchronizationAttempt
    ) async {
        guard isAuthorizedMainRealtimeCallback(
            synchronizationAttempt,
            accountID: accountID
        ) else { return }

        let resetScopes: Set<String>?
        let reconciledCursor: Int64?
        switch control {
        case let .replayResetRequired(reset):
            resetScopes = Set(reset.scopes.map(\.rawValue))
                .union(["replay_reset"])
            reconciledCursor = reset.latestCursor
        case let .replayComplete(page) where page.resetRequired:
            resetScopes = ["replay_reset"]
            reconciledCursor = page.latestCursor
        case .connected, .replayComplete:
            resetScopes = nil
            reconciledCursor = nil
        }
        guard var resetScopes else { return }
        if resetScopes.count == 1 {
            // A reset without a usable scope requires a conservative rebuild
            // of every REST projection this native client can own.
            resetScopes.formUnion([
                "profile", "chats", "messages", "unread", "sessions",
                "settings", "stories", "stickers", "gifs",
            ])
        }
        do {
            try await database.requireRealtimeReconciliation(
                accountID: accountID,
                scopes: resetScopes
            )
            guard isAuthorizedMainRealtimeCallback(
                synchronizationAttempt,
                accountID: accountID
            ) else { return }
            _ = replayResetRegistry.observe(
                accountID: accountID,
                cursor: reconciledCursor,
                synchronizationAttempt: synchronizationAttempt
            )
            schedulePendingRealtimeReconciliation(
                scopes: resetScopes,
                accountID: accountID
            )
            presentMainRealtimeRecoveryNotice()
        } catch {
            guard isAuthorizedMainRealtimeCallback(
                synchronizationAttempt,
                accountID: accountID
            ) else { return }
            presentMainRealtimeRecoveryNotice()
        }
    }
    #endif

    public func logout() {
        guard !isTerminatingSession,
              case .authenticated = authStore.route
        else { return }
        isTerminatingSession = true
        let terminationID = UUID()
        sessionTerminationID = terminationID
        sessionSynchronizationState.invalidateAll()
        let notificationTeardown =
            beginSessionSynchronization(.notification)
        pendingAppRoute = nil
        let notificationAccountID: AccountID? = if case let .authenticated(
            profile
        ) = authStore.route {
            AccountID(profile.userID.rawValue)
        } else {
            nil
        }
        recoverStartupWarning(from: .mainRealtime)
        recoverStartupWarning(from: .callSession)
        stopAndDiscardSessionStores()
        #if os(iOS)
        let runtime = callRuntime
        let realtime = mainRealtime
        let pushRegistration = pushRegistration
        let realtimeLane = mainRealtimeSynchronizationLane
        let callLane = callSessionSynchronizationLane
        Task { @MainActor [weak self] in
            if let notificationAccountID {
                await pushRegistration.unregister(
                    accountID: notificationAccountID,
                    synchronizationSequence:
                        notificationTeardown.generation
                )
            } else {
                await pushRegistration.cancel(
                    synchronizationSequence:
                        notificationTeardown.generation
                )
            }
            await realtimeLane.run {
                await realtime.stop()
            }
            self?.mainRealtimeAccountID = nil
            await callLane.run {
                await runtime?.stopAuthenticatedSession(
                    unregisterToken: true
                )
            }
            self?.callRuntimeAccountID = nil
            self?.callRuntimeTargetAccountID = nil
            self?.authStore.logout { [weak self] _ in
                self?.finishSessionTermination(id: terminationID)
            }
        }
        #else
        let pushRegistration = pushRegistration
        Task { @MainActor [weak self] in
            if let notificationAccountID {
                await pushRegistration.unregister(
                    accountID: notificationAccountID,
                    synchronizationSequence:
                        notificationTeardown.generation
                )
            } else {
                await pushRegistration.cancel(
                    synchronizationSequence:
                        notificationTeardown.generation
                )
            }
            self?.authStore.logout { [weak self] _ in
                self?.finishSessionTermination(id: terminationID)
            }
        }
        #endif
    }

    private func finishSessionTermination(id: UUID) {
        guard sessionTerminationID == id else { return }
        sessionTerminationID = nil
        isTerminatingSession = false
        Task { @MainActor [weak self] in
            await self?.synchronizeNotificationSession()
            await self?.synchronizeRealtimeSession()
            await self?.synchronizeCallSession()
        }
    }

    private func enqueue(
        _ route: NexusAppRoute,
        source: NexusRouteSource,
        accountID: AccountID?
    ) {
        guard routeReplayGuard.claim(route) else { return }
        pendingAppRoute = PendingNexusAppRoute(
            route: route,
            source: source,
            accountID: accountID
        )
    }

    private func handleSessionInvalidation(
        _ invalidation: AuthSessionInvalidation
    ) async {
        do {
            // The relay can outlive the rejected request. If another account
            // or a freshly authenticated context is active already, this event
            // is stale and must not tear down that newer session.
            guard try await vault.activeCredential() == nil else { return }
        } catch {
            // The networking layer already atomically matched and invalidated
            // the rejected context. A later read failure cannot safely restore
            // that server-rejected UI session.
        }
        await finishSessionInvalidation(accountID: invalidation.accountID)
    }

    /// `session_revoked` is server-authoritative for the exact access-token
    /// session backing this socket. Invalidate only the credential generation
    /// that opened it, so a concurrent token rotation/account switch wins.
    private func handleRealtimeSessionRevocation(sessionID: String) async {
        guard case let .authenticated(profile) = authStore.route,
              profile.userID.rawValue == sessionID
        else { return }
        let accountID = AccountID(sessionID)
        let credential: ActiveCredential
        do {
            guard let current = try await vault.activeCredential(),
                  current.accountID == accountID
            else { return }
            credential = current
        } catch {
            // An unreadable vault cannot prove ownership of the rejected
            // socket, so never tear down a possibly newer account.
            return
        }

        let invalidated: Bool
        do {
            invalidated = try await vault.invalidateActiveCredentialIfCurrent(
                accountID: accountID,
                expectedRefreshToken: credential.tokenPair.refreshToken
            )
        } catch {
            // Vault implementations may throw only after proving this exact
            // generation current and exhausting every deactivation path.
            // Presentation must still fail closed for a revoked server session.
            await finishSessionInvalidation(accountID: accountID)
            return
        }
        guard invalidated else { return }
        await finishSessionInvalidation(accountID: accountID)
    }

    private func finishSessionInvalidation(accountID: AccountID) async {
        guard authStore.applySessionInvalidation(for: accountID) else { return }
        sessionSynchronizationState.invalidateAll()
        stopAndDiscardSessionStores()
        // Route-scoped synchronizers serialize behind any already-started
        // operation and re-read the now-current route. If a new account wins
        // during these awaits, its newer attempt supersedes this teardown.
        await synchronizeNotificationSession()
        await synchronizeRealtimeSession()
        await synchronizeCallSession()
    }

    private func stopAndDiscardSessionStores() {
        for task in realtimeRefreshTasks.values { task.cancel() }
        realtimeRefreshTasks.removeAll()
        realtimeRefreshGenerations.removeAll()
        replayResetRegistry.removeAll()
        #if os(iOS)
        mainRealtimeSynchronizationAttempt = nil
        #endif
        for store in chatListStores.values { store.cancel() }
        for store in messagingStores.values { store.revoke() }
        chatListStores.removeAll()
        messagingStores.removeAll()
        messagingStoreContexts.removeAll()
        messagingStoreAccess.removeAll()
        attachmentUploadLimitProviders.removeAll()
        for store in accountDeletionStores.values { store.cancel() }
        accountDeletionStores.removeAll()
        for store in callHistoryStores.values { store.cancel() }
        callHistoryStores.removeAll()
        for store in communityStores.values { store.cancel() }
        communityStores.removeAll()
        for store in profileStores.values { store.cancel() }
        profileStores.removeAll()
        for store in notificationSettingsStores.values { store.cancel() }
        notificationSettingsStores.removeAll()
        storyStores.removeAll()
    }

    /// A main-WebSocket frame is only an invalidation signal. The actual chat
    /// and message projections are reloaded through their authenticated REST
    /// repositories, with a short per-chat debounce to absorb bursts without
    /// trusting or acknowledging an in-memory payload as durable state.
    private func handleRealtimeContentHint(
        _ hint: MainRealtimeContentHint
    ) {
        guard case let .authenticated(profile) = authStore.route,
              profile.userID.rawValue == hint.sessionID
        else { return }
        let accountID = AccountID(hint.sessionID)
        let plan = MainRealtimeReconciliationPlan(hint: hint)
        if plan.invalidatesSession {
            Task { @MainActor [weak self] in
                await self?.handleRealtimeSessionRevocation(
                    sessionID: hint.sessionID
                )
            }
            return
        }
        guard plan.hasRefreshWork else { return }
        scheduleRealtimeReconciliation(
            plan: plan,
            accountID: accountID,
            chatID: hint.chatID,
            sessionID: hint.sessionID
        )
    }

    private func schedulePendingRealtimeReconciliation(
        scopes: Set<String>,
        accountID: AccountID
    ) {
        let plan = MainRealtimeReconciliationPlan(
            pendingScopeNames: scopes
        )
        guard plan.hasRefreshWork
                || (plan.requiresReplayResetCompletion
                    && replayResetRegistry.contains(accountID: accountID))
        else { return }
        scheduleRealtimeReconciliation(
            plan: plan,
            accountID: accountID,
            chatID: nil,
            sessionID: accountID.rawValue
        )
    }

    private func scheduleRealtimeReconciliation(
        plan: MainRealtimeReconciliationPlan,
        accountID: AccountID,
        chatID: String?,
        sessionID: String
    ) {
        let key = MainRealtimeRefreshKey(
            accountID: accountID,
            plan: plan,
            chatID: chatID
        )
        realtimeRefreshTasks[key]?.cancel()
        let requestID = UUID()
        realtimeRefreshGenerations[key] = requestID
        realtimeRefreshTasks[key] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.realtimeRefreshGenerations[key] == requestID {
                    self.realtimeRefreshTasks[key] = nil
                    self.realtimeRefreshGenerations[key] = nil
                }
            }
            do { try await Task.sleep(for: .milliseconds(160)) }
            catch { return }
            guard self.authorizesRealtimeReconciliation(
                accountID: accountID,
                sessionID: sessionID,
                key: key,
                requestID: requestID
            )
            else { return }

            let checkpoint: RealtimeCheckpoint
            do {
                checkpoint = try await self.database.realtimeCheckpoint(
                    accountID: accountID
                )
            } catch {
                return
            }
            guard self.authorizesRealtimeReconciliation(
                accountID: accountID,
                sessionID: sessionID,
                key: key,
                requestID: requestID
            ) else { return }

            let expectedCursor = checkpoint.appliedCursor
            let durableRequestedScopes = plan.requestedScopeNames
                .intersection(checkpoint.pendingReconciliationScopes)
            let isReplayReset = checkpoint.pendingReconciliationScopes
                .contains("replay_reset")
            var reconciledScopes = Set<String>()

            var chatSynchronizationSucceeded = !plan.refreshesChats
            if plan.refreshesChats {
                if let store = self.chatListStores[accountID] {
                    chatSynchronizationSucceeded =
                        await store.reconcileAuthoritatively()
                } else {
                    chatSynchronizationSucceeded = false
                }
                guard self.authorizesRealtimeReconciliation(
                    accountID: accountID,
                    sessionID: sessionID,
                    key: key,
                    requestID: requestID
                ) else { return }
            }

            var communitySynchronizationSucceeded = true
            if plan.refreshesCommunities {
                let stores = self.communityStores.compactMap {
                    storeKey, store in
                    storeKey.accountID == accountID ? store : nil
                }
                for store in stores {
                    if !(await store.reconcileAuthoritatively()) {
                        communitySynchronizationSucceeded = false
                    }
                    guard self.authorizesRealtimeReconciliation(
                        accountID: accountID,
                        sessionID: sessionID,
                        key: key,
                        requestID: requestID
                    ) else { return }
                }
            }
            if chatSynchronizationSucceeded
                && communitySynchronizationSucceeded
            {
                reconciledScopes.formUnion(
                    durableRequestedScopes.intersection(["chats", "unread"])
                )
            }

            if plan.refreshesMessages {
                var durableProjectionWasInvalidated = false
                if isReplayReset,
                   durableRequestedScopes.contains("messages")
                {
                    do {
                        try await self.database
                            .invalidateAuthoritativeMessageProjection(
                                accountID: accountID
                            )
                        durableProjectionWasInvalidated = true
                    } catch {
                        durableProjectionWasInvalidated = false
                    }
                    guard self.authorizesRealtimeReconciliation(
                        accountID: accountID,
                        sessionID: sessionID,
                        key: key,
                        requestID: requestID
                    ) else { return }
                }

                let stores: [MessagingStore]
                if let chatID {
                    let value = ChatID(chatID)
                    stores = self.messagingStores.compactMap {
                        storeKey, store in
                        guard storeKey.accountID == accountID,
                              storeKey.chatID == value,
                              store.isPresentationActive
                        else { return nil }
                        return store
                    }
                } else {
                    stores = self.messagingStores.compactMap {
                        storeKey, store in
                        guard storeKey.accountID == accountID,
                              store.isPresentationActive
                        else { return nil }
                        return store
                    }
                }
                var remoteSynchronizationSucceeded = true
                for store in stores {
                    if !(await store.reconcileAuthoritatively()) {
                        remoteSynchronizationSucceeded = false
                    }
                    guard self.authorizesRealtimeReconciliation(
                        accountID: accountID,
                        sessionID: sessionID,
                        key: key,
                        requestID: requestID
                    ) else { return }
                }
                let messageSynchronizationSucceeded = if isReplayReset {
                    durableProjectionWasInvalidated
                        && remoteSynchronizationSucceeded
                } else {
                    !stores.isEmpty && remoteSynchronizationSucceeded
                }
                if messageSynchronizationSucceeded {
                    reconciledScopes.formUnion(
                        durableRequestedScopes.intersection(["messages"])
                    )
                }
            }

            if plan.refreshesGifs || plan.refreshesStickers {
                let specialMedia: SpecialMediaStore?
                do {
                    specialMedia = try await self
                        .specialMediaReconciliationStore(
                            accountID: accountID
                        )
                } catch {
                    specialMedia = nil
                }
                guard self.authorizesRealtimeReconciliation(
                    accountID: accountID,
                    sessionID: sessionID,
                    key: key,
                    requestID: requestID
                ) else { return }
                var gifSynchronizationSucceeded =
                    !plan.refreshesGifs || specialMedia != nil
                var stickerSynchronizationSucceeded =
                    !plan.refreshesStickers || specialMedia != nil
                if let specialMedia {
                    if plan.refreshesGifs {
                        do {
                            _ = try await specialMedia
                                .synchronizeGIFLibrary()
                        } catch {
                            gifSynchronizationSucceeded = false
                        }
                        guard self.authorizesRealtimeReconciliation(
                            accountID: accountID,
                            sessionID: sessionID,
                            key: key,
                            requestID: requestID
                        ) else { return }
                    }
                    if plan.refreshesStickers {
                        do {
                            _ = try await specialMedia
                                .synchronizeStickerLibrary()
                        } catch {
                            stickerSynchronizationSucceeded = false
                        }
                        guard self.authorizesRealtimeReconciliation(
                            accountID: accountID,
                            sessionID: sessionID,
                            key: key,
                            requestID: requestID
                        ) else { return }
                    }
                }
                if gifSynchronizationSucceeded {
                    reconciledScopes.formUnion(
                        durableRequestedScopes.intersection(["gifs"])
                    )
                }
                if stickerSynchronizationSucceeded {
                    reconciledScopes.formUnion(
                        durableRequestedScopes.intersection(["stickers"])
                    )
                }
            }

            if plan.refreshesProfile {
                let succeeded: Bool
                if let store = self.profileStores[accountID] {
                    succeeded = await store
                        .reconcileProfileAuthoritatively()
                } else {
                    succeeded = false
                }
                guard self.authorizesRealtimeReconciliation(
                    accountID: accountID,
                    sessionID: sessionID,
                    key: key,
                    requestID: requestID
                ) else { return }
                if succeeded {
                    reconciledScopes.formUnion(
                        durableRequestedScopes.intersection(["profile"])
                    )
                }
            }

            if plan.refreshesSessions {
                let succeeded: Bool
                if let store = self.profileStores[accountID] {
                    succeeded = await store
                        .reconcileSessionsAuthoritatively()
                } else {
                    succeeded = false
                }
                guard self.authorizesRealtimeReconciliation(
                    accountID: accountID,
                    sessionID: sessionID,
                    key: key,
                    requestID: requestID
                ) else { return }
                if succeeded {
                    reconciledScopes.formUnion(
                        durableRequestedScopes.intersection(["sessions"])
                    )
                }
            }

            if plan.refreshesSettings {
                let profileSucceeded: Bool
                if let store = self.profileStores[accountID] {
                    profileSucceeded = await store
                        .reconcileSettingsAuthoritatively()
                } else {
                    profileSucceeded = false
                }
                guard self.authorizesRealtimeReconciliation(
                    accountID: accountID,
                    sessionID: sessionID,
                    key: key,
                    requestID: requestID
                ) else { return }
                let notificationsSucceeded: Bool
                if let store = self.notificationSettingsStores[accountID] {
                    notificationsSucceeded = await store
                        .reconcileAuthoritatively()
                } else {
                    notificationsSucceeded = false
                }
                guard self.authorizesRealtimeReconciliation(
                    accountID: accountID,
                    sessionID: sessionID,
                    key: key,
                    requestID: requestID
                ) else { return }
                if profileSucceeded && notificationsSucceeded {
                    reconciledScopes.formUnion(
                        durableRequestedScopes.intersection(["settings"])
                    )
                }
            }

            if plan.refreshesStories {
                let succeeded: Bool
                if let store = self.storyStores[accountID] {
                    succeeded = await store.reconcileAuthoritatively()
                } else {
                    succeeded = false
                }
                guard self.authorizesRealtimeReconciliation(
                    accountID: accountID,
                    sessionID: sessionID,
                    key: key,
                    requestID: requestID
                ) else { return }
                if succeeded {
                    reconciledScopes.formUnion(
                        durableRequestedScopes.intersection(["stories"])
                    )
                }
            }

            reconciledScopes.remove("replay_reset")
            if !reconciledScopes.isEmpty {
                let cursorStayedCurrent: Bool
                do {
                    cursorStayedCurrent = try await self.database
                        .markRealtimeReconciled(
                            accountID: accountID,
                            scopes: reconciledScopes,
                            ifAppliedCursorEquals: expectedCursor
                        )
                } catch {
                    return
                }
                guard cursorStayedCurrent,
                      self.authorizesRealtimeReconciliation(
                          accountID: accountID,
                          sessionID: sessionID,
                          key: key,
                          requestID: requestID
                      )
                else { return }
            }

            guard isReplayReset else { return }
            #if os(iOS)
            await self.completeReplayResetIfPossible(
                accountID: accountID,
                sessionID: sessionID,
                expectedCursor: expectedCursor
            )
            #endif
        }
    }

    private func authorizesRealtimeReconciliation(
        accountID: AccountID,
        sessionID: String,
        key: MainRealtimeRefreshKey,
        requestID: UUID
    ) -> Bool {
        guard !Task.isCancelled,
              mandatoryUpdateRequirement == nil,
              !isTerminatingSession,
              accountID.rawValue == sessionID,
              realtimeRefreshGenerations[key] == requestID,
              case let .authenticated(current) = authStore.route,
              current.userID.rawValue == sessionID
        else { return false }
        #if os(iOS)
        return mainRealtimeAccountID == accountID
        #else
        return true
        #endif
    }

    #if os(iOS)
    private func completeReplayResetIfPossible(
        accountID: AccountID,
        sessionID: String,
        expectedCursor: Int64?
    ) async {
        guard let boundary = activeReplayResetBoundary(
            accountID: accountID,
            sessionID: sessionID
        ) else { return }
        let completed: Bool
        do {
            completed = try await database.completeRealtimeReplayReset(
                accountID: accountID,
                reconciledCursor: boundary.cursor,
                ifAppliedCursorEquals: expectedCursor
            )
        } catch {
            return
        }
        guard completed else { return }
        // SQLite now owns the reset cursor and no longer has a retry marker.
        // From this point onward presentation-task cancellation is irrelevant:
        // either this exact reset generation completes the transport handoff,
        // or a newer reset/session lifecycle has already superseded it.
        // Serialize with authenticated stop/start. Otherwise a same-account
        // synchronization that read the pre-reset checkpoint could call
        // `start(cursor:)` after this handoff and move a legitimate backwards
        // reset cursor forward again.
        await mainRealtimeSynchronizationLane.run { [weak self] in
            guard let self,
                  let current = self.activeReplayResetBoundary(
                      accountID: accountID,
                      sessionID: sessionID
                  ),
                  current.id == boundary.id,
                  self.replayResetRegistry.consume(
                      accountID: accountID,
                      boundaryID: boundary.id
                  ) != nil
            else { return }
            do {
                try await self.mainRealtime.handoffReconciledCursor(
                    boundary.cursor,
                    expectedSessionID: sessionID
                )
            } catch {
                guard self.authorizesRealtimeTransportHandoff(
                    accountID: accountID,
                    sessionID: sessionID
                ) else { return }
                self.presentMainRealtimeRecoveryNotice()
            }
        }
    }

    private func activeReplayResetBoundary(
        accountID: AccountID,
        sessionID: String
    ) -> MainRealtimeReplayResetBoundary? {
        guard authorizesRealtimeTransportHandoff(
            accountID: accountID,
            sessionID: sessionID
        ),
              let attempt = mainRealtimeSynchronizationAttempt
        else { return nil }
        return replayResetRegistry.boundary(
            accountID: accountID,
            synchronizationAttempt: attempt
        )
    }

    private func authorizesRealtimeTransportHandoff(
        accountID: AccountID,
        sessionID: String
    ) -> Bool {
        guard mandatoryUpdateRequirement == nil,
              !isTerminatingSession,
              mainRealtimeAccountID == accountID,
              accountID.rawValue == sessionID,
              let attempt = mainRealtimeSynchronizationAttempt,
              case let .authenticated(profile) = authStore.route,
              profile.userID.rawValue == sessionID
        else { return false }
        return sessionSynchronizationState.authorizes(
            attempt,
            route: authStore.route,
            activeAccountID: accountID
        )
    }
    #endif

    /// Picks one account projection for account-scoped library sync. A stored
    /// chat context wins so concurrent retained conversation screens cannot
    /// rotate chat-bound validators back and forth. If its screen does not
    /// exist after relaunch, a short-lived store performs the same durable
    /// conditional synchronization without needing to render the picker.
    private func specialMediaReconciliationStore(
        accountID: AccountID
    ) async throws -> SpecialMediaStore? {
        let inMemory = messagingStores.compactMap {
            storeKey, store -> SpecialMediaStore? in
            guard storeKey.accountID == accountID,
                  let specialMedia = store.specialMedia,
                  specialMedia.isPlainSpecialMediaAllowed,
                  specialMedia.supportsLibrarySynchronization,
                  specialMedia.hasDurableLibraryStorage
            else { return nil }
            return specialMedia
        }
        let durableContext = try await specialMediaSnapshots
            .eligibleConversation(accountID: accountID)
        if let durableContext {
            if let matching = inMemory.first(where: {
                $0.conversation == durableContext
            }) {
                return matching
            }
            let scopedClient = AccountScopedHTTPClient(
                base: client,
                accountID: accountID
            )
            let api = LiveSpecialMediaRemoteAPI(
                client: scopedClient,
                mediaBaseURL: environment.restBaseURL
                    .deletingLastPathComponent()
            )
            return SpecialMediaStore(
                conversation: durableContext,
                api: api,
                snapshotRepository: specialMediaSnapshots
            )
        }
        return inMemory.sorted {
            $0.conversation.messaging.chatID.rawValue
                < $1.conversation.messaging.chatID.rawValue
        }.first
    }

    /// A durable invalidation can arrive before its lazily composed store.
    /// Every store factory rechecks the checkpoint so work that previously had
    /// no authoritative request owner resumes without waiting for a new event.
    private func resumePendingRealtimeReconciliation(
        accountID: AccountID
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.mandatoryUpdateRequirement == nil,
                  case let .authenticated(profile) = self.authStore.route,
                  profile.userID.rawValue == accountID.rawValue
            else { return }
            do {
                let checkpoint = try await self.database.realtimeCheckpoint(
                    accountID: accountID
                )
                let pending = checkpoint.pendingReconciliationScopes
                guard !pending.isEmpty else { return }
                self.schedulePendingRealtimeReconciliation(
                    scopes: pending,
                    accountID: accountID
                )
            } catch {
                // The durable marker is unchanged and session startup or the
                // next event will retry it.
            }
        }
    }

    private func scheduleConfirmedDeletion(
        profile: UserProfile,
        receipt: AccountDeletionReceipt
    ) {
        let marker: AccountDeletionCleanupMarker
        do {
            marker = try AccountDeletionCleanupMarker(
                userID: profile.userID.rawValue,
                confirmedAt: receipt.confirmedAt
            )
            try accountDeletionCleanupJournal.record(marker)
        } catch {
            beginPrivacyCleanup()
            do {
                try accountDeletionCleanupJournal.recordEmergencyPurgePending()
            } catch {
                blockPrivacyCleanup(
                    "Аккаунт удалён сервером, но защищённый журнал очистки недоступен. Вход заблокирован; освободите место и повторите."
                )
                return
            }
            Task { [weak self] in
                _ = await self?.completeEmergencyDeletionCleanup()
            }
            return
        }
        beginPrivacyCleanup()
        Task { [weak self] in
            await self?.completeConfirmedDeletion(
                userID: marker.userID,
                hasDurableMarker: true
            )
        }
    }

    private func resumePendingDeletionCleanup() async -> Bool {
        if accountDeletionCleanupJournal.hasEmergencyPurgePending() {
            let completed = await completeEmergencyDeletionCleanup()
            if !completed {
                blockPrivacyCleanup(
                    "Аварийная локальная очистка не завершена. Вход остаётся заблокированным."
                )
            }
            return true
        }
        do {
            guard let marker = try accountDeletionCleanupJournal.pendingMarker()
            else { return false }
            await completeConfirmedDeletion(
                userID: marker.userID,
                hasDurableMarker: true
            )
            return true
        } catch {
            // The account identifier in a corrupt marker cannot be trusted.
            // Move it out of the replay path and durably request an all-account
            // privacy purge before allowing authentication to bootstrap.
            do {
                try accountDeletionCleanupJournal.recordEmergencyPurgePending()
            } catch {
                blockPrivacyCleanup(
                    "Журнал удаления повреждён, а аварийный маркер записать не удалось. Вход заблокирован; освободите место и повторите."
                )
                return true
            }
            let completed = await completeEmergencyDeletionCleanup()
            if !completed {
                blockPrivacyCleanup(
                    "Журнал удаления повреждён. Аварийная локальная очистка будет повторена до безопасного завершения."
                )
            }
            return true
        }
    }

    @discardableResult
    private func completeEmergencyDeletionCleanup() async -> Bool {
        beginPrivacyCleanup()
        for task in realtimeRefreshTasks.values { task.cancel() }
        realtimeRefreshTasks.removeAll()
        realtimeRefreshGenerations.removeAll()
        replayResetRegistry.removeAll()
        #if os(iOS)
        mainRealtimeSynchronizationAttempt = nil
        #endif
        for store in chatListStores.values { store.cancel() }
        for store in messagingStores.values { store.revoke() }
        for store in accountDeletionStores.values { store.cancel() }
        for store in callHistoryStores.values { store.cancel() }
        for store in communityStores.values { store.cancel() }
        for store in profileStores.values { store.cancel() }
        for store in notificationSettingsStores.values { store.cancel() }
        chatListStores.removeAll()
        messagingStores.removeAll()
        messagingStoreContexts.removeAll()
        messagingStoreAccess.removeAll()
        attachmentUploadLimitProviders.removeAll()
        accountDeletionStores.removeAll()
        callHistoryStores.removeAll()
        communityStores.removeAll()
        profileStores.removeAll()
        notificationSettingsStores.removeAll()
        storyStores.removeAll()

        #if os(iOS)
        await mainRealtime.stop()
        mainRealtimeAccountID = nil
        await callRuntime?.stopAuthenticatedSession(unregisterToken: true)
        #endif

        var cleanupFailed = false
        do {
            try await e2eeStateStore.wipeAllLocalUsers()
        } catch {
            cleanupFailed = true
        }
        do {
            try await database.purgeAllAccounts()
        } catch {
            cleanupFailed = true
        }
        do {
            try await vault.purgeAllLegacyFlutterAuthentication()
        } catch {
            cleanupFailed = true
        }
        do {
            try LegacyFlutterLocalDataPurger
                .purgeAllAfterUnrecoverableJournal()
        } catch {
            cleanupFailed = true
        }
        NativeAccountPreferencePurger.purgeAllAccounts()
        do {
            try await NexusChatBackgroundImageStore.shared.removeAllAccounts()
        } catch {
            cleanupFailed = true
        }
        do {
            try await vault.purgeAllNativeCredentials()
        } catch {
            cleanupFailed = true
        }

        if cleanupFailed {
            blockPrivacyCleanup(
                "Повреждённый журнал удаления обнаружен. Вход заблокирован, аварийная локальная очистка будет повторена."
            )
            return false
        }

        do {
            try accountDeletionCleanupJournal.finalizeEmergencyPurge()
        } catch {
            blockPrivacyCleanup(
                "Локальные данные очищены, но защищённую транзакцию завершить не удалось. Вход остаётся заблокированным."
            )
            return false
        }

        authStore.finishConfirmedAccountDeletion()
        requiresProcessRestartAfterEmergencyPurge = true
        blockPrivacyCleanup(
            "Повреждённый журнал удаления изолирован, локальные данные безопасно очищены. Полностью закройте и снова откройте приложение, чтобы продолжить."
        )
        return true
    }

    private func completeConfirmedDeletion(
        userID: String,
        hasDurableMarker: Bool
    ) async {
        beginPrivacyCleanup()
        let accountID = AccountID(userID)

        for task in realtimeRefreshTasks.values { task.cancel() }
        realtimeRefreshTasks.removeAll()
        realtimeRefreshGenerations.removeAll()
        replayResetRegistry.removeAll()
        #if os(iOS)
        mainRealtimeSynchronizationAttempt = nil
        #endif
        for store in chatListStores.values { store.cancel() }
        for store in messagingStores.values { store.revoke() }
        chatListStores.removeAll()
        messagingStores.removeAll()
        messagingStoreContexts.removeAll()
        messagingStoreAccess.removeAll()
        attachmentUploadLimitProviders.removeAll()
        for store in callHistoryStores.values { store.cancel() }
        for store in communityStores.values { store.cancel() }
        for store in profileStores.values { store.cancel() }
        for store in notificationSettingsStores.values { store.cancel() }
        callHistoryStores.removeAll()
        communityStores.removeAll()
        profileStores.removeAll()
        notificationSettingsStores.removeAll()
        storyStores.removeAll()

        #if os(iOS)
        await mainRealtime.stop()
        mainRealtimeAccountID = nil
        await callRuntime?.stopAuthenticatedSession(unregisterToken: true)
        #endif

        var cleanupFailed = false
        do {
            // Crypto erase is always the first irreversible local operation.
            try await e2eeStateStore.wipeLocalUser(
                userID: userID
            )
        } catch {
            cleanupFailed = true
        }
        do {
            try await database.purgeAccount(accountID)
        } catch {
            cleanupFailed = true
        }
        do {
            try await vault.purgeLegacyFlutterAccount(accountID)
        } catch {
            cleanupFailed = true
        }
        do {
            try LegacyFlutterLocalDataPurger.purge(userID: userID)
        } catch {
            cleanupFailed = true
        }
        do {
            try NativeAccountPreferencePurger.purgeAccount(userID: userID)
        } catch {
            cleanupFailed = true
        }
        do {
            try await NexusChatBackgroundImageStore.shared.remove(
                accountID: userID
            )
        } catch {
            cleanupFailed = true
        }
        do {
            try await vault.savePendingChallenge(nil)
            try await vault.savePendingProfileCredential(nil)
            try await vault.removeAccount(accountID)
        } catch {
            cleanupFailed = true
        }

        accountDeletionStores[accountID]?.cancel()
        accountDeletionStores.removeValue(forKey: accountID)
        if cleanupFailed {
            blockPrivacyCleanup(
                "Аккаунт удалён сервером, но локальная очистка не завершена. Вход заблокирован до повторной проверки."
            )
            return
        } else if hasDurableMarker {
            do {
                try accountDeletionCleanupJournal.clear()
            } catch {
                blockPrivacyCleanup(
                    "Локальные данные удалены, но служебную транзакцию завершить не удалось. Вход остаётся заблокированным."
                )
                return
            }
        }
        authStore.finishConfirmedAccountDeletion()
        isPrivacyCleanupBlocked = false
        isPrepared = true
    }

    private func beginPrivacyCleanup() {
        isPrivacyCleanupBlocked = true
        isPrepared = false
        sessionSynchronizationState.invalidateAll()
        let notificationCancellation =
            beginSessionSynchronization(.notification)
        let pushRegistration = pushRegistration
        Task {
            await pushRegistration.cancel(
                synchronizationSequence: notificationCancellation.generation
            )
        }
    }

    private func blockPrivacyCleanup(_ message: String) {
        isPrivacyCleanupBlocked = true
        isPrepared = false
        presentStartupWarning(message, source: .privacyCleanup)
    }

    private func verifyNativeE2EECore() {
        guard e2eeHealthTask == nil else { return }
        e2eeHealthTask = Task { [weak self] in
            do {
                let version = try await E2EECoreClient().execute(
                    E2EEVersionOperation(),
                    storageKey: Data(
                        repeating: 0,
                        count: E2EECoreLimits.storageKeyBytes
                    )
                )
                guard !Task.isCancelled else { return }
                if version.apiVersion == E2EEProtocolPolicy.apiVersion,
                   version.algorithm == E2EEProtocolPolicy.algorithm
                {
                    self?.e2eeCoreStatus = .loaded(
                        apiVersion: version.apiVersion,
                        algorithm: version.algorithm
                    )
                } else {
                    self?.e2eeCoreStatus = .rejected
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.e2eeCoreStatus = .rejected
            }
            self?.e2eeHealthTask = nil
        }
    }
}

private struct ConversationKey: Hashable {
    let accountID: AccountID
    let chatID: ChatID
}

private struct MainRealtimeRefreshKey: Hashable {
    let accountID: AccountID
    let plan: MainRealtimeReconciliationPlan
    let chatID: String?
}

/// Converts a bounded realtime hint into REST-only invalidations. No WebSocket
/// payload field other than the allowlisted event/scope metadata becomes UI
/// state.
struct MainRealtimeReconciliationPlan: Hashable, Sendable {
    let invalidatesSession: Bool
    let requestedScopeNames: Set<String>
    let refreshesChats: Bool
    let refreshesMessages: Bool
    let refreshesCommunities: Bool
    let refreshesProfile: Bool
    let refreshesSessions: Bool
    let refreshesSettings: Bool
    let refreshesStories: Bool
    let refreshesGifs: Bool
    let refreshesStickers: Bool

    init(hint: MainRealtimeContentHint) {
        var invalidatesSession = false
        var refreshesChats = false
        var refreshesMessages = false
        var refreshesCommunities = false
        var refreshesProfile = false
        var refreshesSessions = false
        var refreshesSettings = false
        var refreshesStories = false
        var refreshesGifs = false
        var refreshesStickers = false
        var requestedScopeNames = Set<String>()

        switch hint.event {
        case .message, .messageSent, .read, .messageEdited,
             .messageDeleted, .messageDelivered, .reaction:
            refreshesChats = true
            refreshesMessages = true
            requestedScopeNames = ["chats", "messages"]
        case .chatMutation:
            refreshesChats = true
            refreshesMessages = true
            refreshesCommunities = true
            requestedScopeNames = ["chats", "messages"]
        case .syncRequired:
            requestedScopeNames = hint.rawSyncScopes
            if hint.syncScopes.contains(.chats) {
                refreshesChats = true
                refreshesMessages = true
                refreshesCommunities = true
            }
            if hint.syncScopes.contains(.unread) {
                refreshesChats = true
            }
            refreshesProfile = hint.syncScopes.contains(.profile)
            refreshesSessions = hint.syncScopes.contains(.sessions)
            refreshesSettings = hint.syncScopes.contains(.settings)
            refreshesGifs = hint.syncScopes.contains(.gifs)
            refreshesStickers = hint.syncScopes.contains(.stickers)
        case .sessionRevoked:
            invalidatesSession = true
        case .userMutation:
            // A user update may describe the current account or a peer. Reload
            // every existing projection that renders server-owned identity.
            refreshesChats = true
            refreshesCommunities = true
            refreshesProfile = true
            refreshesStories = true
            requestedScopeNames = ["chats", "profile", "stories"]
        case .storyMutation:
            refreshesStories = true
            requestedScopeNames = ["stories"]
        }

        self.invalidatesSession = invalidatesSession
        self.requestedScopeNames = requestedScopeNames
        self.refreshesChats = refreshesChats
        self.refreshesMessages = refreshesMessages
        self.refreshesCommunities = refreshesCommunities
        self.refreshesProfile = refreshesProfile
        self.refreshesSessions = refreshesSessions
        self.refreshesSettings = refreshesSettings
        self.refreshesStories = refreshesStories
        self.refreshesGifs = refreshesGifs
        self.refreshesStickers = refreshesStickers
    }

    init(pendingScopeNames scopes: Set<String>) {
        invalidatesSession = false
        requestedScopeNames = scopes
        refreshesChats = !scopes.isDisjoint(with: ["chats", "unread"])
        refreshesMessages = scopes.contains("messages")
            || scopes.contains("chats")
        refreshesCommunities = scopes.contains("chats")
        refreshesProfile = scopes.contains("profile")
        refreshesSessions = scopes.contains("sessions")
        refreshesSettings = scopes.contains("settings")
        refreshesStories = scopes.contains("stories")
        refreshesGifs = scopes.contains("gifs")
        refreshesStickers = scopes.contains("stickers")
    }

    var pendingScopeNames: Set<String> {
        requestedScopeNames
    }

    var requiresReplayResetCompletion: Bool {
        requestedScopeNames.contains("replay_reset")
    }

    var hasRefreshWork: Bool {
        refreshesChats || refreshesMessages || refreshesCommunities
            || refreshesProfile || refreshesSessions || refreshesSettings
            || refreshesStories || refreshesGifs || refreshesStickers
    }
}

enum MainRealtimeSessionPolicy {
    static func isEnabled(for rollout: NexusNativeRollout) -> Bool {
        rollout.nativeChatList
            || rollout.nativeTextMessaging
            || rollout.nativeCalls
    }
}

private struct CommunityStoreKey: Hashable {
    let accountID: AccountID
    let section: CommunitiesSection
}

private struct NexusPreparedProductionStorage: Sendable {
    let databaseURL: URL
    let database: NexusDatabase
    let mandatoryUpdateRelay: MandatoryUpdateRelay
}

@MainActor
public enum NexusAppComposition {
    public static func production(
        databaseURL: URL? = nil,
        keychainAccessGroup: String? = nil,
        accountDeletionEndpoints: AccountDeletionEndpointConfiguration? = .production,
        environment: AppEnvironment = .production,
        rollout: NexusNativeRollout = .bundledProduction
    ) throws -> NexusAppCoordinator {
        try requireOpenRollout(rollout)
        let resolvedDatabaseURL = try databaseURL
            ?? NexusDatabase.applicationDatabaseURL()
        let mandatoryUpdateRelay = MandatoryUpdateRelay(
            persistentMarkerURL: resolvedDatabaseURL
                .deletingLastPathComponent()
                .appendingPathComponent(
                    "MandatoryUpdateGate-v1.json",
                    isDirectory: false
                ),
            applicationBuild: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleVersion"
            ) as? String ?? ""
        )
        let prepared = NexusPreparedProductionStorage(
            databaseURL: resolvedDatabaseURL,
            database: try NexusDatabase(path: resolvedDatabaseURL.path),
            mandatoryUpdateRelay: mandatoryUpdateRelay
        )
        return assembleProduction(
            prepared: prepared,
            keychainAccessGroup: keychainAccessGroup,
            accountDeletionEndpoints: accountDeletionEndpoints,
            environment: environment,
            rollout: rollout
        )
    }

    /// Opens and migrates the native database away from the main actor. The
    /// synchronous factory remains available for deterministic tests, while the
    /// application launch path uses this factory so first-frame rendering is
    /// never blocked by SQLite or file-protection work.
    public static func productionAsync(
        databaseURL: URL? = nil,
        keychainAccessGroup: String? = nil,
        accountDeletionEndpoints: AccountDeletionEndpointConfiguration? = .production,
        environment: AppEnvironment = .production,
        rollout: NexusNativeRollout = .bundledProduction
    ) async throws -> NexusAppCoordinator {
        try requireOpenRollout(rollout)
        let applicationBuild = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String ?? ""
        let prepared = try await Task.detached(priority: .userInitiated) {
            let resolvedDatabaseURL = try databaseURL
                ?? NexusDatabase.applicationDatabaseURL()
            let mandatoryUpdateRelay = MandatoryUpdateRelay(
                persistentMarkerURL: resolvedDatabaseURL
                    .deletingLastPathComponent()
                    .appendingPathComponent(
                        "MandatoryUpdateGate-v1.json",
                        isDirectory: false
                    ),
                applicationBuild: applicationBuild
            )
            return NexusPreparedProductionStorage(
                databaseURL: resolvedDatabaseURL,
                database: try NexusDatabase(path: resolvedDatabaseURL.path),
                mandatoryUpdateRelay: mandatoryUpdateRelay
            )
        }.value
        return assembleProduction(
            prepared: prepared,
            keychainAccessGroup: keychainAccessGroup,
            accountDeletionEndpoints: accountDeletionEndpoints,
            environment: environment,
            rollout: rollout
        )
    }

    private static func requireOpenRollout(
        _ rollout: NexusNativeRollout
    ) throws {
        // A closed rollout must not even open/migrate native storage.
        guard rollout.nativeAuth,
              rollout.nativeChatList,
              rollout.nativeTextMessaging,
              rollout.nativeCalls,
              rollout.nativeSettings
        else {
            throw NexusCompositionError.rolloutClosed
        }
    }

    private static func assembleProduction(
        prepared: NexusPreparedProductionStorage,
        keychainAccessGroup: String?,
        accountDeletionEndpoints: AccountDeletionEndpointConfiguration?,
        environment: AppEnvironment,
        rollout: NexusNativeRollout
    ) -> NexusAppCoordinator {
        let resolvedDatabaseURL = prepared.databaseURL
        let vault = KeychainCredentialVault(accessGroup: keychainAccessGroup)
        let sessionInvalidationRelay = AuthSessionInvalidationRelay()
        let client = LiveAPIClient(
            environment: environment,
            vault: vault,
            sessionInvalidationRelay: sessionInvalidationRelay,
            mandatoryUpdateRelay: prepared.mandatoryUpdateRelay
        )
        let remote = LiveAuthRemoteAPI(client: client)
        let repository = AuthRepository(remote: remote, vault: vault)
        let authStore = AuthStore(repository: repository)
        let e2eeStateStore = E2EELocalStateStore(
            root: resolvedDatabaseURL.deletingLastPathComponent()
                .appendingPathComponent("E2EEState", isDirectory: true),
            keyVault: KeychainE2EEStorageKeyVault(
                accessGroup: keychainAccessGroup
            )
        )
        let accountDeletionCleanupJournal = AccountDeletionCleanupJournal(
            root: resolvedDatabaseURL.deletingLastPathComponent()
        )
        return NexusAppCoordinator(
            authStore: authStore,
            database: prepared.database,
            vault: vault,
            client: client,
            environment: environment,
            e2eeStateStore: e2eeStateStore,
            accountDeletionCleanupJournal: accountDeletionCleanupJournal,
            accountDeletionEndpoints: accountDeletionEndpoints,
            sessionInvalidationRelay: sessionInvalidationRelay,
            mandatoryUpdateRelay: prepared.mandatoryUpdateRelay,
            rollout: rollout
        )
    }
}
