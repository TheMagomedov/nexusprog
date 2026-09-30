import Foundation
import NexusNetworking

public protocol NexusStoriesAPI: Sendable {
    func fetchActiveStories(limit: Int, cursor: String?) async throws -> StoryPage
    func fetchStories(userID: String) async throws -> StoryGroup
    func createStory(_ draft: StoryCreateDraft) async throws -> StoryItem
    func uploadStoryMedia(fileURL: URL, mimeType: String) async throws -> URL
    func markViewed(storyID: String) async throws
    func setReaction(storyID: String, emoji: String) async throws -> StoryItem
    func deleteReaction(storyID: String) async throws -> StoryItem
    func reply(storyID: String, text: String) async throws
    func deleteStory(storyID: String) async throws
    func fetchArchivedStories(days: Int, limit: Int) async throws -> [StoryItem]
    func fetchViewers(storyID: String, limit: Int) async throws
        -> [StoryOwnerSummary]
}

public extension NexusStoriesAPI {
    func fetchArchivedStories(days: Int, limit: Int) async throws -> [StoryItem] {
        _ = days
        _ = limit
        throw StoriesContractError.unavailable
    }

    func fetchViewers(
        storyID: String,
        limit: Int
    ) async throws -> [StoryOwnerSummary] {
        _ = storyID
        _ = limit
        throw StoriesContractError.unavailable
    }
}

public actor LiveNexusStoriesAPI: NexusStoriesAPI {
    public static let maximumUploadBytes = 100 * 1_024 * 1_024

    private let client: any NexusHTTPClient
    private let decoder: StoriesWireDecoder

    public init(client: any NexusHTTPClient, mediaBaseURL: URL? = nil) {
        self.client = client
        self.decoder = StoriesWireDecoder(mediaBaseURL: mediaBaseURL)
    }

    public func fetchActiveStories(
        limit: Int = 250,
        cursor: String? = nil
    ) async throws -> StoryPage {
        guard (1...500).contains(limit) else {
            throw StoriesContractError.invalidDraft("limit")
        }
        // The current REST contract is a bounded feed, not a cursor endpoint.
        // Keep the protocol parameter source-compatible while never emitting
        // an undocumented query item that the server cannot resume.
        _ = cursor
        let query = [URLQueryItem(name: "limit", value: String(limit))]
        let response = try await client.send(
            APIRequest(method: .get, path: "/stories/", query: query)
        )
        try response.requireSuccess()
        guard response.statusCode == 200 else {
            throw StoriesContractError.unexpectedStatus(response.statusCode)
        }
        return try decoder.decodePage(response.body)
    }

    public func fetchStories(userID: String) async throws -> StoryGroup {
        let user = try Self.pathComponent(userID)
        let response = try await client.send(
            APIRequest(method: .get, path: "/stories/users/\(user)")
        )
        try response.requireSuccess()
        guard response.statusCode == 200 else {
            throw StoriesContractError.unexpectedStatus(response.statusCode)
        }
        return try decoder.decodeGroup(response.body)
    }

    public func createStory(_ draft: StoryCreateDraft) async throws -> StoryItem {
        let payload = StoryCreatePayload(draft: draft)
        let response = try await client.send(
            APIRequest.json(
                method: .post,
                path: "/stories/",
                body: payload,
                allowsAuthenticationRetry: true
            )
        )
        try response.requireSuccess()
        guard response.statusCode == 200 || response.statusCode == 201 else {
            throw StoriesContractError.unexpectedStatus(response.statusCode)
        }
        return try decoder.decodeStory(response.body)
    }

    public func uploadStoryMedia(
        fileURL: URL,
        mimeType: String
    ) async throws -> URL {
        guard fileURL.isFileURL else {
            throw StoriesContractError.unsupportedMedia
        }
        let mime = mimeType.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard (mime.hasPrefix("image/") || mime.hasPrefix("video/")),
              !mime.contains("\r"), !mime.contains("\n"), mime.count <= 127
        else { throw StoriesContractError.unsupportedMedia }

        let values: URLResourceValues
        do {
            values = try fileURL.resourceValues(forKeys: [
                .fileSizeKey, .isRegularFileKey, .isReadableKey,
            ])
        } catch {
            throw StoriesContractError.unsupportedMedia
        }
        guard values.isRegularFile == true, values.isReadable != false else {
            throw StoriesContractError.unsupportedMedia
        }
        if let size = values.fileSize, size > Self.maximumUploadBytes {
            throw StoriesContractError.fileTooLarge(
                maxBytes: Self.maximumUploadBytes
            )
        }
        let boundary = "NexusBoundary-\(UUID().uuidString)"
        let multipart = try StoryMultipartFileBody.make(
            source: fileURL,
            filename: fileURL.lastPathComponent,
            mimeType: mime,
            boundary: boundary,
            maximumSourceBytes: Self.maximumUploadBytes
        )
        defer { multipart.removeTemporaryFile() }
        guard let fileBody = multipart.requestBody else {
            throw StoriesContractError.unsupportedMedia
        }
        let response = try await client.send(
            APIRequest(
                method: .post,
                path: "/files/upload",
                headers: [
                    "Content-Type": "multipart/form-data; boundary=\(boundary)",
                    "Content-Length": String(multipart.byteCount),
                ],
                fileBody: fileBody,
                allowsAuthenticationRetry: true,
                timeout: .seconds(120)
            )
        )
        try response.requireSuccess()
        guard response.statusCode == 200 || response.statusCode == 201 else {
            throw StoriesContractError.unexpectedStatus(response.statusCode)
        }
        return try decoder.decodeUploadedURL(response.body)
    }

    public func markViewed(storyID: String) async throws {
        let id = try Self.pathComponent(storyID)
        let response = try await client.send(
            APIRequest(
                method: .post,
                path: "/stories/\(id)/view",
                allowsAuthenticationRetry: true
            )
        )
        try response.requireSuccess()
        guard response.statusCode == 200 || response.statusCode == 201 else {
            throw StoriesContractError.unexpectedStatus(response.statusCode)
        }
    }

    public func setReaction(
        storyID: String,
        emoji: String
    ) async throws -> StoryItem {
        struct Body: Encodable, Sendable { let emoji: String }
        let id = try Self.pathComponent(storyID)
        let emoji = try Self.cleanReaction(emoji)
        let response = try await client.send(
            APIRequest.json(
                method: .post,
                path: "/stories/\(id)/reaction",
                body: Body(emoji: emoji),
                allowsAuthenticationRetry: true
            )
        )
        try response.requireSuccess()
        guard response.statusCode == 200 else {
            throw StoriesContractError.unexpectedStatus(response.statusCode)
        }
        return try decoder.decodeStory(response.body)
    }

    public func deleteReaction(storyID: String) async throws -> StoryItem {
        let id = try Self.pathComponent(storyID)
        let response = try await client.send(
            APIRequest(
                method: .delete,
                path: "/stories/\(id)/reaction",
                allowsAuthenticationRetry: true
            )
        )
        try response.requireSuccess()
        guard response.statusCode == 200 else {
            throw StoriesContractError.unexpectedStatus(response.statusCode)
        }
        return try decoder.decodeStory(response.body)
    }

    public func reply(storyID: String, text: String) async throws {
        struct Body: Encodable, Sendable { let text: String }
        let id = try Self.pathComponent(storyID)
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.unicodeScalars.count <= 1_000 else {
            throw StoriesContractError.invalidDraft("text")
        }
        let response = try await client.send(
            APIRequest.json(
                method: .post,
                path: "/stories/\(id)/reply",
                body: Body(text: text),
                allowsAuthenticationRetry: true
            )
        )
        try response.requireSuccess()
        guard response.statusCode == 200 || response.statusCode == 201 else {
            throw StoriesContractError.unexpectedStatus(response.statusCode)
        }
    }

    public func deleteStory(storyID: String) async throws {
        let id = try Self.pathComponent(storyID)
        let response = try await client.send(
            APIRequest(
                method: .delete,
                path: "/stories/\(id)",
                allowsAuthenticationRetry: true
            )
        )
        try response.requireSuccess()
        guard response.statusCode == 200 || response.statusCode == 204 else {
            throw StoriesContractError.unexpectedStatus(response.statusCode)
        }
    }

    public func fetchArchivedStories(
        days: Int = 30,
        limit: Int = 100
    ) async throws -> [StoryItem] {
        guard (1...365).contains(days) else {
            throw StoriesContractError.invalidDraft("days")
        }
        guard (1...300).contains(limit) else {
            throw StoriesContractError.invalidDraft("limit")
        }
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/stories/me/archive",
                query: [
                    URLQueryItem(name: "days", value: String(days)),
                    URLQueryItem(name: "limit", value: String(limit)),
                ]
            )
        )
        try response.requireSuccess()
        guard response.statusCode == 200 else {
            throw StoriesContractError.unexpectedStatus(response.statusCode)
        }
        return try decoder.decodeStoryList(response.body)
    }

    public func fetchViewers(
        storyID: String,
        limit: Int = 200
    ) async throws -> [StoryOwnerSummary] {
        guard (1...500).contains(limit) else {
            throw StoriesContractError.invalidDraft("limit")
        }
        let id = try Self.pathComponent(storyID)
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/stories/\(id)/views",
                query: [URLQueryItem(name: "limit", value: String(limit))]
            )
        )
        try response.requireSuccess()
        guard response.statusCode == 200 else {
            throw StoriesContractError.unexpectedStatus(response.statusCode)
        }
        return try decoder.decodeOwners(response.body)
    }

    private static func pathComponent(_ value: String) throws -> String {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 512,
              !clean.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw StoriesContractError.invalidIdentifier }
        let allowed = CharacterSet.alphanumerics.union(
            CharacterSet(charactersIn: "-._~")
        )
        guard let encoded = clean.addingPercentEncoding(
            withAllowedCharacters: allowed
        ), !encoded.isEmpty else {
            throw StoriesContractError.invalidIdentifier
        }
        return encoded
    }

    private static func cleanReaction(_ value: String) throws -> String {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.unicodeScalars.count <= 16,
              !clean.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw StoriesContractError.invalidDraft("emoji") }
        return clean
    }

}

private struct StoryCreatePayload: Encodable, Sendable {
    let mediaURL: String?
    let mediaType: String
    let caption: String?
    let backgroundColor: String?
    let durationSeconds: Int?
    let expiresInHours: Int?
    let audience: String
    let includeUserIDs: [String]?
    let excludeUserIDs: [String]?
    let channelID: String?

    init(draft: StoryCreateDraft) {
        mediaURL = draft.mediaURL?.absoluteString
        mediaType = draft.mediaKind.rawValue
        caption = draft.caption
        backgroundColor = draft.backgroundColor
        durationSeconds = draft.durationSeconds
        expiresInHours = draft.expiresInHours
        audience = draft.audience.channelID != nil
            || draft.audience.audience == .everyone ? "global" : "contacts"
        includeUserIDs = draft.audience.includedUserIDs.isEmpty
            ? nil : draft.audience.includedUserIDs
        excludeUserIDs = draft.audience.excludedUserIDs.isEmpty
            ? nil : draft.audience.excludedUserIDs
        channelID = draft.audience.channelID
    }

    enum CodingKeys: String, CodingKey {
        case mediaURL = "media_url"
        case mediaType = "media_type"
        case caption
        case backgroundColor = "background_color"
        case durationSeconds = "duration_seconds"
        case expiresInHours = "expires_in_hours"
        case audience
        case includeUserIDs = "include_user_ids"
        case excludeUserIDs = "exclude_user_ids"
        case channelID = "channel_id"
    }
}
