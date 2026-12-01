import Foundation
import NexusCore
import NexusDomain
import NexusNetworking

public enum PersonalChatContractError: LocalizedError, Equatable, Sendable {
    case invalidPeer
    case unavailable

    public var errorDescription: String? {
        switch self {
        case .invalidPeer:
            "Некорректный идентификатор собеседника."
        case .unavailable:
            "Не удалось открыть личный чат. Повторите попытку."
        }
    }
}

/// Exact native adapter for the legacy contact -> personal chat flow. A 409
/// never fabricates a local conversation: the authoritative `/by-user` row is
/// fetched and decoded before navigation.
public actor LivePersonalChatService {
    private struct CreateBody: Encodable, Sendable {
        let type = "personal"
        let participantIDs: [String]

        enum CodingKeys: String, CodingKey {
            case type
            case participantIDs = "participant_ids"
        }
    }

    private let client: any NexusHTTPClient
    private let decoder: ChatListWireDecoder

    public init(
        client: any NexusHTTPClient,
        mediaBaseURL: URL? = nil
    ) {
        self.client = client
        decoder = ChatListWireDecoder(mediaBaseURL: mediaBaseURL)
    }

    public func findOrCreate(
        peerID: String,
        accountID: AccountID
    ) async throws -> ChatSummary {
        let peer = try Self.peerSegment(peerID)
        let body = CreateBody(participantIDs: [peerID.trimmingCharacters(in: .whitespacesAndNewlines)])
        let create = APIRequest(
            method: .post, path: "/chats/", headers: ["Content-Type": "application/json"],
            body: try NexusJSON.encoder().encode(body), allowsAuthenticationRetry: true,
            expectedAccountID: accountID, requiresCurrentCredentialOnResponse: true, timeout: .seconds(30)
        )
        let response = try await client.send(create)
        if response.isSuccess {
            return try personalChat(response, accountID: accountID)
        }
        guard response.statusCode == 409 else {
            throw response.mappedError()
        }

        let existing = try await client.send(
            APIRequest(
                method: .get,
                path: "/chats/by-user/\(peer)",
                expectedAccountID: accountID, requiresCurrentCredentialOnResponse: true,
                timeout: .seconds(20)
            )
        )
        try existing.requireSuccess()
        return try personalChat(existing, accountID: accountID)
    }

    private func personalChat(_ response: HTTPResponse, accountID: AccountID) throws -> ChatSummary {
        let chat = try decoder.decodeSingle(response.body, accountID: accountID)
        guard chat.kind == .personal else { throw PersonalChatContractError.unavailable }
        return chat
    }

    private static func peerSegment(_ value: String) throws -> String {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != ".", clean != "..", clean.utf8.count <= 256,
              !clean.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw PersonalChatContractError.invalidPeer }
        let allowed = CharacterSet.alphanumerics.union(
            CharacterSet(charactersIn: "-._~")
        )
        guard let encoded = clean.addingPercentEncoding(
            withAllowedCharacters: allowed
        ), !encoded.isEmpty else {
            throw PersonalChatContractError.invalidPeer
        }
        return encoded
    }
}
