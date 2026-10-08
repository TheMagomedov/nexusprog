import Foundation
import NexusDesignSystem
import NexusDomain

/// A message's visual position inside one consecutive sender run.
typealias ConversationMessageGroupPosition = NexusMessageGroupPosition

/// Presentation decisions shared by the conversation row and bubble renderers.
///
/// Sender-name visibility is only an eligibility decision. The conversation
/// still decides whether its chat kind displays sender identities at all.
struct ConversationMessageGroupPresentation: Equatable, Sendable {
    let position: ConversationMessageGroupPosition
    let spacingBefore: CGFloat
    let showsSenderName: Bool
    let showsAvatar: Bool
    let showsTail: Bool
}

/// Deterministically projects domain messages into compact visual groups.
///
/// The collection order defines `first` and `last`, so this works for either
/// chronological or inverted timelines. The interval comparison is absolute
/// to keep the grouping decision independent of that ordering.
struct ConversationMessageGrouping: Sendable {
    static let standard = ConversationMessageGrouping()

    static let defaultMaximumInterval: TimeInterval = 10 * 60
    static let defaultIntraGroupSpacing =
        NexusMessageMetrics.sameGroupSpacing
    static let defaultInterGroupSpacing =
        NexusMessageMetrics.differentGroupSpacing

    let maximumInterval: TimeInterval
    let intraGroupSpacing: CGFloat
    let interGroupSpacing: CGFloat
    let calendar: Calendar

    init(
        maximumInterval: TimeInterval = defaultMaximumInterval,
        intraGroupSpacing: CGFloat = defaultIntraGroupSpacing,
        interGroupSpacing: CGFloat = defaultInterGroupSpacing,
        calendar: Calendar = .current
    ) {
        self.maximumInterval = max(0, maximumInterval)
        self.intraGroupSpacing = max(0, intraGroupSpacing)
        self.interGroupSpacing = max(0, interGroupSpacing)
        self.calendar = calendar
    }

    func canGroup(_ lhs: Message, _ rhs: Message) -> Bool {
        guard isGroupable(lhs.content), isGroupable(rhs.content) else {
            return false
        }

        return lhs.accountID == rhs.accountID
            && lhs.chatID == rhs.chatID
            && lhs.senderID == rhs.senderID
            && lhs.threadRootID == rhs.threadRootID
            && lhs.isOutgoing == rhs.isOutgoing
            && calendar.isDate(lhs.createdAt, inSameDayAs: rhs.createdAt)
            && abs(rhs.createdAt.timeIntervalSince(lhs.createdAt))
                < maximumInterval
    }

    func position(
        at index: Int,
        in messages: [Message]
    ) -> ConversationMessageGroupPosition? {
        guard messages.indices.contains(index) else { return nil }

        let message = messages[index]
        let groupsWithPrevious = index > messages.startIndex
            && canGroup(messages[index - 1], message)
        let groupsWithNext = index < messages.index(before: messages.endIndex)
            && canGroup(message, messages[index + 1])

        switch (groupsWithPrevious, groupsWithNext) {
        case (false, false):
            return .single
        case (false, true):
            return .first
        case (true, true):
            return .middle
        case (true, false):
            return .last
        }
    }

    func positions(
        in messages: [Message]
    ) -> [ConversationMessageGroupPosition] {
        messages.indices.compactMap { position(at: $0, in: messages) }
    }

    func presentation(
        at index: Int,
        in messages: [Message]
    ) -> ConversationMessageGroupPresentation? {
        guard let position = position(at: index, in: messages) else {
            return nil
        }

        let message = messages[index]
        let supportsBubbleGrouping = isGroupable(message.content)
        let isIncomingBubble = supportsBubbleGrouping && !message.isOutgoing
        let groupsWithPrevious = index > messages.startIndex
            && canGroup(messages[index - 1], message)

        return ConversationMessageGroupPresentation(
            position: position,
            spacingBefore: index == messages.startIndex
                ? 0
                : groupsWithPrevious
                    ? intraGroupSpacing
                    : interGroupSpacing,
            showsSenderName: isIncomingBubble && position.beginsGroup,
            showsAvatar: isIncomingBubble && position.endsGroup,
            showsTail: supportsBubbleGrouping && position.endsGroup
        )
    }

    func presentations(
        in messages: [Message]
    ) -> [ConversationMessageGroupPresentation] {
        messages.indices.compactMap { presentation(at: $0, in: messages) }
    }

    private func isGroupable(_ content: MessageContent) -> Bool {
        switch content {
        case .text, .media:
            true
        case .system, .deleted, .unsupported:
            false
        }
    }
}
