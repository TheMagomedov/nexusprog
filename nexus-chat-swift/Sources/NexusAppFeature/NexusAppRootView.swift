import NexusAuth
import NexusCalls
import NexusChatList
import NexusCommunities
import NexusCore
import NexusDesignSystem
import NexusDomain
import NexusFeed
import NexusMessaging
import NexusNetworking
import NexusPersistence
import NexusProfile
import NexusSettings
import NexusStories
import Foundation
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// One stable branded surface shared by composition, protected local
/// preparation, session restoration and the app-lock lookup. Keeping the
/// pixels identical across those asynchronous boundaries avoids presenting a
/// stack of apparent launch screens while every security check still runs.
public struct NexusStartupSplash: View {
    public init() {}

    public var body: some View {
        ZStack {
            NexusDarkBackground()
            VStack(spacing: NexusSpacing.lg) {
                NexusBrandMark(size: 92)
                Text("Nexus")
                    .font(.title.bold())
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.large)
                    .tint(NexusColor.loadingIndicator)
            }
            .padding(NexusSpacing.xl)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Запуск Nexus")
        .preferredColorScheme(.dark)
    }
}

enum NexusStartupPresentationPolicy {
    static func showsSplash(
        isPrepared: Bool,
        authRoute: AuthRoute
    ) -> Bool {
        guard isPrepared else { return true }
        if case .bootstrapping = authRoute { return true }
        return false
    }
}

public struct NexusAppRootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var coordinator: NexusAppCoordinator
    @State private var presentedAppearance: ProfileAppearance?
    @State private var themeTransitionAppearance: ProfileAppearance?
    @State private var themeCurtainOpacity = 0.0

    public init(coordinator: NexusAppCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        Group {
            if let requirement = coordinator.mandatoryUpdateRequirement {
                NexusMandatoryUpdateRequiredView(requirement: requirement)
            } else if coordinator.isTerminatingSession {
                NexusSessionTerminationView()
            } else if showsStartupSplash {
                startupView
            } else {
                switch coordinator.authStore.route {
                case let .authenticated(profile):
                    NexusAuthenticatedShell(
                        isDevelopmentPreview: coordinator.isDevelopmentPreview,
                        pendingRoute: coordinator.pendingAppRoute,
                        profile: profile,
                        chatListStore: coordinator.chatListStore(
                            for: profile.userID
                        ),
                        navigationRestorationCache: coordinator.database,
                        navigationRestorationPersistenceLane:
                            coordinator.navigationRestorationPersistenceLane,
                        navigationRestorationPersistencePermit:
                            coordinator.navigationRestorationPersistencePermit(
                                for: profile.userID
                            ),
                        audioPlaybackSession: coordinator.audioPlaybackSession(for: profile.userID),
                        isCallPresented: isCallPresented,
                        isCallCurrentlyPresented: { isCallPresented },
                        conversationStore: { chat in
                            coordinator.messagingStore(
                                for: profile.userID,
                                chat: chat
                            )
                        },
                        cachedConversationPreview: { chat in
                            coordinator.cachedMessagingPreview(for: profile.userID, chat: chat)
                        },
                        cachedLastMessageDelivery: { chat in
                            coordinator.cachedLastMessageDelivery(for: profile.userID, chat: chat)
                        },
                        cachedConversationPeerID: { chat in
                            coordinator.cachedConversationPeerID(for: profile.userID, chat: chat)
                        },
                        hydrateChatListDraftPreviews: {
                            await coordinator.hydrateChatListDraftPreviews(for: profile.userID)
                        },
                        revokeConversationStore: { chat in
                            coordinator.revokeMessagingStore(
                                for: profile.userID,
                                chatID: chat.chatID
                            )
                        },
                        callHistoryStore: coordinator.callHistoryStore(
                            for: profile.userID
                        ),
                        contactsStore: coordinator.communitiesStore(
                            for: profile.userID,
                            section: .contacts
                        ),
                        communityDirectoryStore: coordinator.communitiesStore(
                            for: profile.userID,
                            section: .groups
                        ),
                        profileStore: coordinator.profileStore(
                            for: profile.userID
                        ),
                        notificationSettingsStore:
                            coordinator.notificationSettingsStore(
                                for: profile.userID
                            ),
                        storiesStore: coordinator.storiesStore(
                            for: profile.userID
                        ),
                        feedStore: coordinator.feedStore(for: profile),
                        deletionStore: coordinator.accountDeletionStore(
                            for: profile
                        ),
                        deletionContractConfigured:
                            coordinator.isAccountDeletionContractConfigured,
                        claimRoute: { id, accountID in
                            coordinator.claimPendingRoute(
                                id: id,
                                for: accountID
                            )
                        },
                        completeRoute: coordinator.completePendingRoute,
                        startConversationCall: { chat, video in
                            try await coordinator.startCall(
                                in: chat,
                                currentUserID: profile.userID,
                                video: video
                            )
                        },
                        resolveConversationPeerID: { chat in
                            try await coordinator.conversationPeerID(
                                in: chat,
                                currentUserID: profile.userID
                            )
                        },
                        repeatCall: { record, video in
                            try await coordinator.repeatCall(
                                record,
                                video: video
                            )
                        },
                        startContactCall: { peerID, peerLabel, video in
                            try await coordinator.startCall(
                                withPeerID: peerID,
                                peerLabel: peerLabel,
                                video: video
                            )
                        },
                        openContactChat: { peerID in
                            try await coordinator.personalChat(
                                withPeerID: peerID,
                                currentUserID: profile.userID
                            )
                        },
                        logout: coordinator.logout
                    )
                default:
                    NexusAuthView(store: coordinator.authStore)
                }
            }
        }
        .id(rootPresentationKey)
        .transition(rootPresentationTransition)
        .animation(
            rootPresentationAnimation,
            value: rootPresentationKey
        )
        .preferredColorScheme(rootColorScheme)
        .overlay {
            themeTransitionCurtain
        }
        .environment(
            \.locale,
            Locale(identifier: coordinator.profileLanguage.rawValue)
        )
        .onAppear(perform: coordinator.start)
        .task(id: coordinator.profileAppearance) {
            await transitionTheme(to: coordinator.profileAppearance)
        }
        .onChange(of: reduceMotion) { _, isReduced in
            guard isReduced else { return }
            presentedAppearance = coordinator.profileAppearance
            themeTransitionAppearance = nil
            themeCurtainOpacity = 0
        }
        .task(id: coordinator.authStore.route) {
            coordinator.reconcileStartupWarning(
                for: coordinator.authStore.route
            )
            coordinator.resumePendingOutbox()
            await coordinator.synchronizeNotificationSession()
            async let realtime: Void = coordinator.synchronizeRealtimeSession()
            async let calls: Void = coordinator.synchronizeCallSession()
            _ = await (realtime, calls)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { coordinator.resumePendingOutbox() }
        }
        #if os(iOS)
        .fullScreenCover(
            isPresented: Binding(
                get: {
                    coordinator.mandatoryUpdateRequirement == nil
                        && coordinator.activeCallPresentation?.isPresented
                            == true
                },
                set: { isPresented in
                    if !isPresented {
                        coordinator.activeCallPresentation?
                            .dismissEndedCall()
                    }
                }
            )
        ) {
            if let model = coordinator.activeCallPresentation,
               let tracks = coordinator.activeCallVideoTracks
            {
                ZStack {
                    NexusActiveCallView(model: model, videoTracks: tracks)
                    if scenePhase != .active { NexusPrivacyShield() }
                }
                .interactiveDismissDisabled(true)
            }
        }
        #endif
        .overlay {
            if scenePhase != .active { NexusPrivacyShield() }
        }
    }

    private var rootColorScheme: ColorScheme {
        return (presentedAppearance ?? coordinator.profileAppearance) == .dark
            ? .dark : .light
    }

    @ViewBuilder
    private var themeTransitionCurtain: some View {
        if let appearance = themeTransitionAppearance,
           themeCurtainOpacity > 0
        {
            (appearance == .dark ? Color.black : Color.white)
                .opacity(themeCurtainOpacity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @MainActor
    private func transitionTheme(to appearance: ProfileAppearance) async {

        guard let current = presentedAppearance else {
            presentedAppearance = appearance
            return
        }
        guard current != appearance else {
            // A superseding task can target the palette that is still being
            // presented while the cancelled predecessor left its curtain up.
            themeTransitionAppearance = nil
            themeCurtainOpacity = 0
            return
        }
        guard !reduceMotion else {
            presentedAppearance = appearance
            themeTransitionAppearance = nil
            themeCurtainOpacity = 0
            return
        }

        themeTransitionAppearance = appearance
        await Task.yield()
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.13)) {
            themeCurtainOpacity = 1
        }
        do {
            try await Task.sleep(for: .milliseconds(130))
        } catch {
            return
        }
        guard !Task.isCancelled else { return }

        // The palette swaps only while the dedicated curtain fully obscures
        // it. No implicit animation is installed on the full application tree.
        presentedAppearance = appearance
        withAnimation(.easeInOut(duration: 0.20)) {
            themeCurtainOpacity = 0
        }
        do {
            try await Task.sleep(for: .milliseconds(200))
        } catch {
            return
        }
        guard !Task.isCancelled else { return }
        themeTransitionAppearance = nil
    }

    private var isCallPresented: Bool {
        #if os(iOS)
        coordinator.activeCallPresentation?.isPresented == true
        #else
        false
        #endif
    }

    private var rootPresentationKey: NexusRootPresentationKey {
        if coordinator.mandatoryUpdateRequirement != nil {
            return .mandatoryUpdate
        }
        if coordinator.isTerminatingSession {
            return .terminatingSession
        }
        if !showsStartupSplash {
            if case let .authenticated(profile) = coordinator.authStore.route {
                return .authenticated(profile.userID.rawValue)
            }
            return .authentication
        }
        return coordinator.isPrivacyCleanupBlocked
            ? .privacyCleanupBlocked : .startup
    }

    private var showsStartupSplash: Bool {
        NexusStartupPresentationPolicy.showsSplash(
            isPrepared: coordinator.isPrepared,
            authRoute: coordinator.authStore.route
        )
    }

    /// Session termination and mandatory-update gates replace private content
    /// immediately. Their own foreground content may animate in, but the
    /// protected screen underneath is never retained for a cross-fade.
    private var rootPresentationTransition: AnyTransition {
        switch rootPresentationKey {
        case .terminatingSession, .mandatoryUpdate:
            return .identity
        default:
            return NexusMotion.presentationTransition(
                reduceMotion: reduceMotion
            )
        }
    }

    private var rootPresentationAnimation: Animation? {
        switch rootPresentationKey {
        case .terminatingSession, .mandatoryUpdate:
            return nil
        default:
            return NexusMotion.resolved(
                .standard,
                reduceMotion: reduceMotion
            )
        }
    }

    private var startupView: some View {
        Group {
            if coordinator.isPrivacyCleanupBlocked {
                ZStack {
                    NexusAmbientBackground()
                    VStack(spacing: NexusSpacing.lg) {
                        NexusBrandMark()
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 38, weight: .semibold))
                            .foregroundStyle(NexusColor.warning)
                        Text(
                            coordinator
                                .requiresProcessRestartAfterEmergencyPurge
                                ? "Требуется перезапуск приложения"
                                : "Требуется завершить защищённую очистку"
                        )
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                        Text(
                            coordinator.startupWarning
                                ?? "Вход временно заблокирован для защиты локальных данных."
                        )
                        .font(.subheadline)
                        .foregroundStyle(NexusColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        if !coordinator
                            .requiresProcessRestartAfterEmergencyPurge
                        {
                            Button("Повторить очистку") {
                                coordinator.retryPrivacyCleanup()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(NexusColor.electricBlue)
                        }
                    }
                    .padding(NexusSpacing.xl)
                    .nexusEntrance(offset: 12)
                }
            } else {
                NexusStartupSplash()
            }
        }
    }
}

private enum NexusRootPresentationKey: Hashable {
    case startup
    case privacyCleanupBlocked
    case authentication
    case authenticated(String)
    case terminatingSession
    case mandatoryUpdate
}

private struct NexusSessionTerminationView: View {
    var body: some View {
        ZStack {
            NexusAmbientBackground()
            VStack(spacing: NexusSpacing.md) {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.large)
                    .tint(NexusColor.loadingIndicator)
                Text("Завершаем защищённую сессию…")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(NexusColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(NexusSpacing.xl)
            .nexusEntrance(offset: 8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Завершаем защищённую сессию")
    }
}

struct NexusMandatoryUpdatePresentation: Equatable, Sendable {
    let title: String
    let message: String
    let actionTitle: String
    let appStoreURL: URL?

    init(requirement: MandatoryUpdateRequirement) {
        title = "Требуется обновление"
        if let minimumBuild = requirement.minimumBuild {
            message =
                "Эта версия больше не поддерживается. Для продолжения установите сборку \(minimumBuild) или новее."
        } else {
            message =
                "Эта версия больше не поддерживается. Установите актуальную версию приложения, чтобы продолжить."
        }
        actionTitle = "Открыть App Store"
        appStoreURL = requirement.appStoreURL
    }

    var canOpenAppStore: Bool { appStoreURL != nil }
}

private struct NexusMandatoryUpdateRequiredView: View {
    @Environment(\.openURL) private var openURL
    private let presentation: NexusMandatoryUpdatePresentation

    init(requirement: MandatoryUpdateRequirement) {
        presentation = NexusMandatoryUpdatePresentation(
            requirement: requirement
        )
    }

    var body: some View {
        ZStack {
            NexusAmbientBackground()
            VStack(spacing: NexusSpacing.lg) {
                Image(systemName: "arrow.down.app.fill")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(NexusColor.electricBlue)
                    .accessibilityHidden(true)
                Text(presentation.title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                Text(presentation.message)
                    .font(.body)
                    .foregroundStyle(NexusColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(presentation.actionTitle) {
                    guard let url = presentation.appStoreURL else { return }
                    openURL(url)
                }
                .buttonStyle(.borderedProminent)
                .tint(NexusColor.electricBlue)
                .disabled(!presentation.canOpenAppStore)

                if !presentation.canOpenAppStore {
                    Text(
                        "Ссылка на App Store не опубликована сервером. Закройте приложение и обновите его через App Store."
                    )
                    .font(.footnote)
                    .foregroundStyle(NexusColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(NexusSpacing.xl)
            .frame(maxWidth: 480)
            .nexusEntrance(offset: 12)
        }
        .accessibilityElement(children: .contain)
    }
}

enum NexusShellTab: String, CaseIterable, Hashable, Sendable {
    case feed
    case calls
    case chats
    case settings
    case search

    /// Search is rendered as the detached iOS search role, not as a fifth
    /// product destination inside the four-item tab capsule.
    static let allCases: [NexusShellTab] = [
        .feed,
        .calls,
        .chats,
        .settings,
    ]

    var title: String {
        switch self {
        case .feed: "Лента"
        case .calls: "Звонки"
        case .chats: "Чаты"
        case .settings: "Настройки"
        case .search: "Поиск"
        }
    }

    func title(locale: Locale) -> String {
        guard locale.language.languageCode?.identifier == "en" else { return title }
        switch self {
        case .feed: return "Feed"
        case .calls: return "Calls"
        case .chats: return "Chats"
        case .settings: return "Settings"
        case .search: return "Search"
        }
    }

    var systemImage: String {
        switch self {
        case .feed: "rectangle.stack"
        case .calls: "phone"
        case .chats: "bubble.left.and.bubble.right"
        case .settings: "gearshape.fill"
        case .search: "magnifyingglass"
        }
    }

    var selectedSystemImage: String {
        switch self {
        case .feed: "rectangle.stack.fill"
        case .calls: "phone.fill"
        case .chats: "bubble.left.and.bubble.right.fill"
        case .settings: "gearshape.fill"
        case .search: "magnifyingglass"
        }
    }
}

struct NexusShellTabSelectionResult: Equatable, Sendable {
    let selection: NexusShellTab
    let lastContent: NexusShellTab
}

/// The detached search orb is a reversible presentation, not a fifth
/// navigation stack. A second selection request closes it back to the exact
/// content tab that was visible before search.
enum NexusShellTabSelectionPolicy {
    static func searchScope(lastContent: NexusShellTab) -> NexusShellTab {
        lastContent == .search ? .chats : lastContent
    }

    static func resolve(
        current: NexusShellTab,
        lastContent: NexusShellTab,
        requested: NexusShellTab
    ) -> NexusShellTabSelectionResult {
        if requested == .search {
            if current == .search {
                return NexusShellTabSelectionResult(
                    selection: lastContent == .search ? .chats : lastContent,
                    lastContent: lastContent == .search ? .chats : lastContent
                )
            }
            return NexusShellTabSelectionResult(
                selection: .search,
                lastContent: current == .search ? lastContent : current
            )
        }
        return NexusShellTabSelectionResult(
            selection: requested,
            lastContent: requested
        )
    }
}

private struct NexusAuthenticatedShell: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase

    let isDevelopmentPreview: Bool
    let pendingRoute: PendingNexusAppRoute?
    let profile: UserProfile
    let chatListStore: ChatListStore
    let navigationRestorationCache: any AppNavigationRestorationCache
    let navigationRestorationPersistenceLane:
        AppNavigationRestorationPersistenceLane
    let navigationRestorationPersistencePermit:
        AppNavigationRestorationPersistencePermit?
    let audioPlaybackSession: NexusAudioPlaybackSession
    let isCallPresented: Bool
    let isCallCurrentlyPresented: @MainActor () -> Bool
    let conversationStore: (ChatSummary) -> MessagingStore
    let cachedConversationPreview: (ChatSummary) -> [ChatListPreviewMessage]
    let cachedLastMessageDelivery: (ChatSummary) -> MessageDeliveryState?
    let cachedConversationPeerID: (ChatSummary) -> String?
    let hydrateChatListDraftPreviews: @MainActor () async -> Void
    let revokeConversationStore: (ChatSummary) -> Void
    let callHistoryStore: CallHistoryStore
    let contactsStore: NexusCommunitiesStore
    let communityDirectoryStore: NexusCommunitiesStore
    let profileStore: ProfileStore
    let notificationSettingsStore: NotificationSettingsStore
    let storiesStore: NexusStoriesStore
    let feedStore: NexusFeedStore
    let deletionStore: AccountDeletionStore
    let deletionContractConfigured: Bool
    let claimRoute: (UUID, AccountID) -> NexusAppRoute?
    let completeRoute: (UUID) -> Void
    let startConversationCall:
        @MainActor (ChatSummary, Bool) async throws -> Void
    let resolveConversationPeerID:
        @MainActor (ChatSummary) async throws -> String
    let repeatCall:
        @MainActor (CallHistoryRecord, Bool) async throws -> Void
    let startContactCall:
        @MainActor (String, String, Bool) async throws -> Void
    let openContactChat:
        @MainActor (String) async throws -> ChatSummary
    let logout: () -> Void

    @State private var selection: NexusShellTab = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--nexus-ui-preview-feed") { return .feed }
        if arguments.contains("--nexus-ui-preview-calls") { return .calls }
        if arguments.contains("--nexus-ui-preview-settings") { return .settings }
        if arguments.contains("--nexus-ui-preview-search") { return .search }
        #endif
        return .chats
    }()
    @State private var lastContentSelection: NexusShellTab = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--nexus-ui-preview-feed") { return .feed }
        if arguments.contains("--nexus-ui-preview-calls") { return .calls }
        if arguments.contains("--nexus-ui-preview-settings") { return .settings }
        #endif
        return .chats
    }()
    @State private var selectedChatRoute: SelectedChatRoute?
    @State private var audioMessageRouting = AudioMessageRouteController()
    @State private var selectedCommunityProfileID: String?
    @State private var showsCommunityDirectory = false
    @State private var showsContactDirectory = false
    @State private var routedContactID: String?
    @State private var conversationProfileError: String?
    @State private var pendingRouteNotice: String?
    @State private var appLockGate = AppLockStartupGateState()
    @State private var didApplyDevelopmentPreviewDestination = false
    @State private var storyComposerRequest = 0
    @State private var selectedChatStory: ChatListStoryRoute?
    @State private var feedShare: FeedSharePayload?
    @State private var showsNewMessageComposer = false
    @State private var showsLogoutConfirmation = false
    @State private var navigationRestoration =
        AppNavigationRestorationController()
    @Namespace private var chatNavigationNamespace

    var body: some View {
        Group {
            if appLockGate.phase == .checking {
                NexusStartupSplash()
            } else {
                newMessagePresentation(rootSurface)
            }
        }
        .sheet(item: $feedShare) { payload in
            FeedChatShareSheet(
                text: payload.text,
                chatListStore: chatListStore,
                conversationStore: conversationStore,
                openChat: { chat in
                    navigationRestoration.invalidatePendingRestoration()
                    selection = .chats
                    selectedChatRoute = SelectedChatRoute(chat: chat)
                }
            )
        }
        .tint(NexusColor.textPrimary)
        .environment(\.nexusAudioFocus, audioPlaybackSession.audioFocus)
        .environment(\.nexusWillBeginAudioRecording, { audioPlaybackSession.audioFocus.stopAll() })
        .onChange(of: isCallPresented) { _, presented in
            if presented {
                audioMessageRouting.cancel()
                selectedChatStory = nil
                audioPlaybackSession.audioFocus.stopAll()
            }
        }
        .onChange(of: appLockGate.phase) { _, phase in
            if phase != .unlocked {
                audioMessageRouting.cancel()
                selectedChatStory = nil
                audioPlaybackSession.audioFocus.stopAll()
            }
        }
        .environment(
            \.nexusConversationHostIsVisible,
            appLockGate.phase == .unlocked
        )
        .task(id: chatListStore.chats.first?.chatID) {
            presentDevelopmentPreviewDestinationIfRequested()
        }
        .task(id: pendingRoute?.id) {
            guard appLockGate.phase == .unlocked else { return }
            #if DEBUG
            guard !isDevelopmentPreview else { return }
            #endif
            await handlePendingRoute()
        }
        .onChange(of: chatListStore.chats) { _, chats in
            reconcileSelectedChatRoute(with: chats)
        }
        .onChange(of: chatListStore.dataOrigin) { _, _ in
            reconcileSelectedChatRoute(with: chatListStore.chats)
        }
        .alert(
            "Nexus",
            isPresented: Binding(
                get: { pendingRouteNotice != nil },
                set: { if !$0 { pendingRouteNotice = nil } }
            )
        ) {
            Button(shellCopy("Понятно", "OK"), role: .cancel) {
                pendingRouteNotice = nil
            }
        } message: {
            Text(pendingRouteNotice ?? "")
        }
        .task(id: profile.userID) {
            await prepareAppLockGate()
        }
        .task(id: appLockGate.phase) {
            guard appLockGate.phase == .unlocked else { return }
            #if DEBUG
            if isDevelopmentPreview {
                // Visual-test destinations must win over a persisted user tab.
                // The regular chat-list task below may run again once its
                // deterministic fixture is available.
                presentDevelopmentPreviewDestinationIfRequested()
                return
            }
            #endif
            guard activateNavigationRestorationController() else { return }
            if pendingRoute != nil {
                await handlePendingRoute()
                return
            }
            await restoreNavigationIfEligible()
        }
        .task(id: profile.userID) {
            guard profileStore.entitlementsPhase == .idle else { return }
            profileStore.loadEntitlements()
            await profileStore.waitForEntitlementsOperation()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                audioMessageRouting.cancel()
                navigationRestoration.flush(
                    cache: navigationRestorationCache,
                    persistenceLane: navigationRestorationPersistenceLane
                )
            }
            guard newPhase == .background else { return }
            if appLockGate.phase == .locked
                || profileStore.appLockState?.isEnabled == true
                || Self.cachedAppLockEnabled(for: profile.userID) == true
            {
                appLockGate.lock()
            }
        }
        .onChange(of: selection) { previous, current in
            audioMessageRouting.cancel()
            if previous == .search, current != .search {
                chatListStore.searchQuery = ""
            }
            scheduleNavigationRestorationWrite()
        }
        .onChange(of: selectedChatRoute) { _, _ in
            audioMessageRouting.cancel()
            scheduleNavigationRestorationWrite()
        }
        .onChange(of: profileStore.appLockState) { _, newState in
            guard let newState else { return }
            Self.cacheAppLock(
                newState.isEnabled,
                for: profile.userID
            )
            if appLockGate.isAuthoritativeLookupPending {
                appLockGate.receiveAuthoritativeState(
                    enabled: newState.isEnabled
                )
            } else if !newState.isEnabled {
                appLockGate.authoritativeDisableArrivedOutsideStartup()
            }
        }
        .onChange(of: profileStore.appLockPhase) { _, newPhase in
            guard appLockGate.isAuthoritativeLookupPending else { return }
            switch newPhase {
            case .loaded:
                guard let state = profileStore.appLockState else {
                    appLockGate.authoritativeLookupUnavailable()
                    return
                }
                Self.cacheAppLock(state.isEnabled, for: profile.userID)
                appLockGate.receiveAuthoritativeState(
                    enabled: state.isEnabled
                )
            case .failed:
                appLockGate.authoritativeLookupUnavailable()
            case .idle, .loading:
                break
            }
        }
        #if os(iOS)
        .fullScreenCover(
            isPresented: Binding(
                get: { appLockGate.phase == .locked },
                set: { _ in }
            )
        ) {
            NexusAppLockGateView(
                store: profileStore,
                userID: profile.userID.rawValue,
                unlockAttemptID: appLockGate.unlockAttemptID,
                canRetryServerCheck: appLockGate.canRetryServerCheck,
                unlock: acceptUserUnlock,
                retry: { await refreshAppLockGate() }
            )
            .interactiveDismissDisabled(true)
        }
        #else
        .sheet(
            isPresented: Binding(
                get: { appLockGate.phase == .locked },
                set: { _ in }
            )
        ) {
            NexusAppLockGateView(
                store: profileStore,
                userID: profile.userID.rawValue,
                unlockAttemptID: appLockGate.unlockAttemptID,
                canRetryServerCheck: appLockGate.canRetryServerCheck,
                unlock: acceptUserUnlock,
                retry: { await refreshAppLockGate() }
            )
            .interactiveDismissDisabled(true)
        }
        #endif
        .onAppear {
            guard appLockGate.phase == .unlocked else { return }
            _ = activateNavigationRestorationController()
        }
        .onDisappear {
            audioMessageRouting.cancel()
            navigationRestoration.deactivate()
        }
    }

    @ViewBuilder
    private func newMessagePresentation<Content: View>(
        _ content: Content
    ) -> some View {
        #if os(iOS)
        content
            .fullScreenCover(isPresented: $showsNewMessageComposer) {
                NexusNewMessageView(
                    store: contactsStore,
                    openContact: openPersonalChat
                )
            }
            .sheet(
                isPresented: $showsContactDirectory,
                onDismiss: { routedContactID = nil }
            ) {
                contactDirectoryPresentation
            }
        #else
        content
            .sheet(isPresented: $showsNewMessageComposer) {
                NexusNewMessageView(
                    store: contactsStore,
                    openContact: openPersonalChat
                )
            }
            .sheet(
                isPresented: $showsContactDirectory,
                onDismiss: { routedContactID = nil }
            ) {
                contactDirectoryPresentation
            }
        #endif
    }

    private var contactDirectoryPresentation: some View {
        NavigationStack {
            NexusCommunitiesView(
                store: contactsStore,
                sections: [.contacts],
                title: shellCopy("Контакты", "Contacts"),
                routedContactID: $routedContactID,
                callAction: startContactCall,
                messageAction: openPersonalChat
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(shellCopy("Закрыть", "Close")) {
                        showsContactDirectory = false
                    }
                }
            }
        }
    }

    private var rootSurface: some View {
        // Reserve real layout height: UIKit-backed tabs can ignore an outer
        // safe-area inset and otherwise place the chat toolbar under the player.
        VStack(spacing: 0) {
            if showsAudioMiniPlayer {
                NexusAudioMiniPlayer(session: audioPlaybackSession, openMessage: openAudioMessage)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
            Group {
                #if DEBUG
                if isDevelopmentPreview,
                   ProcessInfo.processInfo.arguments.contains(
                       "--nexus-ui-preview-community-profile"
                   )
                {
                    NavigationStack {
                        NexusCommunityProfileView(
                            store: communityDirectoryStore,
                            communityID: DevelopmentPreviewCommunitiesAPI.communityID
                        )
                    }
                } else if isDevelopmentPreview,
                          ProcessInfo.processInfo.arguments.contains("--nexus-ui-preview-status") {
                    storyManagement
                } else {
                    shellTabs
                }
                #else
                shellTabs
                #endif
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showsAudioMiniPlayer)
    }

    private var showsAudioMiniPlayer: Bool {
        audioPlaybackSession.current != nil && appLockGate.phase == .unlocked
            && selectedChatRoute == nil && !isCallPresented
    }

    private func openAudioMessage(_ destination: NexusAudioPlaybackDestination) {
        let requestedTab = selection
        let accountID = AccountID(profile.userID.rawValue)
        audioMessageRouting.open {
            if let existing = chatListStore.chats.first(where: { $0.chatID == destination.chatID }) {
                return existing
            }
            return try await authoritativeSearchChat(chatID: destination.chatID.rawValue)
        } isAuthorized: {
            destination.accountID == accountID
                && audioPlaybackSession.accountID == accountID
                && !audioPlaybackSession.isRevoked
                && !isCallCurrentlyPresented()
                && appLockGate.phase == .unlocked
                && scenePhase == .active
                && selection == requestedTab
                && selectedChatRoute == nil
                && feedShare == nil && !showsNewMessageComposer
                && !showsContactDirectory && !showsCommunityDirectory
                && selectedCommunityProfileID == nil
                && audioPlaybackSession.current?.destination == destination
        } onOpen: { chat in
            guard chat.accountID == accountID, chat.chatID == destination.chatID else { return }
            navigationRestoration.invalidatePendingRestoration()
            selection = .chats
            lastContentSelection = .chats
            selectedChatRoute = SelectedChatRoute(chat: chat, messageID: destination.messageID?.rawValue)
        } onFailure: { failure in
            switch failure {
            case .accessUnavailable:
                audioPlaybackSession.close()
                pendingRouteNotice = shellCopy("Этот чат больше недоступен.", "This conversation is no longer available.")
            case .temporary:
                pendingRouteNotice = shellCopy(
                    "Не удалось открыть чат. Проверьте подключение и попробуйте ещё раз.",
                    "Could not open this conversation. Check your connection and try again."
                )
            }
        }
    }

    /// Deterministic visual-test entry point. It is compiled to a no-op in
    /// Release and never bypasses production auth or networking.
    @MainActor
    private func presentDevelopmentPreviewDestinationIfRequested() {
        #if DEBUG
        // Preview startup clears a previous route before it unlocks the shell.
        // Consume a requested destination only after that reset has finished.
        guard isDevelopmentPreview, appLockGate.phase == .unlocked,
              !didApplyDevelopmentPreviewDestination else { return }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--nexus-ui-preview-community-profile") {
            didApplyDevelopmentPreviewDestination = true
            return
        }
        if arguments.contains("--nexus-ui-preview-feed") {
            selection = .feed
            didApplyDevelopmentPreviewDestination = true
            return
        }
        if arguments.contains("--nexus-ui-preview-contact-profile") {
            selection = .chats
            routedContactID = "preview-penguin"
            showsContactDirectory = true
            didApplyDevelopmentPreviewDestination = true
            return
        }
        if arguments.contains("--nexus-ui-preview-contacts") {
            selection = .chats
            showsNewMessageComposer = true
            didApplyDevelopmentPreviewDestination = true
            return
        }
        if arguments.contains("--nexus-ui-preview-calls") {
            selection = .calls
            didApplyDevelopmentPreviewDestination = true
            return
        }
        if arguments.contains("--nexus-ui-preview-settings") {
            selection = .settings
            didApplyDevelopmentPreviewDestination = true
            return
        }
        if arguments.contains("--nexus-ui-preview-search") {
            selection = .search
            didApplyDevelopmentPreviewDestination = true
            return
        }
        selection = .chats
        guard arguments.contains("--nexus-ui-preview-chat") else {
            didApplyDevelopmentPreviewDestination = true
            return
        }
        chatListStore.start()
        guard selectedChatRoute == nil else { return }
        let chat = arguments.contains("--nexus-ui-preview-group")
            ? chatListStore.chats.first(where: { $0.kind == .group })
            : chatListStore.chats.first
        guard let chat else { return }
        didApplyDevelopmentPreviewDestination = true
        selectedChatRoute = SelectedChatRoute(chat: chat)
        #endif
    }

    @ViewBuilder
    private var shellTabs: some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            modernTabs
        } else {
            legacyTabs
        }
        #else
        legacyTabs
        #endif
    }

    private var storyOwner: StoryOwnerSummary {
        let presented = profileStore.profile ?? profile
        return StoryOwnerSummary(
            id: presented.userID.rawValue,
            username: presented.username,
            displayName: presented.displayName,
            avatarURL: presented.avatarURL
        )
    }

    @ViewBuilder
    private var scopedSearch: some View {
        switch NexusShellTabSelectionPolicy.searchScope(lastContent: lastContentSelection) {
        case .feed:
            NavigationStack {
                NexusFeedView(store: feedStore.searchProjection(), onCloseSearch: dismissDetachedSearch, onShare: { text in
                    feedShare = FeedSharePayload(text: text)
                })
            }
        case .calls:
            NavigationStack {
                CallHistoryView(store: callHistoryStore, onCloseSearch: dismissDetachedSearch, startCall: repeatCall)
            }
        case .settings:
            NavigationStack {
                ProfileSearchView(store: profileStore, notificationSettingsStore: notificationSettingsStore,
                                  close: dismissDetachedSearch)
            }
        case .chats, .search:
            chats(initiallyPresentsSearch: true)
        }
    }

    private var feedTab: some View {
        NavigationStack {
            NexusFeedView(store: feedStore, onOpenSearch: {
                shellTabSelection.wrappedValue = .search
            }, onShare: { text in
                feedShare = FeedSharePayload(text: text)
            })
        }
        .modifier(NexusShellTabEntranceModifier(isSelected: selection == .feed))
    }

    private var storyManagement: some View {
        let presentedProfile = profileStore.profile ?? profile
        return NavigationStack {
            NexusStatusView(
                store: storiesStore,
                currentUser: StoryOwnerSummary(
                    id: presentedProfile.userID.rawValue,
                    username: presentedProfile.username,
                    displayName: presentedProfile.displayName,
                    avatarURL: presentedProfile.avatarURL
                )
            )
        }
    }

    private var callsTab: some View {
        NavigationStack {
            CallHistoryView(
                store: callHistoryStore,
                startCall: repeatCall
            )
        }
        .modifier(NexusShellTabEntranceModifier(isSelected: selection == .calls))
    }

    private var settingsTab: some View {
        NavigationStack {
            NexusProfileView(
                store: profileStore,
                notificationSettingsStore: notificationSettingsStore,
                openRecentCalls: {
                    navigationRestoration.invalidatePendingRestoration()
                    selection = .calls
                }
            ) {
                profileFooter
            }
        }
        .modifier(NexusShellTabEntranceModifier(isSelected: selection == .settings))
    }

    #if os(iOS)
    @available(iOS 18.0, *)
    private var modernTabs: some View {
        TabView(selection: shellTabSelection) {
            Tab(value: NexusShellTab.feed) {
                feedTab
            } label: {
                shellTabLabel(.feed)
            }

            Tab(value: NexusShellTab.calls) {
                callsTab
            } label: {
                shellTabLabel(.calls)
            }

            Tab(value: NexusShellTab.chats) {
                chats()
            } label: {
                shellTabLabel(.chats)
            }

            Tab(value: NexusShellTab.settings) {
                settingsTab
            } label: {
                shellTabLabel(.settings)
            }

            Tab(value: NexusShellTab.search, role: .search) {
                scopedSearch.id(lastContentSelection)
            } label: {
                shellTabLabel(.search)
            }
        }
    }
    #endif

    private var legacyTabs: some View {
        TabView(selection: shellTabSelection) {
            feedTab
            .tag(NexusShellTab.feed)
            .tabItem {
                shellTabLabel(.feed)
            }

            callsTab
            .tag(NexusShellTab.calls)
            .tabItem {
                shellTabLabel(.calls)
            }

            chats()
                .tag(NexusShellTab.chats)
                .tabItem {
                    shellTabLabel(.chats)
                }

            settingsTab
            .tag(NexusShellTab.settings)
            .tabItem {
                shellTabLabel(.settings)
            }
        }
    }

    private func shellTabLabel(_ tab: NexusShellTab) -> some View {
        NexusShellTabLabel(
            tab: tab,
            isSelected: selection == tab,
            unreadCount: tab == .chats ? chatListStore.unreadTotal : 0
        )
    }

    @MainActor
    private func prepareAppLockGate() async {
        if isDevelopmentPreview {
            // UI review must not inherit navigation or a fail-closed app-lock
            // lookup from the production installation sharing this bundle ID.
            selectedChatRoute = nil
            appLockGate.receiveAuthoritativeState(enabled: false)
            return
        }
        await runBoundedAppLockLookup()
    }

    @MainActor
    private func refreshAppLockGate() async {
        let cached = Self.cachedAppLockEnabled(for: profile.userID)
        appLockGate.beginAuthoritativeLookup(cached: cached)
        profileStore.refreshAppLockState()
        await waitForBoundedAppLockLookup()
    }

    private func acceptUserUnlock(_ attemptID: UUID) {
        guard scenePhase == .active else { return }
        _ = appLockGate.userDidUnlock(attemptID: attemptID)
    }

    @MainActor
    private func restoreNavigationIfEligible() async {
        guard appLockGate.phase == .unlocked,
              activateNavigationRestorationController()
        else { return }
        guard AppNavigationRestorationAdmissionPolicy.permitsRestore(
            authenticatedUserID: profile.userID,
            chatListAccountID: chatListStore.accountID,
            appLockPhase: appLockGate.phase,
            isDevelopmentPreview: isDevelopmentPreview,
            hasPendingExternalRoute: pendingRoute != nil,
            hasSelectedChatRoute: selectedChatRoute != nil
        ) else { return }
        let accountID = AccountID(profile.userID.rawValue)
        guard let attempt = navigationRestoration.beginRestoration(),
              let snapshot = await navigationRestoration.load(
                  attempt,
                  cache: navigationRestorationCache,
                  persistenceLane: navigationRestorationPersistenceLane
              ),
              navigationRestoration.isCurrent(attempt),
              appLockGate.phase == .unlocked,
              pendingRoute == nil,
              selectedChatRoute == nil
        else { return }

        selection = snapshot.draft.lastTab
        lastContentSelection = snapshot.draft.lastTab
        guard snapshot.draft.lastTab == .chats,
              let chatIDRaw = snapshot.draft.chatID
        else { return }

        let chatID = ChatID(chatIDRaw)
        var localCandidate = chatListStore.chats.first(where: {
            $0.accountID == accountID && $0.chatID == chatID
        })
        if localCandidate == nil {
            localCandidate = await chatListStore.cachedChatForRestoration(
                chatID: chatID
            )
        }

        if let localCandidate,
           SelectedChatRouteRefreshPolicy.isEligibleForRestoration(
               localCandidate,
               accountID: accountID
           ), navigationRestoration.isCurrent(attempt),
           selectedChatRoute == nil
        {
            presentRestoredChat(
                localCandidate,
                anchor: snapshot.draft.anchor
            )
            if chatListStore.scope.isArchived != localCandidate.isArchived {
                chatListStore.selectScope(
                    localCandidate.isArchived ? .archive : .inbox
                )
            }
            let confirmed = await chatListStore.reconcileAuthoritatively()
            guard confirmed,
                  navigationRestoration.isCurrent(attempt),
                  selectedChatRoute == nil
            else { return }
            await navigationRestoration.replaceImmediately(
                .tabOnly(.chats),
                cache: navigationRestorationCache,
                persistenceLane: navigationRestorationPersistenceLane
            )
            return
        }

        // No local candidate means no provisional route. The existing chat
        // refresh may still confirm it without making network availability a
        // prerequisite for showing the rest of the shell.
        let confirmed = await chatListStore.reconcileAuthoritatively()
        guard confirmed,
              navigationRestoration.isCurrent(attempt),
              appLockGate.phase == .unlocked,
              pendingRoute == nil,
              selectedChatRoute == nil
        else { return }
        var authoritativeCandidate = chatListStore.chats.first(where: {
            $0.accountID == accountID && $0.chatID == chatID
        })
        if authoritativeCandidate == nil {
            authoritativeCandidate = await chatListStore
                .cachedChatForRestoration(chatID: chatID)
        }
        guard let authoritativeCandidate,
              SelectedChatRouteRefreshPolicy.isEligibleForRestoration(
                  authoritativeCandidate,
                  accountID: accountID
              )
        else {
            await navigationRestoration.replaceImmediately(
                .tabOnly(.chats),
                cache: navigationRestorationCache,
                persistenceLane: navigationRestorationPersistenceLane
            )
            return
        }
        if chatListStore.scope.isArchived != authoritativeCandidate.isArchived {
            chatListStore.selectScope(
                authoritativeCandidate.isArchived ? .archive : .inbox
            )
        }
        presentRestoredChat(
            authoritativeCandidate,
            anchor: snapshot.draft.anchor
        )
    }

    private func presentRestoredChat(
        _ chat: ChatSummary,
        anchor: AppNavigationRestorationAnchor?
    ) {
        selectedChatRoute = SelectedChatRoute(
            chat: chat,
            restorationAnchor: anchor.flatMap { value in
                ConversationRestorationAnchor(appNavigationAnchor: value)
            }
        )
    }

    private func scheduleNavigationRestorationWrite() {
        guard appLockGate.phase == .unlocked,
              !isDevelopmentPreview,
              activateNavigationRestorationController()
        else { return }
        navigationRestoration.schedule(
            currentNavigationRestorationDraft,
            cache: navigationRestorationCache,
            persistenceLane: navigationRestorationPersistenceLane
        )
    }

    @discardableResult
    private func activateNavigationRestorationController() -> Bool {
        let accountID = AccountID(profile.userID.rawValue)
        guard chatListStore.accountID == accountID,
              let navigationRestorationPersistencePermit,
              navigationRestorationPersistencePermit.accountID == accountID
        else {
            navigationRestoration.deactivate()
            return false
        }
        return navigationRestoration.activate(
            accountID: accountID,
            persistencePermit: navigationRestorationPersistencePermit
        )
    }

    private var currentNavigationRestorationDraft:
        AppNavigationRestorationDraft
    {
        let contentTab = selection == .search
            ? lastContentSelection : selection
        let safeTab = contentTab == .search ? NexusShellTab.chats : contentTab
        guard safeTab == .chats,
              let route = selectedChatRoute,
              route.chat.accountID == chatListStore.accountID
        else { return .tabOnly(safeTab) }
        return AppNavigationRestorationDraft(
            lastTab: .chats,
            chatID: route.chat.chatID.rawValue,
            anchor: route.restorationAnchor.map { value in
                AppNavigationRestorationAnchor(conversationAnchor: value)
            }
        )
    }

    private func updateRestorationAnchor(
        _ anchor: ConversationRestorationAnchor?,
        routeID: UUID
    ) {
        guard let route = selectedChatRoute,
              route.id == routeID,
              route.restorationAnchor != anchor
        else { return }
        selectedChatRoute = route.replacingRestorationAnchor(anchor)
    }

    /// Starts the real server lookup but bounds only the startup presentation
    /// wait. `ProfileStore` owns the request and keeps it alive after our short
    /// presentation deadline, allowing its eventual state change to be handled by
    /// `onChange` above without duplicating or weakening backend contracts.
    @MainActor
    private func runBoundedAppLockLookup() async {
        let cached = Self.cachedAppLockEnabled(for: profile.userID)
        appLockGate.beginAuthoritativeLookup(cached: cached)
        profileStore.loadAppLockState()

        await waitForBoundedAppLockLookup()
    }

    @MainActor
    private func waitForBoundedAppLockLookup() async {

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(
            by: AppLockGatePolicy.startupTimeout
        )
        while appLockGate.isAuthoritativeLookupPending {
            guard case .loading = profileStore.appLockPhase,
                  !Task.isCancelled,
                  clock.now < deadline
            else { break }
            let nextPoll = min(
                deadline,
                clock.now.advanced(
                    by: AppLockGatePolicy.startupPollInterval
                )
            )
            do {
                try await clock.sleep(until: nextPoll)
            } catch {
                break
            }
        }

        guard !Task.isCancelled,
              appLockGate.isAuthoritativeLookupPending
        else { return }

        switch profileStore.appLockPhase {
        case .loaded:
            guard let state = profileStore.appLockState else {
                appLockGate.authoritativeLookupUnavailable()
                return
            }
            Self.cacheAppLock(state.isEnabled, for: profile.userID)
            appLockGate.receiveAuthoritativeState(enabled: state.isEnabled)
        case .loading:
            appLockGate.startupDeadlineElapsed()
        case .idle, .failed:
            appLockGate.authoritativeLookupUnavailable()
        }
    }

    private static func cachedAppLockEnabled(for userID: UserID) -> Bool? {
        let key = appLockCacheKey(for: userID)
        guard UserDefaults.standard.object(forKey: key) != nil else {
            return nil
        }
        return UserDefaults.standard.bool(forKey: key)
    }

    private static func cacheAppLock(_ enabled: Bool, for userID: UserID) {
        let key = appLockCacheKey(for: userID)
        // This is presentation state, not a PIN or a PIN verifier. Persist both
        // values so a network outage cannot invent a lock the user never set,
        // while a confirmed enabled value still closes the shell immediately.
        UserDefaults.standard.set(enabled, forKey: key)
    }

    private static func appLockCacheKey(for userID: UserID) -> String {
        "nexus.app-lock.enabled.\(userID.rawValue)"
    }

    private func reconcileSelectedChatRoute(with chats: [ChatSummary]) {
        let previous = selectedChatRoute
        let refreshed = SelectedChatRouteRefreshPolicy.refreshed(
            previous,
            from: chats,
            absenceIsAuthoritative: chatListStore.dataOrigin == .remote
        )
        if previous != nil, refreshed == nil, let chat = previous?.chat {
            revokeConversationStore(chat)
        }
        selectedChatRoute = refreshed

    }

    private func storyGroup(for chat: ChatSummary) -> StoryGroup? {
        guard chat.accountID == AccountID(profile.userID.rawValue), chat.kind == .personal,
              let peerID = cachedConversationPeerID(chat) else { return nil }
        return storiesStore.visibleGroups.first { !$0.isChannel && $0.owner?.id == peerID }
    }

    private func chats(
        initiallyPresentsSearch: Bool = false
    ) -> some View {
        return NavigationStack {
            ChatListView(
                store: chatListStore,
                header: initiallyPresentsSearch ? nil : AnyView(
                    NexusStoryStrip(
                        store: storiesStore,
                        currentUser: storyOwner,
                        composerRequest: storyComposerRequest
                    )
                ),
                allowsHiddenChats:
                    profileStore.entitlements?.allows("hidden_chats") == true,
                initiallyPresentsSearch: initiallyPresentsSearch,
                navigationTransitionNamespace: chatNavigationNamespace,
                onOpenGlobalSearchResult: openGlobalSearchResult,
                onOpenCommunities: {
                    navigationRestoration.invalidatePendingRestoration()
                    showsCommunityDirectory = true
                },
                onComposeNewMessage: {
                    navigationRestoration.invalidatePendingRestoration()
                    showsNewMessageComposer = true
                },
                onCreateStory: { storyComposerRequest += 1 },
                onDismissSearch: {
                    if initiallyPresentsSearch { dismissDetachedSearch() }
                },
                storyState: { chat in
                    guard let group = storyGroup(for: chat) else { return nil }
                    return ChatListStoryState(hasUnviewed: group.hasUnviewed, viewedSegments: group.stories.map(\.viewedByMe))
                },
                onOpenStory: { chat in
                    guard appLockGate.phase == .unlocked, !isCallCurrentlyPresented(),
                          let group = storyGroup(for: chat) else { return }
                    selectedChatStory = ChatListStoryRoute(id: group.id)
                },
                previewMessages: { chat in
                    guard appLockGate.phase == .unlocked else { return [] }
                    return cachedConversationPreview(chat)
                },
                lastMessageDelivery: { chat in
                    guard appLockGate.phase == .unlocked else { return nil }
                    return cachedLastMessageDelivery(chat)
                }
            ) { chat in
                navigationRestoration.invalidatePendingRestoration()
                selectedChatRoute = SelectedChatRoute(
                    chat: chat,
                    navigationTransitionID:
                        ChatNavigationTransitionID(chat: chat)
                )
            }
            .task(id: chatListStore.chats.map(\.chatID)) {
                await hydrateChatListDraftPreviews()
            }
            .navigationDestination(isPresented: $showsCommunityDirectory) {
                NexusCommunitiesView(
                    store: communityDirectoryStore,
                    sections: [.groups, .channels],
                    title: shellCopy("Группы и каналы", "Groups and Channels"),
                    openCommunityChatAction: openCommunityChat
                )
            }
            .navigationDestination(
                isPresented: Binding(
                    get: { selectedChatRoute != nil },
                    set: {
                        if !$0 {
                            navigationRestoration
                                .invalidatePendingRestoration()
                            selectedChatRoute = nil
                        }
                    }
                )
            ) {
                if let route = selectedChatRoute {
                    NexusConversationView(
                        store: conversationStore(route.chat),
                        title: route.chat.title,
                        subtitle: conversationSubtitle(for: route.chat),
                        avatarURL: route.chat.avatarURL,
                        chatKind: route.chat.kind,
                        profileAction: conversationProfileAction(
                            for: route.chat
                        ),
                        callAction: conversationCallAction(for: route.chat),
                        // Until the backend thread cursor contract is supplied,
                        // a thread deep link still lands on its authoritative
                        // root message instead of silently discarding the ID.
                        initialMessageID: route.messageID
                            ?? route.threadRootMessageID,
                        initialUnreadCount: route.chat.unreadCount,
                        chatBackgroundAccountID:
                            route.chat.accountID.rawValue,
                        initialAccessorySurface:
                            developmentPreviewComposerSurface,
                        initiallyPresentsVideoNoteRecorder:
                            developmentPreviewPresentsVideoNoteRecorder,
                        initialRestorationAnchor:
                            route.restorationAnchor,
                        audioPlaybackSession: audioPlaybackSession,
                        restorationAnchorChanged: { anchor in
                            updateRestorationAnchor(
                                anchor,
                                routeID: route.id
                            )
                        }
                    )
                    // A kind/role change is an authorization-generation change,
                    // not a cosmetic view update. Reset all destination-local
                    // state and run `store.start()` for the replacement store.
                    .id(route.id)
                    // Keep the native horizontal push/pop as the only shell
                    // transform. The conversation owns its interior wide-area
                    // fallback, while UIKit owns the cancelable screen edge;
                    // layering a zoom transition here would move both twice.
                    .nexusSystemInteractivePopGesture()
#if os(iOS)
                    .toolbar(.hidden, for: .navigationBar)
                    .toolbar(.hidden, for: .tabBar)
#else
                    .navigationTitle(route.chat.title)
#endif
                }
            }
            .navigationDestination(
                isPresented: Binding(
                    get: { selectedCommunityProfileID != nil },
                    set: { if !$0 { selectedCommunityProfileID = nil } }
                )
            ) {
                if let communityID = selectedCommunityProfileID {
                    NexusCommunityProfileView(
                        store: communityDirectoryStore,
                        communityID: communityID,
                        openChatAction: openCommunityChat
                    )
                }
            }
        }
        .modifier(ChatListStoryViewerPresentation(store: storiesStore, selection: $selectedChatStory))
        .alert(
            shellCopy("Не удалось открыть профиль", "Unable to Open Profile"),
            isPresented: Binding(
                get: { conversationProfileError != nil },
                set: { if !$0 { conversationProfileError = nil } }
            )
        ) {
            Button(shellCopy("Понятно", "OK"), role: .cancel) {
                conversationProfileError = nil
            }
        } message: {
            Text(conversationProfileError ?? shellCopy("Попробуйте ещё раз", "Please try again."))
        }
        #if os(iOS)
        // The navigation route owns visibility, so a fast/cancelled pop does
        // not wait for the outgoing screen's toolbar preferences to expire.
        .toolbar(selectedChatRoute == nil ? .visible : .hidden, for: .tabBar)
        #endif
        .modifier(NexusShellTabEntranceModifier(isSelected: selection == (initiallyPresentsSearch ? .search : .chats)))
    }

    private var shellTabSelection: Binding<NexusShellTab> {
        Binding(
            get: { selection },
            set: { requested in
                audioMessageRouting.cancel()
                navigationRestoration.invalidatePendingRestoration()
                let result = NexusShellTabSelectionPolicy.resolve(
                    current: selection,
                    lastContent: lastContentSelection,
                    requested: requested
                )
                if selection == .search, result.selection != .search {
                    chatListStore.searchQuery = ""
                }
                selection = result.selection
                lastContentSelection = result.lastContent
            }
        )
    }

    private func dismissDetachedSearch() {
        guard selection == .search else { return }
        audioMessageRouting.cancel()
        chatListStore.searchQuery = ""
        selection = lastContentSelection == .search
            ? .chats : lastContentSelection
    }

    private var developmentPreviewComposerSurface: ComposerAccessorySurface {
#if DEBUG
        guard isDevelopmentPreview else { return .none }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--nexus-ui-preview-emoji-full") {
            return .emojiFull
        }
        if arguments.contains("--nexus-ui-preview-emoji") {
            return .emojiCompact
        }
        if arguments.contains("--nexus-ui-preview-attachment") {
            return .attachment
        }
#endif
        return .none
    }

    private var developmentPreviewPresentsVideoNoteRecorder: Bool {
#if DEBUG
        isDevelopmentPreview
            && ProcessInfo.processInfo.arguments.contains(
                "--nexus-ui-preview-video-note"
            )
#else
        false
#endif
    }

    private func conversationProfileAction(
        for chat: ChatSummary
    ) -> (() -> Void)? {
        switch chat.kind {
        case .personal:
            return {
                navigationRestoration.invalidatePendingRestoration()
                Task { @MainActor in
                    do {
                        let peerID = try await resolveConversationPeerID(chat)
                        selectedChatRoute = nil
                        routedContactID = peerID
                        showsContactDirectory = true
                    } catch {
                        conversationProfileError =
                            shellCopy("Профиль собеседника сейчас недоступен. Проверьте соединение и повторите попытку.", "This profile is unavailable. Check your connection and try again.")
                    }
                }
            }
        case .group, .channel:
            return {
                navigationRestoration.invalidatePendingRestoration()
                let communityID = chat.chatID.rawValue
                guard isSafeSearchIdentifier(communityID) else {
                    conversationProfileError =
                        shellCopy("Профиль сообщества сейчас недоступен: сервер вернул некорректный идентификатор.", "This community profile is currently unavailable.")
                    return
                }
                selectedCommunityProfileID = communityID
            }
        case .secret, .saved, .unknown:
            return nil
        }
    }

    private func conversationSubtitle(for chat: ChatSummary) -> String? {
        switch chat.kind {
        case .personal:
            return chat.isOnline ? shellCopy("в сети", "online") : nil
        case .group, .channel:
            guard let community = communityDirectoryStore.knownCommunity(
                id: chat.chatID.rawValue
            ), let memberCount = community.memberCount, memberCount > 0
            else { return nil }
            return chat.kind == .channel
                ? shellCopy("\(memberCount) подписчиков", "\(memberCount) subscriber\(memberCount == 1 ? "" : "s")")
                : shellCopy("\(memberCount) участников", "\(memberCount) member\(memberCount == 1 ? "" : "s")")
        case .secret, .saved, .unknown:
            return nil
        }
    }

    private func conversationCallAction(
        for chat: ChatSummary
    ) -> (@MainActor (Bool) async throws -> Void)? {
        guard chat.kind == .personal else { return nil }
        return { video in
            try await startConversationCall(chat, video)
        }
    }

    @MainActor
    private func openCommunityChat(_ chatID: String) async throws {
        navigationRestoration.invalidatePendingRestoration()
        let chat = try await authoritativeSearchChat(chatID: chatID)
        guard chat.kind == .group || chat.kind == .channel else {
            throw NexusError.forbidden
        }
        selection = .chats
        selectedChatRoute = SelectedChatRoute(chat: chat)
    }

    @MainActor
    private func openGlobalSearchResult(
        _ result: GlobalSearchSelection
    ) async throws {
        navigationRestoration.invalidatePendingRestoration()
        switch result {
        case let .user(userID):
            try await openPersonalChat(peerID: userID)
        case let .message(chatID, messageID):
            guard isSafeSearchIdentifier(messageID) else {
                throw NexusError.invalidInput(
                    field: "message_id",
                    message: "Некорректный идентификатор сообщения"
                )
            }
            let chat = try await authoritativeSearchChat(chatID: chatID)
            selection = .chats
            selectedChatRoute = SelectedChatRoute(
                chat: chat,
                messageID: messageID
            )
        case let .chat(chatID, kind):
            guard kind == .group || kind == .channel else {
                throw NexusError.invalidInput(
                    field: "type",
                    message: "Неподдерживаемый результат поиска"
                )
            }
            let chat = try await authoritativeSearchChat(
                chatID: chatID,
                requiredKind: kind
            )
            selection = .chats
            selectedChatRoute = SelectedChatRoute(chat: chat)
        }
    }

    @MainActor
    private func authoritativeSearchChat(
        chatID: String,
        requiredKind: ChatKind? = nil
    ) async throws -> ChatSummary {
        guard isSafeSearchIdentifier(chatID) else {
            throw NexusError.invalidInput(
                field: "chat_id",
                message: "Некорректный идентификатор результата"
            )
        }

        // Search rows are discovery data, not an authorization decision. A
        // fresh inbox response must contain the exact ID before Messaging can
        // be opened, even when an older local row has the same identifier.
        if chatListStore.scope != .inbox {
            chatListStore.selectScope(.inbox)
        } else {
            chatListStore.refresh()
        }
        await chatListStore.waitForCurrentLoad()
        guard chatListStore.dataOrigin == .remote else {
            throw NexusError.transport
        }
        guard let chat = chatListStore.chats.first(where: {
            $0.chatID.rawValue == chatID
        }) else { throw NexusError.notFound }
        if let requiredKind, chat.kind != requiredKind {
            throw NexusError.forbidden
        }
        return chat
    }

    private func isSafeSearchIdentifier(_ value: String) -> Bool {
        !value.isEmpty
            && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.utf8.count <= 512
            && !value.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
            })
    }

    @MainActor
    private func openPersonalChat(peerID: String) async throws {
        navigationRestoration.invalidatePendingRestoration()
        let chat = try await openContactChat(peerID)
        selection = .chats
        selectedChatRoute = SelectedChatRoute(chat: chat)
    }

    private func handlePendingRoute() async {
        guard let pendingRoute else { return }
        let accountID = AccountID(profile.userID.rawValue)
        guard chatListStore.accountID == accountID,
              appLockGate.phase == .unlocked,
              activateNavigationRestorationController()
        else { return }
        navigationRestoration.invalidatePendingRestoration()
        guard let route = claimRoute(pendingRoute.id, accountID) else { return }
        defer { completeRoute(pendingRoute.id) }

        switch route {
        case let .chat(target):
            selection = .chats
            var chat = chatListStore.chats.first {
                $0.chatID.rawValue == target.chatID
            }
            if chat == nil {
                chatListStore.refresh()
                await chatListStore.waitForCurrentLoad()
                chat = chatListStore.chats.first {
                    $0.chatID.rawValue == target.chatID
                }
            }
            guard let chat else { return }
            // The server-backed chat list lookup above is the access check. No
            // route opens an arbitrary locally fabricated conversation.
            selectedChatRoute = SelectedChatRoute(
                chat: chat,
                messageID: target.messageID,
                threadRootMessageID: target.threadRootMessageID
            )
        case let .profile(userID):
            if userID == profile.userID.rawValue {
                selection = .settings
            } else {
                routedContactID = userID
                showsContactDirectory = true
            }
        case .callHistory:
            selection = .calls
            callHistoryStore.refresh()
            await callHistoryStore.waitForCurrentOperation()
        case let .invite(code):
            selection = .chats
            guard let result = await contactsStore.joinByInvite(code) else {
                pendingRouteNotice = contactsStore.errorMessage
                    ?? shellCopy("Не удалось открыть приглашение.", "Unable to open the invitation.")
                return
            }
            guard case let .joined(community) = result else {
                if case let .pending(message) = result {
                    pendingRouteNotice = message
                        ?? shellCopy("Заявка на вступление отправлена.", "Your join request has been sent.")
                }
                return
            }
            let requiredKind: ChatKind =
                community.kind == .group ? .group : .channel
            guard let chat = try? await authoritativeSearchChat(
                chatID: community.id,
                requiredKind: requiredKind
            ) else {
                pendingRouteNotice =
                    shellCopy("Вы присоединились. Чат появится в общем списке после обновления.", "You have joined. The conversation will appear when the chat list refreshes.")
                return
            }
            selectedChatRoute = SelectedChatRoute(chat: chat)
        }
    }

    private func shellCopy(_ ru: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "en" ? en : ru
    }

    private var profileFooter: some View {
        NexusGlassSurface {
            VStack(spacing: 0) {
                if deletionContractConfigured {
                    NavigationLink {
                        AccountDeletionView(store: deletionStore)
                    } label: {
                        footerRow(
                            title: shellCopy("Удалить аккаунт", "Delete Account"),
                            icon: "trash.fill",
                            tint: NexusColor.danger
                        )
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    Divider()
                        .overlay(NexusColor.separator)
                        .padding(.leading, 62)
                }

                Button {
                    showsLogoutConfirmation = true
                } label: {
                    footerRow(
                        title: shellCopy("Выйти", "Log Out"),
                        icon: "rectangle.portrait.and.arrow.right",
                        tint: NexusColor.cyan
                    )
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityHint(
                    shellCopy("Показывает подтверждение перед выходом из аккаунта", "Shows a confirmation before logging out")
                )
            }
            .padding(.horizontal, NexusSpacing.sm)
        }
        .alert(
            shellCopy("Выйти из аккаунта?", "Log out?"),
            isPresented: $showsLogoutConfirmation
        ) {
            Button(shellCopy("Выйти", "Log Out"), role: .destructive) {
                navigationRestoration.prepareForAccountRemoval()
                logout()
            }
            Button(shellCopy("Отмена", "Cancel"), role: .cancel) {}
        } message: {
            Text(shellCopy("Вы точно хотите выйти из аккаунта на этом устройстве?", "Log out of your account on this device?"))
        }
    }

    private func footerRow(
        title: String,
        icon: String,
        tint: Color
    ) -> some View {
        HStack(spacing: NexusSpacing.md) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 11))
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(title == shellCopy("Удалить аккаунт", "Delete Account") ? NexusColor.danger : .primary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(NexusColor.textSecondary)
        }
        .frame(minHeight: 58)
        .contentShape(Rectangle())
    }
}

/// Changes presentation opacity only. Native tab/navigation identity and the
/// feature stores stay intact, including their drafts and reading positions.
private struct NexusShellTabEntranceModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isSelected: Bool
    @State private var presentedOpacity = 1.0

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion ? 1 : presentedOpacity)
            .onChange(of: isSelected) { _, selected in
                // A push/pop or full-screen cover must never clear the image
                // used by native interactive transitions. Only tab selection
                // changes this phase, and even an inactive snapshot stays visible.
                if selected {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        presentedOpacity = 1
                    }
                } else {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { presentedOpacity = 0.75 }
                }
            }
    }
}

private struct NexusShellTabLabel: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let tab: NexusShellTab
    let isSelected: Bool
    let unreadCount: Int

    var body: some View {
        Label {
            Text(tab.title(locale: locale))
        } icon: {
            tabIcon
        }
        // The native tab must announce its destination even when the custom
        // icon contains a numeric badge. Read that count as its value only.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.title(locale: locale))
        .accessibilityValue(
            unreadCount > 0 ? "Непрочитанных: \(unreadCount)" : ""
        )
        .accessibilityIdentifier("shell-tab-\(tab.rawValue)")
    }

    @ViewBuilder
    private var tabIcon: some View {
        let image = Image(
            systemName: isSelected
                ? tab.selectedSystemImage : tab.systemImage
        )
        ZStack(alignment: .topTrailing) {
            Group {
                if reduceMotion {
                    image
                } else {
                    image
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: isSelected)
                }
            }

            if unreadCount > 0 {
                Text(unreadBadgeText)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(NexusColor.unreadBadgeText)
                    .padding(.horizontal, unreadCount > 9 ? 4 : 0)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(NexusColor.unreadBadge, in: Capsule())
                    .overlay(
                        Capsule().stroke(Color.black.opacity(0.16), lineWidth: 0.5)
                    )
                    .offset(x: 9, y: -7)
                    .accessibilityHidden(true)
            }
        }
    }

    private var unreadBadgeText: String {
        unreadCount > 99 ? "99+" : String(unreadCount)
    }
}

struct SelectedChatRoute: Identifiable, Equatable {
    let id: UUID
    let chat: ChatSummary
    let messageID: String?
    let threadRootMessageID: String?
    let navigationTransitionID: ChatNavigationTransitionID?
    let restorationAnchor: ConversationRestorationAnchor?

    init(
        id: UUID = UUID(),
        chat: ChatSummary,
        messageID: String? = nil,
        threadRootMessageID: String? = nil,
        navigationTransitionID: ChatNavigationTransitionID? = nil,
        restorationAnchor: ConversationRestorationAnchor? = nil
    ) {
        self.id = id
        self.chat = chat
        self.messageID = messageID
        self.threadRootMessageID = threadRootMessageID
        self.navigationTransitionID = navigationTransitionID
        self.restorationAnchor = restorationAnchor
    }

    func replacingRestorationAnchor(
        _ anchor: ConversationRestorationAnchor?
    ) -> Self {
        Self(
            id: id,
            chat: chat,
            messageID: messageID,
            threadRootMessageID: threadRootMessageID,
            navigationTransitionID: navigationTransitionID,
            restorationAnchor: anchor
        )
    }
}

/// Reconciles an open destination with the latest account-scoped chat list.
/// Lower/equal-version data can never broaden an already restrictive policy;
/// a restrictive correction is accepted fail-closed even if an older cache
/// version happens to race the authoritative refresh.
enum SelectedChatRouteRefreshPolicy {
    static func isEligibleForRestoration(
        _ chat: ChatSummary,
        accountID: AccountID
    ) -> Bool {
        guard chat.accountID == accountID,
              !chat.chatID.isEmpty
        else { return false }
        switch chat.kind {
        case .personal, .secret, .saved:
            return true
        case .group:
            return chat.role == .owner
                || chat.role == .admin
                || chat.role == .member
        case .channel:
            return chat.role == .owner
                || chat.role == .admin
                || chat.role == .member
                || chat.role == .subscriber
        case .unknown:
            return false
        }
    }

    static func refreshed(
        _ route: SelectedChatRoute?,
        from chats: [ChatSummary],
        absenceIsAuthoritative: Bool = false
    ) -> SelectedChatRoute? {
        guard let route else { return nil }
        let matches = chats.filter {
            $0.accountID == route.chat.accountID
                && $0.chatID == route.chat.chatID
        }
        guard let candidate = matches.max(by: isLessAuthoritative) else {
            return absenceIsAuthoritative ? nil : route
        }
        guard isEligibleForRestoration(
            candidate,
            accountID: route.chat.accountID
        ) else { return nil }
        guard candidate != route.chat else { return route }

        let currentPolicy = sendPolicy(for: route.chat)
        let candidatePolicy = sendPolicy(for: candidate)
        if candidate.version < route.chat.version {
            guard currentPolicy.allowsPlaintext,
                  !candidatePolicy.allowsPlaintext
            else { return route }
        } else if candidate.version == route.chat.version,
                  !currentPolicy.allowsPlaintext,
                  candidatePolicy.allowsPlaintext
        {
            return route
        }

        let authorizationGenerationChanged =
            candidate.kind != route.chat.kind
                || candidate.role != route.chat.role
        return SelectedChatRoute(
            id: authorizationGenerationChanged ? UUID() : route.id,
            chat: candidate,
            messageID: route.messageID,
            threadRootMessageID: route.threadRootMessageID,
            navigationTransitionID: route.navigationTransitionID,
            restorationAnchor: route.restorationAnchor
        )
    }

    private static func isLessAuthoritative(
        _ lhs: ChatSummary,
        _ rhs: ChatSummary
    ) -> Bool {
        if lhs.version != rhs.version { return lhs.version < rhs.version }
        let leftAllows = sendPolicy(for: lhs).allowsPlaintext
        let rightAllows = sendPolicy(for: rhs).allowsPlaintext
        if leftAllows != rightAllows { return leftAllows && !rightAllows }
        return false
    }

    private static func sendPolicy(for chat: ChatSummary) -> MessagingSendPolicy {
        MessagingContext(
            accountID: chat.accountID,
            chatID: chat.chatID,
            currentUserID: UserID(chat.accountID.rawValue),
            chatKind: chat.kind,
            role: chat.role
        ).sendPolicy
    }
}

private extension ConversationRestorationAnchor {
    init?(appNavigationAnchor: AppNavigationRestorationAnchor) {
        switch appNavigationAnchor.kind {
        case .serverMessageID:
            self = .serverMessageID(appNavigationAnchor.value)
        case .clientMessageID:
            self = .clientMessageID(appNavigationAnchor.value)
        }
    }
}

private extension AppNavigationRestorationAnchor {
    init(conversationAnchor: ConversationRestorationAnchor) {
        switch conversationAnchor {
        case let .serverMessageID(value):
            self.init(kind: .serverMessageID, value: value)
        case let .clientMessageID(value):
            self.init(kind: .clientMessageID, value: value)
        }
    }
}

private struct ChatListStoryRoute: Identifiable {
    let id: String
}

private struct ChatListStoryViewerPresentation: ViewModifier {
    let store: NexusStoriesStore
    @Binding var selection: ChatListStoryRoute?

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(item: $selection) { route in
            NexusStoryViewer(store: store, groupID: route.id)
                .presentationBackground(.clear)
        }
        #else
        content.sheet(item: $selection) { route in
            NexusStoryViewer(store: store, groupID: route.id)
        }
        #endif
    }
}
