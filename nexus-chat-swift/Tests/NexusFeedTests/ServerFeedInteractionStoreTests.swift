import Foundation
import Testing
@testable import NexusFeed

@Suite("Server Feed target-state controls")
@MainActor
struct ServerFeedInteractionStoreTests {
    @Test("The current page, search and open discussion receive authoritative target states")
    func linkedProjections() async throws {
        let repo = InteractionRepository()
        let store = NexusFeedStore(repository: repo)
        let search = store.searchProjection()
        await store.refresh()
        await search.refresh()
        _ = try #require(await search.loadPost(id: "post"))
        #expect(await search.loadMoreComments(postID: "post"))
        let oldCursor = store.post(id: "post")?.commentContinuation
        #expect(await search.setCommentReaction(postID: "post", commentID: "two", reaction: .fire))
        for projection in [store, search] {
            let post = try #require(projection.posts.first)
            #expect(post.comments.map(\.id) == ["one", "two"])
            #expect(post.comments.last?.selectedReaction == .fire)
            #expect(post.comments.last?.reactions.first?.count == 31)
            #expect(post.comments.last?.body == "confirmed 2")
            #expect(post.commentContinuation != oldCursor)
            #expect(post.commentContinuation?.postRevision == "2")
            #expect(post.commentCount == 3)
        }
        #expect(await repo.pageIDs == [2, 2])
        #expect(await repo.mutationCount == 1)
        let item = try #require(store.post(id: "post"))
        #expect(await store.toggleLike(item))
        #expect(search.selectedPost?.isLiked == true)
        #expect(search.selectedPost?.likeCount == 19)
        #expect(await store.setReaction(postID: item.id, reaction: .wow))
        #expect(search.selectedPost?.isLiked == false && search.selectedPost?.selectedReaction == .wow)
        #expect(await store.toggleSave(item))
        #expect(search.selectedPost?.isSaved == true)
        #expect(search.preferences.serverBookmarks == ["post"])
        #expect(await search.toggleSave(try #require(search.selectedPost)))
        #expect(store.preferences.serverBookmarks == [])
        #expect(await repo.mutationCount == 5)
        #expect(await store.loadMoreComments(postID: "post"))
        #expect(store.comments(postID: "post").map(\.id) == ["one", "two", "three"])
    }

    @Test("A read-only owner and missing, restricted or empty action hints stay distinct")
    func hintsAndAccess() async throws {
        for enabled in [false, true] {
            let repo = InteractionRepository(enabled: enabled)
            let store = NexusFeedStore(repository: repo)
            await store.refresh()
            _ = try #require(await store.loadPost(id: "post"))
            var post = try #require(store.post(id: "post"))
            var comment = try #require(post.comments.first)
            #expect(store.canReact(to: post) == enabled)
            #expect(store.canBookmark(post) == enabled)
            #expect(store.canReact(to: comment) == enabled)
            post.serverAllowedActions = ["bookmark.set"]
            comment.serverAllowedActions = ["post.reaction.set"]
            #expect(!store.canReact(to: post))
            #expect(store.canBookmark(post) == enabled)
            #expect(!store.canReact(to: comment))
            post.serverAllowedActions = []
            #expect(!store.canBookmark(post))
            await repo.setHints(["bookmark.set"])
            _ = try #require(await store.loadPost(id: "post"))
            #expect(await store.setReaction(postID: "post", reaction: .fire) == false)
            #expect(await store.setCommentReaction(postID: "post", commentID: "one", reaction: .wow) == false)
            await store.perform(.setHidden(postID: "post", value: true))
            await store.perform(.setFollowing(authorID: "user", value: true))
            await store.perform(.vote(postID: "post", optionID: "option"))
            await store.perform(.addComment(postID: "post", body: "body"))
            #expect(await repo.mutationCount == 0)
        }
    }

    @Test("A refused command rechecks and retains a readable discussion with its current hints")
    func refusedCommand() async throws {
        let repo = InteractionRepository()
        let store = NexusFeedStore(repository: repo)
        await store.refresh()
        _ = try #require(await store.loadPost(id: "post"))
        #expect(await store.loadMoreComments(postID: "post"))
        await repo.rejectNextCommand()
        #expect(await store.setCommentReaction(postID: "post", commentID: "two", reaction: .heart) == false)
        #expect(store.errorMessage == FeedError.permissionDenied.localizedDescription)
        #expect(store.comments(postID: "post").map(\.id) == ["one", "two"])
        let second = try #require(store.comments(postID: "post").last)
        #expect(!store.canReact(to: second))
        #expect(second.selectedReaction == nil)
        #expect(await repo.mutationCount == 1)
    }

    @Test("A concurrent detail read joins an interaction and a revoked session drops the late response",
          arguments: [false, true])
    func overlappingReads(revoke: Bool) async throws {
        let repo = InteractionRepository()
        let store = NexusFeedStore(repository: repo)
        let search = store.searchProjection()
        await store.refresh(); await search.refresh()
        _ = try #require(await store.loadPost(id: "post"))
        #expect(await store.loadMoreComments(postID: "post"))
        await repo.holdCommand()
        let command = Task { await search.setCommentReaction(postID: "post", commentID: "two", reaction: .fire) }
        await repo.waitForCommand()
        let detail = Task { await store.loadPost(id: "post") }
        if revoke { store.revoke() }
        await repo.releaseCommand()
        #expect(await command.value == !revoke)
        let post = await detail.value
        if revoke {
            #expect(post == nil && store.posts.isEmpty && search.posts.isEmpty)
        } else {
            #expect(post?.comments.map(\.id) == ["one", "two"])
            #expect(post?.comments.last?.selectedReaction == .fire)
            #expect(search.selectedPost == nil)
            #expect(search.posts.first?.comments.last?.selectedReaction == .fire)
        }
        #expect(await repo.mutationCount == 1)
    }

    @Test("A newer permission failure fences the late post response after a confirmed write")
    func staleExactResponse() async throws {
        let repo = InteractionRepository()
        let store = NexusFeedStore(repository: repo)
        let search = store.searchProjection()
        await store.refresh(); await search.refresh()
        let item = try #require(await store.loadPost(id: "post"))
        await repo.holdExactRead()
        let write = Task { await store.toggleSave(item) }
        await repo.waitForExactRead()
        await repo.denyNextSnapshot()
        await search.refresh()
        #expect(store.posts.isEmpty && search.posts.isEmpty)
        await repo.releaseExactRead()
        #expect(await write.value == false)
        #expect(store.posts.isEmpty && search.posts.isEmpty)
        #expect(store.post(id: item.id) == nil && search.post(id: item.id) == nil)
        #expect(await repo.mutationCount == 1)
    }

    @Test("Changed server target is displayed without acknowledging the previous choice")
    func changedTarget() async throws {
        let repo = InteractionRepository()
        let store = NexusFeedStore(repository: repo)
        await store.refresh()
        let item = try #require(await store.loadPost(id: "post"))
        await repo.overrideNextReaction(with: .wow)
        #expect(await store.toggleLike(item) == false)
        #expect(store.selectedPost?.selectedReaction == .wow)
        #expect(store.selectedPost?.isLiked == false)
        #expect(store.errorMessage == FeedError.staleCursor.localizedDescription)
        #expect(await repo.mutationCount == 1)
    }

    @Test("Exact access loss after confirmation purges stale data in both projections",
          arguments: [FeedError.sessionChanged, .permissionDenied, .notFound, .featureDisabled])
    func deniedExactRead(_ failure: FeedError) async throws {
        let repo = InteractionRepository()
        let store = NexusFeedStore(repository: repo)
        let search = store.searchProjection()
        await store.refresh(); await search.refresh()
        let item = try #require(await search.loadPost(id: "post"))
        await repo.failNextExact(with: failure)
        #expect(await store.toggleSave(item) == false)
        for projection in [store, search] {
            #expect(projection.post(id: "post") == nil)
            #expect(projection.posts.isEmpty && projection.selectedPost == nil)
            #expect(projection.isRevoked == (failure == .sessionChanged))
        }
        if failure != .sessionChanged { #expect(store.errorMessage == failure.localizedDescription) }
        #expect(await repo.mutationCount == 1)
    }

    @Test("Later-page denial never restores cached comments or repeats a command",
          arguments: [FeedError.permissionDenied, .sessionChanged])
    func deniedDiscussion(_ failure: FeedError) async throws {
        let repo = InteractionRepository()
        let store = NexusFeedStore(repository: repo)
        let search = store.searchProjection()
        await store.refresh(); await search.refresh()
        _ = try #require(await store.loadPost(id: "post"))
        #expect(await store.loadMoreComments(postID: "post"))
        await repo.failNextPage(with: failure)
        #expect(await search.setCommentReaction(postID: "post", commentID: "two", reaction: .wow) == false)
        for projection in [store, search] {
            #expect(projection.comments(postID: "post").isEmpty)
            #expect(projection.isRevoked == (failure == .sessionChanged))
            if failure == .permissionDenied {
                #expect(projection.post(id: "post")?.serverDiscussionUnavailable == true)
            }
        }
        #expect(await repo.mutationCount == 1)
    }
}

private actor InteractionRepository: ReadOnlyFeedRepository {
    nonisolated let context = FeedContext(accountID: "viewer", userID: "viewer", displayName: "Viewer")
    nonisolated let storageMode: FeedStorageMode = .serverReadOnly
    nonisolated let supportsServerInteractions: Bool
    var mutationCount = 0
    var pageIDs: [Int] = []
    private var revision = 1
    private var cursors: [UUID: Int] = [:]
    private var selected: FeedReactionKind?
    private var commentReaction: FeedReactionKind?
    private var saved = false
    private var hints: Set<String>?
    private var exactFailure: FeedError?
    private var pageFailure: FeedError?
    private var reject = false
    private var hold = false
    private var holdExact = false
    private var denySnapshot = false
    private var targetOverride: FeedReactionKind?
    private var exactRelease: CheckedContinuation<Void, Never>?
    private var exactWaiting: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?
    private var waiting: CheckedContinuation<Void, Never>?

    init(enabled: Bool = true) { supportsServerInteractions = enabled }
    func denyNextSnapshot() { denySnapshot = true }
    func overrideNextReaction(with kind: FeedReactionKind) { targetOverride = kind }
    func holdExactRead() { holdExact = true }
    func waitForExactRead() async {
        if holdExact && exactRelease == nil { await withCheckedContinuation { exactWaiting = $0 } }
    }
    func releaseExactRead() { holdExact = false; exactRelease?.resume(); exactRelease = nil }
    func rejectNextCommand() { reject = true }
    func holdCommand() { hold = true }
    func waitForCommand() async {
        if hold && release == nil { await withCheckedContinuation { waiting = $0 } }
    }
    func releaseCommand() { hold = false; release?.resume(); release = nil }
    func setHints(_ value: Set<String>) { hints = value }
    func failNextExact(with error: FeedError) { exactFailure = error }
    func failNextPage(with error: FeedError) { pageFailure = error }
    private func snapshot() -> FeedAccountSnapshot {
        var result = FeedAccountSnapshot()
        result.preferences.serverBookmarks = saved ? ["post"] : []
        return result
    }
    func loadSnapshot() async throws -> FeedAccountSnapshot {
        if denySnapshot { denySnapshot = false; throw FeedError.permissionDenied }
        return snapshot()
    }
    private func summary() -> FeedPost {
        var post = FeedPost(id: "post", author: .init(id: "user", name: "Reader"), category: .design,
                            title: "Test", body: "Post", reactions: selected.map { [.init(kind: $0, count: 19, isSelected: true)] } ?? [])
        post.serverPostRevision = String(revision)
        post.serverCommentCount = 3
        post.serverAllowedActions = hints
        post.isSaved = saved
        return post
    }
    private func comment(_ id: String) -> FeedComment {
        var comment = FeedComment(id: id, postID: "post", author: .init(id: "author", name: "Author"),
                                  body: "confirmed \(revision)")
        comment.serverAllowedActions = hints
        if id == "two", let commentReaction {
            comment.reactions = [.init(kind: commentReaction, count: 31, isSelected: true)]
        }
        return comment
    }
    func page(query: FeedQuery, cursor: FeedCursor?, limit: Int) async throws -> FeedPage {
        .init(items: [summary()], nextCursor: nil)
    }
    private func cursor(page: Int) -> FeedCommentContinuation {
        let handle = FeedCommentContinuation(token: UUID(), postRevision: String(revision))
        cursors[handle.token] = page
        return handle
    }
    func post(id: String) async throws -> FeedPost {
        if let exactFailure { self.exactFailure = nil; throw exactFailure }
        if holdExact {
            await withCheckedContinuation {
                exactRelease = $0
                exactWaiting?.resume()
                exactWaiting = nil
            }
        }
        cursors.removeAll()
        var post = summary()
        post.comments = [comment("one")]
        post.commentContinuation = cursor(page: 2)
        post.serverDiscussionUnavailable = false
        return post
    }
    func nextComments(postID: String, after: FeedCommentContinuation) async throws -> FeedCommentPage {
        if let pageFailure { self.pageFailure = nil; throw pageFailure }
        guard let page = cursors.removeValue(forKey: after.token), after.postRevision == String(revision)
        else { throw FeedError.staleCursor }
        pageIDs.append(page)
        return .init(items: [comment(page == 2 ? "two" : "three")], next: page == 2 ? cursor(page: 3) : nil,
                     total: 3, windowLimitReached: false)
    }
    func perform(_ action: FeedAction) async throws -> FeedAccountSnapshot {
        mutationCount += 1
        if hold {
            await withCheckedContinuation {
                release = $0
                waiting?.resume()
                waiting = nil
            }
        }
        if reject { reject = false; hints = []; throw FeedError.permissionDenied }
        switch action {
        case let .setLike(_, value): selected = value ? .heart : nil
        case let .setReaction(_, reaction): selected = reaction
        case let .setSaved(_, value): saved = value
        case let .setCommentReaction(_, _, reaction): commentReaction = reaction
        default: throw FeedError.permissionDenied
        }
        if let targetOverride { selected = targetOverride; self.targetOverride = nil }
        revision += 1
        return snapshot()
    }
}
