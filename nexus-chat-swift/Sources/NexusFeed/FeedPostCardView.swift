import NexusDesignSystem
import SwiftUI

struct FeedPostCardView: View {
    @Bindable var store: NexusFeedStore
    let post: FeedPost
    var expanded = false
    let open: () -> Void
    let author: () -> Void
    let share: @MainActor (String) -> Void
    let report: () -> Void
    let collect: () -> Void
    var edit: (() -> Void)?
    @State private var confirmsDeletion = false

    var body: some View {
        NexusLiquidPanel(cornerRadius: 28) {
            VStack(alignment: .leading, spacing: 16) {
                authorRow
                if post.kind == .question {
                    Label(post.acceptedAnswerID == nil ? "Вопрос сообществу" : "Ответ найден",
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
                        if !expanded {
                            Text("Открыть публикацию").font(.subheadline.weight(.semibold))
                                .foregroundStyle(NexusColor.electricBlue)
                        }
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("feed-post-open-\(post.id)")
                if !post.media.isEmpty {
                    FeedMediaCarouselView(store: store, media: post.media, title: post.title, caption: post.body)
                }
                if !post.tags.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Array(post.tags.enumerated()), id: \.offset) { _, tag in
                                Text("#\(tag)").font(.caption.weight(.medium))
                                    .foregroundStyle(NexusColor.electricBlue)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(NexusColor.electricBlue.opacity(0.07), in: Capsule())
                            }
                        }
                    }.scrollIndicators(.hidden)
                }
                HStack(spacing: 8) {
                    Text(post.category.title).font(.caption.weight(.medium))
                    if post.isCuratorPick {
                        Label("Выбор редакции", systemImage: "star.fill").font(.caption)
                    }
                    Spacer(minLength: 0)
                    if post.isIllustrative { Text("Пример").font(.caption) }
                }
                .foregroundStyle(.secondary)
                Divider().overlay(NexusColor.separator)
                actionRow
            }
            .padding(18)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed-post-\(post.id)")
        .confirmationDialog("Удалить публикацию?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button("Удалить публикацию", role: .destructive) {
                Task { await store.perform(.deleteOwnPost(postID: post.id)) }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Она исчезнет из ленты и сохранённых подборок.")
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
                        Text(post.createdAt, style: .relative)
                            .font(.caption).foregroundStyle(.secondary)
                        if post.editedAt != nil {
                            Text("Изменено").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(post.community.map { "\($0.name). Автор: \(post.author.name)" }
                                 ?? "Автор: \(post.author.name)")
            .accessibilityIdentifier("feed-post-author-\(post.id)")
            Menu {
                if post.author.id != store.context.userID {
                    Button(post.isFollowingAuthor ? "Отписаться от автора" : "Подписаться на автора",
                           systemImage: post.isFollowingAuthor ? "person.badge.minus" : "person.badge.plus") {
                        Task { await store.toggleFollow(post) }
                    }
                }
                if let community = post.community {
                    let following = store.preferences.followedCommunityIDs.contains(community.id)
                    Button(following ? "Отписаться от сообщества" : "Подписаться на сообщество", systemImage: "person.3") {
                        Task { await store.perform(.setFollowingCommunity(communityID: community.id, value: !following)) }
                    }
                    .accessibilityIdentifier("feed-community-follow-menu-\(community.id)")
                }
                if post.author.id == store.context.userID {
                    if let edit {
                        Button("Изменить публикацию", systemImage: "pencil", action: edit)
                            .accessibilityIdentifier("feed-edit-\(post.id)")
                    }
                    Button("Удалить публикацию", systemImage: "trash", role: .destructive) { confirmsDeletion = true }
                        .accessibilityIdentifier("feed-delete-\(post.id)")
                }
                Button("В подборку", systemImage: "folder.badge.plus", action: collect)
                Button("Скрыть публикацию", systemImage: "eye.slash") {
                    Task { await store.setHidden(post, value: true) }
                }
                Button("Мне не интересно", systemImage: "hand.thumbsdown") {
                    Task { await store.setNotInterested(post, value: true) }
                }
                if store.canCurate(post) {
                    Button(post.isCuratorPick ? "Убрать из выбора редакции" : "В выбор редакции", systemImage: "star") {
                        Task { await store.perform(.setCuratorPick(postID: post.id, value: !post.isCuratorPick)) }
                    }
                }
                Button("Пожаловаться", systemImage: "flag", role: .destructive, action: report)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Действия с публикацией")
            .accessibilityIdentifier("feed-post-menu-\(post.id)")
        }
    }

    private var actionRow: some View {
        HStack(spacing: 4) {
            action(symbol: post.isLiked ? "heart.fill" : "heart",
                   title: post.isLiked ? "Убрать отметку нравится" : "Нравится",
                   count: post.likeCount, active: post.isLiked, identifier: "feed-like-\(post.id)") {
                Task { await store.toggleLike(post) }
            }
            action(symbol: "bubble", title: "Комментарии", count: post.commentCount,
                   identifier: "feed-comments-\(post.id)", perform: open)
            Spacer(minLength: 0)
            action(symbol: post.isSaved ? "bookmark.fill" : "bookmark",
                   title: post.isSaved ? "Убрать из сохранённого" : "Сохранить",
                   active: post.isSaved, identifier: "feed-save-\(post.id)") {
                Task { await store.toggleSave(post) }
            }
            action(symbol: "paperplane", title: "Поделиться в чате", identifier: "feed-share-\(post.id)") {
                share(post.shareExcerpt)
            }
        }
        .disabled(store.isWorking)
    }

    private func action(symbol: String, title: String, count: Int? = nil, active: Bool = false,
                        identifier: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 20))
                if let count { Text(count.formatted()).font(.caption.weight(.semibold)).monospacedDigit() }
            }
            .foregroundStyle(active ? NexusColor.electricBlue : Color.secondary)
            .frame(minWidth: 48, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(title)
        .accessibilityValue(count.map(String.init) ?? "")
        .accessibilityIdentifier(identifier)
    }
}

struct FeedMediaCarouselView: View {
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
                    .accessibilityLabel("Открыть фотографию \(index + 1) из \(media.count)")
                    .accessibilityHint("Показать фотографию целиком")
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
