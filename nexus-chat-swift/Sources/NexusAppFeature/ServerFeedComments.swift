import Foundation
import NexusCore
import NexusDomain
import NexusFeed
import NexusNetworking

enum ServerFeedComments {
    struct Continuation: Sendable {
        fileprivate let postID: UUID
        fileprivate let binding: ServerFeedBinding
    }

    struct Page {
        let items: [FeedComment]
        let continuation: Continuation?
        let total: Int
        let windowLimitReached: Bool
    }

    private struct Read: Encodable {
        let kind = "comments"
        let postId: String
        let postRevision: String
        let limit: Int
        let requestedCursor: String?
        let previous: ServerFeedBinding?
    }

    private struct Response: Decodable {
        let items: [Row]
        let total: String
        let nextCursor: String?
        let windowLimitReached: Bool
    }

    struct Row: Decodable {
        struct Quote: Decodable {
            let commentId: String
            let authorLabel, text: String?
            let unavailable: Bool?
        }

        let recordType: String?
        let commentId, postId, createdAt: String
        let revision: String?
        let deletedAt, editedAt: String?
        let author: ServerFeedActor?
        let body: ServerFeedRichText?
        let quote: Quote?
        let media: [ServerFeedMedia]?
        let voice, sticker: ServerFeedMedia?
        let selectedReaction: FeedReactionKind?
        let allowedActions: [String]?
        let reactions: [String: String]?

        func presentation() throws -> FeedComment? {
            let created = try ServerFeedValues.date(createdAt)
            if recordType == "unavailable_comment" {
                // A deleted anchor can retain its place without retaining its old contents.
                // Moderation without a deletion timestamp has no corresponding local row.
                guard let deletedAt else { return nil }
                return FeedComment(id: commentId.lowercased(), postID: postId.lowercased(), author: FeedAuthor(id: "", name: ""),
                    body: "", createdAt: created, deletedAt: try ServerFeedValues.date(deletedAt))
            }
            guard let author, let body, let media, let reactions else { throw FeedError.unavailable }
            var attachments = try media.map { try $0.media() }
            if let sticker { attachments.append(try sticker.media()) }
            var recording: FeedCommentVoice?
            if let voice {
                let resource = try voice.media()
                if let duration = resource.durationSeconds, duration > 0 {
                    recording = FeedCommentVoice(media: resource, duration: duration, waveform: [])
                } else {
                    attachments.append(resource)
                }
            }
            let quoted = quote.flatMap { value -> FeedCommentQuote? in
                guard value.unavailable != true, let name = value.authorLabel, let text = value.text else { return nil }
                return FeedCommentQuote(commentID: value.commentId.lowercased(), authorName: name, text: text)
            }
            let totals = try FeedReactionKind.allCases.compactMap { kind -> FeedReaction? in
                guard let raw = reactions[kind.rawValue] else { return nil }
                let count = try ServerFeedValues.count(raw)
                return count > 0 || kind == selectedReaction
                    ? FeedReaction(kind: kind, count: count, isSelected: kind == selectedReaction) : nil
            }
            var result = FeedComment(id: commentId.lowercased(), postID: postId.lowercased(), author: author.author, body: body.text,
                createdAt: created, media: attachments, voice: recording, reply: quoted, reactions: totals,
                editedAt: try editedAt.map(ServerFeedValues.date))
            result.serverAllowedActions = allowedActions.map(Set.init)
            result.serverRevision = revision
            return result
        }
    }

    static func firstPage(client: any NexusHTTPClient, accountID: AccountID, postID: String,
                          postRevision: String) async throws -> [FeedComment] {
        try await page(client: client, accountID: accountID, postID: postID, postRevision: postRevision,
                       continuation: nil).items
    }

    static func page(client: any NexusHTTPClient, accountID: AccountID, postID: String,
                     postRevision: String, continuation: Continuation?) async throws -> Page {
        guard UUID(uuidString: accountID.rawValue) != nil, let id = UUID(uuidString: postID),
              let firstDigit = postRevision.utf8.first, (49...57).contains(firstDigit),
              postRevision.utf8.count <= 19, postRevision.utf8.allSatisfy({ (48...57).contains($0) })
        else { throw FeedError.unavailable }

        let limit = 20
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let continuation {
            guard continuation.postID == id, continuation.binding.account == accountID.rawValue.lowercased(),
                  continuation.binding.watermark == postRevision, let cursor = continuation.binding.nextCursor,
                  !cursor.isEmpty, cursor.utf8.count <= 2_048 else { throw FeedError.staleCursor }
            query.append(URLQueryItem(name: "cursor", value: cursor))
        }
        try Task.checkCancellation()
        let response = try await client.send(APIRequest(method: .get, path: "/feed/posts/\(postID)/comments",
            query: query, allowsAuthenticationRetry: true, expectedAccountID: accountID,
            requiresCurrentCredentialOnResponse: true))
        try Task.checkCancellation()
        switch response.statusCode {
        case 200: break
        case 401: throw FeedError.sessionChanged
        case 403: throw FeedError.permissionDenied
        case 404: throw FeedError.notFound
        default: try response.requireSuccess(); throw FeedError.unavailable
        }
        let read = Read(postId: postID, postRevision: postRevision, limit: limit,
                        requestedCursor: continuation?.binding.nextCursor, previous: continuation?.binding)
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let checked = try FeedServerReadValidation.validate(account: accountID.rawValue,
            read: encoder.encode(read), response: response.body)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let envelope = try decoder.decode(FeedServerEnvelope<Response>.self, from: checked)
        guard envelope.version == 1, envelope.ok, let result = envelope.result,
              let binding = result.binding, binding.account == accountID.rawValue.lowercased(),
              binding.watermark == postRevision, binding.nextCursor == result.body.nextCursor else {
            if envelope.error?.code == "feed_stale" { throw FeedError.staleCursor }
            throw FeedError.unavailable
        }
        return try Page(items: result.body.items.compactMap { try $0.presentation() },
            continuation: result.body.nextCursor.map { _ in Continuation(postID: id, binding: binding) },
            total: ServerFeedValues.count(result.body.total), windowLimitReached: result.body.windowLimitReached)
    }
}
