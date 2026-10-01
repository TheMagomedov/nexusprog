import Foundation
import Testing
@testable import NexusStories

@Suite("Story account revocation", .serialized)
@MainActor
struct StoryRevocationTests {
    @Test("A suspended upload cannot create a story after account revocation")
    func revokedUploadCannotPublish() async throws {
        let api = SuspendedStoriesAPI(hold: .upload)
        let store = NexusStoriesStore(currentUserID: "me", api: api)
        let publish = Task {
            await store.uploadAndPublish(fileURL: URL(fileURLWithPath: "/tmp/local-test-image.jpg"),
                                         mimeType: "image/jpeg", mediaKind: .image)
        }
        #expect(await eventually { await api.isSuspended })
        let barrier = store.beginRevocationBarrier()
        #expect(store.isRevoked && !store.isPublishing && store.groups.isEmpty)
        var barrierFinished = false
        let join = Task { await barrier.value; barrierFinished = true }
        for _ in 0..<5 { await Task.yield() }
        #expect(!barrierFinished)
        // This adapter intentionally ignores cancellation, as a late transport
        // completion may do. Revocation must still prevent the next request.
        await api.release()
        await join.value
        #expect(await publish.value == nil)
        #expect(await api.createCount == 0)
        #expect(await api.fetchCount == 0)
        #expect(store.message == nil && store.phase == .idle)
        let draft = try StoryCreateDraft(mediaURL: URL(string: "https://nexus.test/owned.jpg")!, mediaKind: .image)
        #expect(await store.publish(draft) == nil)
        await store.load()
        #expect(await api.createCount == 0)
        #expect(await api.fetchCount == 0)
    }

    @Test("A late authoritative fetch cannot restore cleared account content")
    func revokedFetchCannotResurrect() async throws {
        let api = SuspendedStoriesAPI(hold: .fetch)
        let store = NexusStoriesStore(currentUserID: "me", api: api)
        let load = Task { await store.reconcileAuthoritatively() }
        #expect(await eventually { await api.isSuspended })
        let barrier = store.beginRevocationBarrier()
        await api.release()
        await barrier.value
        #expect(!(await load.value))
        #expect(store.groups.isEmpty && store.ownGroup == nil)
        #expect(store.phase == .idle && store.message == nil)
        #expect(!(await store.reconcileAuthoritatively()))
        #expect(await api.fetchCount == 1)
    }

    @Test("A create already in flight cannot report success or fetch account data after revoke")
    func revokedCreateCannotContinue() async throws {
        let api = SuspendedStoriesAPI(hold: .create)
        let store = NexusStoriesStore(currentUserID: "me", api: api)
        let draft = try StoryCreateDraft(mediaURL: URL(string: "https://nexus.test/owned.jpg")!, mediaKind: .image)
        let publish = Task { await store.publish(draft) }
        #expect(await eventually { await api.isSuspended })
        let barrier = store.beginRevocationBarrier()
        await api.release()
        await barrier.value
        #expect(await publish.value == nil)
        #expect(await api.createCount == 1)
        #expect(await api.fetchCount == 0)
        #expect(store.message == nil && store.groups.isEmpty && !store.isPublishing)
        #expect(!store.canManage(await api.story))
    }

    private func eventually(_ condition: @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<200 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }
}

private actor SuspendedStoriesAPI: NexusStoriesAPI {
    enum Endpoint: Sendable { case upload, fetch, create }
    let hold: Endpoint
    let story = StoryItem(id: "story", userID: "me", mediaURL: URL(string: "https://nexus.test/story.jpg"),
                          mediaKind: .image, createdAt: Date().addingTimeInterval(-30),
                          expiresAt: Date().addingTimeInterval(3_600))
    private var gate: CheckedContinuation<Void, Never>?
    private(set) var createCount = 0
    private(set) var fetchCount = 0
    var isSuspended: Bool { gate != nil }
    init(hold: Endpoint) { self.hold = hold }
    func release() { gate?.resume(); gate = nil }
    func fetchActiveStories(limit: Int, cursor: String?) async throws -> StoryPage {
        fetchCount += 1
        if hold == .fetch { await withCheckedContinuation { gate = $0 } }
        return StoryPage(groups: [group()], nextCursor: nil, serverTime: Date())
    }
    func fetchStories(userID: String) async throws -> StoryGroup { group() }
    func createStory(_ draft: StoryCreateDraft) async throws -> StoryItem {
        createCount += 1
        if hold == .create { await withCheckedContinuation { gate = $0 } }
        return story
    }
    func uploadStoryMedia(fileURL: URL, mimeType: String) async throws -> URL {
        if hold == .upload { await withCheckedContinuation { gate = $0 } }
        return URL(string: "https://nexus.test/owned.jpg")!
    }
    func markViewed(storyID: String) async throws {}
    func setReaction(storyID: String, emoji: String) async throws -> StoryItem { story }
    func deleteReaction(storyID: String) async throws -> StoryItem { story }
    func reply(storyID: String, text: String) async throws {}
    func deleteStory(storyID: String) async throws {}
    private func group() -> StoryGroup {
        StoryGroup(owner: StoryOwnerSummary(id: "me", displayName: "Я"), sourceType: "user",
                   stories: [story], latestAt: story.createdAt)
    }
}
