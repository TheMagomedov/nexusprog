import Foundation
import Testing
@testable import NexusFeed

@Suite("Feed presentation concurrency", .serialized)
@MainActor
struct NexusFeedStoreTests {
    @Test("An exact visibility loss removes the cached post and comments in both projections, including a late page",
          arguments: [FeedError.notFound, .permissionDenied])
    func lostVisibilityInvalidatesCachedProjections(_ error: FeedError) async throws {
        let fixture = try FeedTestFixture()
        defer { fixture.remove() }
        let rust = RustFeedRepository(context: FeedTestFixture.context, directoryURL: fixture.root, seedPosts: fixture.posts)
        let repository = HoldingFeedRepository(base: rust)
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        let search = store.searchProjection()
        let id = "post-0"
        _ = try await rust.perform(.addComment(postID: id, body: "old private comment"))
        await store.refresh()
        await search.refresh()
        _ = try #require(await store.loadPost(id: id))
        _ = try #require(await search.loadPost(id: id))
        let comment = try #require(store.comments(postID: id).first)
        let source = FeedForwardPayload.Source(accountID: store.context.accountID, postID: id, commentID: comment.id)
        let locale = Locale(identifier: "ru")
        let unrelated = NexusFeedStore(repository: RustFeedRepository(
            context: FeedContext(accountID: "other", userID: "other", displayName: "Other"),
            directoryURL: fixture.root, seedPosts: fixture.posts))
        defer { unrelated.revoke() }
        await unrelated.refresh()
        #expect(store.forwardContent(for: source, locale: locale)?.payload.text == comment.body)
        #expect(unrelated.forwardContent(for: source, locale: locale) == nil)
        await repository.holdNextPage()
        let lateRefresh = Task { await store.refresh() }
        #expect(await eventually { await repository.waitingForPage })

        // Only the transport's authorization result is injected. The original
        // page, updated membership, comments and subsequent pages use Rust.
        _ = try await rust.perform(.setHidden(postID: id, value: true))
        await repository.failNextPost(error)
        #expect(await search.loadPost(id: id) == nil)
        for projection in [search, store] {
            #expect(projection.post(id: id) == nil)
            #expect(projection.selectedPost == nil)
            #expect(projection.comments(postID: id).isEmpty)
            #expect(projection.forwardContent(for: source, locale: locale) == nil)
            #expect(!projection.posts.contains { $0.id == id })
            #expect(projection.post(id: "post-1") != nil)
        }
        await repository.releasePage()
        await lateRefresh.value
        #expect(store.post(id: id) == nil)
        #expect(store.posts.map(\.id).contains("post-1"))
        #expect(unrelated.post(id: id) != nil)

        // A temporary read error carries no new visibility decision. Only a
        // fresh successful read can display the source again after restoration.
        _ = try await rust.perform(.setHidden(postID: id, value: false))
        await store.refresh()
        _ = try #require(await store.loadPost(id: id))
        await repository.failNextPost(.storage)
        #expect(await store.loadPost(id: id) == nil)
        #expect(store.post(id: id)?.comments.count == 1)
    }

    @Test("A delayed share resolves the current Rust comment or post and stops after a tombstone")
    func delayedShareRevalidatesSource() async throws {
        let fixture = try FeedTestFixture()
        defer { fixture.remove() }
        let rust = RustFeedRepository(context: FeedTestFixture.context, directoryURL: fixture.root, seedPosts: [])
        let original = try await rust.publish(FeedDraft(body: "original"))
        _ = try await rust.perform(.addComment(postID: original.id, body: "old comment"))
        let store = NexusFeedStore(repository: rust)
        defer { store.revoke() }
        let search = store.searchProjection()
        await store.refresh()
        await search.refresh()
        let comment = try #require(store.comments(postID: original.id).first)
        let post = FeedForwardPayload.Source(accountID: store.context.accountID, postID: original.id)
        let source = FeedForwardPayload.Source(accountID: store.context.accountID, postID: original.id, commentID: comment.id)
        let locale = Locale(identifier: "ru")
        _ = try await rust.perform(.editComment(postID: original.id, commentID: comment.id, body: "new comment"))
        _ = await search.loadPost(id: original.id)
        #expect(store.forwardContent(for: source, locale: locale)?.payload.text == "new comment")
        #expect(store.posts.first?.comments.first?.body == "new comment")

        _ = try await rust.perform(.deleteOwnComment(postID: original.id, commentID: comment.id))
        _ = await store.loadPost(id: original.id)
        #expect(search.forwardContent(for: source, locale: locale) == nil)
        #expect(search.forwardContent(for: post, locale: locale)?.payload.text == "original")

        _ = try await rust.perform(.deleteOwnPost(postID: original.id))
        _ = await search.loadPost(id: original.id)
        for projection in [store, search] {
            #expect(projection.visiblePost(id: original.id) == nil)
            #expect(projection.posts.isEmpty)
            #expect(projection.forwardContent(for: post, locale: locale) == nil)
            #expect(projection.post(id: original.id)?.deletedAt != nil)
        }
    }

    @Test("Reaction feedback acknowledges only committed likes and saves, including retries and removal")
    func reactionFeedbackRequiresSuccessfulMutation() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository())
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        await store.refresh()
        let original = try #require(store.post(id: "post-0"))

        await repository.failNextAction()
        #expect(await store.toggleLike(original) == false)
        #expect(store.post(id: original.id) == original)
        #expect(store.errorMessage != nil && !store.isWorking)
        #expect(await store.toggleLike(original))
        let liked = try #require(store.post(id: original.id))
        #expect(liked.isLiked && liked.likeCount == original.likeCount + 1)
        #expect(store.errorMessage == nil && !store.isWorking)

        await repository.failNextAction()
        #expect(await store.toggleSave(liked) == false)
        #expect(store.post(id: original.id)?.isSaved == false)
        #expect(await store.toggleSave(liked))
        let saved = try #require(store.post(id: original.id))
        #expect(saved.isLiked && saved.isSaved)
        #expect(await store.toggleSave(saved))
        #expect(store.post(id: original.id)?.isSaved == false)
        let unsaved = try #require(store.post(id: original.id))
        #expect(await store.toggleLike(unsaved))
        let cleared = try #require(store.post(id: original.id))
        #expect(!cleared.isLiked && !cleared.isSaved && cleared.likeCount == original.likeCount)
    }

    @Test("A reaction completing after account revocation cannot report success to its old control")
    func revokedReactionDoesNotAnimateSuccess() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository())
        let store = NexusFeedStore(repository: repository)
        await store.refresh()
        let post = try #require(store.post(id: "post-0"))
        await repository.holdNextPost()
        let reaction = Task { await store.toggleLike(post) }
        #expect(await eventually { await repository.waitingForPost })
        store.revoke()
        await repository.releasePost()
        #expect(await reaction.value == false)
        #expect(!store.isWorking)
        #expect(await store.toggleSave(post) == false)
    }

    @Test("Changing streams clears the old window before I/O and a failed query cannot display another stream")
    func queryChangeInvalidatesWindowSynchronously() async throws {
        let fixture = try FeedTestFixture(count: 24); defer { fixture.remove() }
        let base = fixture.repository()
        let repository = HoldingFeedRepository(base: base)
        let store = NexusFeedStore(repository: repository, pageSize: 7)
        defer { store.revoke() }
        await store.refresh(); await store.loadMore()
        let cached = try #require(store.posts.first)
        store.scrollAnchorID = "post-10"
        _ = try await base.publish(FeedDraft(body: "New content"))
        await store.checkForUpdates()
        #expect(store.posts.count == 14 && store.hasMore && store.newPostsCount == 1)

        await repository.holdNextPage(failingWith: .storage)
        store.setMode(.subscriptions)
        #expect(store.mode == .subscriptions && store.posts.isEmpty && !store.hasMore)
        #expect(store.isLoading && !store.isLoadingMore && store.newPostsCount == 0)
        #expect(store.scrollAnchorID == nil && store.post(id: cached.id) == cached)
        // A disappearing old row's onAppear task must not paginate the new
        // stream with the previous stream's cursor while refresh is pending.
        await store.loadMore()
        #expect(await eventually { await repository.waitingForPage })
        await repository.releasePage()
        #expect(await eventually { !store.isLoading })
        #expect(store.errorMessage == FeedError.storage.localizedDescription)
        #expect(store.posts.isEmpty && !store.hasMore)

        store.setMode(.forYou)
        store.setCategory(.design)
        store.setSearch("Заметка 3")
        #expect(await eventually { !store.isLoading && store.posts.map(\.id) == ["post-3"] })
        #expect(store.errorMessage == nil && store.mode == .forYou && store.category == .design)
    }

    @Test("Typing past the bounded search length does not reset an unchanged query or reading anchor")
    func unchangedBoundedSearchRetainsWindow() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let query = String(repeating: "a", count: 200)
        let post = try await repository.publish(FeedDraft(body: query))
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        store.setSearch(query)
        #expect(await eventually { !store.isLoading && store.posts.map(\.id) == [post.id] })
        store.scrollAnchorID = post.id
        let before = store.posts
        store.setSearch(query + "ignored past the limit")
        #expect(store.searchText == query && !store.isLoading)
        #expect(store.posts == before && store.scrollAnchorID == post.id)
    }

    @Test("Older update checks cannot replace a newer count or surface an obsolete error")
    func latestUpdateCheckWins() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let base = fixture.repository()
        let repository = HoldingFeedRepository(base: base)
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        await store.refresh()
        let original = store.posts
        let failures: [FeedError?] = [nil, .storage]
        for failure in failures {
            let previousCount = store.newPostsCount
            await repository.holdNextPage(failingWith: failure)
            let oldCheck = Task { await store.checkForUpdates() }
            #expect(await eventually { await repository.waitingForPage })
            _ = try await base.publish(FeedDraft(body: "New content \(previousCount)"))
            await store.checkForUpdates()
            #expect(store.newPostsCount == previousCount + 1)
            await repository.releasePage(); await oldCheck.value
            #expect(store.newPostsCount == previousCount + 1 && store.errorMessage == nil)
            #expect(store.posts == original)
        }
    }

    @Test("An update-check error captured before a successful mutation cannot overwrite its presentation")
    func obsoleteUpdateFailureAfterMutationIsIgnored() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository())
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        await store.refresh()
        await repository.holdNextPage(failingWith: .storage)
        let check = Task { await store.checkForUpdates() }
        #expect(await eventually { await repository.waitingForPage })
        await store.perform(.setLike(postID: "post-0", value: true))
        await repository.releasePage(); await check.value
        #expect(store.errorMessage == nil && store.post(id: "post-0")?.isLiked == true)
    }

    @Test("Detached search preserves the main query, paginated window and reading position")
    func searchProjectionKeepsMainWindow() async throws {
        let fixture = try FeedTestFixture(count: 60); defer { fixture.remove() }
        let store = NexusFeedStore(repository: fixture.repository(), pageSize: 7)
        defer { store.revoke() }
        await store.refresh(); await store.loadMore(); await store.loadMore()
        let initial = store.posts
        let anchor = initial[15].id
        store.scrollAnchorID = anchor
        let search = store.searchProjection()
        #expect(search !== store && search === store.searchProjection())
        search.setSearch("Заметка 3")
        await search.refresh()
        #expect(!search.posts.isEmpty && search.posts.allSatisfy { $0.title.contains("Заметка 3") })
        search.scrollAnchorID = search.posts.last?.id
        await search.loadMore()
        #expect(store.mode == .forYou && store.category == nil && store.searchText.isEmpty)
        #expect(store.posts == initial && store.scrollAnchorID == anchor && store.hasMore)
        await store.loadMore()
        #expect(store.posts.count == 28 && Array(store.posts.prefix(21)) == initial)
        #expect(store.scrollAnchorID == anchor)
    }

    @Test("Search mutations update main canonical posts without collapsing its reading window")
    func searchMutationsUpdateMainWindow() async throws {
        let fixture = try FeedTestFixture(count: 60); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository())
        let store = NexusFeedStore(repository: repository, pageSize: 7)
        defer { store.revoke() }
        await store.refresh(); await store.loadMore(); await store.loadMore()
        let initial = store.posts.map(\.id)
        let anchor = initial[15]
        store.scrollAnchorID = anchor
        let search = store.searchProjection()
        search.setSearch("Заметка")
        await search.refresh()
        let reads = await repository.postReadCount
        await search.perform(.setLike(postID: anchor, value: true))
        #expect(await repository.postReadCount == reads + 1)
        #expect(store.posts.map(\.id) == initial && store.scrollAnchorID == anchor)
        #expect(store.posts.first { $0.id == anchor }?.isLiked == true)
        await search.perform(.setHidden(postID: "post-0", value: true))
        #expect(store.posts.count == 21 && store.scrollAnchorID == anchor)
        #expect(!store.posts.contains { $0.id == "post-0" } && store.searchText.isEmpty)
        #expect(store.contentRevision == 2)
    }

    @Test("Main mutations and publishing keep an already opened search projection current")
    func mainMutationsUpdateCachedSearch() async throws {
        let fixture = try FeedTestFixture(count: 24); defer { fixture.remove() }
        let store = NexusFeedStore(repository: fixture.repository(), pageSize: 7)
        defer { store.revoke() }
        await store.refresh()
        let search = store.searchProjection()
        search.setSearch("Заметка")
        await search.refresh(); await search.loadMore()
        search.scrollAnchorID = "post-8"
        await store.perform(.setSaved(postID: "post-8", value: true))
        #expect(search.post(id: "post-8")?.isSaved == true && search.posts.count == 14)
        #expect(await store.publish(FeedDraft(title: "Заметка новая", body: "Новая публикация")))
        let publishedID = try #require(store.selectedPost?.id)
        let reopenedSearch = store.searchProjection()
        reopenedSearch.start()
        #expect(reopenedSearch === search && search.searchText == "Заметка")
        #expect(search.posts.contains { $0.id == publishedID } && search.posts.count == 14)
        #expect(search.scrollAnchorID == "post-8" && search.contentRevision == 2)
    }

    @Test("Parent revocation joins a suspended search query and permanently retires retained search views")
    func parentRevokesSearchQuery() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository(), holdPage: true)
        let store = NexusFeedStore(repository: repository)
        let search = store.searchProjection()
        search.start()
        #expect(await eventually { await repository.waitingForPage })
        let barrier = store.beginRevocationBarrier()
        var joined = false
        let join = Task { await barrier.value; joined = true }
        #expect(store.isRevoked && search.isRevoked && !joined)
        await repository.releasePage(); await join.value
        #expect(joined && search.posts.isEmpty && store.posts.isEmpty)
        await search.refresh()
        #expect(!(await search.publish(FeedDraft(body: "After account logout"))))
        #expect(search.posts.isEmpty && store.searchProjection().isRevoked)
    }

    @Test("Parent account barrier also joins a search import and its orphan cleanup")
    func parentBarrierJoinsSearchMediaCleanup() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository(), holdImport: true, holdDiscard: true)
        let store = NexusFeedStore(repository: repository)
        let search = store.searchProjection()
        let importing = Task { await search.importPhoto(data: fixture.jpeg, width: 1, height: 1) }
        #expect(await eventually { await repository.waitingForImport })
        let media = try #require(await repository.lastImportedMedia)
        let file = try await repository.base.mediaURL(media)
        let barrier = store.beginRevocationBarrier()
        var joined = false
        let join = Task { await barrier.value; joined = true }
        await repository.releaseImport()
        #expect(await eventually { await repository.waitingForDiscard })
        #expect(!joined && FileManager.default.fileExists(atPath: file.path))
        await repository.releaseDiscard(); await join.value
        #expect(await importing.value == nil)
        #expect(joined && !FileManager.default.fileExists(atPath: file.path))
    }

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

    @Test("Publishing during an in-flight autosave commits the captured final draft once and clears its durable draft")
    func publicationWaitsForAutosaveWithoutLosingFinalDraft() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let base = fixture.repository()
        let repository = HoldingFeedRepository(base: base, holdSave: true)
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        await store.refresh()
        let initial = FeedDraft(title: "Original title", body: "Earlier autosaved text")
        store.draft = initial
        let autosave = Task { await store.saveDraft(initial) }
        #expect(await eventually { await repository.waitingForSave })
        #expect(store.isWorking)

        store.draft.title = "Final title"
        store.draft.body = "The version captured by the publish tap"
        let submitted = store.draft
        // Setting the composer's explicit saving state cancels its SwiftUI
        // autosave task. Its already queued writer still precedes publication.
        autosave.cancel()
        var submissionStarted = false
        var submissionFinished = false
        let publishing = Task {
            submissionStarted = true
            let success = await store.publish(submitted)
            submissionFinished = true
            return success
        }
        #expect(await eventually { submissionStarted })
        #expect(!submissionFinished)
        #expect(try await base.page(query: FeedQuery(), cursor: nil, limit: 100).items.count == fixture.posts.count)
        await repository.releaseSave()
        _ = await autosave.value
        #expect(await publishing.value)
        #expect(store.selectedPost?.id == submitted.id && store.selectedPost?.body == submitted.body)
        #expect(store.draft.isEmpty && store.snapshot.draft.isEmpty && !store.isWorking)

        let reopened = fixture.repository()
        let posts = try await reopened.page(query: FeedQuery(), cursor: nil, limit: 100).items
        let published = try #require(posts.first { $0.id == submitted.id })
        #expect(posts.count == fixture.posts.count + 1 && posts.filter { $0.id == submitted.id }.count == 1)
        #expect(published.title == submitted.title && published.body == submitted.body)
        #expect(try await reopened.loadSnapshot().draft.isEmpty)
        // A repeated command uses the same publication identity.
        #expect(await store.publish(submitted))
        #expect(try await fixture.repository().page(query: FeedQuery(), cursor: nil, limit: 100).items.count == posts.count)
        #expect(try await fixture.repository().loadSnapshot().draft.isEmpty)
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

    @Test("Voice import revocation waits for orphan cleanup and cannot deliver a recording to a retired account")
    func voiceRevocationWaitsForCleanup() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = HoldingFeedRepository(base: fixture.repository(), holdImport: true, holdDiscard: true)
        let store = NexusFeedStore(repository: repository)
        let bytes = try feedTestVoiceData()
        let importing = Task { await store.importVoice(data: bytes, waveform: [0.3]) }
        #expect(await eventually { await repository.waitingForImport })
        let media = try #require(await repository.lastImportedMedia)
        let file = try await repository.base.mediaURL(media)
        let barrier = store.beginRevocationBarrier()
        #expect(store.isRevoked)
        var finished = false
        let joined = Task { await barrier.value; finished = true }
        await repository.releaseImport()
        #expect(await eventually { await repository.waitingForDiscard })
        #expect(!finished && FileManager.default.fileExists(atPath: file.path))
        await repository.releaseDiscard(); await joined.value
        #expect(await importing.value == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(await store.importVoice(data: bytes, waveform: []) == nil)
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
    let base: any FeedRepository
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
    private var nextPostFailure: FeedError?
    func failNextPost(_ error: FeedError) { nextPostFailure = error }
    private var heldPageError: FeedError?
    private var nextActionFails = false
    func failNextAction() { nextActionFails = true }
    private var postGate: CheckedContinuation<Void, Never>?
    var waitingForPost: Bool { postGate != nil }
    func holdNextPost() { holdPost = true }
    func holdNextPage(failingWith error: FeedError? = nil) { holdPage = true; heldPageError = error }
    func releasePost() { postGate?.resume(); postGate = nil }
    private var pageGate: CheckedContinuation<Void, Never>?
    private var saveGate: CheckedContinuation<Void, Never>?
    var waitingForPage: Bool { pageGate != nil }
    var waitingForSave: Bool { saveGate != nil }
    init(base: any FeedRepository, holdPage: Bool = false, holdSave: Bool = false,
         holdImport: Bool = false, holdDiscard: Bool = false) {
        self.base = base; self.holdPage = holdPage; self.holdSave = holdSave
        self.holdImport = holdImport; self.holdDiscard = holdDiscard
    }
    func releasePage() { pageGate?.resume(); pageGate = nil }
    func releaseSave() { saveGate?.resume(); saveGate = nil }
    func loadSnapshot() async throws -> FeedAccountSnapshot { try await base.loadSnapshot() }
    func page(query: FeedQuery, cursor: FeedCursor?, limit: Int) async throws -> FeedPage {
        let captured = try await base.page(query: query, cursor: cursor, limit: limit)
        if holdPage {
            holdPage = false
            let error = heldPageError; heldPageError = nil
            await withCheckedContinuation { pageGate = $0 }
            if let error { throw error }
        }
        return captured
    }
    func post(id: String) async throws -> FeedPost {
        postReadCount += 1
        if let nextPostFailure {
            self.nextPostFailure = nil
            throw nextPostFailure
        }
        let captured = try await base.post(id: id)
        if holdPost { holdPost = false; await withCheckedContinuation { postGate = $0 } }
        return captured
    }
    func perform(_ action: FeedAction) async throws -> FeedAccountSnapshot {
        if nextActionFails {
            nextActionFails = false
            throw FeedError.storage
        }
        return try await base.perform(action)
    }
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
    func importVoice(data: Data, waveform: [Double]) async throws -> FeedCommentVoice {
        let voice = try await base.importVoice(data: data, waveform: waveform)
        lastImportedMedia = voice.media
        if holdImport { holdImport = false; await withCheckedContinuation { importGate = $0 } }
        return voice
    }
    func mediaURL(_ media: FeedMedia) async throws -> URL { try await base.mediaURL(media) }
    func discardUnreferencedMedia(_ media: FeedMedia) async throws {
        discardCount += 1
        if holdDiscard { holdDiscard = false; await withCheckedContinuation { discardGate = $0 } }
        try await base.discardUnreferencedMedia(media)
    }
}
