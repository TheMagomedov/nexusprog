import Foundation
import Testing
@testable import NexusFeed

@Suite("Server discussion paging")
@MainActor
struct FeedDiscussionPagingTests {
    @Test("An explicit next-page action is shared, appends in server order and survives a timeline refresh")
    func pageOnce() async throws {
        let repository = DiscussionRepository()
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        let search = store.searchProjection()
        await search.refresh()
        _ = try #require(await store.loadPost(id: "post"))
        #expect(await repository.requests.isEmpty)
        let request = Task { await store.loadMoreComments(postID: "post") }
        await repository.waitForPage()
        #expect(store.isLoadingComments(postID: "post"))
        #expect(search.isLoadingComments(postID: "post"))
        #expect(await search.loadMoreComments(postID: "post") == false)
        await repository.finish(.success(.init(items: [DiscussionRepository.comment("two")], next: nil,
                                              total: 3, windowLimitReached: true)))
        #expect(await request.value)
        await store.refresh()
        for projection in [store, search] {
            #expect(projection.comments(postID: "post").map(\.id) == ["one", "two"])
            #expect(projection.visiblePost(id: "post")?.commentWindowLimitReached == true)
            #expect(projection.visiblePost(id: "post")?.commentContinuation == nil)
        }
        #expect(await store.loadMoreComments(postID: "post") == false)
        #expect(await repository.requests.count == 1)
    }

    @Test("Late pages cannot repopulate a new post revision or a retired account", arguments: [false, true])
    func discardLatePage(revoke: Bool) async throws {
        let repository = DiscussionRepository()
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        _ = try #require(await store.loadPost(id: "post"))
        let pending = Task { await store.loadMoreComments(postID: "post") }
        await repository.waitForPage()
        if revoke {
            store.revoke()
        } else {
            await repository.changeRevision("2")
            await store.refresh()
            #expect(store.comments(postID: "post").isEmpty)
            #expect(store.visiblePost(id: "post")?.serverDiscussionUnavailable == true)
            _ = try #require(await store.loadPost(id: "post"))
        }
        await repository.finish(.success(.init(items: [DiscussionRepository.comment("obsolete")], next: nil,
                                               total: 3, windowLimitReached: false)))
        #expect(await pending.value == false)
        #expect(store.comments(postID: "post").map(\.id) == (revoke ? [] : ["one"]))
    }

    @Test("A cursor cannot append duplicate comments or escape the exact post revision",
          arguments: ["duplicate", "foreign post", "foreign revision", "different total"])
    func rejectUnboundPage(_ mismatch: String) async throws {
        let repository = DiscussionRepository()
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        _ = try #require(await store.loadPost(id: "post"))
        let pending = Task { await store.loadMoreComments(postID: "post") }
        await repository.waitForPage()
        let item = FeedComment(id: mismatch == "duplicate" ? "one" : "two",
                               postID: mismatch == "foreign post" ? "foreign" : "post",
                               author: .init(id: "reader", name: "Reader"), body: "page")
        let cursor = FeedCommentContinuation(token: UUID(), postRevision: mismatch == "foreign revision" ? "2" : "1")
        await repository.finish(.success(.init(items: [item], next: cursor,
                                               total: mismatch == "different total" ? 9 : 3, windowLimitReached: false)))
        #expect(await pending.value == false)
        let post = try #require(store.visiblePost(id: "post"))
        #expect(post.comments.isEmpty && post.commentContinuation == nil)
        #expect(post.serverDiscussionUnavailable == true)
    }

    @Test("Access loss drops comments, a temporary failure preserves the same cursor for a retry")
    func failureScope() async throws {
        let repository = DiscussionRepository()
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        let exact = try #require(await store.loadPost(id: "post"))
        for reason in [FeedError.storage, .permissionDenied] {
            let pending = Task { await store.loadMoreComments(postID: "post") }
            await repository.waitForPage()
            await repository.finish(.failure(reason))
            #expect(await pending.value == false)
            let current = try #require(store.visiblePost(id: "post"))
            #expect(current.title == exact.title)
            if reason == .storage {
                #expect(current.comments == exact.comments)
                #expect(current.commentContinuation == exact.commentContinuation)
            } else {
                #expect(current.comments.isEmpty && current.commentContinuation == nil)
                #expect(current.serverDiscussionUnavailable == true)
            }
        }
        #expect(await repository.requests.count == 2)
    }
}

private actor DiscussionRepository: ReadOnlyFeedRepository {
    nonisolated let context = FeedContext(accountID: "viewer", userID: "viewer", displayName: "Viewer")
    nonisolated let storageMode: FeedStorageMode = .serverReadOnly
    private var revision = "1"
    private var token = UUID()
    private var response: CheckedContinuation<FeedCommentPage, any Error>?
    private var waiter: CheckedContinuation<Void, Never>?
    private(set) var requests: [FeedCommentContinuation] = []

    nonisolated static func comment(_ id: String) -> FeedComment {
        FeedComment(id: id, postID: "post", author: .init(id: "user", name: "Reader"), body: id)
    }

    private func summary() -> FeedPost {
        var post = FeedPost(id: "post", author: .init(id: "user", name: "Reader"),
                            category: .design, title: "Post", body: "Body", createdAt: .distantPast)
        post.serverPostRevision = revision
        post.serverCommentCount = 3
        return post
    }

    func changeRevision(_ value: String) { revision = value; token = UUID() }
    func loadSnapshot() async throws -> FeedAccountSnapshot { FeedAccountSnapshot() }
    func page(query: FeedQuery, cursor: FeedCursor?, limit: Int) async throws -> FeedPage {
        .init(items: [summary()], nextCursor: nil)
    }

    func post(id: String) async throws -> FeedPost {
        var post = summary()
        post.comments = [Self.comment("one")]
        post.commentContinuation = .init(token: token, postRevision: revision)
        post.serverDiscussionUnavailable = false
        return post
    }

    func nextComments(postID: String, after: FeedCommentContinuation) async throws -> FeedCommentPage {
        guard postID == "post", after.token == token, after.postRevision == revision, response == nil
        else { throw FeedError.staleCursor }
        requests.append(after)
        return try await withCheckedThrowingContinuation {
            response = $0
            waiter?.resume()
            waiter = nil
        }
    }

    func waitForPage() async {
        if response == nil { await withCheckedContinuation { waiter = $0 } }
    }

    func finish(_ result: Result<FeedCommentPage, any Error>) {
        response?.resume(with: result)
        response = nil
    }
}
