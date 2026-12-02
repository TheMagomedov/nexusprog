import Foundation
import Observation

@MainActor @Observable
public final class NexusFeedStore {
    public let context: FeedContext
    public let storageMode: FeedStorageMode
    public private(set) var posts: [FeedPost] = []
    public private(set) var selectedPost: FeedPost?
    public private(set) var snapshot = FeedAccountSnapshot()
    public var draft = FeedDraft()
    public private(set) var mode: FeedMode = .forYou
    public private(set) var category: FeedCategory?
    public private(set) var searchText = ""
    public private(set) var authorID: String?
    public private(set) var tag: String?
    public private(set) var isLoading = false
    public private(set) var isLoadingMore = false
    public private(set) var isWorking = false
    public private(set) var isRevoked = false
    public private(set) var errorMessage: String?
    public private(set) var noticeMessage: String?
    public private(set) var newPostsCount = 0
    /// Signals persisted feed/library changes, including post flags that are
    /// intentionally not duplicated in the account snapshot.
    public private(set) var contentRevision = 0
    public var scrollAnchorID: String? {
        didSet {
            guard storageMode == .local, scrollAnchorID != oldValue, !restoringAnchor, hasLoadedSnapshot, !isLoading, isActive, searchParent == nil,
                  category == nil, authorID == nil, tag == nil, searchText.isEmpty,
                  let anchor = scrollAnchorID else { return }
            let mode = mode
            snapshot.preferences.modeScrollAnchors[mode.rawValue] = anchor
            anchorSaveTask?.cancel()
            anchorSaveTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                _ = await self.apply(.setModeScrollAnchor(mode: mode, postID: anchor))
            }
        }
    }

    @ObservationIgnored private var anchorSaveTask: Task<Void, Never>?
    @ObservationIgnored private var restoringAnchor = false
    @ObservationIgnored private var hasLoadedSnapshot = false
    @ObservationIgnored private let repository: any FeedRepository
    @ObservationIgnored private let pageSize: Int
    public private(set) var windowLimitReached = false
    @ObservationIgnored private var readRevocation: Task<Void, Never>?
    @ObservationIgnored private var cursor: FeedCursor?
    private var cachedPosts: [String: FeedPost] = [:]
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var updateCheckID = UUID()
    private var forwardHistoryRevision = UUID()
    private var serverWindowEpoch = UUID()
    @ObservationIgnored private var stateRevision = 0
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isActive = true
    @ObservationIgnored private var queryTask: Task<Void, Never>?
    @ObservationIgnored private var mutationTask: Task<Bool, Never>?
    @ObservationIgnored private var mutationTasks: [UUID: Task<Bool, Never>] = [:]
    @ObservationIgnored private var mutationID = UUID()
    @ObservationIgnored private var draftSaveID = UUID()
    @ObservationIgnored private var commentSaveIDs: [String: UUID] = [:]
    @ObservationIgnored private var accountTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var operationCancellations: [UUID: @Sendable () -> Void] = [:]
    private var commentPageRequests: [String: UUID] = [:]
    @ObservationIgnored private var searchStore: NexusFeedStore?
    @ObservationIgnored private weak var searchParent: NexusFeedStore?

    public init(repository: any FeedRepository, pageSize: Int = 20) {
        self.repository = repository; self.context = repository.context
        self.storageMode = repository.storageMode; self.pageSize = max(1, min(pageSize, 100))
    }
    deinit { queryTask?.cancel(); mutationTask?.cancel(); anchorSaveTask?.cancel() }

    public var hasMore: Bool { cursor != nil }
    public var collections: [FeedCollection] { snapshot.collections }
    public var reports: [FeedReport] { snapshot.reports }
    public var preferences: FeedPreferences { snapshot.preferences }
    public var recentSearches: [String] { preferences.recentSearches }
    public var audit: [FeedAuditEntry] { snapshot.audit }

    /// Detached search shares account data, but never the main reading query,
    /// loaded window or scroll position. The account owner retains its lifecycle.
    public func searchProjection() -> NexusFeedStore {
        if searchParent != nil { return self }
        if let searchStore { return searchStore }
        let child = NexusFeedStore(repository: repository, pageSize: pageSize)
        child.searchParent = self
        if !isActive { child.revoke() }
        searchStore = child
        return child
    }

    public func start() {
        guard isActive, !hasStarted else { return }
        hasStarted = true
        queryTask = Task { [weak self] in await self?.refresh() }
    }

    /// Account teardown invalidates UI completions and cancels queued work.
    /// The repository remains permanently scoped to its original account.
    public func revoke() {
        if storageMode == .serverReadOnly, searchParent == nil, readRevocation == nil {
            readRevocation = Task { [repository] in await repository.revokeReadAccess() }
        }
        searchStore?.revoke()
        serverWindowEpoch = UUID()
        isRevoked = true; isActive = false; generation = UUID(); mutationID = UUID()
        queryTask?.cancel(); mutationTask?.cancel(); anchorSaveTask?.cancel()
        for task in mutationTasks.values { task.cancel() }
        for cancel in operationCancellations.values { cancel() }
        mutationTasks.removeAll()
        queryTask = nil; mutationTask = nil
        commentPageRequests.removeAll()
        isLoading = false; isLoadingMore = false; isWorking = false
        posts = []; cachedPosts = [:]; selectedPost = nil; windowLimitReached = false
        cursor = nil; newPostsCount = 0
        draft = FeedDraft(); snapshot = FeedAccountSnapshot(); commentSaveIDs = [:]
    }

    public func deactivate() {
        generation = UUID(); queryTask?.cancel(); queryTask = nil
        isLoading = false; isLoadingMore = false; hasStarted = false
    }

    public func beginRevocationBarrier() -> Task<Void, Never> {
        let searchBarrier = searchStore?.beginRevocationBarrier()
        let query = queryTask
        let mutations = Array(mutationTasks.values)
        let operations = Array(accountTasks.values)
        revoke()
        let readRevocation = readRevocation
        return Task {
            await readRevocation?.value
            await query?.value
            for task in mutations { _ = await task.value }
            for task in operations { await task.value }
            await searchBarrier?.value
        }
    }

    public func setMode(_ value: FeedMode) {
        guard isActive, mode != value else { return }
        if storageMode == .local, let anchor = scrollAnchorID, hasLoadedSnapshot, !isLoading, searchParent == nil, category == nil, authorID == nil, tag == nil, searchText.isEmpty {
            anchorSaveTask?.cancel()
            let previousMode = mode
            Task { await perform(.setModeScrollAnchor(mode: previousMode, postID: anchor)) }
        }
        mode = value; scheduleQuery()
    }
    public func setCategory(_ value: FeedCategory?) {
        guard isActive, category != value else { return }; category = value; scheduleQuery()
    }
    public func setSearch(_ value: String) {
        let bounded = storageMode == .serverReadOnly ? String(value.unicodeScalars.prefix(160)) : String(value.prefix(200))
        guard isActive, searchText != bounded else { return }
        searchText = bounded; scheduleQuery(debounce: true)
    }

    public func setAuthor(_ value: String?) {
        guard isActive, authorID != value else { return }; authorID = value; scheduleQuery()
    }
    public func setTag(_ value: String?) {
        let value = value?.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines))
        let normalized = value?.isEmpty == false ? value : nil
        guard isActive, tag != normalized else { return }; tag = normalized; scheduleQuery()
    }
    public func rememberSearch(_ value: String) async {
        if storageMode == .local { await perform(.rememberSearch(value)) }
    }
    public func clearRecentSearches() async { await perform(.clearRecentSearches) }
    public func commentAnchor(postID: String) -> String? { preferences.commentScrollAnchors[postID] }
    public func setCommentAnchor(postID: String, commentID: String?) async {
        guard preferences.commentScrollAnchors[postID] != commentID else { return }
        await perform(.setCommentScrollAnchor(postID: postID, commentID: commentID))
    }

    public func refresh() async {
        await refresh(maintainingCount: pageSize)
    }

    private func refresh(maintainingCount: Int) async {
        guard isActive else { return }
        let token = UUID(); generation = token
        var revision = stateRevision
        let query = query
        let liveAnchor = storageMode == .local && hasLoadedSnapshot && !isLoading ? scrollAnchorID : nil
        isLoading = true; isLoadingMore = false; errorMessage = nil
        do {
            let snapshot = try await repository.loadSnapshot()
            var savedAnchor = searchParent == nil && category == nil && authorID == nil && tag == nil && searchText.isEmpty
                ? (liveAnchor ?? snapshot.preferences.modeScrollAnchors[mode.rawValue]) : nil
            var invalidatedAnchor = false
            if let anchor = savedAnchor, anchor != "feed-top" {
                // A hidden, deleted or unfollowed anchor cannot occur on a later
                // page. Validate it once instead of scanning the entire stream.
                do {
                    let target = try await repository.post(id: anchor)
                    let preferences = snapshot.preferences
                    let belongs = allowsReading(target, preferences: preferences)
                        && (query.mode != .subscriptions || preferences.followedAuthorIDs.contains(target.author.id)
                            || target.community.map { preferences.followedCommunityIDs.contains($0.id) } == true)
                    if !belongs { savedAnchor = nil; invalidatedAnchor = true }
                    if (target.isRemoved || target.deletedAt != nil), current(token), revision == stateRevision {
                        removeFromReadingViews(id: anchor, tombstone: target)
                        revision = stateRevision
                    }
                } catch let error as FeedError where error == .notFound || error == .permissionDenied {
                    if current(token), revision == stateRevision {
                        removeFromReadingViews(id: anchor)
                        revision = stateRevision
                    }
                    savedAnchor = nil; invalidatedAnchor = true
                }
            }
            var values: [FeedPost] = []
            var next: FeedCursor?
            var reachedLimit = false
            var seenCursors = Set<String>()
            repeat {
                let page = try await repository.page(query: query, cursor: next, limit: pageSize)
                guard current(token), revision == stateRevision else {
                    if current(token) { await refresh(maintainingCount: maintainingCount) }
                    return
                }
                values = deduplicated(values + page.items)
                reachedLimit = page.windowLimitReached
                next = page.nextCursor
                if let next, !seenCursors.insert(next.value).inserted { throw FeedError.staleCursor }
            } while next != nil && values.count < 10_000 && (values.count < max(pageSize, maintainingCount) || (savedAnchor != nil && savedAnchor != "feed-top" && !values.contains { $0.id == savedAnchor }))
            guard current(token), revision == stateRevision else { return }
            self.snapshot = snapshot; hasLoadedSnapshot = true
            windowLimitReached = reachedLimit
            if storageMode == .serverReadOnly {
                values = values.filter { allowsReading($0, preferences: snapshot.preferences) }
                cachedPosts = cachedPosts.filter { allowsReading($0.value, preferences: snapshot.preferences) }
                if let selectedPost, !allowsReading(selectedPost, preferences: snapshot.preferences) { self.selectedPost = nil }
            }
            if draft.serverEditor == nil && (!hasStarted || draft.isEmpty) { draft = snapshot.draft }
            hasStarted = true
            posts = values
            cache(values); cursor = next; newPostsCount = 0
            if let savedAnchor, savedAnchor == "feed-top" || values.contains(where: { $0.id == savedAnchor }) {
                restoringAnchor = true; scrollAnchorID = savedAnchor; restoringAnchor = false
            } else if invalidatedAnchor {
                // The next real visible position uses the normal debounced save.
                // A read must not race a newer persisted position with a clear.
                restoringAnchor = true; scrollAnchorID = nil; restoringAnchor = false
            }
        } catch {
            guard !sessionChanged(error), current(token) else { return }
            if storageMode == .serverReadOnly, error as? FeedError == .permissionDenied || error as? FeedError == .featureDisabled {
                clearServerWindow()
            }
            // On a cold offline launch the account's own delivery journal is still available.
            if repository.supportsLocalPostDrafts {
                await reloadForwardHistoryFlag()
                guard current(token) else { return }
            }
            errorMessage = message(error)
        }
        if current(token) { isLoading = false }
    }

    public func loadMore() async {
        guard isActive, !isLoading, !isLoadingMore, let cursor else { return }
        let token = generation
        let revision = stateRevision
        isLoadingMore = true
        do {
            let page = try await repository.page(query: query, cursor: cursor, limit: pageSize)
            guard current(token) else { return }
            guard revision == stateRevision else {
                isLoadingMore = false
                await loadMore()
                return
            }
            let items = storageMode == .serverReadOnly ? page.items.filter { allowsReading($0, preferences: preferences) } : page.items
            posts = deduplicated(posts + items)
            cache(items); self.cursor = page.nextCursor; windowLimitReached = page.windowLimitReached
        } catch {
            guard !sessionChanged(error), current(token) else { return }
            if revision == stateRevision {
                if storageMode == .serverReadOnly, error as? FeedError == .permissionDenied || error as? FeedError == .featureDisabled { clearServerWindow() }
                errorMessage = message(error)
            }
        }
        if current(token) { isLoadingMore = false }
    }

    /// Explicitly announce incoming content instead of shifting a reading list.
    public func checkForUpdates() async {
        guard isActive, !isLoading else { return }
        let token = generation
        let revision = stateRevision
        if storageMode == .serverReadOnly { await refresh(); return }
        let checkID = UUID(); updateCheckID = checkID
        do {
            let page = try await repository.page(query: query, cursor: nil, limit: pageSize)
            guard current(token), revision == stateRevision, checkID == updateCheckID else { return }
            let existing = Set(posts.map(\.id))
            newPostsCount = page.items.filter { !existing.contains($0.id) }.count
        } catch {
            if current(token), revision == stateRevision, checkID == updateCheckID {
                errorMessage = message(error)
            }
        }
    }
    public func applyNewPosts() async { await refresh() }

    public func post(id: String) -> FeedPost? { cachedPosts[id] ?? posts.first { $0.id == id } }
    func visiblePost(id: String) -> FeedPost? {
        guard let post = post(id: id), allowsReading(post, preferences: preferences) else { return nil }
        return post
    }
    public func comments(postID: String) -> [FeedComment] { visiblePost(id: postID)?.comments ?? [] }

    var serverForwarding: (any FeedServerForwarding)? {
        guard isActive, storageMode == .serverReadOnly, repository.supportsServerInteractions else { return nil }
        return repository as? any FeedServerForwarding
    }

    func reloadForwardHistoryFlag() async {
        guard let repository = serverForwarding else { return }
        let owner = searchParent ?? self
        let request = UUID()
        owner.forwardHistoryRevision = request
        do {
            let present = try await !repository.forwardHistory(after: nil).isEmpty
            guard owner.forwardHistoryRevision == request, isActive, !Task.isCancelled else { return }
            owner.snapshot.hasForwardHistory = present
            owner.searchStore?.snapshot.hasForwardHistory = present
        } catch { _ = sessionChanged(error) }
    }

    func invalidateForwardSource(_ source: FeedForwardPayload.Source, failure: FeedForwardSourceFailure) {
        guard isActive, source.belongs(to: context.accountID) else { return }
        switch failure {
        case .post(let reason):
            if reason == .staleCursor, post(id: source.postID)?.serverPostRevision != source.expectedRevision { return }
            removeFromReadingViews(id: source.postID)
        case .comment(let reason):
            guard let projection = post(id: source.postID) == nil ? linkedProjection : self,
                  var current = projection.visiblePost(id: source.postID),
                  current.comments.contains(where: { $0.id == source.commentID && $0.serverRevision == source.expectedRevision })
            else { return }
            discardUnauthorizedDiscussion(&current, error: reason)
            projection.updateExactPost(current)
        }
    }

    func handleForwardError(_ error: any Error) {
        _ = sessionChanged(error)
    }

    var permitsServerForward: Bool { serverForwarding != nil && snapshot.serverPostPublicationEnabled }

    func forwardContent(for source: FeedForwardPayload.Source, locale: Locale) -> (payload: FeedForwardPayload, excerpt: String)? {
        guard isActive, source.belongs(to: context.accountID),
              storageMode == .local || (serverForwarding != nil && source.expectedRevision != nil) else { return nil }
        // A detached search can find a post outside the timeline's window.
        let projection = post(id: source.postID) == nil ? linkedProjection : self
        guard let post = projection?.visiblePost(id: source.postID) else { return nil }
        if let id = source.commentID {
            guard let comment = post.comments.first(where: { $0.id == id && !$0.isDeleted }),
                  storageMode == .local || source.expectedRevision == comment.serverRevision else { return nil }
            return (.comment(comment, in: post, context: context, locale: locale), comment.shareExcerpt(in: post, locale: locale))
        }
        guard storageMode == .local || source.expectedRevision == post.serverPostRevision else { return nil }
        return (.post(post, context: context, locale: locale), post.shareExcerpt)
    }

    @discardableResult private func sessionChanged(_ error: any Error) -> Bool {
        guard storageMode == .serverReadOnly, error as? FeedError == .sessionChanged else { return false }
        (searchParent ?? self).revoke()
        return true
    }

    private func clearServerWindow() {
        for store in [self, linkedProjection].compactMap({ $0 }) {
            store.serverWindowEpoch = UUID()
            store.hasLoadedSnapshot = false
            store.stateRevision += 1
            if !store.cachedPosts.isEmpty || !store.posts.isEmpty { store.contentRevision += 1 }
            store.posts = []; store.cachedPosts = [:]; store.selectedPost = nil; store.cursor = nil
            store.snapshot = FeedAccountSnapshot(); store.windowLimitReached = false
        }
    }

    public func isLoadingComments(postID: String) -> Bool {
        guard let cursor = visiblePost(id: postID)?.commentContinuation else { return false }
        return (searchParent ?? self).commentPageRequests[postID] == cursor.token
    }

    /// The composer, timeline and search share one account owner. A second tap
    /// on the same window cannot consume its opaque continuation twice.
    @discardableResult public func loadMoreComments(postID: String) async -> Bool {
        if storageMode == .serverReadOnly, let pending = (searchParent ?? self).mutationTask { _ = await pending.value }
        guard isActive, !Task.isCancelled, let post = visiblePost(id: postID),
              let cursor = post.commentContinuation, cursor.postRevision == post.serverPostRevision else { return false }
        let owner = searchParent ?? self
        guard owner.commentPageRequests[postID] != cursor.token else { return false }
        owner.commentPageRequests[postID] = cursor.token
        defer {
            if owner.commentPageRequests[postID] == cursor.token { owner.commentPageRequests[postID] = nil }
        }
        do {
            let page = try await repository.nextComments(postID: postID, after: cursor)
            guard isActive, !Task.isCancelled, var current = visiblePost(id: postID),
                  current.commentContinuation == cursor, current.serverPostRevision == cursor.postRevision else { return false }
            try append(page, to: &current, after: cursor)
            updateExactPost(current)
            return true
        } catch {
            guard !sessionChanged(error), isActive, !Task.isCancelled, var current = visiblePost(id: postID),
                  current.commentContinuation == cursor, current.serverPostRevision == cursor.postRevision else { return false }
            discardUnauthorizedDiscussion(&current, error: error)
            updateExactPost(current)
            return false
        }
    }

    private func append(_ page: FeedCommentPage, to post: inout FeedPost, after cursor: FeedCommentContinuation) throws {
        var ids = Set(post.comments.map(\.id))
        guard page.total == post.serverCommentCount,
              page.items.allSatisfy({ $0.postID == post.id && ids.insert($0.id).inserted }),
              page.next.map({ $0.token != cursor.token && $0.postRevision == cursor.postRevision }) ?? true
        else { throw FeedError.staleCursor }
        post.comments.append(contentsOf: page.items)
        post.commentContinuation = page.next
        post.commentWindowLimitReached = page.windowLimitReached
        post.serverDiscussionUnavailable = false
        post.additionalDiscussionPages += 1
    }

    private func restoreDiscussion(_ post: inout FeedPost, additionalPages: Int) async throws {
        // Each exact GET opens a fresh discussion. Restore only pages the
        // reader had already opened, using freshly authorized continuations.
        var seen = Set<UUID>()
        for _ in 0..<additionalPages {
            guard let cursor = post.commentContinuation else { break }
            try Task.checkCancellation()
            guard cursor.postRevision == post.serverPostRevision, seen.insert(cursor.token).inserted
            else { throw FeedError.staleCursor }
            let page = try await repository.nextComments(postID: post.id, after: cursor)
            try append(page, to: &post, after: cursor)
        }
        guard post.serverDiscussionUnavailable != true else { throw FeedError.unavailable }
    }

    private func loadedDiscussionPages(id: String) -> Int {
        max(post(id: id)?.additionalDiscussionPages ?? 0, linkedProjection?.post(id: id)?.additionalDiscussionPages ?? 0)
    }

    private func discardUnauthorizedDiscussion(_ post: inout FeedPost, error: any Error) {
        guard let reason = error as? FeedError, [.permissionDenied, .notFound, .staleCursor].contains(reason) else { return }
        post.comments = []
        post.additionalDiscussionPages = 0
        post.commentContinuation = nil
        post.commentWindowLimitReached = false
        post.serverDiscussionUnavailable = true
    }

    private func removeFromReadingViews(id: String, tombstone: FeedPost? = nil) {
        for store in [self, linkedProjection].compactMap({ $0 }) {
            // Fence list, library and detail reads already in flight, even if
            // this projection has not yet populated its first visible page.
            store.stateRevision += 1
            let changed = store.post(id: id) != tombstone || store.selectedPost?.id == id
                || store.posts.contains { $0.id == id }
            // Successful local tombstones retain scope for moderation/appeals.
            // A denied exact read retains no record, including for moderators.
            store.cachedPosts[id] = tombstone
            store.posts.removeAll { $0.id == id }
            if store.selectedPost?.id == id { store.selectedPost = nil }
            if changed { store.contentRevision += 1 }
        }
    }

    private func updateExactPost(_ value: FeedPost) {
        let id = value.id
        let linked = linkedProjection
        let prior = post(id: id)
        let linkedPrior = linked?.post(id: id)
        guard prior != value || (linkedPrior != nil && linkedPrior != value) else { return }
        // A confirmed edit/deletion of a comment can complete while the other
        // projection has a page in flight or an open share confirmation.
        for projection in [self, linked].compactMap({ $0 }) {
            projection.stateRevision += 1
            let existing = projection.post(id: id)
            guard projection === self || existing != nil else { continue }
            projection.cachedPosts[id] = value
            if let index = projection.posts.firstIndex(where: { $0.id == id }) {
                projection.posts[index] = value
            }
            if projection.selectedPost?.id == id { projection.selectedPost = value }
            if let existing, existing != value { projection.contentRevision += 1 }
        }
    }

    @discardableResult public func loadPost(id: String) async -> FeedPost? {
        while isActive, !Task.isCancelled {
            if storageMode == .serverReadOnly, let pending = (searchParent ?? self).mutationTask {
                _ = await pending.value
                guard isActive, !Task.isCancelled else { return nil }
            }
            let revision = stateRevision
            let extraPages = repository.supportsServerInteractions ? loadedDiscussionPages(id: id) : 0
            do {
                var value = try await repository.post(id: id)
                guard isActive, !Task.isCancelled else { return nil }
                // A remote adapter may complete an older read after a local
                // reaction/comment. Read again before replacing canonical data.
                guard revision == stateRevision else { continue }
                guard value.id == id else { throw FeedError.storage }
                if value.isRemoved || value.deletedAt != nil {
                    removeFromReadingViews(id: id, tombstone: value)
                    return value
                }
                if storageMode == .serverReadOnly, !allowsReading(value, preferences: preferences) { throw FeedError.permissionDenied }
                if extraPages > 0 {
                    do { try await restoreDiscussion(&value, additionalPages: extraPages) }
                    catch {
                        guard !sessionChanged(error), isActive, !Task.isCancelled else { return nil }
                        if revision != stateRevision { continue }
                        discardUnauthorizedDiscussion(&value, error: error)
                        errorMessage = message(error)
                    }
                    guard isActive, !Task.isCancelled else { return nil }
                    if revision != stateRevision { continue }
                }
                updateExactPost(value)
                selectedPost = value
                return value
            } catch {
                guard !sessionChanged(error), isActive, !Task.isCancelled else { return nil }
                if revision != stateRevision { continue }
                if let failure = error as? FeedError, failure == .notFound || failure == .permissionDenied {
                    removeFromReadingViews(id: id)
                }
                errorMessage = message(error)
                return nil
            }
        }
        return nil
    }

    public func perform(_ action: FeedAction) async {
        _ = await apply(action)
    }

    func canReact(to post: FeedPost) -> Bool {
        canInteract("post.reaction.set", hints: post.serverAllowedActions) && !post.isRemoved && post.deletedAt == nil
    }

    func canBookmark(_ post: FeedPost) -> Bool {
        canInteract("bookmark.set", hints: post.serverAllowedActions) && !post.isRemoved && post.deletedAt == nil
    }

    func canPublishComment(_ post: FeedPost) -> Bool {
        canInteract("comment.publish", hints: post.serverAllowedActions) && !post.isRemoved && post.deletedAt == nil
            && (storageMode == .local || post.serverDiscussionUnavailable != true)
    }

    func canReact(to comment: FeedComment) -> Bool {
        canInteract("comment.reaction.set", hints: comment.serverAllowedActions) && !comment.isDeleted
    }

    private func canInteract(_ kind: String, hints: Set<String>?) -> Bool {
        isActive && (storageMode == .local || (storageMode == .serverReadOnly && repository.supportsServerInteractions
            && (hints?.contains(kind) ?? true)))
    }

    private func permitsServerInteraction(_ action: FeedAction) -> Bool {
        switch action {
        case let .submitComment(draft):
            return visiblePost(id: draft.postID).map(canPublishComment) ?? false
        case let .setLike(id, _), let .setReaction(id, _):
            return visiblePost(id: id).map { canReact(to: $0) } ?? false
        case let .setSaved(id, _):
            return visiblePost(id: id).map(canBookmark) ?? false
        case let .setCommentReaction(id, commentID, _):
            return comments(postID: id).first(where: { $0.id == commentID }).map { canReact(to: $0) } ?? false
        default: return false
        }
    }

    private func applyServerInteraction(_ action: FeedAction) async throws {
        guard permitsServerInteraction(action), let id = affectedPostID(action, snapshot: snapshot)
        else { throw FeedError.permissionDenied }
        let result: FeedAccountSnapshot
        var denied: FeedError?
        do {
            result = try await repository.perform(action)
        } catch let error as FeedError where error == .permissionDenied || error == .notFound {
            // The command can be denied while the post is still readable. An
            // authenticated exact read determines what either projection may keep.
            result = snapshot
            denied = error
        }
        try Task.checkCancellation()
        guard isActive else { throw CancellationError() }
        let extraPages = loadedDiscussionPages(id: id)
        stateRevision += 1; linkedProjection?.stateRevision += 1
        let revision = stateRevision
        var fresh: FeedPost
        do {
            fresh = try await repository.post(id: id)
            guard fresh.id == id, allowsReading(fresh, preferences: result.preferences) else { throw FeedError.permissionDenied }
        } catch {
            if isActive, !Task.isCancelled, stateRevision == revision {
                removeFromReadingViews(id: id)
                await receiveMutation(action, snapshot: result, post: nil)
                await linkedProjection?.receiveMutation(action, snapshot: result, post: nil)
            }
            throw error
        }
        func project() async throws {
            try Task.checkCancellation()
            guard isActive else { throw CancellationError() }
            // A newer denied read from the timeline or search may already
            // have evicted this post while the exact GET was in flight.
            guard stateRevision == revision else { throw FeedError.staleCursor }
            await receiveMutation(action, snapshot: result, post: fresh)
            await linkedProjection?.receiveMutation(action, snapshot: result, post: fresh)
        }
        do {
            try await restoreDiscussion(&fresh, additionalPages: extraPages)
        } catch {
            if error as? FeedError == .sessionChanged || error is CancellationError { throw error }
            discardUnauthorizedDiscussion(&fresh, error: error)
            if stateRevision == revision { try await project() }
            throw error
        }
        try await project()
        if let denied { throw denied }
        switch action {
        case let .setLike(_, liked) where fresh.selectedReaction != (liked ? .heart : nil): throw FeedError.staleCursor
        case let .setReaction(_, reaction) where fresh.selectedReaction != reaction: throw FeedError.staleCursor
        case let .setSaved(_, saved) where fresh.isSaved != saved: throw FeedError.staleCursor
        case let .setCommentReaction(_, commentID, reaction):
            guard let comment = fresh.comments.first(where: { $0.id == commentID && !$0.isDeleted }) else { throw FeedError.notFound }
            guard comment.selectedReaction == reaction else { throw FeedError.staleCursor }
        default: break
        }
    }

    private func apply(_ action: FeedAction) async -> Bool {
        await mutate(serverAction: action) { [self] in
            if storageMode == .serverReadOnly { try await applyServerInteraction(action); return }
            let result = try await repository.perform(action)
            guard isActive, !Task.isCancelled else { return }
            stateRevision += 1; linkedProjection?.stateRevision += 1
            // Most mutations change one canonical post. Re-reading every
            // previously visited detail made each reaction grow with history.
            var changedPost: FeedPost?
            if let id = affectedPostID(action, snapshot: result) {
                do { changedPost = try await repository.post(id: id) }
                catch let error as FeedError where error == .notFound || error == .permissionDenied {
                    if isActive, !Task.isCancelled { removeFromReadingViews(id: id) }
                    throw error
                }
                guard isActive, !Task.isCancelled else { return }
            }
            await receiveMutation(action, snapshot: result, post: changedPost)
            await linkedProjection?.receiveMutation(action, snapshot: result, post: changedPost)
            switch action {
            case .report: noticeMessage = "Жалоба сохранена в локальном журнале."
            case .resolveReport: noticeMessage = "Локальное решение сохранено."
            case .appealReport: noticeMessage = "Обжалование сохранено локально."
            case .grantRole, .revokeRole: noticeMessage = "Локальные права обновлены."
            default: break
            }
        }
    }

    private var linkedProjection: NexusFeedStore? { searchParent ?? searchStore }

    private func receiveMutation(_ action: FeedAction, snapshot result: FeedAccountSnapshot, post: FeedPost?) async {
        guard isActive, !Task.isCancelled else { return }
        stateRevision += 1; snapshot = result
        defer { if isActive { contentRevision += 1 } }
        if let post { cachedPosts[post.id] = post }
        switch action {
        case .setFollowing, .setFollowingCommunity:
            for id in cachedPosts.keys {
                guard var value = cachedPosts[id] else { continue }
                value.isFollowingAuthor = preferences.followedAuthorIDs.contains(value.author.id)
                value.isFollowingCommunity = value.community.map { preferences.followedCommunityIDs.contains($0.id) } == true
                cachedPosts[id] = value
            }
        default: break
        }
        if storageMode == .serverReadOnly { cachedPosts = cachedPosts.filter { allowsReading($0.value, preferences: preferences) } }
        if let id = selectedPost?.id { selectedPost = visiblePost(id: id) }
        let retainedCount = posts.count
        posts = posts.compactMap { cachedPosts[$0.id] }.filter { storageMode == .serverReadOnly || visible($0) }
        if hasStarted, needsMembershipReload(action) {
            // A change from search updates canonical data without replacing
            // this projection's query, loaded page count or reading anchor.
            await refresh(maintainingCount: retainedCount)
        }
    }

    private func affectedPostID(_ action: FeedAction, snapshot: FeedAccountSnapshot) -> String? {
        switch action {
        case let .setLike(id, _), let .setSaved(id, _), let .addComment(id, _),
             let .acceptAnswer(id, _), let .setCuratorPick(id, _),
             let .updatePost(id, _, _, _, _), let .deleteOwnPost(id), let .setReaction(id, _),
             let .setCommentReaction(id, _, _), let .editComment(id, _, _), let .deleteOwnComment(id, _), let .vote(id, _): return id
        case let .setCollectionPost(_, id, _): return id
        case let .submitComment(draft): return draft.postID
        case let .resolveReport(id, _, _): return snapshot.reports.first { $0.id == id }?.postID
        default: return nil
        }
    }

    private func needsMembershipReload(_ action: FeedAction) -> Bool {
        switch action {
        case .setFollowing, .setFollowingCommunity: return mode == .subscriptions
        case .setHidden, .setNotInterested, .setBlocked, .setInterests,
             .deleteOwnPost, .resolveReport: return true
        case .updatePost: return tag != nil || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default: return false
        }
    }

    /// The UI may acknowledge a reaction only after its mutation and canonical
    /// post refresh complete. Failure or account revocation must not celebrate.
    @discardableResult public func toggleLike(_ post: FeedPost) async -> Bool {
        await apply(.setLike(postID: post.id, value: !post.isLiked))
    }
    @discardableResult public func toggleSave(_ post: FeedPost) async -> Bool {
        await apply(.setSaved(postID: post.id, value: !post.isSaved))
    }
    @discardableResult public func setReaction(postID: String, reaction: FeedReactionKind?) async -> Bool {
        await apply(.setReaction(postID: postID, reaction: reaction))
    }
    @discardableResult public func setCommentReaction(postID: String, commentID: String, reaction: FeedReactionKind?) async -> Bool {
        await apply(.setCommentReaction(postID: postID, commentID: commentID, reaction: reaction))
    }
    @discardableResult public func editComment(postID: String, commentID: String, body: String) async -> Bool {
        await apply(.editComment(postID: postID, commentID: commentID, body: body))
    }
    @discardableResult public func deleteComment(postID: String, commentID: String) async -> Bool {
        await apply(.deleteOwnComment(postID: postID, commentID: commentID))
    }
    @discardableResult public func vote(postID: String, optionID: String?) async -> Bool {
        await apply(.vote(postID: postID, optionID: optionID))
    }
    public func toggleFollow(_ post: FeedPost) async { await perform(.setFollowing(authorID: post.author.id, value: !post.isFollowingAuthor)) }
    public func setHidden(_ post: FeedPost, value: Bool) async { await perform(.setHidden(postID: post.id, value: value)) }
    public func setNotInterested(_ post: FeedPost, value: Bool) async { await perform(.setNotInterested(postID: post.id, value: value)) }
    public func setBlocked(authorID: String, value: Bool) async { await perform(.setBlocked(authorID: authorID, value: value)) }
    public func addComment(postID: String, body: String) async { await perform(.addComment(postID: postID, body: body)) }
    public func loadCommentDraft(postID: String) async -> FeedCommentDraft? {
        guard isActive, !Task.isCancelled else { return nil }
        return await accountOperation { [self] in
            do {
                let value = try await repository.loadCommentDraft(postID: postID)
                guard isActive, !Task.isCancelled else { return nil }
                return value
            } catch { if isActive, !Task.isCancelled { errorMessage = message(error) }; return nil }
        }
    }

    @discardableResult public func saveCommentDraft(_ draft: FeedCommentDraft) async -> Bool {
        let id = UUID(); commentSaveIDs[draft.postID] = id
        return await mutate(serverAction: .submitComment(draft)) { [self] in
            guard commentSaveIDs[draft.postID] == id else { return }
            try await repository.saveCommentDraft(draft)
        }
    }

    @discardableResult public func submitComment(_ draft: FeedCommentDraft) async -> Bool {
        // Invalidate a queued autosave of the submitted draft. The repository
        // commits the comment and clears its durable draft in one manifest.
        commentSaveIDs[draft.postID] = UUID()
        return await apply(.submitComment(draft))
    }

    public func acceptAnswer(postID: String, commentID: String?) async { await perform(.acceptAnswer(postID: postID, commentID: commentID)) }

    public var canEditPostDraft: Bool {
        isActive && (storageMode == .local || (storageMode == .serverReadOnly
            && (repository.supportsLocalPostDrafts || canPublish(to: nil))))
    }

    @discardableResult public func preparePostComposer() async -> Bool {
        guard storageMode != .local else { return isActive }
        return await mutate(postComposer: true) { [self] in
            let saved = try await repository.openPostDraft()
            guard isActive, !Task.isCancelled else { return }
            draft = saved
        }
    }

    @discardableResult public func discardPostDraft(_ value: FeedDraft) async -> Bool {
        if storageMode == .local { return await saveDraft(FeedDraft()) }
        return await mutate(postComposer: true) { [self] in
            try await repository.discardPostDraft(value)
            if isActive, draft == value { draft = FeedDraft() }
        }
    }

    @discardableResult public func saveDraft(_ value: FeedDraft) async -> Bool {
        if storageMode == .serverReadOnly {
            return await mutate(postComposer: true) { [self] in try await repository.saveDraft(value) }
        }
        let saveID = UUID(); draftSaveID = saveID
        let liveDraft = draft
        return await mutate { [self] in
            try await repository.saveDraft(value)
            guard isActive, !Task.isCancelled else { return }
            stateRevision += 1
            if draftSaveID == saveID, draft == liveDraft { draft = value }
            snapshot.draft = value
            if let linked = linkedProjection, linked.isActive {
                linked.stateRevision += 1
                if linked.draft.isEmpty || linked.draft == linked.snapshot.draft { linked.draft = value }
                linked.snapshot.draft = value
            }
        }
    }

    @discardableResult public func publish(_ value: FeedDraft) async -> Bool {
        if storageMode == .serverReadOnly {
            guard canPublish(to: nil) else {
                errorMessage = FeedError.unavailable.localizedDescription
                return false
            }
            return await mutate(postComposer: true) { [self] in
                let post: FeedPost
                do { post = try await repository.publish(value) }
                catch FeedError.sessionChanged { throw FeedError.sessionChanged }
                catch let error {
                    if draft == value, isActive {
                        do {
                            let restored = try await repository.openPostDraft()
                            if isActive, draft == value,
                               restored.body.utf8.elementsEqual(value.body.utf8), restored.title.utf8.elementsEqual(value.title.utf8),
                               restored.kind == value.kind, restored.category == value.category,
                               restored.tags.elementsEqual(value.tags, by: { $0.utf8.elementsEqual($1.utf8) }),
                               value.media.isEmpty, value.poll == nil, value.community == nil { draft = restored }
                        } catch FeedError.sessionChanged { throw FeedError.sessionChanged }
                        catch { /* Keep unsaved input when the saved editor is unavailable. */ }
                    }
                    throw error
                }
                guard isActive, !Task.isCancelled else { return }
                if draft == value { draft = FeedDraft() }
                updateExactPost(post)
                noticeMessage = "Опубликовано."
                await refresh(maintainingCount: posts.count)
            }
        }
        return await mutate { [self] in
            let post = try await repository.publish(value)
            guard isActive, !Task.isCancelled else { return }
            stateRevision += 1; linkedProjection?.stateRevision += 1
            cachedPosts[post.id] = post; selectedPost = post
            draft = FeedDraft(); snapshot.draft = draft
            noticeMessage = "Публикация сохранена локально."
            contentRevision += 1
            await refresh(maintainingCount: posts.count)
            if let linked = linkedProjection, linked.isActive, !Task.isCancelled {
                linked.cachedPosts[post.id] = post
                if linked.draft.id == value.id { linked.draft = FeedDraft() }
                linked.snapshot.draft = FeedDraft()
                if linked.hasStarted { await linked.refresh(maintainingCount: linked.posts.count) }
                if linked.isActive { linked.contentRevision += 1 }
            }
        }
    }
    @discardableResult public func publishDraft() async -> Bool { await publish(draft) }

    public func importPhoto(data: Data, width: Int, height: Int) async -> FeedMedia? {
        guard isActive, !Task.isCancelled else { return nil }
        return await accountOperation { [self] in
            do {
                try Task.checkCancellation()
                guard isActive else { return nil }
                let media = try await repository.importPhoto(data: data, width: width, height: height)
                guard isActive, !Task.isCancelled else {
                    let repository = repository
                    // Cleanup is uncancelled but remains part of this tracked
                    // operation, so account teardown also joins its disk work.
                    let cleanup = Task { try? await repository.discardUnreferencedMedia(media) }
                    await cleanup.value
                    return nil
                }
                return media
            } catch { if isActive, !Task.isCancelled { errorMessage = message(error) }; return nil }
        }
    }
    public func importMedia(data: Data, kind: FeedMediaKind, mimeType: String) async -> FeedMedia? {
        guard isActive, !Task.isCancelled else { return nil }
        return await accountOperation { [self] in
            do {
                try Task.checkCancellation()
                let media = try await repository.importMedia(data: data, kind: kind, mimeType: mimeType)
                guard isActive, !Task.isCancelled else {
                    let repository = repository
                    await Task { try? await repository.discardUnreferencedMedia(media) }.value
                    return nil
                }
                return media
            } catch { if isActive, !Task.isCancelled { errorMessage = message(error) }; return nil }
        }
    }
    public func importVoice(data: Data, waveform: [Double]) async -> FeedCommentVoice? {
        guard isActive, !Task.isCancelled else { return nil }
        return await accountOperation { [self] in
            do {
                try Task.checkCancellation()
                guard isActive else { return nil }
                let voice = try await repository.importVoice(data: data, waveform: waveform)
                guard isActive, !Task.isCancelled else {
                    let repository = repository
                    let cleanup = Task { try? await repository.discardUnreferencedMedia(voice.media) }
                    await cleanup.value
                    return nil
                }
                return voice
            } catch { if isActive, !Task.isCancelled { errorMessage = message(error) }; return nil }
        }
    }
    public func mediaURL(_ media: FeedMedia) async -> URL? {
        guard isActive else { return nil }
        do {
            let url = try await repository.mediaURL(media)
            return isActive && !Task.isCancelled ? url : nil
        } catch {
            sessionChanged(error)
            return nil
        }
    }
    public func discardPhoto(_ media: FeedMedia) async {
        // A late UI callback cannot create a new writer after the account's
        // barrier. Cold-load recovery reclaims any remaining staged orphan.
        guard isActive, !Task.isCancelled else { return }
        await accountOperation { [self] in
            guard isActive, !Task.isCancelled else { return }
            do { try await repository.discardUnreferencedMedia(media) }
            catch { if isActive, !Task.isCancelled { errorMessage = message(error) } }
        }
    }

    public func collectionPosts(_ collectionID: String?) async -> [FeedPost] {
        guard isActive else { return [] }
        if storageMode == .serverReadOnly { return await loadPosts(query: FeedQuery(savedOnly: true, collectionID: collectionID)) }
        let revision = stateRevision
        var result: [FeedPost] = []; var cursor: FeedCursor?
        do {
            repeat {
                let page = try await repository.page(
                    query: FeedQuery(savedOnly: true, collectionID: collectionID), cursor: cursor, limit: 100)
                guard isActive, !Task.isCancelled else { return [] }
                guard revision == stateRevision else { return await collectionPosts(collectionID) }
                result.append(contentsOf: page.items); cursor = page.nextCursor
            } while cursor != nil
            cache(result)
            return deduplicated(result)
        } catch { if !sessionChanged(error), isActive { errorMessage = message(error) }; return [] }
    }

    public func loadPosts(query: FeedQuery, limit: Int = 100) async -> [FeedPost] {
        guard isActive, !Task.isCancelled else { return [] }
        let limit = max(1, min(limit, 10_000))
        let revision = stateRevision
        var result: [FeedPost] = []; var next: FeedCursor?; var seen = Set<String>()
        do {
            repeat {
                let page = try await repository.page(query: query, cursor: next, limit: min(100, limit - result.count))
                guard isActive, !Task.isCancelled else { return [] }
                guard revision == stateRevision else { return await loadPosts(query: query, limit: limit) }
                result = deduplicated(result + page.items); next = page.nextCursor
                if let next, !seen.insert(next.value).inserted { throw FeedError.staleCursor }
            } while storageMode != .serverReadOnly && next != nil && result.count < limit
            if storageMode == .serverReadOnly { result = result.filter { allowsReading($0, preferences: preferences) } }
            cache(result); return Array(result.prefix(limit))
        } catch { if !sessionChanged(error), isActive, !Task.isCancelled { errorMessage = message(error) }; return [] }
    }

    public func canCurate(_ post: FeedPost) -> Bool { permits(.curator, communityID: post.community?.id, category: post.category) }
    public func canModerate(_ post: FeedPost) -> Bool { permits(.moderator, communityID: post.community?.id, category: post.category) }
    public func canAcceptAnswer(_ post: FeedPost) -> Bool {
        storageMode == .local && post.kind == .question && (post.author.id == context.userID || canModerate(post))
    }
    public func canPublish(to community: FeedCommunity?, category: FeedCategory? = nil) -> Bool {
        guard isActive else { return false }
        if storageMode == .serverReadOnly {
            return community == nil && repository.supportsServerInteractions && snapshot.serverPostPublicationEnabled
        }
        guard storageMode == .local else { return false }
        guard let community else { return true }
        return permits(.editor, communityID: community.id, category: category)
    }
    public func permits(_ role: FeedRole, communityID: String? = nil, category: FeedCategory? = nil) -> Bool {
        storageMode == .local && isActive && (context.permits(role, communityID: communityID, category: category)
            || snapshot.roleGrants.contains {
                $0.userID == context.userID && ($0.assignment.role == role || $0.assignment.role == .administrator
                    || ($0.assignment.role == .owner && role != .administrator))
                    && ($0.assignment.communityID == nil || $0.assignment.communityID == communityID)
                    && ($0.assignment.category == nil || $0.assignment.category == category)
            })
    }
    public func dismissMessages() { errorMessage = nil; noticeMessage = nil }

    private var query: FeedQuery { FeedQuery(mode: mode, category: category, search: searchText, authorID: authorID, tag: tag) }
    private func current(_ token: UUID) -> Bool { isActive && !Task.isCancelled && generation == token }
    private func scheduleQuery(debounce: Bool = false) {
        guard isActive else { return }
        generation = UUID(); queryTask?.cancel(); restoringAnchor = true; scrollAnchorID = nil; restoringAnchor = false
        // The visible window and its cursor belong to one query. Invalidate
        // them synchronously, including the search debounce interval, so an
        // old row cannot start pagination with the new query and old cursor.
        // Keep the canonical cache for open detail sheets and saved posts.
        posts = []; cursor = nil; newPostsCount = 0; windowLimitReached = false
        isLoading = true; isLoadingMore = false; errorMessage = nil
        queryTask = Task { [weak self] in
            if debounce {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }
    private func cache(_ values: [FeedPost]) {
        for var summary in values {
            if let revision = summary.serverPostRevision, let exact = cachedPosts[summary.id],
               exact.serverDiscussionUnavailable != nil || exact.commentContinuation != nil || !exact.comments.isEmpty {
                // Timeline pages contain post summaries. Keep the separately
                // authorized discussion only for the same revision and total.
                if exact.serverPostRevision == revision, exact.serverCommentCount == summary.serverCommentCount {
                    summary.additionalDiscussionPages = exact.additionalDiscussionPages
                    summary.comments = exact.comments
                    summary.commentContinuation = exact.commentContinuation
                    summary.commentWindowLimitReached = exact.commentWindowLimitReached
                    summary.serverDiscussionUnavailable = exact.serverDiscussionUnavailable
                } else if summary.commentCount > 0 {
                    summary.serverDiscussionUnavailable = true
                }
            }
            cachedPosts[summary.id] = summary
            if selectedPost?.id == summary.id { selectedPost = summary }
        }
    }
    private func deduplicated(_ values: [FeedPost]) -> [FeedPost] {
        var ids = Set<String>(); return values.filter { ids.insert($0.id).inserted }
    }
    private func allowsReading(_ post: FeedPost, preferences: FeedPreferences) -> Bool {
        !post.isRemoved && post.deletedAt == nil && !preferences.hiddenPostIDs.contains(post.id)
            && !preferences.blockedAuthorIDs.contains(post.author.id)
            && (storageMode != .local || !preferences.notInterestedPostIDs.contains(post.id))
    }
    private func visible(_ post: FeedPost) -> Bool {
        allowsReading(post, preferences: preferences) && (mode != .subscriptions || preferences.followedAuthorIDs.contains(post.author.id)
                || post.community.map { preferences.followedCommunityIDs.contains($0.id) } == true)
    }
    private func accountOperation<Value: Sendable>(
        _ operation: @escaping @MainActor () async -> Value
    ) async -> Value {
        let id = UUID()
        let worker = Task { @MainActor in await operation() }
        let completion = Task { _ = await worker.value }
        accountTasks[id] = completion
        operationCancellations[id] = { worker.cancel() }
        defer { accountTasks[id] = nil; operationCancellations[id] = nil }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private func mutate(serverAction: FeedAction? = nil, postComposer: Bool = false, _ operation: @escaping @MainActor () async throws -> Void) async -> Bool {
        guard isActive, storageMode == .local || (storageMode == .serverReadOnly && repository.supportsServerInteractions
            && (serverAction.map(permitsServerInteraction) == true || (postComposer && canEditPostDraft)))
        else { errorMessage = FeedError.unavailable.localizedDescription; return false }
        // Both projections write the same account catalogue. Use one queue so
        // cross-projection completions cannot replay older canonical snapshots.
        let queueOwner = searchParent ?? self
        let previous = queueOwner.mutationTask
        let id = UUID(); mutationID = id
        queueOwner.mutationID = id
        let task = Task { @MainActor [weak self] in
            _ = await previous?.value
            guard let self, self.isActive, !Task.isCancelled else { return false }
            self.isWorking = true; self.errorMessage = nil
            defer { self.isWorking = false }
            do {
                try Task.checkCancellation()
                try await operation()
                return self.isActive && !Task.isCancelled
            } catch {
                if !self.sessionChanged(error), self.isActive, !Task.isCancelled {
                    if self.storageMode == .serverReadOnly, error as? FeedError == .featureDisabled { self.clearServerWindow() }
                    self.errorMessage = self.message(error)
                }
                return false
            }
        }
        mutationTask = task
        mutationTasks[id] = task
        queueOwner.mutationTask = task
        queueOwner.mutationTasks[id] = task
        let success = await task.value
        mutationTasks[id] = nil
        if mutationID == id { mutationTask = nil }
        queueOwner.mutationTasks[id] = nil
        if queueOwner.mutationID == id { queueOwner.mutationTask = nil }
        return success
    }
    private func message(_ error: any Error) -> String {
        if let feed = error as? FeedError { return feed.localizedDescription }
        if storageMode == .serverReadOnly { return (error as? any LocalizedError)?.errorDescription ?? FeedError.unavailable.localizedDescription }
        return FeedError.storage.localizedDescription
    }
}

extension NexusFeedStore {
    /// One modal's account-bound browsing session. A second sheet, even for
    /// the same query, owns a separate continuation and ordered list of IDs.
    @MainActor @Observable final class PostWindow {
        private weak var owner: NexusFeedStore?
        private var query: FeedQuery?
        private var epoch: UUID?
        private struct Pages {
            var ids: [String] = []
            var receivedIDs: Set<String> = []
            var seenCursors: Set<String> = []
            var cursor: FeedCursor?
            var depth = 0
            var limitReached = false

            mutating func append(_ page: FeedPage, allowed: [FeedPost]) throws {
                if let next = page.nextCursor, !seenCursors.insert(next.value).inserted { throw FeedError.staleCursor }
                for post in allowed where receivedIDs.insert(post.id).inserted { ids.append(post.id) }
                cursor = page.nextCursor
                limitReached = page.windowLimitReached
                depth += 1
            }
        }
        private var pages = Pages()
        private var membership: Set<String>?
        private var restart = false
        private var paused = true
        private var request = UUID()
        @ObservationIgnored private var flight: Task<Void, Never>?
        private(set) var isLoading = false
        private(set) var error: String?
        var limitReached: Bool { pages.limitReached }

        enum Next { case more, retry, reload }

        private func matches(_ store: NexusFeedStore, _ query: FeedQuery) -> Bool {
            owner === store && self.query == query
        }

        func posts(in store: NexusFeedStore, query: FeedQuery) -> [FeedPost] {
            guard matches(store, query), !store.isRevoked, epoch == store.serverWindowEpoch else { return [] }
            let members = query.collectionID.map { id in
                Set(store.collections.first(where: { $0.id == id })?.postIDs ?? [])
            }
            return pages.ids.compactMap { store.visiblePost(id: $0) }.filter { post in
                (query.authorID == nil || post.author.id == query.authorID)
                    && (!query.savedOnly || (post.isSaved && (store.preferences.serverBookmarks?.contains(post.id) ?? true)))
                    && (members?.contains(post.id) ?? true)
            }
        }

        func current(in store: NexusFeedStore, query: FeedQuery) -> Bool {
            matches(store, query) && !store.isRevoked && epoch == store.serverWindowEpoch
        }

        func finished(in store: NexusFeedStore, query: FeedQuery) -> Bool {
            current(in: store, query: query) && pages.depth > 0 && pages.cursor == nil && error == nil && !restart
        }

        func next(in store: NexusFeedStore, query: FeedQuery) -> Next? {
            guard matches(store, query), !store.isRevoked else { return nil }
            if epoch != store.serverWindowEpoch || restart { return .reload }
            if error != nil { return .retry }
            return pages.cursor == nil ? nil : .more
        }

        func open(in store: NexusFeedStore, query: FeedQuery) async {
            guard store.storageMode == .serverReadOnly, !store.isRevoked, !Task.isCancelled else { return }
            paused = false
            if matches(store, query), epoch != store.serverWindowEpoch { return }
            if current(in: store, query: query) {
                if membership != store.postWindowMembership(query) {
                    await refresh(in: store, query: query, renewPreferences: false)
                    return
                }
                if pages.depth > 0 || error != nil || isLoading { return }
            }
            cancelRead()
            owner = store; self.query = query; epoch = store.serverWindowEpoch
            clear()
            membership = store.postWindowMembership(query)
            await read(store, query: query, replacing: true, count: 1)
        }

        func refresh(in store: NexusFeedStore, query: FeedQuery, renewPreferences: Bool = true) async {
            guard !paused, matches(store, query), !store.isRevoked, !Task.isCancelled else { return }
            cancelRead()
            if epoch != store.serverWindowEpoch { clear(); epoch = store.serverWindowEpoch }
            membership = store.postWindowMembership(query)
            await read(store, query: query, replacing: true, count: max(1, pages.depth), renewPreferences: renewPreferences)
        }

        func advance(in store: NexusFeedStore, query: FeedQuery) async {
            guard !paused, !isLoading, !Task.isCancelled, let action = next(in: store, query: query) else { return }
            if action == .reload {
                // A stale or consumed cursor needs a fresh browsing session.
                // Restore at most the depth the reader explicitly opened.
                await refresh(in: store, query: query, renewPreferences: false)
            } else {
                await read(store, query: query, replacing: false, count: 1)
            }
        }

        func pause(in store: NexusFeedStore, query: FeedQuery) {
            guard matches(store, query) else { return }
            paused = true
            cancelRead()
        }

        private func cancelRead() {
            if isLoading, pages.cursor != nil { restart = true }
            request = UUID(); flight?.cancel(); flight = nil; isLoading = false
        }

        private func clear() {
            pages = Pages(); restart = false; error = nil
        }

        private func read(_ store: NexusFeedStore, query: FeedQuery, replacing: Bool, count: Int, renewPreferences: Bool = false) async {
            let token = UUID()
            request = token; isLoading = true; error = nil
            let task = Task {
                await store.accountOperation {
                    await self.fetch(store, query: query, token: token, replacing: replacing, count: count, renewPreferences: renewPreferences)
                }
            }
            flight = task
            await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            if request == token {
                if isLoading, task.isCancelled, pages.cursor != nil { restart = true }
                isLoading = false; flight = nil
            }
        }

        private func fetch(_ store: NexusFeedStore, query: FeedQuery, token: UUID, replacing: Bool, count: Int, renewPreferences: Bool) async {
            func active() -> Bool {
                !Task.isCancelled && request == token && store.isActive && epoch == store.serverWindowEpoch
            }
            guard active() else { return }
            let revision = store.stateRevision
            let initialSnapshot = store.snapshot
            var prefs: FeedAccountSnapshot?
            let missingCollection = query.collectionID != nil && store.postWindowMembership(query) == nil
            var readingPreferences = renewPreferences || !store.hasLoadedSnapshot || missingCollection
            func currentSnapshot() -> Bool {
                revision == store.stateRevision && (store.snapshot == initialSnapshot || store.snapshot == prefs)
            }
            do {
                if readingPreferences {
                    prefs = try await store.repository.loadSnapshot()
                    readingPreferences = false
                }
                guard active() else { return }
                guard currentSnapshot() else { throw FeedError.staleCursor }
                if let folder = query.collectionID, let prefs, !prefs.collections.contains(where: { $0.id == folder }) {
                    throw FeedError.notFound
                }
                let authorized = prefs?.preferences ?? store.preferences
                var batch = replacing ? Pages() : pages
                var rows: [FeedPost] = []
                for _ in 0..<count {
                    let page = try await store.repository.page(query: query, cursor: batch.cursor, limit: store.pageSize)
                    guard active() else { return }
                    guard currentSnapshot() else { throw FeedError.staleCursor }
                    let allowed = page.items.filter { store.allowsReading($0, preferences: authorized) }
                    rows.append(contentsOf: allowed)
                    try batch.append(page, allowed: allowed)
                    if batch.cursor == nil { break }
                }
                if let prefs { store.acceptPostWindowSnapshot(prefs) }
                store.cache(rows)
                pages = batch
                membership = store.postWindowMembership(query)
                restart = false
            } catch {
                guard active() else { return }
                if store.sessionChanged(error) { clear(); return }
                if let prefs, currentSnapshot(), error as? FeedError != .permissionDenied, error as? FeedError != .featureDisabled {
                    // Even if a page fails, a newly confirmed removal or
                    // unbookmark must take effect in previously loaded rows.
                    store.acceptPostWindowSnapshot(prefs)
                    membership = store.postWindowMembership(query)
                }
                switch error as? FeedError {
                case .permissionDenied, .featureDisabled, .notFound:
                    if error as? FeedError != .notFound || readingPreferences {
                        store.clearServerWindow()
                        epoch = store.serverWindowEpoch
                    }
                    clear()
                    membership = store.postWindowMembership(query)
                case .staleCursor: restart = true
                default: restart = replacing && pages.depth > 0
                }
                self.error = store.message(error)
            }
            // Publishing a new preference snapshot can restart SwiftUI's task.
            // The currently published result already owns its next cursor.
            if request == token { isLoading = false }
        }
    }

    private func acceptPostWindowSnapshot(_ fresh: FeedAccountSnapshot) {
        for store in [self, linkedProjection].compactMap({ $0 }) {
            if fresh != store.snapshot {
                store.stateRevision += 1
                store.snapshot = fresh
                store.posts = store.posts.filter { store.allowsReading($0, preferences: fresh.preferences) }
                store.cachedPosts = store.cachedPosts.filter { store.allowsReading($0.value, preferences: fresh.preferences) }
                if let selected = store.selectedPost, !store.allowsReading(selected, preferences: fresh.preferences) {
                    store.selectedPost = nil
                }
            }
            store.hasLoadedSnapshot = true
        }
    }

    func postWindowMembership(_ query: FeedQuery) -> Set<String>? {
        if let id = query.collectionID {
            return collections.first(where: { $0.id == id }).map { Set($0.postIDs) }
        }
        return query.savedOnly ? preferences.serverBookmarks : nil
    }
}
