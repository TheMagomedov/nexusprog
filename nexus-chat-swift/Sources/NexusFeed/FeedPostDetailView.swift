import NexusDesignSystem
import SwiftUI

struct FeedPostDetailView: View {
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.nexusFeedConversationStyle) private var nativeStyle
    @Environment(\.calendar) private var calendar
    @Environment(\.dismiss) private var dismiss
    @FeedReduceMotion private var reduceMotion
    private var copy: FeedCommentCopy { FeedCommentCopy(locale: locale) }
    @Bindable var store: NexusFeedStore
    let postID: String
    let onShare: @MainActor (String) -> Void
    var onForward: (@MainActor (FeedForwardPayload) -> Void)? = nil
    var onClose: (() -> Void)? = nil
    var initialCommentID: String? = nil
    @State private var commentDraft: FeedCommentDraft?
    @State private var sheet: FeedSheetRoute?
    @State private var editingComment: FeedComment?
    @State private var deletingComment: FeedComment?
    @State private var commentBusy = false
    @State private var discussionTask: Task<Void, Never>?
    @State private var failedPage: UUID?
    @State private var isLeaving = false
    @State private var showsSaveFailure = false
    @State private var pendingLeave: LeaveAction?
    @State private var expandsPost = false
    @State private var visibleCommentID: String?
    @State private var highlightedCommentID: String?
    @State private var highlightTask: Task<Void, Never>?
    @State private var knownCommentIDs: Set<String> = []
    @State private var unreadCommentIDs: [String] = []
    @State private var submittedCommentID: String?
    @State private var restoredPosition = false
    @FocusState private var commentFocused: Bool

    private var post: FeedPost? { store.visiblePost(id: postID) }

    var body: some View {
        NavigationStack {
            ZStack {
                FeedConversationBackground().ignoresSafeArea()
                ScrollViewReader { reader in
                    VStack(spacing: 0) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                if let post {
                                    parentPost(post).padding(.horizontal, 6).padding(.bottom, 14).id("feed-post-preview")
                                    discussionNotice(post)
                                    if post.comments.isEmpty && post.commentCount == 0 && post.serverDiscussionUnavailable != true {
                                        Text(copy.text("Начните разговор — здесь ещё нет комментариев.", "Start the conversation — there are no comments yet."))
                                            .font(.subheadline).foregroundStyle(serviceText)
                                            .multilineTextAlignment(.center).padding(14)
                                            .background(serviceBackground, in: RoundedRectangle(cornerRadius: 14))
                                            .frame(maxWidth: .infinity).padding(.horizontal, 28).padding(.top, 20)
                                    }
                                    let groups = FeedCommentGrouping.positions(for: post.comments, calendar: calendar)
                                    ForEach(post.comments) { comment in
                                        let position = groups[comment.id] ?? .init(beginsGroup: true, endsGroup: true, startsDay: true)
                                        if position.startsDay { dateSeparator(comment.createdAt) }
                                        FeedCommentRowView(store: store, comment: comment, post: post,
                                                           position: position,
                                                           isLocked: commentBusy || isLeaving,
                                                           isHighlighted: highlightedCommentID == comment.id,
                                                           reply: { beginReply(comment) },
                                                           source: { id in jump(to: id, reader: reader) },
                                                           forward: { forwardComment(comment) },
                                                           edit: { commentFocused = false; editingComment = comment },
                                                           delete: { commentFocused = false; deletingComment = comment })
                                            .id(comment.id)
                                    }
                                    discussionPageControl(post)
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
                            .scrollTargetLayout()
                            .frame(maxWidth: 680).frame(maxWidth: .infinity)
                            .padding(.horizontal, 6).padding(.top, 8).padding(.bottom, 12)
                            .accessibilityElement(children: .contain).accessibilityIdentifier("feed-detail-content")
                        }
                        // Continuous keyboard resizing can livelock lazy comment
                        // layout. Finish dismissal before the viewport changes.
                        .scrollDismissesKeyboard(.immediately)
                        .scrollPosition(id: $visibleCommentID, anchor: .top)
                        .nexusSoftScrollEdges()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("feed-detail-scroll")
                        .overlay(alignment: .bottom) {
                            if !unreadCommentIDs.isEmpty {
                                Button {
                                    if let id = unreadCommentIDs.first { jump(to: id, reader: reader) }
                                    unreadCommentIDs = []
                                } label: {
                                    Label(copy.text("Новые комментарии · \(unreadCommentIDs.count)", "New comments · \(unreadCommentIDs.count)"), systemImage: "arrow.down")
                                        .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 10)
                                        .background(.regularMaterial, in: Capsule())
                                }.padding(.bottom, 8).accessibilityIdentifier("feed-new-comments")
                            }
                        }
                        if let post, store.canPublishComment(post), let draft = commentDraft, draft.postID == postID {
                            FeedCommentComposerView(store: store, draft: Binding(get: { commentDraft ?? draft }, set: { commentDraft = $0 }),
                                                    isBusy: $commentBusy, focused: $commentFocused, inputLocked: isLeaving,
                                                    onWillSubmit: { submittedCommentID = $0 })
                        }
                    }
                    .onChange(of: post?.comments.map(\.id) ?? []) { _, ids in
                        guard restoredPosition else { return }
                        let added = ids.filter { !knownCommentIDs.contains($0) }
                        knownCommentIDs = Set(ids)
                        guard !added.isEmpty, store.storageMode != .serverReadOnly else { return }
                        // Only the comment just sent by this composer moves the reader.
                        // Lazy-stack prefetch is not proof that the bottom is visible.
                        // Keep the submitted ID independently: a successful save
                        // may reset the composer before SwiftUI observes this update.
                        if let submittedCommentID, added.contains(submittedCommentID) {
                            self.submittedCommentID = nil
                            jump(to: submittedCommentID, reader: reader, highlight: false)
                            unreadCommentIDs.append(contentsOf: added.filter { $0 != submittedCommentID })
                        } else { unreadCommentIDs.append(contentsOf: added) }
                    }
                    .task(id: postID) {
                        commentDraft = nil
                        _ = await store.loadPost(id: postID)
                        if let post, store.canPublishComment(post) {
                            commentDraft = await store.loadCommentDraft(postID: postID)
                        }
                        guard !Task.isCancelled else { return }
                        knownCommentIDs = Set(post?.comments.map(\.id) ?? [])
                        let anchor = initialCommentID ?? store.commentAnchor(postID: postID)
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        if let anchor, post?.comments.contains(where: { $0.id == anchor }) == true {
                            reader.scrollTo(anchor, anchor: .center)
                            if initialCommentID != nil { highlight(anchor) }
                        }
                        restoredPosition = true
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if onClose != nil { hostedSourceHeader }
            }
            .ignoresSafeArea(commentFocused ? SafeAreaRegions() : .keyboard, edges: .bottom)
            .navigationTitle(copy.text("Комментарии", "Comments"))
            .feedInlineTitle()
            .toolbar {
                if onClose == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(copy.text("Закрыть", "Close")) { leaveSavingDraft(.close) }
                            .disabled(commentBusy).accessibilityIdentifier("feed-detail-close")
                    }
                }
            }
            #if os(iOS)
            .toolbar(onClose == nil ? .automatic : .hidden, for: .navigationBar)
            #endif
            .interactiveDismissDisabled(commentBusy || commentDraft?.isEmpty == false)
            .task(id: CommentAutosaveKey(draft: commentDraft, isBusy: commentBusy)) {
                guard let draft = commentDraft, !commentBusy else { return }
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                guard !Task.isCancelled, draft == commentDraft, !commentBusy else { return }
                _ = await store.saveCommentDraft(draft)
            }
            .task(id: visibleCommentID) {
                guard restoredPosition, let id = visibleCommentID, post?.comments.contains(where: { $0.id == id }) == true else { return }
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                guard !Task.isCancelled else { return }
                await store.setCommentAnchor(postID: postID, commentID: id)
            }
            .onDisappear { highlightTask?.cancel() }
            .sheet(item: $sheet) { route in FeedSheetView(route: route, store: store, onShare: onShare) }
            .sheet(item: $editingComment) { comment in FeedCommentEditView(store: store, comment: comment) }
            .confirmationDialog(copy.text("Удалить комментарий?", "Delete comment?"), isPresented: Binding(
                get: { deletingComment != nil }, set: { if !$0 { deletingComment = nil } }
            ), titleVisibility: .visible) {
                Button(copy.text("Удалить", "Delete"), role: .destructive) {
                    guard let comment = deletingComment else { return }; deletingComment = nil
                    Task { _ = await store.deleteComment(postID: postID, commentID: comment.id) }
                }
                Button(copy.text("Отмена", "Cancel"), role: .cancel) { deletingComment = nil }
            }
            .confirmationDialog(copy.text("Не удалось сохранить последние изменения", "Couldn’t save your latest changes"), isPresented: $showsSaveFailure, titleVisibility: .visible) {
                Button(copy.text("Повторить сохранение", "Try saving again")) { if let action = pendingLeave { leaveSavingDraft(action) } }
                Button(copy.text("Закрыть без последних изменений", "Close without latest changes"), role: .destructive) { leaveWithoutLatestChanges() }
                Button(copy.text("Остаться", "Keep editing"), role: .cancel) { pendingLeave = nil }
            } message: { Text(copy.text("Ранее сохранённый черновик останется. Последние несохранённые изменения будут потеряны.", "Your previously saved draft will remain. The latest unsaved changes will be lost.")) }
        }
        // Nested author sheets and the expanded parent card share this preflight.
        // Their rich forward must preserve the outer comment draft as well.
        .onDisappear { discussionTask?.cancel(); discussionTask = nil }
        .environment(\.nexusFeedForward, guardedForward)
    }

    /// The native pushed host hides its navigation bar. Keep source navigation
    /// inside SwiftUI's safe area instead of relying on that hidden toolbar.
    private var hostedSourceHeader: some View {
        HStack(spacing: 8) {
            Button { leaveSavingDraft(.close) } label: {
                Text(copy.text("Закрыть", "Close")).font(.body)
                    .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(NexusColor.electricBlue)
            .disabled(commentBusy).accessibilityIdentifier("feed-detail-close")
            Text(copy.text("Комментарии", "Comments"))
                .font(.headline).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
            // Match the leading label's intrinsic width to keep the title centered.
            Text(copy.text("Закрыть", "Close")).font(.body)
                .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44)
                .hidden().accessibilityHidden(true)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.regularMaterial)
    }

    private var serviceBackground: Color { nativeStyle?.serviceBackground ?? Color.secondary.opacity(0.16) }
    private var serviceText: Color { nativeStyle?.serviceText ?? .primary }

    private func discussionNotice(_ post: FeedPost) -> some View {
        VStack(spacing: 6) {
            Text(copy.text("Обсуждение · \(post.commentCount)", "Comments · \(post.commentCount)"))
                .font(.footnote.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 5)
                .background(serviceBackground, in: Capsule())
                .accessibilityAddTraits(.isHeader)
            if store.storageMode == .serverReadOnly, post.serverDiscussionUnavailable == true {
                Text(copy.text("Не удалось загрузить обсуждение.", "The discussion could not be loaded.")).font(.caption)
            }
            if post.kind == .question {
                Text(copy.text("Автор вопроса может отметить ответ, который ему помог.", "The author can accept the answer that helped them."))
                    .font(.caption).multilineTextAlignment(.center).padding(.horizontal, 14).padding(.vertical, 6)
                    .background(serviceBackground, in: RoundedRectangle(cornerRadius: 10))
            }
        }.foregroundStyle(serviceText).frame(maxWidth: .infinity).padding(.bottom, 6)
    }

    @ViewBuilder private func discussionPageControl(_ post: FeedPost) -> some View {
        if store.storageMode == .serverReadOnly {
            if let cursor = post.commentContinuation {
                let loading = store.isLoadingComments(postID: postID)
                Button {
                    discussionTask = Task {
                        let loaded = await store.loadMoreComments(postID: postID)
                        if !Task.isCancelled { failedPage = loaded ? nil : cursor.token }
                    }
                } label: {
                    Text(loading ? copy.text("Загрузка…", "Loading…") : failedPage == cursor.token
                         ? copy.text("Повторить загрузку комментариев", "Retry loading comments")
                         : copy.text("Ещё комментарии", "More comments"))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .disabled(loading)
                .accessibilityIdentifier("feed-comments-load-more")
            } else if post.serverDiscussionUnavailable == true {
                Button(copy.text("Обновить обсуждение", "Reload discussion")) {
                    discussionTask?.cancel()
                    discussionTask = Task { _ = await store.loadPost(id: postID) }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("feed-comments-reload")
            } else if post.commentWindowLimitReached {
                Text(copy.text("Достигнут предел этой выборки.", "You’ve reached the end of this comment window."))
                    .font(.caption).foregroundStyle(serviceText)
            }
        }
    }

    private func dateSeparator(_ date: Date) -> some View {
        Text(date, format: .dateTime.day().month(.wide).locale(locale))
            .font(.caption.weight(.medium)).foregroundStyle(serviceText)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(serviceBackground, in: Capsule())
            .frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 5)
            .accessibilityIdentifier("feed-comment-date-\(Int(calendar.startOfDay(for: date).timeIntervalSince1970))")
    }

    private var guardedForward: (@MainActor (FeedForwardPayload) -> Void)? {
        { payload in leaveSavingDraft(.share(payload.source)) }
    }

    @ViewBuilder private func parentPost(_ post: FeedPost) -> some View {
        if expandsPost {
            FeedPostCardView(store: store, post: post, expanded: true, open: {}, author: { sheet = .author(post) }, share: onShare,
                             report: { sheet = .report(post) }, collect: { sheet = .collect(post) }, edit: { sheet = .edit(post) })
            Button(copy.text("Свернуть публикацию", "Collapse post")) { expandsPost = false }
                .font(.subheadline).frame(minHeight: 44).accessibilityIdentifier("feed-parent-collapse")
        } else {
            Button { expandsPost = true } label: {
                HStack(spacing: 10) {
                    FeedAvatarView(name: post.author.name, identity: post.author.id, size: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(post.author.name).font(.caption.weight(.semibold)).foregroundStyle(nativeStyle?.accent ?? NexusColor.electricBlue)
                        Text(post.title.isEmpty ? (post.body.isEmpty ? copy.text("Публикация", "Post") : post.body) : post.title)
                            .font(.subheadline).foregroundStyle(nativeStyle?.incomingText ?? .primary).lineLimit(2).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }.padding(10).background(nativeStyle?.incomingBubble ?? FeedSurface.group(colorScheme), in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).accessibilityIdentifier("feed-parent-expand")
        }
    }

    private func beginReply(_ comment: FeedComment) {
        guard !comment.isDeleted, !commentBusy, !isLeaving, commentDraft != nil else { return }
        commentDraft?.replyToCommentID = comment.id; commentFocused = true
    }
    private func jump(to id: String, reader: ScrollViewProxy, highlight shouldHighlight: Bool = true) {
        guard post?.comments.contains(where: { $0.id == id }) == true else { return }
        commentFocused = false
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { reader.scrollTo(id, anchor: .center) }
        if shouldHighlight { highlight(id) }
    }
    private func highlight(_ id: String) {
        highlightTask?.cancel(); highlightedCommentID = id
        highlightTask = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            highlightedCommentID = nil
        }
    }
    private struct CommentAutosaveKey: Equatable { let draft: FeedCommentDraft?; let isBusy: Bool }
    private enum LeaveAction { case close; case share(FeedForwardPayload.Source) }
    private func forwardComment(_ comment: FeedComment) {
        guard !comment.isDeleted else { return }
        leaveSavingDraft(.share(.init(accountID: store.context.accountID, postID: postID, commentID: comment.id, expectedRevision: comment.serverRevision)))
    }
    private func leaveSavingDraft(_ action: LeaveAction) {
        guard !commentBusy, !isLeaving else { return }
        pendingLeave = action
        guard let draft = commentDraft else { completeLeave(action); return }
        isLeaving = true; commentBusy = true; commentFocused = false
        Task {
            defer { isLeaving = false; commentBusy = false }
            if await store.saveCommentDraft(draft), !Task.isCancelled {
                if let id = visibleCommentID, post?.comments.contains(where: { $0.id == id }) == true {
                    await store.setCommentAnchor(postID: postID, commentID: id)
                }
                completeLeave(action)
            } else if !Task.isCancelled { showsSaveFailure = true }
        }
    }
    private func leaveWithoutLatestChanges() {
        guard let action = pendingLeave, !isLeaving else { return }
        isLeaving = true; commentBusy = true
        let attachments = commentDraft?.ownedMedia ?? []
        Task {
            for attachment in attachments { await store.discardPhoto(attachment) }
            isLeaving = false; commentBusy = false
            guard !Task.isCancelled else { return }; completeLeave(action)
        }
    }
    private func completeLeave(_ action: LeaveAction) {
        pendingLeave = nil
        switch action {
        case .close: if let onClose { onClose() } else { dismiss() }
        case let .share(source):
            guard let content = store.forwardContent(for: source, locale: locale) else { return }
            if let onForward { onForward(content.payload) }
            else if store.storageMode == .local { onShare(content.excerpt) }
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
