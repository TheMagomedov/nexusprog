import Foundation
import NexusDomain
import NexusFeed
import NexusNetworking
import Testing
@testable import NexusAppFeature

@Suite struct ServerFeedCommentsTests {
    private static let account = AccountID("1cadccb9-a230-4139-8a69-8ca02da2f39f")
    private static let post = "25b7e642-d4de-43d3-964d-7a13abaaa81a"
    private static let comment = "d831cc77-938a-485a-a4e9-1946beed121a"
    private static let tombstone = "cbd9bb19-19a2-4c33-9caf-20b650863869"

    private actor Client: NexusHTTPClient {
        private var responses: [HTTPResponse]
        private(set) var requests: [APIRequest] = []

        init(_ responses: [HTTPResponse]) { self.responses = responses }

        func send(_ request: APIRequest) async throws -> HTTPResponse {
            requests.append(request)
            guard !responses.isEmpty else { throw FeedError.unavailable }
            return responses.removeFirst()
        }
    }

    private static func response(empty: Bool = false, revision: String = "12") throws -> HTTPResponse {
        let null = NSNull()
        let visible: [String: Any] = [
            "comment_id": comment, "post_id": post, "revision": "1",
            "author": ["actor_id": account.rawValue, "display_name": "Аня"],
            "body": ["text": "Обсудим макет?"], "media": [], "voice": null, "sticker": null,
            "reply_to_comment_id": tombstone,
            "quote": ["comment_id": tombstone, "revision": "1", "author_label": "скрытое имя",
                      "text": "скрытый текст", "unavailable": true],
            "created_at": "2026-10-28T15:00:00Z", "edited_at": null, "deleted_at": null,
            "moderation_state": "visible", "reactions": ["heart": "7"],
            "selected_reaction": "heart", "allowed_actions": [],
        ]
        var withdrawn = visible
        withdrawn["comment_id"] = tombstone
        withdrawn["deleted_at"] = "2026-10-29T15:00:00Z"
        let envelope: [String: Any] = [
            "post_revision": revision, "total": "7", "next_cursor": empty ? null as Any : "opaque",
            "feed_session_id": account.rawValue, "query_fingerprint": "test", "window_limit_reached": false,
            "items": empty ? [] : [visible, withdrawn],
        ]
        return try HTTPResponse(statusCode: 200, headers: [:], body: JSONSerialization.data(withJSONObject: envelope))
    }

    @Test func projectsOwnedCommentsAndRefusesCrossAccountCursorBeforeSending() async throws {
        let client = try Client([Self.response(), Self.response(empty: true)])
        let page = try await ServerFeedComments.page(client: client, accountID: Self.account,
            postID: Self.post, postRevision: "12", continuation: nil)
        #expect(page.total == 7)
        #expect(page.items.map(\.id) == [Self.comment, Self.tombstone])
        #expect(page.items[0].body == "Обсудим макет?")
        #expect(page.items[0].selectedReaction == .heart)
        #expect(page.items[0].reply == nil)
        #expect(page.items[1].isDeleted && page.items[1].body.isEmpty && page.items[1].author.name.isEmpty)
        let continuation = try #require(page.continuation)
        await #expect(throws: FeedError.staleCursor) {
            _ = try await ServerFeedComments.page(client: client, accountID: AccountID(Self.tombstone),
                postID: Self.post, postRevision: "12", continuation: continuation)
        }
        let end = try await ServerFeedComments.page(client: client, accountID: Self.account,
            postID: Self.post, postRevision: "12", continuation: continuation)
        #expect(end.continuation == nil && end.items.isEmpty)
        let requests = await client.requests
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.method == .get && $0.requiresAuthentication
            && $0.requiresCurrentCredentialOnResponse && $0.expectedAccountID == Self.account
            && $0.path == "/feed/posts/\(Self.post)/comments" })
        #expect(requests[0].query.allSatisfy { $0.name != "cursor" })
        #expect(requests[1].query.contains(URLQueryItem(name: "cursor", value: "opaque")))
    }

    @Test func staleRevisionAndLostAccessCannotExposeDiscardedContent() async throws {
        let client = try Client([Self.response(revision: "13"), HTTPResponse(statusCode: 403, headers: [:], body: Data())])
        await #expect(throws: FeedError.staleCursor) {
            _ = try await ServerFeedComments.firstPage(client: client, accountID: Self.account, postID: Self.post, postRevision: "12")
        }
        await #expect(throws: FeedError.permissionDenied) {
            _ = try await ServerFeedComments.firstPage(client: client, accountID: Self.account, postID: Self.post, postRevision: "12")
        }
    }
}
