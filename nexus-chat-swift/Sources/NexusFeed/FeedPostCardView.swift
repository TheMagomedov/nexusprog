import NexusDesignSystem
import SwiftUI

struct FeedPostCardView: View {
    @Environment(\.locale) private var locale
    @Environment(\.nexusFeedForward) private var onForward
    @FeedReduceMotion private var reduceMotion
    @Bindable var store: NexusFeedStore
    let post: FeedPost
    var expanded = false
    var isTimeline = false
    let open: () -> Void
    let author: () -> Void
    let share: @MainActor (String) -> Void
    let report: () -> Void
    let collect: () -> Void
    var edit: (() -> Void)?
    @State private var confirmsDeletion = false
    @State private var likeFeedback = 0
    @State private var saveFeedback = 0
    @State private var isChangingReaction = false
    @State private var showsFullText = false
    @State private var showsReactionPicker = false
    @State private var selectedTag: FeedTagRoute?
    @State private var photoLikeFeedback = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var bodyIsExpanded: Bool { expanded || showsFullText }
    private var hasMoreText: Bool { post.body.count > 180 || post.body.filter { $0 == "\n" }.count > 4 }
    private func copy(_ ru: String, _ en: String) -> String { locale.language.languageCode?.identifier == "ru" ? ru : en }

    var body: some View {
        Group {
            if isTimeline {
                postContent
                    .padding(.horizontal, 2).padding(.vertical, 12)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
                            .accessibilityHidden(true)
                    }
            } else {
                FeedGroupedPanel { postContent.padding(18) }
            }
        }
        .sheet(item: $selectedTag) { tag in
            FeedFilteredPostsView(store: store, query: FeedQuery(tag: tag.value), title: "#" + tag.value, onShare: share)
        }
        .popover(isPresented: $showsReactionPicker, arrowEdge: .bottom) {
            FeedReactionPicker(selected: post.selectedReaction) { reaction in
                showsReactionPicker = false
                changeReaction(reaction)
            }
            .presentationCompactAdaptation(.popover)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed-post-\(post.id)")
        .confirmationDialog(FeedInterfaceCopy.text("Удалить публикацию?", locale: locale), isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button(FeedInterfaceCopy.text("Удалить публикацию", locale: locale), role: .destructive) {
                Task { await store.perform(.deleteOwnPost(postID: post.id)) }
            }
            Button(FeedInterfaceCopy.text("Отмена", locale: locale), role: .cancel) {}
        } message: {
            Text(FeedInterfaceCopy.text("Она исчезнет из ленты и сохранённых подборок.", locale: locale))
        }
    }

    private var postContent: some View {
            VStack(alignment: .leading, spacing: 12) {
                authorRow
                if post.kind == .question {
                    Label(post.acceptedAnswerID == nil ? FeedInterfaceCopy.text("Вопрос сообществу", locale: locale) : FeedInterfaceCopy.text("Ответ найден", locale: locale),
                          systemImage: post.acceptedAnswerID == nil ? "questionmark.bubble.fill" : "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(post.acceptedAnswerID == nil ? NexusColor.electricBlue : NexusColor.success)
                }
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 9) {
                        if !post.title.isEmpty {
                            FeedHighlightedText(text: post.title, query: store.searchText)
                                .font(.title3.weight(.semibold))
                                .lineLimit(bodyIsExpanded ? nil : 2)
                        }
                        if !post.body.isEmpty {
                            Group {
                                if let entities = post.serverTextEntities { Text(serverBody(entities)) }
                                else if store.searchText.isEmpty { FeedFormattedText(text: post.body) }
                                else { FeedHighlightedText(text: post.body, query: store.searchText) }
                            }.font(.body).lineLimit(bodyIsExpanded ? nil : 6)
                        }
                        if !expanded && !isTimeline {
                            Text(FeedInterfaceCopy.text("Открыть публикацию", locale: locale)).font(.subheadline.weight(.semibold))
                                .foregroundStyle(NexusColor.electricBlue)
                        }
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(FeedInterfaceCopy.text("Открыть публикацию", locale: locale))
                .accessibilityIdentifier("feed-post-open-\(post.id)")
                if !expanded && hasMoreText {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { showsFullText.toggle() }
                    } label: {
                        Text(showsFullText ? copy("Свернуть", "Show less") : copy("Ещё", "More"))
                            .font(.subheadline.weight(.medium)).foregroundStyle(NexusColor.electricBlue)
                            .frame(minWidth: 44, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("feed-expand-\(post.id)")
                }
                if !post.media.isEmpty {
                    FeedAdaptiveMediaGrid(store: store, media: post.media, title: post.title, caption: post.body) {
                        guard store.canReact(to: post), !isChangingReaction else { return }
                        if post.selectedReaction != .heart { changeReaction(.heart, fromMedia: true) }
                        else if !reduceMotion { photoLikeFeedback += 1 }
                    }
                    .overlay { FeedPhotoLikeFeedback(trigger: photoLikeFeedback) }
                }
                if post.poll != nil { FeedPollView(store: store, post: post).disabled(store.storageMode == .serverReadOnly) }
                if !post.tags.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Array(post.tags.enumerated()), id: \.offset) { _, tag in
                                Button { selectedTag = FeedTagRoute(value: tag) } label: {
                                    Text("#\(tag)").font(.caption.weight(.medium))
                                        .foregroundStyle(NexusColor.electricBlue)
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(NexusColor.electricBlue.opacity(0.055), in: Capsule())
                                        .frame(minHeight: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityIdentifier("feed-tag-\(tag)")
                            }
                        }
                    }.scrollIndicators(.hidden)
                }
                HStack(spacing: 8) {
                    Text(FeedInterfaceCopy.text(post.category.title, locale: locale)).font(.caption.weight(.medium))
                    if post.isCuratorPick {
                        Label(FeedInterfaceCopy.text("Выбор редакции", locale: locale), systemImage: "star.fill").font(.caption)
                    }
                    Spacer(minLength: 0)

                }
                .foregroundStyle(.secondary)
                if !isTimeline { Divider().overlay(NexusColor.separator) }
                if post.reactions.contains(where: { $0.kind != .heart && $0.count > 0 }) {
                    reactionSummary
                }
                actionRow
            }
    }

    private var authorRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Button(action: author) {
                HStack(spacing: 10) {
                    FeedAvatarView(name: post.sourceName, accent: post.category.feedAccent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(post.sourceName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        if post.community != nil, post.sourceName != post.author.name {
                            Text(post.author.name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 5) {
                            FeedTimestamp(date: post.createdAt)
                            if post.editedAt != nil { Text("· " + copy("изменено", "edited")) }
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(post.community.flatMap { $0.name.isEmpty ? nil : $0 }.map { "\($0.name). \(FeedInterfaceCopy.text("Автор", locale: locale)): \(post.author.name)" }
                                 ?? "\(FeedInterfaceCopy.text("Автор", locale: locale)): \(post.author.name)")
            .accessibilityIdentifier("feed-post-author-\(post.id)")
            if store.storageMode != .serverReadOnly {
            Menu {
                if post.author.id != store.context.userID {
                    Button(post.isFollowingAuthor ? FeedInterfaceCopy.text("Отписаться от автора", locale: locale) : FeedInterfaceCopy.text("Подписаться на автора", locale: locale),
                           systemImage: post.isFollowingAuthor ? "person.badge.minus" : "person.badge.plus") {
                        Task { await store.toggleFollow(post) }
                    }
                }
                if let community = post.community {
                    let following = store.preferences.followedCommunityIDs.contains(community.id)
                    Button(following ? FeedInterfaceCopy.text("Отписаться от сообщества", locale: locale) : FeedInterfaceCopy.text("Подписаться на сообщество", locale: locale), systemImage: "person.3") {
                        Task { await store.perform(.setFollowingCommunity(communityID: community.id, value: !following)) }
                    }
                    .accessibilityIdentifier("feed-community-follow-menu-\(community.id)")
                }
                if post.author.id == store.context.userID {
                    if let edit {
                        Button(FeedInterfaceCopy.text("Изменить публикацию", locale: locale), systemImage: "pencil", action: edit)
                            .accessibilityIdentifier("feed-edit-\(post.id)")
                    }
                    Button(FeedInterfaceCopy.text("Удалить публикацию", locale: locale), systemImage: "trash", role: .destructive) { confirmsDeletion = true }
                        .accessibilityIdentifier("feed-delete-\(post.id)")
                }
                Button(FeedInterfaceCopy.text("В подборку", locale: locale), systemImage: "folder.badge.plus", action: collect)
                Button(FeedInterfaceCopy.text("Скрыть публикацию", locale: locale), systemImage: "eye.slash") {
                    Task { await store.setHidden(post, value: true) }
                }
                Button(FeedInterfaceCopy.text("Мне не интересно", locale: locale), systemImage: "hand.thumbsdown") {
                    Task { await store.setNotInterested(post, value: true) }
                }
                if store.canCurate(post) {
                    Button(post.isCuratorPick ? FeedInterfaceCopy.text("Убрать из выбора редакции", locale: locale) : FeedInterfaceCopy.text("В выбор редакции", locale: locale), systemImage: "star") {
                        Task { await store.perform(.setCuratorPick(postID: post.id, value: !post.isCuratorPick)) }
                    }
                }
                Button(FeedInterfaceCopy.text("Пожаловаться", locale: locale), systemImage: "flag", role: .destructive, action: report)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(FeedInterfaceCopy.text("Действия с публикацией", locale: locale))
            .accessibilityIdentifier("feed-post-menu-\(post.id)")
            }
        }
    }

    @ViewBuilder private var actionRow: some View {
        if store.storageMode == .serverReadOnly && !store.canReact(to: post) && !store.canBookmark(post) {
            HStack(spacing: 16) {
                Label(String(post.likeCount), systemImage: post.isLiked ? "heart.fill" : "heart")
                    .accessibilityLabel(copy("Отметки «Нравится»: ", "Likes: ") + String(post.likeCount))
                action(symbol: "bubble", title: FeedInterfaceCopy.text("Комментарии", locale: locale), count: post.commentCount,
                       identifier: "feed-comments-\(post.id)", perform: open)
                if post.isSaved { Image(systemName: "bookmark.fill").accessibilityLabel(copy("Сохранено", "Saved")) }
            }.foregroundStyle(.secondary)
        } else {
            interactiveActionRow
        }
    }

    private func serverBody(_ entities: [FeedServerTextEntity]) -> AttributedString {
        let text = post.body
        var result = AttributedString(text)
        let scalars = text.unicodeScalars
        for entity in entities {
            guard entity.offset >= 0, entity.length > 0,
                  let start = scalars.index(scalars.startIndex, offsetBy: entity.offset, limitedBy: scalars.endIndex),
                  let end = scalars.index(start, offsetBy: entity.length, limitedBy: scalars.endIndex),
                  let lower = AttributedString.Index(start, within: result), let upper = AttributedString.Index(end, within: result)
            else { continue }
            let range = lower..<upper
            switch entity.type {
            case "bold": result[range].inlinePresentationIntent = .stronglyEmphasized
            case "italic": result[range].inlinePresentationIntent = .emphasized
            case "code": result[range].inlinePresentationIntent = .code
            case "link": result[range].link = entity.url.flatMap(URL.init(string:))
            default: break
            }
        }
        return result
    }

    private var interactiveActionRow: some View {
        HStack(spacing: 4) {
            if store.canReact(to: post) {
                likeReaction
            } else {
                Label(String(post.likeCount), systemImage: post.isLiked ? "heart.fill" : "heart")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(copy("Отметки «Нравится»: ", "Likes: ") + String(post.likeCount))
            }
            action(symbol: "bubble", title: FeedInterfaceCopy.text("Комментарии", locale: locale), count: post.commentCount,
                   identifier: "feed-comments-\(post.id)", perform: open)
            Spacer(minLength: 0)
            if store.canBookmark(post) {
                action(symbol: post.isSaved ? "bookmark.fill" : "bookmark",
                       title: post.isSaved ? FeedInterfaceCopy.text("Убрать из сохранённого", locale: locale) : FeedInterfaceCopy.text("Сохранить", locale: locale),
                       active: post.isSaved, tint: NexusColor.electricBlue, feedback: saveFeedback,
                       identifier: "feed-save-\(post.id)") {
                    guard !isChangingReaction else { return }
                    isChangingReaction = true
                    Task { @MainActor in
                        defer { isChangingReaction = false }
                        if await store.toggleSave(post), !Task.isCancelled {
                            saveFeedback += 1
                        }
                    }
                }
            } else if post.isSaved {
                Image(systemName: "bookmark.fill").foregroundStyle(.secondary).accessibilityLabel(copy("Сохранено", "Saved"))
            }
            if store.storageMode == .local || (store.permitsServerForward && post.serverPostRevision != nil) {
                action(symbol: "arrowshape.turn.up.right", title: FeedInterfaceCopy.text("Поделиться в чате", locale: locale), identifier: "feed-share-\(post.id)") {
                    forwardPost()
                }
            }
        }
        .disabled(store.isWorking || isChangingReaction)
    }

    private var likeReaction: some View {
        Button {
            guard !showsReactionPicker else { return }
            changeReaction(post.selectedReaction == .heart ? nil : .heart)
        } label: {
            HStack(spacing: 5) {
                actionSymbol(post.isLiked ? "heart.fill" : "heart", tint: .red, feedback: likeFeedback)
                Text(post.likeCount.formatted()).font(.caption.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(post.isLiked ? NexusColor.electricBlue : .secondary)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 10).frame(minHeight: 30)
            .background(post.isLiked ? NexusColor.electricBlue.opacity(0.12) : Color.primary.opacity(0.055), in: Capsule())
            .overlay { Capsule().strokeBorder(post.isLiked ? NexusColor.electricBlue.opacity(0.18) : .clear, lineWidth: 0.5) }
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: post.isLiked)
            .frame(minWidth: 48, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(FeedReactionPressStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(post.isLiked ? FeedInterfaceCopy.text("Убрать отметку нравится", locale: locale) : FeedInterfaceCopy.text("Нравится", locale: locale))
        .accessibilityValue(String(post.likeCount))
        .accessibilityAddTraits(post.isLiked ? .isSelected : [])
        .accessibilityIdentifier("feed-like-\(post.id)")
        .onLongPressGesture(minimumDuration: 0.35) { showsReactionPicker = true }
        .accessibilityAction(named: Text(copy("Выбрать реакцию", "Choose reaction"))) { showsReactionPicker = true }
    }

    private var reactionSummary: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(post.reactions.filter { $0.count > 0 }) { reaction in
                    Button { changeReaction(reaction.isSelected ? nil : reaction.kind) } label: {
                        HStack(spacing: 4) {
                            Text(reaction.kind.emoji)
                            Text(reaction.count.formatted()).monospacedDigit().contentTransition(.numericText())
                        }.font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 5)
                            .background(reaction.isSelected ? NexusColor.electricBlue.opacity(0.12) : Color.primary.opacity(0.055), in: Capsule())
                            .frame(minHeight: 44)
                    }.buttonStyle(.plain).disabled(!store.canReact(to: post) || isChangingReaction || store.isWorking)
                        .accessibilityAddTraits(reaction.isSelected ? .isSelected : [])
                        .accessibilityIdentifier("feed-reaction-\(post.id)-\(reaction.kind.rawValue)")
                }
            }
        }.scrollIndicators(.hidden)
    }

    private func forwardPost() {
        guard let post = store.visiblePost(id: post.id) else { return }
        if let onForward { onForward(.post(post, context: store.context, locale: locale)) }
        else if store.storageMode == .local { share(post.shareExcerpt) }
    }

    private func changeReaction(_ reaction: FeedReactionKind?, fromMedia: Bool = false) {
        guard store.canReact(to: post), !isChangingReaction else { return }
        isChangingReaction = true
        Task { @MainActor in
            defer { isChangingReaction = false }
            if await store.setReaction(postID: post.id, reaction: reaction), !Task.isCancelled {
                likeFeedback += 1
                if fromMedia && !reduceMotion { photoLikeFeedback += 1 }
            }
        }
    }

    private func action(symbol: String, title: String, count: Int? = nil, active: Bool = false,
                        tint: Color = .secondary, feedback: Int = 0,
                        identifier: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 6) {
                actionSymbol(symbol, tint: tint, feedback: feedback)
                if let count {
                    Text(count.formatted()).font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 48, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(title)
        .accessibilityValue(count.map(String.init) ?? "")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func actionSymbol(_ name: String, tint: Color, feedback: Int) -> some View {
        let image = Image(systemName: name).font(.system(size: 20)).foregroundStyle(tint)
        if reduceMotion {
            image
        } else {
            image.symbolEffect(.bounce, options: .speed(1.5), value: feedback)
        }
    }
}

private struct FeedReactionPressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

struct FeedMediaCarouselView: View {
    let store: NexusFeedStore
    let media: [FeedMedia]
    let title: String
    let caption: String

    var body: some View {
        FeedAdaptiveMediaGrid(store: store, media: media, title: title, caption: caption)
    }
}

struct FeedMediaTileView: View {
    let store: NexusFeedStore
    let media: FeedMedia
    var contentMode: ContentMode = .fill
    var maximumPixelSize = 960
    @State private var url: URL?

    var body: some View {
        FeedLocalImageView(url: url, contentMode: contentMode, maximumPixelSize: maximumPixelSize)
            .task(id: media.id) {
                let loaded = await store.mediaURL(media)
                guard !Task.isCancelled, !store.isRevoked else { return }
                url = loaded
            }
            .onChange(of: store.isRevoked) { _, revoked in if revoked { url = nil } }
    }
}

extension FeedCategory {
    var feedAccent: Color {
        switch self {
        case .technology: NexusColor.electricBlue
        case .design: NexusColor.violet
        case .life: NexusColor.success
        case .questions: NexusColor.electricBlue
        }
    }
    var feedSymbol: String {
        switch self {
        case .technology: "cpu"
        case .design: "paintpalette"
        case .life: "leaf"
        case .questions: "questionmark.bubble"
        }
    }
}

extension FeedPost {
    var shareExcerpt: String {
        (["\(author.name) · Nexus", title, String(body.prefix(1_200))]
            .filter { !$0.isEmpty }).joined(separator: "\n\n")
    }
}
