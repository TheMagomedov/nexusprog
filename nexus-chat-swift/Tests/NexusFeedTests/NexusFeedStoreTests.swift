import Foundation
import Testing
@testable import NexusFeed

@Suite("Feed presentation concurrency", .serialized)
@MainActor
struct NexusFeedStoreTests {
    @Test("Late results from the previous search cannot replace the selected query")
    func staleSearchCannotWin() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository(), holdPage: true)
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        let first = Task { await store.refresh() }
        #expect(await eventually { await repository.waitingForPage })
        store.setSearch("Заметка 3")
        await store.refresh()
        #expect(store.posts.map(\.id) == ["post-3"])
        await repository.releasePage()
        await first.value
        #expect(store.posts.map(\.id) == ["post-3"])
    }

    @Test("Revoke is permanent and ignores a repository completion that arrives later")
    func revokedStoreDoesNotReturnContent() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository(), holdPage: true)
        let store = NexusFeedStore(repository: repository)
        let first = Task { await store.refresh() }
        #expect(await eventually { await repository.waitingForPage })
        store.revoke()
        await repository.releasePage()
        await first.value
        #expect(store.posts.isEmpty)
        await store.refresh()
        #expect(store.posts.isEmpty)
        #expect(!(await store.publish(FeedDraft(body: "После выхода"))))
        #expect(try await fixture.repository().page(query: FeedQuery(), cursor: nil, limit: 100).items.count == fixture.posts.count)
    }

    @Test("An autosave completion cannot overwrite text typed while its write was suspended")
    func newerDraftSurvivesAutosave() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository(), holdSave: true)
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        let first = FeedDraft(body: "Первая версия")
        store.draft = first
        let save = Task { await store.saveDraft(first) }
        #expect(await eventually { await repository.waitingForSave })
        store.draft.body = "Более новый текст"
        await repository.releaseSave()
        #expect(await save.value)
        #expect(store.draft.body == "Более новый текст")
        #expect(try await fixture.repository().loadSnapshot().draft.body == "Первая версия")
        #expect(await store.saveDraft(store.draft))
        #expect(try await fixture.repository().loadSnapshot().draft.body == "Более новый текст")
    }

    @Test("Pagination deduplicates, explicit update checks preserve the reading list, and undo restores hidden posts")
    func paginationUpdatesAndUndo() async throws {
        let fixture = try FeedTestFixture(count: 24); defer { fixture.remove() }
        let repository = fixture.repository()
        let store = NexusFeedStore(repository: repository, pageSize: 7)
        defer { store.revoke() }
        await store.refresh()
        await store.loadMore()
        #expect(store.posts.count == 14 && Set(store.posts.map(\.id)).count == 14)
        store.scrollAnchorID = "post-5"
        let before = store.posts.map(\.id)
        let new = try await repository.publish(FeedDraft(body: "Новое содержимое"))
        await store.checkForUpdates()
        #expect(store.newPostsCount == 1)
        #expect(store.posts.map(\.id) == before && store.scrollAnchorID == "post-5")
        await store.applyNewPosts()
        #expect(store.posts.first?.id == new.id && store.newPostsCount == 0)
        await store.perform(.setHidden(postID: new.id, value: true))
        #expect(!store.posts.contains { $0.id == new.id })
        await store.perform(.setHidden(postID: new.id, value: false))
        #expect(store.posts.contains { $0.id == new.id })
    }

    @Test("Repeated idempotent mutations serialize without inflating reactions")
    func serializedMutations() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let store = NexusFeedStore(repository: fixture.repository())
        defer { store.revoke() }
        await store.refresh()
        let tasks = (0..<10).map { _ in Task { await store.perform(.setLike(postID: "post-0", value: true)) } }
        for task in tasks { await task.value }
        #expect(store.post(id: "post-0")?.likeCount == 1)
        #expect(store.post(id: "post-0")?.isLiked == true)
    }

    @Test("A delayed detail read cannot undo a newer reaction or comment")
    func staleDetailCannotUndoMutation() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository())
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        await store.refresh()
        await repository.holdNextPost()
        let read = Task { await store.loadPost(id: "post-0") }
        #expect(await eventually { await repository.waitingForPost })
        await store.perform(.setLike(postID: "post-0", value: true))
        await store.perform(.addComment(postID: "post-0", body: "Новый комментарий"))
        await repository.releasePost()
        let result = await read.value
        #expect(result?.isLiked == true && result?.comments.count == 1)
        #expect(store.post(id: "post-0")?.isLiked == true && store.comments(postID: "post-0").count == 1)
    }

    @Test("A delayed next page cannot replace newer cached detail with an old reaction state")
    func stalePageCannotUndoMutation() async throws {
        let fixture = try FeedTestFixture(count: 24); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository())
        let store = NexusFeedStore(repository: repository, pageSize: 7)
        defer { store.revoke() }
        await store.refresh()
        _ = await store.loadPost(id: "post-7")
        await repository.holdNextPage()
        let read = Task { await store.loadMore() }
        #expect(await eventually { await repository.waitingForPage })
        await store.perform(.setLike(postID: "post-7", value: true))
        await repository.releasePage()
        await read.value
        #expect(store.posts.count == 14 && !store.isLoadingMore)
        #expect(store.posts.first { $0.id == "post-7" }?.isLiked == true)
        #expect(store.post(id: "post-7")?.isLiked == true)
    }

    @Test("Account barrier joins a cancelled import and its uncancelled orphan cleanup")
    func revocationWaitsForImportAndCleanup() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository(), holdImport: true, holdDiscard: true)
        let store = NexusFeedStore(repository: repository)
        let importing = Task { await store.importPhoto(data: fixture.jpeg, width: 1, height: 1) }
        #expect(await eventually { await repository.waitingForImport })
        let media = try #require(await repository.lastImportedMedia)
        let file = try await repository.base.mediaURL(media)
        let barrier = store.beginRevocationBarrier()
        var completed = false
        let joined = Task { await barrier.value; completed = true }
        await repository.releaseImport()
        #expect(await eventually { await repository.waitingForDiscard })
        #expect(!completed)
        #expect(FileManager.default.fileExists(atPath: file.path))
        await repository.releaseDiscard()
        await joined.value
        #expect(await importing.value == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(store.draft.media.isEmpty)
        let count = await repository.discardCount
        await store.discardPhoto(media)
        #expect(await repository.discardCount == count)
        #expect(await store.importPhoto(data: fixture.jpeg, width: 1, height: 1) == nil)
    }

    @Test("Following, editing and curating preserve a later loaded window and a like reads only its affected post")
    func mutationsPreserveWindowAndBoundedReads() async throws {
        let fixture = try FeedTestFixture(count: 60); defer { fixture.remove() }
        let context = FeedContext(accountID: "account", userID: "me", displayName: "Я", roles: [.init(role: .administrator)])
        let base = fixture.repository(context: context)
        let own = try await base.publish(FeedDraft(body: "Своя запись"))
        let repository = HoldingFeedRepository(base: base)
        let store = NexusFeedStore(repository: repository, pageSize: 20)
        defer { store.revoke() }
        await store.refresh()
        await store.loadMore()
        #expect(store.posts.count == 40)
        let anchor = store.posts[25].id
        let before = store.posts.map(\.id)
        store.scrollAnchorID = anchor
        await store.perform(.setFollowing(authorID: "author", value: true))
        #expect(store.posts.map(\.id) == before && store.scrollAnchorID == anchor)
        #expect(store.posts.filter { $0.author.id == "author" }.allSatisfy { $0.isFollowingAuthor })
        await store.perform(.setCuratorPick(postID: own.id, value: true))
        #expect(store.posts.map(\.id) == before && store.scrollAnchorID == anchor)
        await store.perform(.updatePost(postID: own.id, title: "", body: "Исправленная запись", tags: []))
        #expect(store.posts.map(\.id) == before && store.scrollAnchorID == anchor)
        #expect(store.post(id: own.id)?.body == "Исправленная запись")
        let reads = await repository.postReadCount
        await store.perform(.setLike(postID: anchor, value: true))
        #expect(await repository.postReadCount == reads + 1)
        #expect(store.posts.count == 40 && store.scrollAnchorID == anchor)
        await store.perform(.setHidden(postID: "post-0", value: true))
        #expect(store.posts.count == 40 && store.scrollAnchorID == anchor)
        #expect(store.posts.contains { $0.id == anchor })
        #expect(!store.posts.contains { $0.id == "post-0" })
        await store.loadMore()
        #expect(store.posts.count == 60 && Set(store.posts.map(\.id)).count == 60)
    }

    @Test("Unsave emits a content revision even when the account snapshot is unchanged")
    func unsaveSignalsLibraryRevision() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let store = NexusFeedStore(repository: fixture.repository())
        defer { store.revoke() }
        await store.refresh()
        await store.perform(.setSaved(postID: "post-0", value: true))
        let snapshot = store.snapshot
        let revision = store.contentRevision
        #expect(await store.collectionPosts(nil).count == 1)
        await store.perform(.setSaved(postID: "post-0", value: false))
        #expect(store.snapshot == snapshot)
        #expect(store.contentRevision == revision + 1)
        #expect(await store.collectionPosts(nil).isEmpty)
        #expect(store.post(id: "post-0")?.isSaved == false)
    }

    private func eventually(_ value: @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<200 {
            if await value() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }
}

private actor HoldingFeedRepository: FeedRepository {
    nonisolated let context = FeedTestFixture.context
    nonisolated let storageMode: FeedStorageMode = .local
    let base: LocalFeedRepository
    private var holdPage: Bool
    private var holdSave: Bool
    private var holdImport: Bool
    private var holdDiscard: Bool
    private var importGate: CheckedContinuation<Void, Never>?
    private var discardGate: CheckedContinuation<Void, Never>?
    private(set) var lastImportedMedia: FeedMedia?
    private(set) var discardCount = 0
    var waitingForImport: Bool { importGate != nil }
    var waitingForDiscard: Bool { discardGate != nil }
    func releaseImport() { importGate?.resume(); importGate = nil }
    func releaseDiscard() { discardGate?.resume(); discardGate = nil }
    private(set) var postReadCount = 0
    private var holdPost = false
    private var postGate: CheckedContinuation<Void, Never>?
    var waitingForPost: Bool { postGate != nil }
    func holdNextPost() { holdPost = true }
    func holdNextPage() { holdPage = true }
    func releasePost() { postGate?.resume(); postGate = nil }
    private var pageGate: CheckedContinuation<Void, Never>?
    private var saveGate: CheckedContinuation<Void, Never>?
    var waitingForPage: Bool { pageGate != nil }
    var waitingForSave: Bool { saveGate != nil }
    init(base: LocalFeedRepository, holdPage: Bool = false, holdSave: Bool = false,
         holdImport: Bool = false, holdDiscard: Bool = false) {
        self.base = base; self.holdPage = holdPage; self.holdSave = holdSave
        self.holdImport = holdImport; self.holdDiscard = holdDiscard
    }
    func releasePage() { pageGate?.resume(); pageGate = nil }
    func releaseSave() { saveGate?.resume(); saveGate = nil }
    func loadSnapshot() async throws -> FeedAccountSnapshot { try await base.loadSnapshot() }
    func page(query: FeedQuery, cursor: FeedCursor?, limit: Int) async throws -> FeedPage {
        let captured = try await base.page(query: query, cursor: cursor, limit: limit)
        if holdPage { holdPage = false; await withCheckedContinuation { pageGate = $0 } }
        return captured
    }
    func post(id: String) async throws -> FeedPost {
        postReadCount += 1
        let captured = try await base.post(id: id)
        if holdPost { holdPost = false; await withCheckedContinuation { postGate = $0 } }
        return captured
    }
    func perform(_ action: FeedAction) async throws -> FeedAccountSnapshot { try await base.perform(action) }
    func saveDraft(_ draft: FeedDraft) async throws {
        if holdSave { holdSave = false; await withCheckedContinuation { saveGate = $0 } }
        try await base.saveDraft(draft)
    }
    func loadCommentDraft(postID: String) async throws -> FeedCommentDraft { try await base.loadCommentDraft(postID: postID) }
    func saveCommentDraft(_ draft: FeedCommentDraft) async throws { try await base.saveCommentDraft(draft) }
    func publish(_ draft: FeedDraft) async throws -> FeedPost { try await base.publish(draft) }
    func importPhoto(data: Data, width: Int, height: Int) async throws -> FeedMedia {
        let media = try await base.importPhoto(data: data, width: width, height: height)
        lastImportedMedia = media
        if holdImport { holdImport = false; await withCheckedContinuation { importGate = $0 } }
        return media
    }
    func mediaURL(_ media: FeedMedia) async throws -> URL { try await base.mediaURL(media) }
    func discardUnreferencedMedia(_ media: FeedMedia) async throws {
        discardCount += 1
        if holdDiscard { holdDiscard = false; await withCheckedContinuation { discardGate = $0 } }
        try await base.discardUnreferencedMedia(media)
    }
}
