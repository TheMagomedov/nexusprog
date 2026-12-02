import Foundation
import NexusAuth
import NexusChatList
import NexusCalls
import NexusCommunities
import NexusCore
import NexusDesignSystem
import NexusDomain
import NexusE2EE
import NexusFeed
import NexusServerFeed
import NexusLocalization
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

/// Platform-neutral result for an iOS background notification fetch. Keeping
/// UIKit out of AppFeature makes the ownership/reconciliation policy directly
/// testable and leaves the application delegate responsible only for mapping
/// the result to `UIBackgroundFetchResult`.
public enum NexusBackgroundNotificationResult: Equatable, Sendable {
    case newData
    case noData
    case failed
}

/// Resolves an iOS background fetch before the operating-system budget is
/// exhausted. The losing task is cancelled best-effort; a late operation can
/// never resume the caller's continuation a second time.
@MainActor
public enum NexusBackgroundNotificationDeadline {
    public static func resolve(
        timeout: Duration = .seconds(25),
        operation: @escaping @MainActor () async
            -> NexusBackgroundNotificationResult
    ) async -> NexusBackgroundNotificationResult {
        let race = NexusBackgroundNotificationDeadlineRace(timeout: timeout)
        return await race.run(operation: operation)
    }
}

@MainActor
private final class NexusBackgroundNotificationDeadlineRace {
    private enum Winner {
        case operation
        case timeout
    }

    private let timeout: Duration
    private var continuation:
        CheckedContinuation<NexusBackgroundNotificationResult, Never>?
    private var operationTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?

    init(timeout: Duration) {
        self.timeout = timeout
    }

    func run(
        operation: @escaping @MainActor () async
            -> NexusBackgroundNotificationResult
    ) async -> NexusBackgroundNotificationResult {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            operationTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let result = await operation()
                finish(result, winner: .operation)
            }
            timeoutTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await Task.sleep(for: timeout)
                } catch {
                    return
                }
                finish(.failed, winner: .timeout)
            }
        }
    }

    private func finish(
        _ result: NexusBackgroundNotificationResult,
        winner: Winner
    ) {
        guard let continuation else { return }
        self.continuation = nil
        switch winner {
        case .operation:
            timeoutTask?.cancel()
        case .timeout:
            operationTask?.cancel()
        }
        operationTask = nil
        timeoutTask = nil
        continuation.resume(returning: result)
    }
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

struct NexusOutgoingCallAdmissionPolicy {
    static func isAllowed(
        hasMandatoryUpdate: Bool,
        isTerminatingSession: Bool,
        isPrivacyCleanupBlocked: Bool
    ) -> Bool {
        !hasMandatoryUpdate
            && !isTerminatingSession
            && !isPrivacyCleanupBlocked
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

struct NexusStartupWarningPresentation: Equatable, Sendable {
    let message: String
    let source: NexusStartupWarningSource

    var automaticallyDismisses: Bool {
        source == .mainRealtime
    }
}

enum NexusStartupWarningPresentationPolicy {
    static func resolve(
        message: String?,
        source: NexusStartupWarningSource?,
        authRoute: AuthRoute,
        isPrivacyCleanupBlocked: Bool,
        hasMandatoryUpdate: Bool
    ) -> NexusStartupWarningPresentation? {
        guard !isPrivacyCleanupBlocked,
              !hasMandatoryUpdate,
              let message,
              let source
        else { return nil }

        if source == .credentialMigration {
            switch authRoute {
            case .sessionRecovery, .authenticated:
                return nil
            default:
                break
            }
        }

        return NexusStartupWarningPresentation(
            message: message,
            source: source
        )
    }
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

    mutating func reconcile(authRoute: AuthRoute) {
        guard source == .credentialMigration else { return }
        if case .authenticated = authRoute {
            dismiss()
        }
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

    func snapshot(
        _ channel: NexusSessionSynchronizationChannel,
        route: AuthRoute
    ) -> NexusSessionSynchronizationAttempt {
        let generation = switch channel {
        case .notification: notificationGeneration
        case .call: callGeneration
        case .mainRealtime: mainRealtimeGeneration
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

enum NativeCredentialStartupPreparation {
    static func run(vault: KeychainCredentialVault) async throws {
        try await run(
            repair: {
                _ = try await vault.repairInvalidNativeAccountState()
            },
            migration: {
                _ = try await vault.migrateLegacyFlutterValuesIfNeeded()
            }
        )
    }

    static func run(
        repair: () async throws -> Void,
        migration: () async throws -> Void
    ) async throws {
        // Repair must precede migration in the same launch. Otherwise a valid
        // retained Flutter session can be deferred until the next process when
        // an old invalid native row makes the migration preflight fail.
        do {
            try await repair()
            try await migration()
        } catch {
            guard !(error is CancellationError) else { throw error }
            try Task.checkCancellation()

            // Repair and migration are both idempotent, journaled operations.
            // Retry their complete ordering once so a transient repair or
            // legacy preflight/write fault cannot defer a retained session
            // until the next process launch. Migration remains gated behind a
            // successful repair on every attempt.
            try await repair()
            try await migration()
        }
    }
}

#if DEBUG
/// Deterministic fault points for account-exit transaction regressions. These
/// are compiled only into debug/test builds and cannot alter release cleanup.
enum AccountLogoutCleanupTestFault: Hashable, Sendable {
    case quarantineInstall
    case afterDatabasePurge
    case credentialFailed
    case credentialCancelled
    case journalClear
}

struct AccountExitSynchronizationTestSnapshot: Equatable, Sendable {
    let notificationGeneration: UInt64
    let callGeneration: UInt64
    let realtimeGeneration: UInt64
    let teardownCount: Int
}
#endif

struct ProfileCredentialCacheProjection: Equatable, Sendable {
    let accountID: AccountID
    let userID: UserID
    let username: String
    let displayName: String
    let avatarURL: URL?
    let email: String

    init?(profile: UserProfile, accountID: AccountID) {
        guard profile.userID.rawValue == accountID.rawValue else { return nil }
        self.accountID = accountID
        userID = profile.userID
        username = profile.username
        displayName = profile.displayName
        avatarURL = profile.avatarURL
        email = profile.email
    }

    func storedAccount(addedAt: Date) -> StoredAccount {
        StoredAccount(
            accountID: accountID,
            userID: userID,
            username: username,
            displayName: displayName,
            avatarURL: avatarURL,
            email: email,
            addedAt: addedAt
        )
    }
}

struct ProfileCredentialCachePersistenceTicket: Equatable, Sendable {
    let accountID: AccountID
    let id: UUID
}

/// Main-actor-owned admission state for the asynchronous Keychain lane. A
/// pending duplicate belongs to one exact account activation: after A -> B -> A
/// the new A generation must not join a task which is guaranteed to fail the
/// coordinator's stale-generation check.
struct ProfileCredentialCachePersistenceState {
    private struct Pending: Equatable, Sendable {
        let ticket: ProfileCredentialCachePersistenceTicket
        let projection: ProfileCredentialCacheProjection
        let localeGeneration: NexusLocaleAccountGeneration
    }

    private var pending: [AccountID: Pending] = [:]
    private var persisted:
        [AccountID: ProfileCredentialCacheProjection] = [:]

    mutating func begin(
        projection: ProfileCredentialCacheProjection,
        localeGeneration: NexusLocaleAccountGeneration,
        hasInFlightTask: Bool
    ) -> ProfileCredentialCachePersistenceTicket? {
        if let current = pending[projection.accountID],
           current.projection == projection,
           current.localeGeneration == localeGeneration
        {
            return nil
        }
        if !hasInFlightTask,
           persisted[projection.accountID] == projection
        {
            return nil
        }
        let ticket = ProfileCredentialCachePersistenceTicket(
            accountID: projection.accountID,
            id: UUID()
        )
        pending[projection.accountID] = Pending(
            ticket: ticket,
            projection: projection,
            localeGeneration: localeGeneration
        )
        return ticket
    }

    func isLatest(_ ticket: ProfileCredentialCachePersistenceTicket) -> Bool {
        pending[ticket.accountID]?.ticket == ticket
    }

    mutating func finish(
        _ ticket: ProfileCredentialCachePersistenceTicket,
        didPersist: Bool
    ) {
        guard let current = pending[ticket.accountID],
              current.ticket == ticket
        else { return }
        pending[ticket.accountID] = nil
        if didPersist {
            persisted[ticket.accountID] = current.projection
        }
    }

    mutating func reset() {
        pending.removeAll()
        persisted.removeAll()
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
    public var profileLanguage: ProfileLanguage {
        let language: NexusLanguage
        if case let .authenticated(profile) = authStore.route,
           localeSession.activeAccountID == profile.userID.rawValue
        {
            language = localeSession.language
        } else {
            language = localeSession.guestLanguage
        }
        return switch language {
        case .russian: .russian
        case .english: .english
        }
    }
    public private(set) var pendingAppRoute: PendingNexusAppRoute?
    public private(set) var mandatoryUpdateRequirement:
        MandatoryUpdateRequirement?
    /// Synchronous, fail-closed UI/session boundary installed before logout
    /// awaits push, realtime, call, or credential cleanup.
    public private(set) var isTerminatingSession = false
    private var sessionTerminationID: UUID?
    private var sessionTerminationWaiters:
        [CheckedContinuation<Void, Never>] = []

    private let vault: KeychainCredentialVault
    private let client: any NexusHTTPClient
    private let appLockStartupPrefetch: AppLockStartupPrefetchRegistry
    private let environment: AppEnvironment
    private let languagePreferences: NexusLanguagePreferences
    private let localeSession: NexusLocaleSession
    private let specialMediaSnapshots:
        PersistentSpecialMediaSnapshotRepository
    private let mandatoryUpdateRelay: MandatoryUpdateRelay
    private let e2eeStateStore: E2EELocalStateStore
    private let accountDeletionCleanupJournal: AccountDeletionCleanupJournal
    private let accountLogoutCleanupJournal: AccountLogoutCleanupJournal
    private let accountDeletionEndpoints: AccountDeletionEndpointConfiguration?
    private let pushRegistration: PushTokenRegistrationCoordinator
    private let outgoingCallTargetResolver: LiveOutgoingCallTargetResolver
    private let personalChatService: LivePersonalChatService
    private var routeReplayGuard = NexusRouteReplayGuard()
    @ObservationIgnored
    private let backgroundNotificationProcessor =
        NexusBackgroundNotificationProcessor()
    @ObservationIgnored
    private let foregroundNotificationReconciliationQueue =
        NexusForegroundNotificationReconciliationQueue()
    @ObservationIgnored
    let navigationRestorationPersistenceLane =
        AppNavigationRestorationPersistenceLane()
    private var chatListStores: [AccountID: ChatListStore] = [:]
    private var messagingStores: [ConversationKey: MessagingStore] = [:]
    struct VerifiedConversationPeer {
        let context: MessagingContext
        let peerID: String?

        init(context: MessagingContext, confirmed: String, previous: Self?) {
            self.context = context
            // A personal conversation cannot silently acquire a different recipient.
            if let previous, previous.context == context {
                peerID = previous.peerID?.utf8.elementsEqual(confirmed.utf8) == true ? confirmed : nil
            } else {
                peerID = confirmed
            }
        }
    }
    private var verifiedConversationPeers: [ConversationKey: VerifiedConversationPeer] = [:]
    @ObservationIgnored private var accountStoreGeneration = UUID()
    @ObservationIgnored private var draftProjectionRevisions: [ConversationKey: UUID] = [:]
    private var audioPlaybackSessions: [UserID: NexusAudioPlaybackSession] = [:]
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
    private var profileStoreLocaleGenerations:
        [AccountID: NexusLocaleAccountGeneration] = [:]
    private var notificationSettingsStores:
        [AccountID: NotificationSettingsStore] = [:]
    private var storyStores: [AccountID: NexusStoriesStore] = [:]
    @ObservationIgnored private var storyPreferenceGenerations: [AccountID: UUID] = [:]
    private var feedStores: [AccountID: NexusFeedStore] = [:]
    #if DEBUG
    private let developmentPreviewMessagePersistence =
        DevelopmentPreviewMessagePersistence()
    private var developmentLocalMessagingLab =
        DevelopmentLocalMessagingLab.configuredForCurrentProcess()
    #endif
    private var startupWarningState = NexusStartupWarningState()
    private var didPresentMainRealtimeRecoveryNotice = false
    @ObservationIgnored
    private let realtimeRefreshQueue = RealtimeRefreshQueue<MainRealtimeRefreshKey>()
    private var accountPersistenceTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored
    private var outboxRecoveryGenerations: [AccountID: UUID] = [:]
    @ObservationIgnored
    private var outboxProjectionGenerations: [AccountID: UUID] = [:]
    private var profileProjectionPersistenceTasks:
        [AccountID: Task<Void, Never>] = [:]
    private var profileProjectionPersistenceState =
        ProfileCredentialCachePersistenceState()
    private static let maximumRealtimeCheckpointCASRetries = 2
    private var replayResetRegistry = MainRealtimeReplayResetRegistry()
    private var startupTask: Task<Void, Never>?
    private var e2eeHealthTask: Task<Void, Never>?
    #if DEBUG
    @ObservationIgnored
    private var accountLogoutCleanupTestFaults:
        Set<AccountLogoutCleanupTestFault> = []
    @ObservationIgnored
    private var accountExitTeardownCountForTesting = 0
    @ObservationIgnored
    private var outgoingCallSideEffectAttemptsForTesting = 0
    #endif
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
        appLockStartupPrefetch: AppLockStartupPrefetchRegistry,
        environment: AppEnvironment,
        languagePreferences: NexusLanguagePreferences,
        localeSession: NexusLocaleSession,
        e2eeStateStore: E2EELocalStateStore,
        accountDeletionCleanupJournal: AccountDeletionCleanupJournal,
        accountLogoutCleanupJournal: AccountLogoutCleanupJournal,
        accountDeletionEndpoints: AccountDeletionEndpointConfiguration?,
        sessionInvalidationRelay: AuthSessionInvalidationRelay,
        mandatoryUpdateRelay: MandatoryUpdateRelay,
        rollout: NexusNativeRollout
    ) {
        self.authStore = authStore
        self.database = database
        self.vault = vault
        self.client = client
        self.appLockStartupPrefetch = appLockStartupPrefetch
        self.environment = environment
        self.languagePreferences = languagePreferences
        self.localeSession = localeSession
        specialMediaSnapshots = PersistentSpecialMediaSnapshotRepository(
            cache: database
        )
        self.mandatoryUpdateRelay = mandatoryUpdateRelay
        self.e2eeStateStore = e2eeStateStore
        self.accountDeletionCleanupJournal = accountDeletionCleanupJournal
        self.accountLogoutCleanupJournal = accountLogoutCleanupJournal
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
            operationStatusResolver: LiveRealtimeOperationStatusResolver(
                client: client
            ),
            mandatoryUpdateRelay: mandatoryUpdateRelay
        )
        if rollout.nativeCalls {
            do {
                callRuntime = try NexusCallRuntime(
                    client: client,
                    vault: vault,
                    callSignalingURL: environment.callSignalingURL,
                    voIPDeviceName: NexusPushInstallIdentity.deviceName(),
                    sessionInvalidationRelay: sessionInvalidationRelay,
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
            var nativeCredentialStateIsPrepared = false
            do {
                try await NativeCredentialStartupPreparation.run(vault: vault)
                nativeCredentialStateIsPrepared = true
            } catch {
                // A migration failure must not destroy legacy credentials.
                // Bootstrap repeats repair and fails closed as profile recovery
                // if native state is still unreadable; never infer sign-out.
                self?.presentStartupWarning(
                    "Не удалось импортировать прежнюю сессию. Войдите снова.",
                    source: .credentialMigration
                )
            }
            guard !Task.isCancelled else { return }
            var resumedPrivacyCleanup = await self?
                .resumePendingDeletionCleanup() ?? false
            if !resumedPrivacyCleanup {
                resumedPrivacyCleanup = await self?
                    .resumePendingLogoutCleanup() ?? false
            }
            guard !Task.isCancelled else { return }
            guard self?.isPrivacyCleanupBlocked != true else {
                self?.startupTask = nil
                return
            }
            self?.isPrepared = true
            if !resumedPrivacyCleanup {
                authStore.start(
                    nativeCredentialStateIsPrepared:
                        nativeCredentialStateIsPrepared
                )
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
        // Keep the ingress/session gate latched while migration and journal
        // replay suspend. The replay transaction is the only authority which
        // may reopen the app after its marker is cleared and quarantine ends.
        dismissStartupWarning()
        start()
    }

    public func cancel() {
        revokeAudioPlaybackSessions()
        sessionSynchronizationState.invalidateAll()
        appLockStartupPrefetch.cancelAll()
        cancelForegroundNotificationReconciliation()
        let notificationCancellation =
            beginSessionSynchronization(.notification)
        startupTask?.cancel()
        startupTask = nil
        e2eeHealthTask?.cancel()
        e2eeHealthTask = nil
        authStore.cancel()
        for store in chatListStores.values { store.cancel() }
        verifiedConversationPeers.removeAll()
        accountStoreGeneration = UUID()
        draftProjectionRevisions.removeAll()
        for store in messagingStores.values { store.cancelAllTasks() }
        for store in accountDeletionStores.values { store.cancel() }
        for store in callHistoryStores.values { store.cancel() }
        for store in communityStores.values { store.cancel() }
        for store in profileStores.values { store.cancel() }
        for store in notificationSettingsStores.values { store.cancel() }
        for store in storyStores.values { store.revoke() }
        storyStores.removeAll()
        storyPreferenceGenerations.removeAll()
        for store in feedStores.values { store.revoke() }
        feedStores.removeAll()
        realtimeRefreshQueue.cancelAll()
        for task in accountPersistenceTasks.values { task.cancel() }
        accountPersistenceTasks.removeAll()
        outboxRecoveryGenerations.removeAll()
        outboxProjectionGenerations.removeAll()
        resetProfileProjectionPersistenceState()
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

    var startupWarningPresentation: NexusStartupWarningPresentation? {
        NexusStartupWarningPresentationPolicy.resolve(
            message: startupWarning,
            source: startupWarningState.source,
            authRoute: authStore.route,
            isPrivacyCleanupBlocked: isPrivacyCleanupBlocked,
            hasMandatoryUpdate: mandatoryUpdateRequirement != nil
        )
    }

    func reconcileStartupWarning(for authRoute: AuthRoute) {
        startupWarningState.reconcile(authRoute: authRoute)
        startupWarning = startupWarningState.message
        switch authRoute {
        case let .authenticated(profile):
            appLockStartupPrefetch.retainOnly(
                AccountID(profile.userID.rawValue)
            )
        case .bootstrapping:
            break
        case .email, .code, .profileSetup, .sessionRecovery:
            appLockStartupPrefetch.cancelAll()
        }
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
            && !isPrivacyCleanupBlocked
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
    /// Internal injection for integration tests using an isolated database.
    /// Runtime activation still uses the full simulator launch gate.
    func activateDevelopmentPreview(localMessagingLab: DevelopmentLocalMessagingLab) {
        developmentLocalMessagingLab = localMessagingLab
        activateDevelopmentPreview()
    }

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

    func setAccountLogoutCleanupTestFaults(
        _ faults: Set<AccountLogoutCleanupTestFault>
    ) {
        accountLogoutCleanupTestFaults = faults
    }

    func waitUntilStartupCompletesForTesting() async {
        let task = startupTask
        await task?.value
    }

    func accountExitSynchronizationSnapshotForTesting()
        -> AccountExitSynchronizationTestSnapshot
    {
        AccountExitSynchronizationTestSnapshot(
            notificationGeneration: sessionSynchronizationState.snapshot(
                .notification,
                route: authStore.route
            ).generation,
            callGeneration: sessionSynchronizationState.snapshot(
                .call,
                route: authStore.route
            ).generation,
            realtimeGeneration: sessionSynchronizationState.snapshot(
                .mainRealtime,
                route: authStore.route
            ).generation,
            teardownCount: accountExitTeardownCountForTesting
        )
    }

    func pushActiveAccountForTesting() async -> AccountID? {
        await pushRegistration.activeAccountForTesting()
    }

    func outgoingCallSideEffectAttemptCountForTesting() -> Int {
        outgoingCallSideEffectAttemptsForTesting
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
            managementStore: chatManagement,
            authoritativeRefreshHandler: { [weak self] in
                self?.didRefreshOutboxChatProjection(accountID: accountID)
            }
        )
        chatListStores[accountID] = store
        resumePendingRealtimeReconciliation(accountID: accountID)
        return store
    }

    /// This read path intentionally never creates or starts a MessagingStore.
    /// Context equality rejects previews from an earlier membership/kind.
    public func cachedMessagingPreview(for userID: UserID, chat: ChatSummary) -> [ChatListPreviewMessage] {
        guard let store = authorizedCachedMessagingStore(for: userID, chat: chat),
              chat.kind != .secret else { return [] }
        let english = profileLanguage == .english
        return store.messages.suffix(4).compactMap { message in
            guard message.accountID == chat.accountID, message.chatID == chat.chatID else { return nil }
            let text: String
            switch message.content {
            case let .text(value), let .system(value): text = value
            case let .media(caption, attachments):
                // View-once/protected content never leaves its actual viewer.
                guard !attachments.contains(where: { $0.isViewOnce || $0.isProtected }) else { return nil }
                text = caption?.isEmpty == false ? caption! : (english ? "Attachment" : "Вложение")
            case .deleted: text = english ? "Message deleted" : "Сообщение удалено"
            case .unsupported: text = english ? "Message" : "Сообщение"
            }
            guard !text.isEmpty else { return nil }
            return ChatListPreviewMessage(id: message.id, text: text, isOutgoing: message.isOutgoing)
        }
    }

    /// Only a receipt belonging to the summary's current, authorized last message
    /// can decorate a row. An unloaded or stale history must not imply delivery.
    public func cachedLastMessageDelivery(for userID: UserID, chat: ChatSummary) -> MessageDeliveryState? {
        guard chat.kind != .secret, let lastMessageAt = chat.lastMessageAt,
              let store = authorizedCachedMessagingStore(for: userID, chat: chat),
              let latest = store.messages.max(by: { $0.createdAt < $1.createdAt }),
              latest.accountID == chat.accountID, latest.chatID == chat.chatID,
              latest.isOutgoing, latest.senderID == userID,
              latest.createdAt == lastMessageAt,
              store.messages.lazy.filter({ $0.createdAt == lastMessageAt }).prefix(2).count == 1
        else { return nil }
        switch latest.content {
        case .deleted, .unsupported, .system:
            return nil
        case let .media(_, attachments):
            guard !attachments.contains(where: { $0.isViewOnce || $0.isProtected }) else { return nil }
        case .text:
            break
        }
        return latest.deliveryState
    }

    public func cachedConversationPeerID(for userID: UserID, chat: ChatSummary) -> String? {
        guard chat.kind == .personal, authorizesLocalChatProjection(userID, chat: chat) else { return nil }
        let key = ConversationKey(accountID: chat.accountID, chatID: chat.chatID)
        let context = MessagingContext(accountID: chat.accountID, chatID: chat.chatID,
                                       currentUserID: userID, chatKind: chat.kind, role: chat.role)
        if let peer = verifiedConversationPeers[key], peer.context == context { return peer.peerID }
        guard let store = authorizedCachedMessagingStore(for: userID, chat: chat) else { return nil }
        // A personal chat's actual incoming sender is a verified user ID. A
        // title, avatar URL, chat ID or forwarded original author is not.
        let senders = Set(store.messages.lazy.filter {
            $0.accountID == chat.accountID && $0.chatID == chat.chatID
                && !$0.isOutgoing && $0.senderID != userID && !$0.senderID.isEmpty
        }.map { $0.senderID.rawValue })
        return senders.count == 1 ? senders.first : nil
    }

    public func hydrateChatListDraftPreviews(for userID: UserID) async {
        let accountID = AccountID(userID.rawValue)
        guard let list = chatListStores[accountID] else { return }
        for chat in list.chats.prefix(500) {
            guard !Task.isCancelled, authorizesLocalChatProjection(userID, chat: chat),
                  chatListStores[accountID] === list else { return }
            let key = ConversationKey(accountID: accountID, chatID: chat.chatID)
            if let current = authorizedCachedMessagingStore(for: userID, chat: chat),
               draftProjectionRevisions[key] != nil || current.phase == .ready || current.phase == .empty {
                list.updateDraftPreview(chatID: chat.chatID, text: current.draft)
                continue
            }
            let revision = draftProjectionRevisions[key]
            let draft = try? await database.draft(accountID: accountID, chatID: chat.chatID)
            guard !Task.isCancelled, authorizesLocalChatProjection(userID, chat: chat),
                  chatListStores[accountID] === list else { return }
            guard draftProjectionRevisions[key] == revision else { continue }
            if let current = authorizedCachedMessagingStore(for: userID, chat: chat),
               current.phase == .ready || current.phase == .empty {
                list.updateDraftPreview(chatID: chat.chatID, text: current.draft)
                continue
            }
            list.updateDraftPreview(chatID: chat.chatID, text: draft)
        }
    }

    private func authorizedCachedMessagingStore(for userID: UserID, chat: ChatSummary) -> MessagingStore? {
        guard authorizesLocalChatProjection(userID, chat: chat) else { return nil }
        let key = ConversationKey(accountID: chat.accountID, chatID: chat.chatID)
        let context = MessagingContext(accountID: chat.accountID, chatID: chat.chatID,
                                       currentUserID: userID, chatKind: chat.kind, role: chat.role)
        guard messagingStoreContexts[key] == context,
              let store = messagingStores[key], !store.isRevoked else { return nil }
        return store
    }

    private func authorizesLocalAccount(_ userID: UserID) -> Bool {
        guard !isTerminatingSession, !isPrivacyCleanupBlocked,
              case let .authenticated(profile) = authStore.route, profile.userID == userID else { return false }
        return true
    }

    private func authorizesLocalChatProjection(_ userID: UserID, chat: ChatSummary) -> Bool {
        chat.accountID == AccountID(userID.rawValue) && !chat.chatID.isEmpty && authorizesLocalAccount(userID)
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
            verifiedConversationPeers[key] = nil
            draftProjectionRevisions[key] = UUID()
            chatListStores[accountID]?.updateDraftPreview(chatID: chatID, text: nil)
            // A destination can retain this exact reference after the
            // server-authoritative kind/role changes. Cancellation is
            // reversible from that caller's point of view; revocation is not.
            stale.revoke()
            if audioPlaybackSessions[userID]?.current?.destination.chatID == chatID {
                audioPlaybackSessions[userID]?.close()
            }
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
            specialMediaAPI = nil
            if let developmentLocalMessagingLab {
                remote = developmentLocalMessagingLab
                messageCache = database
                draftStore = database
            } else {
                remote = DevelopmentPreviewMessagingAPI()
                messageCache = developmentPreviewMessagePersistence
                draftStore = developmentPreviewMessagePersistence
            }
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
            scheduleAccountPersistenceTask {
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
        store.onDraftChanged = { [weak self, weak store] text in
            guard let self, let store, !store.isRevoked,
                  self.authorizesLocalChatProjection(userID, chat: chat),
                  self.messagingStores[key] === store,
                  self.messagingStoreContexts[key] == context else { return }
            self.draftProjectionRevisions[key] = UUID()
            self.chatListStores[accountID]?.updateDraftPreview(chatID: chatID, text: text)
        }
        messagingStores[key] = store
        messagingStoreContexts[key] = context
        touchMessagingStore(key)
        evictInactiveMessagingStores(excluding: key)
        resumePendingRealtimeReconciliation(accountID: accountID)
        return store
    }

    /// Resume queued work without opening each conversation. A fresh complete
    /// chat projection supplies current kind/membership before composing senders.
    public func resumePendingOutbox() {
        guard case let .authenticated(profile) = authStore.route else { return }
        scheduleOutboxRecovery(accountID: AccountID(profile.userID.rawValue), refreshChats: true)
    }

    private func didRefreshOutboxChatProjection(accountID: AccountID) {
        outboxProjectionGenerations[accountID] = UUID()
        scheduleOutboxRecovery(accountID: accountID, refreshChats: false)
    }

    private func scheduleOutboxRecovery(accountID: AccountID, refreshChats: Bool) {
        guard outboxRecoveryGenerations[accountID] == nil else { return }
        #if DEBUG
        // Normal visual fixtures remain disposable and never read the real DB
        // as their messaging cache. The lab explicitly opts into the isolated DB.
        guard !isDevelopmentPreview || developmentLocalMessagingLab != nil else { return }
        #endif
        let generation = UUID()
        outboxRecoveryGenerations[accountID] = generation
        scheduleAccountPersistenceTask { @MainActor [weak self] in
            guard let self else { return }
            var projectionChanged = false
            defer {
                if self.outboxRecoveryGenerations[accountID] == generation {
                    self.outboxRecoveryGenerations[accountID] = nil
                    if projectionChanged {
                        self.scheduleOutboxRecovery(accountID: accountID, refreshChats: false)
                    }
                }
            }
            @MainActor func isCurrent() -> Bool {
                guard !Task.isCancelled,
                      self.outboxRecoveryGenerations[accountID] == generation,
                      self.mandatoryUpdateRequirement == nil,
                      !self.isTerminatingSession, !self.isPrivacyCleanupBlocked,
                      case let .authenticated(profile) = self.authStore.route
                else { return false }
                return profile.userID.rawValue == accountID.rawValue
            }
            guard isCurrent() else { return }
            do {
                let pending = try await self.database.pendingOutboxChatIDs(accountID: accountID)
                guard isCurrent(), !pending.isEmpty else { return }
                let userID = UserID(accountID.rawValue)
                if refreshChats {
                    let list = self.chatListStore(for: userID)
                    let previousProjection = self.outboxProjectionGenerations[accountID]
                    let refreshed = await list.reconcileAuthoritatively()
                    guard isCurrent() else { return }
                    guard refreshed else {
                        // Another refresh may have superseded ours and already
                        // published its callback while this discovery was busy.
                        projectionChanged = self.outboxProjectionGenerations[accountID]
                            != previousProjection
                        return
                    }
                }
                let projection = self.outboxProjectionGenerations[accountID]
                for chatID in pending {
                    guard isCurrent() else { return }
                    let chat = try await self.database.chat(accountID: accountID, chatID: chatID)
                    guard isCurrent() else { return }
                    guard self.outboxProjectionGenerations[accountID] == projection else {
                        // A newer authoritative snapshot arrived during the DB
                        // await. Re-read instead of composing a stale sender.
                        projectionChanged = true
                        return
                    }
                    guard let chat else {
                        self.revokeMessagingStore(for: userID, chatID: chatID)
                        continue
                    }
                    let store = self.messagingStore(for: userID, chat: chat)
                    store.resumeOutbox()
                }
            } catch {
                // The durable queue is retained. A later foreground, reconnect
                // or successful chat refresh retries discovery without data loss.
            }
        }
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

    /// One persistent player for the current authenticated account owner.
    public func audioPlaybackSession(for userID: UserID) -> NexusAudioPlaybackSession {
        // Selecting another authenticated owner is an immediate privacy/audio
        // focus boundary, even when account switching does not perform logout.
        let previousOwners = audioPlaybackSessions.keys.filter { $0 != userID }
        for previousOwner in previousOwners {
            audioPlaybackSessions.removeValue(forKey: previousOwner)?.revoke()
        }
        if let session = audioPlaybackSessions[userID], !session.isRevoked { return session }
        let session = NexusAudioPlaybackSession(accountID: AccountID(userID.rawValue))
        audioPlaybackSessions[userID] = session
        return session
    }

    private func revokeAudioPlaybackSessions() {
        for session in audioPlaybackSessions.values { session.revoke() }
        audioPlaybackSessions.removeAll()
    }

    /// Revokes a conversation that disappeared from an authoritative complete
    /// chat-list snapshot, including playback retained outside its destination.
    public func revokeMessagingStore(
        for userID: UserID,
        chatID: ChatID
    ) {
        let accountID = AccountID(userID.rawValue)
        let key = ConversationKey(accountID: accountID, chatID: chatID)
        audioPlaybackSessions[userID]?.revoke(chatID: chatID)
        verifiedConversationPeers[key] = nil
        draftProjectionRevisions[key] = UUID()
        chatListStores[accountID]?.updateDraftPreview(chatID: chatID, text: nil)
        messagingStores.removeValue(forKey: key)?.revoke()
        messagingStoreContexts.removeValue(forKey: key)
        messagingStoreAccess.removeValue(forKey: key)
        let database = database
        scheduleAccountPersistenceTask {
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
        let localeGeneration: NexusLocaleAccountGeneration?
        let initialProfile: UserProfile?
        if case let .authenticated(profile) = authStore.route,
           profile.userID == userID
        {
            initialProfile = profile
            localeGeneration = localeSession.activate(
                accountID: userID.rawValue
            )
        } else {
            initialProfile = nil
            // A caller may prepare an off-screen store, but doing so grants no
            // presentation authority and must not synchronously relocalize the
            // currently authenticated account's shell.
            localeGeneration = nil
        }
        if let existing = profileStores[accountID],
           profileStoreLocaleGenerations[accountID] == localeGeneration
        {
            return existing
        }
        if let stale = profileStores.removeValue(forKey: accountID) {
            stale.cancel()
        }
        profileStoreLocaleGenerations[accountID] = localeGeneration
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
            preferences: UserDefaultsProfilePreferences(
                suiteName: languagePreferences.suiteName
            ),
            dataManager: ProfileDataOwnershipManager(database: database),
            currentDeviceName: deviceName,
            accountID: userID,
            initialProfile: initialProfile,
            onProfileChanged: { [weak self] profile in
                guard let self,
                      let localeGeneration,
                      self.isCurrentProfilePreferenceCallback(
                        accountID: accountID,
                        generation: localeGeneration
                      )
                else { return }
                self.persistCurrentProfileProjection(
                    profile,
                    accountID: accountID,
                    localeGeneration: localeGeneration
                )
            },
            onAppearanceChanged: { [weak self] appearance in
                guard let self,
                      let localeGeneration,
                      self.isCurrentProfilePreferenceCallback(
                        accountID: accountID,
                        generation: localeGeneration
                      )
                else { return }
                self.profileAppearance = appearance
            },
            onLanguageChanged: { [weak self] language in
                guard let self,
                      let localeGeneration,
                      self.isCurrentProfilePreferenceCallback(
                        accountID: accountID,
                        generation: localeGeneration
                      ),
                      let language = NexusLanguage(
                          rawValue: language.rawValue
                      )
                else { return }
                self.localeSession.applyAccountLanguage(
                    language,
                    accountID: userID.rawValue,
                    generation: localeGeneration
                )
            }
        )
        if let lookup = appLockStartupPrefetch.take(for: accountID) {
            _ = store.installAppLockStartupLookup(lookup)
        }
        if let initialProfile {
            // Account-local preferences must not depend on another successful
            // profile request during an offline or slow launch.
            store.loadPreferences()
            // A successful OTP can establish an exact user ID before the
            // canonical profile body becomes available. Do not leave that
            // deliberately minimal projection on screen until Settings is
            // opened; hydrate it in the background without delaying entry.
            if initialProfile.username.isEmpty
                || initialProfile.displayName.isEmpty
            {
                store.refreshProfile()
            }
        }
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
            // Installing fixture data cancels earlier work. Preferences still
            // use the real isolated store and must load after that reset.
            store.loadPreferences()
        }
        #endif
        profileStores[accountID] = store
        resumePendingRealtimeReconciliation(accountID: accountID)
        return store
    }

    /// Profile preference work can finish after an A -> B account switch or
    /// after a fresh generation for the same account has been installed. UI
    /// presentation must accept only the exact currently authenticated
    /// account/generation pair; retaining an old `ProfileStore` is not
    /// authority to mutate the active shell.
    private func isCurrentProfilePreferenceCallback(
        accountID: AccountID,
        generation: NexusLocaleAccountGeneration
    ) -> Bool {
        guard profileStoreLocaleGenerations[accountID] == generation,
              localeSession.activeAccountID == accountID.rawValue,
              case let .authenticated(profile) = authStore.route
        else { return false }
        return profile.userID.rawValue == accountID.rawValue
    }

    /// Keeps the offline account projection in sync with the canonical
    /// `/users/me` result without making profile presentation wait for a
    /// Keychain write. The exact active account and locale generation are
    /// checked on both sides of the asynchronous read.
    private func persistCurrentProfileProjection(
        _ profile: UserProfile,
        accountID: AccountID,
        localeGeneration: NexusLocaleAccountGeneration
    ) {
        #if DEBUG
        guard !isDevelopmentPreview else { return }
        #endif
        guard let projection = ProfileCredentialCacheProjection(
            profile: profile,
            accountID: accountID
        ) else { return }
        // Every newer task waits for its predecessor. An older write may
        // finish, but it can never become the final durable value; intermediate
        // publications are coalesced by the exact latest ID below.
        let previousTask = profileProjectionPersistenceTasks[accountID]
        guard let ticket = profileProjectionPersistenceState.begin(
            projection: projection,
            localeGeneration: localeGeneration,
            hasInFlightTask: previousTask != nil
        ) else { return }
        let vault = vault
        let task = Task { @MainActor [weak self] in
            await previousTask?.value
            var didPersist = false
            defer {
                self?.finishProfileProjectionPersistence(
                    ticket: ticket,
                    didPersist: didPersist
                )
            }
            guard let self,
                  !Task.isCancelled,
                  self.profileProjectionPersistenceState.isLatest(ticket),
                  self.isCurrentProfilePreferenceCallback(
                    accountID: accountID,
                    generation: localeGeneration
                  )
            else { return }
            do {
                let accounts = try await vault.accounts()
                guard !Task.isCancelled,
                      self.profileProjectionPersistenceState.isLatest(ticket),
                      self.isCurrentProfilePreferenceCallback(
                        accountID: accountID,
                        generation: localeGeneration
                      )
                else { return }
                let addedAt = accounts.first {
                    $0.accountID == accountID
                }?.addedAt ?? Date()
                try await vault.save(projection.storedAccount(addedAt: addedAt))
                didPersist = true
            } catch {
                // The live profile remains usable; the next authoritative
                // refresh or bootstrap can retry this optional offline cache.
            }
        }
        profileProjectionPersistenceTasks[accountID] = task
        accountPersistenceTasks[ticket.id] = task
    }

    private func finishProfileProjectionPersistence(
        ticket: ProfileCredentialCachePersistenceTicket,
        didPersist: Bool
    ) {
        accountPersistenceTasks[ticket.id] = nil
        guard profileProjectionPersistenceState.isLatest(ticket)
        else { return }
        profileProjectionPersistenceTasks[ticket.accountID] = nil
        profileProjectionPersistenceState.finish(ticket, didPersist: didPersist)
    }

    private func resetProfileProjectionPersistenceState() {
        profileProjectionPersistenceTasks.removeAll()
        profileProjectionPersistenceState.reset()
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

    /// Real accounts read the authenticated server feed. The isolated development preview owns its local fixtures.
    public func feedStore(for profile: UserProfile) -> NexusFeedStore {
        let accountID = AccountID(profile.userID.rawValue)
        let context = FeedContext(accountID: accountID.rawValue, userID: profile.userID.rawValue, displayName: profile.displayName)
        guard authorizesLocalAccount(profile.userID) else { return NexusFeedStore(repository: FeedUnavailableRepository(context: context)) }
        if let existing = feedStores[accountID], !existing.isRevoked { return existing }
        let repository: any FeedRepository
        #if DEBUG
        if isDevelopmentPreview {
            if let root = developmentContentRoot {
                let preview = FeedContext(accountID: accountID.rawValue, userID: profile.userID.rawValue,
                                          displayName: profile.displayName, roles: [.init(role: .administrator)])
                repository = RustFeedRepository(context: preview, directoryURL: root.appendingPathComponent("feed", isDirectory: true),
                                                seedPosts: FeedFixtures.posts())
            } else {
                repository = FeedUnavailableRepository(context: context)
            }
        } else {
            repository = authenticatedFeedRepository(context: context, owner: profile.userID)
        }
        #else
        repository = authenticatedFeedRepository(context: context, owner: profile.userID)
        #endif
        let store = NexusFeedStore(repository: repository)
        feedStores[accountID] = store
        return store
    }

    private func authenticatedFeedRepository(context: FeedContext, owner: UserID) -> any FeedRepository {
        let generation = accountStoreGeneration
        return AuthenticatedFeed.makeRepository(
            context: context,
            client: client,
            database: database,
            activeAccountID: { [vault] in try await vault.activeAccountID() },
            isCurrent: { [weak self] in
                guard let self else { return false }
                return self.accountStoreGeneration == generation && self.mandatoryUpdateRequirement == nil && self.authorizesLocalAccount(owner)
            }
        )
    }

    #if DEBUG
    private var developmentContentRoot: URL? {
        #if targetEnvironment(simulator)
        let process = ProcessInfo.processInfo
        guard isDevelopmentPreview,
              process.arguments.contains("--nexus-ui-preview"),
              process.arguments.contains("--nexus-ui-auth-signed-out"),
              process.environment["NEXUS_UI_TEST_PREVIEW"] == "1",
              process.environment["NEXUS_UI_TEST_AUTH_MODE"] == "signed-out",
              let rawID = process.environment["NEXUS_UI_TEST_AUTH_RUN_ID"],
              let runID = UUID(uuidString: rawID) else { return nil }
        return FileManager.default.temporaryDirectory.appendingPathComponent(
            "NexusUIAuth-" + runID.uuidString.lowercased(), isDirectory: true
        )
        #else
        return nil
        #endif
    }
    #endif

    public func storiesStore(for userID: UserID) -> NexusStoriesStore {
        let accountID = AccountID(userID.rawValue)
        if let existing = storyStores[accountID] { return existing }
        let api: any NexusStoriesAPI
        #if DEBUG
        if isDevelopmentPreview {
            if developmentLocalMessagingLab != nil, let root = developmentContentRoot {
                api = DevelopmentLocalStoriesAPI(
                    currentUserID: userID.rawValue,
                    storageURL: root.appendingPathComponent("local-stories.json")
                )
            } else {
                api = DevelopmentPreviewStoriesAPI(currentUserID: userID.rawValue)
            }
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
        let preferenceKey = "nexus.stories.hidden.v1." + userID.rawValue
        let preferences = languagePreferences.suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        let hidden = NexusAccountIdentifierPolicy.isValid(userID.rawValue)
            ? Set((preferences.stringArray(forKey: preferenceKey) ?? []).prefix(500)) : []
        let preferenceGeneration = UUID()
        storyPreferenceGenerations[accountID] = preferenceGeneration
        let store = NexusStoriesStore(
            currentUserID: userID.rawValue,
            api: api,
            publishingCapabilities: StoryPublishingCapabilities(
                allowsTextStories:
                    storyRoute == .native || storyRoute == .canary
            ),
            hiddenGroupIDs: hidden,
            onHiddenGroupsChange: { [weak self] ids in
                guard let self, !self.isTerminatingSession, !self.isPrivacyCleanupBlocked,
                      case let .authenticated(profile) = self.authStore.route,
                      profile.userID == userID,
                      NexusAccountIdentifierPolicy.isValid(userID.rawValue),
                      self.storyPreferenceGenerations[accountID] == preferenceGeneration,
                      self.storyStores[accountID]?.isRevoked == false else { return }
                preferences.set(ids.sorted(), forKey: preferenceKey)
            }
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

    func navigationRestorationPersistencePermit(
        for userID: UserID
    ) -> AppNavigationRestorationPersistencePermit? {
        guard !isTerminatingSession,
              !isPrivacyCleanupBlocked,
              case let .authenticated(profile) = authStore.route,
              profile.userID == userID
        else { return nil }
        return navigationRestorationPersistenceLane.permit(
            for: AccountID(userID.rawValue)
        )
    }

    private func requireOutgoingCallAdmission() throws {
        guard NexusOutgoingCallAdmissionPolicy.isAllowed(
            hasMandatoryUpdate: mandatoryUpdateRequirement != nil,
            isTerminatingSession: isTerminatingSession,
            isPrivacyCleanupBlocked: isPrivacyCleanupBlocked
        ) else { throw NexusOutgoingCallError.unavailable }
    }

    private func recordOutgoingCallSideEffectAttemptForTesting() {
        #if DEBUG
        // Called immediately before the first resolver/runtime side effect.
        outgoingCallSideEffectAttemptsForTesting += 1
        #endif
    }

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
        try requireOutgoingCallAdmission()
        #if os(iOS)
        guard rollout.nativeCalls, let callRuntime else {
            throw NexusOutgoingCallError.unavailable
        }
        recordOutgoingCallSideEffectAttemptForTesting()
        let target: OutgoingCallTarget
        do {
            target = try await outgoingCallTargetResolver.resolve(
                chatID: chat.chatID.rawValue,
                currentUserID: currentUserID.rawValue,
                accountID: AccountID(currentUserID.rawValue)
            )
        } catch {
            throw NexusOutgoingCallError.unsupportedConversation
        }
        // The authoritative resolver suspends. Re-prove admission before it
        // can turn a now-terminating/privacy-blocked account into CallKit work.
        try requireOutgoingCallAdmission()
        _ = try await callRuntime.startOutgoing(
            peerID: target.peerID,
            peerLabel: target.displayName,
            chatID: target.chatID,
            video: video
        )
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
        try await verifiedConversationPeer(in: chat, currentUserID: currentUserID, matching: nil)
    }

    private func verifiedConversationPeer(
        in chat: ChatSummary, currentUserID: UserID, matching peer: String?
    ) async throws -> String {
        guard chat.kind == .personal, authorizesLocalChatProjection(currentUserID, chat: chat) else {
            throw NexusOutgoingCallError.unsupportedConversation
        }
        let generation = accountStoreGeneration
        let target = try await outgoingCallTargetResolver.resolve(
            chatID: chat.chatID.rawValue,
            currentUserID: currentUserID.rawValue,
            accountID: AccountID(currentUserID.rawValue), matchingPeer: peer
        )
        guard generation == accountStoreGeneration,
              authorizesLocalChatProjection(currentUserID, chat: chat) else {
            throw NexusOutgoingCallError.unsupportedConversation
        }
        let key = ConversationKey(accountID: chat.accountID, chatID: chat.chatID)
        let context = MessagingContext(accountID: chat.accountID, chatID: chat.chatID,
                                       currentUserID: currentUserID, chatKind: chat.kind, role: chat.role)
        let verified = VerifiedConversationPeer(context: context, confirmed: target.peerID.rawValue, previous: verifiedConversationPeers[key])
        verifiedConversationPeers[key] = verified
        guard let peerID = verified.peerID else { throw NexusOutgoingCallError.unsupportedConversation }
        return peerID
    }

    /// A history row already carries the server-authored peer identifier, so
    /// redial does not reuse a stale call_id and does not invent a chat id.
    public func repeatCall(
        _ record: CallHistoryRecord,
        video: Bool
    ) async throws {
        try requireOutgoingCallAdmission()
        #if os(iOS)
        guard rollout.nativeCalls, let callRuntime else {
            throw NexusOutgoingCallError.unavailable
        }
        recordOutgoingCallSideEffectAttemptForTesting()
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
        try requireOutgoingCallAdmission()
        #if os(iOS)
        guard rollout.nativeCalls, let callRuntime else {
            throw NexusOutgoingCallError.unavailable
        }
        recordOutgoingCallSideEffectAttemptForTesting()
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
        guard authorizesLocalAccount(currentUserID) else { throw NexusOutgoingCallError.unsupportedConversation }
        let accountID = AccountID(currentUserID.rawValue)
        let generation = accountStoreGeneration
        let chat = try await personalChatService.findOrCreate(
            peerID: peerID,
            accountID: accountID
        )
        guard generation == accountStoreGeneration else { throw NexusOutgoingCallError.unsupportedConversation }
        _ = try await verifiedConversationPeer(in: chat, currentUserID: currentUserID, matching: peerID)
        guard generation == accountStoreGeneration, authorizesLocalChatProjection(currentUserID, chat: chat)
        else { throw NexusOutgoingCallError.unsupportedConversation }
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
        guard mandatoryUpdateRequirement == nil,
              !isTerminatingSession,
              !isPrivacyCleanupBlocked
        else { return }
        let attempt = beginSessionSynchronization(.notification)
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
        guard NexusApplicationReleasePolicy
                  .productionMessagePushEnrollmentEnabled,
              mandatoryUpdateRequirement == nil,
              !isTerminatingSession,
              !isPrivacyCleanupBlocked
        else { return }
        Task { [pushRegistration] in
            await pushRegistration.updateFCMRegistrationToken(token)
        }
    }

    /// Resolves foreground presentation from local account/session state only.
    /// The Keychain read is actor-isolated but contains no network work. Any
    /// eligible REST reconciliation is scheduled separately and never delays
    /// UNUserNotificationCenter's presentation completion.
    public func receiveForegroundRemoteNotification(
        _ userInfo: [AnyHashable: Any]
    ) async -> NexusForegroundNotificationPresentation {
        guard !Task.isCancelled,
              mandatoryUpdateRequirement == nil,
              !isTerminatingSession,
              !isPrivacyCleanupBlocked
        else { return .none }

        let payload = NexusPushPayloadParser.parse(userInfo)
        guard let claimedAccountID = NexusNotificationAccountPolicy
            .claimedAccountID(payload: payload),
              let expectedSession = backgroundNotificationSessionSnapshot,
              expectedSession.accountID == claimedAccountID
        else { return .none }

        guard !Task.isCancelled,
              let credential = try? await vault.activeCredential(),
              !Task.isCancelled,
              credential.accountID == claimedAccountID,
              backgroundNotificationSessionSnapshot == expectedSession,
              NexusNotificationAccountPolicy.authorizedAccountID(
                  payload: payload,
                  authenticatedAccountID: backgroundNotificationAccountID,
                  credentialAccountID: credential.accountID
              ) == claimedAccountID
        else { return .none }

        let chat = authoritativeForegroundNotificationChat(
            payload: payload,
            accountID: claimedAccountID
        )
        let presentation = NexusForegroundNotificationPolicy.presentation(
            payload: payload,
            authenticatedAccountID: claimedAccountID,
            credentialAccountID: credential.accountID,
            visibleChatID: visibleForegroundNotificationChatID(
                payload: payload,
                accountID: claimedAccountID
            ),
            authoritativeChatIsMuted: chat?.isMuted,
            authoritativeCategoryIsEnabled:
                authoritativeForegroundNotificationCategoryEnabled(
                    payload: payload,
                    accountID: claimedAccountID,
                    chat: chat
                )
        )

        if !Task.isCancelled,
           let request = NexusBackgroundNotificationRequest(payload: payload)
        {
            scheduleForegroundNotificationReconciliation(
                request,
                expectedSession: expectedSession,
                expectedCredential: NexusBackgroundNotificationCredentialContext(
                    accountID: credential.accountID,
                    refreshToken: credential.tokenPair.refreshToken
                )
            )
        }
        return presentation
    }

    public func receiveRemoteNotification(
        _ userInfo: [AnyHashable: Any],
        openedBySystemTap: Bool
    ) {
        guard mandatoryUpdateRequirement == nil else { return }
        let payload = NexusPushPayloadParser.parse(userInfo)
        guard let claimedAccountID = NexusNotificationAccountPolicy
            .claimedAccountID(payload: payload)
        else { return }
        guard let route = NexusNotificationRouteParser.route(
            for: payload,
            openedBySystemTap: openedBySystemTap
        ) else { return }
        guard let expectedSession = backgroundNotificationSessionSnapshot,
              expectedSession.accountID == claimedAccountID
        else { return }
        Task { [weak self, vault] in
            guard let credential = try? await vault.activeCredential(),
                  credential.accountID == claimedAccountID
            else {
                return
            }
            await MainActor.run {
                guard let self,
                      self.backgroundNotificationSessionSnapshot
                          == expectedSession,
                      NexusNotificationAccountPolicy.authorizedAccountID(
                          payload: payload,
                          authenticatedAccountID:
                              self.backgroundNotificationAccountID,
                          credentialAccountID: credential.accountID
                      ) == claimedAccountID
                else { return }
                self.enqueue(
                    route,
                    source: .notificationTap,
                    accountID: claimedAccountID
                )
            }
        }
    }

    /// Handles a silent/background APNs delivery without creating a
    /// navigation intent. The push is only an invalidation signal: data is
    /// accepted after the existing authenticated REST stores report an
    /// authoritative completion for the exact current account.
    public func receiveBackgroundRemoteNotification(
        _ userInfo: [AnyHashable: Any]
    ) async -> NexusBackgroundNotificationResult {
        guard mandatoryUpdateRequirement == nil,
              !isTerminatingSession,
              !isPrivacyCleanupBlocked,
              let request = NexusBackgroundNotificationRequest(
                  payload: NexusPushPayloadParser.parse(userInfo)
              )
        else { return .noData }

        return await backgroundNotificationProcessor.process(
            request: request,
            authenticatedSession: { [weak self] in
                self?.backgroundNotificationSessionSnapshot
            },
            credentialContext: { [vault] in
                guard let credential = try await vault.activeCredential()
                else { return nil }
                return NexusBackgroundNotificationCredentialContext(
                    accountID: credential.accountID,
                    refreshToken: credential.tokenPair.refreshToken
                )
            },
            reconcile: { [weak self] in
                guard let self else { return false }
                return await self.reconcileBackgroundNotification(request)
            }
        )
    }

    private var backgroundNotificationAccountID: AccountID? {
        guard mandatoryUpdateRequirement == nil,
              !isTerminatingSession,
              !isPrivacyCleanupBlocked,
              case let .authenticated(profile) = authStore.route
        else { return nil }
        return AccountID(profile.userID.rawValue)
    }

    private var backgroundNotificationSessionSnapshot:
        NexusSessionSynchronizationAttempt?
    {
        guard backgroundNotificationAccountID != nil else { return nil }
        return sessionSynchronizationState.snapshot(
            .notification,
            route: authStore.route
        )
    }

    private func visibleForegroundNotificationChatID(
        payload: NexusPushPayload,
        accountID: AccountID
    ) -> String? {
        guard payload.isMessageNotification,
              let chatID = NexusNotificationAccountPolicy.boundedIdentifier(
                  payload.chatID
              ),
              messagingStores[ConversationKey(
                  accountID: accountID,
                  chatID: ChatID(chatID)
              )]?.isPresentationActive == true
        else { return nil }
        return chatID
    }

    /// Per-chat mute is used only after a successful authoritative chat-list
    /// read and outside the optimistic mutation window. A cached/default or
    /// in-flight value can render offline UI but cannot silently suppress a
    /// foreground notification.
    private func authoritativeForegroundNotificationChat(
        payload: NexusPushPayload,
        accountID: AccountID
    ) -> ChatSummary? {
        guard payload.isMessageNotification,
              let chatID = NexusNotificationAccountPolicy.boundedIdentifier(
                  payload.chatID
              ),
              let store = chatListStores[accountID],
              store.dataOrigin == .remote,
              let chat = store.chats.first(where: {
                  $0.accountID == accountID
                      && $0.chatID == ChatID(chatID)
              }),
              store.mutationAvailability(.mute, for: chat) != .inProgress
        else { return nil }
        return chat
    }

    private func authoritativeForegroundNotificationCategoryEnabled(
        payload: NexusPushPayload,
        accountID: AccountID,
        chat: ChatSummary?
    ) -> Bool? {
        let category: NotificationCategory?
        if payload.isCallNotification {
            category = .calls
        } else if payload.isMessageNotification {
            if payload.notificationReason == "direct_mention"
                || payload.notificationReason == "reply_mention"
                || payload.event == "reply_mention"
            {
                category = .mentions
            } else {
                category = switch chat?.kind {
                case .channel: .channels
                case .personal, .secret, .group, .saved: .messages
                case .unknown, nil: nil
                }
            }
        } else {
            category = nil
        }

        guard let category,
              let store = notificationSettingsStores[accountID],
              store.phase == .loaded,
              store.source == .remote,
              !store.isSaving,
              store.warningMessage == nil,
              store.errorMessage == nil
        else { return nil }
        return store.settings.isEnabled(category)
    }

    private func scheduleForegroundNotificationReconciliation(
        _ request: NexusBackgroundNotificationRequest,
        expectedSession: NexusSessionSynchronizationAttempt,
        expectedCredential: NexusBackgroundNotificationCredentialContext
    ) {
        let broadRequest = request.broadeningChatScope
        foregroundNotificationReconciliationQueue.enqueue(
            stableKey: request.retainsCompletedReplay
                ? request.replayKey : nil,
            operation: { [weak self] in
                await self?.performForegroundNotificationReconciliation(
                    request,
                    expectedSession: expectedSession,
                    expectedCredential: expectedCredential
                )
            },
            overflowOperation: { [weak self] in
                await self?.performForegroundNotificationReconciliation(
                    broadRequest,
                    expectedSession: expectedSession,
                    expectedCredential: expectedCredential
                )
            }
        )
    }

    private func performForegroundNotificationReconciliation(
        _ request: NexusBackgroundNotificationRequest,
        expectedSession: NexusSessionSynchronizationAttempt,
        expectedCredential: NexusBackgroundNotificationCredentialContext
    ) async {
        guard !Task.isCancelled,
              backgroundNotificationSessionSnapshot == expectedSession,
              let credential = try? await vault.activeCredential(),
              NexusBackgroundNotificationCredentialContext(
                  accountID: credential.accountID,
                  refreshToken: credential.tokenPair.refreshToken
              ) == expectedCredential,
              !Task.isCancelled,
              backgroundNotificationSessionSnapshot == expectedSession
        else { return }

        _ = await reconcileBackgroundNotification(request)

        // A session/account switch cancels its stores, while this final
        // boundary prevents late work from being retained as current.
        guard !Task.isCancelled,
              backgroundNotificationSessionSnapshot == expectedSession,
              let current = try? await vault.activeCredential(),
              NexusBackgroundNotificationCredentialContext(
                  accountID: current.accountID,
                  refreshToken: current.tokenPair.refreshToken
              ) == expectedCredential
        else { return }
    }

    private func cancelForegroundNotificationReconciliation() {
        foregroundNotificationReconciliationQueue.cancelAll()
    }

    private func reconcileBackgroundNotification(
        _ request: NexusBackgroundNotificationRequest
    ) async -> Bool {
        guard backgroundNotificationAccountID == request.accountID,
              case let .authenticated(profile) = authStore.route,
              profile.userID.rawValue == request.accountID.rawValue
        else { return false }

        var attemptedAuthoritativeRead = false
        var allAuthoritativeReadsSucceeded = true

        if request.plan.refreshesChats {
            attemptedAuthoritativeRead = true
            let store = chatListStores[request.accountID]
                ?? chatListStore(for: profile.userID)
            if !(await store.reconcileAuthoritatively()) {
                allAuthoritativeReadsSucceeded = false
            }
            guard backgroundNotificationAccountID == request.accountID else {
                return false
            }
        }

        if request.plan.refreshesMessages {
            let requestedChatID = request.chatID.map { ChatID($0) }
            let stores: [MessagingStore] = messagingStores.compactMap {
                key, store -> MessagingStore? in
                guard key.accountID == request.accountID,
                      requestedChatID == nil || key.chatID == requestedChatID,
                      store.isPresentationActive
                else { return nil }
                return store
            }
            for store in stores {
                attemptedAuthoritativeRead = true
                if !(await store.reconcileAuthoritatively()) {
                    allAuthoritativeReadsSucceeded = false
                }
                guard backgroundNotificationAccountID == request.accountID
                else { return false }
            }
        }

        return attemptedAuthoritativeRead && allAuthoritativeReadsSucceeded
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
        guard mandatoryUpdateRequirement == nil,
              !isTerminatingSession,
              !isPrivacyCleanupBlocked
        else { return }
        let attempt = beginSessionSynchronization(.call)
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
        guard mandatoryUpdateRequirement == nil,
              !isTerminatingSession,
              !isPrivacyCleanupBlocked
        else { return }
        let attempt = beginSessionSynchronization(.mainRealtime)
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
            && !isPrivacyCleanupBlocked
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
            scheduleOutboxRecovery(accountID: accountID, refreshChats: true)
        case .recovering:
            presentMainRealtimeRecoveryNotice()
        case .sessionRevoked:
            await handleRealtimeSessionRevocation(
                sessionID: accountID.rawValue
            )
        }
    }

    /// Turns a durable WS event into a persistent REST-reconciliation marker
    /// and cursor in one SQLite transaction. A bounded future event is ACKed
    /// only after conservative invalidations and payload-free quarantine
    /// evidence commit with that cursor. Malformed or account-mismatched known
    /// envelopes still fail closed.
    private func commitMainRealtimeEvent(
        _ event: RealtimeDurableEvent,
        accountID: AccountID,
        synchronizationAttempt: NexusSessionSynchronizationAttempt
    ) async throws -> RealtimeEventCommitOutcome {
        guard isAuthorizedMainRealtimeCallback(
            synchronizationAttempt,
            accountID: accountID
        ) else { throw CancellationError() }
        let commitPlan = try MainRealtimeDurableCommitPlan(
            event: event,
            accountID: accountID
        )
        let applied = try await database.commitRealtimeEvent(
            accountID: accountID,
            eventID: EventID(event.metadata.eventID),
            cursor: event.metadata.cursor,
            pendingReconciliationScopes: commitPlan.scopes,
            quarantineEvidence: commitPlan.quarantineEvidence
        )
        guard isAuthorizedMainRealtimeCallback(
            synchronizationAttempt,
            accountID: accountID
        ) else { throw CancellationError() }
        if applied, commitPlan.quarantineEvidence != nil {
            schedulePendingRealtimeReconciliation(
                scopes: commitPlan.scopes,
                accountID: accountID
            )
        }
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

        let resetScopes: Set<DurableRealtimeReconciliationScope>?
        let reconciledCursor: Int64?
        switch control {
        case let .replayResetRequired(reset):
            resetScopes = Set(reset.scopes.map {
                DurableRealtimeReconciliationScope($0.rawValue)
            })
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

    private func establishAccountLogoutWriteQuarantine(
        _ accountID: AccountID
    ) -> Bool {
        #if DEBUG
        guard !accountLogoutCleanupTestFaults.contains(.quarantineInstall)
        else { return false }
        #endif
        return database.quarantineAccountWritesForLogout(accountID)
    }

    private func clearAccountLogoutCleanupJournal() throws {
        #if DEBUG
        guard !accountLogoutCleanupTestFaults.contains(.journalClear) else {
            throw NexusError.invariantViolation(
                "Injected account logout journal finalization failure"
            )
        }
        #endif
        try accountLogoutCleanupJournal.clear()
    }

    public func logout() {
        guard !isTerminatingSession,
              !isPrivacyCleanupBlocked,
              case let .authenticated(profile) = authStore.route
        else { return }
        let accountID = AccountID(profile.userID.rawValue)
        let userID = profile.userID.rawValue
        do {
            try accountLogoutCleanupJournal.record(
                try AccountLogoutCleanupMarker(
                    userID: userID,
                    requestedAt: Date()
                )
            )
        } catch {
            presentStartupWarning(
                "Защищённый журнал выхода недоступен. Выход не начат; освободите место и повторите.",
                source: .cleanupNotice
            )
            return
        }
        isTerminatingSession = true
        let terminationID = UUID()
        sessionTerminationID = terminationID
        sessionSynchronizationState.invalidateAll()
        let notificationTeardown =
            beginSessionSynchronization(.notification)
        pendingAppRoute = nil
        recoverStartupWarning(from: .mainRealtime)
        recoverStartupWarning(from: .callSession)
        guard establishAccountLogoutWriteQuarantine(accountID) else {
            do {
                // No account-local purge has started, so this is the only
                // reversible abort point. Remove the intent before returning
                // to the authenticated UI; otherwise a later launch would
                // unexpectedly replay an exit which the UI reported aborted.
                try clearAccountLogoutCleanupJournal()
                presentStartupWarning(
                    "Не удалось установить безопасную границу выхода. Локальные данные не изменены.",
                    source: .cleanupNotice
                )
            } catch {
                // The durable intent may still exist. Do not present this as
                // an ordinary cancelled logout or allow a new session to race
                // its eventual replay.
                blockPrivacyCleanup(
                    "Безопасную границу выхода установить не удалось, а журнал выхода нельзя отменить. Вход заблокирован до повторной проверки."
                )
            }
            finishSessionTermination(id: terminationID)
            return
        }
        let sessionBarrier = beginStopAndDiscardSessionStoresBarrier()
        #if os(iOS)
        let runtime = callRuntime
        let realtime = mainRealtime
        let pushRegistration = pushRegistration
        let realtimeLane = mainRealtimeSynchronizationLane
        let callLane = callSessionSynchronizationLane
        Task { @MainActor [weak self] in
            guard let self, self.sessionTerminationID == terminationID
            else { return }
            await sessionBarrier.value
            await pushRegistration.unregister(
                accountID: accountID,
                synchronizationSequence: notificationTeardown.generation
            )
            await realtimeLane.run {
                await realtime.stop()
            }
            self.mainRealtimeAccountID = nil
            await callLane.run {
                await runtime?.stopAuthenticatedSession(
                    unregisterToken: true
                )
            }
            self.callRuntimeAccountID = nil
            self.callRuntimeTargetAccountID = nil
            guard await self.purgeLoggedOutAccountState(
                accountID: accountID,
                userID: userID,
                terminationID: terminationID
            ) else { return }
            self.beginLogoutCredentialTransition(
                accountID: accountID,
                terminationID: terminationID
            )
        }
        #else
        let pushRegistration = pushRegistration
        Task { @MainActor [weak self] in
            guard let self, self.sessionTerminationID == terminationID
            else { return }
            await sessionBarrier.value
            await pushRegistration.unregister(
                accountID: accountID,
                synchronizationSequence: notificationTeardown.generation
            )
            guard await self.purgeLoggedOutAccountState(
                accountID: accountID,
                userID: userID,
                terminationID: terminationID
            ) else { return }
            self.beginLogoutCredentialTransition(
                accountID: accountID,
                terminationID: terminationID
            )
        }
        #endif
    }

    private func purgeLoggedOutAccountState(
        accountID: AccountID,
        userID: String,
        terminationID: UUID
    ) async -> Bool {
        do {
            try await performLoggedOutAccountLocalPurge(
                accountID: accountID,
                userID: userID
            )
            return true
        } catch {
            guard sessionTerminationID == terminationID else { return false }
            // The database transaction may already have committed before a
            // later preference/file cleanup failed. Keep both the durable
            // intent and write quarantine: returning to an authenticated,
            // writable generation here could resurrect a partially purged
            // account and would make the next-launch replay surprising.
            blockPrivacyCleanup(
                "Локальная очистка выхода завершилась не полностью. Вход заблокирован, очистка будет повторена."
            )
            finishSessionTermination(id: terminationID)
            return false
        }
    }

    private func performLoggedOutAccountLocalPurge(
        accountID: AccountID,
        userID: String
    ) async throws {
        guard try await database.purgeLoggedOutAccount(accountID) else {
            throw NexusError.invariantViolation(
                "Logout purge requires an active account quarantine"
            )
        }
        #if DEBUG
        if accountLogoutCleanupTestFaults.contains(.afterDatabasePurge) {
            throw NexusError.invariantViolation(
                "Injected post-database account logout cleanup failure"
            )
        }
        #endif
        try NativeAccountPreferencePurger.purgeAccount(userID: userID)
        try await NexusChatBackgroundImageStore.shared.remove(
            accountID: userID
        )
    }

    private func beginLogoutCredentialTransition(
        accountID: AccountID,
        terminationID: UUID
    ) {
        #if DEBUG
        if accountLogoutCleanupTestFaults.contains(.credentialCancelled) {
            finishLogoutCredentialTransition(
                outcome: .cancelled,
                accountID: accountID,
                terminationID: terminationID
            )
            return
        }
        if accountLogoutCleanupTestFaults.contains(.credentialFailed) {
            finishLogoutCredentialTransition(
                outcome: .failed,
                accountID: accountID,
                terminationID: terminationID
            )
            return
        }
        #endif
        authStore.logout { [weak self] outcome in
            self?.finishLogoutCredentialTransition(
                outcome: outcome,
                accountID: accountID,
                terminationID: terminationID
            )
        }
    }

    private func finishLogoutCredentialTransition(
        outcome: AuthLogoutOutcome,
        accountID: AccountID,
        terminationID: UUID
    ) {
        guard sessionTerminationID == terminationID else { return }
        guard outcome == .succeeded else {
            // AuthRepository can fail before credential removal, or its task
            // can be cancelled after removal. Neither outcome proves which
            // side of that boundary committed, so retain the marker and gate
            // until startup replay can idempotently converge both states.
            blockPrivacyCleanup(
                outcome == .cancelled
                    ? "Завершение выхода было прервано. Вход заблокирован, безопасная очистка будет повторена."
                    : "Защищённое хранилище не подтвердило завершение выхода. Вход заблокирован, очистка будет повторена."
            )
            finishSessionTermination(id: terminationID)
            return
        }

        do {
            try clearAccountLogoutCleanupJournal()
        } catch {
            // Credential removal may already be durable. Keep the account
            // non-writable until the still-present intent is replayed and
            // successfully finalized.
            blockPrivacyCleanup(
                "Выход завершён, но защищённую транзакцию очистки не удалось закрыть. Вход остаётся заблокированным."
            )
            finishSessionTermination(id: terminationID)
            return
        }

        // This is the sole success release point: purge, credential removal,
        // and journal finalization have all completed.
        database.releaseAccountWriteQuarantineAfterLogout(accountID)
        finishSessionTermination(id: terminationID)
    }

    private func finishSessionTermination(id: UUID) {
        guard sessionTerminationID == id else { return }
        sessionTerminationID = nil
        isTerminatingSession = false
        let waiters = sessionTerminationWaiters
        sessionTerminationWaiters.removeAll(keepingCapacity: false)
        for waiter in waiters { waiter.resume() }
        guard !isPrivacyCleanupBlocked else { return }
        Task { @MainActor [weak self] in
            await self?.synchronizeNotificationSession()
            await self?.synchronizeRealtimeSession()
            await self?.synchronizeCallSession()
        }
    }

    func waitUntilSessionTerminationCompletes() async {
        guard isTerminatingSession else { return }
        await withCheckedContinuation { continuation in
            sessionTerminationWaiters.append(continuation)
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

    func finishSessionInvalidation(accountID: AccountID) async {
        // An explicit logout already owns the same durable cleanup intent.
        // Never race its credential transition or release its quarantine.
        guard !isTerminatingSession, !isPrivacyCleanupBlocked,
              case let .authenticated(profile) = authStore.route,
              profile.userID.rawValue == accountID.rawValue
        else { return }
        do {
            try accountLogoutCleanupJournal.record(
                try AccountLogoutCleanupMarker(
                    userID: accountID.rawValue,
                    requestedAt: Date()
                )
            )
        } catch {
            _ = authStore.applySessionInvalidation(for: accountID)
            blockPrivacyCleanup(
                "Сессия отозвана, но защищённый журнал локальной очистки недоступен. Вход заблокирован."
            )
            return
        }
        guard authStore.applySessionInvalidation(for: accountID) else {
            try? clearAccountLogoutCleanupJournal()
            return
        }
        pendingAppRoute = nil
        _ = await resumePendingLogoutCleanup()
    }

    private func stopAndDiscardSessionStores() {
        revokeAudioPlaybackSessions()
        localeSession.deactivateAccount()
        appLockStartupPrefetch.cancelAll()
        cancelForegroundNotificationReconciliation()
        realtimeRefreshQueue.cancelAll()
        for task in accountPersistenceTasks.values { task.cancel() }
        accountPersistenceTasks.removeAll()
        outboxRecoveryGenerations.removeAll()
        outboxProjectionGenerations.removeAll()
        resetProfileProjectionPersistenceState()
        replayResetRegistry.removeAll()
        #if os(iOS)
        mainRealtimeSynchronizationAttempt = nil
        #endif
        for store in chatListStores.values { store.cancel() }
        for store in messagingStores.values { store.revoke() }
        chatListStores.removeAll()
        messagingStores.removeAll()
        messagingStoreContexts.removeAll()
        verifiedConversationPeers.removeAll()
        accountStoreGeneration = UUID()
        draftProjectionRevisions.removeAll()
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
        profileStoreLocaleGenerations.removeAll()
        for store in notificationSettingsStores.values { store.cancel() }
        notificationSettingsStores.removeAll()
        for store in storyStores.values { store.revoke() }
        storyStores.removeAll()
        storyPreferenceGenerations.removeAll()
        for store in feedStores.values { store.revoke() }
        feedStores.removeAll()
    }

    /// Strong account-exit boundary. Every cancellation happens before the
    /// first suspension; returned producer handles are then joined while the
    /// database write quarantine remains installed by the caller.
    private func beginStopAndDiscardSessionStoresBarrier()
        -> Task<Void, Never>
    {
        revokeAudioPlaybackSessions()
        localeSession.deactivateAccount()
        let appLockStartupPrefetchBarrier =
            appLockStartupPrefetch.beginCancellationBarrier()
        #if DEBUG
        accountExitTeardownCountForTesting += 1
        #endif
        let foregroundBarrier =
            foregroundNotificationReconciliationQueue
                .beginCancellationBarrier()
        let navigationRestorationBarrier =
            navigationRestorationPersistenceLane
                .beginCancellationBarrier()
        let realtimeBarrier = realtimeRefreshQueue.beginCancellationBarrier()
        let persistenceTasks = Array(accountPersistenceTasks.values)
        for task in persistenceTasks { task.cancel() }
        accountPersistenceTasks.removeAll()
        outboxRecoveryGenerations.removeAll()
        outboxProjectionGenerations.removeAll()
        resetProfileProjectionPersistenceState()
        replayResetRegistry.removeAll()
        #if os(iOS)
        mainRealtimeSynchronizationAttempt = nil
        #endif

        let barriers = chatListStores.values.map {
            $0.beginCancellationBarrier()
        } + messagingStores.values.map {
            $0.beginRevocationBarrier()
        } + accountDeletionStores.values.map {
            $0.beginCancellationBarrier()
        } + callHistoryStores.values.map {
            $0.beginCancellationBarrier()
        } + communityStores.values.map {
            $0.beginCancellationBarrier()
        } + profileStores.values.map {
            $0.beginCancellationBarrier()
        } + notificationSettingsStores.values.map {
            $0.beginCancellationBarrier()
        } + storyStores.values.map {
            $0.beginRevocationBarrier()
        } + feedStores.values.map {
            $0.beginRevocationBarrier()
        }

        chatListStores.removeAll()
        messagingStores.removeAll()
        messagingStoreContexts.removeAll()
        verifiedConversationPeers.removeAll()
        accountStoreGeneration = UUID()
        draftProjectionRevisions.removeAll()
        messagingStoreAccess.removeAll()
        attachmentUploadLimitProviders.removeAll()
        accountDeletionStores.removeAll()
        callHistoryStores.removeAll()
        communityStores.removeAll()
        profileStores.removeAll()
        profileStoreLocaleGenerations.removeAll()
        notificationSettingsStores.removeAll()
        storyStores.removeAll()
        storyPreferenceGenerations.removeAll()
        feedStores.removeAll()

        let backgroundNotificationProcessor = backgroundNotificationProcessor
        return Task { @MainActor in
            await appLockStartupPrefetchBarrier.value
            await navigationRestorationBarrier.value
            await realtimeBarrier.value
            for task in persistenceTasks { await task.value }
            for barrier in barriers { await barrier.value }
            await foregroundBarrier.value
            await backgroundNotificationProcessor.waitUntilIdle()
        }
    }

    /// A main-WebSocket frame is only an invalidation signal. The actual chat
    /// and message projections are reloaded through their authenticated REST
    /// repositories, with a bounded per-chat delay to absorb bursts without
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
        scopes: Set<DurableRealtimeReconciliationScope>,
        accountID: AccountID,
        checkpointCASRetryAttempt: Int = 0
    ) {
        for request in MainRealtimeReconciliationScopePlanner
            .pendingRequests(scopes: scopes)
        {
            let plan = request.plan
            guard plan.hasRefreshWork
                    || (plan.requiresReplayResetCompletion
                        && replayResetRegistry.contains(accountID: accountID))
            else { continue }
            scheduleRealtimeReconciliation(
                plan: plan,
                accountID: accountID,
                chatID: request.chatID?.rawValue,
                sessionID: accountID.rawValue,
                checkpointCASRetryAttempt: checkpointCASRetryAttempt
            )
        }
    }

    private func scheduleRealtimeReconciliation(
        plan: MainRealtimeReconciliationPlan,
        accountID: AccountID,
        chatID: String?,
        sessionID: String,
        checkpointCASRetryAttempt: Int = 0
    ) {
        let key = MainRealtimeRefreshKey(
            accountID: accountID,
            plan: plan,
            chatID: chatID
        )
        realtimeRefreshQueue.enqueue(
            key: key, attempt: checkpointCASRetryAttempt
        ) { [weak self] requestID, checkpointCASRetryAttempt in
            guard let self else { return }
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
            var expectedCausalRevision = checkpoint.causalRevision
            let durableRequestedScopes = MainRealtimeReconciliationScopePlanner
                .requestedScopes(
                    from: checkpoint.pendingReconciliationScopes,
                    names: plan.requestedScopeNames,
                    chatID: chatID.map { ChatID($0) }
                )
            let isReplayReset = checkpoint.pendingReconciliationScopes
                .contains("replay_reset")
            var reconciledScopes = Set<DurableRealtimeReconciliationScope>()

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
                let stores: [(chatID: ChatID, store: MessagingStore)]
                if let chatID {
                    let value = ChatID(chatID)
                    stores = self.messagingStores.compactMap {
                        storeKey, store in
                        guard storeKey.accountID == accountID,
                              storeKey.chatID == value,
                              store.isPresentationActive
                        else { return nil }
                        return (storeKey.chatID, store)
                    }
                } else {
                    stores = self.messagingStores.compactMap {
                        storeKey, store in
                        guard storeKey.accountID == accountID,
                              store.isPresentationActive
                        else { return nil }
                        return (storeKey.chatID, store)
                    }
                }
                var remoteSynchronizationSucceeded = true
                for (_, store) in stores {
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

                let durableMessageScopes = durableRequestedScopes.filter {
                    $0.projection == "messages"
                }
                let exactMessageScopes = durableMessageScopes.filter {
                    !$0.isBroad
                }
                if !exactMessageScopes.isEmpty,
                   !stores.isEmpty,
                   remoteSynchronizationSucceeded
                {
                    reconciledScopes.formUnion(exactMessageScopes)
                }

                let broadMessages = DurableRealtimeReconciliationScope(
                    "messages"
                )
                if durableMessageScopes.contains(broadMessages),
                   remoteSynchronizationSucceeded
                {
                    do {
                        let result = try await self.database
                            .markBroadRealtimeMessagesReconciled(
                                accountID: accountID,
                                refreshedChatIDs: Set(stores.map(\.chatID)),
                                ifAppliedCursorEquals: expectedCursor,
                                ifCausalRevisionEquals:
                                    expectedCausalRevision
                            )
                        switch result {
                        case let .applied(causalRevision),
                             let .alreadyReconciled(causalRevision),
                             let .retainedDueToScopeLimit(causalRevision):
                            expectedCausalRevision = causalRevision
                        case .checkpointConflict:
                            await self
                                .retryRealtimeReconciliationAfterCASConflict(
                                    accountID: accountID,
                                    sessionID: sessionID,
                                    key: key,
                                    requestID: requestID,
                                    attempt: checkpointCASRetryAttempt
                                )
                            return
                        }
                    } catch {
                        // Keep the broad marker durable. Every later chat open
                        // re-enters this path; cached history and outbox rows
                        // remain visible throughout recovery.
                    }
                    guard self.authorizesRealtimeReconciliation(
                        accountID: accountID,
                        sessionID: sessionID,
                        key: key,
                        requestID: requestID
                    ) else { return }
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
                let nextRevision: Int64?
                do {
                    nextRevision = try await self.database
                        .markRealtimeReconciled(
                            accountID: accountID,
                            scopes: reconciledScopes,
                            ifAppliedCursorEquals: expectedCursor,
                            ifCausalRevisionEquals: expectedCausalRevision
                        )
                } catch {
                    return
                }
                guard let nextRevision else {
                    await self.retryRealtimeReconciliationAfterCASConflict(
                        accountID: accountID,
                        sessionID: sessionID,
                        key: key,
                        requestID: requestID,
                        attempt: checkpointCASRetryAttempt
                    )
                    return
                }
                expectedCausalRevision = nextRevision
                guard self.authorizesRealtimeReconciliation(
                          accountID: accountID,
                          sessionID: sessionID,
                          key: key,
                          requestID: requestID
                      )
                else { return }
            }

            guard isReplayReset else { return }
            #if os(iOS)
            let replayResetCompleted = await self
                .completeReplayResetIfPossible(
                accountID: accountID,
                sessionID: sessionID,
                expectedCursor: expectedCursor,
                expectedCausalRevision: expectedCausalRevision
            )
            if !replayResetCompleted {
                await self.retryRealtimeReconciliationAfterCASConflict(
                    accountID: accountID,
                    sessionID: sessionID,
                    key: key,
                    requestID: requestID,
                    attempt: checkpointCASRetryAttempt
                )
            }
            #endif
        }
    }

    /// A competing chat/event may legitimately win the global checkpoint CAS.
    /// Re-read once per bounded attempt and rebuild work from durable scopes so
    /// disjoint requests cannot strand one another until the next socket event.
    private func retryRealtimeReconciliationAfterCASConflict(
        accountID: AccountID,
        sessionID: String,
        key: MainRealtimeRefreshKey,
        requestID: UUID,
        attempt: Int
    ) async {
        guard attempt < Self.maximumRealtimeCheckpointCASRetries,
              authorizesRealtimeReconciliation(
                  accountID: accountID,
                  sessionID: sessionID,
                  key: key,
                  requestID: requestID
              )
        else { return }
        let checkpoint: RealtimeCheckpoint
        do {
            checkpoint = try await database.realtimeCheckpoint(
                accountID: accountID
            )
        } catch {
            return
        }
        guard authorizesRealtimeReconciliation(
            accountID: accountID,
            sessionID: sessionID,
            key: key,
            requestID: requestID
        ), !checkpoint.pendingReconciliationScopes.isEmpty
        else { return }
        schedulePendingRealtimeReconciliation(
            scopes: checkpoint.pendingReconciliationScopes,
            accountID: accountID,
            checkpointCASRetryAttempt: attempt + 1
        )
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
              !isPrivacyCleanupBlocked,
              accountID.rawValue == sessionID,
              realtimeRefreshQueue.authorizes(key: key, generation: requestID),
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
        expectedCursor: Int64?,
        expectedCausalRevision: Int64
    ) async -> Bool {
        guard let boundary = activeReplayResetBoundary(
            accountID: accountID,
            sessionID: sessionID
        ) else { return false }
        let completed: Bool
        do {
            completed = try await database.completeRealtimeReplayReset(
                accountID: accountID,
                reconciledCursor: boundary.cursor,
                ifAppliedCursorEquals: expectedCursor,
                ifCausalRevisionEquals: expectedCausalRevision
            )
        } catch {
            return false
        }
        guard completed else { return false }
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
        return true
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
              !isPrivacyCleanupBlocked,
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
        scheduleAccountPersistenceTask { @MainActor [weak self] in
            guard let self, self.mandatoryUpdateRequirement == nil,
                  case let .authenticated(profile) = self.authStore.route,
                  profile.userID.rawValue == accountID.rawValue
            else { return }
            do {
                let checkpoint = try await self.database.realtimeCheckpoint(
                    accountID: accountID
                )
                guard !Task.isCancelled,
                      !self.isTerminatingSession,
                      !self.isPrivacyCleanupBlocked,
                      case let .authenticated(current) = self.authStore.route,
                      current.userID.rawValue == accountID.rawValue
                else { return }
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

    private func scheduleAccountPersistenceTask(
        _ operation: @escaping @MainActor @Sendable () async -> Void
    ) {
        let id = UUID()
        accountPersistenceTasks[id] = Task { @MainActor [weak self] in
            await operation()
            self?.accountPersistenceTasks[id] = nil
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

    /// Replays an explicit logout which may have been interrupted after an
    /// independent session invalidation removed the credential. This marker
    /// authorizes only reversible account cache cleanup; E2EE state is never
    /// touched here.
    private func resumePendingLogoutCleanup() async -> Bool {
        let marker: AccountLogoutCleanupMarker
        do {
            guard let pending = try accountLogoutCleanupJournal.pendingMarker()
            else { return false }
            marker = pending
        } catch {
            blockPrivacyCleanup(
                "Журнал незавершённого выхода повреждён. Вход заблокирован до безопасной проверки локальных данных."
            )
            return true
        }

        beginPrivacyCleanup()
        let accountID = AccountID(marker.userID)
        guard establishAccountLogoutWriteQuarantine(accountID) else {
            blockPrivacyCleanup(
                "Не удалось восстановить безопасную границу незавершённого выхода."
            )
            return true
        }
        let notificationTeardown =
            beginSessionSynchronization(.notification)
        let sessionBarrier = beginStopAndDiscardSessionStoresBarrier()
        await sessionBarrier.value
        await pushRegistration.unregister(
            accountID: accountID,
            synchronizationSequence: notificationTeardown.generation
        )

        #if os(iOS)
        let realtime = mainRealtime
        await mainRealtimeSynchronizationLane.run {
            await realtime.stop()
        }
        mainRealtimeAccountID = nil
        let runtime = callRuntime
        await callSessionSynchronizationLane.run {
            await runtime?.stopAuthenticatedSession(unregisterToken: true)
        }
        callRuntimeAccountID = nil
        callRuntimeTargetAccountID = nil
        #endif

        do {
            try await performLoggedOutAccountLocalPurge(
                accountID: accountID,
                userID: marker.userID
            )
            try await vault.savePendingChallenge(nil)
            try await vault.savePendingProfileCredential(nil)
            try await vault.removeAccount(accountID)
            try clearAccountLogoutCleanupJournal()
        } catch {
            blockPrivacyCleanup(
                "Незавершённый выход обнаружен. Локальная очистка будет повторена до безопасного завершения."
            )
            return true
        }

        database.releaseAccountWriteQuarantineAfterLogout(accountID)
        authStore.finishConfirmedAccountDeletion()
        isPrivacyCleanupBlocked = false
        isPrepared = true
        presentStartupWarning(
            "Незавершённый выход безопасно завершён.",
            source: .cleanupNotice
        )
        return true
    }

    @discardableResult
    private func completeEmergencyDeletionCleanup() async -> Bool {
        beginPrivacyCleanup()
        let notificationTeardown =
            beginSessionSynchronization(.notification)
        let sessionBarrier = beginStopAndDiscardSessionStoresBarrier()
        await sessionBarrier.value
        await pushRegistration.cancelAndWait(
            synchronizationSequence: notificationTeardown.generation
        )

        #if os(iOS)
        let realtime = mainRealtime
        await mainRealtimeSynchronizationLane.run {
            await realtime.stop()
        }
        mainRealtimeAccountID = nil
        let runtime = callRuntime
        await callSessionSynchronizationLane.run {
            await runtime?.stopAuthenticatedSession(unregisterToken: true)
        }
        callRuntimeAccountID = nil
        callRuntimeTargetAccountID = nil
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
        let notificationTeardown =
            beginSessionSynchronization(.notification)
        let sessionBarrier = beginStopAndDiscardSessionStoresBarrier()
        await sessionBarrier.value
        await pushRegistration.unregister(
            accountID: accountID,
            synchronizationSequence: notificationTeardown.generation
        )

        #if os(iOS)
        let realtime = mainRealtime
        await mainRealtimeSynchronizationLane.run {
            await realtime.stop()
        }
        mainRealtimeAccountID = nil
        let runtime = callRuntime
        await callSessionSynchronizationLane.run {
            await runtime?.stopAuthenticatedSession(unregisterToken: true)
        }
        callRuntimeAccountID = nil
        callRuntimeTargetAccountID = nil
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
        cancelForegroundNotificationReconciliation()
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

struct MainRealtimeDurableCommitPlan: Equatable, Sendable {
    private struct PayloadClaims {
        let chatID: String?
    }

    static let conservativeUnknownScopes:
        Set<DurableRealtimeReconciliationScope> = [
        "profile", "chats", "messages", "unread", "sessions", "settings",
        "stories", "stickers", "gifs",
    ]

    let scopes: Set<DurableRealtimeReconciliationScope>
    let quarantineEvidence: RealtimeQuarantineEvidence?

    init(event: RealtimeDurableEvent, accountID: AccountID) throws {
        guard let claims = Self.validatedPayloadClaims(
            event.payload,
            accountID: accountID
        ) else { throw RealtimeProtocolError.invalidEvent }

        if let hint = MainRealtimeContentHintParser.parse(
            frame: event.payload,
            sessionID: accountID.rawValue
        ).first {
            guard hint.chatID == claims.chatID else {
                throw RealtimeProtocolError.invalidEvent
            }
            let plan = MainRealtimeReconciliationPlan(hint: hint)
            var scopes = MainRealtimeReconciliationScopePlanner.durableScopes(
                names: plan.pendingScopeNames,
                chatID: hint.chatID.map { ChatID($0) }
            )
            if plan.invalidatesSession { scopes.insert("sessions") }
            guard !scopes.isEmpty else {
                throw RealtimeProtocolError.invalidEvent
            }
            self.scopes = scopes
            quarantineEvidence = nil
            return
        }

        // A known name that failed its schema parser is malformed, not a
        // forward-compatible event. Only an opaque ASCII token is retained;
        // the payload body is never written to disk.
        guard !MainRealtimeContentHintParser.recognizesEventName(event.event),
              Self.isQuarantinableEventToken(event.event)
        else { throw RealtimeProtocolError.invalidEvent }
        scopes = Self.conservativeUnknownScopes
        quarantineEvidence = RealtimeQuarantineEvidence(
            eventName: event.event
        )
    }

    private static func validatedPayloadClaims(
        _ payload: Data,
        accountID: AccountID
    ) -> PayloadClaims? {
        guard let object = try? JSONSerialization.jsonObject(with: payload)
            as? [String: Any]
        else { return nil }
        var accountContainers = [object]
        if let data = object["data"] as? [String: Any] {
            accountContainers.append(data)
        }
        for container in accountContainers {
            for key in ["account_id", "accountId"]
                where container.keys.contains(key)
            {
                guard let claim = container[key] as? String,
                      isBoundedIdentifier(claim),
                      claim == accountID.rawValue
                else { return nil }
            }
        }

        var chatContainers = accountContainers
        if let message = object["message"] as? [String: Any] {
            chatContainers.append(message)
        }
        if let data = object["data"] as? [String: Any],
           let message = data["message"] as? [String: Any]
        {
            chatContainers.append(message)
        }
        var chatIDs = Set<String>()
        for container in chatContainers {
            for key in ["chat_id", "chatId"]
                where container.keys.contains(key)
            {
                guard let claim = container[key] as? String,
                      isBoundedIdentifier(claim)
                else { return nil }
                chatIDs.insert(claim)
            }
        }
        guard chatIDs.count <= 1 else { return nil }
        return PayloadClaims(chatID: chatIDs.first)
    }

    private static func isBoundedIdentifier(_ value: String) -> Bool {
        !value.isEmpty
            && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.utf8.count <= 256
            && !value.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
            })
    }

    private static func isQuarantinableEventToken(_ value: String) -> Bool {
        !value.isEmpty
            && value == value.lowercased()
            && value.utf8.count <= 64
            && value.unicodeScalars.allSatisfy { scalar in
                CharacterSet(
                    charactersIn:
                        "abcdefghijklmnopqrstuvwxyz0123456789_.:-"
                ).contains(scalar)
            }
    }
}

struct MainRealtimePendingReconciliation: Hashable, Sendable {
    let plan: MainRealtimeReconciliationPlan
    let chatID: ChatID?
}

enum MainRealtimeReconciliationScopePlanner {
    static func durableScopes(
        names: Set<String>,
        chatID: ChatID?
    ) -> Set<DurableRealtimeReconciliationScope> {
        var result = Set(names.map {
            DurableRealtimeReconciliationScope($0)
        })
        if names.contains("messages"), let chatID {
            result.remove("messages")
            result.insert(.messages(chatID: chatID))
        }
        return result
    }

    static func requestedScopes(
        from pending: Set<DurableRealtimeReconciliationScope>,
        names: Set<String>,
        chatID: ChatID?
    ) -> Set<DurableRealtimeReconciliationScope> {
        Set(pending.filter { scope in
            guard names.contains(scope.projection) else { return false }
            if scope.projection == "messages" {
                if let chatID { return scope.chatID == chatID }
                return scope.isBroad
            }
            return scope.isBroad
        })
    }

    static func pendingRequests(
        scopes: Set<DurableRealtimeReconciliationScope>
    ) -> [MainRealtimePendingReconciliation] {
        let broadProjections = Set(scopes.compactMap {
            $0.isBroad ? $0.projection : nil
        })
        var result: [MainRealtimePendingReconciliation] = []
        if !broadProjections.isEmpty {
            result.append(MainRealtimePendingReconciliation(
                plan: MainRealtimeReconciliationPlan(
                    pendingScopeNames: broadProjections
                ),
                chatID: nil
            ))
        }
        let exactChatIDs = Set(scopes.compactMap { scope -> ChatID? in
            guard scope.projection == "messages",
                  !broadProjections.contains(scope.projection)
            else { return nil }
            return scope.chatID
        }).sorted { $0.rawValue < $1.rawValue }
        result.append(contentsOf: exactChatIDs.map { chatID in
            MainRealtimePendingReconciliation(
                plan: MainRealtimeReconciliationPlan(
                    pendingScopeNames: ["messages"]
                ),
                chatID: chatID
            )
        })
        return result
    }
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
            if hint.syncScopes.contains(.messages) {
                refreshesMessages = true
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

enum NexusNotificationAccountPolicy {
    static func claimedAccountID(payload: NexusPushPayload) -> AccountID? {
        boundedIdentifier(payload.accountID).map { AccountID($0) }
    }

    static func authorizedAccountID(
        payload: NexusPushPayload,
        authenticatedAccountID: AccountID?,
        credentialAccountID: AccountID?
    ) -> AccountID? {
        guard let claimed = claimedAccountID(payload: payload),
              claimed == authenticatedAccountID,
              claimed == credentialAccountID
        else { return nil }
        return claimed
    }

    static func boundedIdentifier(_ value: String?) -> String? {
        guard let value else { return nil }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean == value, !clean.isEmpty, clean.utf8.count <= 256,
              !clean.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { return nil }
        return clean
    }
}

/// A bounded, account-owned invalidation distilled from an untrusted push.
/// Call and unknown events intentionally do not become background REST work.
struct NexusBackgroundNotificationRequest: Hashable, Sendable {
    let accountID: AccountID
    let plan: MainRealtimeReconciliationPlan
    let chatID: String?
    let replayKey: String
    let retainsCompletedReplay: Bool

    init?(payload: NexusPushPayload) {
        guard let accountID = NexusNotificationAccountPolicy
            .claimedAccountID(payload: payload)
        else { return nil }

        let sourceEvent: String
        if let event = NexusNotificationAccountPolicy.boundedIdentifier(
            payload.event
        ) {
            sourceEvent = event
        } else if payload.isMessageNotification {
            sourceEvent = MainRealtimeContentEvent.message.rawValue
        } else {
            return nil
        }

        let chatID = NexusNotificationAccountPolicy.boundedIdentifier(
            payload.chatID
        )
        var object: [String: Any] = ["event": sourceEvent]
        if let chatID { object["chat_id"] = chatID }
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object)
        else { return nil }
        let hints = MainRealtimeContentHintParser.parse(
            frame: data,
            sessionID: accountID.rawValue
        )
        guard hints.count == 1, let hint = hints.first,
              hint.event != .sessionRevoked
        else { return nil }

        let plan = MainRealtimeReconciliationPlan(hint: hint)
        guard plan.refreshesChats || plan.refreshesMessages else { return nil }

        let eventID = NexusNotificationAccountPolicy.boundedIdentifier(
            payload.eventID
        )
        let messageID = NexusNotificationAccountPolicy.boundedIdentifier(
            payload.messageID
        )
        let threadID = NexusNotificationAccountPolicy.boundedIdentifier(
            payload.threadRootMessageID
        )
        let replayTuple = [
            accountID.rawValue,
            sourceEvent,
            eventID ?? "",
            chatID ?? "",
            messageID ?? "",
            threadID ?? "",
        ]
        guard let replayData = try? JSONSerialization.data(
            withJSONObject: replayTuple
        ) else { return nil }

        self.accountID = accountID
        self.plan = plan
        self.chatID = chatID
        replayKey = replayData.base64EncodedString()
        retainsCompletedReplay = eventID != nil || messageID != nil
    }

    var broadeningChatScope: Self {
        guard chatID != nil else { return self }
        return Self(
            accountID: accountID,
            plan: plan,
            chatID: nil,
            replayKey: replayKey,
            retainsCompletedReplay: retainsCompletedReplay
        )
    }

    private init(
        accountID: AccountID,
        plan: MainRealtimeReconciliationPlan,
        chatID: String?,
        replayKey: String,
        retainsCompletedReplay: Bool
    ) {
        self.accountID = accountID
        self.plan = plan
        self.chatID = chatID
        self.replayKey = replayKey
        self.retainsCompletedReplay = retainsCompletedReplay
    }
}

/// Exact credential generation captured around a background reconciliation.
/// The refresh token is intentionally retained only in memory for equality;
/// this type is never serialized, logged, or exposed to observation.
struct NexusBackgroundNotificationCredentialContext: Equatable, Sendable {
    let accountID: AccountID
    let refreshToken: String
}

@MainActor
final class NexusBackgroundNotificationProcessor {
    private var replayGuard: NexusBackgroundNotificationReplayGuard
    private let now: () -> Date
    private var inFlightCount = 0
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        replayWindow: TimeInterval = 60,
        maximumReplayEntries: Int = 128,
        now: @escaping () -> Date = Date.init
    ) {
        replayGuard = NexusBackgroundNotificationReplayGuard(
            window: replayWindow,
            maximumEntries: maximumReplayEntries
        )
        self.now = now
    }

    func process(
        request: NexusBackgroundNotificationRequest,
        authenticatedSession: () -> NexusSessionSynchronizationAttempt?,
        credentialContext: () async throws
            -> NexusBackgroundNotificationCredentialContext?,
        reconcile: () async throws -> Bool
    ) async -> NexusBackgroundNotificationResult {
        inFlightCount += 1
        defer { finishOperation() }
        guard let expectedSession = authenticatedSession(),
              expectedSession.accountID == request.accountID
        else {
            replayGuard.prepare(for: nil, at: now())
            return .noData
        }

        let expectedCredential: NexusBackgroundNotificationCredentialContext?
        do {
            expectedCredential = try await credentialContext()
        } catch {
            return .failed
        }
        guard expectedCredential?.accountID == request.accountID,
              authenticatedSession() == expectedSession
        else { return .noData }

        let claimedAt = now()
        guard replayGuard.claim(
            request.replayKey,
            session: expectedSession,
            at: claimedAt
        ) else { return .noData }

        let reconciled: Bool
        do {
            reconciled = try await reconcile()
        } catch {
            replayGuard.finish(
                request.replayKey,
                succeeded: false,
                at: now()
            )
            return .failed
        }

        guard authenticatedSession() == expectedSession else {
            replayGuard.finish(
                request.replayKey,
                succeeded: false,
                at: now()
            )
            return .noData
        }

        let currentCredential: NexusBackgroundNotificationCredentialContext?
        do {
            currentCredential = try await credentialContext()
        } catch {
            replayGuard.finish(
                request.replayKey,
                succeeded: false,
                at: now()
            )
            return .failed
        }
        guard currentCredential == expectedCredential else {
            replayGuard.finish(
                request.replayKey,
                succeeded: false,
                at: now()
            )
            return .noData
        }

        replayGuard.finish(
            request.replayKey,
            succeeded: reconciled,
            retainCompleted: request.retainsCompletedReplay,
            at: now()
        )
        return reconciled ? .newData : .failed
    }

    func waitUntilIdle() async {
        guard inFlightCount > 0 else { return }
        await withCheckedContinuation { continuation in
            idleWaiters.append(continuation)
        }
    }

    private func finishOperation() {
        precondition(inFlightCount > 0)
        inFlightCount -= 1
        guard inFlightCount == 0 else { return }
        let waiters = idleWaiters
        idleWaiters.removeAll(keepingCapacity: false)
        for waiter in waiters { waiter.resume() }
    }
}

private struct NexusBackgroundNotificationReplayGuard {
    let window: TimeInterval
    let maximumEntries: Int
    private var session: NexusSessionSynchronizationAttempt?
    private var completed: [String: Date] = [:]
    private var inFlight = Set<String>()

    init(window: TimeInterval, maximumEntries: Int) {
        self.window = max(0, window)
        self.maximumEntries = max(1, maximumEntries)
    }

    mutating func prepare(
        for session: NexusSessionSynchronizationAttempt?,
        at now: Date
    ) {
        guard self.session == session else {
            self.session = session
            completed.removeAll(keepingCapacity: false)
            inFlight.removeAll(keepingCapacity: false)
            return
        }
        completed = completed.filter {
            now.timeIntervalSince($0.value) < window
        }
    }

    mutating func claim(
        _ key: String,
        session: NexusSessionSynchronizationAttempt,
        at now: Date
    ) -> Bool {
        prepare(for: session, at: now)
        guard completed[key] == nil, !inFlight.contains(key) else {
            return false
        }
        if completed.count + inFlight.count >= maximumEntries {
            guard let oldest = completed.min(by: { $0.value < $1.value })?.key
            else { return false }
            completed[oldest] = nil
        }
        inFlight.insert(key)
        return true
    }

    mutating func finish(
        _ key: String,
        succeeded: Bool,
        retainCompleted: Bool = false,
        at now: Date
    ) {
        inFlight.remove(key)
        if succeeded && retainCompleted { completed[key] = now }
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
        rollout: NexusNativeRollout = .bundledProduction,
        languagePreferenceSuiteName: String? = nil,
        systemPreferredLanguages: [String] = Locale.preferredLanguages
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
            vault: KeychainCredentialVault(
                accessGroup: keychainAccessGroup
            ),
            keychainAccessGroup: keychainAccessGroup,
            accountDeletionEndpoints: accountDeletionEndpoints,
            environment: environment,
            rollout: rollout,
            languagePreferenceSuiteName: languagePreferenceSuiteName,
            systemPreferredLanguages: systemPreferredLanguages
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
        rollout: NexusNativeRollout = .bundledProduction,
        languagePreferenceSuiteName: String? = nil,
        systemPreferredLanguages: [String] = Locale.preferredLanguages
    ) async throws -> NexusAppCoordinator {
        try requireOpenRollout(rollout)
        let prepared = try await prepareProductionStorage(
            databaseURL: databaseURL
        )
        return assembleProduction(
            prepared: prepared,
            vault: KeychainCredentialVault(
                accessGroup: keychainAccessGroup
            ),
            keychainAccessGroup: keychainAccessGroup,
            accountDeletionEndpoints: accountDeletionEndpoints,
            environment: environment,
            rollout: rollout,
            languagePreferenceSuiteName: languagePreferenceSuiteName,
            systemPreferredLanguages: systemPreferredLanguages
        )
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Runs the production signed-out bootstrap against run-scoped local
    /// storage. This entry point is absent from Release and does not bypass
    /// AuthStore/AuthRepository state transitions.
    public static func signedOutSimulatorUITestAsync(
        runID: UUID,
        languagePreferenceSuiteName: String?,
        systemPreferredLanguages: [String]
    ) async throws -> NexusAppCoordinator {
        let rollout = NexusNativeRollout.bundledProduction
        try requireOpenRollout(rollout)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "NexusUIAuth-" + runID.uuidString.lowercased(),
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        let prepared = try await prepareProductionStorage(
            databaseURL: root.appendingPathComponent(
                "nexus.sqlite",
                isDirectory: false
            )
        )
        let vault = try await KeychainCredentialVault
            .isolatedSignedOutUITest(runID: runID)
        return assembleProduction(
            prepared: prepared,
            vault: vault,
            keychainAccessGroup: nil,
            accountDeletionEndpoints: .production,
            environment: .production,
            rollout: rollout,
            languagePreferenceSuiteName: languagePreferenceSuiteName,
            systemPreferredLanguages: systemPreferredLanguages
        )
    }
    #endif

    private static func prepareProductionStorage(
        databaseURL: URL?
    ) async throws -> NexusPreparedProductionStorage {
        let applicationBuild = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String ?? ""
        return try await Task.detached(priority: .userInitiated) {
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
        vault: KeychainCredentialVault,
        keychainAccessGroup: String?,
        accountDeletionEndpoints: AccountDeletionEndpointConfiguration?,
        environment: AppEnvironment,
        rollout: NexusNativeRollout,
        languagePreferenceSuiteName: String?,
        systemPreferredLanguages: [String]
    ) -> NexusAppCoordinator {
        let resolvedDatabaseURL = prepared.databaseURL
        let sessionInvalidationRelay = AuthSessionInvalidationRelay()
        let client = LiveAPIClient(
            environment: environment,
            vault: vault,
            sessionInvalidationRelay: sessionInvalidationRelay,
            mandatoryUpdateRelay: prepared.mandatoryUpdateRelay
        )
        let remote = LiveAuthRemoteAPI(client: client)
        let appLockStartupPrefetch = AppLockStartupPrefetchRegistry(
            client: client
        )
        let repository = AuthRepository(
            remote: remote,
            vault: vault,
            onBootstrapCredentialRestored: { accountID in
                await appLockStartupPrefetch.begin(for: accountID)
            }
        )
        let authStore = AuthStore(repository: repository)
        let languagePreferences = NexusLanguagePreferences(
            suiteName: languagePreferenceSuiteName
        )
        let localeSession = NexusLocaleSession(
            preferences: languagePreferences,
            systemPreferredLanguages: systemPreferredLanguages
        )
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
        let accountLogoutCleanupJournal = AccountLogoutCleanupJournal(
            root: resolvedDatabaseURL.deletingLastPathComponent()
        )
        return NexusAppCoordinator(
            authStore: authStore,
            database: prepared.database,
            vault: vault,
            client: client,
            appLockStartupPrefetch: appLockStartupPrefetch,
            environment: environment,
            languagePreferences: languagePreferences,
            localeSession: localeSession,
            e2eeStateStore: e2eeStateStore,
            accountDeletionCleanupJournal: accountDeletionCleanupJournal,
            accountLogoutCleanupJournal: accountLogoutCleanupJournal,
            accountDeletionEndpoints: accountDeletionEndpoints,
            sessionInvalidationRelay: sessionInvalidationRelay,
            mandatoryUpdateRelay: prepared.mandatoryUpdateRelay,
            rollout: rollout
        )
    }
}
