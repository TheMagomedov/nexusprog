import SwiftUI

struct FeedAuthorView: View {
    @Environment(\.locale) private var locale
    private func copy(_ value: String) -> String { FeedInterfaceCopy.text(value, locale: locale) }
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    let post: FeedPost
    let onShare: @MainActor (String) -> Void
    @State private var sheet: FeedSheetRoute?
    @State private var confirmsBlock = false
    @State private var loadedPosts: [FeedPost] = []
    @State private var loading = true

    @State private var window = NexusFeedStore.PostWindow()
    private var server: Bool { store.storageMode == .serverReadOnly }
    private var query: FeedQuery { FeedQuery(authorID: server || post.community == nil ? post.author.id : nil) }
    private var isLoading: Bool { server ? window.isLoading : loading }
    private var following: Bool { store.preferences.followedAuthorIDs.contains(post.author.id) }
    private var visiblePosts: [FeedPost] {
        if server { return window.posts(in: store, query: query) }
        return loadedPosts.compactMap { store.visiblePost(id: $0.id) }.filter { candidate in
            if store.storageMode == .local, let community = post.community { return candidate.community?.id == community.id }
            return candidate.author.id == post.author.id
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                FeedFormBackground()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        VStack(spacing: 14) {
                            FeedAvatarView(name: (store.storageMode == .serverReadOnly ? post.author.name : post.sourceName), size: 72, accent: post.category.feedAccent)
                            Text((store.storageMode == .serverReadOnly ? post.author.name : post.sourceName)).font(.title2.bold())
                            Text(store.storageMode == .serverReadOnly || post.community == nil ? (post.author.subtitle ?? copy("Автор в Nexus")) : copy("Сообщество") + " · " + copy("Автор") + " " + post.author.name)
                                .font(.subheadline).foregroundStyle(.secondary)
                            if store.storageMode == .local, let community = post.community {
                                let followingCommunity = store.preferences.followedCommunityIDs.contains(community.id)
                                FeedPillButton(title: followingCommunity ? copy("Вы подписаны на сообщество") : copy("Подписаться на сообщество"),
                                               symbol: "person.3", isSelected: followingCommunity, isProminent: !followingCommunity,
                                               identifier: "feed-community-follow") {
                                    Task { await store.perform(.setFollowingCommunity(communityID: community.id, value: !followingCommunity)) }
                                }.disabled(store.isWorking)
                            }
                            if store.storageMode == .local, post.author.id != store.context.userID {
                                FeedPillButton(title: following ? copy("Вы подписаны на автора") : copy("Подписаться на автора"),
                                               symbol: following ? "checkmark" : "person.badge.plus", isSelected: following, isProminent: !following) {
                                    Task { await store.perform(.setFollowing(authorID: post.author.id, value: !following)) }
                                }.disabled(store.isWorking)
                                    .accessibilityIdentifier("feed-author-follow")
                            }
                        }.frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.vertical, 16)
                        FeedSectionHeading(title: copy("Публикации"), subtitle: String(visiblePosts.count))
                        if isLoading && visiblePosts.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(24) }
                        if !isLoading && visiblePosts.isEmpty && (!server || window.finished(in: store, query: query)) {
                            FeedEmptyView(title: (locale.language.languageCode?.identifier == "ru" ? "Публикаций пока нет" : "No posts yet"), message: copy("Попробуйте открыть её позже."), symbol: "text.bubble")
                        }
                        ForEach(visiblePosts) { entry in
                            FeedPostCardView(store: store, post: entry, isTimeline: true,
                                             open: { sheet = .post(entry.id) }, author: {}, share: onShare,
                                             report: { sheet = .report(entry) }, collect: { sheet = .collect(entry) },
                                             edit: { sheet = .edit(entry) })
                        }
                        if server { FeedPostPageControl(window: window, store: store, query: query) }
                    }.frame(maxWidth: 680).frame(maxWidth: .infinity).padding(16)
                }
            }
            .feedPostWindowRefresh(window, store: store, query: query)
            .navigationTitle(store.storageMode == .serverReadOnly || post.community == nil ? copy("Автор") : copy("Сообщество"))
            .feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Закрыть")) { dismiss() }.accessibilityIdentifier("feed-author-close")
                }
                if store.storageMode == .local, post.author.id != store.context.userID {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button(copy("Заблокировать автора"), systemImage: "hand.raised", role: .destructive) { confirmsBlock = true }
                        } label: {
                            Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48)
                        }
                        .accessibilityLabel(copy("Действия с автором"))
                        .accessibilityIdentifier("feed-author-menu")
                    }
                }
            }
            .confirmationDialog(copy("Скрыть все публикации автора?"), isPresented: $confirmsBlock, titleVisibility: .visible) {
                Button(copy("Заблокировать"), role: .destructive) {
                    Task { await store.setBlocked(authorID: post.author.id, value: true); if store.errorMessage == nil { dismiss() } }
                }
                Button(copy("Отмена"), role: .cancel) {}
            }
            .onDisappear { window.pause(in: store, query: query) }
            .task(id: FeedPostListTaskKey(store, query: query)) {
                if server { await window.open(in: store, query: query); return }
                let values = await store.loadPosts(query: query, limit: Int.max)
                guard !Task.isCancelled else { return }
                loadedPosts = values; loading = false
            }
            .sheet(item: $sheet) { route in FeedSheetView(route: route, store: store, onShare: onShare) }
        }
    }
}
