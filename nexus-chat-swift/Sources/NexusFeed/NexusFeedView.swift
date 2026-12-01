import NexusDesignSystem
import SwiftUI

private enum FeedReduceMotionOverrideKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    /// Supplements the system preference when Feed is embedded in a native host.
    var nexusFeedReduceMotionOverride: Bool {
        get { self[FeedReduceMotionOverrideKey.self] }
        set { self[FeedReduceMotionOverrideKey.self] = newValue }
    }
}

@propertyWrapper
struct FeedReduceMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.nexusFeedReduceMotionOverride) private var hostReduceMotion

    init() {}

    var wrappedValue: Bool { systemReduceMotion || hostReduceMotion }
}

private enum FeedForwardActionKey: EnvironmentKey {
    static let defaultValue: (@MainActor (FeedForwardPayload) -> Void)? = nil
}

extension EnvironmentValues {
    var nexusFeedForward: (@MainActor (FeedForwardPayload) -> Void)? {
        get { self[FeedForwardActionKey.self] }
        set { self[FeedForwardActionKey.self] = newValue }
    }
}

public struct NexusFeedView: View {
    @FeedReduceMotion private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Bindable private var store: NexusFeedStore
    private let onCloseSearch: (() -> Void)?
    private let onOpenSearch: (() -> Void)?
    private let showsHeaderSearch: Bool
    private let onShare: @MainActor (String) -> Void
    private let onForward: (@MainActor (FeedForwardPayload) -> Void)?
    @State private var sheet: FeedSheetRoute?
    @State private var pendingForward: FeedForwardPayload.Source?
    @State private var showsLocalSearch = false

    public init(store: NexusFeedStore, onCloseSearch: (() -> Void)? = nil,
                onOpenSearch: (() -> Void)? = nil,
                showsHeaderSearch: Bool = true,
                onShare: @escaping @MainActor (String) -> Void = { _ in },
                onForward: (@MainActor (FeedForwardPayload) -> Void)? = nil) {
        self.store = store
        self.onCloseSearch = onCloseSearch
        self.onOpenSearch = onOpenSearch
        self.showsHeaderSearch = showsHeaderSearch
        self.onShare = onShare
        self.onForward = onForward
    }

    public var body: some View {
        ZStack {
            canvasColor.ignoresSafeArea()
            if store.storageMode == .unavailable || store.isRevoked {
                ContentUnavailableView(FeedInterfaceCopy.text("Лента пока недоступна", locale: locale), systemImage: "text.bubble",
                                       description: Text(FeedInterfaceCopy.text("Попробуйте открыть её позже.", locale: locale)))
                    .accessibilityIdentifier("feed-unavailable")
            } else {
                feedContent
            }
        }
        .task { store.start() }
        .sheet(isPresented: $showsLocalSearch, onDismiss: {
            finishPendingForward()
        }) {
            NavigationStack {
                NexusFeedView(store: store.searchProjection(), onCloseSearch: { showsLocalSearch = false }, onShare: onShare, onForward: forwardFromSearch)
            }
        }
        .sheet(item: $sheet, onDismiss: {
            finishPendingForward()
        }) { route in
            FeedSheetView(route: route, store: store, onShare: onShare)
        }
        .environment(\.nexusFeedForward, forwardFromFeed)
    }

    private var forwardFromSearch: (@MainActor (FeedForwardPayload) -> Void)? {
        { payload in
            pendingForward = payload.source
            showsLocalSearch = false
        }
    }

    private var forwardFromFeed: (@MainActor (FeedForwardPayload) -> Void)? {
        { payload in
            if sheet != nil || showsLocalSearch {
                pendingForward = payload.source
                sheet = nil
                showsLocalSearch = false
            } else { deliverForward(payload.source) }
        }
    }

    private func finishPendingForward() {
        guard let source = pendingForward else { return }
        pendingForward = nil
        deliverForward(source)
    }

    private func deliverForward(_ source: FeedForwardPayload.Source) {
        guard let content = store.forwardContent(for: source, locale: locale) else { return }
        if store.storageMode == .serverReadOnly {
            sheet = .forward(source)
            return
        }
        if let onForward { onForward(content.payload) }
        else { onShare(content.excerpt) }
    }

    private var feedContent: some View {
            Group {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if onCloseSearch == nil { introduction.id("feed-top") }
                        else { Color.clear.frame(height: 0).id("feed-top") }
                        if let error = store.errorMessage {
                            NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical,
                                              accessibilityIdentifier: "feed-error",
                                              actionTitle: FeedInterfaceCopy.text("Повторить", locale: locale), action: { Task { await store.refresh() } },
                                              dismissAccessibilityLabel: FeedInterfaceCopy.text("Закрыть сообщение", locale: locale), dismiss: { store.dismissMessages() })
                        }
                        if let notice = store.noticeMessage {
                            NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(notice, locale: locale), tone: .information,
                                              accessibilityIdentifier: "feed-notice",
                                              dismissAccessibilityLabel: FeedInterfaceCopy.text("Закрыть сообщение", locale: locale), dismiss: { store.dismissMessages() })
                        }
                        if onCloseSearch != nil && store.category == nil && store.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            searchDiscovery
                        } else if store.isLoading && store.posts.isEmpty {
                            ProgressView(FeedInterfaceCopy.text("Собираем ленту…", locale: locale)).padding(40)
                        } else if store.posts.isEmpty {
                            FeedEmptyView(
                                title: store.mode == .subscriptions ? FeedInterfaceCopy.text("Здесь будут ваши авторы", locale: locale) : FeedInterfaceCopy.text("Пока ничего не найдено", locale: locale),
                                message: store.mode == .subscriptions && store.storageMode == .local
                                    ? FeedInterfaceCopy.text("Подпишитесь на автора или сообщество в ленте «Для вас» — их публикации появятся здесь.", locale: locale)
                                    : FeedInterfaceCopy.text("Попробуйте другую тему или поисковый запрос.", locale: locale),
                                symbol: "text.bubble", actionTitle: FeedInterfaceCopy.text("Показать всё", locale: locale)
                            ) {
                                store.setMode(.forYou)
                                store.setCategory(nil)
                                store.setSearch("")
                            }
                            .accessibilityIdentifier("feed-empty")
                        } else {
                            ForEach(store.posts) { post in
                                FeedPostCardView(store: store, post: post, isTimeline: true,
                                                 open: {
                                                     if onCloseSearch != nil && store.storageMode == .local { Task { await store.rememberSearch(store.searchText) } }
                                                     sheet = .post(post.id)
                                                 },
                                                 author: { sheet = .author(post) },
                                                 share: onShare,
                                                 report: { sheet = .report(post) },
                                                 collect: { sheet = .collect(post) },
                                                 edit: { sheet = .edit(post) })
                                    .id(post.id)
                                    .onAppear {
                                        if post.id == store.posts.last?.id {
                                            Task { await store.loadMore() }
                                        }
                                    }
                            }
                        }
                        if store.windowLimitReached, !store.hasMore {
                            Text(copy("Достигнут предел этой выборки.", "This browsing window has reached its limit.")).font(.footnote).foregroundStyle(.secondary)
                        }
                        if store.isLoadingMore { ProgressView().padding(16) }
                    }
                    .scrollTargetLayout()
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .accessibilityIdentifier("feed-scroll")
                .scrollPosition(id: $store.scrollAnchorID, anchor: .top)
                .scrollDismissesKeyboard(.interactively)
                .scrollClipDisabled()
                .refreshable {
                    if onCloseSearch != nil { await store.refresh() }
                    else { await store.checkForUpdates() }
                }
                .modifier(FeedTimelineChrome(top: scrollHeader, bottom: scrollFooter))
                .onReceive(NotificationCenter.default.publisher(for: Notification.Name("NexusFeedScrollToTop"))) { _ in
                    guard onCloseSearch == nil, sheet == nil, !showsLocalSearch else { return }
                    // Restoration and explicit navigation share the same scroll
                    // binding, so an old anchor cannot compete with the request.
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { store.scrollAnchorID = "feed-top" }
                }
            }
    }

    @ViewBuilder
    private var scrollHeader: some View {
        if let onCloseSearch {
            NexusScopedSearchHeader(title: copy("Поиск в ленте", "Search Feed"),
                prompt: copy("Авторы, публикации, темы", "Authors, posts, topics"),
                query: Binding(get: { store.searchText }, set: { store.setSearch($0) }),
                identifier: "feed-scoped-search", close: onCloseSearch)
                .onSubmit { Task { await store.rememberSearch(store.searchText) } }
        } else {
            header
        }
    }

    @ViewBuilder
    private var scrollFooter: some View {
        if onCloseSearch == nil {
            floatingActions {
                Task {
                    await store.applyNewPosts()
                    withAnimation(NexusMotion.resolved(.standard, reduceMotion: reduceMotion)) {
                        store.scrollAnchorID = "feed-top"
                    }
                }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                settingsMenu
                Text(copy("Лента", "Feed"))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                headerButton(title: copy("Сохранённое", "Saved"), symbol: "bookmark",
                             identifier: "feed-library") { sheet = .library }
            }
            HStack(spacing: 8) {
                // Standalone hosts retain their search entry point. A native
                // tab host can provide contextual search in its bottom bar.
                if showsHeaderSearch && !dynamicTypeSize.isAccessibilitySize {
                    Color.clear.frame(width: 44, height: 1).accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                FeedGlassModePicker(selection: Binding(get: { store.mode }, set: { store.setMode($0) }))
                    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 320)
                    .gesture(DragGesture(minimumDistance: 24).onEnded { gesture in
                        guard abs(gesture.translation.width) > 35,
                              abs(gesture.translation.width) > abs(gesture.translation.height) * 1.5 else { return }
                        store.setMode(gesture.translation.width < 0 ? .subscriptions : .forYou)
                    })
                    .accessibilityAdjustableAction { direction in
                        store.setMode(direction == .increment ? .subscriptions : .forYou)
                    }
                Spacer(minLength: 0)
                if showsHeaderSearch {
                    headerButton(title: copy("Поиск по ленте", "Search Feed"), symbol: "magnifyingglass",
                                 identifier: "feed-search") {
                        if let onOpenSearch { onOpenSearch() }
                        else { showsLocalSearch = true }
                    }
                }
            }
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed-header")
    }

    private var searchDiscovery: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !store.recentSearches.isEmpty {
                HStack {
                    Text(copy("Недавние запросы", "Recent searches")).font(.headline)
                    Spacer()
                    Button(copy("Очистить", "Clear")) { Task { await store.clearRecentSearches() } }
                        .font(.subheadline).frame(minHeight: 44)
                }
                ForEach(store.recentSearches, id: \.self) { query in
                    Button {
                        store.setSearch(query)
                        Task { await store.rememberSearch(query) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock").foregroundStyle(.secondary)
                            Text(query).foregroundStyle(.primary).lineLimit(2)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(.secondary)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("feed-recent-search-\(query)")
                }
            }
            Text(copy("Авторы и сообщества", "Authors and communities")).font(.headline)
            ForEach(discoveryAuthors) { post in
                Button { sheet = .author(post) } label: {
                    HStack(spacing: 12) {
                        FeedAvatarView(name: post.sourceName, accent: post.category.feedAccent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(post.sourceName).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Text(post.author.subtitle ?? post.author.name).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.frame(minHeight: 52).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Text(copy("Темы", "Topics")).font(.headline)
            ForEach(FeedCategory.allCases) { category in
                Button {
                    store.setCategory(category)
                    store.setSearch("")
                } label: {
                    Label(FeedInterfaceCopy.text(category.title, locale: locale), systemImage: category.feedSymbol)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.buttonStyle(.plain)
            }
        }.padding(.vertical, 12).accessibilityIdentifier("feed-search-discovery")
    }

    private var discoveryAuthors: [FeedPost] {
        var seen = Set<String>()
        return store.posts.filter { seen.insert($0.community?.id ?? $0.author.id).inserted }.prefix(8).map { $0 }
    }

    private var canvasColor: Color {
        #if os(iOS)
        Color(uiColor: .systemBackground)
        #else
        Color(white: colorScheme == .dark ? 0.035 : 0.985)
        #endif
    }

    private func headerButton(title: String, symbol: String, identifier: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            NexusLiquidOrb(isInteractive: !reduceMotion) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
            }
            .contentShape(Circle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func copy(_ ru: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "en" ? en : ru
    }

    private func openComposer() {
        if store.storageMode == .local { sheet = .compose }
        else { Task { if await store.preparePostComposer() { sheet = .compose } } }
    }

    private var settingsMenu: some View {
        Menu {
            if store.storageMode == .local {
            Button(copy("Мои интересы", "My interests"), systemImage: "slider.horizontal.3") { sheet = .interests }
                .accessibilityIdentifier("feed-menu-interests")
            }
            if store.canEditPostDraft {
            Button(copy("Мой черновик", "My draft"), systemImage: "square.and.pencil", action: openComposer)
                .accessibilityIdentifier("feed-menu-draft")
            }
            if store.snapshot.hasForwardHistory && store.serverForwarding != nil {
                Button(copy("Пересылки", "Forwards"), systemImage: "arrowshape.turn.up.right") { sheet = .forwardHistory }
                    .accessibilityIdentifier("feed-menu-forwards")
            }
            Button(copy("Обновить ленту", "Refresh Feed"), systemImage: "arrow.clockwise") { Task { await store.checkForUpdates() } }
            if store.storageMode == .local {
            Button(copy("Обращения и управление", "Workspace"), systemImage: "checkmark.shield") { sheet = .dashboard }
                .accessibilityIdentifier("feed-menu-dashboard")
            }
        } label: {
            NexusLiquidOrb(isInteractive: !reduceMotion) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
            }
            .contentShape(Circle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(copy("Настройки ленты", "Feed settings"))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copy("Настройки ленты", "Feed settings"))
        .accessibilityValue(FeedInterfaceCopy.text(store.category?.title ?? "Все темы", locale: locale))
        .accessibilityIdentifier("feed-settings")
    }

    private func floatingActions(showUpdates: @escaping () -> Void) -> some View {
        NexusLiquidContainer(spacing: 12) {
            HStack(alignment: .bottom, spacing: 12) {
                if store.newPostsCount > 0 {
                    Button(action: showUpdates) {
                        NexusLiquidCapsule(isInteractive: true) {
                            Label("\(copy("Новые публикации", "New posts")) · \(store.newPostsCount)", systemImage: "arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .frame(minHeight: 44)
                        }
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .accessibilityIdentifier("feed-new-posts")
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
                }
                Spacer(minLength: 0)
                if store.canEditPostDraft {
                Button(action: openComposer) {
                    NexusLiquidOrb(isInteractive: true) {
                        Image(systemName: "plus")
                            .font(.system(size: 23, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 52, height: 52)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel(copy("Новая публикация", "New post"))
                .accessibilityIdentifier("feed-compose")
                }
            }
        }
        .animation(NexusMotion.resolved(.quick, reduceMotion: reduceMotion), value: store.newPostsCount > 0)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.bottom, 16)
    }

    private var introduction: some View {
        HStack(spacing: 8) {
            categoryMenu
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var categoryMenu: some View {
        Menu {
            Button(FeedInterfaceCopy.text("Все темы", locale: locale)) { store.setCategory(nil) }
                .accessibilityAddTraits(store.category == nil ? .isSelected : [])
                .accessibilityIdentifier("feed-category-all")
            ForEach(FeedCategory.allCases) { category in
                Button(FeedInterfaceCopy.text(category.title, locale: locale)) { store.setCategory(category) }
                    .accessibilityAddTraits(store.category == category ? .isSelected : [])
                    .accessibilityIdentifier("feed-category-\(category.rawValue)")
            }
        } label: {
            HStack(spacing: 6) {
                Text(FeedInterfaceCopy.text(store.category?.title ?? "Все темы", locale: locale))
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(FeedInterfaceCopy.text("Тема ленты", locale: locale))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(FeedInterfaceCopy.text("Тема ленты", locale: locale))
        .accessibilityValue(FeedInterfaceCopy.text(store.category?.title ?? "Все темы", locale: locale))
        .accessibilityIdentifier("feed-category-menu")
    }
}

enum FeedSheetRoute: Identifiable {
    case compose, library, interests, dashboard, forwardHistory
    case forward(FeedForwardPayload.Source)
    case post(String), author(FeedPost), report(FeedPost), collect(FeedPost), edit(FeedPost)

    var id: String {
        switch self {
        case .forwardHistory: "forward-history"
        case .forward(let source): "forward-" + source.postID + (source.commentID ?? "")
        case .compose: "compose"
        case .library: "library"
        case .interests: "interests"
        case .dashboard: "dashboard"
        case .post(let id): "post-\(id)"
        case .author(let post): "author-\(post.author.id)"
        case .report(let post): "report-\(post.id)"
        case .collect(let post): "collect-\(post.id)"
        case .edit(let post): "edit-\(post.id)"
        }
    }
}

struct FeedSheetView: View {
    @Environment(\.nexusFeedForward) private var onForward
    let route: FeedSheetRoute
    let store: NexusFeedStore
    let onShare: @MainActor (String) -> Void

    var body: some View {
        switch route {
        case .forward(let source): FeedServerForwardSheet(store: store, source: source)
        case .forwardHistory: FeedForwardHistoryView(store: store)
        case .compose: FeedComposerView(store: store)
        case .library: FeedLibraryView(store: store, onShare: onShare)
        case .interests: FeedInterestsView(store: store)
        case .dashboard: FeedDashboardView(store: store)
        case .post(let id): FeedPostDetailView(store: store, postID: id, onShare: onShare, onForward: onForward)
        case .author(let post): FeedAuthorView(store: store, post: post, onShare: onShare)
        case .report(let post): FeedReportView(store: store, post: post)
        case .collect(let post): FeedCollectionPickerView(store: store, post: post)
        case .edit(let post): FeedEditPostView(store: store, post: post)
        }
    }
}
