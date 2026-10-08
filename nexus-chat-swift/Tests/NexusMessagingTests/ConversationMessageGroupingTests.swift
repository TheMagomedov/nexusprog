import Foundation
import NexusDomain
@testable import NexusMessaging
import Testing

@Suite("Conversation message grouping")
struct ConversationMessageGroupingTests {
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("A lone incoming message is a complete visual group")
    func singleMessage() throws {
        let messages = [
            message(id: "single", sender: "peer", offset: 0),
        ]

        #expect(grouping.positions(in: messages) == [.single])

        let presentation = try #require(
            grouping.presentation(at: 0, in: messages)
        )
        #expect(presentation.spacingBefore == 0)
        #expect(presentation.showsSenderName)
        #expect(presentation.showsAvatar)
        #expect(presentation.showsTail)
        #expect(grouping.position(at: -1, in: messages) == nil)
        #expect(grouping.position(at: messages.count, in: messages) == nil)
    }

    @Test("Three nearby messages become first, middle and last")
    func threeConsecutiveMessages() {
        let messages = [
            message(id: "first", sender: "peer", offset: 0),
            message(id: "middle", sender: "peer", offset: 60),
            message(id: "last", sender: "peer", offset: 120),
        ]

        #expect(grouping.positions(in: messages) == [
            .first,
            .middle,
            .last,
        ])

        let presentations = grouping.presentations(in: messages)
        #expect(presentations.map(\.spacingBefore) == [0, 0, 0])
        #expect(presentations.map(\.showsSenderName) == [true, false, false])
        #expect(presentations.map(\.showsAvatar) == [false, false, true])
        #expect(presentations.map(\.showsTail) == [false, false, true])
    }

    @Test("Sender and ten-minute boundaries start new groups")
    func senderAndTimeBreaks() {
        let senderBreak = [
            message(id: "sender-a", sender: "peer-a", offset: 0),
            message(id: "sender-b", sender: "peer-b", offset: 10),
        ]
        let timeBreak = [
            message(id: "time-a", sender: "peer", offset: 0),
            message(
                id: "time-b",
                sender: "peer",
                offset: ConversationMessageGrouping.defaultMaximumInterval
            ),
        ]

        #expect(grouping.positions(in: senderBreak) == [.single, .single])
        #expect(grouping.positions(in: timeBreak) == [.single, .single])
        let expectedSpacing: [CGFloat] = [0, CGFloat(7) / 3]
        let senderSpacing = grouping.presentations(in: senderBreak).map(\.spacingBefore)
        let timeSpacing = grouping.presentations(in: timeBreak).map(\.spacingBefore)
        #expect(senderSpacing == expectedSpacing)
        #expect(timeSpacing == expectedSpacing)
    }

    @Test("System, deleted and unsupported content break sender runs")
    func nonGroupableTypeBreaks() {
        let breakContents: [MessageContent] = [
            .system("Member joined"),
            .deleted,
            .unsupported(type: "future_message"),
        ]

        for (index, breakContent) in breakContents.enumerated() {
            let messages = [
                message(id: "before-\(index)", sender: "peer", offset: 0),
                message(
                    id: "break-\(index)",
                    sender: "peer",
                    offset: 10,
                    content: breakContent
                ),
                message(id: "after-\(index)", sender: "peer", offset: 20),
            ]

            #expect(grouping.positions(in: messages)
                == [.single, .single, .single])
            let expectedSpacing: [CGFloat] = [0, CGFloat(7) / 3, CGFloat(7) / 3]
            let actualSpacing = grouping.presentations(in: messages).map(\.spacingBefore)
            #expect(actualSpacing == expectedSpacing)
            #expect(grouping.presentations(in: messages)[1].showsTail == false)
            #expect(
                grouping.presentations(in: messages)[1].showsSenderName == false
            )
            #expect(grouping.presentations(in: messages)[1].showsAvatar == false)
        }
    }

    @Test("Incoming and outgoing messages never share presentation identity")
    func incomingAndOutgoingBreak() throws {
        let messages = [
            message(
                id: "incoming",
                sender: "same-domain-sender",
                offset: 0,
                outgoing: false
            ),
            message(
                id: "outgoing",
                sender: "same-domain-sender",
                offset: 10,
                outgoing: true
            ),
        ]

        #expect(grouping.positions(in: messages) == [.single, .single])

        let incoming = try #require(
            grouping.presentation(at: 0, in: messages)
        )
        let outgoing = try #require(
            grouping.presentation(at: 1, in: messages)
        )
        #expect(incoming.showsSenderName)
        #expect(incoming.showsAvatar)
        #expect(incoming.showsTail)
        #expect(outgoing.showsSenderName == false)
        #expect(outgoing.showsAvatar == false)
        #expect(outgoing.showsTail)
        let expectedSpacing: CGFloat = 7 / 3
        #expect(outgoing.spacingBefore == expectedSpacing)
    }

    @Test("A sender run continues after five minutes but ends at ten minutes")
    func intervalMatchesCompactConversation() {
        let first = message(id: "first", sender: "peer", offset: 0)
        let afterFiveMinutes = message(id: "nearby", sender: "peer", offset: 5 * 60)
        let beforeBoundary = message(id: "before", sender: "peer", offset: 10 * 60 - 1)
        let atBoundary = message(id: "boundary", sender: "peer", offset: 10 * 60)

        #expect(grouping.canGroup(first, afterFiveMinutes))
        #expect(grouping.canGroup(first, beforeBoundary))
        #expect(!grouping.canGroup(first, atBoundary))
        #expect(grouping.canGroup(beforeBoundary, first))
    }

    @Test("Different thread roots cannot hide each other's sender or tail")
    func separateThreadRootsBreakGrouping() throws {
        var first = message(id: "first", sender: "peer", offset: 0)
        var second = message(id: "second", sender: "peer", offset: 20)
        first.threadRootID = MessageID("thread-a")
        second.threadRootID = MessageID("thread-b")
        #expect(grouping.positions(in: [first, second]) == [.single, .single])
        #expect(try #require(grouping.presentation(at: 1, in: [first, second]))
            .showsSenderName)

        second.threadRootID = first.threadRootID
        #expect(grouping.positions(in: [first, second]) == [.first, .last])
        second.threadRootID = nil
        #expect(!grouping.canGroup(first, second))
    }

    @Test("Midnight still separates groups inside the ten-minute interval")
    func dateDividerRemainsAGroupBoundary() {
        let midnight = Date(timeIntervalSince1970: 1_700_006_400)
        var before = message(id: "before", sender: "peer", offset: 0)
        var after = message(id: "after", sender: "peer", offset: 10)
        // Derive the boundary from the same calendar as the presentation.
        let dayStart = grouping.calendar.startOfDay(for: midnight)
        before.createdAt = dayStart.addingTimeInterval(-1)
        after.createdAt = dayStart
        #expect(!grouping.canGroup(before, after))
    }

    private var grouping: ConversationMessageGrouping {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return ConversationMessageGrouping(calendar: calendar)
    }

    private func message(
        id: String,
        sender: String,
        offset: TimeInterval,
        outgoing: Bool = false,
        content: MessageContent = .text("Message")
    ) -> Message {
        Message(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            messageID: MessageID("server-\(id)"),
            clientMessageID: ClientMessageID("client-\(id)"),
            senderID: UserID(sender),
            content: content,
            createdAt: baseDate.addingTimeInterval(offset),
            deliveryState: .accepted,
            isOutgoing: outgoing
        )
    }
}
