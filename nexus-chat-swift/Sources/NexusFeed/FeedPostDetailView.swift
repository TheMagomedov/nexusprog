import NexusDesignSystem
import SwiftUI

struct FeedPostDetailView: View {
    @Environment(\.locale) private var locale
    private var copy: FeedCommentCopy { FeedCommentCopy(locale: locale) }
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    let postID: String
    let onShare: @MainActor (String) -> Void
    @State private var commentDraft: FeedCommentDraft?
    @State private var sheet: FeedSheetRoute?
    @State private var commentBusy = false
    @State private var isLeaving = false
    @State private var showsSaveFailure = false
    @State private var pendingLeave: LeaveAction?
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
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            if let post {
                                FeedPostCardView(store: store, post: post, expanded: true,
                                                 open: { commentFocused = true },
                                                 author: { sheet = .author(post) }, share: shareSavingDraft,
                                                 report: { sheet = .report(post) }, collect: { sheet = .collect(post) },
                                                 edit: { sheet = .edit(post) })
                                FeedSectionHeading(title: copy.text("Обсуждение · \(post.commentCount)", "Comments · \(post.commentCount)"),
                                                   subtitle: post.kind == .question ? copy.text("Автор вопроса может отметить ответ, который ему помог.", "The author can accept the answer that helped them.") : nil)
                                if post.comments.isEmpty {
                                    Text(copy.text("Начните разговор — здесь ещё нет комментариев.", "Start the conversation — there are no comments yet."))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                        .padding(.vertical, 12)
                                }
                                ForEach(post.comments) { reply in commentRow(reply, post: post) }
                            } else if store.isLoading {
                                ProgressView().frame(maxWidth: .infinity).padding(40)
                            } else {
                                FeedEmptyView(title: copy.text("Публикация недоступна", "Post unavailable"), message: copy.text("Возможно, автор её удалил или она скрыта.", "The post may have been removed or hidden."), symbol: "text.bubble")
                            }
                            if let error = store.errorMessage {
                                NexusStatusNotice(message: FeedInterfaceCopy.systemMessage(error, locale: locale), tone: .critical,
                                                  accessibilityIdentifier: "feed-detail-error",
                                                  dismissAccessibilityLabel: copy.text("Закрыть сообщение", "Dismiss message"), dismiss: { store.dismissMessages() })
                            }
                        }
                        .frame(maxWidth: 680).frame(maxWidth: .infinity)
                        .padding(16)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("feed-detail-content")
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .nexusSoftScrollEdges()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if post != nil, let draft = commentDraft {
                        FeedCommentComposerView(store: store, draft: Binding(
                            get: { commentDraft ?? draft }, set: { commentDraft = $0 }
                        ), isBusy: $commentBusy, focused: $commentFocused, inputLocked: isLeaving)
                        .background {
                            // Keep post text from showing through the controls,
                            // especially when large text expands the composer.
                            NexusFormBackground()
                                .mask {
                                    VStack(spacing: 0) {
                                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                                            .frame(height: 20)
                                        Color.black
                                    }
                                }
                                .padding(.top, -20)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // Recording can dismiss the native keyboard before its hosting
            // controller clears the avoidance inset. Only the focused editor
            // reserves that space; the resting composer stays at the bottom.
            .ignoresSafeArea(commentFocused ? SafeAreaRegions() : .keyboard, edges: .bottom)
            .navigationTitle(post?.kind == .question ? copy.text("Вопрос", "Question") : copy.text("Публикация", "Post"))
            .feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy.text("Закрыть", "Close")) { closeSavingDraft() }
                        .disabled(commentBusy)
                        .accessibilityIdentifier("feed-detail-close")
                }
            }
            .interactiveDismissDisabled(commentBusy || commentDraft?.isEmpty == false)
            .task(id: postID) {
                _ = await store.loadPost(id: postID)
                let draft = await store.loadCommentDraft(postID: postID)
                guard !Task.isCancelled else { return }
                commentDraft = draft
            }
            .task(id: CommentAutosaveKey(draft: commentDraft, isBusy: commentBusy)) {
                guard let draft = commentDraft, !commentBusy else { return }
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                guard !Task.isCancelled, draft == commentDraft, !commentBusy else { return }
                _ = await store.saveCommentDraft(draft)
            }
            .sheet(item: $sheet) { route in FeedSheetView(route: route, store: store, onShare: shareSavingDraft) }
            .confirmationDialog(copy.text("Не удалось сохранить последние изменения", "Couldn’t save your latest changes"), isPresented: $showsSaveFailure, titleVisibility: .visible) {
                Button(copy.text("Повторить сохранение", "Try saving again")) {
                    if let action = pendingLeave { leaveSavingDraft(action) }
                }
                Button(copy.text("Закрыть без последних изменений", "Close without latest changes"), role: .destructive) { leaveWithoutLatestChanges() }
                Button(copy.text("Остаться", "Keep editing"), role: .cancel) { pendingLeave = nil }
            } message: {
                Text(copy.text("Ранее сохранённый черновик останется. Последние несохранённые изменения будут потеряны.", "Your previously saved draft will remain. The latest unsaved changes will be lost."))
            }
        }
    }

    private func commentRow(_ reply: FeedComment, post: FeedPost) -> some View {
        NexusLiquidPanel(cornerRadius: 20) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    FeedAvatarView(name: reply.author.name, size: 34)
                    Text(reply.author.name).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    FeedTimestamp(date: reply.createdAt).font(.caption).foregroundStyle(.secondary)
                }
                if !reply.body.isEmpty { Text(reply.body).font(.body).fixedSize(horizontal: false, vertical: true) }
                if !reply.media.isEmpty {
                    FeedMediaCarouselView(store: store, media: reply.media, title: copy.text("Комментарий", "Comment"), caption: reply.body)
                        .accessibilityIdentifier("feed-comment-photos-\(reply.id)")
                }
                if let voice = reply.voice {
                    FeedCommentVoiceView(store: store, voice: voice)
                        .accessibilityIdentifier("feed-comment-voice-\(reply.id)")
                }
                if let sticker = reply.sticker {
                    FeedCommentStickerView(sticker: sticker, size: 132)
                        .accessibilityIdentifier("feed-comment-sticker-content-\(reply.id)")
                }
                if post.acceptedAnswerID == reply.id {
                    Label(copy.text("Ответ принят", "Accepted answer"), systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(NexusColor.success)
                }
                if store.canAcceptAnswer(post) {
                    Button(post.acceptedAnswerID == reply.id ? copy.text("Снять отметку", "Unmark answer") : copy.text("Принять ответ", "Accept answer")) {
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
        .accessibilityIdentifier("feed-comment-\(reply.id)")
    }

    private struct CommentAutosaveKey: Equatable {
        let draft: FeedCommentDraft?
        let isBusy: Bool
    }

    private enum LeaveAction {
        case close
        case share(String)
    }

    private func closeSavingDraft() { leaveSavingDraft(.close) }
    private func shareSavingDraft(_ text: String) { leaveSavingDraft(.share(text)) }

    private func leaveSavingDraft(_ action: LeaveAction) {
        guard !commentBusy, !isLeaving else { return }
        pendingLeave = action
        guard let draft = commentDraft else { completeLeave(action); return }
        isLeaving = true; commentBusy = true; commentFocused = false
        Task {
            defer { isLeaving = false; commentBusy = false }
            // The field is locked for the full save. Closing and sharing use
            // the same preflight rather than racing the debounce timer.
            if await store.saveCommentDraft(draft), !Task.isCancelled {
                completeLeave(action)
            } else if !Task.isCancelled {
                showsSaveFailure = true
            }
        }
    }

    private func leaveWithoutLatestChanges() {
        guard let action = pendingLeave, !isLeaving else { return }
        isLeaving = true; commentBusy = true
        let attachments = commentDraft?.ownedMedia ?? []
        Task {
            // Saved references are protected by the repository. Cleanup of an
            // unsaved import must not remove the last durable draft's photos.
            for attachment in attachments { await store.discardPhoto(attachment) }
            isLeaving = false; commentBusy = false
            guard !Task.isCancelled else { return }
            completeLeave(action)
        }
    }

    private func completeLeave(_ action: LeaveAction) {
        pendingLeave = nil
        switch action {
        case .close: dismiss()
        case let .share(text): onShare(text)
        }
    }

}

struct FeedAuthorView: View {
    @Environment(\.locale) private var locale
    private func copy(_ value: String) -> String { FeedInterfaceCopy.text(value, locale: locale) }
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
                            Text(post.community == nil ? (post.author.subtitle ?? copy("Автор в Nexus")) : copy("Сообщество") + " · " + copy("Автор") + " " + post.author.name)
                                .font(.subheadline).foregroundStyle(.secondary)
                            FeedLocalLabel()
                            if let community = post.community {
                                let followingCommunity = store.preferences.followedCommunityIDs.contains(community.id)
                                FeedPillButton(title: followingCommunity ? copy("Вы подписаны на сообщество") : copy("Подписаться на сообщество"),
                                               symbol: "person.3", isSelected: !followingCommunity,
                                               identifier: "feed-community-follow") {
                                    Task { await store.perform(.setFollowingCommunity(communityID: community.id, value: !followingCommunity)) }
                                }.disabled(store.isWorking)
                            }
                            if post.author.id != store.context.userID {
                                FeedPillButton(title: following ? copy("Вы подписаны на автора") : copy("Подписаться на автора"),
                                               symbol: following ? "checkmark" : "person.badge.plus", isSelected: !following) {
                                    Task { await store.perform(.setFollowing(authorID: post.author.id, value: !following)) }
                                }.disabled(store.isWorking)
                                    .accessibilityIdentifier("feed-author-follow")
                            }
                        }.frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.vertical, 16)
                        FeedSectionHeading(title: copy("Публикации"), subtitle: copy("Из вашей текущей ленты"))
                        ForEach(visiblePosts) { entry in
                            FeedPostCardView(store: store, post: entry,
                                             open: { sheet = .post(entry.id) }, author: {}, share: onShare,
                                             report: { sheet = .report(entry) }, collect: { sheet = .collect(entry) },
                                             edit: { sheet = .edit(entry) })
                        }
                    }.frame(maxWidth: 680).frame(maxWidth: .infinity).padding(16)
                }
            }
            .navigationTitle(post.community == nil ? copy("Автор") : copy("Сообщество"))
            .feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Закрыть")) { dismiss() }.accessibilityIdentifier("feed-author-close")
                }
                if post.author.id != store.context.userID {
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
