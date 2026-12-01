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

struct FeedFilteredPostsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Bindable var store: NexusFeedStore
    let query: FeedQuery
    let title: String
    let onShare: @MainActor (String) -> Void
    @State private var postIDs: [String] = []
    private var posts: [FeedPost] { postIDs.compactMap { store.visiblePost(id: $0) } }
    @State private var loading = true
    @State private var sheet: FeedSheetRoute?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    if store.storageMode == .serverReadOnly, !posts.isEmpty { Text(copy("Показана первая страница.", "Showing the first page.")).font(.caption).foregroundStyle(.secondary) }
                    if loading && posts.isEmpty { ProgressView().padding(40) }
                    else if posts.isEmpty {
                        FeedEmptyView(title: copy("Публикаций пока нет", "No posts yet"),
                            message: copy("Когда здесь появятся публикации, они будут собраны на этом экране.", "Posts will appear here as they become available."), symbol: "text.bubble")
                    }
                    ForEach(posts) { post in
                        FeedPostCardView(store: store, post: post, isTimeline: true,
                            open: { sheet = .post(post.id) }, author: { sheet = .author(post) }, share: onShare,
                            report: { sheet = .report(post) }, collect: { sheet = .collect(post) }, edit: { sheet = .edit(post) })
                    }
                    if let error = store.errorMessage {
                        NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical,
                            accessibilityIdentifier: "feed-filter-error")
                    }
                }.frame(maxWidth: 680).frame(maxWidth: .infinity).padding(16)
            }.background { FeedFormBackground() }
                .navigationTitle(title).feedInlineTitle()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(copy("Закрыть", "Close")) { dismiss() } } }
                .task(id: store.contentRevision) {
                    let result = await store.loadPosts(query: query, limit: Int.max)
                    guard !Task.isCancelled else { return }
                    postIDs = result.map(\.id); loading = false
                }
                .sheet(item: $sheet) { route in FeedSheetView(route: route, store: store, onShare: onShare) }
        }
    }
    private func copy(_ ru: String, _ en: String) -> String { locale.language.languageCode?.identifier == "ru" ? ru : en }
}
