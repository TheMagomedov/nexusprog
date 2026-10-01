#if DEBUG
import Foundation
import NexusStories

/// Persistent stories for the explicitly isolated local lab. HTTPS upload
/// tokens satisfy StoryCreateDraft's contract but are never network resources;
/// published items expose only files copied into this lab's media directory.
actor DevelopmentLocalStoriesAPI: NexusStoriesAPI {
    enum LocalError: Error, Equatable, LocalizedError {
        case accountMismatch, damagedSnapshot, storageFull, permissionDenied
        case repliesUnavailable

        var errorDescription: String? {
            switch self {
            case .accountMismatch: "Локальные истории принадлежат другому тестовому аккаунту"
            case .damagedSnapshot: "Не удалось прочитать локальные истории"
            case .storageFull: "Локальное хранилище историй заполнено. Удалите старые истории"
            case .permissionDenied: "Нет прав на это действие с локальной историей"
            case .repliesUnavailable: "Ответы на истории пока недоступны в локальном режиме"
            }
        }
    }

    private struct Snapshot: Codable {
        var version = 1
        let accountID: String
        var seeded = false
        var stories: [Record] = []
        var uploads: [Upload] = []
    }

    private struct Record: Codable {
        let id: String
        let userID: String
        let username: String
        let displayName: String
        let mediaID: UUID?
        let kind: StoryMediaKind
        let caption: String?
        let backgroundColor: String?
        let durationSeconds: Int?
        let audience: StoryAudience
        let includedUserIDs: [String]
        let excludedUserIDs: [String]
        let createdAt: Date
        let expiresAt: Date
        var viewedByMe: Bool
        var myReaction: String?
    }

    private struct Upload: Codable {
        let id: UUID
        let fileName: String
        let kind: StoryMediaKind
        let byteCount: Int
        let createdAt: Date
    }

    private let currentUserID: String
    private let storageURL: URL
    private let mediaDirectory: URL
    private let now: @Sendable () -> Date
    private let maximumUploadBytes: Int
    private let maximumStoredMediaBytes: Int
    private let maximumStoredStories: Int
    private var seedTask: Task<StoryPage, Error>?

    init(
        currentUserID: String,
        storageURL: URL,
        now: @escaping @Sendable () -> Date = { Date() },
        maximumUploadBytes: Int = LiveNexusStoriesAPI.maximumUploadBytes,
        maximumStoredMediaBytes: Int = 400 * 1_024 * 1_024,
        maximumStoredStories: Int = 500
    ) {
        self.currentUserID = currentUserID
        self.storageURL = storageURL.standardizedFileURL
        mediaDirectory = storageURL.deletingLastPathComponent()
            .appendingPathComponent(storageURL.lastPathComponent + ".media", isDirectory: true)
            .standardizedFileURL
        self.now = now
        self.maximumUploadBytes = max(1, maximumUploadBytes)
        self.maximumStoredMediaBytes = max(1, maximumStoredMediaBytes)
        self.maximumStoredStories = max(5, maximumStoredStories)
    }

    func fetchActiveStories(limit: Int, cursor: String?) async throws -> StoryPage {
        try validateLimit(limit)
        let state = try await load()
        let date = now()
        let groups = try makeGroups(state.stories.filter { $0.expiresAt > date }, state: state)
        let offset: Int
        if let cursor {
            guard let parsed = Int(cursor), parsed >= 0, parsed <= groups.count else {
                throw StoriesContractError.invalidDraft("cursor")
            }
            offset = parsed
        } else { offset = 0 }
        let page = Array(groups.dropFirst(offset).prefix(limit))
        let next = offset + page.count
        return StoryPage(groups: page, nextCursor: next < groups.count ? String(next) : nil,
                         serverTime: date)
    }

    func fetchStories(userID: String) async throws -> StoryGroup {
        let state = try await load()
        let values = state.stories.filter { $0.userID == userID && $0.expiresAt > now() }
        guard let group = try makeGroups(values, state: state).first else {
            throw StoriesContractError.invalidIdentifier
        }
        return group
    }

    func createStory(_ draft: StoryCreateDraft) async throws -> StoryItem {
        var state = try await load()
        guard draft.audience.channelID == nil else { throw LocalError.permissionDenied }
        guard draft.audience.audience != .selected || !draft.audience.includedUserIDs.isEmpty else {
            throw StoriesContractError.invalidDraft("included_user_ids")
        }
        guard state.stories.count < maximumStoredStories else { throw LocalError.storageFull }
        let upload: Upload?
        if draft.mediaKind == .text {
            upload = nil
        } else {
            guard let token = draft.mediaURL,
                  let found = state.uploads.first(where: { tokenURL($0.id) == token }),
                  found.kind == draft.mediaKind,
                  !state.stories.contains(where: { $0.mediaID == found.id }) else {
                throw StoriesContractError.invalidDraft("media_url")
            }
            _ = try ownedMediaURL(found)
            upload = found
        }
        let date = now()
        let ownName = state.stories.first(where: { $0.userID == currentUserID })
        let record = Record(
            id: "local-story-" + UUID().uuidString.lowercased(), userID: currentUserID,
            username: ownName?.username ?? "local", displayName: ownName?.displayName ?? "Моя история",
            mediaID: upload?.id, kind: draft.mediaKind, caption: draft.caption,
            backgroundColor: draft.backgroundColor, durationSeconds: draft.durationSeconds,
            audience: draft.audience.audience, includedUserIDs: draft.audience.includedUserIDs,
            excludedUserIDs: draft.audience.excludedUserIDs, createdAt: date,
            expiresAt: date.addingTimeInterval(Double(draft.expiresInHours ?? 24) * 3_600),
            viewedByMe: true, myReaction: nil
        )
        state.stories.append(record)
        try save(state)
        return try item(record, state: state)
    }

    func uploadStoryMedia(fileURL: URL, mimeType: String) async throws -> URL {
        var state = try await load()
        let mime = mimeType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let extensions = ["image/jpeg": "jpg", "image/png": "png", "image/heic": "heic",
                          "image/heif": "heif", "image/webp": "webp", "image/gif": "gif",
                          "image/tiff": "tiff", "image/bmp": "bmp", "image/avif": "avif",
                          "video/mp4": "mp4", "video/quicktime": "mov", "video/x-m4v": "m4v"]
        guard fileURL.isFileURL, let ext = extensions[mime] else {
            throw StoriesContractError.unsupportedMedia
        }
        let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw StoriesContractError.unsupportedMedia
        }
        guard state.uploads.count < maximumStoredStories + 16 else { throw LocalError.storageFull }
        let usedBytes = state.uploads.reduce(0) { $0 + $1.byteCount }
        guard usedBytes < maximumStoredMediaBytes else { throw LocalError.storageFull }
        let byteLimit = min(maximumUploadBytes, maximumStoredMediaBytes - usedBytes)
        try prepareDirectories()
        let id = UUID()
        let name = id.uuidString.lowercased() + "." + ext
        let destination = mediaDirectory.appendingPathComponent(name)
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: destination) } }
        let count = try copyBounded(from: fileURL, to: destination, maximumBytes: byteLimit)
        let upload = Upload(id: id, fileName: name, kind: mime.hasPrefix("image/") ? .image : .video,
                            byteCount: count, createdAt: now())
        state.uploads.append(upload)
        try save(state)
        committed = true
        return tokenURL(id)
    }

    func markViewed(storyID: String) async throws {
        var state = try await load()
        let index = try index(of: storyID, in: state, requiresActive: true)
        state.stories[index].viewedByMe = true
        try save(state)
    }

    func setReaction(storyID: String, emoji: String) async throws -> StoryItem {
        let clean = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 16, clean.utf8.count <= 128,
              !clean.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw StoriesContractError.invalidDraft("emoji")
        }
        return try await updateReaction(storyID: storyID, emoji: clean)
    }

    func deleteReaction(storyID: String) async throws -> StoryItem {
        try await updateReaction(storyID: storyID, emoji: nil)
    }

    func reply(storyID: String, text: String) async throws {
        // No local MessagingStore routing contract exists for story replies.
        // Returning success would falsely claim that a chat message was sent.
        throw LocalError.repliesUnavailable
    }

    func deleteStory(storyID: String) async throws {
        var state = try await load()
        let index = try index(of: storyID, in: state)
        guard state.stories[index].userID == currentUserID else { throw LocalError.permissionDenied }
        let removedID = state.stories.remove(at: index).mediaID
        let removedUpload = state.uploads.first { $0.id == removedID }
        state.uploads.removeAll { $0.id == removedID }
        try save(state)
        if let removedUpload { removeOwnedMedia(removedUpload) }
    }

    func fetchArchivedStories(days: Int, limit: Int) async throws -> [StoryItem] {
        try validateLimit(limit)
        guard (1...30).contains(days) else { throw StoriesContractError.invalidDraft("days") }
        let state = try await load()
        let date = now()
        return try state.stories.filter {
            $0.userID == currentUserID && $0.expiresAt <= date
                && $0.expiresAt >= date.addingTimeInterval(-Double(days) * 86_400)
        }.sorted { $0.createdAt > $1.createdAt }.prefix(limit).map { try item($0, state: state) }
    }

    func fetchViewers(storyID: String, limit: Int) async throws -> [StoryOwnerSummary] {
        try validateLimit(limit)
        let state = try await load()
        let index = try index(of: storyID, in: state)
        guard state.stories[index].userID == currentUserID else { throw LocalError.permissionDenied }
        // This lab has one acting account. Its own views never invent peers.
        return []
    }

    private func updateReaction(storyID: String, emoji: String?) async throws -> StoryItem {
        var state = try await load()
        let index = try index(of: storyID, in: state, requiresActive: true)
        state.stories[index].myReaction = emoji
        try save(state)
        return try item(state.stories[index], state: state)
    }

    private func load() async throws -> Snapshot {
        try Task.checkCancellation()
        var state = try readSnapshot()
        if !state.seeded {
            if seedTask == nil {
                let api = DevelopmentPreviewStoriesAPI(currentUserID: currentUserID)
                seedTask = Task { try await api.fetchActiveStories(limit: 250, cursor: nil) }
            }
            guard let task = seedTask else { throw LocalError.damagedSnapshot }
            let page = try await task.value
            try Task.checkCancellation()
            // Other actor calls may have resumed from the same seed task first.
            state = try readSnapshot()
            if !state.seeded {
                let date = now()
                state.stories = page.groups.flatMap { group in
                    group.stories.compactMap { story -> Record? in
                        guard story.mediaKind == .text, let owner = group.owner else { return nil }
                        return Record(id: story.id, userID: owner.id, username: owner.username,
                                      displayName: owner.displayName, mediaID: nil, kind: .text,
                                      caption: story.caption, backgroundColor: story.backgroundColor,
                                      durationSeconds: nil, audience: .contacts,
                                      includedUserIDs: [], excludedUserIDs: [], createdAt: date,
                                      expiresAt: date.addingTimeInterval(86_400),
                                      viewedByMe: owner.id == currentUserID, myReaction: nil)
                    }
                }
                state.seeded = true
                try save(state)
            }
        }
        let date = now()
        let previousStoryCount = state.stories.count
        state.stories.removeAll { $0.expiresAt < date.addingTimeInterval(-30 * 86_400) }
        let referenced = Set(state.stories.compactMap(\.mediaID))
        let staleUploads = state.uploads.filter {
            !referenced.contains($0.id) && $0.createdAt < date.addingTimeInterval(-86_400)
        }
        if !staleUploads.isEmpty || state.stories.count != previousStoryCount {
            let removedIDs = Set(staleUploads.map(\.id))
            state.uploads.removeAll { removedIDs.contains($0.id) }
            try save(state)
            staleUploads.forEach(removeOwnedMedia)
        }
        return state
    }

    private func readSnapshot() throws -> Snapshot {
        guard storageURL.isFileURL, !currentUserID.isEmpty else { throw LocalError.accountMismatch }
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            return Snapshot(accountID: currentUserID)
        }
        let values = try storageURL.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true, (values.fileSize ?? .max) <= 8 * 1_024 * 1_024 else {
            throw LocalError.damagedSnapshot
        }
        let state = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: storageURL))
        guard state.accountID == currentUserID else { throw LocalError.accountMismatch }
        guard state.version == 1, state.stories.count <= maximumStoredStories,
              state.uploads.count <= maximumStoredStories + 16,
              Set(state.stories.map(\.id)).count == state.stories.count,
              Set(state.uploads.map(\.id)).count == state.uploads.count,
              state.uploads.allSatisfy({ $0.byteCount > 0 && $0.byteCount <= maximumUploadBytes }) else {
            throw LocalError.damagedSnapshot
        }
        return state
    }

    private func save(_ state: Snapshot) throws {
        try Task.checkCancellation()
        try prepareDirectories()
        let data = try JSONEncoder().encode(state)
        guard data.count <= 8 * 1_024 * 1_024 else { throw LocalError.storageFull }
        try data.write(to: storageURL, options: .atomic)
    }

    private func prepareDirectories() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: mediaDirectory.path) {
            let values = try mediaDirectory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw LocalError.damagedSnapshot
            }
        } else { try manager.createDirectory(at: mediaDirectory, withIntermediateDirectories: false) }
    }

    private func makeGroups(_ records: [Record], state: Snapshot) throws -> [StoryGroup] {
        try Dictionary(grouping: records, by: \.userID).values.map { records in
            let owner = records[0]
            return StoryGroup(owner: StoryOwnerSummary(id: owner.userID, username: owner.username,
                                                       displayName: owner.displayName),
                              sourceType: "user", stories: try records.map { try item($0, state: state) },
                              latestAt: records.map(\.createdAt).max() ?? now())
        }.sorted {
            if ($0.owner?.id == currentUserID) != ($1.owner?.id == currentUserID) {
                return $0.owner?.id == currentUserID
            }
            return $0.latestAt == $1.latestAt ? $0.id < $1.id : $0.latestAt > $1.latestAt
        }
    }

    private func item(_ record: Record, state: Snapshot) throws -> StoryItem {
        let mediaURL: URL?
        if let id = record.mediaID {
            guard let upload = state.uploads.first(where: { $0.id == id }) else {
                throw LocalError.damagedSnapshot
            }
            mediaURL = try ownedMediaURL(upload)
        } else { mediaURL = nil }
        return StoryItem(id: record.id, userID: record.userID, mediaURL: mediaURL,
                         mediaKind: record.kind, caption: record.caption,
                         backgroundColor: record.backgroundColor, durationSeconds: record.durationSeconds,
                         audience: record.audience, includedUsersCount: record.includedUserIDs.count,
                         excludedUsersCount: record.excludedUserIDs.count, createdAt: record.createdAt,
                         expiresAt: record.expiresAt, viewedByMe: record.viewedByMe,
                         viewsCount: record.viewedByMe && record.userID != currentUserID ? 1 : 0,
                         reactionsCount: record.myReaction == nil ? 0 : 1,
                         reactionCounts: record.myReaction.map { [$0: 1] } ?? [:],
                         myReaction: record.myReaction, isArchived: record.expiresAt <= now())
    }

    private func index(of id: String, in state: Snapshot, requiresActive: Bool = false) throws -> Int {
        guard let index = state.stories.firstIndex(where: { $0.id == id }),
              !requiresActive || state.stories[index].expiresAt > now() else {
            throw StoriesContractError.invalidIdentifier
        }
        return index
    }

    private func ownedMediaURL(_ upload: Upload) throws -> URL {
        let filename = upload.fileName
        guard filename == URL(fileURLWithPath: filename).lastPathComponent,
              UUID(uuidString: URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent) == upload.id else {
            throw LocalError.damagedSnapshot
        }
        let url = mediaDirectory.appendingPathComponent(filename)
        guard url.resolvingSymlinksInPath().deletingLastPathComponent() == mediaDirectory.resolvingSymlinksInPath() else {
            throw LocalError.damagedSnapshot
        }
        let directory = try mediaDirectory.resourceValues(forKeys: [.isSymbolicLinkKey])
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard directory.isSymbolicLink != true, values.isSymbolicLink != true,
              values.isRegularFile == true, values.fileSize == upload.byteCount else {
            throw LocalError.damagedSnapshot
        }
        return url
    }

    private func removeOwnedMedia(_ upload: Upload) {
        guard let url = try? ownedMediaURL(upload) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func tokenURL(_ id: UUID) -> URL {
        URL(string: "https://nexus-local-stories.invalid/" + id.uuidString.lowercased())!
    }

    private func validateLimit(_ limit: Int) throws {
        guard (1...500).contains(limit) else { throw StoriesContractError.invalidDraft("limit") }
    }

    private func copyBounded(from source: URL, to destination: URL, maximumBytes: Int) throws -> Int {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw StoriesContractError.unsupportedMedia
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var count = 0
        while let data = try input.read(upToCount: 64 * 1_024), !data.isEmpty {
            try Task.checkCancellation()
            guard data.count <= maximumBytes - count else {
                throw StoriesContractError.fileTooLarge(maxBytes: maximumBytes)
            }
            try output.write(contentsOf: data)
            count += data.count
        }
        guard count > 0 else { throw StoriesContractError.unsupportedMedia }
        try output.synchronize()
        return count
    }
}
#endif
