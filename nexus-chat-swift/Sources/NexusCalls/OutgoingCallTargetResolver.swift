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
        accountID: AccountID,
        matchingPeer requestedPeer: String? = nil
    ) async throws -> OutgoingCallTarget {
        let chatSegment = try Self.pathSegment(chatID)
        let current = try Self.identifier(currentUserID)
        guard current.utf8.elementsEqual(currentUserID.utf8), accountID.rawValue.utf8.elementsEqual(current.utf8) else {
            throw OutgoingCallTargetError.accountOwnershipMismatch
        }
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/chats/\(chatSegment)",
                expectedAccountID: accountID, requiresCurrentCredentialOnResponse: true
            )
        )
        try response.requireSuccess()

        let root: Any
        do { root = try JSONSerialization.jsonObject(with: response.body) }
        catch { throw OutgoingCallTargetError.malformedResponse }
        guard let object = Self.chatObject(root),
              let returnedChat = try Self.exactIdentifier(in: object, keys: ["id", "chat_id", "chatId"]),
              returnedChat.utf8.elementsEqual(chatID.utf8)
        else { throw OutgoingCallTargetError.malformedResponse }
        let kinds = ["type", "kind"].compactMap { object[$0] }
        guard !kinds.isEmpty, kinds.allSatisfy({ value in
            guard let kind = (value as? String)?.lowercased() else { return false }
            return ["personal", "private", "direct"].contains(kind)
        }) else { throw OutgoingCallTargetError.unsupportedChat }

        var listedIDs: Set<String>?
        var participants: [String: [String: Any]] = [:]
        for key in ["participant_ids", "participantIds"] {
            guard let field = object[key] else { continue }
            guard let ids = field as? [String] else { throw OutgoingCallTargetError.malformedResponse }
            var unique = Set<String>()
            for id in ids {
                guard try Self.identifier(id) == id, unique.insert(id).inserted else { throw OutgoingCallTargetError.malformedResponse }
            }
            guard listedIDs == nil || listedIDs == unique else { throw OutgoingCallTargetError.malformedResponse }
            listedIDs = unique
        }
        if let field = object["participants"] {
            guard let records = field as? [[String: Any]] else { throw OutgoingCallTargetError.malformedResponse }
            for record in records {
                let flat = try Self.exactIdentifier(in: record, keys: ["id", "user_id", "userId"])
                let user = record["user"] as? [String: Any]
                let nested = try user.flatMap { try Self.exactIdentifier(in: $0, keys: ["id", "user_id", "userId"]) }
                guard record["user"] == nil || user != nil, let id = flat ?? nested,
                      flat == nil || nested.map({ $0.utf8.elementsEqual(id.utf8) }) != false,
                      participants.updateValue(record, forKey: id) == nil
                else { throw OutgoingCallTargetError.malformedResponse }
            }
        }
        let detailedIDs = Set(participants.keys)
        // The metadata array may describe only some of the listed users.
        let participantIDs = listedIDs ?? detailedIDs
        guard detailedIDs.isSubset(of: participantIDs) else { throw OutgoingCallTargetError.malformedResponse }
        guard participantIDs.contains(where: { $0.utf8.elementsEqual(current.utf8) }) else {
            throw OutgoingCallTargetError.currentUserNotParticipant
        }
        let peers = participantIDs.filter { !$0.utf8.elementsEqual(current.utf8) }
        guard peers.count == 1, let peer = peers.first,
              let peerID = try? CallUserID(peer)
        else { throw OutgoingCallTargetError.peerNotFound }

        if let requestedPeer, !peer.utf8.elementsEqual(requestedPeer.utf8) { throw OutgoingCallTargetError.peerNotFound }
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

    private static func exactIdentifier(in object: [String: Any], keys: [String]) throws -> String? {
        var result: String?
        for key in keys {
            guard let raw = object[key] else { continue }
            guard let id = raw as? String, try identifier(id) == id,
                  result.map({ $0.utf8.elementsEqual(id.utf8) }) ?? true
            else { throw OutgoingCallTargetError.malformedResponse }
            result = id
        }
        return result
    }

    private static func pathSegment(_ value: String) throws -> String {
        let clean = try identifier(value)
        guard clean == value, clean != ".", clean != ".." else { throw OutgoingCallTargetError.invalidChatID }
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
