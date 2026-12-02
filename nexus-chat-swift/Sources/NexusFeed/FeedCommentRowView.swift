import NexusDesignSystem
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct FeedCommentRowView: View {
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.nexusFeedConversationStyle) private var nativeStyle
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17
    @FeedReduceMotion private var reduceMotion
    @Bindable var store: NexusFeedStore
    let comment: FeedComment
    let post: FeedPost
    let position: FeedCommentGrouping.Position
    let isLocked: Bool
    let isHighlighted: Bool
    let reply: () -> Void
    let source: (String) -> Void
    let forward: () -> Void
    let edit: () -> Void
    let delete: () -> Void
    @State private var reacting = false
    private var copy: FeedCommentCopy { FeedCommentCopy(locale: locale) }
    private var own: Bool { comment.author.id == store.context.userID }
    private var palette: NexusMessagePalette { .resolved(colorScheme: colorScheme, contrast: contrast) }
    private var accent: Color { nativeStyle?.accent ?? palette.accent }
    private var textColor: Color { (own ? nativeStyle?.outgoingText : nativeStyle?.incomingText) ?? palette.primaryText(for: own ? .outgoing : .incoming) }
    private var secondaryColor: Color { (own ? nativeStyle?.outgoingSecondaryText : nativeStyle?.incomingSecondaryText) ?? palette.metadataText }
    private var bubbleColors: [Color] {
        (own ? nativeStyle?.outgoingBubbleColors : nativeStyle?.incomingBubbleColors) ?? [palette.bubble(for: own ? .outgoing : .incoming)]
    }
    private var bubbleShape: NexusMessageBubbleShape {
        NexusMessageBubbleShape(direction: own ? .outgoing : .incoming,
            groupPosition: .init(beginsGroup: position.beginsGroup, endsGroup: position.endsGroup),
            layoutDirection: layoutDirection, cornerRadius: nativeStyle?.cornerRadius ?? 16,
            connectedCornerRadius: nativeStyle?.mergedCornerRadius ?? 8)
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            if own { Spacer(minLength: 44) }
            else {
                Group {
                    if position.endsGroup { FeedAvatarView(name: comment.author.name, identity: comment.author.id, size: 34) }
                    else { Color.clear.frame(width: 34, height: 1) }
                }.accessibilityHidden(true)
            }
            FeedCommentBubbleLayout(expandsMedia: !comment.media.isEmpty || comment.voice != nil) {
                bubbleContent
                    .padding(.leading, own ? 11 : 15)
                    .padding(.trailing, own ? 15 : 11)
                    .padding(.vertical, 7)
            }
            .background(LinearGradient(colors: bubbleColors, startPoint: .topLeading, endPoint: .bottomTrailing), in: bubbleShape)
            .overlay { bubbleShape.strokeBorder(isHighlighted ? accent : .clear, lineWidth: 2).allowsHitTesting(false) }
            #if os(iOS)
            .contentShape(.contextMenuPreview, bubbleShape)
            #endif
            .contextMenu {
                if canAct { actions }
                else {
                    if canReply {
                        Button(copy.text("Ответить", "Reply"), systemImage: "arrowshape.turn.up.left", action: reply)
                            .accessibilityIdentifier("feed-comment-reply-\(comment.id)")
                    }
                    if canReact { reactionChoices }
                    if canForward { forwardButton }
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
                guard canReply, value.translation.width > 60,
                      value.translation.width > abs(value.translation.height) * 1.5 else { return }; reply()
            })
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(comment.isDeleted ? "feed-comment-tombstone-\(comment.id)" : "feed-comment-menu-\(comment.id)")
            if !own { Spacer(minLength: 30) }
        }
        .padding(.top, position.beginsGroup ? 7 : 1)
        .accessibilityElement(children: .contain).accessibilityIdentifier("feed-comment-\(comment.id)")
        .accessibilityAction(named: Text(copy.text("Ответить", "Reply"))) { if canReply { reply() } }
        .accessibilityAction(named: Text(copy.text("Переслать", "Forward"))) { if canForward { forward() } }
        .accessibilityAction(named: Text(copy.text("Копировать текст", "Copy text"))) { if canAct { copyText() } }
    }

    private var canAct: Bool { store.storageMode == .local && !comment.isDeleted && !isLocked && !store.isRevoked }
    private var canForward: Bool {
        canAct || (store.permitsServerForward && !isLocked && !comment.isDeleted && comment.serverRevision != nil)
    }
    private var canReply: Bool { !comment.isDeleted && !isLocked && store.canPublishComment(post) }
    private var canReact: Bool { !isLocked && store.canReact(to: comment) }

    private var bubbleContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !own && position.beginsGroup {
                Text(comment.author.name).font(.subheadline.weight(.semibold)).foregroundStyle(accent)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            if comment.isDeleted {
                Text(copy.text("Комментарий удалён", "Comment deleted"))
                    .font(.system(size: resolvedBodySize)).italic().foregroundStyle(secondaryColor)
            } else {
                if let quote = comment.reply { quotedComment(quote) }
                if !comment.body.isEmpty {
                    if hasTextFooter {
                        FeedCommentTextTimeLayout(canShareLine: !comment.body.contains(where: \.isNewline), isRightToLeft: layoutDirection == .rightToLeft) {
                            commentText
                            messageTime
                        }
                    } else { commentText }
                }
                if !comment.media.isEmpty {
                    FeedMediaCarouselView(store: store, media: comment.media, title: copy.text("Комментарий", "Comment"), caption: comment.body)
                        .accessibilityIdentifier("feed-comment-photos-\(comment.id)")
                }
                if let voice = comment.voice {
                    FeedCommentVoiceView(store: store, voice: voice).foregroundStyle(textColor).tint(accent)
                        .accessibilityIdentifier("feed-comment-voice-\(comment.id)")
                }
                if let sticker = comment.sticker {
                    FeedCommentStickerView(sticker: sticker, size: 132).accessibilityIdentifier("feed-comment-sticker-content-\(comment.id)")
                }
                if post.acceptedAnswerID == comment.id {
                    Label(copy.text("Ответ принят", "Accepted answer"), systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(NexusColor.success)
                }
                if store.storageMode == .serverReadOnly, canReact {
                    Menu { reactionChoices } label: {
                        Label(copy.text("Реакция", "Reaction"), systemImage: "face.smiling")
                            .font(.caption.weight(.medium)).frame(minHeight: 44)
                    }
                    .disabled(reacting || store.isWorking)
                    .accessibilityIdentifier("feed-comment-choose-reaction-\(comment.id)")
                }
                if !comment.reactions.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        reactionRow
                        ScrollView(.horizontal) { reactionRow }.scrollIndicators(.hidden)
                    }
                }
            }
            if !hasTextFooter { messageTime.frame(maxWidth: .infinity, alignment: .trailing) }
        }
    }

    private var hasTextFooter: Bool {
        !comment.isDeleted && !comment.body.isEmpty && comment.media.isEmpty && comment.voice == nil
            && comment.sticker == nil && comment.reactions.isEmpty && post.acceptedAnswerID != comment.id
    }
    private var commentText: some View {
        Text(comment.body).font(.system(size: resolvedBodySize)).foregroundStyle(textColor)
            .fixedSize(horizontal: false, vertical: true)
    }
    private var messageTime: some View {
        HStack(spacing: 4) {
            if comment.editedAt != nil && !comment.isDeleted {
                Text(copy.text("изменено", "edited")).accessibilityIdentifier("feed-comment-edited-\(comment.id)")
            }
            Text(comment.createdAt, format: .dateTime.hour().minute().locale(locale))
                .accessibilityLabel(comment.createdAt.formatted(.dateTime.day().month().hour().minute().locale(locale)))
        }
        .font(.system(size: floor(resolvedBodySize * 11 / 17))).foregroundStyle(secondaryColor)
        .fixedSize()
    }

    /// Native presentation has already resolved the user’s font preference.
    private var resolvedBodySize: CGFloat { nativeStyle?.fontSize ?? bodySize }

    private func quotedComment(_ quote: FeedCommentQuote) -> some View {
        Button { source(quote.commentID) } label: {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(quote.authorName).font(.caption.weight(.semibold)).foregroundStyle(accent)
                    Text(quote.text.isEmpty ? copy.text("Вложение", "Attachment") : quote.text)
                        .font(.subheadline).foregroundStyle(textColor).lineLimit(2).multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6).padding(.horizontal, 7)
            .background(accent.opacity(colorScheme == .dark ? 0.13 : 0.07), in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain).accessibilityLabel(copy.text("К исходному комментарию", "Go to original comment"))
        .accessibilityIdentifier("feed-comment-source-\(comment.id)")
    }

    private var reactionRow: some View {
        HStack(spacing: 4) {
            ForEach(comment.reactions) { reaction in
                Button { react(reaction.isSelected ? nil : reaction.kind) } label: {
                    HStack(spacing: 4) { Text(reaction.kind.emoji); Text(reaction.count.formatted()).monospacedDigit() }
                        .font(.caption.weight(.medium)).foregroundStyle(reaction.isSelected ? accent : textColor)
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(reaction.isSelected ? accent.opacity(0.18) : accent.opacity(0.07), in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(reacting || !canReact)
                    .accessibilityLabel(reaction.kind.emoji).accessibilityValue(String(reaction.count))
                    .accessibilityAddTraits(reaction.isSelected ? .isSelected : [])
                    .accessibilityIdentifier("feed-comment-reaction-\(comment.id)-\(reaction.kind.rawValue)")
            }
        }.animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8), value: comment.reactions)
    }

    private var forwardButton: some View {
        Button(copy.text("Переслать", "Forward"), systemImage: "arrowshape.turn.up.right", action: forward)
            .accessibilityIdentifier("feed-comment-share-\(comment.id)")
    }

    @ViewBuilder private var actions: some View {
        Button(copy.text("Ответить", "Reply"), systemImage: "arrowshape.turn.up.left", action: reply)
            .accessibilityIdentifier("feed-comment-reply-\(comment.id)")
        Menu(copy.text("Реакция", "Reaction")) { reactionChoices }.disabled(reacting)
        forwardButton
        if !comment.body.isEmpty { Button(copy.text("Копировать текст", "Copy text"), systemImage: "doc.on.doc") { copyText() } }
        if store.canAcceptAnswer(post) {
            Button(post.acceptedAnswerID == comment.id ? copy.text("Снять отметку", "Unmark answer") : copy.text("Принять ответ", "Accept answer"), systemImage: "checkmark.seal") {
                Task { await store.acceptAnswer(postID: post.id, commentID: post.acceptedAnswerID == comment.id ? nil : comment.id) }
            }.disabled(store.isWorking).accessibilityIdentifier("feed-accept-answer-\(comment.id)")
        }
        if own {
            Button(copy.text("Изменить", "Edit"), systemImage: "pencil", action: edit).accessibilityIdentifier("feed-comment-edit-\(comment.id)")
            Button(copy.text("Удалить", "Delete"), systemImage: "trash", role: .destructive, action: delete).accessibilityIdentifier("feed-comment-delete-\(comment.id)")
        }
    }
    @ViewBuilder private var reactionChoices: some View {
        ForEach(FeedReactionKind.allCases) { kind in
            Button(kind.emoji) { react(comment.selectedReaction == kind ? nil : kind) }
                .accessibilityAddTraits(comment.selectedReaction == kind ? .isSelected : [])
                .accessibilityIdentifier("feed-comment-pick-reaction-\(kind.rawValue)")
        }
        if comment.selectedReaction != nil { Button(copy.text("Убрать реакцию", "Remove reaction")) { react(nil) } }
    }

    private func react(_ kind: FeedReactionKind?) {
        guard !reacting, canReact else { return }; reacting = true
        Task { _ = await store.setCommentReaction(postID: post.id, commentID: comment.id, reaction: kind); reacting = false }
    }
    private func copyText() {
        #if os(iOS)
        UIPasteboard.general.string = comment.body
        #elseif os(macOS)
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(comment.body, forType: .string)
        #endif
    }
}

/// A short message keeps its intrinsic width; only media asks for a wide bubble.
/// Bounded measurement avoids geometry state updates inside the lazy discussion.
private struct FeedCommentBubbleLayout: Layout {
    let expandsMedia: Bool
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let limit = max(1, min(320, proposal.width ?? 320))
        let ideal = content.sizeThatFits(.unspecified)
        let width = expandsMedia ? limit : min(limit, max(64, ideal.width))
        let fitted = content.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: fitted.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/// Single-line messages share their baseline with the timestamp. Multiline
/// text keeps a separate footer; it never reserves space by inserting spaces
/// into the user's text or lets metadata obscure the last line.
private struct FeedCommentTextTimeLayout: Layout {
    let canShareLine: Bool
    let isRightToLeft: Bool
    private struct Measurement {
        let size: CGSize
        let textWidth: CGFloat
        let timeOrigin: CGPoint
    }
    private func measure(_ proposal: ProposedViewSize, _ subviews: Subviews) -> Measurement {
        guard subviews.count == 2 else { return Measurement(size: .zero, textWidth: 0, timeOrigin: .zero) }
        let ideal = subviews[0].dimensions(in: .unspecified)
        let time = subviews[1].dimensions(in: .unspecified)
        let limit = max(1, proposal.width ?? min(320, ideal.width + 8 + time.width))
        if canShareLine && !isRightToLeft && ideal.width + 8 + time.width <= limit {
            let y = max(0, ideal[.lastTextBaseline] - time[.lastTextBaseline])
            return Measurement(size: CGSize(width: ideal.width + 8 + time.width, height: max(ideal.height, y + time.height)),
                               textWidth: ideal.width, timeOrigin: CGPoint(x: ideal.width + 8, y: y))
        }
        let text = subviews[0].dimensions(in: ProposedViewSize(width: limit, height: nil))
        let width = max(limit, time.width)
        return Measurement(size: CGSize(width: width, height: text.height + 2 + time.height), textWidth: limit,
                           timeOrigin: CGPoint(x: isRightToLeft ? 0 : max(0, width - time.width), y: text.height + 2))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        measure(proposal, subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let placement = measure(ProposedViewSize(width: bounds.width, height: nil), subviews)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: placement.textWidth, height: nil))
        subviews[1].place(at: CGPoint(x: bounds.minX + placement.timeOrigin.x, y: bounds.minY + placement.timeOrigin.y), proposal: .unspecified)
    }
}

struct FeedCommentEditView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: NexusFeedStore
    let comment: FeedComment
    @State private var text: String
    @State private var saving = false
    init(store: NexusFeedStore, comment: FeedComment) {
        self.store = store; self.comment = comment; _text = State(initialValue: comment.body)
    }
    private var copy: FeedCommentCopy { FeedCommentCopy(locale: locale) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(copy.text("Комментарий", "Comment"), text: $text, axis: .vertical)
                        .lineLimit(4...12).disabled(saving).accessibilityIdentifier("feed-comment-edit-field")
                } footer: {
                    Text(copy.text("Вложения и черновик нового комментария сохранятся.", "Attachments and your new comment draft will be kept."))
                }
                if text.count > 1_800 { Text("\(text.count)/2000").foregroundStyle(text.count > 2_000 ? .red : .secondary) }
                if let error = store.errorMessage { Text(FeedInterfaceCopy.systemMessage(error, locale: locale)).foregroundStyle(.red) }
            }
            .navigationTitle(copy.text("Изменить комментарий", "Edit comment")).feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(copy.text("Отмена", "Cancel")) { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy.text("Сохранить", "Save")) {
                        saving = true
                        Task { let saved = await store.editComment(postID: comment.postID, commentID: comment.id, body: text); saving = false; if saved { dismiss() } }
                    }.disabled(saving || text.count > 2_000 || (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && comment.ownedMedia.isEmpty && comment.sticker == nil))
                        .accessibilityIdentifier("feed-comment-edit-save")
                }
            }.interactiveDismissDisabled(saving)
        }
    }
}
