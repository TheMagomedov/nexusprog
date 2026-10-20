import Foundation
import NexusCore
import NexusDomain
import Observation

private enum RemoteSearchFetch<Value: Sendable>: Sendable {
    case success(Value)
    case failure(String)
    case unavailable
    case cancelled
}

@MainActor
@Observable
public final class ChatListStore {
    public struct ArchiveUndo: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let chat: ChatSummary
    }

    public private(set) var archiveUndo: ArchiveUndo?
    public private(set) var hasMutationFailure = false
    public private(set) var draftPreviews: [ChatID: String] = [:]
    @ObservationIgnored private var archiveUndoRequests: Set<UUID> = []
    @ObservationIgnored private var completedArchiveUndo: (id: UUID, chat: ChatSummary)?

    public let accountID: AccountID
    public let mutationPolicy: ChatListMutationPolicy
    public let managementStore: ChatManagementStore?

    public private(set) var scope: ChatListScope
    public var searchQuery = "" {
        didSet {
            guard searchQuery != oldValue else { return }
            scheduleGlobalSearch()
        }
    }
    public var globalSearchFilters: GlobalSearchFilters = .all {
        didSet {
            guard globalSearchFilters != oldValue else { return }
            scheduleGlobalSearch()
        }
    }
    public var supportsAdvancedSearchFilters: Bool { globalSearch?.supportsAdvancedFilters == true }
    public var filter: ChatListFilter = .all
    public private(set) var chats: [ChatSummary] = []
    public private(set) var phase: ChatListPhase = .idle
    public private(set) var dataOrigin: ChatListDataOrigin = .none
    public private(set) var isRefreshing = false
    public private(set) var isShowingCachedFallback = false
    public private(set) var lastErrorMessage: String?
    public private(set) var lastSuccessfulRefreshAt: Date?
    public private(set) var globalSearchResults = GlobalSearchResults.empty
    public private(set) var isGlobalSearchLoading = false
    public private(set) var isShowingCachedSearchFallback = false
    public private(set) var globalSearchErrorMessage: String?
    /// A bounded projection used only to decide whether the real archive row
    /// exists and to render real avatar/title context. It intentionally is not
    /// exposed as a total: the verified endpoint has no dedicated archive
    /// count contract, so the client must not invent one.
    public private(set) var archivedChatsPreview: [ChatSummary] = []

    @ObservationIgnored private let repository: any ChatListRepository
    @ObservationIgnored private let globalSearch: (any GlobalSearchRemoteSource)?
    @ObservationIgnored private let globalUserSearch:
        (any GlobalUserSearchRemoteSource)?
    @ObservationIgnored private let clock: any NexusClock
    @ObservationIgnored private let authoritativeRefreshHandler: (@MainActor () -> Void)?
    @ObservationIgnored private let pageLimit: Int
    @ObservationIgnored private let globalSearchLimit: Int
    @ObservationIgnored private let globalUserSearchLimit: Int
    @ObservationIgnored private let globalSearchDebounce: Duration
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var globalSearchTask: Task<Void, Never>?
    @ObservationIgnored private var mutationTasks: [ChatID: Task<Void, Never>] = [:]
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var authoritativeLoadGeneration: UUID?
    @ObservationIgnored private var globalSearchGeneration = UUID()
    private struct SearchCacheKey: Hashable {
        let query: String
        let filters: GlobalSearchFilters
    }
    @ObservationIgnored private var globalSearchCache: [SearchCacheKey: GlobalSearchResults] = [:]
    @ObservationIgnored private var globalSearchCacheOrder: [SearchCacheKey] = []

    public init(
        accountID: AccountID,
        repository: any ChatListRepository,
        globalSearch: (any GlobalSearchRemoteSource)? = nil,
        globalUserSearch: (any GlobalUserSearchRemoteSource)? = nil,
        scope: ChatListScope = .inbox,
        pageLimit: Int = 500,
        globalSearchLimit: Int = 10,
        globalUserSearchLimit: Int = 12,
        globalSearchDebounce: Duration = .milliseconds(280),
        mutationPolicy: ChatListMutationPolicy = .verifiedLegacyContracts,
        managementStore: ChatManagementStore? = nil,
        clock: any NexusClock = SystemNexusClock(),
        authoritativeRefreshHandler: (@MainActor () -> Void)? = nil
    ) {
        self.accountID = accountID
        self.repository = repository
        self.globalSearch = globalSearch
        self.globalUserSearch = globalUserSearch
        self.scope = scope
        self.pageLimit = max(1, min(pageLimit, 1_000))
        self.globalSearchLimit = max(
            1,
            min(globalSearchLimit, LiveGlobalSearchRemoteSource.maximumLimit)
        )
        self.globalUserSearchLimit = max(
            1,
            min(
                globalUserSearchLimit,
                LiveGlobalUserSearchRemoteSource.maximumLimit
            )
        )
        self.globalSearchDebounce = max(.zero, globalSearchDebounce)
        self.mutationPolicy = mutationPolicy
        self.managementStore = managementStore
        self.clock = clock
        self.authoritativeRefreshHandler = authoritativeRefreshHandler
    }

    deinit {
        loadTask?.cancel()
        globalSearchTask?.cancel()
        for task in mutationTasks.values { task.cancel() }
    }

    public var visibleChats: [ChatSummary] {
        ChatListOrdering.filtered(chats, query: searchQuery)
            .filter(filter.includes)
    }

    public var unreadTotal: Int {
        chats.reduce(into: 0) { total, chat in
            total += chat.unreadCount
        }
    }

    public var pinnedCount: Int {
        chats.lazy.filter(\.isPinned).count
    }

    public var hasSearchResults: Bool {
        !visibleChats.isEmpty
    }

    public var isGlobalSearchEligible: Bool {
        (globalSearch != nil || globalUserSearch != nil)
            && GlobalSearchInput.isEligible(searchQuery)
    }

    public func mutationAvailability(
        _ mutation: ChatListMutation,
        for chat: ChatSummary
    ) -> ChatListMutationAvailability {
        if mutationTasks[chat.chatID] != nil { return .inProgress }
        return mutationPolicy.availability(for: mutation, chat: chat)
    }

    /// Account-local display projection only: the existing draft store remains
    /// authoritative and owns persistence. Never send this text to search APIs.
    public func updateDraftPreview(chatID: ChatID, text: String?) {
        guard !chatID.isEmpty else { return }
        let clean = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let preview = clean.isEmpty ? nil : String(clean.prefix(512))
        guard draftPreviews[chatID] != preview else { return }
        draftPreviews[chatID] = preview
    }

    public func apply(_ mutation: ChatListMutation, to chat: ChatSummary) {
        apply(mutation, to: chat, offersUndo: true)
    }

    private func apply(_ mutation: ChatListMutation, to chat: ChatSummary, offersUndo: Bool) {
        guard chat.accountID == accountID,
              mutationTasks[chat.chatID] == nil,
              case .enabled = mutationPolicy.availability(for: mutation, chat: chat)
        else { return }

        hasMutationFailure = false
        if let previous = archiveUndo, previous.chat.chatID == chat.chatID {
            dismissArchiveUndo(id: previous.id)
        }
        let original = chat
        let undoID = mutation == .archive && offersUndo ? UUID() : nil
        if let undoID {
            archiveUndo = ArchiveUndo(id: undoID, chat: original)
            completedArchiveUndo = nil
        }
        applyOptimistic(mutation, to: chat)
        let task = Task { [weak self, repository] in
            do {
                let updated = try await repository.apply(mutation, to: original)
                guard !Task.isCancelled, let self else { return }
                if let undoID, self.archiveUndoRequests.remove(undoID) != nil {
                    // Serialize the inverse behind the first request: two
                    // concurrent toggles could otherwise finish out of order.
                    do {
                        let restored = try await repository.apply(.archive, to: updated)
                        guard !Task.isCancelled else { return }
                        self.commit(restored, mutation: .archive)
                    } catch {
                        guard !Task.isCancelled else { return }
                        self.commit(updated, mutation: .archive)
                        self.lastErrorMessage = Self.message(for: error)
                        self.hasMutationFailure = true
                    }
                } else {
                    self.commit(updated, mutation: mutation)
                    if let undoID, self.archiveUndo?.id == undoID {
                        self.completedArchiveUndo = (undoID, updated)
                    }
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.restore(original)
                self.lastErrorMessage = Self.message(for: error)
                self.hasMutationFailure = true
                if let undoID {
                    self.archiveUndoRequests.remove(undoID)
                    self.dismissArchiveUndo(id: undoID)
                }
            }
            self?.mutationTasks[original.chatID] = nil
        }
        mutationTasks[chat.chatID] = task
    }

    public func undoArchive(id: UUID) {
        guard let undo = archiveUndo, undo.id == id else { return }
        let completed = completedArchiveUndo
        archiveUndo = nil
        completedArchiveUndo = nil
        if let completed, completed.id == id {
            apply(.archive, to: completed.chat, offersUndo: false)
        } else if mutationTasks[undo.chat.chatID] != nil {
            archiveUndoRequests.insert(id)
            restore(undo.chat)
        }
    }

    public func dismissMutationFailure() {
        hasMutationFailure = false
    }

    public func dismissArchiveUndo(id: UUID) {
        guard archiveUndo?.id == id else { return }
        archiveUndo = nil
        completedArchiveUndo = nil
    }

    /// Starts one cache-then-network load. Repeated view appearances do not
    /// create duplicate work; an explicit refresh remains available.
    public func start() {
        guard loadTask == nil, phase == .idle else { return }
        scheduleLoad()
    }

    public func refresh() {
        scheduleLoad()
    }

    /// Starts a fresh request and reports success only when this exact
    /// generation reached the authoritative remote projection. A rendered
    /// cache fallback is intentionally not reconciliation success.
    public func reconcileAuthoritatively() async -> Bool {
        let expectedGeneration = scheduleLoad()
        let task = loadTask
        await task?.value
        return !Task.isCancelled
            && generation == expectedGeneration
            && authoritativeLoadGeneration == expectedGeneration
    }

    /// Reads one exact account-owned route candidate without touching the
    /// network or publishing it into another scope. The shell may present this
    /// row provisionally after unlock, then use the ordinary authoritative
    /// reconciliation path to confirm deletion and role changes.
    public func cachedChatForRestoration(
        chatID: ChatID
    ) async -> ChatSummary? {
        guard !accountID.isEmpty,
              !chatID.isEmpty,
              chatID.rawValue.utf8.count <= 512,
              !chatID.rawValue.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { return nil }
        do {
            guard let chat = try await repository.cachedChat(
                accountID: accountID,
                chatID: chatID
            ), chat.accountID == accountID, chat.chatID == chatID
            else { return nil }
            return chat
        } catch {
            return nil
        }
    }

    public func retryGlobalSearch() {
        guard isGlobalSearchEligible else { return }
        scheduleGlobalSearch()
    }

    public func selectScope(_ next: ChatListScope) {
        guard next != scope else { return }
        // Switching Inbox/Archive is presentation, not account teardown. An
        // already accepted Undo must finish its ordered compensation even if
        // the user navigates to the other list before the first request ends.
        cancelReadTasks()
        scope = next
        searchQuery = ""
        globalSearchFilters = .all
        filter = .all
        chats = []
        phase = .idle
        dataOrigin = .none
        lastErrorMessage = nil
        isShowingCachedFallback = false
        scheduleLoad()
    }

    private func cancelReadTasks() {
        generation = UUID()
        globalSearchGeneration = UUID()
        loadTask?.cancel()
        loadTask = nil
        globalSearchTask?.cancel()
        globalSearchTask = nil
        isRefreshing = false
        isGlobalSearchLoading = false
    }

    /// Account/session teardown cancels mutations as well as readers. Scope
    /// navigation only cancels readers so acknowledged Undo work survives.
    public func cancel() {
        cancelReadTasks()
        for task in mutationTasks.values { task.cancel() }
        mutationTasks.removeAll()
        archiveUndo = nil
        completedArchiveUndo = nil
        archiveUndoRequests.removeAll()
        hasMutationFailure = false
        draftPreviews.removeAll()
        managementStore?.cancel()
        isRefreshing = false
        isGlobalSearchLoading = false
        if phase == .loading {
            phase = chats.isEmpty ? .idle : .content
        }
    }

    /// Synchronously prevents any new result from becoming current, then
    /// returns a handle which settles only after every previously owned cache
    /// producer (including management mutations) has actually returned.
    public func beginCancellationBarrier() -> Task<Void, Never> {
        let tasks = [loadTask, globalSearchTask].compactMap { $0 }
            + Array(mutationTasks.values)
        let managementBarrier = managementStore?.beginCancellationBarrier()
        cancel()
        return Task {
            for task in tasks { await task.value }
            await managementBarrier?.value
        }
    }

    /// Allows explicit refresh actions and focused tests to await the task that remains
    /// owned and cancellable by this store.
    public func waitForCurrentLoad() async {
        let task = loadTask
        await task?.value
    }

    public func waitForCurrentGlobalSearch() async {
        let task = globalSearchTask
        await task?.value
    }

    public func waitForMutation(_ chatID: ChatID) async {
        let task = mutationTasks[chatID]
        await task?.value
    }

    @discardableResult
    private func scheduleLoad() -> UUID {
        loadTask?.cancel()
        let nextGeneration = UUID()
        generation = nextGeneration
        let scope = scope
        loadTask = Task { [weak self] in
            guard let self else { return }
            await self.performLoad(scope: scope, generation: nextGeneration)
        }
        return nextGeneration
    }

    private func scheduleGlobalSearch() {
        globalSearchTask?.cancel()
        let nextGeneration = UUID()
        globalSearchGeneration = nextGeneration
        globalSearchErrorMessage = nil
        isShowingCachedSearchFallback = false

        guard globalSearch != nil || globalUserSearch != nil,
              let query = try? GlobalSearchInput.validated(searchQuery)
        else {
            globalSearchResults = .empty
            isGlobalSearchLoading = false
            globalSearchTask = nil
            return
        }

        let filters = globalSearchFilters
        let cacheKey = SearchCacheKey(query: query, filters: filters)
        if let cached = globalSearchCache[cacheKey] {
            globalSearchResults = cached
        } else {
            globalSearchResults = .empty
        }
        isGlobalSearchLoading = true

        let accountID = accountID
        let globalLimit = globalSearchLimit
        let userLimit = globalUserSearchLimit
        let debounce = globalSearchDebounce
        let globalUserSearch = filters.isMessageOnly ? nil : globalUserSearch
        globalSearchTask = Task {
            [weak self, globalSearch, globalUserSearch] in
            do {
                if debounce > .zero { try await Task.sleep(for: debounce) }
            } catch {
                return
            }

            async let globalAttempt = Self.fetchGlobalResults(
                from: globalSearch,
                query: query,
                accountID: accountID,
                limit: globalLimit,
                filters: filters
            )
            async let userAttempt = Self.fetchUserResults(
                from: globalUserSearch,
                query: query,
                accountID: accountID,
                currentUserID: accountID.rawValue,
                limit: userLimit
            )
            let (globalFetch, userFetch) = await (globalAttempt, userAttempt)
            guard let self, self.isCurrentGlobalSearch(nextGeneration)
            else { return }

            let cached = self.globalSearchCache[cacheKey] ?? .empty
            var messages = cached.messages
            var groups = cached.groups
            var channels = cached.channels
            var globalUsers: [GlobalSearchUserResult] = []
            var dedicatedUsers: [GlobalSearchUserResult]?
            var errors: [String] = []
            var receivedFreshData = false

            switch globalFetch {
            case let .success(results):
                messages = results.messages
                groups = filters.isMessageOnly ? [] : results.groups
                channels = filters.isMessageOnly ? [] : results.channels
                globalUsers = filters.isMessageOnly ? [] : results.users
                receivedFreshData = true
            case let .failure(message):
                errors.append(message)
            case .unavailable, .cancelled:
                break
            }

            switch userFetch {
            case let .success(users):
                dedicatedUsers = users
                receivedFreshData = true
            case let .failure(message):
                errors.append(message)
            case .unavailable, .cancelled:
                break
            }

            let users = Self.mergeUsers(
                primary: dedicatedUsers ?? [],
                secondary: globalUsers + (dedicatedUsers == nil ? cached.users : []),
                excluding: accountID.rawValue,
                limit: userLimit
            )
            let results = GlobalSearchResults(
                messages: messages,
                groups: groups,
                channels: channels,
                users: users
            )
            self.globalSearchResults = results
            if receivedFreshData { self.remember(results, for: cacheKey) }
            self.isGlobalSearchLoading = false
            self.isShowingCachedSearchFallback =
                !errors.isEmpty && !cached.isEmpty
            self.globalSearchErrorMessage = errors.isEmpty
                ? nil
                : errors.count == 1
                    ? errors[0]
                    : "Часть результатов поиска временно недоступна"
            self.globalSearchTask = nil
        }
    }

    private nonisolated static func fetchGlobalResults(
        from source: (any GlobalSearchRemoteSource)?,
        query: String,
        accountID: AccountID,
        limit: Int,
        filters: GlobalSearchFilters
    ) async -> RemoteSearchFetch<GlobalSearchResults> {
        guard let source else { return .unavailable }
        do {
            return .success(try await source.search(
                    query: query,
                    accountID: accountID,
                    limit: limit,
                    filters: filters
                ))
        } catch {
            if isCancellation(error) { return .cancelled }
            return .failure(globalSearchMessage(for: error))
        }
    }

    private nonisolated static func fetchUserResults(
        from source: (any GlobalUserSearchRemoteSource)?,
        query: String,
        accountID: AccountID,
        currentUserID: String,
        limit: Int
    ) async -> RemoteSearchFetch<[GlobalSearchUserResult]> {
        guard let source else { return .unavailable }
        do {
            return .success(try await source.searchUsers(
                query: query,
                accountID: accountID,
                currentUserID: currentUserID,
                limit: limit
            ))
        } catch {
            if isCancellation(error) { return .cancelled }
            return .failure(globalSearchMessage(for: error))
        }
    }

    private nonisolated static func mergeUsers(
        primary: [GlobalSearchUserResult],
        secondary: [GlobalSearchUserResult],
        excluding currentUserID: String,
        limit: Int
    ) -> [GlobalSearchUserResult] {
        var seen = Set<String>()
        return (primary + secondary).filter {
            $0.userID != currentUserID && seen.insert($0.userID).inserted
        }.prefix(limit).map { $0 }
    }

    private func isCurrentGlobalSearch(_ expectedGeneration: UUID) -> Bool {
        !Task.isCancelled && globalSearchGeneration == expectedGeneration
    }

    private func remember(_ results: GlobalSearchResults, for query: SearchCacheKey) {
        globalSearchCache[query] = results
        globalSearchCacheOrder.removeAll { $0 == query }
        globalSearchCacheOrder.append(query)
        while globalSearchCacheOrder.count > 12 {
            let removed = globalSearchCacheOrder.removeFirst()
            globalSearchCache[removed] = nil
        }
    }

    private func performLoad(
        scope: ChatListScope,
        generation expectedGeneration: UUID
    ) async {
        let retainedCachedFallback = isShowingCachedFallback && !chats.isEmpty
        if chats.isEmpty { phase = .loading }
        isRefreshing = !chats.isEmpty
        lastErrorMessage = nil
        // Keep the stale-content notice stable while its explicit retry is in
        // flight. Otherwise the row jumps away on tap and the shared notice's
        // progress state is never visible. Remote success clears it below.
        isShowingCachedFallback = retainedCachedFallback

        var cacheFailure: String?
        if scope == .inbox {
            await loadArchivedPreview(generation: expectedGeneration)
        }
        do {
            let cached = try await repository.cachedChats(
                accountID: accountID,
                scope: scope,
                limit: pageLimit
            )
            guard isCurrent(expectedGeneration) else { return }
            if !cached.isEmpty {
                chats = ChatListOrdering.canonicalized(
                    cached,
                    accountID: accountID,
                    scope: scope,
                    limit: pageLimit
                )
                dataOrigin = .cache
                phase = .content
            }
        } catch {
            guard !Self.isCancellation(error), isCurrent(expectedGeneration)
            else { return }
            cacheFailure = Self.message(for: error)
        }

        guard isCurrent(expectedGeneration) else { return }
        isRefreshing = true

        do {
            let fresh = try await repository.refreshChats(
                accountID: accountID,
                scope: scope,
                limit: pageLimit
            )
            guard isCurrent(expectedGeneration) else { return }
            chats = ChatListOrdering.canonicalized(
                fresh,
                accountID: accountID,
                scope: scope,
                limit: pageLimit
            )
            dataOrigin = .remote
            phase = chats.isEmpty ? .empty : .content
            lastSuccessfulRefreshAt = clock.now
            lastErrorMessage = nil
            isShowingCachedFallback = false
            if scope == .inbox {
                // `OfflineFirstChatListRepository.refreshChats` has just
                // committed the complete account snapshot. Read the archive
                // projection from that same server-backed cache without a
                // duplicate `/chats/` request.
                await loadArchivedPreview(generation: expectedGeneration)
            }
            guard isCurrent(expectedGeneration) else { return }
            authoritativeLoadGeneration = expectedGeneration
            authoritativeRefreshHandler?()
        } catch {
            guard !Self.isCancellation(error), isCurrent(expectedGeneration)
            else { return }
            let remoteFailure = Self.message(for: error)
            if chats.isEmpty {
                phase = .failed
                dataOrigin = .none
                lastErrorMessage = cacheFailure.map {
                    "\($0). \(remoteFailure)"
                } ?? remoteFailure
            } else {
                phase = .content
                dataOrigin = .cache
                isShowingCachedFallback = true
                lastErrorMessage = "Показаны сохранённые чаты. \(remoteFailure)"
            }
        }

        guard isCurrent(expectedGeneration) else { return }
        isRefreshing = false
        loadTask = nil
    }

    private func loadArchivedPreview(generation expectedGeneration: UUID) async {
        do {
            let archived = try await repository.cachedChats(
                accountID: accountID,
                scope: .archive,
                limit: 3
            )
            guard isCurrent(expectedGeneration), scope == .inbox else { return }
            archivedChatsPreview = ChatListOrdering.canonicalized(
                archived,
                accountID: accountID,
                scope: .archive,
                limit: 3
            )
        } catch {
            // Archive discovery is supplemental. A cache failure must neither
            // hide inbox rows nor fabricate an archive affordance.
        }
    }

    private func isCurrent(_ expectedGeneration: UUID) -> Bool {
        !Task.isCancelled && generation == expectedGeneration
    }

    private func applyOptimistic(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) {
        var updated = chat
        switch mutation {
        case .archive:
            updated.isArchived.toggle()
        case .pin:
            updated.isPinned.toggle()
        case .mute:
            updated.isMuted.toggle()
        case .unread:
            updated.unreadCount = chat.unreadCount > 0 ? 0 : 1
        }
        commit(updated, mutation: mutation)
    }

    private func commit(
        _ updated: ChatSummary,
        mutation: ChatListMutation
    ) {
        if mutation == .archive {
            updateArchivedPreview(with: updated)
        }
        if updated.isArchived != scope.isArchived {
            chats.removeAll { $0.chatID == updated.chatID }
        } else if let index = chats.firstIndex(where: {
            $0.chatID == updated.chatID
        }) {
            chats[index] = updated
        } else {
            chats.append(updated)
        }
        chats = ChatListOrdering.sorted(chats)
        phase = chats.isEmpty ? .empty : .content
        lastErrorMessage = nil
        _ = mutation
    }

    private func restore(_ original: ChatSummary) {
        updateArchivedPreview(with: original)
        if original.isArchived != scope.isArchived {
            chats.removeAll { $0.chatID == original.chatID }
        } else if let index = chats.firstIndex(where: {
            $0.chatID == original.chatID
        }) {
            chats[index] = original
        } else {
            chats.append(original)
        }
        chats = ChatListOrdering.sorted(chats)
        phase = .content
    }

    private func updateArchivedPreview(with chat: ChatSummary) {
        archivedChatsPreview.removeAll { $0.chatID == chat.chatID }
        if chat.isArchived {
            archivedChatsPreview.append(chat)
            archivedChatsPreview = Array(
                ChatListOrdering.sorted(archivedChatsPreview).prefix(3)
            )
        }
    }

    private nonisolated static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? NexusError) == .cancelled
    }

    private static func message(for error: Error) -> String {
        NexusUserFacingError.message(for: error)
            ?? "Не удалось обновить список чатов"
    }

    private nonisolated static func globalSearchMessage(
        for error: Error
    ) -> String {
        NexusUserFacingError.message(for: error)
            ?? "Глобальный поиск недоступен. Локальные чаты сохранены."
    }
}
