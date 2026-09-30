#if DEBUG
import Foundation
import NexusDesignSystem
import NexusDomain
import SwiftUI

// MARK: - Preview-only catalog

private struct MessagePresentationPreviewModel: Identifiable {
    enum Content {
        case text(String)
        case reply(author: String, excerpt: String, text: String)
        case forwarded(source: String, text: String)
        case voice(MessageVoicePreview)
        case file(MessageFilePreview)
        case contact(MessageContactCard)
        case photo
        case album(itemCount: Int)
        case location(MessageLocationCard)
        case poll(MessagePollPreview)
        case sticker
        case roundVideo
    }

    let id: String
    let direction: NexusMessageBubbleDirection
    let groupPosition: NexusMessageGroupPosition
    let timestamp: Date
    let deliveryState: MessageDeliveryState
    let content: Content
    let senderName: String?
    let senderRole: String?
    let avatarInitials: String?
    let reservesAvatarSpace: Bool
    let reactions: [MessageReaction]

    init(
        id: String,
        direction: NexusMessageBubbleDirection,
        groupPosition: NexusMessageGroupPosition = .single,
        timestamp: Date = MessagePresentationPreviewCatalog.baseDate,
        deliveryState: MessageDeliveryState = .read,
        content: Content,
        senderName: String? = nil,
        senderRole: String? = nil,
        avatarInitials: String? = nil,
        reservesAvatarSpace: Bool = false,
        reactions: [MessageReaction] = []
    ) {
        self.id = id
        self.direction = direction
        self.groupPosition = groupPosition
        self.timestamp = timestamp
        self.deliveryState = deliveryState
        self.content = content
        self.senderName = senderName
        self.senderRole = senderRole
        self.avatarInitials = avatarInitials
        self.reservesAvatarSpace = reservesAvatarSpace
        self.reactions = reactions
    }
}

private struct MessageVoicePreview {
    let elapsed: String
    let duration: String
    let playbackRate: String
    let playedFraction: Double
    let isUnheard: Bool
    let samples: [CGFloat]
}

private struct MessageFilePreview {
    let name: String
    let details: String
    let progress: Double?
}

private struct MessagePollPreview {
    enum State {
        case beforeVote
        case afterVote(
            selectedIndex: Int,
            percentages: [Double],
            voteCount: Int
        )
    }

    let card: MessagePollCard
    let state: State
}

private enum MessagePresentationPreviewCatalog {
    static let baseDate = Date(timeIntervalSinceReferenceDate: 804_558_540)

    static let incomingShort = MessagePresentationPreviewModel(
        id: "incoming-short",
        direction: .incoming,
        deliveryState: .delivered,
        content: .text("Привет! Уже на месте.")
    )

    static let outgoingShort = MessagePresentationPreviewModel(
        id: "outgoing-short",
        direction: .outgoing,
        timestamp: baseDate.addingTimeInterval(60),
        content: .text("Да, буду через пять минут.")
    )

    static let longText = MessagePresentationPreviewModel(
        id: "long-text",
        direction: .incoming,
        timestamp: baseDate.addingTimeInterval(120),
        content: .text(
            """
            Макет сообщений уже можно проверить. Длинный текст переносится \
            по ширине пузыря, а ссылка https://nexus.chat и время остаются \
            читаемыми при любом размере текста.
            """
        )
    )

    static let groupedMessages = [
        MessagePresentationPreviewModel(
            id: "group-first",
            direction: .incoming,
            groupPosition: .first,
            timestamp: baseDate.addingTimeInterval(180),
            deliveryState: .delivered,
            content: .text("Посмотри новую геометрию."),
            senderName: "Марина",
            senderRole: "Admin",
            reservesAvatarSpace: true
        ),
        MessagePresentationPreviewModel(
            id: "group-middle",
            direction: .incoming,
            groupPosition: .middle,
            timestamp: baseDate.addingTimeInterval(205),
            deliveryState: .delivered,
            content: .text("Пузырь плотно облегает текст."),
            reservesAvatarSpace: true
        ),
        MessagePresentationPreviewModel(
            id: "group-last",
            direction: .incoming,
            groupPosition: .last,
            timestamp: baseDate.addingTimeInterval(230),
            deliveryState: .delivered,
            content: .text("А хвостик остаётся только у последнего."),
            avatarInitials: "М",
            reservesAvatarSpace: true
        ),
    ]

    static let reply = MessagePresentationPreviewModel(
        id: "reply",
        direction: .outgoing,
        timestamp: baseDate.addingTimeInterval(300),
        content: .reply(
            author: "Александра",
            excerpt: "Встречаемся у главного входа",
            text: "Хорошо, я напишу, когда подъеду."
        )
    )

    static let forwarded = MessagePresentationPreviewModel(
        id: "forwarded",
        direction: .incoming,
        timestamp: baseDate.addingTimeInterval(360),
        deliveryState: .delivered,
        content: .forwarded(
            source: "Nexus Design Lab",
            text: "Новая система сообщений готова к просмотру."
        )
    )

    static let voice = MessagePresentationPreviewModel(
        id: "voice",
        direction: .incoming,
        timestamp: baseDate.addingTimeInterval(420),
        deliveryState: .delivered,
        content: .voice(MessageVoicePreview(
            elapsed: "0:18",
            duration: "0:42",
            playbackRate: "1×",
            playedFraction: 0.43,
            isUnheard: true,
            samples: [
                0.25, 0.48, 0.74, 0.38, 0.91, 0.55, 0.31, 0.68,
                0.84, 0.42, 0.61, 0.95, 0.52, 0.35, 0.77, 0.46,
                0.88, 0.58, 0.29, 0.64, 0.81, 0.49, 0.72, 0.36,
            ]
        ))
    )

    static let file = MessagePresentationPreviewModel(
        id: "file",
        direction: .outgoing,
        timestamp: baseDate.addingTimeInterval(480),
        deliveryState: .accepted,
        content: .file(MessageFilePreview(
            name: "Nexus UI Guide.pdf",
            details: "PDF · 2,4 МБ",
            progress: 0.68
        ))
    )

    static let contact = MessagePresentationPreviewModel(
        id: "contact",
        direction: .incoming,
        timestamp: baseDate.addingTimeInterval(540),
        deliveryState: .delivered,
        content: .contact(MessageContactCard(
            displayName: "Анна Соколова",
            phones: ["+7 999 123-45-67"],
            emails: ["anna@nexus.chat"]
        ))
    )

    static let photo = MessagePresentationPreviewModel(
        id: "photo",
        direction: .outgoing,
        timestamp: baseDate.addingTimeInterval(600),
        content: .photo
    )

    static let album = MessagePresentationPreviewModel(
        id: "album",
        direction: .incoming,
        timestamp: baseDate.addingTimeInterval(660),
        deliveryState: .delivered,
        content: .album(itemCount: 6)
    )

    static let location = MessagePresentationPreviewModel(
        id: "location",
        direction: .outgoing,
        timestamp: baseDate.addingTimeInterval(720),
        content: .location(MessageLocationCard(
            name: "Парк Горького",
            address: "Крымский Вал, 9",
            latitude: 55.7298,
            longitude: 37.6014,
            isLive: false
        ))
    )

    static let pollBefore = MessagePresentationPreviewModel(
        id: "poll-before",
        direction: .incoming,
        timestamp: baseDate.addingTimeInterval(780),
        deliveryState: .delivered,
        content: .poll(MessagePollPreview(
            card: MessagePollCard(
                question: "Когда созвонимся?",
                options: ["Сегодня в 18:00", "Завтра утром", "Завтра вечером"],
                allowsMultipleAnswers: false,
                isAnonymous: true
            ),
            state: .beforeVote
        ))
    )

    static let pollAfter = MessagePresentationPreviewModel(
        id: "poll-after",
        direction: .outgoing,
        timestamp: baseDate.addingTimeInterval(840),
        content: .poll(MessagePollPreview(
            card: MessagePollCard(
                question: "Какой вариант выбираем?",
                options: ["Компактный", "Просторный", "Системный"],
                allowsMultipleAnswers: false,
                isAnonymous: false
            ),
            state: .afterVote(
                selectedIndex: 0,
                percentages: [0.62, 0.23, 0.15],
                voteCount: 13
            )
        ))
    )

    static let sticker = MessagePresentationPreviewModel(
        id: "sticker",
        direction: .incoming,
        timestamp: baseDate.addingTimeInterval(900),
        deliveryState: .delivered,
        content: .sticker
    )

    static let roundVideo = MessagePresentationPreviewModel(
        id: "round-video",
        direction: .outgoing,
        timestamp: baseDate.addingTimeInterval(960),
        content: .roundVideo
    )

    static let reactions = MessagePresentationPreviewModel(
        id: "reactions",
        direction: .outgoing,
        timestamp: baseDate.addingTimeInterval(1_020),
        content: .text("Реакции остаются рядом с сообщением."),
        reactions: [
            MessageReaction(emoji: "❤️", count: 12, isMine: true),
            MessageReaction(emoji: "👍", count: 4, isMine: false),
            MessageReaction(emoji: "⭐️", count: 2, isMine: false),
        ]
    )

    static let failed = MessagePresentationPreviewModel(
        id: "failed",
        direction: .outgoing,
        timestamp: baseDate.addingTimeInterval(1_080),
        deliveryState: .failed,
        content: .text("Не удалось отправить сообщение")
    )
}

// MARK: - Gallery

private struct MessagePresentationPreviewGallery: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                galleryHeader

                section("Короткий текст") {
                    VStack(spacing: NexusMessageMetrics.differentGroupSpacing) {
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.incomingShort
                        )
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.outgoingShort
                        )
                    }
                }

                section("Длинный текст и ссылка") {
                    MessagePresentationPreviewRow(
                        model: MessagePresentationPreviewCatalog.longText
                    )
                }

                section("Группа · first / middle / last") {
                    VStack(spacing: NexusMessageMetrics.sameGroupSpacing) {
                        ForEach(
                            MessagePresentationPreviewCatalog.groupedMessages
                        ) { model in
                            MessagePresentationPreviewRow(model: model)
                        }
                    }
                }

                section("Ответ и пересылка") {
                    VStack(spacing: NexusMessageMetrics.differentGroupSpacing) {
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.reply
                        )
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.forwarded
                        )
                    }
                }

                section("Голосовое и файл") {
                    VStack(spacing: NexusMessageMetrics.differentGroupSpacing) {
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.voice
                        )
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.file
                        )
                    }
                }

                section("Контакт") {
                    MessagePresentationPreviewRow(
                        model: MessagePresentationPreviewCatalog.contact
                    )
                }

                section("Фото и альбом") {
                    VStack(spacing: NexusMessageMetrics.differentGroupSpacing) {
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.photo
                        )
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.album
                        )
                    }
                }

                section("Геолокация") {
                    MessagePresentationPreviewRow(
                        model: MessagePresentationPreviewCatalog.location
                    )
                }

                section("Опрос · до и после") {
                    VStack(spacing: NexusMessageMetrics.differentGroupSpacing) {
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.pollBefore
                        )
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.pollAfter
                        )
                    }
                }

                section("Стикер и круглое видео") {
                    VStack(spacing: NexusMessageMetrics.differentGroupSpacing) {
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.sticker
                        )
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.roundVideo
                        )
                    }
                }

                section("Реакции и ошибка доставки") {
                    VStack(spacing: NexusMessageMetrics.differentGroupSpacing) {
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.reactions
                        )
                        MessagePresentationPreviewRow(
                            model: MessagePresentationPreviewCatalog.failed
                        )
                    }
                }
            }
            .padding(.vertical, 18)
        }
        .background(canvasColor.ignoresSafeArea())
    }

    private var galleryHeader: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Nexus Messages")
                .font(.title2.weight(.bold))
            Text("Production components · preview-only data")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
    }

    @ViewBuilder
    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)

            content()
        }
    }

    private var canvasColor: Color {
        colorScheme == .dark
            ? Color(red: 18 / 255, green: 19 / 255, blue: 23 / 255)
            : Color(red: 235 / 255, green: 240 / 255, blue: 244 / 255)
    }
}

private struct MessagePresentationAdaptivePreview: View {
    var body: some View {
        ScrollView {
            VStack(spacing: NexusMessageMetrics.differentGroupSpacing) {
                MessagePresentationPreviewRow(
                    model: MessagePresentationPreviewCatalog.incomingShort
                )
                MessagePresentationPreviewRow(
                    model: MessagePresentationPreviewCatalog.longText
                )
                MessagePresentationPreviewRow(
                    model: MessagePresentationPreviewCatalog.reply
                )
                MessagePresentationPreviewRow(
                    model: MessagePresentationPreviewCatalog.reactions
                )
            }
            .padding(.vertical, 18)
        }
        .background(
            Color(red: 235 / 255, green: 240 / 255, blue: 244 / 255)
                .ignoresSafeArea()
        )
    }
}

// MARK: - Shared production-component composition

private struct MessagePresentationPreviewRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    let model: MessagePresentationPreviewModel

    private var palette: NexusMessagePalette {
        NexusMessagePalette.resolved(
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        )
    }

    @ViewBuilder
    var body: some View {
        switch model.content {
        case let .text(text):
            MessagePreviewBubbleShell(
                model: model,
                showsMetadata: false
            ) {
                MessagePreviewTextBody(
                    text: text,
                    model: model,
                    palette: palette
                )
            }

        case let .reply(author, excerpt, text):
            MessagePreviewBubbleShell(model: model) {
                VStack(alignment: .leading, spacing: 7) {
                    ReplyPreviewView(
                        author: author,
                        preview: excerpt,
                        accentColor: palette.replyAccent,
                        authorColor: palette.replyAccent,
                        textColor: palette.secondaryText,
                        thumbnailPlaceholderColor:
                            palette.reactionBackground,
                        thumbnailIconColor: palette.secondaryText,
                        onTap: nil
                    )
                    MessageRichTextView(
                        text: text,
                        textColor: palette.primaryText(
                            for: model.direction
                        ),
                        linkColor: palette.accent
                    )
                }
            }

        case let .forwarded(source, text):
            MessagePreviewBubbleShell(model: model) {
                VStack(alignment: .leading, spacing: 6) {
                    ForwardedMessageHeader(
                        sourceName: source,
                        accentColor: palette.accent,
                        secondaryColor: palette.secondaryText
                    )
                    MessageRichTextView(
                        text: text,
                        textColor: palette.primaryText(
                            for: model.direction
                        ),
                        linkColor: palette.accent
                    )
                }
            }

        case let .voice(voice):
            MessagePreviewBubbleShell(model: model) {
                MessageVoiceVisualPreview(
                    preview: voice,
                    direction: model.direction,
                    palette: palette
                )
            }

        case let .file(file):
            MessagePreviewBubbleShell(model: model) {
                MessageFileVisualPreview(
                    preview: file,
                    direction: model.direction,
                    palette: palette
                )
            }

        case let .contact(contact):
            MessagePreviewBubbleShell(model: model) {
                MessageContactVisualPreview(
                    contact: contact,
                    direction: model.direction,
                    palette: palette
                )
            }

        case .photo:
            MessagePreviewBubbleShell(
                model: model,
                contentInsets: EdgeInsets(),
                includesTailInset: false,
                showsMetadata: false
            ) {
                MessagePhotoVisualPreview(model: model)
            }

        case let .album(itemCount):
            MessagePreviewBubbleShell(
                model: model,
                contentInsets: EdgeInsets(),
                includesTailInset: false,
                showsMetadata: false
            ) {
                MessageAlbumVisualPreview(
                    itemCount: itemCount,
                    model: model
                )
            }

        case let .location(location):
            MessagePreviewBubbleShell(
                model: model,
                contentInsets: EdgeInsets(),
                includesTailInset: false,
                showsMetadata: false
            ) {
                MessageLocationVisualPreview(
                    location: location,
                    model: model,
                    palette: palette
                )
            }

        case let .poll(poll):
            MessagePreviewBubbleShell(model: model) {
                MessagePollVisualPreview(
                    preview: poll,
                    direction: model.direction,
                    palette: palette
                )
            }

        case .sticker:
            MessageStandaloneVisualPreview(
                model: model,
                kind: .sticker,
                palette: palette
            )

        case .roundVideo:
            MessageStandaloneVisualPreview(
                model: model,
                kind: .roundVideo,
                palette: palette
            )
        }
    }
}

private struct MessagePreviewBubbleShell<Content: View>: View {
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    let model: MessagePresentationPreviewModel
    let contentInsets: EdgeInsets
    let includesTailInset: Bool
    let showsMetadata: Bool
    let content: Content

    init(
        model: MessagePresentationPreviewModel,
        contentInsets: EdgeInsets = EdgeInsets(
            top: NexusMessageMetrics.contentVerticalPadding,
            leading: NexusMessageMetrics.contentHorizontalPadding,
            bottom: NexusMessageMetrics.contentVerticalPadding,
            trailing: NexusMessageMetrics.contentHorizontalPadding
        ),
        includesTailInset: Bool = true,
        showsMetadata: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.model = model
        self.contentInsets = contentInsets
        self.includesTailInset = includesTailInset
        self.showsMetadata = showsMetadata
        self.content = content()
    }

    private var palette: NexusMessagePalette {
        NexusMessagePalette.resolved(
            colorScheme: colorScheme,
            contrast: colorSchemeContrast
        )
    }

    private var shape: NexusMessageBubbleShape {
        NexusMessageBubbleShape(
            direction: model.direction,
            groupPosition: model.groupPosition,
            layoutDirection: layoutDirection
        )
    }

    private var rowAlignment: Alignment {
        model.direction == .incoming ? .leading : .trailing
    }

    private var columnAlignment: HorizontalAlignment {
        model.direction == .incoming ? .leading : .trailing
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: NexusMessageMetrics.avatarBubbleSpacing) {
            if model.direction == .incoming, model.reservesAvatarSpace {
                avatar
            }

            VStack(alignment: columnAlignment, spacing: -4) {
                MessagePreviewWidthCappedLayout(
                    maximumWidth: NexusMessageMetrics.maximumBubbleWidth
                ) {
                    bubble
                }

                if !model.reactions.isEmpty {
                    ReactionBar(
                        reactions: model.reactions,
                        isOutgoing: model.direction == .outgoing,
                        isToggleEnabled: true,
                        palette: ReactionBarPalette(
                            foreground: palette.secondaryText,
                            selectedForeground: palette.accent,
                            background: palette.reactionBackground,
                            selectedBackground:
                                palette.reactionSelectedBackground,
                            border: palette.separatorBackground,
                            selectedBorder: palette.accent.opacity(0.55)
                        ),
                        onToggle: { _ in },
                        onLongPress: { _ in }
                    )
                    .frame(
                        width: 260,
                        alignment: model.direction == .incoming
                            ? .leading
                            : .trailing
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: rowAlignment)
        .padding(.horizontal, NexusMessageMetrics.screenEdgeInset)
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let senderName = model.senderName {
                senderHeader(name: senderName, role: model.senderRole)
            }

            content

            if showsMetadata {
                metaView
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.top, contentInsets.top)
        .padding(.bottom, contentInsets.bottom)
        .padding(.leading, resolvedLeadingInset)
        .padding(.trailing, resolvedTrailingInset)
        .background(palette.bubble(for: model.direction), in: shape)
        .clipShape(shape)
        .overlay {
            shape.stroke(palette.separatorBackground, lineWidth: 0.5)
        }
    }

    private var resolvedLeadingInset: CGFloat {
        contentInsets.leading + tailInset(for: .left)
    }

    private var resolvedTrailingInset: CGFloat {
        contentInsets.trailing + tailInset(for: .right)
    }

    private func tailInset(for side: NexusMessageBubbleSide) -> CGFloat {
        guard includesTailInset, shape.tailSide == side else { return 0 }
        return NexusMessageMetrics.tailWidth
    }

    private var metaView: some View {
        MessageMetaView(
            timestamp: model.timestamp,
            deliveryState: model.deliveryState,
            isOutgoing: model.direction == .outgoing,
            timestampColor: palette.metadataText,
            statusColor: palette.metadataText,
            readStatusColor: palette.accent,
            errorColor: .red,
            onRetry: {}
        )
    }

    private var avatar: some View {
        Group {
            if let avatarInitials = model.avatarInitials {
                ZStack {
                    Circle().fill(palette.accent.opacity(0.18))
                    Text(avatarInitials)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accent)
                }
                .accessibilityLabel(model.senderName ?? avatarInitials)
            } else {
                Color.clear
                    .accessibilityHidden(true)
            }
        }
        .frame(
            width: NexusMessageMetrics.avatarDiameter,
            height: NexusMessageMetrics.avatarDiameter
        )
    }

    private func senderHeader(
        name: String,
        role: String?
    ) -> some View {
        HStack(spacing: 5) {
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .lineLimit(1)

            if let role {
                Text(role)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.replyAccent)
                    .padding(.horizontal, 6)
                    .frame(minHeight: 18)
                    .background(
                        palette.replyAccent.opacity(0.12),
                        in: Capsule(style: .continuous)
                    )
            }
        }
    }
}

private struct MessagePreviewTextBody: View {
    let text: String
    let model: MessagePresentationPreviewModel
    let palette: NexusMessagePalette

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                richText
                    .fixedSize(horizontal: true, vertical: true)
                meta
            }

            VStack(alignment: .leading, spacing: 1) {
                richText
                meta.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var richText: some View {
        MessageRichTextView(
            text: text,
            textColor: palette.primaryText(for: model.direction),
            linkColor: palette.accent
        )
        .lineSpacing(1)
    }

    private var meta: some View {
        MessageMetaView(
            timestamp: model.timestamp,
            deliveryState: model.deliveryState,
            isOutgoing: model.direction == .outgoing,
            timestampColor: palette.metadataText,
            statusColor: palette.metadataText,
            readStatusColor: palette.accent,
            errorColor: .red,
            onRetry: {}
        )
    }
}

/// Gives the preview shell the same finite-first measurement behavior as the
/// production conversation's private width-capped layout.
private struct MessagePreviewWidthCappedLayout: Layout {
    let maximumWidth: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let proposedWidth = min(
            maximumWidth,
            max(1, proposal.width ?? maximumWidth)
        )
        let size = subview.sizeThatFits(ProposedViewSize(
            width: proposedWidth,
            height: proposal.height
        ))
        return CGSize(
            width: min(size.width, proposedWidth),
            height: size.height
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(
                width: bounds.width,
                height: bounds.height
            )
        )
    }
}

// MARK: - Preview-only visual states without a shared production view

private struct MessageVoiceVisualPreview: View {
    let preview: MessageVoicePreview
    let direction: NexusMessageBubbleDirection
    let palette: NexusMessagePalette

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(palette.accent)
                Image(systemName: "play.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .offset(x: 1)
            }
            .frame(
                width: NexusMessageMetrics.voiceControlSize,
                height: NexusMessageMetrics.voiceControlSize
            )
            .accessibilityLabel("Воспроизвести голосовое сообщение")

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 2) {
                    ForEach(preview.samples.indices, id: \.self) { index in
                        Capsule(style: .continuous)
                            .fill(
                                sampleColor(
                                    index: index,
                                    total: preview.samples.count
                                )
                            )
                            .frame(
                                width: 2,
                                height: max(3, preview.samples[index] * 28)
                            )
                    }
                }
                .frame(height: NexusMessageMetrics.waveformHeight)
                .accessibilityHidden(true)

                HStack(spacing: 5) {
                    Text("\(preview.elapsed) / \(preview.duration)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.secondaryText)

                    if preview.isUnheard {
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 5, height: 5)
                            .accessibilityLabel("Не прослушано")
                    }

                    Spacer(minLength: 4)

                    Text(preview.playbackRate)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            palette.accent.opacity(0.12),
                            in: Capsule(style: .continuous)
                        )
                }
            }
        }
        .frame(width: 248)
    }

    private func sampleColor(index: Int, total: Int) -> Color {
        guard total > 0 else { return palette.secondaryText.opacity(0.35) }
        let fraction = Double(index + 1) / Double(total)
        return fraction <= preview.playedFraction
            ? palette.accent
            : palette.secondaryText.opacity(0.34)
    }
}

private struct MessageFileVisualPreview: View {
    let preview: MessageFilePreview
    let direction: NexusMessageBubbleDirection
    let palette: NexusMessagePalette

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.accent.opacity(0.14))
                Image(systemName: "doc.fill")
                    .font(.title3)
                    .foregroundStyle(palette.accent)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text(preview.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText(for: direction))
                    .lineLimit(1)
                Text(preview.details)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }

            Spacer(minLength: 4)

            if let progress = preview.progress {
                ZStack {
                    Circle()
                        .stroke(palette.accent.opacity(0.20), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(
                            palette.accent,
                            style: StrokeStyle(
                                lineWidth: 2,
                                lineCap: .round
                            )
                        )
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.accent)
                }
                .frame(width: 28, height: 28)
                .accessibilityLabel("Загрузка файла")
                .accessibilityValue(progress.formatted(.percent))
            }
        }
        .frame(width: 248)
    }
}

private struct MessageContactVisualPreview: View {
    let contact: MessageContactCard
    let direction: NexusMessageBubbleDirection
    let palette: NexusMessagePalette

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(palette.accent.opacity(0.16))
                    Text(initials)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.accent)
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 2) {
                    Text(contact.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(
                            palette.primaryText(for: direction)
                        )
                        .lineLimit(1)

                    Text(contact.phones.first ?? contact.emails.first ?? "")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }

            Rectangle()
                .fill(palette.separatorBackground)
                .frame(height: 0.5)

            HStack {
                Text("СООБЩЕНИЕ")
                Spacer()
                Text("ДОБАВИТЬ")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.accent)
        }
        .frame(width: 244)
    }

    private var initials: String {
        let value = contact.displayName
            .split(separator: " ")
            .prefix(2)
            .compactMap(\.first)
            .map(String.init)
            .joined()
        return value.isEmpty ? "N" : value.uppercased()
    }
}

private struct MessagePhotoVisualPreview: View {
    @Environment(\.colorScheme) private var colorScheme

    let model: MessagePresentationPreviewModel

    var body: some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [
                        Color(red: 47 / 255, green: 72 / 255, blue: 94 / 255),
                        Color(red: 24 / 255, green: 43 / 255, blue: 62 / 255),
                    ]
                    : [
                        Color(red: 151 / 255, green: 213 / 255, blue: 246 / 255),
                        Color(red: 92 / 255, green: 145 / 255, blue: 184 / 255),
                    ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 6) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 38, weight: .medium))
                Text("PHOTO")
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(.white.opacity(0.92))

            MessageMediaMetaPreview(model: model)
                .padding(7)
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: .bottomTrailing)
        }
        .frame(width: 276, height: 176)
        .accessibilityLabel("Фотография")
    }
}

private struct MessageAlbumVisualPreview: View {
    let itemCount: Int
    let model: MessagePresentationPreviewModel

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    albumTile(index: 0)
                    albumTile(index: 1)
                }
                HStack(spacing: 2) {
                    albumTile(index: 2)
                    albumTile(index: 3)
                        .overlay {
                            if itemCount > 4 {
                                Color.black.opacity(0.42)
                                Text("+\(itemCount - 4)")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                        }
                }
            }

            MessageMediaMetaPreview(model: model)
                .padding(7)
        }
        .frame(width: 276, height: 208)
        .accessibilityLabel("Альбом, \(itemCount) фотографий")
    }

    private func albumTile(index: Int) -> some View {
        Rectangle()
            .fill(tileGradient(index: index))
            .overlay {
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.82))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tileGradient(index: Int) -> LinearGradient {
        let pairs: [(Color, Color)] = [
            (
                Color(red: 72 / 255, green: 149 / 255, blue: 239 / 255),
                Color(red: 67 / 255, green: 97 / 255, blue: 238 / 255)
            ),
            (
                Color(red: 76 / 255, green: 201 / 255, blue: 240 / 255),
                Color(red: 67 / 255, green: 170 / 255, blue: 139 / 255)
            ),
            (
                Color(red: 255 / 255, green: 183 / 255, blue: 77 / 255),
                Color(red: 244 / 255, green: 132 / 255, blue: 95 / 255)
            ),
            (
                Color(red: 181 / 255, green: 131 / 255, blue: 215 / 255),
                Color(red: 92 / 255, green: 107 / 255, blue: 192 / 255)
            ),
        ]
        let pair = pairs[index % pairs.count]
        return LinearGradient(
            colors: [pair.0, pair.1],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

private struct MessageLocationVisualPreview: View {
    let location: MessageLocationCard
    let model: MessagePresentationPreviewModel
    let palette: NexusMessagePalette

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color(red: 213 / 255, green: 231 / 255, blue: 219 / 255)
                MessageMapGridPreview()
                    .foregroundStyle(
                        Color(red: 128 / 255, green: 163 / 255, blue: 141 / 255)
                    )
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 42))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, palette.accent)
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
            }
            .frame(width: 276, height: 146)

            VStack(alignment: .leading, spacing: 3) {
                Text(location.name ?? "Геолокация")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(
                        palette.primaryText(for: model.direction)
                    )
                if let address = location.address {
                    Text(address)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(2)
                }

                MessageMetaView(
                    timestamp: model.timestamp,
                    deliveryState: model.deliveryState,
                    isOutgoing: model.direction == .outgoing,
                    timestampColor: palette.metadataText,
                    statusColor: palette.metadataText,
                    readStatusColor: palette.accent,
                    errorColor: .red,
                    onRetry: {}
                )
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(10)
        }
        .frame(width: 276)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            [location.name, location.address]
                .compactMap { $0 }
                .joined(separator: ", ")
        )
    }
}

private struct MessageMapGridPreview: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let horizontalStep = rect.height / 4
        let verticalStep = rect.width / 5

        for index in 1..<4 {
            let y = rect.minY + CGFloat(index) * horizontalStep
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y - 12))
        }

        for index in 1..<5 {
            let x = rect.minX + CGFloat(index) * verticalStep
            path.move(to: CGPoint(x: x - 10, y: rect.minY))
            path.addLine(to: CGPoint(x: x + 10, y: rect.maxY))
        }
        return path
    }
}

private struct MessagePollVisualPreview: View {
    let preview: MessagePollPreview
    let direction: NexusMessageBubbleDirection
    let palette: NexusMessagePalette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(preview.card.question)
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.primaryText(for: direction))
            Text("ОПРОС")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.secondaryText)

            ForEach(preview.card.options.indices, id: \.self) { index in
                pollOption(index: index)
            }

            if case let .afterVote(_, _, voteCount) = preview.state {
                HStack {
                    Text(voteCount.formatted() + " голосов")
                    Spacer()
                    Text("Результаты")
                        .foregroundStyle(palette.accent)
                }
                .font(.caption)
                .foregroundStyle(palette.secondaryText)
            }
        }
        .frame(width: 250)
    }

    @ViewBuilder
    private func pollOption(index: Int) -> some View {
        switch preview.state {
        case .beforeVote:
            HStack(spacing: 9) {
                Circle()
                    .stroke(palette.secondaryText.opacity(0.45), lineWidth: 1.2)
                    .frame(width: 18, height: 18)
                Text(preview.card.options[index])
                    .font(.subheadline)
                    .foregroundStyle(palette.primaryText(for: direction))
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)

        case let .afterVote(selectedIndex, percentages, _):
            let value = percentages.indices.contains(index)
                ? percentages[index]
                : 0
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Image(
                        systemName: index == selectedIndex
                            ? "checkmark.circle.fill"
                            : "circle"
                    )
                    .foregroundStyle(
                        index == selectedIndex
                            ? palette.accent
                            : palette.secondaryText.opacity(0.55)
                    )

                    Text(preview.card.options[index])
                        .font(.subheadline.weight(
                            index == selectedIndex ? .semibold : .regular
                        ))
                        .foregroundStyle(
                            palette.primaryText(for: direction)
                        )

                    Spacer(minLength: 4)

                    Text(value.formatted(.percent.precision(.fractionLength(0))))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                }

                ProgressView(value: value).tint(NexusColor.loadingIndicator)
                    .tint(palette.accent)
            }
        }
    }
}

private struct MessageMediaMetaPreview: View {
    let model: MessagePresentationPreviewModel

    var body: some View {
        MessageMetaView(
            timestamp: model.timestamp,
            deliveryState: model.deliveryState,
            isOutgoing: model.direction == .outgoing,
            timestampColor: .white,
            statusColor: .white.opacity(0.82),
            readStatusColor: Color(
                red: 112 / 255,
                green: 220 / 255,
                blue: 1
            ),
            errorColor: Color(
                red: 1,
                green: 125 / 255,
                blue: 125 / 255
            ),
            onRetry: {}
        )
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.black.opacity(0.44), in: Capsule(style: .continuous))
    }
}

private struct MessageStandaloneVisualPreview: View {
    enum Kind {
        case sticker
        case roundVideo
    }

    let model: MessagePresentationPreviewModel
    let kind: Kind
    let palette: NexusMessagePalette

    private var rowAlignment: Alignment {
        model.direction == .incoming ? .leading : .trailing
    }

    private var columnAlignment: HorizontalAlignment {
        model.direction == .incoming ? .leading : .trailing
    }

    var body: some View {
        VStack(alignment: columnAlignment, spacing: 4) {
            switch kind {
            case .sticker:
                stickerArtwork
            case .roundVideo:
                roundVideoArtwork
            }

            MessageMediaMetaPreview(model: model)
        }
        .frame(maxWidth: .infinity, alignment: rowAlignment)
        .padding(.horizontal, NexusMessageMetrics.screenEdgeInset)
    }

    private var stickerArtwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 38, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            palette.accent.opacity(0.92),
                            Color.purple.opacity(0.88),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .rotationEffect(.degrees(-7))
                .padding(9)

            Image(systemName: "sparkles")
                .font(.system(size: 66, weight: .bold))
                .foregroundStyle(.white)
                .rotationEffect(.degrees(8))
        }
        .frame(width: 174, height: 174)
        .accessibilityLabel("Стикер")
    }

    private var roundVideoArtwork: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 55 / 255, green: 86 / 255, blue: 113 / 255),
                            Color(red: 23 / 255, green: 37 / 255, blue: 56 / 255),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 86))
                .foregroundStyle(.white.opacity(0.88))

            Circle()
                .trim(from: 0, to: 0.72)
                .stroke(
                    palette.accent,
                    style: StrokeStyle(lineWidth: 4, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(2)

            Image(systemName: "play.fill")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .padding(13)
                .background(.black.opacity(0.36), in: Circle())
        }
        .frame(width: 184, height: 184)
        .accessibilityLabel("Круглое видео")
    }
}

// MARK: - Canvas configurations

struct MessagePresentationPreviews: PreviewProvider {
    static var previews: some View {
        Group {
            MessagePresentationPreviewGallery()
                .preferredColorScheme(.light)
                .previewDisplayName("Messages · Light")

            MessagePresentationPreviewGallery()
                .preferredColorScheme(.dark)
                .previewDisplayName("Messages · Dark")

            MessagePresentationAdaptivePreview()
                .environment(\.dynamicTypeSize, .accessibility2)
                .previewDisplayName("Messages · Dynamic Type")

            MessagePresentationAdaptivePreview()
                .environment(\.layoutDirection, .rightToLeft)
                .previewDisplayName("Messages · RTL")
        }
        .frame(width: 390, height: 844)
    }
}
#endif
