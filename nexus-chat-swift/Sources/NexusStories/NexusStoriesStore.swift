import Foundation
import Observation

@MainActor
@Observable
public final class NexusStoriesStore {
    public private(set) var isRevoked = false
    public let currentUserID: String
    public let publishingCapabilities: StoryPublishingCapabilities
    public private(set) var phase: StoriesPhase = .idle
    public private(set) var groups: [StoryGroup] = []
    public private(set) var hiddenGroupIDs: Set<String>
    @ObservationIgnored private let onHiddenGroupsChange: ((Set<String>) -> Void)?

    /// Client-local presentation preference; hiding never marks a story read
    /// or claims to mute notifications on the server.
    public var visibleGroups: [StoryGroup] {
        groups.filter {
            !hiddenGroupIDs.contains($0.id)
                || (!$0.isChannel && $0.owner?.id == currentUserID)
        }
    }

    public var hiddenGroups: [StoryGroup] {
        groups.filter {
            hiddenGroupIDs.contains($0.id)
                && ($0.isChannel || $0.owner?.id != currentUserID)
        }
    }

    public func hideGroup(id: String) {
        guard !isRevoked, hiddenGroupIDs.count < 500,
              !id.isEmpty, id.utf8.count <= 512,
              let group = group(id: id),
              group.isChannel || group.owner?.id != currentUserID,
              hiddenGroupIDs.insert(id).inserted else { return }
        onHiddenGroupsChange?(hiddenGroupIDs)
    }

    public func showGroup(id: String) {
        guard !isRevoked, hiddenGroupIDs.remove(id) != nil else { return }
        onHiddenGroupsChange?(hiddenGroupIDs)
    }

    public private(set) var nextCursor: String?
    public private(set) var busyStoryIDs: Set<String> = []
    public private(set) var isPublishing = false
    public private(set) var message: String?
    public private(set) var messageIsError = false
    public private(set) var archivedStories: [StoryItem] = []
    public private(set) var archivePhase: StoriesPhase = .idle
    public private(set) var viewersByStoryID: [String: [StoryOwnerSummary]] = [:]
    public private(set) var viewerPhaseByStoryID: [String: StoriesPhase] = [:]

    private let api: any NexusStoriesAPI
    private let now: () -> Date
    private var submittedViews: Set<String> = []
    @ObservationIgnored private var loadGeneration = UUID()
    @ObservationIgnored private var isLoadInFlight = false
    @ObservationIgnored private var isArchiveLoadInFlight = false
    @ObservationIgnored private var viewerLoadsInFlight: Set<String> = []
    @ObservationIgnored private var requests: [UUID: PendingRequest] = [:]

    private struct PendingRequest: Sendable {
        let cancel: @Sendable () -> Void
        let completion: Task<Void, Never>
    }

    public init(
        currentUserID: String,
        api: any NexusStoriesAPI,
        publishingCapabilities: StoryPublishingCapabilities = .failClosed,
        hiddenGroupIDs: Set<String> = [],
        onHiddenGroupsChange: ((Set<String>) -> Void)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.currentUserID = currentUserID.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        self.api = api
        self.publishingCapabilities = publishingCapabilities
        self.hiddenGroupIDs = Set(hiddenGroupIDs.filter { !$0.isEmpty && $0.utf8.count <= 512 }.prefix(500))
        self.onHiddenGroupsChange = onHiddenGroupsChange
        self.now = now
    }

    /// Permanent account boundary. Retained views cannot restart this store.
    public func revoke() {
        guard !isRevoked else { return }
        isRevoked = true
        loadGeneration = UUID()
        for request in requests.values { request.cancel() }
        groups = []; archivedStories = []; nextCursor = nil
        hiddenGroupIDs = []
        viewersByStoryID = [:]; viewerPhaseByStoryID = [:]
        busyStoryIDs = []; submittedViews = []; viewerLoadsInFlight = []
        phase = .idle; archivePhase = .idle
        isPublishing = false; isLoadInFlight = false; isArchiveLoadInFlight = false
        message = nil; messageIsError = false
    }

    public func beginRevocationBarrier() -> Task<Void, Never> {
        let completions = requests.values.map(\.completion)
        revoke()
        return Task {
            for completion in completions { await completion.value }
        }
    }

    public var ownGroup: StoryGroup? {
        groups.first { !$0.isChannel && $0.owner?.id == currentUserID }
    }

    public func group(id: String) -> StoryGroup? {
        groups.first { $0.id == id }
    }

    public func story(id: String) -> StoryItem? {
        groups.lazy.flatMap(\.stories).first { $0.id == id }
    }

    public func load(limit: Int = 250) async {
        guard !isRevoked, !isLoadInFlight else { return }
        _ = await performLoad(limit: limit)
    }

    /// Supersedes an older presentation load and reports true only after this
    /// exact authoritative page was applied.
    public func reconcileAuthoritatively(limit: Int = 250) async -> Bool {
        await performLoad(limit: limit)
    }

    private func performLoad(limit: Int) async -> Bool {
        guard !isRevoked else { return false }
        let expectedGeneration = UUID()
        loadGeneration = expectedGeneration
        isLoadInFlight = true
        let retainedContent = !groups.isEmpty
        if !retainedContent { phase = .loading }
        do {
            let page = try await request { [api] in try await api.fetchActiveStories(
                limit: limit,
                cursor: nil
            ) }
            try ensureActive()
            guard loadGeneration == expectedGeneration else { return false }
            apply(page)
            message = nil
            messageIsError = false
            isLoadInFlight = false
            return true
        } catch is CancellationError {
            guard loadGeneration == expectedGeneration else { return false }
            if groups.isEmpty { phase = .idle }
            isLoadInFlight = false
            return false
        } catch {
            guard loadGeneration == expectedGeneration else { return false }
            let description = Self.errorMessage(error)
            if groups.isEmpty {
                phase = .failed(description)
            } else {
                phase = .content
                setMessage(description, isError: true)
            }
            isLoadInFlight = false
            return false
        }
    }

    public func markViewed(_ story: StoryItem) async {
        guard !isRevoked, story.userID != currentUserID,
              !story.viewedByMe,
              submittedViews.insert(story.id).inserted
        else { return }
        let snapshot = story
        replaceStory(
            id: story.id,
            with: story.replacingViewed(true, incrementCount: true)
        )
        do {
            try await request { [api] in try await api.markViewed(storyID: story.id) }
            try ensureActive()
        } catch is CancellationError {
            submittedViews.remove(story.id)
            rollbackViewed(snapshot)
        } catch {
            submittedViews.remove(story.id)
            rollbackViewed(snapshot)
        }
    }

    public func toggleReaction(_ emoji: String, storyID: String) async {
        guard !isRevoked, let current = story(id: storyID),
              current.userID != currentUserID,
              busyStoryIDs.insert(storyID).inserted
        else { return }
        defer { busyStoryIDs.remove(storyID) }
        do {
            let updated: StoryItem
            if current.myReaction == emoji {
                updated = try await request { [api] in try await api.deleteReaction(storyID: storyID) }
                try ensureActive()
            } else {
                updated = try await request { [api] in try await api.setReaction(
                    storyID: storyID,
                    emoji: emoji
                ) }
                try ensureActive()
            }
            replaceStory(id: storyID, with: updated)
        } catch {
            setMessage(Self.errorMessage(error), isError: true)
        }
    }

    @discardableResult
    public func sendReply(_ text: String, storyID: String) async -> Bool {
        guard !isRevoked, let current = story(id: storyID),
              current.userID != currentUserID,
              !current.isChannelStory,
              current.allowReplies,
              busyStoryIDs.insert(storyID).inserted
        else { return false }
        defer { busyStoryIDs.remove(storyID) }
        do {
            try await request { [api] in try await api.reply(storyID: storyID, text: text) }
            try ensureActive()
            setMessage("Ответ отправлен", isError: false)
            return true
        } catch {
            setMessage(Self.errorMessage(error), isError: true)
            return false
        }
    }

    @discardableResult
    public func publish(_ draft: StoryCreateDraft) async -> StoryItem? {
        guard !isRevoked else { return nil }
        guard draft.mediaKind != .text
                || publishingCapabilities.allowsTextStories
        else {
            setMessage(
                "Публикация текстовых историй пока не включена",
                isError: true
            )
            return nil
        }
        guard !isPublishing else { return nil }
        isPublishing = true
        defer { isPublishing = false }
        do {
            let created = try await request { [api] in try await api.createStory(draft) }
            try ensureActive()
            setMessage("Статус опубликован", isError: false)
            await load()
            return created
        } catch {
            setMessage(Self.errorMessage(error), isError: true)
            return nil
        }
    }

    @discardableResult
    public func uploadAndPublish(
        fileURL: URL,
        mimeType: String,
        mediaKind: StoryMediaKind,
        caption: String? = nil,
        durationSeconds: Int? = nil,
        muted: Bool = false,
        coverTimeSeconds: Double? = nil,
        audience: StoryAudienceDraft = .contacts
    ) async -> StoryItem? {
        guard !isRevoked, mediaKind == .image || mediaKind == .video,
              !isPublishing
        else { return nil }
        isPublishing = true
        defer { isPublishing = false }
        do {
            let remoteURL = try await request { [api] in try await api.uploadStoryMedia(
                fileURL: fileURL,
                mimeType: mimeType
            ) }
            try ensureActive()
            let draft = try StoryCreateDraft(
                mediaURL: remoteURL,
                mediaKind: mediaKind,
                caption: caption,
                durationSeconds: durationSeconds,
                muted: muted,
                coverTimeSeconds: coverTimeSeconds,
                audience: audience
            )
            let created = try await request { [api] in try await api.createStory(draft) }
            try ensureActive()
            setMessage("История опубликована", isError: false)
            await load()
            return created
        } catch {
            setMessage(Self.errorMessage(error), isError: true)
            return nil
        }
    }

    @discardableResult
    public func delete(_ story: StoryItem) async -> Bool {
        guard !isRevoked, canManage(story), busyStoryIDs.insert(story.id).inserted else {
            return false
        }
        defer { busyStoryIDs.remove(story.id) }
        do {
            try await request { [api] in try await api.deleteStory(storyID: story.id) }
            try ensureActive()
            groups = groups.compactMap { group in
                let stories = group.stories.filter { $0.id != story.id }
                return stories.isEmpty ? nil : group.replacingStories(stories)
            }
            phase = groups.isEmpty ? .empty : .content
            setMessage("История удалена", isError: false)
            return true
        } catch {
            setMessage(Self.errorMessage(error), isError: true)
            return false
        }
    }

    public func canManage(_ story: StoryItem) -> Bool {
        guard !isRevoked else { return false }
        if story.userID == currentUserID { return true }
        guard story.isChannelStory else { return false }
        return groups.first(where: { group in
            group.stories.contains { $0.id == story.id }
        })?.canManageChannelStories == true
    }

    public func loadArchive(days: Int = 30, limit: Int = 100) async {
        guard !isRevoked, !isArchiveLoadInFlight else { return }
        isArchiveLoadInFlight = true
        if archivedStories.isEmpty { archivePhase = .loading }
        defer { isArchiveLoadInFlight = false }
        do {
            let values = try await request { [api] in try await api.fetchArchivedStories(
                days: days,
                limit: limit
            ) }
            try ensureActive()
            archivedStories = values.sorted { left, right in
                if left.createdAt != right.createdAt {
                    return left.createdAt > right.createdAt
                }
                return left.id < right.id
            }
            archivePhase = archivedStories.isEmpty ? .empty : .content
        } catch is CancellationError {
            guard !isRevoked else { return }
            if archivedStories.isEmpty { archivePhase = .idle }
        } catch {
            guard !isRevoked else { return }
            archivePhase = .failed(Self.errorMessage(error))
        }
    }

    public func loadViewers(storyID: String, limit: Int = 200) async {
        guard !isRevoked, viewerLoadsInFlight.insert(storyID).inserted else { return }
        viewerPhaseByStoryID[storyID] = .loading
        defer { viewerLoadsInFlight.remove(storyID) }
        do {
            let values = try await request { [api] in try await api.fetchViewers(
                storyID: storyID,
                limit: limit
            ) }
            try ensureActive()
            viewersByStoryID[storyID] = values
            viewerPhaseByStoryID[storyID] = values.isEmpty ? .empty : .content
        } catch is CancellationError {
            guard !isRevoked else { return }
            viewerPhaseByStoryID[storyID] = .idle
        } catch {
            guard !isRevoked else { return }
            viewersByStoryID[storyID] = []
            viewerPhaseByStoryID[storyID] = .failed(Self.errorMessage(error))
        }
    }

    public func dismissMessage() {
        message = nil
        messageIsError = false
    }

    private func apply(_ page: StoryPage) {
        guard !isRevoked else { return }
        let reference = page.serverTime
        groups = Self.sorted(
            page.groups.compactMap { group in
                let active = group.stories.filter { $0.isActive(at: reference) }
                return active.isEmpty ? nil : group.replacingStories(active)
            },
            currentUserID: currentUserID
        )
        nextCursor = page.nextCursor
        submittedViews.formIntersection(
            Set(groups.flatMap(\.stories).filter(\.viewedByMe).map(\.id))
        )
        phase = groups.isEmpty ? .empty : .content
    }

    private func replaceStory(id: String, with story: StoryItem) {
        guard !isRevoked else { return }
        groups = groups.map { group in
            guard let index = group.stories.firstIndex(where: { $0.id == id })
            else { return group }
            var stories = group.stories
            stories[index] = story
            return group.replacingStories(stories)
        }
    }

    private func rollbackViewed(_ snapshot: StoryItem) {
        guard let current = story(id: snapshot.id) else { return }
        replaceStory(
            id: snapshot.id,
            with: current.replacingViewState(
                viewed: snapshot.viewedByMe,
                viewsCount: snapshot.viewsCount
            )
        )
    }

    private func setMessage(_ value: String, isError: Bool) {
        guard !isRevoked else { return }
        message = value
        messageIsError = isError
    }

    private func ensureActive() throws {
        try Task.checkCancellation()
        guard !isRevoked else { throw CancellationError() }
    }

    private func request<Value: Sendable>(
        _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        guard !isRevoked else { throw CancellationError() }
        try Task.checkCancellation()
        let id = UUID()
        let worker = Task {
            try Task.checkCancellation()
            return try await operation()
        }
        let completion = Task { _ = try? await worker.value }
        requests[id] = PendingRequest(cancel: { worker.cancel() }, completion: completion)
        defer { requests[id] = nil }
        let value = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        try Task.checkCancellation()
        guard !isRevoked else { throw CancellationError() }
        return value
    }

    private static func sorted(
        _ groups: [StoryGroup],
        currentUserID: String
    ) -> [StoryGroup] {
        groups.sorted { left, right in
            let leftOwn = !left.isChannel && left.owner?.id == currentUserID
            let rightOwn = !right.isChannel && right.owner?.id == currentUserID
            if leftOwn != rightOwn { return leftOwn }
            if left.hasUnviewed != right.hasUnviewed { return left.hasUnviewed }
            if left.latestAt != right.latestAt { return left.latestAt > right.latestAt }
            return left.id < right.id
        }
    }

    private static func errorMessage(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription
            ?? "Не удалось выполнить операцию с историей"
    }
}
