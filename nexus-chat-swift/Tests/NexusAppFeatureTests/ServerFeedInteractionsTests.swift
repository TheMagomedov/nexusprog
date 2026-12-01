import Foundation
import NexusCore
import NexusDomain
import NexusFeed
import NexusNetworking
import NexusPersistence
import Testing
@testable import NexusAppFeature

@Suite("Server Feed mutations through the account repository")
struct ServerFeedInteractionsTests {
    private static let account = "bad52957-440a-4078-a574-cbc2e3a68615"
    private static let post = "39b29de2-df2a-462e-911d-00838b997455"
    private static let comment = "11240d43-40b1-42b0-802a-a13fa96a6639"

    private struct Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let database: NexusDatabase
        let client: Client
        init(_ responses: [Outcome], status: String = "accepted") throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            database = try NexusDatabase(path: directory.appendingPathComponent("account.db").path)
            client = Client(responses, status: status)
        }
        func repository(database: NexusDatabase? = nil, account: String = ServerFeedInteractionsTests.account.uppercased()) -> ServerFeedRepository {
            ServerFeedRepository(context: FeedContext(accountID: account, userID: account, displayName: "Reader"),
                                 client: client, database: database ?? self.database)
        }
        func reopen() throws -> ServerFeedRepository {
            repository(database: try NexusDatabase(path: directory.appendingPathComponent("account.db").path))
        }
        func rows() async throws -> [FeedCommandRecord] {
            try await database.pendingFeedCommands(accountID: AccountID(ServerFeedInteractionsTests.account))
        }
        func remove() { try? FileManager.default.removeItem(at: directory) }
    }

    private enum Outcome { case accepted, lost, refused(Int), limited(String), rejected, diverged, delayed }

    private actor Client: NexusHTTPClient {
        var requests: [APIRequest] = []
        var commands: [Data] = []
        private var outcomes: [Outcome]
        private var lookup: String
        private var reaction: String?
        private var commentReaction: String?
        private var bookmarked = false
        private var forbiddenTarget = false
        private var commandPath: String?
        private var posted: CheckedContinuation<Void, Never>?
        private var waiter: CheckedContinuation<Void, Never>?

        init(_ outcomes: [Outcome], status: String) {
            self.outcomes = outcomes
            lookup = status
        }
        func waitForPost() async {
            if posted != nil { return }
            await withCheckedContinuation { waiter = $0 }
        }
        func releasePost() { posted?.resume(); posted = nil }
        func denyTarget() { forbiddenTarget = true }
        func setLookup(_ value: String) { lookup = value }
        func setCommandPath(_ value: String) { commandPath = value }
        func send(_ request: APIRequest) async throws -> HTTPResponse {
            requests.append(request)
            let none = NSNull()
            let postID = ServerFeedInteractionsTests.post, commentID = ServerFeedInteractionsTests.comment
            func reply(_ object: [String: Any], _ status: Int = 200) throws -> HTTPResponse {
                try HTTPResponse(statusCode: status, headers: [:], body: JSONSerialization.data(withJSONObject: object))
            }
            switch request.path {
            case "/public/native-integration":
                var caps: [String: Any] = ["enabled": true]
                if let commandPath { caps["command_path"] = commandPath }
                return try reply(["feed": caps])
            case "/feed/preferences": return try reply(["revision": "1", "bookmarks": bookmarked ? [postID] : []])
            case "/operations/status":
                let op = try #require(request.query.first(where: { $0.name == "operation_id" })?.value)
                guard lookup != "404" else { return try reply([:], 404) }
                let terminal = ["accepted","rejected"].contains(lookup)
                return try reply(["schema_version": 2, "operation_id": op, "status": lookup, "terminal_receipt_found": terminal,
                                  "refetch_required": lookup != "rejected", "reason": terminal ? "retained_receipt" : "receipt_unavailable",
                                  "authoritative_nonacceptance": false, "references": [String: String]()])
            case let path where path.hasPrefix("/feed/posts/") && !path.contains("/comments/"):
                let target = String(path.dropFirst("/feed/posts/".count))
                guard UUID(uuidString: target) != nil else { return try reply([:], 404) }
                if forbiddenTarget { return try reply([:], 403) }
                return try reply(["post_id": target, "revision": "12", "kind": "text",
                    "author": ["actor_id": ServerFeedInteractionsTests.account, "display_name": "Reader"],
                    "community_id": none, "category": "life", "title": "Post", "body": ["text": "Hi"], "tags": [],
                    "media": [], "poll": none, "created_at": "2026-10-28T15:00:00Z", "edited_at": none,
                    "deleted_at": none, "moderation_state": "visible", "accepted_answer_id": none,
                    "is_curator_pick": false, "counters": ["revision": "1", "comments": "1", "reactions": [String: String]()],
                    "viewer": ["reaction": reaction as Any, "saved": bookmarked, "allowed_actions": ["bookmark.set","post.reaction.set"]]])
            case "/feed/posts/" + postID + "/comments/" + commentID:
                if forbiddenTarget { return try reply([:], 403) }
                return try reply(["comment_id": commentID, "post_id": postID, "revision": "12", "created_at": "2026-10-28T15:00:00Z",
                    "author": ["actor_id": ServerFeedInteractionsTests.account, "display_name": "Reader"], "body": ["text":"Reply"],
                    "deleted_at": none, "edited_at": none, "voice": none, "media": [], "sticker": none, "quote": none,
                    "reply_to_comment_id": none, "moderation_state": "visible", "reactions": [String: String](),
                    "selected_reaction": commentReaction as Any, "allowed_actions": ["comment.reaction.set"]])
            case "/feed/commands":
                let body = try #require(request.body)
                commands.append(body)
                let wire = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
                let operation = try #require(wire["operation_id"] as? String)
                guard !outcomes.isEmpty else { throw NexusError.transport }
                let outcome = outcomes.removeFirst()
                let isComment = wire["command"] as? String == "comment.reaction.set"
                switch outcome {
                case let .refused(status): return try reply([:], status)
                case let .limited(after): return HTTPResponse(statusCode: 429, headers: ["Retry-After": after], body: Data())
                case .rejected: return try reply(["status":"rejected", "operation_id":operation, "error":["code":"forbidden"]])
                case .diverged: break
                default:
                    if isComment { commentReaction = wire["reaction"] as? String }
                    else if let saved = wire["enabled"] as? Bool { bookmarked = saved }
                    else { reaction = wire["reaction"] as? String }
                }
                if case .lost = outcome { throw NexusError.transport }
                if case .delayed = outcome {
                    await withCheckedContinuation { posted = $0; waiter?.resume(); waiter = nil }
                }
                return try reply(["operation_id": operation, "status":"accepted",
                                  "result":["record_type":isComment ? "comment" : "post", "id":isComment ? commentID : postID,
                                            "post_id":postID, "revision":"12"]])
            default: throw NexusError.notFound
            }
        }
    }

    @Test("An acknowledged server write with a lost reply recovers by status and canonical GET across restart")
    func lostReply() async throws {
        let f = try Fixture([.lost])
        defer { f.remove() }
        let repo: any FeedRepository = f.repository()
        await #expect(throws: NexusError.transport) { _ = try await repo.perform(.setLike(postID: Self.post, value: true)) }
        let original = try #require(try await f.rows().first)
        let boundary = await f.client.requests.count
        let reopened: any FeedRepository = try f.reopen()
        _ = try await reopened.loadSnapshot()
        #expect(try await f.rows().isEmpty)
        let requests = await f.client.requests
        #expect(requests.dropFirst(boundary).map(\.path) == ["/public/native-integration", "/operations/status",
            "/feed/posts/" + Self.post, "/feed/preferences"])
        #expect(requests.first(where: { $0.path == "/operations/status" })?.query == [URLQueryItem(name: "operation_id", value: original.operationID)])
        let commands = requests.filter { $0.path == "/feed/commands" }
        #expect(commands.count == 1 && commands.first?.allowsAuthenticationRetry == false)
        #expect(requests.filter { $0.requiresAuthentication }.allSatisfy {
            $0.requiresCurrentCredentialOnResponse && $0.expectedAccountID == AccountID(Self.account.uppercased())
        })
    }

    @Test("An explicit retry after 429 preserves the exact operation; refresh never sends a ready row")
    func rateLimitAndConfirmedBookmark() async throws {
        let f = try Fixture([.refused(429), .accepted])
        defer { f.remove() }
        let repository = f.repository()
        let action = FeedAction.setSaved(postID: Self.post, value: true)
        await #expect(throws: FeedError.unavailable) { _ = try await repository.perform(action) }
        let reopened = try f.reopen()
        _ = try await reopened.loadSnapshot()
        #expect(await f.client.commands.count == 1)
        let current = try await reopened.perform(action)
        #expect(current.preferences.serverBookmarks == [Self.post])
        let commands = await f.client.commands
        #expect(commands.count == 2 && commands.first == commands.last)
        #expect(try await f.rows().isEmpty)
    }

    @Test("Retry-After survives process reopening and blocks an early explicit tap with the same operation")
    func retryDeadlineSurvivesReopening() async throws {
        let f = try Fixture([.limited("3600")])
        defer { f.remove() }
        let action = FeedAction.setReaction(postID: Self.post, reaction: .thumbsUp)
        await #expect(throws: FeedError.unavailable) { _ = try await f.repository().perform(action) }
        let original = try #require(try await f.rows().first)
        let reopened = try f.reopen()
        _ = try await reopened.loadSnapshot()
        await #expect(throws: FeedError.unavailable) { _ = try await reopened.perform(action) }
        #expect(await f.client.commands.count == 1)
        let retained = try #require(try await f.rows().first)
        #expect(retained.operationID == original.operationID && retained.state == original.state)
    }

    @Test("Conflict, access denial, unknown and 404 never resend or replace a different desired action")
    func unknownBlocksConflictingDesired() async throws {
        for code in [403, 409] {
            let f = try Fixture([.refused(code)], status: "unknown")
            defer { f.remove() }
            let repository = f.repository()
            let action = FeedAction.setCommentReaction(postID: Self.post, commentID: Self.comment, reaction: .fire)
            await #expect(throws: (any Error).self) { _ = try await repository.perform(action) }
            let previous = try #require(try await f.rows().first)
            for status in ["pending","unknown","404"] {
                await f.client.setLookup(status)
                let different = FeedAction.setCommentReaction(postID: Self.post, commentID: Self.comment, reaction: nil)
                await #expect(throws: FeedError.unavailable) { _ = try await repository.perform(different) }
                #expect(try await f.rows().first?.intent == previous.intent)
            }
            await f.client.setLookup("rejected")
            _ = try await repository.loadSnapshot()
            #expect(try await f.rows().isEmpty)
            #expect(await f.client.commands.count == 1)
        }
    }

    @Test("Current canonical data, terminal rejection and current account determine displayed success")
    func rejectsDivergedStateAndStaleCredentials() async throws {
        let f = try Fixture([.diverged, .rejected, .delayed])
        defer { f.remove() }
        let owner = f.repository()
        let action = FeedAction.setCommentReaction(postID: Self.post, commentID: Self.comment, reaction: .fire)
        for _ in 0..<2 {
            await #expect(throws: FeedError.unavailable) { _ = try await owner.perform(action) }
            #expect(try await f.rows().isEmpty)
        }
        let pending = Task { try await owner.perform(action) }
        await f.client.waitForPost()
        await owner.revokeReadAccess()
        await f.client.releasePost()
        await #expect(throws: FeedError.permissionDenied) { _ = try await pending.value }
        let foreign = f.repository(account: Self.comment)
        _ = try await foreign.loadSnapshot()
        #expect(try await f.rows().count == 1)
        #expect(await f.client.requests.filter { $0.path == "/operations/status" }.isEmpty)
        _ = try await f.reopen().loadSnapshot()
        #expect(try await f.rows().isEmpty)
        #expect(await f.client.commands.count == 3)
    }

    @Test("A second repository opening the same database can look up an in-flight write but cannot post")
    func concurrentRepositories() async throws {
        let f = try Fixture([.delayed], status: "pending")
        defer { f.remove() }
        let first = f.repository(), second = try f.reopen()
        let action = FeedAction.setLike(postID: Self.post, value: true)
        let send = Task { try await first.perform(action) }
        await f.client.waitForPost()
        await #expect(throws: FeedError.unavailable) { _ = try await second.perform(action) }
        #expect(await f.client.commands.count == 1)
        #expect(try await f.rows().count == 1)
        await f.client.releasePost()
        _ = try await send.value
        #expect(try await f.rows().isEmpty)
    }

    @Test("Unresolved earlier operations do not starve later ones across two bounded refreshes")
    func pagedRecovery() async throws {
        let f = try Fixture(Array(repeating: .lost, count: 6), status: "unknown")
        defer { f.remove() }
        let active = f.repository()
        for _ in 0..<6 {
            let action = FeedAction.setSaved(postID: UUID().uuidString.lowercased(), value: true)
            await #expect(throws: NexusError.transport) { _ = try await active.perform(action) }
        }
        let expected = try await f.rows().map(\.operationID)
        let reopened = try f.reopen()
        _ = try await reopened.loadSnapshot()
        #expect(await f.client.requests.filter { $0.path == "/operations/status" }.count == 4)
        _ = try await reopened.loadSnapshot()
        let visits = await f.client.requests.filter { $0.path == "/operations/status" }.compactMap { $0.query.first?.value }
        #expect(visits == expected && visits.count == 6)
        #expect(await f.client.commands.count == 6)
        #expect(try await f.rows().count == 6)
    }

    @Test("An incompatible command capability or an unauthorized exact target stops before enqueue")
    func deniedBeforeDispatch() async throws {
        let f = try Fixture([])
        defer { f.remove() }
        await f.client.setCommandPath("/other")
        let repository = f.repository()
        await #expect(throws: FeedError.featureDisabled) { _ = try await repository.perform(.setSaved(postID: Self.post, value: true)) }
        await f.client.setCommandPath("/feed/commands")
        await f.client.denyTarget()
        let fresh = try f.reopen()
        await #expect(throws: FeedError.permissionDenied) { _ = try await fresh.perform(.setLike(postID: Self.post, value: true)) }
        await #expect(throws: FeedError.unavailable) { _ = try await fresh.perform(.deleteOwnPost(postID: Self.post)) }
        #expect(try await f.rows().isEmpty)
        #expect(await f.client.commands.isEmpty)
    }
}
