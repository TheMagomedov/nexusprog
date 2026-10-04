import NexusDesignSystem
import SwiftUI

struct FeedPostCardView: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

    var body: some View {
        Group {
            if isTimeline {
                postContent
                    .padding(.horizontal, 2).padding(.vertical, 18)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
                            .accessibilityHidden(true)
                    }
            } else {
                NexusLiquidPanel(cornerRadius: 28) { postContent.padding(18) }
            }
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
            VStack(alignment: .leading, spacing: 16) {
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
                            Text(post.title)
                                .font(.title3.weight(.bold))
                                .lineLimit(expanded ? nil : 3)
                        }
                        if !post.body.isEmpty {
                            Text(post.body)
                                .font(.body)
                                .lineLimit(expanded ? nil : 5)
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
                if !post.media.isEmpty {
                    FeedMediaCarouselView(store: store, media: post.media, title: post.title, caption: post.body)
                }
                if !post.tags.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Array(post.tags.enumerated()), id: \.offset) { _, tag in
                                Text("#\(tag)").font(.caption.weight(.medium))
                                    .foregroundStyle(isTimeline ? Color.secondary : NexusColor.electricBlue)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background((isTimeline ? Color.primary : NexusColor.electricBlue).opacity(0.05), in: Capsule())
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
                    if post.isIllustrative { Text(FeedInterfaceCopy.text("Пример", locale: locale)).font(.caption) }
                }
                .foregroundStyle(.secondary)
                if !isTimeline { Divider().overlay(NexusColor.separator) }
                actionRow
            }
    }

    private var authorRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Button(action: author) {
                HStack(spacing: 10) {
                    FeedAvatarView(name: post.community?.name ?? post.author.name, accent: post.category.feedAccent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(post.community?.name ?? post.author.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        if post.community != nil {
                            Text(post.author.name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        }
                        FeedTimestamp(date: post.createdAt)
                            .font(.caption).foregroundStyle(.secondary)
                        if post.editedAt != nil {
                            Text(FeedInterfaceCopy.text("Изменено", locale: locale)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(post.community.map { "\($0.name). \(FeedInterfaceCopy.text("Автор", locale: locale)): \(post.author.name)" }
                                 ?? "\(FeedInterfaceCopy.text("Автор", locale: locale)): \(post.author.name)")
            .accessibilityIdentifier("feed-post-author-\(post.id)")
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

    private var actionRow: some View {
        HStack(spacing: 4) {
            action(symbol: post.isLiked ? "heart.fill" : "heart",
                   title: post.isLiked ? FeedInterfaceCopy.text("Убрать отметку нравится", locale: locale) : FeedInterfaceCopy.text("Нравится", locale: locale),
                   count: post.likeCount, active: post.isLiked, tint: .red, feedback: likeFeedback,
                   identifier: "feed-like-\(post.id)") {
                guard !isChangingReaction else { return }
                isChangingReaction = true
                Task { @MainActor in
                    defer { isChangingReaction = false }
                    // A press is immediate; the success bounce follows the
                    // durable mutation, never a failed write or a reload.
                    if await store.toggleLike(post), !Task.isCancelled {
                        likeFeedback += 1
                    }
                }
            }
            action(symbol: "bubble", title: FeedInterfaceCopy.text("Комментарии", locale: locale), count: post.commentCount,
                   identifier: "feed-comments-\(post.id)", perform: open)
            Spacer(minLength: 0)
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
            action(symbol: "paperplane", title: FeedInterfaceCopy.text("Поделиться в чате", locale: locale), identifier: "feed-share-\(post.id)") {
                share(post.shareExcerpt)
            }
        }
        .disabled(store.isWorking || isChangingReaction)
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

struct FeedMediaCarouselView: View {
    @Environment(\.locale) private var locale
    let store: NexusFeedStore
    let media: [FeedMedia]
    let title: String
    let caption: String
    @State private var selectedMedia: FeedMedia?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                ForEach(Array(media.enumerated()), id: \.element.id) { index, item in
                    Button { selectedMedia = item } label: {
                        FeedMediaTileView(store: store, media: item)
                            .containerRelativeFrame(.horizontal)
                            .frame(height: 240)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                            .overlay(alignment: .topTrailing) {
                                if media.count > 1 {
                                    Text("\(index + 1) / \(media.count)")
                                        .font(.caption.weight(.semibold)).monospacedDigit()
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(.regularMaterial, in: Capsule())
                                        .padding(10)
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 20))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(locale.language.languageCode?.identifier == "en"
                                        ? "Open photo \(index + 1) of \(media.count)"
                                        : "Открыть фотографию \(index + 1) из \(media.count)")
                    .accessibilityHint(FeedInterfaceCopy.text("Показать фотографию целиком", locale: locale))
                    .accessibilityIdentifier("feed-photo-open-\(item.id)")
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .sheet(item: $selectedMedia) { selected in
            FeedMediaViewerView(store: store, media: media, initialMediaID: selected.id,
                                title: title, caption: caption)
        }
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
                guard !Task.isCancelled else { return }
                url = loaded
            }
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
