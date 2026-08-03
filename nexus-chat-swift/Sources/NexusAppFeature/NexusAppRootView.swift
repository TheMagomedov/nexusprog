import NexusAuth
import NexusCalls
import NexusChatList
import NexusCommunities
import NexusCore
import NexusDesignSystem
import NexusDomain
import NexusMessaging
import NexusNetworking
import NexusProfile
import NexusSettings
import NexusStories
import Foundation
import Observation
import SwiftUI

/// One stable branded surface shared by composition, protected local
/// preparation, session restoration and the app-lock lookup. Keeping the
/// pixels identical across those asynchronous boundaries avoids presenting a
/// stack of apparent launch screens while every security check still runs.
public struct NexusStartupSplash: View {
    public init() {}

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    NexusColor.ink,
                    Color(red: 0.03, green: 0.08, blue: 0.18),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            VStack(spacing: NexusSpacing.lg) {
                NexusBrandMark(size: 92)
                Text("Nexus")
                    .font(.title.bold())
                ProgressView()
                    .controlSize(.large)
                    .tint(NexusColor.electricBlue)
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
                        conversationStore: { chat in
                            coordinator.messagingStore(
                                for: profile.userID,
                                chat: chat
                            )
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
            await coordinator.synchronizeNotificationSession()
            async let realtime: Void = coordinator.synchronizeRealtimeSession()
            async let calls: Void = coordinator.synchronizeCallSession()
            _ = await (realtime, calls)
        }
        .overlay(alignment: .top) {
            Group {
                if let warning = coordinator.startupWarning,
                   !coordinator.isPrivacyCleanupBlocked,
                   coordinator.mandatoryUpdateRequirement == nil
                {
                    StartupWarningBanner(
                        message: warning,
                        automaticallyDismiss:
                            coordinator.startupWarningIsRealtimeRecovery,
                        dismiss: coordinator.dismissStartupWarning
                    )
                    .transition(
                        NexusMotion.topBannerTransition(
                            reduceMotion: reduceMotion
                        )
                    )
                }
            }
            .animation(
                NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
                value: warningPresentationID
            )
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
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--nexus-ui-preview-light") {
            return .light
        }
        #endif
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
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(
            "--nexus-ui-preview-light"
        ) {
            presentedAppearance = appearance
            themeTransitionAppearance = nil
            themeCurtainOpacity = 0
            return
        }
        #endif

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

    private var warningPresentationID: String? {
        guard !coordinator.isPrivacyCleanupBlocked,
              coordinator.mandatoryUpdateRequirement == nil
        else { return nil }
        return coordinator.startupWarning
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
                ProgressView()
                    .controlSize(.large)
                    .tint(NexusColor.electricBlue)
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
    case contacts
    case calls
    case chats
    case settings
    case search

    /// Search is rendered as the detached iOS search role, not as a fifth
    /// product destination inside the four-item tab capsule.
    static let allCases: [NexusShellTab] = [
        .contacts,
        .calls,
        .chats,
        .settings,
    ]

    var title: String {
        switch self {
        case .contacts: "Контакты"
        case .calls: "Звонки"
        case .chats: "Чаты"
        case .settings: "Настройки"
        case .search: "Поиск"
        }
    }

    var systemImage: String {
        switch self {
        case .contacts: "person.2"
        case .calls: "phone"
        case .chats: "bubble.left.and.bubble.right"
        case .settings: "gearshape.fill"
        case .search: "magnifyingglass"
        }
    }

    var selectedSystemImage: String {
        switch self {
        case .contacts: "person.2.fill"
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
    @Environment(\.scenePhase) private var scenePhase

    let isDevelopmentPreview: Bool
    let pendingRoute: PendingNexusAppRoute?
    let profile: UserProfile
    let chatListStore: ChatListStore
    let conversationStore: (ChatSummary) -> MessagingStore
    let revokeConversationStore: (ChatSummary) -> Void
    let callHistoryStore: CallHistoryStore
    let contactsStore: NexusCommunitiesStore
    let communityDirectoryStore: NexusCommunitiesStore
    let profileStore: ProfileStore
    let notificationSettingsStore: NotificationSettingsStore
    let storiesStore: NexusStoriesStore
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

    @State private var selection: NexusShellTab = .chats
    @State private var lastContentSelection: NexusShellTab = .chats
    @State private var selectedChatRoute: SelectedChatRoute?
    @State private var selectedCommunityProfileID: String?
    @State private var showsCommunityDirectory = false
    @State private var routedContactID: String?
    @State private var conversationProfileError: String?
    @State private var pendingRouteNotice: String?
    @State private var appLockGate = AppLockStartupGateState()
    @State private var showsNewMessageComposer = false
    @State private var storyComposerRequest = 0
    @State private var showsLogoutConfirmation = false
    @Namespace private var chatNavigationNamespace

    var body: some View {
        Group {
            if appLockGate.phase == .checking {
                NexusStartupSplash()
            } else {
                newMessagePresentation(rootSurface)
            }
        }
        .tint(NexusColor.electricBlue)
        .environment(
            \.nexusConversationHostIsVisible,
            appLockGate.phase == .unlocked
        )
        .task(id: chatListStore.chats.first?.chatID) {
            await presentDevelopmentPreviewDestinationIfRequested()
        }
        .task(id: pendingRoute?.id) {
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
            Button("Понятно", role: .cancel) {
                pendingRouteNotice = nil
            }
        } message: {
            Text(pendingRouteNotice ?? "")
        }
        .task(id: profile.userID) {
            await prepareAppLockGate()
        }
        .task(id: profile.userID) {
            guard profileStore.entitlementsPhase == .idle else { return }
            profileStore.loadEntitlements()
            await profileStore.waitForEntitlementsOperation()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .background,
                  profileStore.appLockState?.isEnabled == true
                    || Self.cachedAppLockEnabled(for: profile.userID) == true
            else { return }
            appLockGate.lock()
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
                canRetryServerCheck: appLockGate.canRetryServerCheck,
                unlock: { appLockGate.userDidUnlock() },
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
                canRetryServerCheck: appLockGate.canRetryServerCheck,
                unlock: { appLockGate.userDidUnlock() },
                retry: { await refreshAppLockGate() }
            )
            .interactiveDismissDisabled(true)
        }
        #endif
    }

    @ViewBuilder
    private func newMessagePresentation<Content: View>(
        _ content: Content
    ) -> some View {
        #if os(iOS)
        content.fullScreenCover(isPresented: $showsNewMessageComposer) {
            NexusNewMessageView(
                store: contactsStore,
                openContact: openPersonalChat
            )
        }
        #else
        content.sheet(isPresented: $showsNewMessageComposer) {
            NexusNewMessageView(
                store: contactsStore,
                openContact: openPersonalChat
            )
        }
        #endif
    }

    @ViewBuilder
    private var rootSurface: some View {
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
        } else {
            shellTabs
        }
        #else
        shellTabs
        #endif
    }

    /// Deterministic visual-test entry point. It is compiled to a no-op in
    /// Release and never bypasses production auth or networking.
    @MainActor
    private func presentDevelopmentPreviewDestinationIfRequested() async {
        #if DEBUG
        guard isDevelopmentPreview else { return }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--nexus-ui-preview-community-profile") {
            return
        }
        if arguments.contains("--nexus-ui-preview-contacts") {
            selection = .contacts
            return
        }
        if arguments.contains("--nexus-ui-preview-calls") {
            selection = .calls
            return
        }
        if arguments.contains("--nexus-ui-preview-settings") {
            selection = .settings
            return
        }
        if arguments.contains("--nexus-ui-preview-search") {
            selection = .search
            return
        }
        selection = .chats
        guard arguments.contains("--nexus-ui-preview-chat") else { return }
        chatListStore.start()
        guard selectedChatRoute == nil else { return }
        let chat = arguments.contains("--nexus-ui-preview-group")
            ? chatListStore.chats.first(where: { $0.kind == .group })
            : chatListStore.chats.first
        guard let chat else { return }
        await Task.yield()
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

    private var contactsTab: some View {
        NavigationStack {
            NexusCommunitiesView(
                store: contactsStore,
                sections: [.contacts],
                title: "Контакты",
                routedContactID: $routedContactID,
                callAction: startContactCall,
                messageAction: openPersonalChat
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
    }

    private var settingsTab: some View {
        NavigationStack {
            NexusProfileView(
                store: profileStore,
                notificationSettingsStore: notificationSettingsStore,
                openRecentCalls: { selection = .calls }
            ) {
                profileFooter
            }
        }
    }

    #if os(iOS)
    @available(iOS 18.0, *)
    private var modernTabs: some View {
        TabView(selection: shellTabSelection) {
            Tab(value: NexusShellTab.contacts) {
                contactsTab
            } label: {
                shellTabLabel(.contacts)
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
            .badge(chatListStore.unreadTotal)

            Tab(value: NexusShellTab.settings) {
                settingsTab
            } label: {
                shellTabLabel(.settings)
            }

            Tab(value: NexusShellTab.search, role: .search) {
                chats(initiallyPresentsSearch: true)
            } label: {
                shellTabLabel(.search)
            }
        }
    }
    #endif

    private var legacyTabs: some View {
        TabView(selection: shellTabSelection) {
            contactsTab
            .tag(NexusShellTab.contacts)
            .tabItem {
                shellTabLabel(.contacts)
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
                .badge(chatListStore.unreadTotal)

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
            isSelected: selection == tab
        )
    }

    @MainActor
    private func prepareAppLockGate() async {
        if isDevelopmentPreview {
            // UI review must not inherit navigation or a fail-closed app-lock
            // lookup from the production installation sharing this bundle ID.
            selectedChatRoute = nil
            appLockGate.userDidUnlock()
            return
        }
        await runBoundedAppLockLookup()
    }

    @MainActor
    private func refreshAppLockGate() async {
        await runBoundedAppLockLookup()
    }

    /// Starts the real server lookup but bounds only the startup presentation
    /// wait. `ProfileStore` owns the request and keeps it alive after our seven
    /// second deadline, allowing its eventual state change to be handled by
    /// `onChange` above without duplicating or weakening backend contracts.
    @MainActor
    private func runBoundedAppLockLookup() async {
        let cached = Self.cachedAppLockEnabled(for: profile.userID)
        appLockGate.beginAuthoritativeLookup(cached: cached)
        profileStore.loadAppLockState()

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
        UserDefaults.standard.set(enabled, forKey: appLockCacheKey(for: userID))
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

    private func chats(
        initiallyPresentsSearch: Bool = false
    ) -> some View {
        NavigationStack {
            ChatListView(
                store: chatListStore,
                header: AnyView(
                    NexusStoryStrip(
                        store: storiesStore,
                        currentUser: StoryOwnerSummary(
                            id: profile.userID.rawValue,
                            username: profile.username,
                            displayName: profile.displayName,
                            avatarURL: profile.avatarURL
                        ),
                        composerRequest: storyComposerRequest
                    )
                ),
                allowsHiddenChats:
                    profileStore.entitlements?.allows("hidden_chats") == true,
                initiallyPresentsSearch: initiallyPresentsSearch,
                navigationTransitionNamespace: chatNavigationNamespace,
                onOpenGlobalSearchResult: openGlobalSearchResult,
                onOpenCommunities: {
                    showsCommunityDirectory = true
                },
                onComposeNewMessage: {
                    showsNewMessageComposer = true
                },
                onCreateStory: {
                    storyComposerRequest &+= 1
                },
                onDismissSearch: {
                    if initiallyPresentsSearch { dismissDetachedSearch() }
                }
            ) { chat in
                selectedChatRoute = SelectedChatRoute(
                    chat: chat,
                    navigationTransitionID:
                        ChatNavigationTransitionID(chat: chat)
                )
            }
            .navigationDestination(isPresented: $showsCommunityDirectory) {
                NexusCommunitiesView(
                    store: communityDirectoryStore,
                    sections: [.groups, .channels],
                    title: "Группы и каналы",
                    openCommunityChatAction: openCommunityChat
                )
            }
            .navigationDestination(
                isPresented: Binding(
                    get: { selectedChatRoute != nil },
                    set: { if !$0 { selectedChatRoute = nil } }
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
                            developmentPreviewPresentsVideoNoteRecorder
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
        .alert(
            "Не удалось открыть профиль",
            isPresented: Binding(
                get: { conversationProfileError != nil },
                set: { if !$0 { conversationProfileError = nil } }
            )
        ) {
            Button("Понятно", role: .cancel) {
                conversationProfileError = nil
            }
        } message: {
            Text(conversationProfileError ?? "Попробуйте ещё раз")
        }
    }

    private var shellTabSelection: Binding<NexusShellTab> {
        Binding(
            get: { selection },
            set: { requested in
                let result = NexusShellTabSelectionPolicy.resolve(
                    current: selection,
                    lastContent: lastContentSelection,
                    requested: requested
                )
                selection = result.selection
                lastContentSelection = result.lastContent
            }
        )
    }

    private func dismissDetachedSearch() {
        guard selection == .search else { return }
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
                Task { @MainActor in
                    do {
                        let peerID = try await resolveConversationPeerID(chat)
                        selectedChatRoute = nil
                        selection = .contacts
                        routedContactID = peerID
                    } catch {
                        conversationProfileError =
                            "Профиль собеседника сейчас недоступен. Проверьте соединение и повторите попытку."
                    }
                }
            }
        case .group, .channel:
            return {
                let communityID = chat.chatID.rawValue
                guard isSafeSearchIdentifier(communityID) else {
                    conversationProfileError =
                        "Профиль сообщества сейчас недоступен: сервер вернул некорректный идентификатор."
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
            return chat.isOnline ? "в сети" : nil
        case .group, .channel:
            guard let community = communityDirectoryStore.knownCommunity(
                id: chat.chatID.rawValue
            ), let memberCount = community.memberCount, memberCount > 0
            else { return nil }
            return chat.kind == .channel
                ? "\(memberCount) подписчиков"
                : "\(memberCount) участников"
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
        let chat = try await openContactChat(peerID)
        selection = .chats
        selectedChatRoute = SelectedChatRoute(chat: chat)
    }

    private func handlePendingRoute() async {
        guard let pendingRoute else { return }
        let accountID = AccountID(profile.userID.rawValue)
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
                selection = .contacts
                routedContactID = userID
            }
        case .callHistory:
            selection = .calls
            callHistoryStore.refresh()
            await callHistoryStore.waitForCurrentOperation()
        case let .invite(code):
            selection = .chats
            guard let result = await contactsStore.joinByInvite(code) else {
                pendingRouteNotice = contactsStore.errorMessage
                    ?? "Не удалось открыть приглашение."
                return
            }
            guard case let .joined(community) = result else {
                if case let .pending(message) = result {
                    pendingRouteNotice = message
                        ?? "Заявка на вступление отправлена."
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
                    "Вы присоединились. Чат появится в общем списке после обновления."
                return
            }
            selectedChatRoute = SelectedChatRoute(chat: chat)
        }
    }

    private var profileFooter: some View {
        NexusGlassSurface {
            VStack(spacing: 0) {
                if deletionContractConfigured {
                    NavigationLink {
                        AccountDeletionView(store: deletionStore)
                    } label: {
                        footerRow(
                            title: "Удалить аккаунт",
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
                        title: "Выйти",
                        icon: "rectangle.portrait.and.arrow.right",
                        tint: NexusColor.cyan
                    )
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityHint(
                    "Показывает подтверждение перед выходом из аккаунта"
                )
            }
            .padding(.horizontal, NexusSpacing.sm)
        }
        .alert(
            "Выйти из аккаунта?",
            isPresented: $showsLogoutConfirmation
        ) {
            Button("Выйти", role: .destructive, action: logout)
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Вы точно хотите выйти из аккаунта на этом устройстве?")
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
                .foregroundStyle(title == "Удалить аккаунт" ? NexusColor.danger : .primary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(NexusColor.textSecondary)
        }
        .frame(minHeight: 58)
        .contentShape(Rectangle())
    }
}

private struct NexusShellTabLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let tab: NexusShellTab
    let isSelected: Bool

    var body: some View {
        Label {
            Text(tab.title)
        } icon: {
            tabIcon
        }
    }

    @ViewBuilder
    private var tabIcon: some View {
        let image = Image(
            systemName: isSelected
                ? tab.selectedSystemImage : tab.systemImage
        )
        if reduceMotion {
            image
        } else {
            image
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: isSelected)
        }
    }
}

struct SelectedChatRoute: Identifiable, Equatable {
    let id: UUID
    let chat: ChatSummary
    let messageID: String?
    let threadRootMessageID: String?
    let navigationTransitionID: ChatNavigationTransitionID?

    init(
        id: UUID = UUID(),
        chat: ChatSummary,
        messageID: String? = nil,
        threadRootMessageID: String? = nil,
        navigationTransitionID: ChatNavigationTransitionID? = nil
    ) {
        self.id = id
        self.chat = chat
        self.messageID = messageID
        self.threadRootMessageID = threadRootMessageID
        self.navigationTransitionID = navigationTransitionID
    }
}

/// Reconciles an open destination with the latest account-scoped chat list.
/// Lower/equal-version data can never broaden an already restrictive policy;
/// a restrictive correction is accepted fail-closed even if an older cache
/// version happens to race the authoritative refresh.
enum SelectedChatRouteRefreshPolicy {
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
            navigationTransitionID: route.navigationTransitionID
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

private struct StartupWarningBanner: View {
    let message: String
    let automaticallyDismiss: Bool
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: NexusSpacing.sm) {
            Image(systemName: "exclamationmark.shield.fill")
                .foregroundStyle(NexusColor.warning)
            Text(message)
                .font(.footnote.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .frame(
                        width: NexusControlMetric.minimumTouch,
                        height: NexusControlMetric.minimumTouch
                    )
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel("Закрыть предупреждение")
        }
        .padding(NexusSpacing.sm)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, NexusSpacing.md)
        .padding(.top, NexusSpacing.xs)
        .task(id: message) {
            guard automaticallyDismiss else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }
}
