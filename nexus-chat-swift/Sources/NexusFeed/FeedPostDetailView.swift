import NexusDesignSystem
import SwiftUI

struct FeedPostDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    let postID: String
    let onShare: @MainActor (String) -> Void
    @State private var comment = ""
    @State private var sheet: FeedSheetRoute?
    @State private var isSending = false
    @FocusState private var commentFocused: Bool

    private var post: FeedPost? {
        guard let post = store.post(id: postID), !post.isRemoved,
              !store.preferences.blockedAuthorIDs.contains(post.author.id),
              !store.preferences.hiddenPostIDs.contains(post.id),
              !store.preferences.notInterestedPostIDs.contains(post.id) else { return nil }
        return post
    }

    var body: some View {
        NavigationStack {
            ZStack {
                NexusFormBackground()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if let post {
                            FeedPostCardView(store: store, post: post, expanded: true,
                                             open: { commentFocused = true },
                                             author: { sheet = .author(post) }, share: onShare,
                                             report: { sheet = .report(post) }, collect: { sheet = .collect(post) },
                                             edit: { sheet = .edit(post) })
                            FeedSectionHeading(title: "Обсуждение · \(post.commentCount)",
                                               subtitle: post.kind == .question ? "Автор вопроса может отметить ответ, который ему помог." : nil)
                            if post.comments.isEmpty {
                                Text("Начните разговор — здесь ещё нет комментариев.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    .padding(.vertical, 12)
                            }
                            ForEach(post.comments) { reply in commentRow(reply, post: post) }
                        } else if store.isLoading {
                            ProgressView().frame(maxWidth: .infinity).padding(40)
                        } else {
                            FeedEmptyView(title: "Публикация недоступна", message: "Возможно, автор её удалил или она скрыта.", symbol: "text.bubble")
                        }
                        if let error = store.errorMessage {
                            NexusStatusNotice(message: error, tone: .critical,
                                              accessibilityIdentifier: "feed-detail-error", dismiss: { store.dismissMessages() })
                        }
                    }
                    .frame(maxWidth: 680).frame(maxWidth: .infinity)
                    .padding(16)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("feed-detail-content")
                }
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if post != nil { commentComposer }
                }
            }
            .navigationTitle(post?.kind == .question ? "Вопрос" : "Публикация")
            .feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }.accessibilityIdentifier("feed-detail-close")
                }
            }
            .task(id: postID) { _ = await store.loadPost(id: postID) }
            .sheet(item: $sheet) { route in FeedSheetView(route: route, store: store, onShare: onShare) }
        }
    }

    private func commentRow(_ reply: FeedComment, post: FeedPost) -> some View {
        NexusLiquidPanel(cornerRadius: 20) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    FeedAvatarView(name: reply.author.name, size: 34)
                    Text(reply.author.name).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    Text(reply.createdAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                }
                Text(reply.body).font(.body).fixedSize(horizontal: false, vertical: true)
                if post.acceptedAnswerID == reply.id {
                    Label("Ответ принят", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(NexusColor.success)
                }
                if store.canAcceptAnswer(post) {
                    Button(post.acceptedAnswerID == reply.id ? "Снять отметку" : "Принять ответ") {
                        Task { await store.acceptAnswer(postID: post.id, commentID: post.acceptedAnswerID == reply.id ? nil : reply.id) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 48)
                    .disabled(store.isWorking)
                    .accessibilityIdentifier("feed-accept-answer-\(reply.id)")
                }
            }.padding(16)
        }
        .accessibilityElement(children: .contain)
    }

    private var commentComposer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Написать комментарий", text: $comment, axis: .vertical)
                    .font(.body).lineLimit(1...5)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .frame(minHeight: 48)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
                    .focused($commentFocused)
                    .accessibilityIdentifier("feed-comment-field")
                FeedIconButton(title: "Добавить комментарий", symbol: isSending ? "ellipsis" : "arrow.up",
                               identifier: "feed-comment-send") {
                    guard !isSending, post != nil else { return }
                    let submitted = comment
                    isSending = true
                    Task {
                        await store.addComment(postID: postID, body: submitted)
                        if store.errorMessage == nil && comment == submitted { comment = "" }
                        isSending = false
                    }
                }
                .disabled(isSending || store.isWorking || comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || comment.count > 2_000)
            }
            if comment.count > 1_800 {
                Text("\(comment.count)/2000").font(.caption).monospacedDigit()
                    .foregroundStyle(comment.count > 2_000 ? NexusColor.danger : Color.secondary)
            }
        }
        .padding(12).background(.regularMaterial)
    }
}

struct FeedAuthorView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    let post: FeedPost
    let onShare: @MainActor (String) -> Void
    @State private var sheet: FeedSheetRoute?
    @State private var confirmsBlock = false

    private var following: Bool { store.preferences.followedAuthorIDs.contains(post.author.id) }
    private var visiblePosts: [FeedPost] {
        store.posts.filter { candidate in
            if let community = post.community { return candidate.community?.id == community.id }
            return candidate.author.id == post.author.id
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                NexusFormBackground()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        VStack(spacing: 14) {
                            FeedAvatarView(name: post.community?.name ?? post.author.name, size: 84, accent: post.category.feedAccent)
                            Text(post.community?.name ?? post.author.name).font(.title2.bold())
                            Text(post.community == nil ? (post.author.subtitle ?? "Автор в Nexus") : "Сообщество · автор \(post.author.name)")
                                .font(.subheadline).foregroundStyle(.secondary)
                            FeedLocalLabel()
                            if let community = post.community {
                                let followingCommunity = store.preferences.followedCommunityIDs.contains(community.id)
                                FeedPillButton(title: followingCommunity ? "Вы подписаны на сообщество" : "Подписаться на сообщество",
                                               symbol: "person.3", isSelected: !followingCommunity,
                                               identifier: "feed-community-follow") {
                                    Task { await store.perform(.setFollowingCommunity(communityID: community.id, value: !followingCommunity)) }
                                }.disabled(store.isWorking)
                            }
                            if post.author.id != store.context.userID {
                                FeedPillButton(title: following ? "Вы подписаны на автора" : "Подписаться на автора",
                                               symbol: following ? "checkmark" : "person.badge.plus", isSelected: !following) {
                                    Task { await store.perform(.setFollowing(authorID: post.author.id, value: !following)) }
                                }.disabled(store.isWorking)
                                    .accessibilityIdentifier("feed-author-follow")
                            }
                        }.frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.vertical, 16)
                        FeedSectionHeading(title: "Публикации", subtitle: "Из вашей текущей ленты")
                        ForEach(visiblePosts) { entry in
                            FeedPostCardView(store: store, post: entry,
                                             open: { sheet = .post(entry.id) }, author: {}, share: onShare,
                                             report: { sheet = .report(entry) }, collect: { sheet = .collect(entry) },
                                             edit: { sheet = .edit(entry) })
                        }
                    }.frame(maxWidth: 680).frame(maxWidth: .infinity).padding(16)
                }
            }
            .navigationTitle(post.community == nil ? "Автор" : "Сообщество")
            .feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                if post.author.id != store.context.userID {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("Заблокировать автора", systemImage: "hand.raised", role: .destructive) { confirmsBlock = true }
                        } label: {
                            Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48)
                        }
                        .accessibilityLabel("Действия с автором")
                    }
                }
            }
            .confirmationDialog("Скрыть все публикации автора?", isPresented: $confirmsBlock, titleVisibility: .visible) {
                Button("Заблокировать", role: .destructive) {
                    Task { await store.setBlocked(authorID: post.author.id, value: true); if store.errorMessage == nil { dismiss() } }
                }
                Button("Отмена", role: .cancel) {}
            }
            .sheet(item: $sheet) { route in FeedSheetView(route: route, store: store, onShare: onShare) }
        }
    }
}

extension View {
    @ViewBuilder func feedInlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
