import NexusDesignSystem
import SwiftUI

public struct NexusFeedView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Bindable private var store: NexusFeedStore
    private let onCloseSearch: (() -> Void)?
    private let onShare: @MainActor (String) -> Void
    @State private var sheet: FeedSheetRoute?
    @State private var pendingShare: String?

    public init(store: NexusFeedStore, onCloseSearch: (() -> Void)? = nil, onShare: @escaping @MainActor (String) -> Void = { _ in }) {
        self.store = store
        self.onCloseSearch = onCloseSearch
        self.onShare = onShare
    }

    public var body: some View {
        ZStack {
            NexusFormBackground()
            if store.storageMode == .unavailable {
                ContentUnavailableView(FeedInterfaceCopy.text("Лента пока недоступна", locale: locale), systemImage: "text.bubble",
                                       description: Text(FeedInterfaceCopy.text("Попробуйте открыть её позже.", locale: locale)))
                    .accessibilityIdentifier("feed-unavailable")
            } else {
                feedContent
            }
        }
        .task { store.start() }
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
                                FeedPostCardView(store: store, post: post,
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
                .refreshable { await store.checkForUpdates() }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let onCloseSearch {
                        NexusScopedSearchHeader(title: copy("Поиск в ленте", "Search Feed"),
                            prompt: copy("Авторы, публикации, темы", "Authors, posts, topics"),
                            query: Binding(get: { store.searchText }, set: { store.setSearch($0) }),
                            identifier: "feed-scoped-search", close: onCloseSearch)
                    } else { header }
                }
                .overlay(alignment: .top) {
                    if store.newPostsCount > 0 {
                        FeedPillButton(title: "\(copy("Новые публикации", "New posts")) · \(store.newPostsCount)",
                                       symbol: "arrow.up", isSelected: true,
                                       identifier: "feed-new-posts") {
                            Task {
                                await store.applyNewPosts()
                                withAnimation(NexusMotion.resolved(.standard, reduceMotion: reduceMotion)) {
                                    proxy.scrollTo("feed-top", anchor: .top)
                                }
                            }
                        }
                        .padding(.top, 8)
                        .padding(.horizontal, 20)
                    }
                }
            }
    }

    private var header: some View {
        VStack(spacing: 12) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Text(FeedInterfaceCopy.text("Лента", locale: locale)).font(.largeTitle.bold()).frame(maxWidth: .infinity, alignment: .leading)
                headerActions
            }
            Picker(FeedInterfaceCopy.text("Лента", locale: locale), selection: Binding(get: { store.mode }, set: { store.setMode($0) })) {
                ForEach(FeedMode.allCases) { mode in Text(FeedInterfaceCopy.text(mode.title, locale: locale)).tag(mode) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("feed-mode")
            NexusLiquidCapsule {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 20))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(FeedInterfaceCopy.text("Поиск по ленте", locale: locale), text: Binding(get: { store.searchText }, set: { store.setSearch($0) }))
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .frame(minHeight: 48)
                        .accessibilityIdentifier("feed-search")
                    if !store.searchText.isEmpty {
                        Button { store.setSearch("") } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 20)).foregroundStyle(.secondary)
                                .frame(width: 48, height: 48).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(FeedInterfaceCopy.text("Очистить поиск", locale: locale))
                    }
                }.padding(.leading, 16).padding(.trailing, store.searchText.isEmpty ? 16 : 4)
            }
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 12)
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
    }

    private func copy(_ ru: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "en" ? en : ru
    }

    private var headerActions: some View {
        NexusLiquidContainer(spacing: 10) {
            HStack(spacing: 10) {
                NexusLiquidCapsule {
                    HStack(spacing: 0) {
                        Menu {
                            Button(FeedInterfaceCopy.text("Мои интересы", locale: locale), systemImage: "slider.horizontal.3") { sheet = .interests }
                                .accessibilityIdentifier("feed-menu-interests")
                            Button(FeedInterfaceCopy.text("Мой черновик", locale: locale), systemImage: "square.and.pencil") { sheet = .compose }
                                .accessibilityIdentifier("feed-menu-draft")
                            Button(FeedInterfaceCopy.text("Обновить ленту", locale: locale), systemImage: "arrow.clockwise") { Task { await store.checkForUpdates() } }
                            Button(FeedInterfaceCopy.text("Обращения и управление", locale: locale), systemImage: "checkmark.shield") { sheet = .dashboard }
                                .accessibilityIdentifier("feed-menu-dashboard")
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 48, height: 48).contentShape(Rectangle())
                        }
                        .accessibilityLabel(FeedInterfaceCopy.text("Настройки ленты", locale: locale))
                        .accessibilityIdentifier("feed-settings")
                        Rectangle().fill(.primary.opacity(0.10)).frame(width: 1, height: 20)
                            .accessibilityHidden(true)
                        Button { sheet = .library } label: {
                            Image(systemName: "bookmark")
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 48, height: 48).contentShape(Rectangle())
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .accessibilityLabel(FeedInterfaceCopy.text("Сохранённое", locale: locale))
                        .accessibilityIdentifier("feed-library")
                    }
                    .foregroundStyle(Color.primary)
                }
                Button { sheet = .compose } label: {
                    NexusLiquidOrb(isInteractive: true) {
                        Image(systemName: "plus")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 48, height: 48)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel(FeedInterfaceCopy.text("Новая публикация", locale: locale))
                .accessibilityIdentifier("feed-compose")
                .disabled(store.storageMode != .local)
            }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 14) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            layout {
                Text(store.mode == .forYou ? FeedInterfaceCopy.text("Идеи, люди, открытия", locale: locale) : FeedInterfaceCopy.text("Ближе к своим", locale: locale))
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                if store.storageMode == .local { FeedLocalLabel() }
            }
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
