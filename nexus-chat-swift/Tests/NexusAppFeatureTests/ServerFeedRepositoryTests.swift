import Foundation
import NexusCore
import NexusDomain
@testable import NexusFeed
import NexusNetworking
import Testing
@testable import NexusAppFeature
@testable import NexusServerFeed

@Suite struct ServerFeedRepositoryTests {
    private static let account = "BAD52957-440A-4078-A574-CBC2E3A68615"
    private static let author = "459bb41f-052e-4aeb-aaa9-97f7e415d0ae"
    private static let id = "39b29de2-df2a-462e-911d-00838b997455"
    private static let other = "11240d43-40b1-42b0-802a-a13fa96a6639"

    private actor Client: NexusHTTPClient {
        var requests: [APIRequest] = []
        var responses: [Result<HTTPResponse, NexusError>]
        init(_ responses: [HTTPResponse]) { self.responses = responses.map(Result.success) }
        func fail(_ error: NexusError) { responses.append(.failure(error)) }
        func send(_ request: APIRequest) async throws -> HTTPResponse {
            requests.append(request)
            guard !responses.isEmpty else { throw NexusError.transport }
            return try responses.removeFirst().get()
        }
    }

    private func repo(_ client: Client, account: String = Self.account) -> ServerFeedRepository {
        ServerFeedRepository(context: FeedContext(accountID: account, userID: account, displayName: "Reader"), client: client)
    }

    private func reply(_ object: [String: Any] = [:], status: Int = 200) throws -> HTTPResponse {
        try HTTPResponse(statusCode: status, headers: [:], body: JSONSerialization.data(withJSONObject: object))
    }

    private func capability() throws -> HTTPResponse { try reply(["feed": ["enabled": true]]) }

    private func post(_ id: String = Self.id, total: String = "0") -> [String: Any] {
        let none = NSNull()
        return ["post_id": id, "revision": "12", "kind": "text",
                "author": ["actor_id": Self.author, "display_name": "Аня"],
                "community_id": none, "category": "life", "title": "Проект", "body": ["text": "é 👩‍💻",
                    "entities": [["type": "bold", "offset": 2, "length": 3]]],
                "tags": [], "media": [], "poll": none, "created_at": "2026-10-28T15:00:00Z",
                "edited_at": none, "deleted_at": none, "moderation_state": "visible", "accepted_answer_id": none,
                "is_curator_pick": false, "counters": ["revision": "1", "comments": total, "reactions": ["heart": "7", "fire": "11"]],
                "viewer": ["reaction": "heart", "saved": true, "not_interested": true]]
    }

    private func page(_ items: [[String: Any]], next: String? = nil, session: String = Self.account,
                      capped: Bool = false) throws -> HTTPResponse {
        try reply(["items": items, "next_cursor": next as Any, "feed_session_id": session, "query_fingerprint": "fingerprint",
                   "snapshot_watermark": "2026-10-28T15:00:00Z", "window_limit_reached": capped])
    }

    @MainActor @Test func timelineReadsScopedPreferencesPagesCountersAndExactPost() async throws {
        let client = try Client([capability(), reply(["revision": "1", "bookmarks": [Self.id],
            "interests": ["life"], "not_interested": [Self.id]]), page([post(total: "19")], next: "opaque+a/b"),
            page([post(Self.other)], capped: true), reply(post())])
        let store = NexusFeedStore(repository: repo(client), pageSize: 1)
        await store.refresh()
        #expect(store.storageMode == .serverReadOnly)
        let first = try #require(store.posts.first)
        #expect(!first.isIllustrative && first.commentCount == 19 && first.comments.isEmpty)
        #expect(first.likeCount == 7 && first.isLiked && first.isSaved)
        #expect(first.serverTextEntities?.first?.length == 3)
        #expect(store.preferences.interests == [.life] && store.preferences.serverBookmarks == [Self.id])
        #expect(store.hasMore && store.context.roles.isEmpty)
        await store.loadMore()
        #expect(store.posts.map(\.id) == [Self.id, Self.other])
        #expect(!store.hasMore && store.windowLimitReached)
        #expect(await store.loadPost(id: Self.id)?.id == Self.id)
        let requests = await client.requests
        #expect(requests.map(\.path) == ["/public/native-integration", "/feed/preferences", "/feed/page", "/feed/page", "/feed/posts/\(Self.id)"])
        #expect(!requests[0].requiresAuthentication && requests[0].expectedAccountID == nil)
        #expect(requests.dropFirst().allSatisfy { $0.requiresAuthentication && $0.requiresCurrentCredentialOnResponse && $0.expectedAccountID == AccountID(Self.account) })
        #expect(requests[2].method == .post && requests[3].method == .post)
        let firstBody = try #require(requests[2].body)
        let nextBody = try #require(requests[3].body)
        let firstQuery = try #require(JSONSerialization.jsonObject(with: firstBody) as? [String: Any])
        let nextQuery = try #require(JSONSerialization.jsonObject(with: nextBody) as? [String: Any])
        #expect(firstQuery["limit"] as? Int == 1 && firstQuery["cursor"] == nil)
        #expect((firstQuery["query"] as? [String: Any])?["saved_only"] as? Bool == false)
        #expect(nextQuery["cursor"] as? String == "opaque+a/b")
        await store.beginRevocationBarrier().value
        #expect(store.isRevoked && store.posts.isEmpty && store.selectedPost == nil)
    }

    private func comments(_ id: String, next: String?) throws -> HTTPResponse {
        let none = NSNull()
        let row: [String: Any] = ["comment_id": id, "post_id": Self.id, "revision": "1",
            "author": ["actor_id": Self.author, "display_name": "Аня"], "body": ["text": "Ответ"],
            "media": [], "voice": none, "sticker": none, "reply_to_comment_id": none, "quote": none,
            "created_at": "2026-10-28T15:00:00Z", "edited_at": none, "deleted_at": none,
            "moderation_state": "visible", "reactions": [:], "selected_reaction": none, "allowed_actions": []]
        return try reply(["post_revision": "12", "total": "2", "next_cursor": next as Any, "feed_session_id": Self.account,
                          "query_fingerprint": "comments", "window_limit_reached": false, "items": [row]])
    }

    @MainActor @Test func detailMaintainsConfirmedCommentTotalAcrossBothServerPages() async throws {
        let client = try Client([capability(), reply(post(total: "2")), comments(Self.other, next: "page+2"),
                                 comments(Self.author, next: nil)])
        let store = NexusFeedStore(repository: repo(client))
        let first = try #require(await store.loadPost(id: Self.id))
        #expect(first.commentCount == 2 && first.comments.map(\.id) == [Self.other] && first.commentContinuation != nil)
        #expect(await store.loadMoreComments(postID: Self.id))
        let final = try #require(store.post(id: Self.id))
        #expect(final.commentCount == 2 && final.comments.map(\.id) == [Self.other, Self.author] && final.commentContinuation == nil)
        #expect(!(await store.loadMoreComments(postID: Self.id)))
        let requests = await client.requests
        #expect(requests.count == 4 && requests.suffix(2).allSatisfy { $0.path == "/feed/posts/\(Self.id)/comments" })
        #expect(requests.last?.query.contains(URLQueryItem(name: "cursor", value: "page+2")) == true)
    }

    @MainActor @Test func refreshRechecksCapabilityAndCrossChecksPreferenceVisibility() async throws {
        let client = try Client([capability(), reply(["revision": "1", "hidden": [Self.other.uppercased()]]),
            page([post(Self.id), post(Self.other)]), reply(["feed": ["enabled": false]])])
        let store = NexusFeedStore(repository: repo(client))
        await store.refresh()
        #expect(store.posts.map(\.id) == [Self.id] && store.post(id: Self.other) == nil)
        await store.checkForUpdates()
        #expect(store.posts.isEmpty && store.post(id: Self.id) == nil)
        #expect(await client.requests.count == 4)
    }

    @MainActor @Test func replacedCredentialDuringDiscussionClosesBothReadingViews() async throws {
        let client = try Client([capability(), reply(post(total: "2")), comments(Self.other, next: "next"), reply(status: 401)])
        let store = NexusFeedStore(repository: repo(client))
        let search = store.searchProjection()
        #expect(await search.loadPost(id: Self.id)?.commentContinuation != nil)
        #expect(!(await search.loadMoreComments(postID: Self.id)))
        #expect(search.isRevoked && store.isRevoked)
        #expect(search.post(id: Self.id) == nil && store.selectedPost == nil)
        #expect(await store.loadPost(id: Self.id) == nil)
        #expect(await client.requests.count == 4)
    }

    @MainActor @Test func ordinaryCoordinatorSelectsServerReadOnlyOnlyForTheCurrentAccount() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "feed.read." + UUID().uuidString
        defer { try? FileManager.default.removeItem(at: directory); UserDefaults.standard.removePersistentDomain(forName: suite) }
        let http = try #require(URL(string: "http://127.0.0.1:1/api"))
        let socket = try #require(URL(string: "ws://127.0.0.1:1"))
        let environment = try AppEnvironment(restBaseURL: http, realtimeURL: socket, callSignalingURL: socket, isProduction: false)
        let coordinator = try NexusAppComposition.production(databaseURL: directory.appendingPathComponent("test.sqlite"),
            accountDeletionEndpoints: nil, environment: environment, languagePreferenceSuiteName: suite)
        let current = UserProfile(userID: UserID(Self.account), email: "", username: "current", displayName: "Reader")
        let foreign = UserProfile(userID: UserID(Self.other), email: "", username: "other", displayName: "Other")
        #expect(coordinator.feedStore(for: current).storageMode == .unavailable)
        coordinator.authStore.activateDevelopmentPreview(profile: current)
        let store = coordinator.feedStore(for: current)
        #expect(!coordinator.isDevelopmentPreview && store.storageMode == .serverReadOnly && store.context.roles.isEmpty)
        #expect(coordinator.feedStore(for: current) === store)
        #expect(coordinator.feedStore(for: foreign).storageMode == .unavailable)
        store.revoke()
        #expect(coordinator.feedStore(for: current) !== store)
    }

    @MainActor @Test(arguments: ["author", "tag", "saved", "collection"])
    func secondaryWindowsFollowOnlyUserRequestedPages(_ filter: String) async throws {
        let folder = "0aca6a01-edaf-47db-afd2-dd96ba4e80cb"
        let query: FeedQuery
        switch filter {
        case "author": query = FeedQuery(authorID: Self.author)
        case "tag": query = FeedQuery(tag: "é")
        case "saved": query = FeedQuery(savedOnly: true)
        default: query = FeedQuery(savedOnly: true, collectionID: folder)
        }
        let preferences: [String: Any] = ["revision": "4", "bookmarks": [Self.id, Self.other], "collections": [
            ["collection_id": folder, "name": "Folder", "revision": "1", "post_ids": [Self.id,Self.other], "deleted_at": NSNull()]]]
        var first = post(), other = post(Self.other)
        first["tags"] = ["é"]; other["tags"] = ["é"]
        let client = try Client([capability(), reply(preferences), page([first], next: "first+token"),
                                 page([], next: "second/token"), page([first, other], capped: true)])
        let store = NexusFeedStore(repository: repo(client), pageSize: 2)
        let window = NexusFeedStore.PostWindow()
        await window.open(in: store, query: query)
        #expect(await client.requests.count == 3)
        #expect(window.posts(in: store, query: query).map(\.id) == [Self.id])
        #expect(window.next(in: store, query: query) == .more)
        await window.advance(in: store, query: query)
        #expect(await client.requests.count == 4)
        #expect(window.posts(in: store, query: query).map(\.id) == [Self.id])
        #expect(window.next(in: store, query: query) == .more)
        await window.advance(in: store, query: query)
        await window.advance(in: store, query: query)
        #expect(window.posts(in: store, query: query).map(\.id) == [Self.id, Self.other])
        #expect(window.next(in: store, query: query) == nil && window.limitReached)
        #expect(store.posts.isEmpty)
        let calls = await client.requests
        #expect(calls.count == 5)
        for (index, call) in calls.dropFirst(2).enumerated() {
            #expect(call.path == "/feed/page" && call.method == .post)
            #expect(call.expectedAccountID == AccountID(Self.account) && call.requiresCurrentCredentialOnResponse)
            let data = try #require(call.body)
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(body["cursor"] as? String == ([nil, "first+token", "second/token"] as [String?])[index])
            #expect(body["limit"] as? Int == 2)
            let sent = try #require(body["query"] as? [String: Any])
            #expect(sent["saved_only"] as? Bool == query.savedOnly)
            #expect(sent["author_id"] as? String == query.authorID)
            #expect(sent["tag"] as? String == query.tag)
            #expect(sent["collection_id"] as? String == query.collectionID)
        }
    }

    @MainActor @Test func anEmptyFirstPageRequiresATapAndOnlyATerminalEmptyPageFinishes() async throws {
        let client = try Client([capability(), reply(["revision": "1"]), page([], next: "authorized-later"), page([])])
        let store = NexusFeedStore(repository: repo(client)), window = NexusFeedStore.PostWindow()
        let query = FeedQuery(tag: "test")
        await window.open(in: store, query: query)
        #expect(await client.requests.count == 3)
        #expect(window.posts(in: store, query: query).isEmpty && !window.finished(in: store, query: query))
        #expect(window.next(in: store, query: query) == .more)
        await window.advance(in: store, query: query)
        await window.advance(in: store, query: query)
        #expect(await client.requests.count == 4)
        #expect(window.finished(in: store, query: query) && window.next(in: store, query: query) == nil)
    }

    @MainActor @Test func refreshingFolderHonorsNewPreferencesEvenWhenAPageFails() async throws {
        let folder = "0aca6a01-edaf-47db-afd2-dd96ba4e80cb"
        func preferences(_ ids: [String], hidden: [String] = []) throws -> HTTPResponse {
            try reply(["revision": "4", "bookmarks": ids, "hidden": hidden, "collections": [
                ["collection_id": folder, "name": "Folder", "revision": "1", "post_ids": ids, "deleted_at": NSNull()]]])
        }
        let client = try Client([capability(), preferences([Self.id, Self.other]), page([post()], next: "first"), page([post(Self.other)]),
                                 capability(), preferences([Self.other], hidden: [Self.id]), reply(status: 503),
                                 page([post(Self.other)]), capability(), reply(["revision": "6"])])
        let store = NexusFeedStore(repository: repo(client)), window = NexusFeedStore.PostWindow()
        let query = FeedQuery(savedOnly: true, collectionID: folder)
        await window.open(in: store, query: query)
        await window.advance(in: store, query: query)
        #expect(window.posts(in: store, query: query).map(\.id) == [Self.id, Self.other])
        await window.refresh(in: store, query: query)
        #expect(window.posts(in: store, query: query).map(\.id) == [Self.other] && store.post(id: Self.id) == nil)
        #expect(window.next(in: store, query: query) == .reload)
        await window.advance(in: store, query: query)
        #expect(window.finished(in: store, query: query))
        await window.refresh(in: store, query: query)
        #expect(window.error == FeedError.notFound.localizedDescription && window.posts(in: store, query: query).isEmpty)
        let calls = await client.requests
        #expect(calls.count == 10 && calls.last?.path == "/feed/preferences")
    }

    @MainActor @Test func revokedPreferencesClearAllCachedWindowsOnRefresh() async throws {
        let client = try Client([capability(), reply(["revision": "1"]), page([post()]), page([post()]), capability(), reply(status: 404)])
        let store = NexusFeedStore(repository: repo(client)), first = NexusFeedStore.PostWindow(), second = NexusFeedStore.PostWindow()
        let query = FeedQuery(authorID: Self.author)
        await first.open(in: store, query: query)
        await second.open(in: store, query: query)
        await first.refresh(in: store, query: query)
        #expect(first.error == FeedError.notFound.localizedDescription && store.post(id: Self.id) == nil)
        #expect(second.posts(in: store, query: query).isEmpty && second.next(in: store, query: query) == .reload)
        #expect(await client.requests.count == 6)
    }

    @MainActor @Test func staleSecondaryCursorRestoresOnlyPreviouslyReadDepthAndCanRetry() async throws {
        let client = try Client([capability(), reply(["revision": "1"]), page([post()], next: "a"),
                                 page([], next: "b"), page([post(Self.other)], next: "a"),
                                 page([post()], next: "new-a"), reply(status: 503),
                                 page([post()], next: "another-a"), page([post(Self.other)], next: "another-b"), page([])])
        let store = NexusFeedStore(repository: repo(client))
        let window = NexusFeedStore.PostWindow(), query = FeedQuery(authorID: Self.author)
        await window.open(in: store, query: query)
        await window.advance(in: store, query: query)
        await window.advance(in: store, query: query)
        #expect(window.next(in: store, query: query) == .reload && store.post(id: Self.other) == nil)
        await window.advance(in: store, query: query)
        #expect(window.next(in: store, query: query) == .reload && window.error != nil)
        #expect(window.posts(in: store, query: query).map(\.id) == [Self.id])
        await window.advance(in: store, query: query)
        #expect(await client.requests.count == 9)
        #expect(window.posts(in: store, query: query).map(\.id) == [Self.id,Self.other])
        #expect(window.next(in: store, query: query) == .more && window.error == nil)
        await window.advance(in: store, query: query)
        #expect(window.next(in: store, query: query) == nil)
    }

    @MainActor @Test(arguments: [401,403,404,503])
    func refusedSecondaryPageCannotDisplayAFormerAuthorizedWindow(_ code: Int) async throws {
        let client = try Client([capability(), reply(["revision": "1"]), page([post()], next: "next"), reply(status: code),
                                 page([post(Self.other)])])
        let store = NexusFeedStore(repository: repo(client))
        let window = NexusFeedStore.PostWindow(), query = FeedQuery(authorID: Self.author)
        await window.open(in: store, query: query)
        await window.advance(in: store, query: query)
        #expect(store.isRevoked == (code == 401))
        #expect(window.posts(in: store, query: query).map(\.id) == (code == 503 ? [Self.id] : []))
        if code == 503 {
            #expect(window.next(in: store, query: query) == .retry)
            await window.advance(in: store, query: query)
            #expect(window.posts(in: store, query: query).map(\.id) == [Self.id,Self.other])
            let request = try #require(await client.requests.last)
            let data = try #require(request.body)
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String:Any])
            #expect(body["cursor"] as? String == "next")
        } else {
            #expect(await client.requests.count == 4)
        }
    }

    @Test func continuationCannotMoveAcrossAccountQueryOrServerWindow() async throws {
        let client = try Client([capability(), page([], next: "opaque"), page([], session: Self.other), page([])])
        let repository = repo(client)
        let initial = try await repository.page(query: FeedQuery(), cursor: nil, limit: 5)
        let cursor = try #require(initial.nextCursor)
        await #expect(throws: FeedError.staleCursor) {
            _ = try await repository.page(query: FeedQuery(search: "другой"), cursor: cursor, limit: 5)
        }
        let otherAccount = repo(client, account: Self.other)
        await #expect(throws: FeedError.staleCursor) {
            _ = try await otherAccount.page(query: FeedQuery(), cursor: cursor, limit: 5)
        }
        #expect(await client.requests.count == 2)
        await #expect(throws: FeedError.staleCursor) { _ = try await repository.page(query: FeedQuery(), cursor: cursor, limit: 5) }
        #expect(try await repository.page(query: FeedQuery(), cursor: cursor, limit: 5).nextCursor == nil)
        await #expect(throws: FeedError.staleCursor) { _ = try await repository.page(query: FeedQuery(), cursor: cursor, limit: 5) }
        #expect(await client.requests.count == 4)
    }

    @Test func absentIncompatibleAndDisabledCapabilitiesStopBeforeAuthenticatedReads() async throws {
        for capability in try [reply([:]), reply(["feed": ["enabled": false]]),
                               reply(["feed": ["enabled": true, "version": 2]]), reply(status: 404)] {
            let client = Client([capability])
            let repository = repo(client)
            await #expect(throws: FeedError.featureDisabled) { _ = try await repository.loadSnapshot() }
            #expect(await client.requests.count == 1)
        }
    }

    @MainActor @Test func exactHiddenDeletedAndDeniedPostsPurgePreviouslyVisibleContent() async throws {
        var hidden = post()
        hidden["viewer"] = ["hidden": true]
        var removed = post()
        removed["deleted_at"] = "2026-10-28T15:00:00Z"
        for denied in try [reply(hidden), reply(removed), reply(status: 403), reply(status: 404)] {
            let client = try Client([capability(), reply(post()), denied])
            let store = NexusFeedStore(repository: repo(client))
            #expect(await store.loadPost(id: Self.id)?.id == Self.id)
            #expect(await store.loadPost(id: Self.id) == nil)
            #expect(store.post(id: Self.id) == nil && store.selectedPost == nil)
        }
    }

    @Test func cancelledCredentialAndCommentAccessLossDoNotReturnEarlierPost() async throws {
        for refusal in [NexusError.cancelled, .forbidden, .unauthenticated, .notFound] {
            let client = try Client([capability(), reply(post(total: "1"))])
            await client.fail(refusal)
            await #expect(throws: (any Error).self) { _ = try await repo(client).post(id: Self.id) }
        }
        let temporary = try Client([capability(), reply(post(total: "1")), reply(status: 503)])
        let post = try await repo(temporary).post(id: Self.id)
        #expect(post.serverDiscussionUnavailable == true && post.commentCount == 1 && post.comments.isEmpty)
    }
}
