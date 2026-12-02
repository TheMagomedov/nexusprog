import Foundation
import NexusCore
import NexusDomain
import NexusNetworking

enum MessageCommitReceiptCodec {
    private static let maximumReceiptBytes = 16 * 1_024
    private static let maximumClientIDBytes = 120

    private struct WireReceipt: Decodable {
        let committed: Bool
        let deleted: Bool
        let status: String
        let id: String
        let chatID: String
        let senderID: String
        let clientTempID: String
        let createdAt: String?

        enum CodingKeys: String, CodingKey {
            case committed
            case deleted
            case status
            case id
            case chatID = "chat_id"
            case senderID = "sender_id"
            case clientTempID = "client_temp_id"
            case createdAt = "created_at"
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            guard values.contains(.committed),
                  values.contains(.deleted),
                  values.contains(.status),
                  values.contains(.id),
                  values.contains(.chatID),
                  values.contains(.senderID),
                  values.contains(.clientTempID),
                  values.contains(.createdAt)
            else { throw NexusError.decoding }
            committed = try values.decode(Bool.self, forKey: .committed)
            deleted = try values.decode(Bool.self, forKey: .deleted)
            status = try values.decode(String.self, forKey: .status)
            id = try values.decode(String.self, forKey: .id)
            chatID = try values.decode(String.self, forKey: .chatID)
            senderID = try values.decode(String.self, forKey: .senderID)
            clientTempID = try values.decode(String.self, forKey: .clientTempID)
            createdAt = try values.decodeIfPresent(String.self, forKey: .createdAt)
        }
    }

    static func decode(
        _ data: Data,
        context: MessagingContext,
        clientMessageID: ClientMessageID
    ) throws -> MessageCommitReceipt {
        guard !data.isEmpty, data.count <= maximumReceiptBytes else {
            throw NexusError.decoding
        }
        let wire: WireReceipt
        do {
            wire = try JSONDecoder().decode(WireReceipt.self, from: data)
        } catch {
            throw NexusError.decoding
        }
        let createdAt: Date?
        if let value = wire.createdAt {
            guard let parsed = date(value) else { throw NexusError.decoding }
            createdAt = parsed
        } else {
            createdAt = nil
        }
        guard wire.committed,
              let status = MessageCommitReceipt.Status(rawValue: wire.status),
              wire.deleted == (status == .deleted),
              validUUID(wire.id),
              validUUID(wire.chatID),
              validUUID(wire.senderID),
              validClientID(wire.clientTempID),
              wire.chatID == context.chatID.rawValue,
              wire.senderID == context.currentUserID.rawValue,
              wire.clientTempID.utf8.elementsEqual(clientMessageID.rawValue.utf8)
        else { throw NexusError.decoding }
        guard let receipt = MessageCommitReceipt(
            messageID: MessageID(wire.id),
            chatID: ChatID(wire.chatID),
            senderID: UserID(wire.senderID),
            clientMessageID: ClientMessageID(wire.clientTempID),
            status: status,
            deleted: wire.deleted,
            createdAt: createdAt
        ) else { throw NexusError.decoding }
        return receipt
    }

    private static func date(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [
            .withInternetDateTime, .withFractionalSeconds,
        ]
        return fractional.date(from: value)
            ?? ISO8601DateFormatter().date(from: value)
    }

    private static func validUUID(_ value: String) -> Bool {
        value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && UUID(uuidString: value) != nil
            && !containsControlCharacters(value)
    }

    private static func validClientID(_ value: String) -> Bool {
        let bytes = value.utf8
        return !bytes.isEmpty
            && bytes.count <= maximumClientIDBytes
            && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && !containsControlCharacters(value)
    }

    private static func containsControlCharacters(_ value: String) -> Bool {
        value.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0)
        }
    }
}

/// Account-scoped, two-step recovery for a message POST whose response may
/// have been lost. A positive minimal receipt is never projected into content:
/// the exact message is read separately from the authoritative timeline.
struct LiveMessageCommitReconciler: Sendable {
    private static let maximumProjectionBytes = 2 * 1_024 * 1_024

    let client: any NexusHTTPClient
    let mediaBaseURL: URL?

    func receipt(
        context: MessagingContext,
        clientMessageID: ClientMessageID
    ) async throws -> MessageCommitReceipt? {
        let clientID = try validatedClientID(clientMessageID.rawValue)
        let response = try await client.send(APIRequest(
            method: .get,
            path: "/messages/by-client-temp-id",
            query: [
                URLQueryItem(name: "chat_id", value: context.chatID.rawValue),
                URLQueryItem(name: "client_temp_id", value: clientID),
            ],
            expectedAccountID: context.accountID,
            requiresCurrentCredentialOnResponse: true
        ))
        // The endpoint intentionally collapses missing, foreign and
        // inaccessible operations to the same account-scoped result.
        if response.statusCode == 404 { return nil }
        try response.requireSuccess()
        return try MessageCommitReceiptCodec.decode(
            response.body,
            context: context,
            clientMessageID: clientMessageID
        )
    }

    func projection(
        context: MessagingContext,
        receipt: MessageCommitReceipt,
        requireCanonicalWindow: Bool = false, attachment: MediaAttachment? = nil, caption: String = ""
    ) async throws -> Message {
        guard receipt.chatID == context.chatID,
              receipt.senderID == context.currentUserID
        else { throw NexusError.decoding }
        // The exact history-window route intentionally hides deleted rows.
        // A deleted commit is nevertheless a terminal proof that this logical
        // send must never be posted again. Report that terminal state without
        // inventing a sequence, content document or local tombstone message.
        if receipt.deleted || receipt.status == .deleted {
            throw NexusError.server(
                status: 410,
                code: "committed_message_deleted",
                message: nil
            )
        }
        let messageID = try pathSegment(receipt.messageID.rawValue)
        let response = try await client.send(APIRequest(
            method: .get,
            path: "/messages/window/\(messageID)",
            query: [
                URLQueryItem(name: "before_limit", value: "0"),
                URLQueryItem(name: "after_limit", value: "0"),
            ],
            expectedAccountID: context.accountID,
            requiresCurrentCredentialOnResponse: true
        ))
        // A commit can race projection visibility. Never turn that ambiguity
        // into another POST; surface it as a retryable reconciliation failure.
        if response.statusCode == 404 { throw NexusError.transport }
        try response.requireSuccess()
        guard !response.body.isEmpty,
              response.body.count <= Self.maximumProjectionBytes
        else { throw NexusError.decoding }
        let items: [Message]
        if let attachment {
            items = [try LegacyMessageCodec.decodeAttachmentReceipt(response.body, context: context,
                client: receipt.clientMessageID, mediaBaseURL: mediaBaseURL, sent: attachment, caption: caption, window: true)]
        } else if requireCanonicalWindow {
            try LegacyMessageCodec.requireOwnTextReceipt(response.body, context: context, client: receipt.clientMessageID, window: true)
            items = try MessageHistoryWindowCodec.decode(response.body, context: context, target: receipt.messageID,
                before: 0, after: 0, mediaBaseURL: mediaBaseURL).messages
        } else {
            items = try LegacyMessageCodec.decodePage(response.body, context: context, limit: 2, mediaBaseURL: mediaBaseURL).items
        }
        guard items.count == 1, let message = items.first,
              message.accountID == context.accountID,
              message.chatID == context.chatID,
              message.messageID == receipt.messageID,
              message.clientMessageID == receipt.clientMessageID,
              message.senderID == receipt.senderID,
              message.isOutgoing,
              message.sequence.map({ $0 >= 0 }) ?? true
        else { throw NexusError.decoding }
        return message
    }

    func reconciledMessage(
        context: MessagingContext,
        clientMessageID: ClientMessageID,
        requireCanonicalWindow: Bool = false
    ) async throws -> Message? {
        guard let receipt = try await receipt(
            context: context,
            clientMessageID: clientMessageID
        ) else { return nil }
        return try await projection(context: context, receipt: receipt, requireCanonicalWindow: requireCanonicalWindow)
    }

    private func validatedClientID(_ value: String) throws -> String {
        let bytes = value.utf8
        guard !bytes.isEmpty, bytes.count <= 120,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else {
            throw NexusError.invalidInput(
                field: "client_temp_id",
                message: "Некорректный идентификатор операции"
            )
        }
        return value
    }

    private func pathSegment(_ value: String) throws -> String {
        guard UUID(uuidString: value) != nil else {
            throw NexusError.decoding
        }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        guard let encoded = value.addingPercentEncoding(
            withAllowedCharacters: allowed
        ) else { throw NexusError.decoding }
        return encoded
    }
}
