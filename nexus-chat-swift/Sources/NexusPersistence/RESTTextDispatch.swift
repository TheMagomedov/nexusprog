import Foundation
import NexusCore
import NexusDomain
import NexusRustC

public struct RESTTextDispatchTicket: Sendable {
    public let token: String
    public let accepted: Message?
}

enum RESTTextDispatch {
    struct Decision: Decodable {
        let state: String
        let token: String
        let post: Bool
        let server: String?
    }
    struct Identity: Encodable {
        let account: String
        let chat: String
        let sender: String
        let client: String
        let text: String
        let reply: String?
    }
    struct Command: Encodable {
        let op = "rest_text_dispatch"
        let intent: Identity
        let previous: String?
        let action: [String: String]
    }
    struct Input: Encodable {
        let version = 1
        let command: Command
    }
    struct Output: Decodable {
        let version: Int
        let ok: Bool
        let result: Decision?
    }

    static func transition(_ message: Message, previous: String?, action: [String: String]) throws -> Decision {
        guard message.isOutgoing, case .text(let text) = message.content else { throw NexusError.storage }
        let intent = Identity(
            account: message.accountID.rawValue, chat: message.chatID.rawValue,
            sender: message.senderID.rawValue, client: message.clientMessageID.rawValue,
            text: text, reply: message.replyToMessageID?.rawValue)
        let bytes = try JSONEncoder().encode(
            Input(command: Command(intent: intent, previous: previous, action: action)))
        let handle = bytes.withUnsafeBytes {
            nexus_bridge_call($0.bindMemory(to: UInt8.self).baseAddress, $0.count)
        }
        guard handle != 0 else { throw NexusError.storage }
        defer { _ = nexus_bridge_response_release(handle) }
        let count = nexus_bridge_response_size(handle)
        guard count > 0 && count <= 8192 else { throw NexusError.storage }
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes {
            nexus_bridge_response_copy(handle, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
        }
        guard status == 0 else { throw NexusError.storage }
        let reply = try JSONDecoder().decode(Output.self, from: data)
        guard reply.version == 1 && reply.ok, let result = reply.result else { throw NexusError.storage }
        return result
    }
}
