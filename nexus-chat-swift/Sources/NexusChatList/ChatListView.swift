import NexusDesignSystem
import NexusDomain
import SwiftUI

#if os(iOS)
import UIKit
#endif

enum ChatListNoticeSemanticTone: Equatable, Sendable {
    case success
    case warning
    case critical
}

struct ChatListNoticePresentation: Equatable, Sendable {
    let message: String
    let systemImage: String
    let tone: ChatListNoticeSemanticTone
    let accessibilityIdentifier: String
}

enum ChatListNoticePresentationPolicy {
    static func inlineLoadFailure(
        candidate _: String
    ) -> ChatListNoticePresentation {
        ChatListNoticePresentation(
            message: "Не удалось обновить список чатов. Повторите попытку.",
            systemImage: "exclamationmark.triangle.fill",
            tone: .warning,
            accessibilityIdentifier: "chat-list-inline-error"
        )
    }

    static let searchSelectionFailure =
        ChatListNoticePresentation(
            message: "Не удалось открыть результат. Обновите поиск.",
            systemImage: "exclamationmark.triangle.fill",
            tone: .warning,
            accessibilityIdentifier: "chat-list-search-selection-error"
        )

    static func searchFailure(
        candidate _: String,
        hasCachedResults: Bool
    ) -> ChatListNoticePresentation {
        ChatListNoticePresentation(
            message: hasCachedResults
                ? "Не удалось обновить поиск. Показаны сохранённые результаты."
                : "Поиск временно недоступен. Повторите попытку.",
            systemImage: hasCachedResults
                ? "clock.arrow.circlepath" : "wifi.slash",
            tone: .warning,
            accessibilityIdentifier: "chat-list-search-error"
        )
    }

    static func currentSearchNotice(
        selectionFailed: Bool,
        remoteFailureCandidate: String?,
        hasCachedResults: Bool
    ) -> ChatListNoticePresentation? {
        if selectionFailed { return searchSelectionFailure }
        guard let remoteFailureCandidate else { return nil }
        return searchFailure(
            candidate: remoteFailureCandidate,
            hasCachedResults: hasCachedResults
        )
    }

    static func managementSuccess(
        candidate: String
    ) -> ChatListNoticePresentation {
        ChatListNoticePresentation(
            message: safeManagementSuccessMessages.contains(candidate)
                ? candidate : "Изменение сохранено",
            systemImage: "checkmark.circle.fill",
            tone: .success,
            accessibilityIdentifier: "chat-list-management-success"
        )
    }

    static func managementFailure(
        candidate: String
    ) -> ChatListNoticePresentation {
        let isCacheSynchronizationWarning =
            candidate == cacheSynchronizationWarning
        return ChatListNoticePresentation(
            message: isCacheSynchronizationWarning
                ? cacheSynchronizationWarning
                : "Не удалось изменить чат. Повторите попытку.",
            systemImage: isCacheSynchronizationWarning
                ? "arrow.triangle.2.circlepath"
                : "exclamationmark.circle.fill",
            tone: isCacheSynchronizationWarning ? .warning : .critical,
            accessibilityIdentifier: isCacheSynchronizationWarning
                ? "chat-list-management-warning"
                : "chat-list-management-error"
        )
    }

    static func currentManagementNotice(
        successCandidate: String?,
        failureCandidate: String?
    ) -> ChatListNoticePresentation? {
        if let failureCandidate {
            return managementFailure(candidate: failureCandidate)
        }
        if let successCandidate {
            return managementSuccess(candidate: successCandidate)
        }
        return nil
    }

    private static let safeManagementSuccessMessages: Set<String> = [
        "Чат скрыт",
        "Чат возвращён в список",
        "История очищена у вас",
        "История очищена у всех",
        "Вы покинули группу",
        "Вы отписались от канала",
        "Чат удалён у вас",
        "Чат удалён у всех",
    ]

    private static let cacheSynchronizationWarning =
        "Чат изменён на сервере, но локальное хранилище требует повторной синхронизации."
}

private extension ChatListNoticeSemanticTone {
    var nexusTone: NexusStatusNoticeTone {
        switch self {
        case .success: .success
        case .warning: .warning
        case .critical: .critical
        }
    }
}

public struct ChatListView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .caption2) private var storyCaptionLineHeight: CGFloat = 14
    @Bindable private var store: ChatListStore
    private let onOpenChat: (ChatSummary) -> Void
    private let onOpenGlobalSearchResult:
        (@MainActor (GlobalSearchSelection) async throws -> Void)?
    private let onOpenCommunities: (() -> Void)?
    private let onComposeNewMessage: (() -> Void)?
    private let onCreateStory: (() -> Void)?
    private let onDismissSearch: (() -> Void)?
    private let header: AnyView?
    private let allowsAutomaticStoryLaunch: Bool
    private let allowsHiddenChats: Bool
    private let initiallyPresentsSearch: Bool
    private let navigationTransitionNamespace: Namespace.ID?
    @State private var openingSearchSelection: GlobalSearchSelection?
    @State private var selectionErrorMessage: String?
    @State private var pendingManagement: PendingChatManagement?
    @State private var isSearchPresented: Bool
    @State private var isStoryRailExpanded = false
    @State private var storyPullProgress: CGFloat = 0
    @State private var storyPullPeakProgress: CGFloat = 0
    @State private var storyLaunchProgress: CGFloat = 0
    @State private var storyLaunchPeakProgress: CGFloat = 0
    @State private var storyLaunchRequest = 0
    @State private var canAutoLaunchFirstStory = false
    @State private var isEditingChats = false
    @State private var selectedChatIDs = Set<ChatID>()
    @State private var presentedChatRowIDs = Set<ChatID>()
    @State private var searchCategory = ChatListSearchCategory.chats
    @State private var localRecentHistory = ChatListLocalRecentHistory()
    @State private var scrollContinuity = ChatListScrollContinuityState()
    @State private var showsClearRecentConfirmation = false
    @Namespace private var filterSelectionNamespace
    @Namespace private var searchCategorySelectionNamespace
    @FocusState private var isSearchFieldFocused: Bool

    public init(
        store: ChatListStore,
        header: AnyView? = nil,
        allowsAutomaticStoryLaunch: Bool = false,
        allowsHiddenChats: Bool = false,
        initiallyPresentsSearch: Bool = false,
        navigationTransitionNamespace: Namespace.ID? = nil,
        onOpenGlobalSearchResult:
            (@MainActor (GlobalSearchSelection) async throws -> Void)? = nil,
        onOpenCommunities: (() -> Void)? = nil,
        onComposeNewMessage: (() -> Void)? = nil,
        onCreateStory: (() -> Void)? = nil,
        onDismissSearch: (() -> Void)? = nil,
        onOpenChat: @escaping (ChatSummary) -> Void
    ) {
        self.store = store
        self.header = header
        self.allowsAutomaticStoryLaunch = allowsAutomaticStoryLaunch
        self.allowsHiddenChats = allowsHiddenChats
        self.initiallyPresentsSearch = initiallyPresentsSearch
        self.navigationTransitionNamespace = navigationTransitionNamespace
        _isSearchPresented = State(initialValue: initiallyPresentsSearch)
        self.onOpenGlobalSearchResult = onOpenGlobalSearchResult
        self.onOpenCommunities = onOpenCommunities
        self.onComposeNewMessage = onComposeNewMessage
        self.onCreateStory = onCreateStory
        self.onDismissSearch = onDismissSearch
        self.onOpenChat = onOpenChat
    }

    public var body: some View {
        let scrollSurface = currentScrollSurface
        ZStack {
            chatListBackground.ignoresSafeArea()
            List {
                #if os(iOS)
                if header != nil {
                    ChatListStoryPanProbe(
                        enabled: storyGestureIsEnabled,
                        restingExpanded: isStoryRailExpanded,
                        offsetChanged: updateStoryRail,
                        scrollingSettled: settleStoryRail,
                        interactionCancelled: cancelStoryRailInteraction
                    )
                    .frame(height: 0)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .accessibilityHidden(true)
                }
                #endif

                if isSearchPresented {
                    searchSurfaceContent
                        .transition(searchSurfaceTransition)
                } else {
                    content
                        .transition(searchSurfaceTransition)
                }
            }
            .accessibilityIdentifier("chat-list-scroll")
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .modifier(ChatListSectionSpacingModifier())
            .scrollContentBackground(.hidden)
            .nexusSoftScrollEdges()
            // Stories must remain pull-expandable even when a short inbox
            // does not fill the viewport.
            .scrollBounceBehavior(.always, axes: .vertical)
            .scrollDismissesKeyboard(.interactively)
            .scrollPosition(
                id: scrollAnchorBinding(for: scrollSurface),
                anchor: .top
            )
        }
        // Give inbox and archive independent native large-title hosts. Search
        // deliberately keeps the same identity: replacing the entire List on
        // close would cancel the liquid dock's removal transition.
        .id(store.scope)
        .modifier(ChatListNavigationChromeModifier())
        .modifier(ChatListTabBarVisibilityModifier(
            // The detached system search orb must remain visible while its
            // destination is active; otherwise the user cannot perform the
            // requested second tap to return to the previous content tab.
            // An in-place search presentation still hides the tab bar.
            hidden: isEditingChats
                || (isSearchPresented && !initiallyPresentsSearch)
        ))
        .safeAreaInset(edge: .top, spacing: 0) {
            if !isSearchPresented {
                topChrome
                    .transition(
                        reduceMotion
                            ? .identity
                            : .move(edge: .top).combined(with: .opacity)
                    )
                    .animation(
                        NexusMotion.resolved(
                            .quick,
                            reduceMotion: reduceMotion
                        ),
                        value: store.isShowingCachedFallback
                    )
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isSearchPresented {
                searchDock
                    .transition(
                        reduceMotion
                            ? .identity
                            : .move(edge: .bottom).combined(with: .opacity)
                    )
            } else if isEditingChats {
                bulkActionBar
                    .transition(
                        reduceMotion
                            ? .identity
                            : .move(edge: .bottom).combined(with: .opacity)
                    )
            }
        }
        .task {
            store.start()
            if isSearchPresented {
                await Task.yield()
                isSearchFieldFocused = true
            }
            await store.waitForCurrentLoad()
        }
        .onAppear {
            guard initiallyPresentsSearch, !isSearchPresented else { return }
            presentSearch()
        }
        .onChange(of: activeScrollChatIDs, initial: true) { _, chatIDs in
            reconcileScrollAnchor(chatIDs, for: scrollSurface)
        }
        .onChange(of: store.dataOrigin) { _, _ in
            reconcileScrollAnchor(activeScrollChatIDs, for: scrollSurface)
        }
        .modifier(ChatManagementConfirmationModifier(
            pending: $pendingManagement,
            confirm: { value in
                store.managementStore?.apply(value.action, to: value.chat)
            }
        ))
        .alert(
            copy("Очистить историю поиска?", "Clear search history?"),
            isPresented: $showsClearRecentConfirmation
        ) {
            Button(copy("Отмена", "Cancel"), role: .cancel) {}
                .accessibilityLabel(copy("Отменить очистку недавних", "Cancel clearing recent chats"))
                .accessibilityIdentifier("chat-list-search-clear-cancel")
            Button(copy("Очистить", "Clear"), role: .destructive) {
                withAnimation(
                    NexusLiquidMotion.morph(reduceMotion: reduceMotion)
                ) {
                    // This is intentionally local-only. The verified Nexus
                    // search contract has no delete-history operation.
                    localRecentHistory.clear()
                }
            }
            .accessibilityLabel(copy("Подтвердить очистку недавних", "Confirm clearing recent chats"))
            .accessibilityIdentifier("chat-list-search-clear-confirm")
        }
        .onChange(of: store.managementStore?.lastCompletion) { _, value in
            guard value != nil else { return }
            store.refresh()
        }
        .onChange(of: displayedChats.map(\.chatID)) { _, visibleIDs in
            selectedChatIDs.formIntersection(Set(visibleIDs))
            presentedChatRowIDs.formIntersection(Set(visibleIDs))
            if visibleIDs.isEmpty { endEditing() }
        }
        .onChange(of: store.scope) { _, _ in
            endEditing()
            dismissSearch()
        }
        .onChange(of: store.searchQuery) { _, query in
            if !query.isEmpty { endEditing() }
        }
        .onChange(of: isSearchPresented) { _, isPresented in
            if isPresented {
                cancelStoryRailInteraction()
            }
            guard isPresented else { return }
            Task { @MainActor in
                await Task.yield()
                isSearchFieldFocused = true
            }
        }
        .onChange(of: storyGestureIsEnabled) { _, enabled in
            if !enabled {
                cancelStoryRailInteraction()
            }
        }
        .onChange(of: canAutoLaunchFirstStory) { _, isAvailable in
            if !isAvailable {
                cancelStoryRailInteraction()
            }
        }
    }

    /// Figma `6041:3106` is 52 pt high. Enabling its folders property adds a
    /// 51 pt rail; `6041:4664` inserts the 101 pt expanded-story slot between
    /// those two regions. Keeping all three in one safe-area inset prevents
    /// List from adding section spacing or independently scrolling the slots.
    private var topChrome: some View {
        let expansionProgress = shouldRenderStories ? storyVisualExpansionProgress : 0
        let launchProgress = shouldRenderStories ? storyVisualLaunchProgress : 0
        return VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 10) {
                    leadingHeaderControl
                    Spacer(minLength: 12)
                    trailingHeaderControls
                }

                if shouldRenderStories {
                    storyRailToggle
                        .padding(.horizontal, 76)
                } else {
                    chatListTitle
                        .padding(.horizontal, 76)
                }
            }
            .frame(height: ChatListFigmaMetrics.titleBarHeight)
            .padding(.horizontal, ChatListFigmaMetrics.horizontalInset)

            // Editing hides this rail without destroying its horizontal
            // reading position or re-running its load/initial-scroll task.
            if store.scope == .inbox, let header {
                header
                    .environment(
                        \.nexusTopChromeSlotPresentation,
                        .expanded
                    )
                    .environment(
                        \.nexusTopChromeSlotIsActive,
                        expansionProgress
                            >= ChatListFigmaMetrics
                                .storyProjectionActivationProgress
                    )
                    .environment(
                        \.nexusTopChromeStoryLaunchProgress,
                        launchProgress
                    )
                    .environment(
                        \.nexusTopChromeStoryLaunchRequest,
                        storyLaunchRequest
                    )
                    .frame(
                        height: ChatListFigmaMetrics.resolvedExpandedStoriesHeight(
                            usesAccessibilityTextSize:
                                dynamicTypeSize.isAccessibilitySize,
                            captionLineHeight: storyCaptionLineHeight
                        )
                            * expansionProgress
                            + ChatListFigmaMetrics.storyLaunchStretch
                                * launchProgress,
                        alignment: .top
                    )
                    .clipped()
                    .opacity(ChatListStoryRailPolicy.expandedOpacity(for: expansionProgress))
                    // The inset follows the finger; avatar geometry stays
                    // stable instead of also scaling and sliding underneath
                    // the changing clip and native List rubber band.
                    .allowsHitTesting(
                        expansionProgress
                            >= ChatListFigmaMetrics
                                .storyProjectionActivationProgress
                    )
                    .accessibilityHidden(
                        expansionProgress
                            < ChatListFigmaMetrics
                                .storyProjectionActivationProgress
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(
                        expansionProgress
                            >= ChatListFigmaMetrics
                                .storyProjectionActivationProgress
                            ? "chat-list-stories-expanded"
                            : "chat-list-stories-expanded-inactive"
                    )
            }

            if shouldShowFilters {
                filters
                    .transition(
                        reduceMotion
                            ? .identity
                            : .move(edge: .top).combined(with: .opacity)
                    )
            }

        }
        .background {
            topChromeBackground
                .ignoresSafeArea(edges: .top)
        }
        .onPreferenceChange(
            NexusTopChromeStoryLaunchAvailabilityPreferenceKey.self
        ) { isAvailable in
            canAutoLaunchFirstStory = isAvailable
        }
    }

    private var chatListTitle: some View {
        Text(isEditingChats && !selectedChatIDs.isEmpty
            ? copy("Выбрано \(selectedChatIDs.count)", "Selected \(selectedChatIDs.count)")
            : store.scope.title(locale: locale))
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(NexusColor.textPrimary)
            .lineLimit(1)
            .contentTransition(.numericText())
            .animation(
                reduceMotion ? nil : NexusMotion.quick,
                value: selectedChatIDs.count
            )
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("chat-list-title")
    }

    private var storyRailToggle: some View {
        Button(action: toggleStoryRail) {
            HStack(spacing: ChatListFigmaMetrics.compactStoriesTitleSpacing) {
                if let header {
                    header
                        .environment(\.nexusTopChromeSlotPresentation, .compact)
                        .environment(
                            \.nexusTopChromeSlotIsActive,
                            storyVisualExpansionProgress
                                < ChatListFigmaMetrics.storyProjectionActivationProgress
                        )
                        .frame(
                            width: ChatListFigmaMetrics.compactStoriesWidth,
                            height: ChatListFigmaMetrics.compactStoriesHeight
                        )
                        .frame(
                            width: ChatListFigmaMetrics.compactStoriesWidth
                                * (1 - storyVisualExpansionProgress),
                            alignment: .leading
                        )
                        .clipped()
                        .opacity(storyCompactOpacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                chatListTitle
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(180 * storyVisualExpansionProgress))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: ChatListFigmaMetrics.headerControlTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .foregroundStyle(NexusColor.textPrimary)
        .accessibilityLabel(isStoryRailExpanded
            ? copy("Скрыть истории", "Hide stories")
            : copy("Показать истории", "Show stories"))
        .accessibilityValue(isStoryRailExpanded
            ? copy("Раскрыто", "Expanded")
            : copy("Свёрнуто", "Collapsed"))
        .accessibilityHint(copy("Меняет размер панели историй над чатами",
                                     "Expands or collapses the stories above chats"))
        .accessibilityIdentifier("chat-list-stories-toggle")
    }

    private func toggleStoryRail() {
        guard storyGestureIsEnabled else { return }
        storyPullPeakProgress = 0
        storyLaunchPeakProgress = 0
        withAnimation(storySettlementAnimation) {
            isStoryRailExpanded.toggle()
            storyPullProgress = isStoryRailExpanded ? 1 : 0
            storyLaunchProgress = 0
        }
    }

    @ViewBuilder
    private var leadingHeaderControl: some View {
        if isEditingChats {
            compactTextButton(copy(ChatListControlCopy.done, "Done"), action: endEditing)
                .accessibilityValue(
                    copy("Выбрано чатов: \(selectedChatIDs.count)", "Selected chats: \(selectedChatIDs.count)")
                )
                .transition(compactControlTransition)
        } else if store.scope == .archive {
            Button {
                store.selectScope(.inbox)
            } label: {
                NexusLiquidOrb {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 22, weight: .medium))
                        .frame(
                            width: ChatListFigmaMetrics.headerControlTouchTarget,
                            height: ChatListFigmaMetrics.headerControlTouchTarget
                        )
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
            .foregroundStyle(NexusColor.textPrimary)
            .accessibilityLabel(copy("Вернуться к чатам", "Back to chats"))
            .transition(compactControlTransition)
        } else if !unsuppressedChats.isEmpty {
            compactTextButton(copy("Изм.", "Edit"), action: beginEditing)
                .transition(compactControlTransition)
        } else {
            Color.clear
                .frame(
                    width: 54,
                    height: ChatListFigmaMetrics.headerControlTouchTarget
                )
        }
    }

    private func compactTextButton(
        _ title: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            NexusLiquidCapsule {
                Text(title)
                    .font(.system(size: 17, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 16)
                    .frame(
                        minWidth: 56,
                        minHeight: ChatListFigmaMetrics.headerControlTouchTarget
                    )
                    .contentShape(Capsule(style: .continuous))
            }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .foregroundStyle(NexusColor.textPrimary)
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private var trailingHeaderControls: some View {
        if isEditingChats {
            Color.clear
                .frame(
                    width: ChatListFigmaMetrics.headerActionClusterWidth,
                    height: ChatListFigmaMetrics.headerControlTouchTarget
                )
                .accessibilityHidden(true)
        } else if store.scope == .archive {
            archiveSectionsMenu
                .transition(compactControlTransition)
        } else {
            Button {
                performHeaderAction(.composeMessage)
            } label: {
                NexusLiquidOrb(isInteractive: true) {
                    Image(systemName: "plus")
                        .font(.system(size: 25, weight: .medium))
                        .frame(
                            width: ChatListFigmaMetrics.headerControlTouchTarget,
                            height: ChatListFigmaMetrics.headerControlTouchTarget
                        )
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
            .frame(
                width: ChatListFigmaMetrics.headerActionClusterWidth,
                height: ChatListFigmaMetrics.headerControlTouchTarget
            )
            .contentShape(Circle())
            .foregroundStyle(NexusColor.textPrimary)
            .disabled(onComposeNewMessage == nil)
            .accessibilityLabel(copy("Новое сообщение или контакт", "New message or contact"))
            .accessibilityHint(
                copy("Открывает поиск контактов и действия создания", "Opens contacts and creation options")
            )
            .transition(compactControlTransition)
        }
    }

    private var archiveSectionsMenu: some View {
        Menu {
            Button(action: presentSearch) {
                Label(copy("Поиск в архиве", "Search archive"), systemImage: "magnifyingglass")
            }

            if allowsHiddenChats, let manager = store.managementStore {
                NavigationLink {
                    HiddenChatsView(
                        store: manager,
                        navigationTransitionNamespace:
                            navigationTransitionNamespace,
                        onOpenChat: onOpenChat
                    )
                } label: {
                    Label(copy("Скрытые чаты", "Hidden chats"), systemImage: "eye.slash")
                }
            }
        } label: {
            NexusLiquidOrb {
                Image(systemName: "ellipsis")
                    .font(.system(size: 21, weight: .medium))
                    .frame(
                        width: ChatListFigmaMetrics.headerControlTouchTarget,
                        height: ChatListFigmaMetrics.headerControlTouchTarget
                    )
            }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .foregroundStyle(NexusColor.textPrimary)
        .accessibilityLabel(copy("Действия архива", "Archive actions"))
    }

    private var compactControlTransition: AnyTransition {
        guard !reduceMotion else { return .identity }
        return .scale(scale: 0.88).combined(with: .opacity)
    }

    private var searchSurfaceTransition: AnyTransition {
        NexusMotion.presentationTransition(reduceMotion: reduceMotion)
    }

    private func performHeaderAction(_ action: ChatListHeaderAction) {
        switch action {
        case .createStory:
            onCreateStory?()
        case .composeMessage:
            onComposeNewMessage?()
        }
    }

    private func presentSearch() {
        if store.scope == .inbox { store.filter = .all }
        withAnimation(NexusLiquidMotion.morph(reduceMotion: reduceMotion)) {
            isSearchPresented = true
        }
    }

    private func dismissSearch() {
        isSearchFieldFocused = false
        guard let animation = NexusLiquidMotion.morph(
            reduceMotion: reduceMotion
        ) else {
            store.searchQuery = ""
            isSearchPresented = false
            onDismissSearch?()
            return
        }
        withAnimation(animation) {
            store.searchQuery = ""
            isSearchPresented = false
            // A role-based search Tab can rebuild its destination as soon as
            // the dock disappears. Notify the shell in the same animated
            // transaction so that callback cannot be lost with the old view.
            onDismissSearch?()
        }
    }

    private func updateStoryRail(_ offset: CGFloat) {
        guard storyGestureIsEnabled else { return }
        // Keep both directions interactive. Pulling down grows the rail from
        // zero; once open, scrolling into the list removes the same height
        // continuously instead of waiting for a threshold and snapping shut.
        let progress = ChatListStoryRailPolicy.progress(
            for: offset,
            restingExpanded: isStoryRailExpanded
        )
        let launchProgress = ChatListStoryRailPolicy.automaticLaunchProgress(
            for: offset,
            restingExpanded: isStoryRailExpanded,
            allowsAutomaticLaunch: allowsAutomaticStoryLaunch,
            hasLaunchableStory: canAutoLaunchFirstStory
        )
        // A new drag can interrupt the previous settling animation. Applying
        // its samples immediately keeps the rail attached to the finger.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            storyPullProgress = progress
            storyLaunchProgress = launchProgress
            if !isStoryRailExpanded {
                storyPullPeakProgress = max(storyPullPeakProgress, progress)
            }
            storyLaunchPeakProgress = max(
                storyLaunchPeakProgress,
                launchProgress
            )
        }
    }

    private func settleStoryRail(_ offset: CGFloat) {
        guard storyGestureIsEnabled else { return }
        let currentProgress = ChatListStoryRailPolicy.progress(
            for: offset,
            restingExpanded: isStoryRailExpanded
        )
        let releaseProgress = ChatListStoryRailPolicy.settlementProgress(
            currentProgress: currentProgress,
            peakPullProgress: storyPullPeakProgress,
            wasExpanded: isStoryRailExpanded
        )
        let settlesExpanded = ChatListStoryRailPolicy.shouldSettleExpanded(
            progress: releaseProgress,
            wasExpanded: isStoryRailExpanded
        )
        let launchProgress = allowsAutomaticStoryLaunch && canAutoLaunchFirstStory
            ? max(
                ChatListStoryRailPolicy.firstStoryLaunchProgress(
                    for: offset,
                    restingExpanded: isStoryRailExpanded
                ),
                storyLaunchPeakProgress
            )
            : 0
        let launchesFirstStory =
            ChatListStoryRailPolicy.shouldLaunchFirstStory(
                progress: launchProgress
        )
        storyPullPeakProgress = 0
        storyLaunchPeakProgress = 0

        if launchesFirstStory {
            isStoryRailExpanded = true
            storyPullProgress = 1
            storyLaunchProgress = 1
            Task { @MainActor in
                // Commit the enlarged source before the expanded Stories
                // projection receives the presentation request.
                await Task.yield()
                storyLaunchRequest &+= 1
                try? await Task.sleep(for: .milliseconds(520))
                withAnimation(
                    NexusLiquidMotion.morph(reduceMotion: reduceMotion)
                ) {
                    storyLaunchProgress = 0
                }
            }
            return
        }

        withAnimation(storySettlementAnimation) {
            isStoryRailExpanded = settlesExpanded
            storyPullProgress = settlesExpanded ? 1 : 0
            storyLaunchProgress = 0
        }
    }

    private func cancelStoryRailInteraction() {
        storyPullPeakProgress = 0
        storyLaunchPeakProgress = 0
        withAnimation(storySettlementAnimation) {
            storyPullProgress = isStoryRailExpanded ? 1 : 0
            storyLaunchProgress = 0
        }
    }

    private var storyExpansionProgress: CGFloat {
        storyPullProgress
    }

    /// Keep the pull threshold available with Reduce Motion while avoiding a
    /// continuously interpolated scale/opacity effect under the user's finger.
    private var storyVisualExpansionProgress: CGFloat {
        reduceMotion ? (isStoryRailExpanded ? 1 : 0) : storyExpansionProgress
    }

    private var storyVisualLaunchProgress: CGFloat {
        reduceMotion
            ? (storyLaunchProgress >= 1 ? 1 : 0)
            : storyLaunchProgress
    }

    private var storyCompactOpacity: CGFloat {
        1 - storyExpandedOpacity
    }

    private var storyExpandedOpacity: CGFloat {
        ChatListStoryRailPolicy.expandedOpacity(for: storyVisualExpansionProgress)
    }

    private var storySettlementAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.22)
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? russian : english
    }

    private var shouldRenderStories: Bool {
        header != nil
            && store.scope == .inbox
            && !isSearchPresented
            && !isEditingChats
            && store.searchQuery.isEmpty
    }

    private var storyGestureIsEnabled: Bool {
        shouldRenderStories
    }

    private var shouldShowFilters: Bool {
        store.scope == .inbox
            && !isSearchPresented
            && store.searchQuery.isEmpty
    }

    private var bulkActionBar: some View {
        NexusLiquidContainer(spacing: 8) {
            HStack(spacing: 8) {
                bulkActionButton(
                    title: copy(ChatListControlCopy.bulkRead, "Read all"),
                    isEnabled: selectedChats.contains { $0.unreadCount > 0 }
                ) {
                    markSelectedChatsRead()
                }
                bulkActionButton(
                    title: store.scope == .archive
                        ? copy("Вернуть", "Restore") : copy(ChatListControlCopy.bulkArchive, "Archive"),
                    isEnabled: canApplyBulk(.archive)
                ) {
                    applyBulk(.archive)
                }
                bulkActionButton(
                    title: copy(ChatListControlCopy.bulkDelete, "Delete"),
                    isEnabled: deletableSelectedChat != nil,
                    role: .destructive
                ) {
                    requestSelectedChatDeletion()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 18)
        .frame(height: ChatListFigmaMetrics.editToolbarHeight)
        .background(Color.clear)
        .accessibilityElement(children: .contain)
    }

    private func bulkActionButton(
        title: String,
        isEnabled: Bool,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            NexusLiquidCapsule {
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.70)
                    .allowsTightening(true)
                    .padding(.horizontal, 10)
                    .frame(
                        maxWidth: .infinity,
                        minHeight: ChatListFigmaMetrics.bulkActionMinimumHeight
                    )
            }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .foregroundStyle(
            isEnabled
                ? (role == .destructive
                    ? NexusColor.danger : NexusColor.electricBlue)
                : NexusColor.textSecondary
        )
        .disabled(!isEnabled)
        .frame(maxWidth: .infinity)
    }

    private func markSelectedChatsRead() {
        for chat in selectedChats where chat.unreadCount > 0 {
            guard case .enabled = store.mutationAvailability(
                .unread,
                for: chat
            ) else { continue }
            applyMutation(.unread, to: chat)
        }
        endEditing()
    }

    private var deletableSelectedChat: ChatSummary? {
        guard selectedChats.count == 1,
              let chat = selectedChats.first,
              let manager = store.managementStore,
              case .enabled = manager.availability(of: .deleteForMe, for: chat)
        else { return nil }
        return chat
    }

    private func requestSelectedChatDeletion() {
        guard let chat = deletableSelectedChat else { return }
        pendingManagement = PendingChatManagement(
            action: .deleteForMe,
            chat: chat
        )
        endEditing()
    }

    private var selectedChats: [ChatSummary] {
        unsuppressedChats.filter { selectedChatIDs.contains($0.chatID) }
    }

    private var allVisibleChatsSelected: Bool {
        !displayedChats.isEmpty
            && displayedChats.allSatisfy {
                selectedChatIDs.contains($0.chatID)
            }
    }

    private func toggleAllVisibleChats() {
        if allVisibleChatsSelected {
            selectedChatIDs.subtract(displayedChats.map(\.chatID))
        } else {
            selectedChatIDs.formUnion(displayedChats.map(\.chatID))
        }
    }

    private func canApplyBulk(_ mutation: ChatListMutation) -> Bool {
        selectedChats.contains { chat in
            if case .enabled = store.mutationAvailability(mutation, for: chat) {
                return true
            }
            return false
        }
    }

    private func applyBulk(_ mutation: ChatListMutation) {
        for chat in selectedChats {
            guard case .enabled = store.mutationAvailability(
                mutation,
                for: chat
            ) else { continue }
            applyMutation(mutation, to: chat)
        }
        endEditing()
    }

    private func endEditing() {
        withAnimation(NexusLiquidMotion.morph(reduceMotion: reduceMotion)) {
            isEditingChats = false
            selectedChatIDs.removeAll()
        }
    }

    private func beginEditing() {
        withAnimation(NexusLiquidMotion.morph(reduceMotion: reduceMotion)) {
            isEditingChats = true
            selectedChatIDs.removeAll()
        }
    }

    private var filters: some View {
        NexusLiquidCapsule(isInteractive: true) {
            HStack(spacing: 0) {
                ForEach(ChatListFilter.allCases) { filter in
                    let isSelected = store.filter == filter
                    Button {
                        withAnimation(reduceMotion ? nil : NexusMotion.quick) {
                            store.filter = filter
                        }
                    } label: {
                        HStack(spacing: 3) {
                            if differentiateWithoutColor, isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .accessibilityHidden(true)
                            }
                            Text(filter.compactTitle(locale: locale))
                                .lineLimit(1)
                                .minimumScaleFactor(0.74)
                            if filter == .unread,
                               let badge = ChatListPresentation.unreadBadge(
                                   chatCount(for: .unread)
                               )
                            {
                                Text(badge)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(
                                        NexusColor.unreadBadgeText
                                    )
                                    .padding(.horizontal, 4)
                                    .frame(minWidth: 15, minHeight: 15)
                                    .background(
                                        NexusColor.unreadBadge,
                                        in: Capsule()
                                    )
                                    .contentTransition(.numericText())
                                    .transition(
                                        NexusMotion.popTransition(
                                            reduceMotion: reduceMotion
                                        )
                                    )
                                    .animation(
                                        reduceMotion ? nil : NexusMotion.quick,
                                        value: chatCount(for: .unread)
                                    )
                                    .accessibilityHidden(true)
                            }
                        }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(
                            isSelected
                                ? NexusColor.textPrimary
                                : NexusColor.textSecondary
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: ChatListFigmaMetrics.folderItemHeight)
                        .background {
                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(
                                        colorScheme == .dark ? 0.16 : 0.10
                                    ))
                                    .matchedGeometryEffect(
                                        id: "chat-filter-selection",
                                        in: filterSelectionNamespace
                                    )
                            }
                        }
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .disabled(isEditingChats)
                    .contentShape(Rectangle())
                    .accessibilityLabel(filter.title(locale: locale))
                    .accessibilityValue(ChatListPresentation.chatCount(
                        chatCount(for: filter), locale: locale
                    ))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(3)
            .frame(maxWidth: .infinity)
            .frame(height: ChatListFigmaMetrics.folderRailHeight)
        }
        .padding(.horizontal, ChatListFigmaMetrics.horizontalInset)
        .frame(
            height: ChatListFigmaMetrics.foldersRegionHeight,
            alignment: .top
        )
        .accessibilityElement(children: .contain)
    }

    /// Figma `6929:29043` is a search destination, not a second toolbar row.
    /// With an empty query it shows client-local recent suggestions and the
    /// real stories projection; typed queries reuse the verified account-wide
    /// search contract below.
    @ViewBuilder
    private var searchSurfaceContent: some View {
        if store.searchQuery.isEmpty {
            if let header {
                header
                    .environment(
                        \.nexusTopChromeSlotPresentation,
                        .expanded
                    )
                    .frame(height: ChatListFigmaMetrics.resolvedSearchFavoritesHeight(
                        usesAccessibilityTextSize:
                            dynamicTypeSize.isAccessibilitySize,
                        captionLineHeight: storyCaptionLineHeight
                    ))
                    .clipped()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(chatListBackground)
                    .listRowSeparator(.hidden)
                    .accessibilityLabel(copy("Избранные истории", "Favorite stories"))
            }

            HStack {
                Text(copy("НЕДАВНИЕ", "RECENT"))
                Spacer(minLength: 8)
                Button(copy("Очистить", "Clear")) {
                    showsClearRecentConfirmation = true
                }
                .disabled(recentSearchChats.isEmpty)
                .accessibilityLabel(copy("Очистить недавние", "Clear recent chats"))
                .accessibilityHint(copy("Показывает подтверждение очистки локальной истории", "Asks before clearing local search history"))
                .accessibilityIdentifier("chat-list-search-clear-recents")
            }
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(NexusColor.textSecondary)
            .frame(height: ChatListFigmaMetrics.searchSectionHeaderHeight)
            .listRowInsets(EdgeInsets(
                top: 0,
                leading: ChatListFigmaMetrics.horizontalInset,
                bottom: 0,
                trailing: ChatListFigmaMetrics.horizontalInset
            ))
            .listRowBackground(chatListBackground)
            .listRowSeparator(.hidden)

            if recentSearchChats.isEmpty {
                status(
                    icon: "clock.arrow.circlepath",
                    title: copy("История поиска пуста", "No recent searches"),
                    detail: copy("Открытые из поиска чаты появятся здесь", "Chats opened from search will appear here")
                )
                .accessibilityIdentifier("chat-list-search-empty-recents")
            }

            ForEach(recentSearchChats) { chat in
                Button {
                    recordLocalRecentSelection(chat)
                    onOpenChat(chat)
                } label: {
                    ChatListSearchRecentRow(chat: chat)
                }
                .buttonStyle(ChatListRowPressStyle())
                .nexusChatNavigationTransitionSource(
                    chat: chat,
                    namespace: navigationTransitionNamespace
                )
                .modifier(ChatListScrollTransitionModifier())
                .transition(chatRowTransition)
                .id(chat.chatID)
                .listRowInsets(EdgeInsets())
                .listRowBackground(chatListBackground)
                .listRowSeparator(.hidden)
                .accessibilityHint(copy("Открывает недавний чат", "Opens a recent chat"))
                .accessibilityIdentifier(
                    "chat-list-search-recent-\(chat.chatID.rawValue)"
                )
            }
            .modifier(ChatListCollectionMotionModifier(
                value: recentSearchChats.map(\.chatID),
                rowCount: recentSearchChats.count
            ))
        } else {
            globalSearchContent
        }
    }

    private var recentSearchChats: [ChatSummary] {
        let source = defaultRecentSearchChats
        let byID = Dictionary(uniqueKeysWithValues: unsuppressedChats.map {
            ($0.chatID, $0)
        })
        return localRecentHistory.visibleIDs(
            fallback: source.map(\.chatID),
            limit: ChatListFigmaMetrics.searchRecentLimit
        ).compactMap { byID[$0] }
    }

    private var defaultRecentSearchChats: [ChatSummary] {
        let personal = unsuppressedChats.filter {
            $0.kind == .personal || $0.kind == .secret
        }
        let source = personal.isEmpty ? unsuppressedChats : personal
        return Array(source.prefix(ChatListFigmaMetrics.searchRecentLimit))
    }

    private var searchDock: some View {
        VStack(spacing: 0) {
            searchCategoryRail
            NexusLiquidContainer(spacing: 12) {
                HStack(spacing: 12) {
                    NexusLiquidCapsule(isInteractive: true) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 18, weight: .regular))
                                .foregroundStyle(NexusColor.textSecondary)
                                .accessibilityHidden(true)
                            TextField(copy("Поиск", "Search"), text: $store.searchQuery)
                                .font(.system(size: 17, weight: .regular))
                                .focused($isSearchFieldFocused)
                                .modifier(ChatListSearchInputModifier())
                            if !store.searchQuery.isEmpty {
                                Button {
                                    withAnimation(
                                        NexusLiquidMotion.morph(
                                            reduceMotion: reduceMotion
                                        )
                                    ) {
                                        store.searchQuery = ""
                                    }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(NexusColor.textSecondary)
                                        .frame(
                                            width: ChatListFigmaMetrics
                                                .headerControlTouchTarget,
                                            height: ChatListFigmaMetrics
                                                .headerControlTouchTarget
                                        )
                                }
                                .buttonStyle(NexusLiquidPressStyle())
                                .accessibilityLabel(copy("Очистить поиск", "Clear search"))
                                .transition(compactControlTransition)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 48)
                    }

                    Button(action: dismissSearch) {
                        NexusLiquidOrb {
                            Image(systemName: "xmark")
                                .font(.system(size: 20, weight: .medium))
                                .frame(
                                    width: ChatListFigmaMetrics.searchCloseSize,
                                    height: ChatListFigmaMetrics.searchCloseSize
                            )
                        }
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .frame(
                        width: ChatListFigmaMetrics.searchCloseSize,
                        height: ChatListFigmaMetrics.searchCloseSize
                    )
                    .contentShape(Circle())
                    .accessibilityLabel(copy("Закрыть поиск", "Close search"))
                    .transition(compactControlTransition)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 16)
            .frame(height: ChatListFigmaMetrics.searchToolbarHeight)
        }
        // Deliberately no full-width material rectangle: only the category,
        // input and close controls refract the content beneath them.
        .background(Color.clear)
    }

    private var searchCategoryRail: some View {
        ScrollView(.horizontal) {
            NexusLiquidCapsule(isInteractive: true) {
                HStack(spacing: 0) {
                    ForEach(ChatListSearchCategory.productionCases) { category in
                        let isSelected = searchCategory == category
                        Button {
                            withAnimation(
                                NexusLiquidMotion.morph(reduceMotion: reduceMotion)
                            ) {
                                searchCategory = category
                            }
                        } label: {
                            Text(category.title(locale: locale))
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(NexusColor.textPrimary)
                                .padding(.horizontal, 18)
                                .frame(minHeight: 37)
                                .background {
                                    if isSelected {
                                        Capsule(style: .continuous)
                                            .fill(Color.primary.opacity(
                                                colorScheme == .dark ? 0.20 : 0.12
                                            ))
                                            .matchedGeometryEffect(
                                                id: "search-category-selection",
                                                in: searchCategorySelectionNamespace
                                            )
                                    }
                                }
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(3)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .frame(height: ChatListFigmaMetrics.searchCategoryHeight)
    }

    @ViewBuilder
    private var content: some View {
        if store.isGlobalSearchEligible {
            globalSearchContent
        } else if ChatListPresentation.showsBlockingLoading(
            phase: store.phase,
            hasRenderableChats: !unsuppressedChats.isEmpty
        ) {
            status(
                icon: "bubble.left.and.bubble.right",
                title: copy("Загружаем чаты", "Loading chats"),
                detail: copy("Восстанавливаем переписки и синхронизируем сервер", "Restoring conversations and checking for updates"),
                progress: true
            )
        } else if store.phase == .failed, !shouldShowArchiveEntry {
            errorState(store.lastErrorMessage ?? copy("Не удалось загрузить чаты", "Unable to load chats"))
        } else if unsuppressedChats.isEmpty, !shouldShowArchiveEntry {
            status(
                icon: store.scope == .archive
                    ? "archivebox" : "bubble.left.and.bubble.right",
                title: store.scope == .archive ? copy("Архив пуст", "Archive is empty") : copy("Пока нет чатов", "No chats yet"),
                detail: store.scope == .archive
                    ? copy("Архивированные переписки появятся здесь", "Archived conversations will appear here")
                    : copy("Найдите контакт, группу или канал", "Find a contact, group or channel"),
                actionTitle: store.scope == .archive
                    ? copy("Вернуться к чатам", "Back to chats")
                    : (onComposeNewMessage == nil ? nil : copy("Новое сообщение", "New message")),
                action: emptyStateAction
            )
        } else if displayedChats.isEmpty, !shouldShowArchiveEntry {
            status(
                icon: "magnifyingglass",
                title: copy("Ничего не найдено", "No results"),
                detail: copy("Измените запрос или фильтр", "Try a different search or filter"),
                actionTitle: copy("Показать все", "Show all"),
                action: resetListDiscovery
            )
        } else {
            if shouldShowArchiveEntry {
                archiveEntry
            }
            if !displayedChats.isEmpty {
                chatRows(displayedChats)
            }
        }
    }

    private var archiveEntry: some View {
        Button {
            withAnimation(reduceMotion ? nil : NexusMotion.standard) {
                store.selectScope(.archive)
            }
        } label: {
            HStack(spacing: ChatListFigmaMetrics.rowSpacing) {
                ZStack {
                    Color.secondary.opacity(colorScheme == .dark ? 0.32 : 0.22)
                    Image(systemName: "archivebox.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(
                    width: ChatListFigmaMetrics.avatarSize,
                    height: ChatListFigmaMetrics.avatarSize
                )
                .clipShape(Circle())
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 0) {
                    Text(copy("Архив", "Archive"))
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(NexusColor.textPrimary)
                        .lineLimit(1)
                    Text(archiveSubtitle)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(NexusColor.textPrimary)
                        .lineLimit(1)
                    Text(archiveMessagePreview)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(NexusColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let badge = ChatListPresentation.unreadBadge(
                    archiveUnreadCount
                ) {
                    Text(badge)
                        .font(.system(size: 15, weight: .regular).monospacedDigit())
                        .foregroundStyle(NexusColor.unreadBadgeText)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 28, minHeight: 24)
                        .background(NexusColor.unreadBadge, in: Capsule())
                        .contentTransition(.numericText())
                        .transition(
                            NexusMotion.popTransition(
                                reduceMotion: reduceMotion,
                                anchor: .trailing
                            )
                        )
                        .animation(
                            reduceMotion ? nil : NexusMotion.quick,
                            value: archiveUnreadCount
                        )
                        .accessibilityHidden(true)
                }
            }
            .frame(height: ChatListFigmaMetrics.rowHeight)
            .contentShape(Rectangle())
            .overlay(alignment: .bottomLeading) {
                rowSeparator
            }
        }
        .buttonStyle(ChatListRowPressStyle())
        .modifier(ChatListScrollTransitionModifier())
        .transition(chatRowTransition)
        .listRowBackground(pinnedSurfaceColor)
        .listRowSeparator(.hidden)
        .listRowInsets(ChatListFigmaMetrics.rowInsets)
        .accessibilityLabel(copy("Архив. \(archiveSubtitle)", "Archive. \(archiveSubtitle)"))
        .accessibilityHint(copy("Открывает архивированные чаты", "Opens archived chats"))
    }

    @ViewBuilder
    private var globalSearchContent: some View {
        if searchCategory != .posts,
           !searchDisplayedChats.isEmpty || !searchCommunityResults.isEmpty
        {
            Section {
                searchChatRows(searchDisplayedChats)
                ForEach(searchCommunityResults) { result in
                    globalSearchButton(
                        result.selection,
                        title: result.title,
                        subtitle: globalCommunitySubtitle(result),
                        icon: result.kind == .channel
                            ? "megaphone.fill" : "person.3.fill"
                    )
                }
                .modifier(ChatListCollectionMotionModifier(
                    value: searchCommunityResults.map(\.id),
                    rowCount: searchCommunityResults.count
                ))
            } header: {
                searchSectionHeader(copy("Чаты и сообщества", "Chats and communities"))
            }
        }

        if searchCategory == .chats,
           !store.globalSearchResults.users.isEmpty
        {
            Section {
                ForEach(store.globalSearchResults.users) { result in
                    globalSearchButton(
                        result.selection,
                        title: result.displayName,
                        subtitle: result.username.isEmpty
                            ? copy("Пользователь", "User")
                            : "@\(result.username)",
                        icon: "person.fill",
                        avatarURL: result.avatarURL
                    )
                }
                .modifier(ChatListCollectionMotionModifier(
                    value: store.globalSearchResults.users.map(\.id),
                    rowCount: store.globalSearchResults.users.count
                ))
            } header: {
                searchSectionHeader(copy("Контакты", "Contacts"))
            }
        }

        if searchCategory == .chats || searchCategory == .posts,
           !store.globalSearchResults.messages.isEmpty
        {
            Section {
                ForEach(store.globalSearchResults.messages) { result in
                    globalSearchButton(
                        result.selection,
                        title: result.title,
                        subtitle: result.preview.isEmpty
                            ? copy("Сообщение в чате", "Chat message") : result.preview,
                        icon: "message"
                    )
                }
                .modifier(ChatListCollectionMotionModifier(
                    value: store.globalSearchResults.messages.map(\.id),
                    rowCount: store.globalSearchResults.messages.count
                ))
            } header: {
                searchSectionHeader(copy("Сообщения", "Messages"))
            }
        }

        if store.isGlobalSearchLoading {
            HStack(spacing: 10) {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.small)
                    .tint(NexusColor.loadingIndicator)
                Text(copy("Ищем сообщения, сообщества и людей…", "Searching messages, communities and people…"))
                    .font(.subheadline)
                    .foregroundStyle(NexusColor.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 16)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .transition(
                reduceMotion
                    ? .identity
                    : .opacity.combined(with: .scale(scale: 0.98))
            )
            .animation(
                reduceMotion ? nil : NexusMotion.quick,
                value: store.isGlobalSearchLoading
            )
        } else if searchDisplayedChats.isEmpty,
                  searchCommunityResults.isEmpty,
                  store.globalSearchResults.isEmpty,
                  store.globalSearchErrorMessage == nil
        {
            status(
                icon: "magnifyingglass",
                title: copy("Ничего не найдено", "No results"),
                detail: copy("Проверьте запрос или попробуйте другое имя", "Check your search or try another name"),
                actionTitle: copy("Очистить поиск", "Clear search"),
                action: clearSearchQuery
            )
        }
    }

    @ViewBuilder
    private func searchChatRows(_ chats: [ChatSummary]) -> some View {
        ForEach(chats) { chat in
            Button {
                recordLocalRecentSelection(chat)
                onOpenChat(chat)
            } label: {
                ChatListSearchRecentRow(chat: chat)
            }
            .buttonStyle(ChatListRowPressStyle())
            .nexusChatNavigationTransitionSource(
                chat: chat,
                namespace: navigationTransitionNamespace
            )
            .modifier(ChatListScrollTransitionModifier())
            .transition(chatRowTransition)
            .id(chat.chatID)
            .listRowBackground(chatListBackground)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            .accessibilityHint(copy("Открывает найденный чат", "Opens the matching chat"))
        }
        .modifier(ChatListCollectionMotionModifier(
            value: chats.map(\.chatID),
            rowCount: chats.count
        ))
    }

    private func recordLocalRecentSelection(_ chat: ChatSummary) {
        localRecentHistory.record(
            chat.chatID,
            fallback: defaultRecentSearchChats.map(\.chatID),
            limit: ChatListFigmaMetrics.searchRecentLimit
        )
    }

    @ViewBuilder
    private func chatRows(_ chats: [ChatSummary]) -> some View {
        ForEach(ChatListIndexedChat.make(from: chats)) { item in
            let chat = item.chat
            let hasAppeared = presentedChatRowIDs.contains(chat.chatID)
            Button {
                if isEditingChats {
                    toggleSelection(of: chat)
                } else if ChatListInteractionContract.routedChatID(
                    for: .chat(chat.chatID)
                ) == chat.chatID {
                    onOpenChat(chat)
                }
            } label: {
                HStack(spacing: isEditingChats ? 10 : 0) {
                    if isEditingChats {
                        selectionIndicator(
                            selectedChatIDs.contains(chat.chatID)
                        )
                        .transition(
                            reduceMotion ? .identity : .move(edge: .leading)
                                .combined(with: .opacity)
                        )
                    }
                    ChatListRow(chat: chat)
                }
            }
            .buttonStyle(ChatListRowPressStyle())
            .nexusChatNavigationTransitionSource(
                chat: chat,
                namespace: navigationTransitionNamespace
            )
            .modifier(ChatListScrollTransitionModifier())
            .modifier(ChatListInitialRowEntranceModifier(
                index: item.index,
                animatesEntrance:
                    ChatListMotionPolicy.allowsStaggeredEntrance(
                        at: item.index,
                        hasAppeared: hasAppeared
                    ),
                hasAppeared: hasAppeared,
                markAppeared: {
                    guard item.index
                        < ChatListMotionPolicy.maximumStaggeredRowCount
                    else { return }
                    presentedChatRowIDs.insert(chat.chatID)
                }
            ))
            .transition(chatRowTransition)
            // Stories can legitimately share a person's visible title with a
            // chat row. Keep the row's automation identity tied to the stable
            // server chat ID so accessibility/UI tests never tap a story by
            // accident after the compact stories rail morphs into the title.
            .accessibilityIdentifier("chat-row-\(chat.chatID.rawValue)")
            .id(chat.chatID)
            .contextMenu {
                if !isEditingChats { mutationMenu(for: chat) }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                if !isEditingChats,
                   ChatListInteractionContract.allowsNativeSwipe(
                       on: .chat(chat.chatID)
                   )
                {
                    mutationButton(.unread, chat: chat, tint: .blue)
                    mutationButton(.pin, chat: chat, tint: .orange)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !isEditingChats,
                   ChatListInteractionContract.allowsNativeSwipe(
                       on: .chat(chat.chatID)
                   )
                {
                    mutationButton(.archive, chat: chat, tint: .indigo)
                    mutationButton(.mute, chat: chat, tint: .gray)
                }
            }
            .accessibilityActions {
                if isEditingChats {
                    Button(selectedChatIDs.contains(chat.chatID)
                        ? copy("Снять выбор", "Deselect chat") : copy("Выбрать чат", "Select chat"))
                    {
                        toggleSelection(of: chat)
                    }
                } else {
                    ForEach(ChatListMutation.allCases) { mutation in
                        if case .enabled = store.mutationAvailability(
                            mutation,
                            for: chat
                        ) {
                            Button(mutation.title(for: chat)) {
                                applyMutation(mutation, to: chat)
                            }
                        }
                    }
                }
            }
            // The pin icon carries the state. Keeping every inbox row on the
            // same canvas avoids a full-width highlighted strip at the top.
            .listRowBackground(chatListBackground)
            .listRowSeparator(.hidden)
            .listRowInsets(ChatListFigmaMetrics.rowInsets)
            .accessibilityHint(
                isEditingChats
                    ? copy("Добавляет или убирает чат из выбранных", "Selects or deselects this chat")
                    : copy("Открывает чат", "Opens the chat")
            )
            .accessibilityAddTraits(
                isEditingChats && selectedChatIDs.contains(chat.chatID)
                    ? .isSelected : []
            )
        }
        .modifier(ChatListCollectionMotionModifier(
            value: chats.map(\.chatID),
            rowCount: chats.count
        ))
    }

    private var emptyStateAction: (() -> Void)? {
        if store.scope == .archive {
            return {
                withAnimation(
                    NexusMotion.resolved(
                        .standard,
                        reduceMotion: reduceMotion
                    )
                ) {
                    store.selectScope(.inbox)
                }
            }
        }
        return onComposeNewMessage
    }

    private func resetListDiscovery() {
        withAnimation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion)
        ) {
            store.searchQuery = ""
            store.filter = .all
        }
    }

    private func clearSearchQuery() {
        withAnimation(
            NexusLiquidMotion.morph(reduceMotion: reduceMotion)
        ) {
            store.searchQuery = ""
            searchCategory = .chats
        }
    }

    private func selectionIndicator(_ selected: Bool) -> some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(
                selected ? NexusColor.electricBlue : NexusColor.textSecondary
            )
            .frame(width: 28)
            .contentTransition(
                reduceMotion ? .identity : .symbolEffect(.replace)
            )
            .accessibilityHidden(true)
    }

    private func toggleSelection(of chat: ChatSummary) {
        withAnimation(reduceMotion ? nil : NexusMotion.quick) {
            if selectedChatIDs.contains(chat.chatID) {
                selectedChatIDs.remove(chat.chatID)
            } else {
                selectedChatIDs.insert(chat.chatID)
            }
        }
    }

    private func globalSearchButton(
        _ selection: GlobalSearchSelection,
        title: String,
        subtitle: String,
        icon: String,
        avatarURL: URL? = nil
    ) -> some View {
        Button {
            openGlobalSearchSelection(selection)
        } label: {
            GlobalSearchRow(
                title: title,
                subtitle: subtitle,
                systemImage: icon,
                avatarURL: avatarURL,
                isOpening: openingSearchSelection == selection
            )
        }
        .buttonStyle(ChatListRowPressStyle())
        .modifier(ChatListScrollTransitionModifier())
        .transition(chatRowTransition)
        .disabled(
            onOpenGlobalSearchResult == nil
                || openingSearchSelection != nil
        )
        .listRowBackground(chatListBackground)
        .listRowSeparatorTint(Color.primary.opacity(0.09))
        .listRowInsets(
            EdgeInsets(top: 1, leading: 10, bottom: 1, trailing: 12)
        )
        .accessibilityHint(copy("Открывает найденный результат", "Opens the search result"))
    }

    private func searchSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(NexusColor.textSecondary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }

    private func openGlobalSearchSelection(_ selection: GlobalSearchSelection) {
        guard openingSearchSelection == nil,
              let onOpenGlobalSearchResult
        else { return }
        withAnimation(reduceMotion ? nil : NexusMotion.quick) {
            openingSearchSelection = selection
            selectionErrorMessage = nil
        }
        Task { @MainActor in
            defer {
                withAnimation(reduceMotion ? nil : NexusMotion.quick) {
                    openingSearchSelection = nil
                }
            }
            do {
                try await onOpenGlobalSearchResult(selection)
            } catch {
                withAnimation(reduceMotion ? nil : NexusMotion.quick) {
                    selectionErrorMessage = ChatListNoticePresentationPolicy
                        .searchSelectionFailure
                        .message
                }
            }
        }
    }

    @ViewBuilder
    private func mutationMenu(for chat: ChatSummary) -> some View {
        ForEach(ChatListInteractionContract.contextMenuOrder) { mutation in
            mutationButton(mutation, chat: chat, tint: nil)
        }
        if let manager = store.managementStore {
            Divider()
            chatManagementMenu(
                chat: chat,
                store: manager,
                isHiddenSurface: false,
                request: requestManagement
            )
        }
    }

    private var unsuppressedChats: [ChatSummary] {
        guard let manager = store.managementStore else { return store.chats }
        return store.chats.filter { !manager.isSuppressed($0.chatID) }
    }

    private var visibleArchivedPreview: [ChatSummary] {
        guard let manager = store.managementStore else {
            return store.archivedChatsPreview
        }
        return store.archivedChatsPreview.filter {
            !manager.isSuppressed($0.chatID)
        }
    }

    private var shouldShowArchiveEntry: Bool {
        store.scope == .inbox
            && store.filter == .all
            && store.searchQuery.isEmpty
            && !isSearchPresented
            && !visibleArchivedPreview.isEmpty
    }

    private var archiveSubtitle: String {
        let names = visibleArchivedPreview
            .prefix(2)
            .map { ChatListPresentation.displayTitle(for: $0, locale: locale) }
        return names.isEmpty
            ? copy("Архивированные чаты", "Archived chats")
            : names.joined(separator: ", ")
    }

    private var archiveMessagePreview: String {
        let previews = visibleArchivedPreview
            .prefix(3)
            .compactMap(\.subtitle)
            .filter { !$0.isEmpty }
        return previews.isEmpty
            ? copy("Архивированные переписки", "Archived conversations")
            : previews.joined(separator: ", ")
    }

    private var archiveUnreadCount: Int {
        visibleArchivedPreview.reduce(into: 0) { result, chat in
            result += max(0, chat.unreadCount)
        }
    }

    private var displayedChats: [ChatSummary] {
        let filtered = ChatListOrdering.filtered(
            unsuppressedChats,
            query: store.searchQuery
        )
        // Search is account-wide, matching the iOS messenger convention: a
        // selected folder must not hide a matching personal chat or community.
        guard !store.isGlobalSearchEligible else { return filtered }
        return filtered.filter(store.filter.includes)
    }

    private var currentScrollSurface: ChatListScrollSurface {
        isSearchPresented
            ? .search(store.scope)
            : .chats(store.scope)
    }

    private var activeScrollChatIDs: [ChatID] {
        guard isSearchPresented else {
            return displayedChats.map(\.chatID)
        }
        return store.searchQuery.isEmpty
            ? recentSearchChats.map(\.chatID)
            : searchDisplayedChats.map(\.chatID)
    }

    private func scrollAnchorBinding(
        for surface: ChatListScrollSurface
    ) -> Binding<ChatID?> {
        Binding(
            get: { scrollContinuity.anchor(for: surface) },
            set: { scrollContinuity.record($0, for: surface) }
        )
    }

    private func reconcileScrollAnchor(
        _ availableChatIDs: [ChatID],
        for surface: ChatListScrollSurface
    ) {
        // Scope changes intentionally clear the projection before cache/network
        // hydration. Only an authoritative response may invalidate a retained
        // row identity from the previous visit to this surface.
        guard store.dataOrigin == .remote else { return }
        scrollContinuity.reconcile(
            availableChatIDs: availableChatIDs,
            for: surface
        )
    }

    private var globalCommunityResults: [GlobalSearchChatResult] {
        ChatListPresentation.combinedCommunityResults(
            localChatIDs: displayedChats.map(\.chatID),
            groups: store.globalSearchResults.groups,
            channels: store.globalSearchResults.channels
        )
    }

    private var searchDisplayedChats: [ChatSummary] {
        guard searchCategory == .channels else { return displayedChats }
        return displayedChats.filter { $0.kind == .channel }
    }

    private var searchCommunityResults: [GlobalSearchChatResult] {
        guard searchCategory == .channels else { return globalCommunityResults }
        return globalCommunityResults.filter { $0.kind == .channel }
    }

    private func globalCommunitySubtitle(
        _ result: GlobalSearchChatResult
    ) -> String {
        let kind = ChatListPresentation.kindName(result.kind, locale: locale)
        guard !result.preview.isEmpty else { return kind }
        return "\(kind) · \(result.preview)"
    }

    private func chatCount(for filter: ChatListFilter) -> Int {
        unsuppressedChats.lazy.filter(filter.includes).count
    }

    private func requestManagement(
        _ action: ChatManagementAction,
        _ chat: ChatSummary
    ) {
        guard let manager = store.managementStore,
              case .enabled = manager.availability(of: action, for: chat)
        else { return }
        pendingManagement = PendingChatManagement(action: action, chat: chat)
    }

    @ViewBuilder
    private func mutationButton(
        _ mutation: ChatListMutation,
        chat: ChatSummary,
        tint: Color?
    ) -> some View {
        switch store.mutationAvailability(mutation, for: chat) {
        case .enabled:
            Button {
                applyMutation(mutation, to: chat)
            } label: {
                Label(mutation.title(for: chat), systemImage: mutation.systemImage)
            }
            .tint(tint)
        case .inProgress:
            Button {} label: {
                Label(copy("Обновляем…", "Updating…"), systemImage: "clock")
            }
            .disabled(true)
        case let .disabled(reason):
            Button {} label: {
                Label(reason, systemImage: mutation.systemImage)
            }
            .disabled(true)
        }
    }

    /// The store owns the optimistic mutation and rollback. Supplying a small
    /// transaction here lets only the affected row/badge participate in that
    /// state change; refreshes of large server lists remain unanimated.
    private func applyMutation(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) {
        withAnimation(reduceMotion ? nil : NexusMotion.quick) {
            store.apply(mutation, to: chat)
        }
    }

    private var chatRowTransition: AnyTransition {
        reduceMotion
            ? .identity
            : .opacity.combined(with: .scale(scale: 0.985))
    }

    private var chatListBackground: Color {
        Color(
            white: ChatListCanvasPalette.resolve(
                dark: colorScheme == .dark
            ).canvasWhiteLevel
        )
    }

    private var pinnedSurfaceColor: Color {
        Color(
            white: ChatListCanvasPalette.resolve(
                dark: colorScheme == .dark
            ).pinnedWhiteLevel
        )
    }

    private var topChromeBackground: Color {
        // The status/navigation chrome belongs to the app canvas, not to the
        // first pinned row. This keeps both safe areas neutral and prevents a
        // navy/gray stripe whenever the list begins with pinned content.
        chatListBackground
    }

    private var rowSeparator: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(height: 0.5)
            .padding(.leading, ChatListFigmaMetrics.contentLeadingInRow)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func status(
        icon: String,
        title: String,
        detail: String,
        progress: Bool = false,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 12) {
            if progress {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.large)
                    .tint(NexusColor.loadingIndicator)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(NexusColor.textSecondary)
            }
            Text(title).font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(NexusColor.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .tint(NexusColor.textPrimary)
                    .nexusEntrance(offset: 6, delay: 0.06)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 52)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .nexusEntrance(offset: 12)
        .accessibilityElement(children: .contain)
    }

    private func errorState(_ message: String) -> some View {
        status(
            icon: "wifi.slash",
            title: copy("Чаты временно недоступны", "Chats are temporarily unavailable"),
            detail: message,
            actionTitle: copy("Повторить", "Retry"),
            action: store.refresh
        )
        .accessibilityIdentifier("chat-list-load-error")
    }
}

/// Compact 52 pt row used by the dedicated search destination in Figma
/// `6929:29043`. It intentionally consumes the same server-backed `ChatSummary`
/// as the main list instead of introducing visual-only contact fixtures.
private struct ChatListSearchRecentRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: ChatSummary

    var body: some View {
        HStack(spacing: 10) {
            ChatListAvatar(
                chat: chat,
                size: ChatListFigmaMetrics.searchRecentAvatarSize
            )
            VStack(alignment: .leading, spacing: 0) {
                Text(ChatListPresentation.displayTitle(for: chat, locale: locale))
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(NexusColor.textPrimary)
                    .lineLimit(1)
                    .contentTransition(.interpolate)
                Text(subtitle)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(
                        chat.kind == .personal && chat.isOnline
                            ? NexusColor.electricBlue
                            : NexusColor.textSecondary
                    )
                    .lineLimit(1)
                    .contentTransition(.interpolate)
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, ChatListFigmaMetrics.horizontalInset)
        .frame(
            minHeight: dynamicTypeSize.isAccessibilitySize
                ? 64 : ChatListFigmaMetrics.searchRecentRowHeight
        )
        .contentShape(Rectangle())
        .overlay(alignment: .bottomLeading) {
            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(height: 0.5)
                .padding(
                    .leading,
                    ChatListFigmaMetrics.searchRecentContentLeading
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(ChatListPresentation.displayTitle(for: chat, locale: locale)). \(subtitle)"
        )
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: ChatListRowMotionState(chat: chat)
        )
    }

    private var subtitle: String {
        if let subtitle = chat.subtitle, !subtitle.isEmpty { return subtitle }
        if chat.kind == .personal, chat.isOnline { return locale.language.languageCode?.identifier == "en" ? "online" : "в сети" }
        return ChatListPresentation.kindName(chat.kind, locale: locale)
    }
}

private struct GlobalSearchRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let subtitle: String
    let systemImage: String
    let avatarURL: URL?
    let isOpening: Bool

    var body: some View {
        HStack(spacing: 11) {
            avatar
                .frame(width: 50, height: 50)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.primary.opacity(0.09), lineWidth: 0.5))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(NexusColor.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(NexusColor.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if isOpening {
                ProgressView().tint(NexusColor.loadingIndicator)
                    .controlSize(.small)
                    .tint(NexusColor.loadingIndicator)
                    .transition(
                        reduceMotion
                            ? .identity
                            : .scale(scale: 0.82).combined(with: .opacity)
                    )
            }
        }
        .frame(minHeight: 62)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: isOpening
        )
    }

    @ViewBuilder
    private var avatar: some View {
        if let avatarURL {
            NexusRemoteImage(
                url: avatarURL,
                transaction: Transaction(
                    animation: reduceMotion ? nil : NexusMotion.quick
                ),
                targetSize: CGSize(width: 50, height: 50)
            ) { phase in
                if case let .success(image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    iconAvatar
                }
            }
        } else {
            iconAvatar
        }
    }

    private var iconAvatar: some View {
        ZStack {
            LinearGradient(
                colors: [NexusColor.electricBlue, NexusColor.violet],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
        }
    }
}

/// Geometry extracted from the structured Figma handoff. These values are
/// intentionally centralized so chat-list variants cannot silently drift.
///
/// - Toolbar: `6041:3106`, `6041:4664`
/// - Folders: `5:1141` / `I6806:19050;6799:6048`
/// - Chat row: `6027:160` / `I6896:22430`
enum ChatListFigmaMetrics {
    static let titleBarHeight: CGFloat = 52
    static let expandedStoriesHeight: CGFloat = 101
    static let storyLaunchStretch: CGFloat = 30
    /// The compact projection is fully transparent at this point, so
    /// interaction ownership must transfer in the same frame.
    static let storyProjectionActivationProgress: CGFloat = 0.44
    static let foldersRegionHeight: CGFloat = 51
    static let folderRailHeight: CGFloat = 41
    static let folderItemHeight: CGFloat = 35
    static let horizontalInset: CGFloat = 16
    static let compactStoriesWidth: CGFloat = 60
    static let compactStoriesHeight: CGFloat = 32
    static let compactStoriesTitleSpacing: CGFloat = 4
    /// The compact story stack and title are centered as one group. When the
    /// rail expands, remove half of the stack-plus-spacing width so the title
    /// lands on the exact screen center and can travel back with the same pull.
    static let compactTitleCenteringTravel: CGFloat =
        (compactStoriesWidth + compactStoriesTitleSpacing) / 2
    static let editToolbarHeight: CGFloat = 74
    static let headerControlTouchTarget: CGFloat = 44
    static let headerActionClusterSpacing: CGFloat = 4
    static let headerActionClusterWidth: CGFloat = headerControlTouchTarget
    static let bulkActionMinimumHeight: CGFloat = 44

    /// Search destination `6929:29043`.
    static let searchFavoritesHeight: CGFloat = 79
    static let searchSectionHeaderHeight: CGFloat = 32
    static let searchRecentRowHeight: CGFloat = 52
    static let searchRecentAvatarSize: CGFloat = 42
    static let searchRecentContentLeading: CGFloat = 68
    static let searchCategoryHeight: CGFloat = 49
    static let searchToolbarHeight: CGFloat = 68
    static let searchCloseSize: CGFloat = 48
    static let searchRecentLimit = 7

    static func resolvedExpandedStoriesHeight(
        usesAccessibilityTextSize: Bool,
        captionLineHeight: CGFloat = 0
    ) -> CGFloat {
        let baseHeight: CGFloat = usesAccessibilityTextSize ? 132 : expandedStoriesHeight
        let captionLines: CGFloat = usesAccessibilityTextSize ? 2 : 1
        let contentHeight = 60 + 3 + captionLines * max(0, captionLineHeight) + 10
        return max(baseHeight, contentHeight)
    }

    static func resolvedSearchFavoritesHeight(
        usesAccessibilityTextSize: Bool,
        captionLineHeight: CGFloat = 0
    ) -> CGFloat {
        let baseHeight: CGFloat = usesAccessibilityTextSize ? 132 : searchFavoritesHeight
        let captionLines: CGFloat = usesAccessibilityTextSize ? 2 : 1
        let contentHeight = 60 + 3 + captionLines * max(0, captionLineHeight) + 10
        return max(baseHeight, contentHeight)
    }

    static let rowHeight: CGFloat = 78
    static let avatarSize: CGFloat = 62
    static let rowSpacing: CGFloat = 10
    /// Row content begins at screen x=82: 10 pt List inset + 62 pt avatar +
    /// 10 pt inter-column spacing. Within the row, that is 72 pt.
    static let contentLeadingInRow: CGFloat = 72
    static let rowInsets = EdgeInsets(
        top: 0,
        leading: 10,
        bottom: 0,
        trailing: 16
    )
}

/// Neutral, system-like tones for the chat-list canvas. The old branded ink
/// values carry a visible blue cast, which made Chats look unrelated to the
/// Contacts, Calls and Settings roots. Pinned rows retain a subtle elevation,
/// while the full-screen canvas and every safe area stay pure black/white.
struct ChatListCanvasPalette: Equatable, Sendable {
    let canvasWhiteLevel: Double
    let pinnedWhiteLevel: Double

    static func resolve(dark: Bool) -> Self {
        if dark {
            Self(canvasWhiteLevel: 0, pinnedWhiteLevel: 0.075)
        } else {
            Self(
                canvasWhiteLevel: 1,
                pinnedWhiteLevel: 242.0 / 255.0
            )
        }
    }
}

private struct ChatListIndexedChat: Identifiable {
    let index: Int
    let chat: ChatSummary

    var id: ChatID { chat.chatID }

    static func make(from chats: [ChatSummary]) -> [Self] {
        chats.enumerated().map { index, chat in
            Self(index: index, chat: chat)
        }
    }
}

/// Collection diff animation is deliberately capped. A server refresh with
/// hundreds of rows must remain a native, non-animated List update.
enum ChatListMotionPolicy {
    static let maximumAnimatedRowCount = 80
    static let maximumStaggeredRowCount = 6

    static func allowsCollectionAnimation(
        previousRowCount: Int,
        currentRowCount: Int
    ) -> Bool {
        (0...maximumAnimatedRowCount).contains(previousRowCount)
            && (0...maximumAnimatedRowCount).contains(currentRowCount)
    }

    static func allowsStaggeredEntrance(
        at index: Int,
        hasAppeared: Bool
    ) -> Bool {
        !hasAppeared && (0..<maximumStaggeredRowCount).contains(index)
    }
}

private struct ChatListCollectionMotionModifier<Value: Equatable>:
    ViewModifier
{
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previousRowCount: Int?

    let value: Value
    let rowCount: Int

    func body(content: Content) -> some View {
        let previousCount = previousRowCount ?? rowCount
        let animation: Animation? =
            !reduceMotion
                && ChatListMotionPolicy.allowsCollectionAnimation(
                    previousRowCount: previousCount,
                    currentRowCount: rowCount
                )
                ? NexusMotion.quick
                : nil

        content
            .animation(animation, value: value)
            .onChange(of: value, initial: true) { _, _ in
                previousRowCount = rowCount
            }
    }
}

/// Only the first compact viewport receives a stagger, and the parent keeps a
/// stable ID ledger. If List destroys and recreates an off-screen cell, its
/// next modifier starts visible instead of replaying an entrance while the
/// user scrolls.
private struct ChatListInitialRowEntranceModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPresented: Bool

    let index: Int
    let markAppeared: () -> Void

    init(
        index: Int,
        animatesEntrance: Bool,
        hasAppeared: Bool,
        markAppeared: @escaping () -> Void
    ) {
        self.index = index
        self.markAppeared = markAppeared
        _isPresented = State(
            initialValue: hasAppeared || !animatesEntrance
        )
    }

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion || isPresented ? 1 : 0)
            .offset(y: reduceMotion || isPresented ? 0 : 8)
            .onAppear {
                markAppeared()
                guard !isPresented else { return }
                guard let animation = NexusMotion.resolved(
                    .standard,
                    reduceMotion: reduceMotion
                ) else {
                    isPresented = true
                    return
                }
                withAnimation(
                    animation.delay(
                        NexusMotionStagger.delay(for: index)
                    )
                ) {
                    isPresented = true
                }
            }
    }
}

/// Full-width rows need gentler feedback than compact liquid controls. The
/// style changes only presentation and never installs a gesture, preserving
/// List scrolling, context menus and native swipe-action ownership.
private struct ChatListRowPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(
                configuration.isPressed && !reduceMotion ? 0.994 : 1
            )
            .opacity(configuration.isPressed ? 0.86 : 1)
            .background(Color.primary.opacity(
                configuration.isPressed ? 0.045 : 0
            ))
            .animation(
                NexusLiquidMotion.press(reduceMotion: reduceMotion),
                value: configuration.isPressed
            )
    }
}

/// A subtle edge treatment makes rows settle naturally during fast scrolling
/// without replacing or modifying the platform's scroll physics.
private struct ChatListScrollTransitionModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.scrollTransition(.interactive, axis: .vertical) {
                row, phase in
                row
                    .opacity(phase.isIdentity ? 1 : 0.94)
                    .scaleEffect(phase.isIdentity ? 1 : 0.994)
            }
        }
    }
}

private struct ChatListNavigationChromeModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        content.toolbar(.hidden, for: .navigationBar)
        #else
        content
        #endif
    }
}

private struct ChatListTabBarVisibilityModifier: ViewModifier {
    let hidden: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        // Keep the native list and its chrome under one structural identity.
        // Branching between modified and unmodified content recreated the
        // scroll hosts whenever editing began or ended.
        content.toolbar(hidden ? .hidden : .automatic, for: .tabBar)
        #else
        content
        #endif
    }
}

private struct ChatListSectionSpacingModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        content.listSectionSpacing(0)
        #else
        content
        #endif
    }
}

#if os(iOS)
/// Observes the `List`'s existing native pan recognizer instead of installing
/// a competing SwiftUI gesture. Native scrolling, row taps and swipe actions
/// keep their normal ownership while short lists still expose pull distance.
private struct ChatListStoryPanProbe: UIViewRepresentable {
    let enabled: Bool
    let restingExpanded: Bool
    let offsetChanged: @MainActor (CGFloat) -> Void
    let scrollingSettled: @MainActor (CGFloat) -> Void
    let interactionCancelled: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            enabled: enabled,
            restingExpanded: restingExpanded,
            offsetChanged: offsetChanged,
            scrollingSettled: scrollingSettled,
            interactionCancelled: interactionCancelled
        )
    }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.onHierarchyChange = { [weak coordinator = context.coordinator]
            view in
            coordinator?.attach(from: view)
        }
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        context.coordinator.update(
            enabled: enabled,
            restingExpanded: restingExpanded,
            offsetChanged: offsetChanged,
            scrollingSettled: scrollingSettled,
            interactionCancelled: interactionCancelled
        )
        context.coordinator.attach(from: view)
    }

    static func dismantleUIView(
        _ view: ProbeView,
        coordinator: Coordinator
    ) {
        view.onHierarchyChange = nil
        coordinator.detach()
    }

    final class ProbeView: UIView {
        var onHierarchyChange: ((UIView) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onHierarchyChange?(self)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            onHierarchyChange?(self)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        private weak var scrollView: UIScrollView?
        private var enabled: Bool
        private var restingExpanded: Bool
        private var offsetChanged: @MainActor (CGFloat) -> Void
        private var scrollingSettled: @MainActor (CGFloat) -> Void
        private var interactionCancelled: @MainActor () -> Void

        private var startedAtTop = false
        private var acceptedVerticalDirection = false
        private var rejectedDirection = false
        private var didUpdateStoryRail = false
        private var startOffset: CGFloat = 0
        private var lastEffectiveOffset: CGFloat = 0

        init(
            enabled: Bool,
            restingExpanded: Bool,
            offsetChanged: @escaping @MainActor (CGFloat) -> Void,
            scrollingSettled: @escaping @MainActor (CGFloat) -> Void,
            interactionCancelled: @escaping @MainActor () -> Void
        ) {
            self.enabled = enabled
            self.restingExpanded = restingExpanded
            self.offsetChanged = offsetChanged
            self.scrollingSettled = scrollingSettled
            self.interactionCancelled = interactionCancelled
        }

        func update(
            enabled: Bool,
            restingExpanded: Bool,
            offsetChanged: @escaping @MainActor (CGFloat) -> Void,
            scrollingSettled: @escaping @MainActor (CGFloat) -> Void,
            interactionCancelled: @escaping @MainActor () -> Void
        ) {
            self.enabled = enabled
            self.restingExpanded = restingExpanded
            self.offsetChanged = offsetChanged
            self.scrollingSettled = scrollingSettled
            self.interactionCancelled = interactionCancelled
            if enabled {
                scrollView?.alwaysBounceVertical = true
            } else {
                resetInteraction()
            }
        }

        func attach(from view: UIView) {
            var ancestor = view.superview
            while let current = ancestor {
                if let candidate = current as? UIScrollView {
                    guard scrollView !== candidate else {
                        if enabled {
                            candidate.alwaysBounceVertical = true
                        }
                        return
                    }
                    detach()
                    scrollView = candidate
                    candidate.alwaysBounceVertical = true
                    candidate.panGestureRecognizer.addTarget(
                        self,
                        action: #selector(handlePan(_:))
                    )
                    return
                }
                ancestor = current.superview
            }
        }

        func detach() {
            scrollView?.panGestureRecognizer.removeTarget(
                self,
                action: #selector(handlePan(_:))
            )
            scrollView = nil
            resetInteraction()
        }

        @objc
        private func handlePan(_ pan: UIPanGestureRecognizer) {
            guard enabled, let scrollView else {
                resetInteraction()
                return
            }

            let nativeOffset = scrollView.contentOffset.y
                + scrollView.adjustedContentInset.top

            switch pan.state {
            case .began:
                startOffset = nativeOffset
                lastEffectiveOffset = nativeOffset
                startedAtTop = ChatListStoryRailPolicy.startsAtVisualTop(
                    normalizedOffset: nativeOffset,
                    restingExpanded: restingExpanded
                )
                acceptedVerticalDirection = false
                rejectedDirection = false
                didUpdateStoryRail = false

            case .changed:
                guard !rejectedDirection else { return }
                let translation = pan.translation(in: scrollView)
                if !acceptedVerticalDirection {
                    guard abs(translation.y) >= 4 else { return }
                    guard abs(translation.y) > abs(translation.x) else {
                        rejectedDirection = true
                        return
                    }
                    acceptedVerticalDirection = true
                }

                let tracksStoryPan = ChatListStoryRailPolicy.tracksPan(
                    translationY: translation.y,
                    startedAtTop: startedAtTop,
                    restingExpanded: restingExpanded
                )
                guard tracksStoryPan else {
                    return
                }
                let effectiveOffset = effectiveStoryOffset(
                    translationY: translation.y,
                    nativeOffset: nativeOffset
                )
                lastEffectiveOffset = effectiveOffset
                didUpdateStoryRail = true
                offsetChanged(effectiveOffset)

            case .ended:
                let acceptedInteraction =
                    acceptedVerticalDirection
                        && didUpdateStoryRail
                var releaseOffset = lastEffectiveOffset
                if acceptedInteraction {
                    let translation = pan.translation(in: scrollView)
                    let tracksStoryPan = ChatListStoryRailPolicy.tracksPan(
                        translationY: translation.y,
                        startedAtTop: startedAtTop,
                        restingExpanded: restingExpanded
                    )
                    if tracksStoryPan {
                        // UIKit may deliver the final stretch only with
                        // `.ended`, especially during a slow test/device
                        // frame. Commit that last sample so a deliberate
                        // launch never depends on the previous display frame.
                        let finalOffset = effectiveStoryOffset(
                            translationY: translation.y,
                            nativeOffset: nativeOffset
                        )
                        // Pull-down launch uses the furthest sampled stretch:
                        // UIKit can report either the missing final distance
                        // or a rebound toward zero at `.ended`. Upward collapse
                        // intentionally follows the final finger position.
                        releaseOffset = lastEffectiveOffset < startOffset
                            ? min(lastEffectiveOffset, finalOffset)
                            : finalOffset
                        offsetChanged(releaseOffset)
                    }
                }
                resetInteraction()
                if acceptedInteraction {
                    scrollingSettled(releaseOffset)
                }

            case .cancelled, .failed:
                let shouldRestorePresentation = didUpdateStoryRail
                resetInteraction()
                if shouldRestorePresentation {
                    interactionCancelled()
                }

            default:
                break
            }
        }

        private func effectiveStoryOffset(
            translationY: CGFloat,
            nativeOffset: CGFloat
        ) -> CGFloat {
            let translatedOffset = ChatListStoryRailPolicy.gestureOffset(
                startOffset: startOffset,
                translationY: translationY,
                restingExpanded: restingExpanded
            )

            // Once expanded, use a gesture-local zero in both directions.
            // This remains stable while the safe-area inset catches up.
            return restingExpanded
                ? translatedOffset
                : (
                    translatedOffset < startOffset
                        ? min(nativeOffset, translatedOffset)
                        : max(nativeOffset, translatedOffset)
                )
        }

        private func resetInteraction() {
            startedAtTop = false
            acceptedVerticalDirection = false
            rejectedDirection = false
            didUpdateStoryRail = false
            startOffset = 0
            lastEffectiveOffset = 0
        }
    }
}
#endif

private struct ChatListSearchInputModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
        #else
        content
        #endif
    }
}

public struct ChatListRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let chat: ChatSummary

    public init(chat: ChatSummary) { self.chat = chat }

    public var body: some View {
        HStack(
            alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center,
            spacing: ChatListFigmaMetrics.rowSpacing
        ) {
            ChatListAvatar(chat: chat)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(ChatListPresentation.displayTitle(for: chat, locale: locale))
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(NexusColor.textPrimary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .contentTransition(.interpolate)
                    if chat.kind == .secret {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(NexusColor.success)
                            .transition(
                                reduceMotion
                                    ? .identity
                                    : .scale.combined(with: .opacity)
                            )
                            .accessibilityHidden(true)
                    }
                    if chat.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption2)
                            .foregroundStyle(NexusColor.textSecondary)
                            .transition(
                                reduceMotion
                                    ? .identity
                                    : .scale.combined(with: .opacity)
                            )
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 6)
                    if !dynamicTypeSize.isAccessibilitySize,
                       let date = chat.lastMessageAt
                    {
                        Text(timestamp(date))
                            .font(.system(size: 14, weight: .regular)
                                .monospacedDigit())
                            .foregroundStyle(NexusColor.textSecondary)
                            .contentTransition(.numericText())
                    }
                }
                HStack(spacing: 7) {
                    Text(chat.subtitle ?? fallbackSubtitle)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(NexusColor.textSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .contentTransition(.interpolate)
                    Spacer(minLength: 6)
                    Group {
                        if !dynamicTypeSize.isAccessibilitySize {
                            trailingBadges
                        }
                    }
                    .animation(
                        reduceMotion ? nil : NexusMotion.quick,
                        value: ChatListBadgeMotionState(chat: chat)
                    )
                }
                if dynamicTypeSize.isAccessibilitySize {
                    HStack(spacing: 7) {
                        if let date = chat.lastMessageAt {
                            Text(timestamp(date))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(NexusColor.textSecondary)
                                .contentTransition(.numericText())
                        }
                        Spacer(minLength: 4)
                        trailingBadges
                            .animation(
                                reduceMotion ? nil : NexusMotion.quick,
                                value: ChatListBadgeMotionState(chat: chat)
                            )
                    }
                }
            }
        }
        .frame(
            minHeight: dynamicTypeSize.isAccessibilitySize
                ? 94 : ChatListFigmaMetrics.rowHeight
        )
        .contentShape(Rectangle())
        .overlay(alignment: .bottomLeading) {
            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(height: 0.5)
                .padding(
                    .leading,
                    ChatListFigmaMetrics.contentLeadingInRow
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: ChatListRowMotionState(chat: chat)
        )
    }

    private func timestamp(_ date: Date) -> String {
        ChatListPresentation.timestamp(date, locale: locale)
    }

    @ViewBuilder
    private var trailingBadges: some View {
        if chat.isPinned {
            Image(systemName: "pin.fill")
                .font(.caption2)
                .foregroundStyle(NexusColor.textSecondary)
                .transition(
                    NexusMotion.popTransition(
                        reduceMotion: reduceMotion,
                        anchor: .trailing
                    )
                )
                .accessibilityHidden(true)
        }
        if chat.mentionCount > 0 {
            Text("@")
                .font(.caption2.bold())
                .foregroundStyle(NexusColor.unreadBadgeText)
                .frame(width: 18, height: 18)
                .background(NexusColor.unreadBadge, in: Circle())
                .transition(
                    NexusMotion.popTransition(
                        reduceMotion: reduceMotion,
                        anchor: .trailing
                    )
                )
                .accessibilityHidden(true)
        }
        if let badge = ChatListPresentation.unreadBadge(chat.unreadCount) {
            Text(badge)
                .font(.caption2.monospacedDigit().bold())
                .foregroundStyle(NexusColor.unreadBadgeText)
                .padding(.horizontal, 6)
                .frame(minWidth: 18, minHeight: 18)
                .background(
                    NexusColor.unreadBadge,
                    in: Capsule()
                )
                .contentTransition(.numericText())
                .transition(
                    NexusMotion.popTransition(
                        reduceMotion: reduceMotion,
                        anchor: .trailing
                    )
                )
                .accessibilityHidden(true)
        }
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "en" ? english : russian
    }

    private var fallbackSubtitle: String {
        switch chat.kind {
        case .saved: copy("Сохранённые сообщения", "Saved messages")
        case .secret: copy("Защищённый чат", "Protected chat")
        case .group: copy("Группа", "Group")
        case .channel: copy("Канал", "Channel")
        case .personal: chat.isOnline ? copy("В сети", "Online") : copy("Личный чат", "Personal chat")
        case .unknown: copy("Чат", "Chat")
        }
    }

    private var accessibilityValue: String {
        var values = [
            ChatListPresentation.kindName(chat.kind, locale: locale),
            ChatListPresentation.unreadCount(chat.unreadCount, locale: locale),
        ]
        if chat.mentionCount > 0 {
            values.append(copy("Упоминаний: \(chat.mentionCount)", "Mentions: \(chat.mentionCount)"))
        }
        if chat.isMuted { values.append(copy("Уведомления выключены", "Notifications muted")) }
        if chat.isPinned { values.append(copy("Закреплён", "Pinned")) }
        if chat.kind == .personal, chat.isOnline { values.append(copy("В сети", "Online")) }
        return values.joined(separator: ". ")
    }

    private var accessibilityLabel: String {
        var values = [
            ChatListPresentation.displayTitle(for: chat, locale: locale),
            chat.subtitle ?? fallbackSubtitle,
        ]
        if let date = chat.lastMessageAt { values.append(timestamp(date)) }
        return values.joined(separator: ". ")
    }
}

private struct ChatListRowMotionState: Equatable {
    let displayTitle: String
    let subtitle: String?
    let lastMessageAt: Date?
    let unreadCount: Int
    let mentionCount: Int
    let isPinned: Bool
    let isMuted: Bool
    let isOnline: Bool

    init(chat: ChatSummary) {
        displayTitle = ChatListPresentation.displayTitle(for: chat)
        subtitle = chat.subtitle
        lastMessageAt = chat.lastMessageAt
        unreadCount = chat.unreadCount
        mentionCount = chat.mentionCount
        isPinned = chat.isPinned
        isMuted = chat.isMuted
        isOnline = chat.isOnline
    }
}

private struct ChatListBadgeMotionState: Equatable {
    let unreadCount: Int
    let mentionCount: Int
    let isPinned: Bool
    let isMuted: Bool

    init(chat: ChatSummary) {
        unreadCount = chat.unreadCount
        mentionCount = chat.mentionCount
        isPinned = chat.isPinned
        isMuted = chat.isMuted
    }
}

private struct ChatListAvatar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: ChatSummary
    let size: CGFloat

    init(
        chat: ChatSummary,
        size: CGFloat = ChatListFigmaMetrics.avatarSize
    ) {
        self.chat = chat
        self.size = size
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let avatarURL = chat.avatarURL {
                    NexusRemoteImage(
                        url: avatarURL,
                        transaction: Transaction(
                            animation: reduceMotion ? nil : NexusMotion.quick
                        ),
                        targetSize: CGSize(width: size, height: size)
                    ) { phase in
                        if case let .success(image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            placeholder
                        }
                    }
                } else {
                    placeholder
                }
            }
            .frame(
                width: size,
                height: size
            )
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.primary.opacity(0.10), lineWidth: 0.5))

            if chat.kind == .personal, chat.isOnline {
                Circle()
                    .fill(NexusColor.success)
                    .frame(
                        width: onlineIndicatorSize,
                        height: onlineIndicatorSize
                    )
                    .overlay(Circle().stroke(
                        Color(
                            white: onlineIndicatorBorderWhiteLevel
                        ),
                        lineWidth: 2.5
                    ))
                    .transition(
                        reduceMotion
                            ? .identity
                            : .scale(scale: 0.72).combined(with: .opacity)
                    )
            }
        }
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: chat.isOnline
        )
        .accessibilityHidden(true)
    }

    private var onlineIndicatorSize: CGFloat {
        size >= ChatListFigmaMetrics.avatarSize ? 13 : 10
    }

    private var onlineIndicatorBorderWhiteLevel: Double {
        let palette = ChatListCanvasPalette.resolve(
            dark: colorScheme == .dark
        )
        return chat.isPinned
            ? palette.pinnedWhiteLevel : palette.canvasWhiteLevel
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: avatarColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            placeholderContent
        }
    }

    @ViewBuilder
    private var placeholderContent: some View {
        if ChatListPresentation.isSavedMessages(chat) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
        } else {
            switch chat.kind {
            case .channel:
                Image(systemName: "megaphone.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            case .secret:
                Image(systemName: "lock.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            default:
                Text(initials)
                    .font(.headline.bold())
                    .foregroundStyle(.white)
            }
        }
    }

    private var avatarColors: [Color] {
        if ChatListPresentation.isSavedMessages(chat) {
            return [NexusColor.electricBlue, NexusColor.cyan]
        }
        switch chat.kind {
        case .channel: return [NexusColor.violet, NexusColor.electricBlue]
        case .group: return [NexusColor.success, NexusColor.cyan]
        case .secret: return [NexusColor.success, Color.teal]
        default: return [NexusColor.electricBlue, NexusColor.violet]
        }
    }

    private var initials: String {
        let words = chat.title.split(whereSeparator: \.isWhitespace).prefix(2)
        let value = words.compactMap(\.first).map(String.init).joined()
        return value.isEmpty ? "N" : value.uppercased()
    }
}
