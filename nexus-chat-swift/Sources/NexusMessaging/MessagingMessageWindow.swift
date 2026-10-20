import Foundation
import NexusCore
import NexusDomain

public struct MessagingMessageWindow: Equatable, Sendable {
    public enum Source: Equatable, Sendable { case cache, remote }
    public let targetMessageID: MessageID
    public let messages: [Message]
    public let actions: [MessageID: MessageActionMetadata]
    public let hasOlder: Bool
    public let hasNewer: Bool
    public let olderCursor: PageCursor?
    public let newerCursor: PageCursor?
    public let source: Source

    public init(targetMessageID: MessageID, messages: [Message], actions: [MessageID: MessageActionMetadata] = [:], hasOlder: Bool, hasNewer: Bool, olderCursor: PageCursor? = nil, newerCursor: PageCursor? = nil, source: Source) {
        self.targetMessageID = targetMessageID
        self.messages = messages
        self.actions = actions
        self.hasOlder = hasOlder
        self.hasNewer = hasNewer
        self.olderCursor = olderCursor
        self.newerCursor = newerCursor
        self.source = source
    }
}

/// Exact source contract: handoff 0061 app/api/messages.py:1391–1453 and
/// tests/test_message_history_window.py:183–238. No guessed locate schema.
/// This endpoint is a pure read and deliberately maps inaccessible to 404.
struct MessageHistoryWindowCodec {
    private struct Header: Decodable {
        struct Identity: Decodable {
            let id: String
            let chat_id: String
            let sender_id: String
            let created_at: String
            let is_e2ee: Bool?
        }
        let chat_id: String
        let target_message_id: String
        let messages: [Identity]
        let has_older: Bool
        let has_newer: Bool
        let older_cursor: String?
        let newer_cursor: String?
    }

    static func requireContext(_ context: MessagingContext) throws {
        guard context.chatKind != .secret, context.chatKind != .unknown,
              context.sendPolicy.hasVerifiedConversationContext,
              !context.accountID.isEmpty, !context.chatID.isEmpty else { throw NexusError.forbidden }
    }

    static func decode(_ data: Data, context: MessagingContext, target: MessageID, before: Int, after: Int, mediaBaseURL: URL?) throws -> MessagingMessageWindow {
        guard !data.isEmpty, data.count <= 8 * 1_024 * 1_024 else { throw NexusError.decoding }
        let header: Header
        do { header = try JSONDecoder().decode(Header.self, from: data) }
        catch { throw NexusError.decoding }
        let count = header.messages.count
        let before = max(0, min(100, before))
        let after = max(0, min(100, after))
        guard header.chat_id == context.chatID.rawValue,
              header.target_message_id == target.rawValue,
              UUID(uuidString: target.rawValue) != nil,
              count > 0, count <= before + after + 1,
              Set(header.messages.map(\.id)).count == count,
              let index = header.messages.firstIndex(where: { $0.id == target.rawValue }),
              index <= before, count - index - 1 <= after,
              header.older_cursor == (header.has_older ? header.messages.first?.id : nil),
              header.newer_cursor == (header.has_newer ? header.messages.last?.id : nil)
        else { throw NexusError.decoding }
        let iso = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var previous: (Date, String)?
        for value in header.messages {
            guard value.chat_id == context.chatID.rawValue,
                  UUID(uuidString: value.id) != nil, UUID(uuidString: value.sender_id) != nil,
                  value.is_e2ee != true,
                  let date = fractional.date(from: value.created_at) ?? iso.date(from: value.created_at) else { throw NexusError.decoding }
            if let previous {
                guard date > previous.0 || (date == previous.0 && value.id > previous.1) else { throw NexusError.decoding }
            }
            previous = (date, value.id)
        }
        let decoded = try LegacyMessageCodec.decodeRemotePage(data, context: context, limit: count + 1, mediaBaseURL: mediaBaseURL)
        guard decoded.page.items.count == count,
              decoded.page.items.allSatisfy({ $0.accountID == context.accountID && $0.chatID == context.chatID && $0.deliveryState != .deleted }),
              Set(decoded.page.items.map(\.clientMessageID)).count == count else { throw NexusError.decoding }
        return .init(targetMessageID: target, messages: decoded.page.items, actions: decoded.actions,
                     hasOlder: header.has_older, hasNewer: header.has_newer,
                     olderCursor: header.older_cursor.map(PageCursor.init), newerCursor: header.newer_cursor.map(PageCursor.init), source: .remote)
    }
}
