import Foundation
import NexusCore
import NexusDomain
import NexusNetworking

public struct OutgoingCallTarget: Equatable, Sendable {
    public let peerID: CallUserID
    public let displayName: String
    public let chatID: String?

    public init(
        peerID: CallUserID,
        displayName: String,
        chatID: String? = nil
    ) {
        self.peerID = peerID
        self.displayName = displayName
        self.chatID = chatID
    }
}

public enum OutgoingCallTargetError: Error, Equatable, Sendable {
    case invalidChatID
    case accountOwnershipMismatch
    case unsupportedChat
    case currentUserNotParticipant
    case peerNotFound
    case malformedResponse
}

/// Resolves a direct-call peer from the authoritative chat detail rather than
/// guessing that a chat id equals a user id. This mirrors legacy `getChat` +
/// `getPeerId` capability checks and fails closed for secret/group/channel/
/// saved chats.
public actor LiveOutgoingCallTargetResolver {
    private let client: any NexusHTTPClient

    public init(client: any NexusHTTPClient) { self.client = client }

    public func resolve(
        chatID: String,
        currentUserID: String,
        accountID: AccountID
    ) async throws -> OutgoingCallTarget {
        let chatSegment = try Self.pathSegment(chatID)
        let current = try Self.identifier(currentUserID)
        guard accountID.rawValue == current else {
            throw OutgoingCallTargetError.accountOwnershipMismatch
        }
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/chats/\(chatSegment)",
                expectedAccountID: accountID
            )
        )
        try response.requireSuccess()

        let root: Any
        do { root = try JSONSerialization.jsonObject(with: response.body) }
        catch { throw OutgoingCallTargetError.malformedResponse }
        guard let object = Self.chatObject(root) else {
            throw OutgoingCallTargetError.malformedResponse
        }
        let kind = Self.text(object["type"] ?? object["kind"])?.lowercased()
        guard kind == "personal" || kind == "private" else {
            throw OutgoingCallTargetError.unsupportedChat
        }

        var participantIDs = Set<String>()
        var participants: [String: [String: Any]] = [:]
        if let rawIDs = object["participant_ids"] as? [Any]
            ?? object["participantIds"] as? [Any]
        {
            for raw in rawIDs {
                if let id = Self.text(raw), (try? Self.identifier(id)) != nil {
                    participantIDs.insert(id)
                }
            }
        }
        if let rawParticipants = object["participants"] as? [Any] {
            for case let raw as [String: Any] in rawParticipants {
                let user = raw["user"] as? [String: Any]
                let id = Self.text(
                    raw["id"] ?? raw["user_id"] ?? raw["userId"]
                        ?? user?["id"] ?? user?["user_id"]
                )
                if let id, (try? Self.identifier(id)) != nil {
                    participantIDs.insert(id)
                    participants[id] = raw
                }
            }
        }

        guard participantIDs.contains(current) else {
            throw OutgoingCallTargetError.currentUserNotParticipant
        }
        let peers = participantIDs.filter { $0 != current }.sorted()
        guard peers.count == 1, let peer = peers.first,
              let peerID = try? CallUserID(peer)
        else { throw OutgoingCallTargetError.peerNotFound }

        let participant = participants[peer]
        let nestedUser = participant?["user"] as? [String: Any]
        let name = Self.firstText(
            participant ?? [:],
            keys: ["display_name", "displayName", "name", "full_name", "username"]
        ) ?? Self.firstText(
            nestedUser ?? [:],
            keys: ["display_name", "displayName", "name", "full_name", "username"]
        ) ?? Self.text(object["title"] ?? object["name"])
            ?? "Пользователь"

        return OutgoingCallTarget(
            peerID: peerID,
            displayName: name,
            chatID: chatID
        )
    }

    private static func chatObject(_ value: Any, depth: Int = 0)
        -> [String: Any]?
    {
        guard depth < 5, let object = value as? [String: Any] else {
            return nil
        }
        if object["id"] != nil || object["participant_ids"] != nil
            || object["participants"] != nil
        {
            return object
        }
        for key in ["data", "chat", "result"] {
            if let nested = object[key],
               let found = chatObject(nested, depth: depth + 1)
            {
                return found
            }
        }
        return nil
    }

    private static func pathSegment(_ value: String) throws -> String {
        let clean = try identifier(value)
        let allowed = CharacterSet.alphanumerics.union(
            CharacterSet(charactersIn: "-._~")
        )
        guard let encoded = clean.addingPercentEncoding(
            withAllowedCharacters: allowed
        ), !encoded.isEmpty else {
            throw OutgoingCallTargetError.invalidChatID
        }
        return encoded
    }

    private static func identifier(_ value: String) throws -> String {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 256,
              !clean.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw OutgoingCallTargetError.invalidChatID }
        return clean
    }

    private static func text(_ value: Any?) -> String? {
        let raw: String
        if let value = value as? String { raw = value }
        else if let value = value as? NSNumber { raw = value.stringValue }
        else { return nil }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty || clean == "null" ? nil : clean
    }

    private static func firstText(
        _ object: [String: Any],
        keys: [String]
    ) -> String? {
        for key in keys {
            if let value = text(object[key]) { return value }
        }
        return nil
    }
}
