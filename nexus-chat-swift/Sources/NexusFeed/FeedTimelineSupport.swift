import NexusDesignSystem
import SwiftUI

struct FeedTagRoute: Identifiable {
    let value: String
    var id: String { value }
}

struct FeedReactionPicker: View {
    @Environment(\.locale) private var locale
    let selected: FeedReactionKind?
    let choose: (FeedReactionKind?) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(FeedReactionKind.allCases, id: \.self) { reaction in
                Button { choose(selected == reaction ? nil : reaction) } label: {
                    Text(reaction.emoji).font(.title2).frame(width: 46, height: 48)
                        .background(selected == reaction ? Color.primary.opacity(0.08) : .clear, in: Capsule())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(selected == reaction ? .isSelected : [])
                    .accessibilityIdentifier("feed-reaction-choice-\(reaction.rawValue)")
            }
        }.padding(6)
            .accessibilityLabel(locale.language.languageCode?.identifier == "ru" ? "Реакции" : "Reactions")
    }
}

struct FeedPhotoLikeFeedback: View {
    let trigger: Int
    @FeedReduceMotion private var reduceMotion
    @State private var visible = false

    var body: some View {
        Image(systemName: "heart.fill").font(.system(size: 64, weight: .semibold))
            .foregroundStyle(.white).shadow(color: .black.opacity(0.22), radius: 12, y: 3)
            .opacity(visible ? 1 : 0).scaleEffect(visible || reduceMotion ? 1 : 0.65)
            .allowsHitTesting(false).accessibilityHidden(true)
            .task(id: trigger) {
                guard trigger > 0 else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) { visible = true }
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { visible = false }
            }
    }
}

struct FeedHighlightedText: View {
    let text: String
    let query: String

    var body: some View { highlighted }

    private var highlighted: Text {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return Text(text) }
        var result = Text("")
        var remainder = text[...]
        var count = 0
        while count < 80, let range = remainder.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
            result = result + Text(String(remainder[..<range.lowerBound]))
                + Text(String(remainder[range])).bold().foregroundColor(NexusColor.electricBlue)
            remainder = remainder[range.upperBound...]
            count += 1
        }
        return result + Text(String(remainder))
    }
}

/// A query or active store change immediately separates the sheet's rows.
struct FeedPostListTaskKey: Equatable {
    let owner: ObjectIdentifier
    let query: FeedQuery
    let localRevision: Int
    let membership: Set<String>?

    @MainActor init(_ store: NexusFeedStore, query: FeedQuery) {
        owner = ObjectIdentifier(store)
        self.query = query
        localRevision = store.storageMode == .local ? store.contentRevision : 0
        membership = store.storageMode == .serverReadOnly ? store.postWindowMembership(query) : nil
    }
}

extension View {
    @MainActor @ViewBuilder func feedPostWindowRefresh(_ window: NexusFeedStore.PostWindow, store: NexusFeedStore, query: FeedQuery) -> some View {
        if store.storageMode == .serverReadOnly { refreshable { await window.refresh(in: store, query: query) } }
        else { self }
    }
}

struct FeedPostPageControl: View {
    @Environment(\.locale) private var locale
    let window: NexusFeedStore.PostWindow
    let store: NexusFeedStore
    let query: FeedQuery

    var body: some View {
        let current = window.current(in: store, query: query)
        VStack(spacing: 8) {
            if current, let error = window.error {
                NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical,
                                  accessibilityIdentifier: "feed-posts-page-error")
            }
            if let action = window.next(in: store, query: query) {
                Button {
                    Task { await window.advance(in: store, query: query) }
                } label: {
                    Text(title(action)).frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .disabled(window.isLoading)
                .accessibilityIdentifier("feed-posts-load-more")
            } else if current && window.limitReached {
                Text(copy("Достигнут предел этой выборки.", "You’ve reached the end of this window."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func title(_ action: NexusFeedStore.PostWindow.Next) -> String {
        if window.isLoading { return copy("Загрузка…", "Loading…") }
        switch action {
        case .more: return copy("Ещё публикации", "More posts")
        case .retry: return copy("Повторить загрузку", "Retry loading posts")
        case .reload: return copy("Обновить список", "Reload posts")
        }
    }

    private func copy(_ ru: String, _ en: String) -> String { locale.language.languageCode?.identifier == "ru" ? ru : en }
}

struct FeedFilteredPostsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Bindable var store: NexusFeedStore
    let query: FeedQuery
    let title: String
    let onShare: @MainActor (String) -> Void
    @State private var postIDs: [String] = []
    @State private var window = NexusFeedStore.PostWindow()
    private var server: Bool { store.storageMode == .serverReadOnly }
    private var posts: [FeedPost] {
        server ? window.posts(in: store, query: query) : postIDs.compactMap { store.visiblePost(id: $0) }
    }
    private var isLoading: Bool { server ? window.isLoading : loading }
    @State private var loading = true
    @State private var sheet: FeedSheetRoute?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    if isLoading && posts.isEmpty { ProgressView().padding(40) }
                    else if posts.isEmpty && (!server || window.finished(in: store, query: query)) {
                        FeedEmptyView(title: copy("Публикаций пока нет", "No posts yet"),
                            message: copy("Когда здесь появятся публикации, они будут собраны на этом экране.", "Posts will appear here as they become available."), symbol: "text.bubble")
                    }
                    ForEach(posts) { post in
                        FeedPostCardView(store: store, post: post, isTimeline: true,
                            open: { sheet = .post(post.id) }, author: { sheet = .author(post) }, share: onShare,
                            report: { sheet = .report(post) }, collect: { sheet = .collect(post) }, edit: { sheet = .edit(post) })
                    }
                    if server { FeedPostPageControl(window: window, store: store, query: query) }
                    if let error = store.errorMessage {
                        NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical,
                            accessibilityIdentifier: "feed-filter-error")
                    }
                }.frame(maxWidth: 680).frame(maxWidth: .infinity).padding(16)
            }.feedPostWindowRefresh(window, store: store, query: query)
                .background { FeedFormBackground() }
                .navigationTitle(title).feedInlineTitle()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(copy("Закрыть", "Close")) { dismiss() } } }
                .onDisappear { window.pause(in: store, query: query) }
                .task(id: FeedPostListTaskKey(store, query: query)) {
                    if server { await window.open(in: store, query: query); return }
                    let result = await store.loadPosts(query: query, limit: Int.max)
                    guard !Task.isCancelled else { return }
                    postIDs = result.map(\.id); loading = false
                }
                .sheet(item: $sheet) { route in FeedSheetView(route: route, store: store, onShare: onShare) }
        }
    }
    private func copy(_ ru: String, _ en: String) -> String { locale.language.languageCode?.identifier == "ru" ? ru : en }
}
