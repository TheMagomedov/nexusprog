import NexusDesignSystem
import SwiftUI

public struct NexusFeedView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Bindable private var store: NexusFeedStore
    private let onCloseSearch: (() -> Void)?
    private let onOpenSearch: (() -> Void)?
    private let onShare: @MainActor (String) -> Void
    @State private var sheet: FeedSheetRoute?
    @State private var pendingShare: String?
    @State private var showsLocalSearch = false

    public init(store: NexusFeedStore, onCloseSearch: (() -> Void)? = nil,
                onOpenSearch: (() -> Void)? = nil,
                onShare: @escaping @MainActor (String) -> Void = { _ in }) {
        self.store = store
        self.onCloseSearch = onCloseSearch
        self.onOpenSearch = onOpenSearch
        self.onShare = onShare
    }

    public var body: some View {
        ZStack {
            (colorScheme == .dark ? Color(white: 0.035) : Color(white: 0.985))
                .ignoresSafeArea()
            if store.storageMode == .unavailable {
                ContentUnavailableView(FeedInterfaceCopy.text("Лента пока недоступна", locale: locale), systemImage: "text.bubble",
                                       description: Text(FeedInterfaceCopy.text("Попробуйте открыть её позже.", locale: locale)))
                    .accessibilityIdentifier("feed-unavailable")
            } else {
                feedContent
            }
        }
        .task { store.start() }
        .sheet(isPresented: $showsLocalSearch, onDismiss: {
            guard let text = pendingShare else { return }
            pendingShare = nil
            onShare(text)
        }) {
            NavigationStack {
                NexusFeedView(store: store.searchProjection(), onCloseSearch: { showsLocalSearch = false }, onShare: { text in
                    pendingShare = text
                    showsLocalSearch = false
                })
            }
        }
        .sheet(item: $sheet, onDismiss: {
            guard let text = pendingShare else { return }
            pendingShare = nil
            onShare(text)
        }) { route in
            FeedSheetView(route: route, store: store) { text in
                pendingShare = text
                sheet = nil
            }
        }
    }

    private var feedContent: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 18) {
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
                        if store.isLoading && store.posts.isEmpty {
                            ProgressView(FeedInterfaceCopy.text("Собираем ленту…", locale: locale)).padding(40)
                        } else if store.posts.isEmpty {
                            FeedEmptyView(
                                title: store.mode == .subscriptions ? FeedInterfaceCopy.text("Здесь будут ваши авторы", locale: locale) : FeedInterfaceCopy.text("Пока ничего не найдено", locale: locale),
                                message: store.mode == .subscriptions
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
                                                 open: { sheet = .post(post.id) },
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
                        if store.isLoadingMore { ProgressView().padding(16) }
                    }
                    .scrollTargetLayout()
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 112)
                }
                .accessibilityIdentifier("feed-scroll")
                .scrollPosition(id: $store.scrollAnchorID, anchor: .top)
                .scrollDismissesKeyboard(.interactively)
                .refreshable {
                    if onCloseSearch != nil { await store.refresh() }
                    else { await store.checkForUpdates() }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let onCloseSearch {
                        NexusScopedSearchHeader(title: copy("Поиск в ленте", "Search Feed"),
                            prompt: copy("Авторы, публикации, темы", "Authors, posts, topics"),
                            query: Binding(get: { store.searchText }, set: { store.setSearch($0) }),
                            identifier: "feed-scoped-search", close: onCloseSearch)
                    } else { header }
                }
                .overlay(alignment: .bottom) {
                    if onCloseSearch == nil {
                        floatingActions {
                            Task {
                                await store.applyNewPosts()
                                withAnimation(NexusMotion.resolved(.standard, reduceMotion: reduceMotion)) {
                                    proxy.scrollTo("feed-top", anchor: .top)
                                }
                            }
                        }
                    }
                }
            }
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                settingsMenu
                Spacer(minLength: 8)
                FeedIconButton(title: copy("Сохранённое", "Saved"), symbol: "bookmark",
                               identifier: "feed-library") { sheet = .library }
            }
            NexusLiquidContainer(spacing: 10) {
                HStack(spacing: 10) {
                    // Match the search orb's width so the two destinations are
                    // centered on the screen, not on the remaining free space.
                    if !dynamicTypeSize.isAccessibilitySize {
                        Color.clear.frame(width: 48, height: 1).accessibilityHidden(true)
                    }
                    FeedGlassModePicker(selection: Binding(get: { store.mode }, set: { store.setMode($0) }))
                    FeedIconButton(title: copy("Поиск по ленте", "Search Feed"), symbol: "magnifyingglass",
                                   identifier: "feed-search") {
                        if let onOpenSearch { onOpenSearch() }
                        else { showsLocalSearch = true }
                    }
                }
            }
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 12)
        .background {
            LinearGradient(colors: [headerShade.opacity(0.92), headerShade.opacity(0.65), headerShade.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed-header")
    }

    private var headerShade: Color { colorScheme == .dark ? NexusColor.ink : Color(white: 0.98) }

    private func copy(_ ru: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "en" ? en : ru
    }

    private var settingsMenu: some View {
        Menu {
            Button(copy("Мои интересы", "My interests"), systemImage: "slider.horizontal.3") { sheet = .interests }
                .accessibilityIdentifier("feed-menu-interests")
            Button(copy("Мой черновик", "My draft"), systemImage: "square.and.pencil") { sheet = .compose }
                .accessibilityIdentifier("feed-menu-draft")
            Button(copy("Обновить ленту", "Refresh Feed"), systemImage: "arrow.clockwise") { Task { await store.checkForUpdates() } }
            Button(copy("Обращения и управление", "Workspace"), systemImage: "checkmark.shield") { sheet = .dashboard }
                .accessibilityIdentifier("feed-menu-dashboard")
        } label: {
            NexusLiquidCapsule(isInteractive: true) {
                HStack(spacing: 8) {
                    Text(copy("Лента", "Feed")).font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 18).padding(.vertical, 8)
                .frame(minHeight: 48).contentShape(Capsule())
            }
        }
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
                                .padding(.horizontal, 18).padding(.vertical, 12)
                                .frame(minHeight: 52)
                        }
                    }
                    .buttonStyle(NexusLiquidPressStyle())
                    .accessibilityIdentifier("feed-new-posts")
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
                }
                Spacer(minLength: 0)
                Button { sheet = .compose } label: {
                    NexusLiquidOrb(isInteractive: true) {
                        Image(systemName: "plus")
                            .font(.system(size: 25, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 58, height: 58)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel(copy("Новая публикация", "New post"))
                .accessibilityIdentifier("feed-compose")
                .disabled(store.storageMode != .local)
            }
        }
        .animation(NexusMotion.resolved(.quick, reduceMotion: reduceMotion), value: store.newPostsCount > 0)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.bottom, 16)
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 14) {
            if store.storageMode == .local { FeedLocalLabel() }
            if dynamicTypeSize.isAccessibilitySize {
                accessibleCategoryMenu
            } else {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    FeedPillButton(title: FeedInterfaceCopy.text("Всё", locale: locale), isSelected: store.category == nil,
                                   identifier: "feed-category-all") { store.setCategory(nil) }
                    ForEach(FeedCategory.allCases) { category in
                        FeedPillButton(title: FeedInterfaceCopy.text(category.title, locale: locale), symbol: category.feedSymbol,
                                       isSelected: store.category == category,
                                       identifier: "feed-category-\(category.rawValue)") { store.setCategory(category) }
                    }
                }
            }.scrollIndicators(.hidden)
            }
        }
    }

    private var accessibleCategoryMenu: some View {
        Menu {
            Button(FeedInterfaceCopy.text("Все темы", locale: locale)) { store.setCategory(nil) }
                .accessibilityAddTraits(store.category == nil ? .isSelected : [])
            ForEach(FeedCategory.allCases) { category in
                Button(FeedInterfaceCopy.text(category.title, locale: locale)) { store.setCategory(category) }
                    .accessibilityAddTraits(store.category == category ? .isSelected : [])
            }
        } label: {
            NexusLiquidPanel(cornerRadius: 24) {
                HStack(spacing: 12) {
                    Image(systemName: store.category?.feedSymbol ?? "square.grid.2x2")
                        .font(.system(size: 20, weight: .semibold))
                    Text(FeedInterfaceCopy.text(store.category?.title ?? "Все темы", locale: locale))
                        .font(.body.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold))
                }.foregroundStyle(Color.primary)
                    .padding(16).frame(minHeight: 52).contentShape(Rectangle())
            }
        }
        .accessibilityLabel(FeedInterfaceCopy.text("Тема ленты", locale: locale))
        .accessibilityValue(FeedInterfaceCopy.text(store.category?.title ?? "Все темы", locale: locale))
        .accessibilityIdentifier("feed-category-menu")
    }
}

enum FeedSheetRoute: Identifiable {
    case compose, library, interests, dashboard
    case post(String), author(FeedPost), report(FeedPost), collect(FeedPost), edit(FeedPost)

    var id: String {
        switch self {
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
    let route: FeedSheetRoute
    let store: NexusFeedStore
    let onShare: @MainActor (String) -> Void

    var body: some View {
        switch route {
        case .compose: FeedComposerView(store: store)
        case .library: FeedLibraryView(store: store, onShare: onShare)
        case .interests: FeedInterestsView(store: store)
        case .dashboard: FeedDashboardView(store: store)
        case .post(let id): FeedPostDetailView(store: store, postID: id, onShare: onShare)
        case .author(let post): FeedAuthorView(store: store, post: post, onShare: onShare)
        case .report(let post): FeedReportView(store: store, post: post)
        case .collect(let post): FeedCollectionPickerView(store: store, post: post)
        case .edit(let post): FeedEditPostView(store: store, post: post)
        }
    }
}
