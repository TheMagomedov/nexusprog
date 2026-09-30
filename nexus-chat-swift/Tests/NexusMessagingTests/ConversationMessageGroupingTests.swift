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
        #expect(presentations.map(\.spacingBefore) == [0, 2, 2])
        #expect(presentations.map(\.showsSenderName) == [true, false, false])
        #expect(presentations.map(\.showsAvatar) == [false, false, true])
        #expect(presentations.map(\.showsTail) == [false, false, true])
    }

    @Test("Sender and five-minute boundaries start new groups")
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
        #expect(grouping.presentations(in: senderBreak).map(\.spacingBefore)
            == [0, 9])
        #expect(grouping.presentations(in: timeBreak).map(\.spacingBefore)
            == [0, 9])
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
            #expect(grouping.presentations(in: messages).map(\.spacingBefore)
                == [0, 9, 9])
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
        #expect(outgoing.spacingBefore == 9)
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
