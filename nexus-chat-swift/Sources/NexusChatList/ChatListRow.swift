import Foundation
import NexusDesignSystem
import NexusDomain
import SwiftUI

public struct ChatListRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var subtitleSize: CGFloat = 15
    @ScaledMetric(relativeTo: .caption) private var timestampSize: CGFloat = 14
    @ScaledMetric(relativeTo: .caption2) private var badgeDiameter: CGFloat = 20
    private let chat: ChatSummary
    private let draft: String?
    private let searchQuery: String
    private let storyState: ChatListStoryState?
    private let lastMessageDelivery: MessageDeliveryState?

    public init(chat: ChatSummary, draft: String? = nil, searchQuery: String = "", storyState: ChatListStoryState? = nil,
                lastMessageDelivery: MessageDeliveryState? = nil) {
        self.chat = chat
        self.draft = ChatListRowPresentation.visibleDraft(draft)
        self.searchQuery = searchQuery
        self.storyState = storyState
        self.lastMessageDelivery = lastMessageDelivery
    }

    public var body: some View {
        HStack(
            alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center,
            spacing: ChatListFigmaMetrics.rowSpacing
        ) {
            ChatListAvatar(chat: chat)
                .overlay {
                    if let storyState {
                        NexusSegmentedRing(
                            viewed: storyState.viewedSegments.isEmpty ? [!storyState.hasUnviewed] : storyState.viewedSegments,
                            activeColor: storyState.hasUnviewed ? NexusColor.electricBlue : Color.secondary.opacity(0.48)
                        )
                        .padding(-3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    ChatListHighlightedText(text: ChatListPresentation.displayTitle(for: chat, locale: locale), query: searchQuery)
                        .font(.system(size: titleSize, weight: .semibold))
                        .foregroundStyle(NexusColor.textPrimary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .contentTransition(.interpolate)
                    if chat.kind == .secret {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(NexusColor.success)
                            .transition(
                                reduceMotion
                                    ? .identity
                                    : .scale.combined(with: .opacity)
                            )
                            .accessibilityHidden(true)
                    }
                    if chat.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption2)
                            .foregroundStyle(NexusColor.textSecondary)
                            .transition(
                                reduceMotion
                                    ? .identity
                                    : .scale.combined(with: .opacity)
                            )
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 6)
                    if !dynamicTypeSize.isAccessibilitySize,
                       let date = chat.lastMessageAt
                    {
                        HStack(spacing: 4) {
                            deliveryIndicator
                            Text(timestamp(date))
                                .font(.system(size: timestampSize, weight: .regular).monospacedDigit())
                                .foregroundStyle(NexusColor.textSecondary)
                                .contentTransition(.numericText())
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
                HStack(alignment: .bottom, spacing: 7) {
                    Text(previewText)
                        .font(.system(size: subtitleSize, weight: .regular))
                        .lineLimit(2, reservesSpace: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentTransition(.interpolate)
                    Spacer(minLength: 6)
                    Group {
                        if !dynamicTypeSize.isAccessibilitySize {
                            trailingBadges
                        }
                    }
                    .animation(
                        reduceMotion ? nil : NexusMotion.quick,
                        value: ChatListBadgeMotionState(chat: chat)
                    )
                }
                if dynamicTypeSize.isAccessibilitySize {
                    HStack(spacing: 7) {
                        if let date = chat.lastMessageAt {
                            deliveryIndicator
                            Text(timestamp(date))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(NexusColor.textSecondary)
                                .contentTransition(.numericText())
                        }
                        Spacer(minLength: 4)
                        trailingBadges
                            .animation(
                                reduceMotion ? nil : NexusMotion.quick,
                                value: ChatListBadgeMotionState(chat: chat)
                            )
                    }
                }
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: ChatListFigmaMetrics.rowHeight)
        .contentShape(Rectangle())
        .overlay(alignment: .bottomLeading) {
            Rectangle()
                .fill(Color.primary.opacity(0.16))
                .frame(height: 1 / max(1, displayScale))
                .padding(
                    .leading,
                    ChatListFigmaMetrics.contentLeadingInRow
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: ChatListRowMotionState(chat: chat)
        )
    }

    private var previewText: AttributedString {
        var text = AttributedString()
        if draft != nil {
            var marker = AttributedString(copy("Черновик: ", "Draft: "))
            marker.foregroundColor = NexusColor.danger
            text.append(marker)
        }
        let value = draft ?? ChatListSearchPresentation.snippet(chat.subtitle ?? fallbackSubtitle, query: searchQuery)
        for segment in ChatListSearchPresentation.segments(value, query: searchQuery) {
            var part = AttributedString(segment.text)
            part.foregroundColor = segment.isMatch ? NexusColor.electricBlue : NexusColor.textSecondary
            if segment.isMatch { part.inlinePresentationIntent = .stronglyEmphasized }
            text.append(part)
        }
        return text
    }

    private var effectiveDelivery: MessageDeliveryState? {
        ChatListRowPresentation.delivery(lastMessageDelivery, draft: draft, kind: chat.kind)
    }

    @ViewBuilder
    private var deliveryIndicator: some View {
        if let state = effectiveDelivery {
            Group {
                switch state {
                case .preparing, .queued, .submitting:
                    Image(systemName: "clock")
                case .accepted:
                    Image(systemName: "checkmark")
                case .delivered, .read:
                    ZStack {
                        Image(systemName: "checkmark").offset(x: -3)
                        Image(systemName: "checkmark").offset(x: 3)
                    }
                    .frame(width: 19)
                case .failed:
                    Image(systemName: "exclamationmark.circle.fill")
                case .deleted:
                    EmptyView()
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(state == .failed ? NexusColor.danger
                : state == .read ? NexusColor.electricBlue : NexusColor.textSecondary)
            .accessibilityHidden(true)
        }
    }

    private func timestamp(_ date: Date) -> String {
        ChatListPresentation.timestamp(date, locale: locale)
    }

    @ViewBuilder
    private var trailingBadges: some View {
        if ChatListRowPresentation.showsPin(chat) {
            Image(systemName: "pin.fill")
                .font(.caption2)
                .foregroundStyle(NexusColor.textSecondary)
                .transition(
                    NexusMotion.popTransition(
                        reduceMotion: reduceMotion,
                        anchor: .trailing
                    )
                )
                .accessibilityHidden(true)
        }
        if chat.mentionCount > 0 {
            Text("@")
                .font(.caption2.bold())
                .foregroundStyle(NexusColor.unreadBadgeText)
                .padding(.horizontal, 3)
                .frame(minWidth: badgeDiameter, minHeight: badgeDiameter)
                .background(NexusColor.unreadBadge, in: Capsule())
                .transition(
                    NexusMotion.popTransition(
                        reduceMotion: reduceMotion,
                        anchor: .trailing
                    )
                )
                .accessibilityHidden(true)
        }
        if let badge = ChatListPresentation.unreadBadge(chat.unreadCount) {
            Text(badge)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(chat.isMuted ? NexusColor.textPrimary : NexusColor.unreadBadgeText)
                .padding(.horizontal, 6)
                .frame(minWidth: badgeDiameter, minHeight: badgeDiameter)
                .background(
                    chat.isMuted ? Color.secondary.opacity(0.18) : NexusColor.unreadBadge,
                    in: Capsule()
                )
                .contentTransition(.numericText())
                .transition(
                    NexusMotion.popTransition(
                        reduceMotion: reduceMotion,
                        anchor: .trailing
                    )
                )
                .accessibilityHidden(true)
        }
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "en" ? english : russian
    }

    private var fallbackSubtitle: String {
        switch chat.kind {
        case .saved: copy("Сохранённые сообщения", "Saved messages")
        case .secret: copy("Защищённый чат", "Protected chat")
        case .group: copy("Группа", "Group")
        case .channel: copy("Канал", "Channel")
        case .personal: chat.isOnline ? copy("В сети", "Online") : copy("Личный чат", "Personal chat")
        case .unknown: copy("Чат", "Chat")
        }
    }

    private var accessibilityValue: String {
        var values = [
            ChatListPresentation.kindName(chat.kind, locale: locale),
            ChatListPresentation.unreadCount(chat.unreadCount, locale: locale),
        ]
        if chat.mentionCount > 0 {
            values.append(copy("Упоминаний: \(chat.mentionCount)", "Mentions: \(chat.mentionCount)"))
        }
        if let state = effectiveDelivery {
            values.append(ChatListRowPresentation.deliveryLabel(state, locale: locale))
        }
        if chat.isMuted { values.append(copy("Уведомления выключены", "Notifications muted")) }
        if chat.isPinned { values.append(copy("Закреплён", "Pinned")) }
        if chat.kind == .personal, chat.isOnline { values.append(copy("В сети", "Online")) }
        return values.joined(separator: ". ")
    }

    private var accessibilityLabel: String {
        var values = [
            ChatListPresentation.displayTitle(for: chat, locale: locale),
            draft.map { copy("Черновик: \($0)", "Draft: \($0)") } ?? chat.subtitle ?? fallbackSubtitle,
        ]
        if let date = chat.lastMessageAt { values.append(timestamp(date)) }
        return values.joined(separator: ". ")
    }
}

/// Badge precedence and delivery visibility are independent of rendering.
/// An unread badge takes the pin's visual slot; accessibility still reports
/// both facts. Unknown receipts never become an inferred sent/read state.
enum ChatListRowPresentation {
    static func visibleDraft(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return String(value.prefix(512))
    }

    static func showsPin(_ chat: ChatSummary) -> Bool {
        chat.isPinned && chat.unreadCount == 0 && chat.mentionCount == 0
    }

    static func delivery(_ state: MessageDeliveryState?, draft: String?, kind: ChatKind) -> MessageDeliveryState? {
        guard visibleDraft(draft) == nil, kind != .saved, kind != .secret, state != .deleted else { return nil }
        return state
    }

    static func deliveryLabel(_ state: MessageDeliveryState, locale: Locale) -> String {
        let english = locale.language.languageCode?.identifier == "en"
        switch state {
        case .preparing: return english ? "Preparing message" : "Подготовка сообщения"
        case .queued: return english ? "Waiting to send" : "Ожидает отправки"
        case .submitting: return english ? "Sending message" : "Отправляется"
        case .accepted: return english ? "Sent" : "Отправлено"
        case .delivered: return english ? "Delivered" : "Доставлено"
        case .read: return english ? "Read" : "Прочитано"
        case .failed: return english ? "Not sent" : "Не отправлено"
        case .deleted: return ""
        }
    }
}

struct ChatListRowMotionState: Equatable {
    let displayTitle: String
    let subtitle: String?
    let lastMessageAt: Date?
    let unreadCount: Int
    let mentionCount: Int
    let isPinned: Bool
    let isMuted: Bool
    let isOnline: Bool

    init(chat: ChatSummary) {
        displayTitle = ChatListPresentation.displayTitle(for: chat)
        subtitle = chat.subtitle
        lastMessageAt = chat.lastMessageAt
        unreadCount = chat.unreadCount
        mentionCount = chat.mentionCount
        isPinned = chat.isPinned
        isMuted = chat.isMuted
        isOnline = chat.isOnline
    }
}

private struct ChatListBadgeMotionState: Equatable {
    let unreadCount: Int
    let mentionCount: Int
    let isPinned: Bool
    let isMuted: Bool

    init(chat: ChatSummary) {
        unreadCount = chat.unreadCount
        mentionCount = chat.mentionCount
        isPinned = chat.isPinned
        isMuted = chat.isMuted
    }
}

struct ChatListAvatar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: ChatSummary
    let size: CGFloat

    init(
        chat: ChatSummary,
        size: CGFloat = ChatListFigmaMetrics.avatarSize
    ) {
        self.chat = chat
        self.size = size
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let avatarURL = chat.avatarURL {
                    NexusRemoteImage(
                        url: avatarURL,
                        transaction: Transaction(
                            animation: reduceMotion ? nil : NexusMotion.quick
                        ),
                        targetSize: CGSize(width: size, height: size)
                    ) { phase in
                        if case let .success(image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            placeholder
                        }
                    }
                } else {
                    placeholder
                }
            }
            .frame(
                width: size,
                height: size
            )
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.primary.opacity(0.10), lineWidth: 0.5))

            if chat.kind == .personal, chat.isOnline {
                Circle()
                    .fill(NexusColor.success)
                    .frame(
                        width: onlineIndicatorSize,
                        height: onlineIndicatorSize
                    )
                    .overlay(Circle().stroke(
                        Color(
                            white: onlineIndicatorBorderWhiteLevel
                        ),
                        lineWidth: 2.5
                    ))
                    .transition(
                        reduceMotion
                            ? .identity
                            : .scale(scale: 0.72).combined(with: .opacity)
                    )
            }
        }
        .animation(
            reduceMotion ? nil : NexusMotion.quick,
            value: chat.isOnline
        )
        .accessibilityHidden(true)
    }

    private var onlineIndicatorSize: CGFloat {
        size >= ChatListFigmaMetrics.avatarSize ? 13 : 10
    }

    private var onlineIndicatorBorderWhiteLevel: Double {
        let palette = ChatListCanvasPalette.resolve(
            dark: colorScheme == .dark
        )
        return chat.isPinned
            ? palette.pinnedWhiteLevel : palette.canvasWhiteLevel
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: avatarColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            placeholderContent
        }
    }

    @ViewBuilder
    private var placeholderContent: some View {
        if ChatListPresentation.isSavedMessages(chat) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
        } else {
            switch chat.kind {
            case .channel:
                Image(systemName: "megaphone.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            case .secret:
                Image(systemName: "lock.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            default:
                Text(initials)
                    .font(.system(size: size * 0.43, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
    }

    private var avatarColors: [Color] {
        if ChatListPresentation.isSavedMessages(chat) {
            return [NexusColor.electricBlue, NexusColor.cyan]
        }
        switch chat.kind {
        case .channel: return [NexusColor.violet, NexusColor.electricBlue]
        case .group: return [NexusColor.success, NexusColor.cyan]
        case .secret: return [NexusColor.success, Color.teal]
        default: return [NexusColor.electricBlue, NexusColor.violet]
        }
    }

    private var initials: String {
        let words = chat.title.split(whereSeparator: \.isWhitespace).prefix(2)
        let value = words.compactMap(\.first).map(String.init).joined()
        return value.isEmpty ? "N" : value.uppercased()
    }
}
