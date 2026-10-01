#if DEBUG
import Foundation
import NexusStories
import Testing
@testable import NexusAppFeature

@Suite("Persistent isolated local stories")
struct DevelopmentLocalStoriesTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("text publication and audience metadata survive restart; seeds are added once")
    func textAndAudiencePersist() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("stories.json")
        let api = makeAPI(url)
        let selected = try StoryAudienceDraft(audience: .selected,
                                             includedUserIDs: ["alice", "bob", "alice"],
                                             excludedUserIDs: ["muted"])
        let created = try await api.createStory(.text("Локальная история", audience: selected))
        #expect(created.audience == .selected)
        #expect(created.includedUsersCount == 2)
        #expect(created.excludedUsersCount == 1)
        #expect(created.viewsCount == 0)
        let restarted = makeAPI(url)
        let own = try await restarted.fetchStories(userID: "me")
        #expect(own.stories.filter { $0.id == "preview-story-own" }.count == 1)
        #expect(own.stories.first { $0.id == created.id } == created)
        let viewers = try await restarted.fetchViewers(storyID: created.id, limit: 10)
        #expect(viewers.isEmpty)
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let records = try #require(json["stories"] as? [[String: Any]])
        let persisted = try #require(records.first { $0["id"] as? String == created.id })
        #expect(persisted["includedUserIDs"] as? [String] == ["alice", "bob"])
        #expect(persisted["excludedUserIDs"] as? [String] == ["muted"])
        for audience in [StoryAudience.everyone, .contacts] {
            let story = try await restarted.createStory(.text("Audience", audience: .init(audience: audience)))
            #expect(story.audience == audience)
        }
    }

    @Test("photo and video uploads own bytes before picker cleanup and delete only their own copy")
    func mediaOwnershipSurvivesRestart() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("stories.json")
        let api = makeAPI(url)
        for (mime, kind) in [("image/png", StoryMediaKind.image), ("video/mp4", .video)] {
            let source = root.appendingPathComponent(UUID().uuidString)
            let bytes = Data("Local \(mime) fixture".utf8)
            try bytes.write(to: source)
            let token = try await api.uploadStoryMedia(fileURL: source, mimeType: mime)
            #expect(token.host == "nexus-local-stories.invalid")
            try FileManager.default.removeItem(at: source)
            // A restart between upload and create must retain the owned upload.
            let restarted = makeAPI(url)
            let created = try await restarted.createStory(.init(
                mediaURL: token, mediaKind: kind, caption: "Media",
                durationSeconds: kind == .video ? 7 : nil
            ))
            let local = try #require(created.mediaURL)
            #expect(local.isFileURL)
            #expect(try Data(contentsOf: local) == bytes)
            let fetched = try await makeAPI(url).fetchStories(userID: "me")
            #expect(fetched.stories.contains { $0.id == created.id && $0.mediaURL == local })
            try await restarted.deleteStory(storyID: created.id)
            #expect(!FileManager.default.fileExists(atPath: local.path))
            let afterDelete = try await makeAPI(url).fetchStories(userID: "me")
            #expect(!afterDelete.stories.contains { $0.id == created.id })
        }
    }

    @Test("expiry moves own stories to archive, then releases retained media after thirty days")
    func expiryAndArchiveRetention() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("stories.json")
        let source = root.appendingPathComponent("image.png")
        try Data([1, 2, 3]).write(to: source)
        let api = makeAPI(url)
        let token = try await api.uploadStoryMedia(fileURL: source, mimeType: "image/png")
        let story = try await api.createStory(.init(mediaURL: token, mediaKind: .image, expiresInHours: 1))
        let local = try #require(story.mediaURL)
        let expired = makeAPI(url, at: date.addingTimeInterval(3_601))
        let active = try await expired.fetchStories(userID: "me")
        #expect(!active.stories.contains { $0.id == story.id })
        let archive = try await expired.fetchArchivedStories(days: 30, limit: 100)
        #expect(archive.contains { $0.id == story.id && $0.isArchived })
        #expect(FileManager.default.fileExists(atPath: local.path))
        let pruned = makeAPI(url, at: date.addingTimeInterval(32 * 86_400))
        let old = try await pruned.fetchArchivedStories(days: 30, limit: 100)
        #expect(old.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: local.path))
    }

    @Test("view and reaction mutations are idempotent and never fabricate remote viewers")
    func viewsAndReactionsPersist() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("stories.json")
        let api = makeAPI(url)
        let peerID = "preview-story-dog"
        try await api.markViewed(storyID: peerID)
        try await api.markViewed(storyID: peerID)
        _ = try await api.setReaction(storyID: peerID, emoji: "🔥")
        let repeated = try await api.setReaction(storyID: peerID, emoji: "🔥")
        #expect(repeated.reactionCounts == ["🔥": 1])
        let replaced = try await api.setReaction(storyID: peerID, emoji: "❤️")
        #expect(replaced.reactionCounts == ["❤️": 1])
        let restarted = makeAPI(url)
        let group = try await restarted.fetchStories(userID: "preview-dog")
        let peer = try #require(group.stories.first)
        #expect(peer.viewsCount == 1)
        #expect(peer.viewedByMe)
        #expect(peer.myReaction == "❤️")
        let cleared = try await restarted.deleteReaction(storyID: peerID)
        #expect(cleared.reactionsCount == 0)
        #expect(cleared.reactionCounts.isEmpty)
        await #expect(throws: DevelopmentLocalStoriesAPI.LocalError.permissionDenied) {
            try await restarted.deleteStory(storyID: peerID)
        }
        await #expect(throws: DevelopmentLocalStoriesAPI.LocalError.permissionDenied) {
            try await restarted.fetchViewers(storyID: peerID, limit: 10)
        }
        await #expect(throws: DevelopmentLocalStoriesAPI.LocalError.repliesUnavailable) {
            try await restarted.reply(storyID: peerID, text: "No fake delivery")
        }
    }

    @Test("other accounts and external media cannot enter an isolated snapshot")
    func accountAndMediaIsolation() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("stories.json")
        let api = makeAPI(url)
        _ = try await api.createStory(.text("Private to this lab"))
        let original = try Data(contentsOf: url)
        let other = DevelopmentLocalStoriesAPI(currentUserID: "other", storageURL: url)
        await #expect(throws: DevelopmentLocalStoriesAPI.LocalError.accountMismatch) {
            try await other.fetchActiveStories(limit: 100, cursor: nil)
        }
        #expect(try Data(contentsOf: url) == original)
        await #expect(throws: StoriesContractError.invalidDraft("media_url")) {
            try await api.createStory(.init(mediaURL: URL(string: "https://example.com/private.png")!, mediaKind: .image))
        }
        await #expect(throws: DevelopmentLocalStoriesAPI.LocalError.permissionDenied) {
            try await api.createStory(.text("Channel", audience: .init(channelID: "unowned-channel")))
        }
        await #expect(throws: StoriesContractError.invalidDraft("included_user_ids")) {
            try await api.createStory(.text("Nobody selected", audience: .init(audience: .selected)))
        }
    }

    @Test("bounded upload aborts without partial owned files; total budget and story count are enforced")
    func storageCapsAndFailedCopyCleanup() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("stories.json")
        let source = root.appendingPathComponent("image.png")
        let api = DevelopmentLocalStoriesAPI(currentUserID: "me", storageURL: url,
                                             maximumUploadBytes: 8, maximumStoredMediaBytes: 8,
                                             maximumStoredStories: 6)
        try Data(repeating: 1, count: 9).write(to: source)
        await #expect(throws: StoriesContractError.fileTooLarge(maxBytes: 8)) {
            try await api.uploadStoryMedia(fileURL: source, mimeType: "image/png")
        }
        let media = root.appendingPathComponent("stories.json.media")
        #expect(try FileManager.default.contentsOfDirectory(atPath: media.path).isEmpty)
        try Data(repeating: 1, count: 8).write(to: source)
        _ = try await api.uploadStoryMedia(fileURL: source, mimeType: "image/png")
        await #expect(throws: DevelopmentLocalStoriesAPI.LocalError.storageFull) {
            try await api.uploadStoryMedia(fileURL: source, mimeType: "image/png")
        }
        let story = try await api.createStory(.text("One remaining slot"))
        await #expect(throws: DevelopmentLocalStoriesAPI.LocalError.storageFull) {
            try await api.createStory(.text("Too many"))
        }
        try await api.deleteStory(storyID: story.id)
        _ = try await api.createStory(.text("Capacity reclaimed"))
    }

    @Test("pagination is bounded and deleting the own seed never reseeds it on restart")
    func paginationAndSeedDeletion() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("stories.json")
        let api = makeAPI(url)
        let first = try await api.fetchActiveStories(limit: 2, cursor: nil)
        let second = try await api.fetchActiveStories(limit: 2, cursor: first.nextCursor)
        #expect(first.groups.count == 2)
        #expect(Set(first.groups.map(\.id)).isDisjoint(with: second.groups.map(\.id)))
        try await api.deleteStory(storyID: "preview-story-own")
        let page = try await makeAPI(url).fetchActiveStories(limit: 100, cursor: nil)
        #expect(!page.groups.contains { $0.owner?.id == "me" })
        await #expect(throws: StoriesContractError.invalidDraft("cursor")) {
            try await api.fetchActiveStories(limit: 2, cursor: "-1")
        }
    }

    @Test("corrupt snapshots remain intact and symlink imports are rejected")
    func corruptSnapshotAndSymlinks() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("stories.json")
        let invalid = Data("broken".utf8)
        try invalid.write(to: url)
        await #expect(throws: (any Error).self) {
            try await makeAPI(url).createStory(.text("Must not overwrite"))
        }
        #expect(try Data(contentsOf: url) == invalid)
        let source = root.appendingPathComponent("external.png")
        try Data([1, 2, 3]).write(to: source)
        let link = root.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        let clean = makeAPI(root.appendingPathComponent("clean.json"))
        await #expect(throws: StoriesContractError.unsupportedMedia) {
            try await clean.uploadStoryMedia(fileURL: link, mimeType: "image/png")
        }
        #expect(try Data(contentsOf: source) == Data([1, 2, 3]))
    }

    private func makeAPI(_ url: URL, at timestamp: Date? = nil) -> DevelopmentLocalStoriesAPI {
        let value = timestamp ?? date
        return DevelopmentLocalStoriesAPI(currentUserID: "me", storageURL: url, now: { value })
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
}
#endif
