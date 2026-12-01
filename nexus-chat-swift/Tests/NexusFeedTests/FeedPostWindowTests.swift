import Foundation
import Testing
@testable import NexusFeed

@Suite("Secondary Feed reading windows")
@MainActor
struct FeedPostWindowTests {
    @Test("The third page survives a reaction and a bookmark change reloads only the opened depth")
    func canonicalMutations() async throws {
        let repo = WindowRepository(account: "me")
        let store = NexusFeedStore(repository: repo, pageSize: 1)
        let query = FeedQuery(savedOnly: true), window = NexusFeedStore.PostWindow()
        await window.open(in: store, query: query)
        await window.advance(in: store, query: query)
        await window.advance(in: store, query: query)
        #expect(window.posts(in: store, query: query).map(\.id) == ["a1","a2","a3"])
        #expect(await store.setReaction(postID: "a3", reaction: .fire))
        await window.open(in: store, query: query)
        #expect(await repo.calls.count == 3)
        #expect(window.posts(in: store, query: query).last?.reactions.first?.count == 15)
        #expect(window.posts(in: store, query: query).last?.selectedReaction == .fire)
        let saved = try #require(store.post(id: "a2"))
        #expect(await store.toggleSave(saved))
        #expect(window.posts(in: store, query: query).map(\.id) == ["a1","a3"])
        await window.open(in: store, query: query)
        #expect(window.posts(in: store, query: query).map(\.id) == ["a1","a3","a4"])
        #expect(await repo.calls.count == 6)
        #expect(window.next(in: store, query: query) == .more)
        #expect(store.posts.isEmpty)
    }

    @Test("Closing the sheet fences late taps until it is visible again")
    func dismissAndReopen() async {
        let repo = WindowRepository(account: "me"), window = NexusFeedStore.PostWindow()
        let store = NexusFeedStore(repository: repo), query = FeedQuery(tag: "test")
        await window.open(in: store, query: query)
        window.pause(in: store, query: query)
        await window.advance(in: store, query: query)
        await window.refresh(in: store, query: query)
        #expect(await repo.calls.count == 1)
        await window.open(in: store, query: query)
        await window.advance(in: store, query: query)
        #expect(await repo.calls.count == 2 && window.posts(in: store, query: query).count == 2)
    }

    @Test("A pending page cannot repopulate the cache after a confirmed mutation")
    func newerMutation() async {
        let repo = WindowRepository(account: "me"), window = NexusFeedStore.PostWindow()
        let store = NexusFeedStore(repository: repo), query = FeedQuery(authorID: "writer")
        await window.open(in: store, query: query)
        await repo.holdNextPage()
        let pending = Task { await window.advance(in: store, query: query) }
        await repo.waitForHeldPage()
        #expect(await store.setReaction(postID: "a1", reaction: .fire))
        await repo.release(deny: false)
        await pending.value
        #expect(store.post(id: "a2") == nil && window.next(in: store, query: query) == .reload)
        #expect(window.posts(in: store, query: query).first?.selectedReaction == .fire)
        await window.advance(in: store, query: query)
        #expect(await repo.calls.count == 3 && window.next(in: store, query: query) == .more)
        #expect(window.posts(in: store, query: query).map(\.id) == ["a1"])
    }

    @Test("Switching collections discards late successful and denied reads without populating the cache",
          arguments: [false, true])
    func changingCollections(deny: Bool) async throws {
        let repo = WindowRepository(account: "me"), window = NexusFeedStore.PostWindow()
        let store = NexusFeedStore(repository: repo, pageSize: 1)
        let a = FeedQuery(savedOnly: true, collectionID: "a"), b = FeedQuery(savedOnly: true, collectionID: "b")
        await window.open(in: store, query: a)
        await repo.holdNextPage()
        let pending = Task { await window.advance(in: store, query: a) }
        await repo.waitForHeldPage()
        await window.advance(in: store, query: a)
        #expect(await repo.calls.count == 2)
        #expect(window.posts(in: store, query: b).isEmpty)
        await window.open(in: store, query: b)
        #expect(window.posts(in: store, query: b).map(\.id) == ["b1"])
        await repo.release(deny: deny)
        await pending.value
        #expect(await repo.heldTaskWasCancelled)
        #expect(store.post(id: "a2") == nil && !store.isRevoked)
        #expect(window.error == nil && window.posts(in: store, query: b).map(\.id) == ["b1"])
        await window.advance(in: store, query: b)
        #expect(window.posts(in: store, query: b).map(\.id) == ["b1","b2"])
    }

    @Test("Account A's cancelled work cannot fill account B after a late response and the barrier joins it")
    func accountSwitch() async {
        let old = WindowRepository(account: "A"), new = WindowRepository(account: "B")
        let a = NexusFeedStore(repository: old), b = NexusFeedStore(repository: new)
        let query = FeedQuery(tag: "test"), window = NexusFeedStore.PostWindow()
        await window.open(in: a, query: query)
        await old.holdNextPage()
        let late = Task { await window.advance(in: a, query: query) }
        await old.waitForHeldPage()
        let barrier = a.beginRevocationBarrier()
        await window.open(in: b, query: query)
        #expect(window.posts(in: b, query: query).map(\.title) == ["B:a1"])
        await old.release(deny: false)
        await late.value; await barrier.value
        #expect(await old.heldTaskWasCancelled)
        #expect(a.isRevoked && a.post(id: "a2") == nil)
        #expect(!b.isRevoked && b.post(id: "a2") == nil)
        #expect(window.posts(in: b, query: query).map(\.title) == ["B:a1"])
    }

    @Test("Disabled capability invalidates sibling windows; only an explicit reload opens another session")
    func featureDisabled() async {
        let repo = WindowRepository(account: "me"), store = NexusFeedStore(repository: repo)
        let first = NexusFeedStore.PostWindow(), second = NexusFeedStore.PostWindow()
        let query = FeedQuery(authorID: "writer")
        await first.open(in: store, query: query)
        await second.open(in: store, query: query)
        await repo.disableNextPage()
        await first.advance(in: store, query: query)
        #expect(first.posts(in: store, query: query).isEmpty && second.posts(in: store, query: query).isEmpty)
        #expect(first.error == FeedError.featureDisabled.localizedDescription)
        await second.open(in: store, query: query)
        #expect(await repo.calls.count == 3)
        #expect(second.next(in: store, query: query) == .reload)
        await second.advance(in: store, query: query)
        #expect(await repo.calls.count == 4 && second.posts(in: store, query: query).map(\.id) == ["a1"])
        #expect(first.posts(in: store, query: query).isEmpty)
    }
}

private actor WindowRepository: ReadOnlyFeedRepository {
    nonisolated let context: FeedContext
    nonisolated let storageMode: FeedStorageMode = .serverReadOnly
    nonisolated let supportsServerInteractions = true
    let ids = ["a1","a2","a3","a4","a5","b1","b2"]
    private var unsaved = Set<String>()
    private var reactions: [String: FeedReactionKind] = [:]
    private var hold = false, disabled = false
    private var waiting: CheckedContinuation<Void, Never>?
    private var held: CheckedContinuation<Bool,Never>?
    private(set) var heldTaskWasCancelled = false
    private(set) var calls: [FeedQuery] = []

    init(account: String) { context = FeedContext(accountID: account, userID: account, displayName: "Reader") }
    func holdNextPage() { hold = true }
    func disableNextPage() { disabled = true }
    func waitForHeldPage() async {
        if held == nil { await withCheckedContinuation { waiting = $0 } }
    }
    func release(deny: Bool) { held?.resume(returning: deny); held = nil }

    func loadSnapshot() async throws -> FeedAccountSnapshot {
        var snapshot = FeedAccountSnapshot()
        snapshot.preferences.serverBookmarks = Set(ids).subtracting(unsaved)
        snapshot.collections = ["a","b"].map { folder in
            FeedCollection(id: folder, name: folder, postIDs: ids.filter { $0.hasPrefix(folder) && !unsaved.contains($0) })
        }
        return snapshot
    }
    func post(id: String) async throws -> FeedPost {
        var post = FeedPost(id: id, author: .init(id: "writer", name: "Writer"), category: .life,
                            title: context.userID + ":" + id, body: id, tags: ["test"],
                            reactions: reactions[id].map { [.init(kind: $0,count: 15,isSelected: true)] } ?? [])
        post.isSaved = !unsaved.contains(id); post.serverPostRevision = "1"
        return post
    }
    func page(query: FeedQuery, cursor: FeedCursor?, limit: Int) async throws -> FeedPage {
        calls.append(query)
        if disabled { disabled = false; throw FeedError.featureDisabled }
        if hold {
            hold = false
            let denied = await withCheckedContinuation {
                held = $0; waiting?.resume(); waiting = nil
            }
            heldTaskWasCancelled = Task.isCancelled
            if denied { throw FeedError.permissionDenied }
        }
        let rows = ids.filter { id in
            (query.collectionID.map { id.hasPrefix($0) } ?? true) && (!query.savedOnly || !unsaved.contains(id))
        }
        let offset = cursor.flatMap { Int($0.value) } ?? 0
        return try await FeedPage(items: [post(id: rows[offset])],
                                  nextCursor: offset+1 < rows.count ? FeedCursor(String(offset+1)) : nil)
    }
    func perform(_ action: FeedAction) async throws -> FeedAccountSnapshot {
        switch action {
        case let .setReaction(id, value): reactions[id] = value
        case let .setSaved(id, false): unsaved.insert(id)
        default: throw FeedError.permissionDenied
        }
        return try await loadSnapshot()
    }
}
