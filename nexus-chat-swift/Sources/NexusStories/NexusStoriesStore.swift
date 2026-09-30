import Foundation
import Observation

@MainActor
@Observable
public final class NexusStoriesStore {
    public let currentUserID: String
    public let publishingCapabilities: StoryPublishingCapabilities
    public private(set) var phase: StoriesPhase = .idle
    public private(set) var groups: [StoryGroup] = []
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

    public init(
        currentUserID: String,
        api: any NexusStoriesAPI,
        publishingCapabilities: StoryPublishingCapabilities = .failClosed,
        now: @escaping () -> Date = Date.init
    ) {
        self.currentUserID = currentUserID.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        self.api = api
        self.publishingCapabilities = publishingCapabilities
        self.now = now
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
        guard !isLoadInFlight else { return }
        _ = await performLoad(limit: limit)
    }

    /// Supersedes an older presentation load and reports true only after this
    /// exact authoritative page was applied.
    public func reconcileAuthoritatively(limit: Int = 250) async -> Bool {
        await performLoad(limit: limit)
    }

    private func performLoad(limit: Int) async -> Bool {
        let expectedGeneration = UUID()
        loadGeneration = expectedGeneration
        isLoadInFlight = true
        let retainedContent = !groups.isEmpty
        if !retainedContent { phase = .loading }
        do {
            let page = try await api.fetchActiveStories(
                limit: limit,
                cursor: nil
            )
            try Task.checkCancellation()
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
        guard story.userID != currentUserID,
              !story.viewedByMe,
              submittedViews.insert(story.id).inserted
        else { return }
        let snapshot = story
        replaceStory(
            id: story.id,
            with: story.replacingViewed(true, incrementCount: true)
        )
        do {
            try await api.markViewed(storyID: story.id)
        } catch is CancellationError {
            submittedViews.remove(story.id)
            rollbackViewed(snapshot)
        } catch {
            submittedViews.remove(story.id)
            rollbackViewed(snapshot)
        }
    }

    public func toggleReaction(_ emoji: String, storyID: String) async {
        guard let current = story(id: storyID),
              current.userID != currentUserID,
              busyStoryIDs.insert(storyID).inserted
        else { return }
        defer { busyStoryIDs.remove(storyID) }
        do {
            let updated: StoryItem
            if current.myReaction == emoji {
                updated = try await api.deleteReaction(storyID: storyID)
            } else {
                updated = try await api.setReaction(
                    storyID: storyID,
                    emoji: emoji
                )
            }
            replaceStory(id: storyID, with: updated)
        } catch {
            setMessage(Self.errorMessage(error), isError: true)
        }
    }

    @discardableResult
    public func sendReply(_ text: String, storyID: String) async -> Bool {
        guard let current = story(id: storyID),
              current.userID != currentUserID,
              !current.isChannelStory,
              current.allowReplies,
              busyStoryIDs.insert(storyID).inserted
        else { return false }
        defer { busyStoryIDs.remove(storyID) }
        do {
            try await api.reply(storyID: storyID, text: text)
            setMessage("Ответ отправлен", isError: false)
            return true
        } catch {
            setMessage(Self.errorMessage(error), isError: true)
            return false
        }
    }

    @discardableResult
    public func publish(_ draft: StoryCreateDraft) async -> StoryItem? {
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
            let created = try await api.createStory(draft)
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
        guard mediaKind == .image || mediaKind == .video,
              !isPublishing
        else { return nil }
        isPublishing = true
        defer { isPublishing = false }
        do {
            let remoteURL = try await api.uploadStoryMedia(
                fileURL: fileURL,
                mimeType: mimeType
            )
            let draft = try StoryCreateDraft(
                mediaURL: remoteURL,
                mediaKind: mediaKind,
                caption: caption,
                durationSeconds: durationSeconds,
                muted: muted,
                coverTimeSeconds: coverTimeSeconds,
                audience: audience
            )
            let created = try await api.createStory(draft)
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
        guard canManage(story), busyStoryIDs.insert(story.id).inserted else {
            return false
        }
        defer { busyStoryIDs.remove(story.id) }
        do {
            try await api.deleteStory(storyID: story.id)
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
        if story.userID == currentUserID { return true }
        guard story.isChannelStory else { return false }
        return groups.first(where: { group in
            group.stories.contains { $0.id == story.id }
        })?.canManageChannelStories == true
    }

    public func loadArchive(days: Int = 30, limit: Int = 100) async {
        guard !isArchiveLoadInFlight else { return }
        isArchiveLoadInFlight = true
        if archivedStories.isEmpty { archivePhase = .loading }
        defer { isArchiveLoadInFlight = false }
        do {
            let values = try await api.fetchArchivedStories(
                days: days,
                limit: limit
            )
            try Task.checkCancellation()
            archivedStories = values.sorted { left, right in
                if left.createdAt != right.createdAt {
                    return left.createdAt > right.createdAt
                }
                return left.id < right.id
            }
            archivePhase = archivedStories.isEmpty ? .empty : .content
        } catch is CancellationError {
            if archivedStories.isEmpty { archivePhase = .idle }
        } catch {
            archivePhase = .failed(Self.errorMessage(error))
        }
    }

    public func loadViewers(storyID: String, limit: Int = 200) async {
        guard viewerLoadsInFlight.insert(storyID).inserted else { return }
        viewerPhaseByStoryID[storyID] = .loading
        defer { viewerLoadsInFlight.remove(storyID) }
        do {
            let values = try await api.fetchViewers(
                storyID: storyID,
                limit: limit
            )
            try Task.checkCancellation()
            viewersByStoryID[storyID] = values
            viewerPhaseByStoryID[storyID] = values.isEmpty ? .empty : .content
        } catch is CancellationError {
            viewerPhaseByStoryID[storyID] = .idle
        } catch {
            viewersByStoryID[storyID] = []
            viewerPhaseByStoryID[storyID] = .failed(Self.errorMessage(error))
        }
    }

    public func dismissMessage() {
        message = nil
        messageIsError = false
    }

    private func apply(_ page: StoryPage) {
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
        message = value
        messageIsError = isError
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
