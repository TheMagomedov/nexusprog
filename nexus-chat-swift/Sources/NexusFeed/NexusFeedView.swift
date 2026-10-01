import NexusDesignSystem
import SwiftUI

public struct NexusFeedView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable private var store: NexusFeedStore
    private let onShare: @MainActor (String) -> Void
    @State private var sheet: FeedSheetRoute?
    @State private var pendingShare: String?

    public init(store: NexusFeedStore, onShare: @escaping @MainActor (String) -> Void = { _ in }) {
        self.store = store
        self.onShare = onShare
    }

    public var body: some View {
        ZStack {
            NexusFormBackground()
            if store.storageMode == .unavailable {
                ContentUnavailableView("Лента пока недоступна", systemImage: "text.bubble",
                                       description: Text("Попробуйте открыть её позже."))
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
                        introduction.id("feed-top")
                        if let error = store.errorMessage {
                            NexusStatusNotice(message: error, tone: .critical,
                                              accessibilityIdentifier: "feed-error",
                                              actionTitle: "Повторить", action: { Task { await store.refresh() } },
                                              dismissAccessibilityLabel: "Закрыть сообщение", dismiss: { store.dismissMessages() })
                        }
                        if let notice = store.noticeMessage {
                            NexusStatusNotice(message: notice, tone: .information,
                                              accessibilityIdentifier: "feed-notice",
                                              dismissAccessibilityLabel: "Закрыть сообщение", dismiss: { store.dismissMessages() })
                        }
                        if store.isLoading && store.posts.isEmpty {
                            ProgressView("Собираем ленту…").padding(40)
                        } else if store.posts.isEmpty {
                            FeedEmptyView(
                                title: store.mode == .subscriptions ? "Здесь будут ваши авторы" : "Пока ничего не найдено",
                                message: store.mode == .subscriptions
                                    ? "Подпишитесь на автора или сообщество в ленте «Для вас» — их публикации появятся здесь."
                                    : "Попробуйте другую тему или поисковый запрос.",
                                symbol: "text.bubble", actionTitle: "Показать всё"
                            ) {
                                store.setMode(.forYou)
                                store.setCategory(nil)
                                store.setSearch("")
                            }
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
                .scrollPosition(id: $store.scrollAnchorID, anchor: .top)
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await store.checkForUpdates() }
                .safeAreaInset(edge: .top, spacing: 0) { header }
                .overlay(alignment: .top) {
                    if store.newPostsCount > 0 {
                        FeedPillButton(title: "Новые публикации · \(store.newPostsCount)",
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
                .accessibilityIdentifier("feed-scroll")
            }
    }

    private var header: some View {
        VStack(spacing: 12) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Text("Лента").font(.largeTitle.bold()).frame(maxWidth: .infinity, alignment: .leading)
                headerActions
            }
            Picker("Лента", selection: Binding(get: { store.mode }, set: { store.setMode($0) })) {
                ForEach(FeedMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("feed-mode")
            NexusLiquidCapsule {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 20))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Поиск по ленте", text: Binding(get: { store.searchText }, set: { store.setSearch($0) }))
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .frame(minHeight: 48)
                        .accessibilityIdentifier("feed-search")
                    if !store.searchText.isEmpty {
                        Button { store.setSearch("") } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 20)).foregroundStyle(.secondary)
                                .frame(width: 48, height: 48).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Очистить поиск")
                    }
                }.padding(.leading, 16).padding(.trailing, store.searchText.isEmpty ? 16 : 4)
            }
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 12)
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
    }

    private var headerActions: some View {
        NexusLiquidContainer(spacing: 10) {
            HStack(spacing: 10) {
                NexusLiquidCapsule {
                    HStack(spacing: 0) {
                        Menu {
                            Button("Мои интересы", systemImage: "slider.horizontal.3") { sheet = .interests }
                                .accessibilityIdentifier("feed-menu-interests")
                            Button("Мой черновик", systemImage: "square.and.pencil") { sheet = .compose }
                                .accessibilityIdentifier("feed-menu-draft")
                            Button("Обновить ленту", systemImage: "arrow.clockwise") { Task { await store.checkForUpdates() } }
                            Button("Обращения и управление", systemImage: "checkmark.shield") { sheet = .dashboard }
                                .accessibilityIdentifier("feed-menu-dashboard")
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 48, height: 48).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Настройки ленты")
                        .accessibilityIdentifier("feed-settings")
                        Rectangle().fill(.primary.opacity(0.10)).frame(width: 1, height: 20)
                            .accessibilityHidden(true)
                        Button { sheet = .library } label: {
                            Image(systemName: "bookmark")
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 48, height: 48).contentShape(Rectangle())
                        }
                        .buttonStyle(NexusLiquidPressStyle())
                        .accessibilityLabel("Сохранённое")
                        .accessibilityIdentifier("feed-library")
                    }
                    .foregroundStyle(NexusColor.electricBlue)
                }
                Button { sheet = .compose } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(NexusColor.electricBlue.gradient, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(NexusLiquidPressStyle())
                .accessibilityLabel("Новая публикация")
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
                Text(store.mode == .forYou ? "Идеи, люди, открытия" : "Ближе к своим")
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                if store.storageMode == .local { FeedLocalLabel() }
            }
            if dynamicTypeSize.isAccessibilitySize {
                accessibleCategoryMenu
            } else {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    FeedPillButton(title: "Всё", isSelected: store.category == nil,
                                   identifier: "feed-category-all") { store.setCategory(nil) }
                    ForEach(FeedCategory.allCases) { category in
                        FeedPillButton(title: category.title, symbol: category.feedSymbol,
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
            Button("Все темы") { store.setCategory(nil) }
                .accessibilityAddTraits(store.category == nil ? .isSelected : [])
            ForEach(FeedCategory.allCases) { category in
                Button(category.title) { store.setCategory(category) }
                    .accessibilityAddTraits(store.category == category ? .isSelected : [])
            }
        } label: {
            NexusLiquidPanel(cornerRadius: 24) {
                HStack(spacing: 12) {
                    Image(systemName: store.category?.feedSymbol ?? "square.grid.2x2")
                        .font(.system(size: 20, weight: .semibold))
                    Text(store.category?.title ?? "Все темы")
                        .font(.body.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold))
                }.foregroundStyle(NexusColor.electricBlue)
                    .padding(16).frame(minHeight: 52).contentShape(Rectangle())
            }
        }
        .accessibilityLabel("Тема ленты")
        .accessibilityValue(store.category?.title ?? "Все темы")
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
