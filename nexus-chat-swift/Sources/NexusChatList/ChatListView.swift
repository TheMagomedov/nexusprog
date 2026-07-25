import NexusDesignSystem
import NexusDomain
import SwiftUI

public struct ChatListView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Bindable private var store: ChatListStore
    private let onOpenChat: (ChatSummary) -> Void
    private let onOpenGlobalSearchResult:
        (@MainActor (GlobalSearchSelection) async throws -> Void)?
    private let onOpenCommunities: (() -> Void)?
    private let onComposeNewMessage: (() -> Void)?
    private let onCreateStory: (() -> Void)?
    private let onDismissSearch: (() -> Void)?
    private let header: AnyView?
    private let allowsHiddenChats: Bool
    private let initiallyPresentsSearch: Bool
    @State private var openingSearchSelection: GlobalSearchSelection?
    @State private var selectionErrorMessage: String?
    @State private var pendingManagement: PendingChatManagement?
    @State private var isSearchPresented: Bool
    @State private var isStoryRailExpanded = false
    @State private var storyPullProgress: CGFloat = 0
    @State private var isEditingChats = false
    @State private var selectedChatIDs = Set<ChatID>()
    @State private var searchCategory = ChatListSearchCategory.chats
    @State private var localRecentHistory = ChatListLocalRecentHistory()
    @State private var showsClearRecentConfirmation = false
    @Namespace private var filterSelectionNamespace
    @Namespace private var searchCategorySelectionNamespace
    @FocusState private var isSearchFieldFocused: Bool

    public init(
        store: ChatListStore,
        header: AnyView? = nil,
        allowsHiddenChats: Bool = false,
        initiallyPresentsSearch: Bool = false,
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
        self.allowsHiddenChats = allowsHiddenChats
        self.initiallyPresentsSearch = initiallyPresentsSearch
        _isSearchPresented = State(initialValue: initiallyPresentsSearch)
        self.onOpenGlobalSearchResult = onOpenGlobalSearchResult
        self.onOpenCommunities = onOpenCommunities
        self.onComposeNewMessage = onComposeNewMessage
        self.onCreateStory = onCreateStory
        self.onDismissSearch = onDismissSearch
        self.onOpenChat = onOpenChat
    }

    public var body: some View {
        ZStack {
            chatListBackground.ignoresSafeArea()
            List {
                if !isSearchPresented, shouldShowAuxiliarySection {
                    if store.isShowingCachedFallback {
                        connectionNotice
                    }
                    if let message = store.lastErrorMessage,
                       ChatListPresentation.showsStandaloneLoadError(
                           phase: store.phase,
                           hasError: true,
                           isShowingCachedFallback:
                               store.isShowingCachedFallback
                       )
                    {
                        inlineError(message)
                    }
                    if let manager = store.managementStore,
                       let message = manager.operationMessage
                    {
                        managementNotice(
                            message,
                            icon: "checkmark.circle.fill",
                            tint: NexusColor.success
                        )
                    }
                    if let manager = store.managementStore,
                       let message = manager.operationErrorMessage
                    {
                        managementNotice(
                            message,
                            icon: "exclamationmark.triangle.fill",
                            tint: NexusColor.warning
                        )
                    }
                }

                if isSearchPresented {
                    searchSurfaceContent
                } else {
                    content
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .modifier(ChatListSectionSpacingModifier())
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .modifier(ChatListStoryPullModifier(
                enabled: header != nil
                    && store.scope == .inbox
                    && !isSearchPresented
                    && !isEditingChats,
                offsetChanged: updateStoryRail,
                scrollingSettled: settleStoryRail
            ))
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
        .refreshable {
            store.refresh()
            await store.waitForCurrentLoad()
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
        .modifier(ChatManagementConfirmationModifier(
            pending: $pendingManagement,
            confirm: { value in
                store.managementStore?.apply(value.action, to: value.chat)
            }
        ))
        .alert(
            "Очистить историю поиска?",
            isPresented: $showsClearRecentConfirmation
        ) {
            Button("Отмена", role: .cancel) {}
                .accessibilityLabel("Отменить очистку недавних")
                .accessibilityIdentifier("chat-list-search-clear-cancel")
            Button("Очистить", role: .destructive) {
                withAnimation(
                    NexusLiquidMotion.morph(reduceMotion: reduceMotion)
                ) {
                    // This is intentionally local-only. The verified Nexus
                    // search contract has no delete-history operation.
                    localRecentHistory.clear()
                }
            }
            .accessibilityLabel("Подтвердить очистку недавних")
            .accessibilityIdentifier("chat-list-search-clear-confirm")
        }
        .onChange(of: store.managementStore?.lastCompletion) { _, value in
            guard value != nil else { return }
            store.refresh()
        }
        .onChange(of: displayedChats.map(\.chatID)) { _, visibleIDs in
            selectedChatIDs.formIntersection(Set(visibleIDs))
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
            guard isPresented else { return }
            Task { @MainActor in
                await Task.yield()
                isSearchFieldFocused = true
            }
        }
    }

    /// Figma `6041:3106` is 52 pt high. Enabling its folders property adds a
    /// 51 pt rail; `6041:4664` inserts the 101 pt expanded-story slot between
    /// those two regions. Keeping all three in one safe-area inset prevents
    /// List from adding section spacing or independently scrolling the slots.
    private var topChrome: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 10) {
                    leadingHeaderControl
                    Spacer(minLength: 12)
                    trailingHeaderControls
                }

                HStack(spacing: 4) {
                    if shouldRenderCompactStories, let header {
                        header
                            .environment(
                                \.nexusTopChromeSlotPresentation,
                                .compact
                            )
                            .frame(
                                width: ChatListFigmaMetrics.compactStoriesWidth,
                                height: ChatListFigmaMetrics.compactStoriesHeight
                            )
                            .clipped()
                            .opacity(1 - storyVisualExpansionProgress)
                            .scaleEffect(
                                1 - (storyVisualExpansionProgress * 0.12),
                                anchor: .center
                            )
                            .allowsHitTesting(
                                storyVisualExpansionProgress < 0.5
                            )
                    }
                    Text(isEditingChats && !selectedChatIDs.isEmpty
                        ? "Выбрано \(selectedChatIDs.count)"
                        : store.scope.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(NexusColor.textPrimary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .animation(
                            reduceMotion ? nil : NexusMotion.quick,
                            value: selectedChatIDs.count
                        )
                        .allowsHitTesting(false)
                        .accessibilityAddTraits(.isHeader)
                }
                .accessibilityElement(children: .contain)
            }
            .frame(height: ChatListFigmaMetrics.titleBarHeight)
            .padding(.horizontal, ChatListFigmaMetrics.horizontalInset)

            if shouldRenderExpandedStories, let header {
                header
                    .environment(
                        \.nexusTopChromeSlotPresentation,
                        .expanded
                    )
                    .frame(
                        height: ChatListFigmaMetrics.expandedStoriesHeight
                            * storyVisualExpansionProgress,
                        alignment: .top
                    )
                    .clipped()
                    .opacity(storyVisualExpansionProgress)
                    .scaleEffect(
                        x: 0.92 + (storyVisualExpansionProgress * 0.08),
                        y: 0.92 + (storyVisualExpansionProgress * 0.08),
                        anchor: .top
                    )
                    .allowsHitTesting(storyVisualExpansionProgress > 0.92)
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
            topChromeBackground.opacity(reduceTransparency ? 1 : 0.97)
        }
        .overlay(alignment: .bottom) {
            Divider().opacity(0.28)
        }
    }

    @ViewBuilder
    private var leadingHeaderControl: some View {
        if isEditingChats {
            compactTextButton(ChatListControlCopy.done, action: endEditing)
                .accessibilityValue(
                    "Выбрано чатов: \(selectedChatIDs.count)"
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
            .foregroundStyle(NexusColor.electricBlue)
            .accessibilityLabel("Вернуться к чатам")
            .transition(compactControlTransition)
        } else if !unsuppressedChats.isEmpty {
            compactTextButton("Изм.", action: beginEditing)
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
        .foregroundStyle(NexusColor.electricBlue)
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
            NexusLiquidContainer(spacing: 8) {
                NexusLiquidCapsule(isInteractive: true) {
                    HStack(spacing: ChatListFigmaMetrics.headerActionClusterSpacing) {
                        Button {
                            performHeaderAction(.createStory)
                        } label: {
                            Image(systemName: "plus.circle.dashed")
                                .font(.system(size: 21, weight: .medium))
                                .frame(
                                    width: ChatListFigmaMetrics.headerControlTouchTarget,
                                    height: ChatListFigmaMetrics.headerControlTouchTarget
                                )
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .frame(
                            width: ChatListFigmaMetrics.headerControlTouchTarget,
                            height: ChatListFigmaMetrics.headerControlTouchTarget
                        )
                        .contentShape(Circle())
                        .foregroundStyle(NexusColor.electricBlue)
                        .disabled(onCreateStory == nil)
                        .accessibilityLabel("Новый статус")
                        .accessibilityHint("Открывает создание новой истории")

                        Button {
                            performHeaderAction(.composeMessage)
                        } label: {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 21, weight: .medium))
                                .frame(
                                    width: ChatListFigmaMetrics.headerControlTouchTarget,
                                    height: ChatListFigmaMetrics.headerControlTouchTarget
                                )
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .frame(
                            width: ChatListFigmaMetrics.headerControlTouchTarget,
                            height: ChatListFigmaMetrics.headerControlTouchTarget
                        )
                        .contentShape(Rectangle())
                        .foregroundStyle(NexusColor.electricBlue)
                        .disabled(onComposeNewMessage == nil)
                        .accessibilityLabel("Написать сообщение")
                        .accessibilityHint(
                            "Открывает контакты и действия создания"
                        )
                    }
                    .frame(
                        width: ChatListFigmaMetrics.headerActionClusterWidth,
                        height: ChatListFigmaMetrics.headerControlTouchTarget
                    )
                }
            }
            .transition(compactControlTransition)
        }
    }

    private var archiveSectionsMenu: some View {
        Menu {
            Button(action: presentSearch) {
                Label("Поиск в архиве", systemImage: "magnifyingglass")
            }

            if allowsHiddenChats, let manager = store.managementStore {
                NavigationLink {
                    HiddenChatsView(store: manager, onOpenChat: onOpenChat)
                } label: {
                    Label("Скрытые чаты", systemImage: "eye.slash")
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
        .foregroundStyle(NexusColor.electricBlue)
        .accessibilityLabel("Действия архива")
    }

    private var compactControlTransition: AnyTransition {
        guard !reduceMotion else { return .identity }
        return .scale(scale: 0.88).combined(with: .opacity)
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
        guard header != nil, !isSearchPresented else { return }
        if isStoryRailExpanded {
            if ChatListStoryRailPolicy.shouldCollapse(for: offset) {
                withAnimation(reduceMotion ? nil : NexusLiquidMotion.morph(
                    reduceMotion: false
                )) {
                    isStoryRailExpanded = false
                    storyPullProgress = 0
                }
            }
            return
        }
        storyPullProgress = ChatListStoryRailPolicy.expansionProgress(
            for: offset
        )
    }

    private func settleStoryRail() {
        guard header != nil, !isSearchPresented else { return }
        let shouldExpand = ChatListStoryRailPolicy.shouldExpand(
            progress: storyPullProgress
        )
        withAnimation(NexusLiquidMotion.morph(reduceMotion: reduceMotion)) {
            isStoryRailExpanded = shouldExpand || isStoryRailExpanded
            storyPullProgress = isStoryRailExpanded ? 1 : 0
        }
    }

    private var storyExpansionProgress: CGFloat {
        isStoryRailExpanded ? 1 : storyPullProgress
    }

    /// Keep the pull threshold available with Reduce Motion while avoiding a
    /// continuously interpolated scale/opacity effect under the user's finger.
    private var storyVisualExpansionProgress: CGFloat {
        reduceMotion ? (isStoryRailExpanded ? 1 : 0) : storyExpansionProgress
    }

    private var shouldRenderExpandedStories: Bool {
        header != nil
            && storyVisualExpansionProgress > 0.001
            && store.scope == .inbox
            && !isSearchPresented
            && store.searchQuery.isEmpty
    }

    private var shouldRenderCompactStories: Bool {
        header != nil
            && !isSearchPresented
            && store.searchQuery.isEmpty
            && storyVisualExpansionProgress < 0.999
    }

    private var shouldShowFilters: Bool {
        store.scope == .inbox
            && !isSearchPresented
            && store.searchQuery.isEmpty
    }

    private var shouldShowAuxiliarySection: Bool {
        store.isShowingCachedFallback
            || ChatListPresentation.showsStandaloneLoadError(
                phase: store.phase,
                hasError: store.lastErrorMessage != nil,
                isShowingCachedFallback: store.isShowingCachedFallback
            )
            || store.managementStore?.operationMessage != nil
            || store.managementStore?.operationErrorMessage != nil
    }

    private var bulkActionBar: some View {
        NexusLiquidContainer(spacing: 8) {
            HStack(spacing: 8) {
                bulkActionButton(
                    title: ChatListControlCopy.bulkRead,
                    isEnabled: selectedChats.contains { $0.unreadCount > 0 }
                ) {
                    markSelectedChatsRead()
                }
                bulkActionButton(
                    title: store.scope == .archive
                        ? "Вернуть" : ChatListControlCopy.bulkArchive,
                    isEnabled: canApplyBulk(.archive)
                ) {
                    applyBulk(.archive)
                }
                bulkActionButton(
                    title: ChatListControlCopy.bulkDelete,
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
                            Text(filter.compactTitle)
                                .lineLimit(1)
                                .minimumScaleFactor(0.74)
                            if filter == .unread,
                               let badge = ChatListPresentation.unreadBadge(
                                   chatCount(for: .unread)
                               )
                            {
                                Text(badge)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .frame(minWidth: 15, minHeight: 15)
                                    .background(
                                        NexusColor.electricBlue,
                                        in: Capsule()
                                    )
                                    .contentTransition(.numericText())
                                    .transition(
                                        reduceMotion
                                            ? .identity
                                            : .scale(scale: 0.82)
                                                .combined(with: .opacity)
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
                    .accessibilityLabel(filter.title)
                    .accessibilityValue(ChatListPresentation.chatCount(
                        chatCount(for: filter)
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
                    .frame(height: ChatListFigmaMetrics.searchFavoritesHeight)
                    .clipped()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(chatListBackground)
                    .listRowSeparator(.hidden)
                    .accessibilityLabel("Избранные истории")
            }

            HStack {
                Text("НЕДАВНИЕ")
                Spacer(minLength: 8)
                Button("Очистить") {
                    showsClearRecentConfirmation = true
                }
                .disabled(recentSearchChats.isEmpty)
                .accessibilityLabel("Очистить недавние")
                .accessibilityHint("Показывает подтверждение очистки локальной истории")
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

            ForEach(recentSearchChats) { chat in
                Button {
                    recordLocalRecentSelection(chat)
                    onOpenChat(chat)
                } label: {
                    ChatListSearchRecentRow(chat: chat)
                }
                .buttonStyle(ChatListRowPressStyle())
                .modifier(ChatListScrollTransitionModifier())
                .transition(chatRowTransition)
                .listRowInsets(EdgeInsets())
                .listRowBackground(chatListBackground)
                .listRowSeparator(.hidden)
                .accessibilityHint("Открывает недавний чат")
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
                            TextField("Поиск", text: $store.searchQuery)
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
                                .accessibilityLabel("Очистить поиск")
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
                    .accessibilityLabel("Закрыть поиск")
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
                            Text(category.title)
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

    private var connectionNotice: some View {
        HStack(spacing: 9) {
            Image(systemName: "wifi.exclamationmark")
                .foregroundStyle(NexusColor.warning)
                .accessibilityHidden(true)
            Text("Не удалось обновить — показаны сохранённые чаты")
                .font(.caption.weight(.medium))
                .foregroundStyle(NexusColor.textSecondary)
                .lineLimit(2)
                .accessibilityLabel(
                    "Не удалось обновить список. Показаны сохранённые чаты"
                )
            Spacer(minLength: 4)
            Button("Повторить") { store.refresh() }
                .font(.caption.weight(.semibold))
                .foregroundStyle(NexusColor.electricBlue)
                .accessibilityHint("Повторно загружает список чатов с сервера")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(secondarySurfaceColor, in: RoundedRectangle(
                cornerRadius: NexusRadius.compact,
                style: .continuous
        ))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(
            top: 4, leading: 10, bottom: 4, trailing: 10
        ))
        .accessibilityElement(children: .contain)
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
                title: "Загружаем чаты",
                detail: "Восстанавливаем переписки и синхронизируем сервер",
                progress: true
            )
        } else if store.phase == .failed, !shouldShowArchiveEntry {
            errorState(store.lastErrorMessage ?? "Не удалось загрузить чаты")
        } else if unsuppressedChats.isEmpty, !shouldShowArchiveEntry {
            status(
                icon: store.scope == .archive ? "archivebox" : "bubble.left",
                title: store.scope == .archive ? "Архив пуст" : "Пока нет чатов",
                detail: store.scope == .archive
                    ? "Архивированные переписки появятся здесь"
                    : "Найдите контакт, группу или канал"
            )
        } else if displayedChats.isEmpty, !shouldShowArchiveEntry {
            status(
                icon: "magnifyingglass",
                title: "Ничего не найдено",
                detail: "Измените запрос или фильтр"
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
                    Text("Архив")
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
                        .foregroundStyle(NexusColor.textPrimary)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 28, minHeight: 24)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                        .contentTransition(.numericText())
                        .transition(
                            reduceMotion
                                ? .identity
                                : .scale(scale: 0.82).combined(with: .opacity)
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
        .accessibilityLabel("Архив. \(archiveSubtitle)")
        .accessibilityHint("Открывает архивированные чаты")
    }

    @ViewBuilder
    private var globalSearchContent: some View {
        if let message = selectionErrorMessage {
            searchNotice(
                message,
                icon: "exclamationmark.triangle.fill",
                retry: nil
            )
        }
        if let message = store.globalSearchErrorMessage {
            searchNotice(
                message,
                icon: store.isShowingCachedSearchFallback
                    ? "clock.arrow.circlepath" : "wifi.slash",
                retry: store.retryGlobalSearch
            )
        }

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
                searchSectionHeader("Чаты и сообщества")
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
                            ? "Пользователь"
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
                searchSectionHeader("Контакты")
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
                            ? "Сообщение в чате" : result.preview,
                        icon: "message"
                    )
                }
                .modifier(ChatListCollectionMotionModifier(
                    value: store.globalSearchResults.messages.map(\.id),
                    rowCount: store.globalSearchResults.messages.count
                ))
            } header: {
                searchSectionHeader("Сообщения")
            }
        }

        if store.isGlobalSearchLoading {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Ищем сообщения, сообщества и людей…")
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
                title: "Ничего не найдено",
                detail: "Проверьте запрос или попробуйте другое имя"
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
            .modifier(ChatListScrollTransitionModifier())
            .transition(chatRowTransition)
            .listRowBackground(chatListBackground)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            .accessibilityHint("Открывает найденный чат")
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
        ForEach(chats) { chat in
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
            .modifier(ChatListScrollTransitionModifier())
            .transition(chatRowTransition)
            // Stories can legitimately share a person's visible title with a
            // chat row. Keep the row's automation identity tied to the stable
            // server chat ID so accessibility/UI tests never tap a story by
            // accident after the compact stories rail morphs into the title.
            .accessibilityIdentifier("chat-row-\(chat.chatID.rawValue)")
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
                        ? "Снять выбор" : "Выбрать чат")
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
            .listRowBackground(
                chat.isPinned ? pinnedSurfaceColor : chatListBackground
            )
            .listRowSeparator(.hidden)
            .listRowInsets(ChatListFigmaMetrics.rowInsets)
            .accessibilityHint(
                isEditingChats
                    ? "Добавляет или убирает чат из выбранных"
                    : "Открывает чат"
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

    private func selectionIndicator(_ selected: Bool) -> some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(
                selected ? NexusColor.electricBlue : NexusColor.textSecondary
            )
            .frame(width: 28)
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
        .accessibilityHint("Открывает найденный результат")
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
                    if let localized = error as? LocalizedError,
                       let description = localized.errorDescription,
                       !description.isEmpty
                    {
                        selectionErrorMessage = description
                    } else {
                        selectionErrorMessage =
                            "Не удалось открыть результат. Обновите поиск."
                    }
                }
            }
        }
    }

    private func searchNotice(
        _ message: String,
        icon: String,
        retry: (() -> Void)?
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(NexusColor.warning)
            Text(message)
                .font(.caption)
                .foregroundStyle(NexusColor.textSecondary)
                .lineLimit(3)
            Spacer(minLength: 0)
            if let retry {
                Button("Повторить", action: retry)
                    .font(.caption.weight(.semibold))
            }
        }
        .padding(10)
        .background(secondarySurfaceColor, in: RoundedRectangle(
            cornerRadius: NexusRadius.compact,
            style: .continuous
        ))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .transition(
            reduceMotion
                ? .identity
                : .move(edge: .top).combined(with: .opacity)
        )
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
            .map(ChatListPresentation.displayTitle)
        return names.isEmpty
            ? "Архивированные чаты"
            : names.joined(separator: ", ")
    }

    private var archiveMessagePreview: String {
        let previews = visibleArchivedPreview
            .prefix(3)
            .compactMap(\.subtitle)
            .filter { !$0.isEmpty }
        return previews.isEmpty
            ? "Архивированные переписки"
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
        let kind = ChatListPresentation.kindName(result.kind)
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

    private func managementNotice(
        _ message: String,
        icon: String,
        tint: Color
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(NexusColor.textSecondary)
                .lineLimit(3)
            Spacer(minLength: 0)
            Button {
                store.managementStore?.clearNotices()
            } label: {
                Image(systemName: "xmark")
            }
            .accessibilityLabel("Закрыть уведомление")
        }
        .padding(10)
        .background(secondarySurfaceColor, in: RoundedRectangle(
            cornerRadius: NexusRadius.compact,
            style: .continuous
        ))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(
            top: 4, leading: 10, bottom: 4, trailing: 10
        ))
        .accessibilityElement(children: .contain)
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
                Label("Обновляем…", systemImage: "clock")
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

    private func inlineError(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(NexusColor.warning)
            Text(message)
                .font(.caption)
                .foregroundStyle(NexusColor.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button("Повторить") { store.refresh() }
                .font(.caption.weight(.semibold))
        }
        .padding(10)
        .background(secondarySurfaceColor, in: RoundedRectangle(
            cornerRadius: NexusRadius.compact,
            style: .continuous
        ))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(
            top: 4, leading: 10, bottom: 4, trailing: 10
        ))
        .accessibilityElement(children: .contain)
    }

    private var secondarySurfaceColor: Color {
        guard reduceTransparency else { return Color.primary.opacity(0.075) }
        return Color(
            white: ChatListCanvasPalette.resolve(
                dark: colorScheme == .dark
            ).pinnedWhiteLevel
        )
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
        progress: Bool = false
    ) -> some View {
        VStack(spacing: 12) {
            if progress {
                ProgressView().controlSize(.large).tint(NexusColor.electricBlue)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(NexusColor.electricBlue)
            }
            Text(title).font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(NexusColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 52)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 34))
                .foregroundStyle(NexusColor.warning)
            Text("Не удалось загрузить чаты").font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(NexusColor.textSecondary)
                .multilineTextAlignment(.center)
            Button("Повторить") { store.refresh() }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

/// Compact 52 pt row used by the dedicated search destination in Figma
/// `6929:29043`. It intentionally consumes the same server-backed `ChatSummary`
/// as the main list instead of introducing visual-only contact fixtures.
private struct ChatListSearchRecentRow: View {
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
                Text(ChatListPresentation.displayTitle(for: chat))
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
            "\(ChatListPresentation.displayTitle(for: chat)). \(subtitle)"
        )
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: ChatListRowMotionState(chat: chat)
        )
    }

    private var subtitle: String {
        if let subtitle = chat.subtitle, !subtitle.isEmpty { return subtitle }
        if chat.kind == .personal, chat.isOnline { return "в сети" }
        return ChatListPresentation.kindName(chat.kind)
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
                ProgressView().controlSize(.small)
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
                )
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
    static let foldersRegionHeight: CGFloat = 51
    static let folderRailHeight: CGFloat = 41
    static let folderItemHeight: CGFloat = 35
    static let horizontalInset: CGFloat = 16
    static let compactStoriesWidth: CGFloat = 60
    static let compactStoriesHeight: CGFloat = 32
    static let editToolbarHeight: CGFloat = 74
    static let headerControlTouchTarget: CGFloat = 44
    static let headerActionClusterSpacing: CGFloat = 4
    static let headerActionClusterWidth: CGFloat =
        (headerControlTouchTarget * 2) + headerActionClusterSpacing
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

/// Collection diff animation is deliberately capped. A server refresh with
/// hundreds of rows must remain a native, non-animated List update.
enum ChatListMotionPolicy {
    static let maximumAnimatedRowCount = 80

    static func allowsCollectionAnimation(
        previousRowCount: Int,
        currentRowCount: Int
    ) -> Bool {
        (0...maximumAnimatedRowCount).contains(previousRowCount)
            && (0...maximumAnimatedRowCount).contains(currentRowCount)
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
        if hidden {
            content.toolbar(.hidden, for: .tabBar)
        } else {
            content
        }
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

/// Uses native scroll geometry on iOS 18+ so pull distance remains tied to the
/// actual scroll container and never relies on an invisible hit-testing
/// overlay. Older supported systems use a simultaneous drag recognizer so the
/// List keeps ownership of scrolling, row taps and native swipe actions.
private struct ChatListStoryPullModifier: ViewModifier {
    let enabled: Bool
    let offsetChanged: (CGFloat) -> Void
    let scrollingSettled: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            content
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { _, offset in
                    guard enabled else { return }
                    offsetChanged(offset)
                }
                .onScrollPhaseChange { _, phase in
                    guard enabled, phase == .idle else { return }
                    scrollingSettled()
                }
        } else {
            content
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12, coordinateSpace: .local)
                        .onChanged { value in
                            guard enabled else { return }
                            offsetChanged(-value.translation.height)
                        }
                        .onEnded { _ in
                            guard enabled else { return }
                            scrollingSettled()
                        }
                )
        }
        #else
        content
        #endif
    }
}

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
                    Text(ChatListPresentation.displayTitle(for: chat))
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
                    if !dynamicTypeSize.isAccessibilitySize { trailingBadges }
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
        ChatListPresentation.timestamp(date)
    }

    @ViewBuilder
    private var trailingBadges: some View {
        if chat.isPinned {
            Image(systemName: "pin.fill")
                .font(.caption2)
                .foregroundStyle(NexusColor.textSecondary)
                .transition(
                    reduceMotion
                        ? .identity
                        : .scale(scale: 0.8).combined(with: .opacity)
                )
                .accessibilityHidden(true)
        }
        if chat.mentionCount > 0 {
            Text("@")
                .font(.caption2.bold())
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(NexusColor.violet, in: Circle())
                .transition(
                    reduceMotion
                        ? .identity
                        : .scale(scale: 0.8).combined(with: .opacity)
                )
                .accessibilityHidden(true)
        }
        if let badge = ChatListPresentation.unreadBadge(chat.unreadCount) {
            Text(badge)
                .font(.caption2.monospacedDigit().bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .frame(minWidth: 18, minHeight: 18)
                .background(
                    chat.isMuted ? Color.gray : NexusColor.electricBlue,
                    in: Capsule()
                )
                .contentTransition(.numericText())
                .transition(
                    reduceMotion
                        ? .identity
                        : .scale(scale: 0.8).combined(with: .opacity)
                )
                .accessibilityHidden(true)
        }
    }

    private var fallbackSubtitle: String {
        switch chat.kind {
        case .saved: "Сохранённые сообщения"
        case .secret: "Защищённый чат"
        case .group: "Группа"
        case .channel: "Канал"
        case .personal: chat.isOnline ? "В сети" : "Личный чат"
        case .unknown: "Чат"
        }
    }

    private var accessibilityValue: String {
        var values = [
            ChatListPresentation.kindName(chat.kind),
            ChatListPresentation.unreadCount(chat.unreadCount),
        ]
        if chat.mentionCount > 0 {
            values.append("Упоминаний: \(chat.mentionCount)")
        }
        if chat.isMuted { values.append("Уведомления выключены") }
        if chat.isPinned { values.append("Закреплён") }
        if chat.kind == .personal, chat.isOnline { values.append("В сети") }
        return values.joined(separator: ". ")
    }

    private var accessibilityLabel: String {
        var values = [
            ChatListPresentation.displayTitle(for: chat),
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
                        )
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
