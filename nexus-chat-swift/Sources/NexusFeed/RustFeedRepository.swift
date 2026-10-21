import Foundation

/// The UI contract remains Swift; all Feed state, permissions, pagination and
/// durable mutations are owned by Rust. The former manifest is import-only.
public actor RustFeedRepository: FeedRepository {
    public nonisolated let context: FeedContext
    public nonisolated let storageMode: FeedStorageMode = .local
    private let transport: RustFeedTransport

    private struct Seed: Encodable {
        let schema = 1
        let accountID: String
        let ownerID: String
        let posts: [FeedPost]
        let snapshot = FeedAccountSnapshot()
        let media: [FeedMedia] = []
        let commentDrafts: [String: FeedCommentDraft] = [:]
    }
    private struct Page: Decodable { let items: [FeedPost]; let nextCursor: FeedCursor? }
    private struct MediaPath: Decodable { let path: String }

    public init(context: FeedContext, directoryURL: URL, seedPosts: [FeedPost] = []) {
        self.context = context
        let encoded = context.accountID.utf8.map { String(format: "%02x", $0) }.joined()
        let root = directoryURL.resolvingSymlinksInPath()
        let legacy = root.appendingPathComponent("account-" + encoded, isDirectory: true)
        let accountDirectory: URL
        if encoded.utf8.count > 240 {
            // A valid 128-byte identity expands to 256 hex characters, beyond
            // an APFS filename. Split only this long-ID branch reversibly.
            accountDirectory = root.appendingPathComponent("rust-account-long-" + encoded.prefix(120), isDirectory: true)
                .appendingPathComponent(String(encoded.dropFirst(120)), isDirectory: true)
        } else {
            accountDirectory = root.appendingPathComponent("rust-account-" + encoded, isDirectory: true)
        }
        let database = accountDirectory.appendingPathComponent("feed.sqlite")
        let legacyPath: Any = encoded.utf8.count + 8 <= 255 ? legacy.path : NSNull()
        // This is only the first-install fixture. Rust checks durable/legacy
        // storage first and never overlays existing user content with this seed.
        var seen = Set<String>()
        let seed = Seed(accountID: context.accountID, ownerID: context.userID,
                        posts: seedPosts.filter { seen.insert($0.id).inserted })
        let payload: Data
        do {
            let bytes = try JSONEncoder().encode(seed)
            payload = try JSONSerialization.data(withJSONObject: ["version": 1, "command": [
                "op": "document_open", "path": database.path, "legacy_directory": legacyPath,
                "context": ["accountID": context.accountID, "userID": context.userID,
                            "displayName": context.displayName, "roles": try Self.object(context.roles)],
                "seed": String(decoding: bytes, as: UTF8.self)
            ]], options: [.sortedKeys])
        } catch {
            // Invalid DTOs produce an explicit failed open, never an empty store.
            payload = Data("{}".utf8)
        }
        transport = RustFeedTransport(opening: payload)
    }

    public func loadSnapshot() async throws -> FeedAccountSnapshot {
        try await call(["op": "snapshot"])
    }

    public func page(query: FeedQuery, cursor: FeedCursor?, limit: Int) async throws -> FeedPage {
        var command: [String: Any] = ["op": "page", "query": try Self.object(query), "limit": limit]
        if let cursor { command["cursor"] = try Self.object(cursor) }
        let result: Page = try await call(command)
        return FeedPage(items: result.items, nextCursor: result.nextCursor)
    }

    public func post(id: String) async throws -> FeedPost { try await call(["op": "post", "postID": id]) }
    public func perform(_ action: FeedAction) async throws -> FeedAccountSnapshot {
        try await call(["op": "perform", "action": try Self.action(action)])
    }
    public func saveDraft(_ draft: FeedDraft) async throws {
        let _: FeedAccountSnapshot = try await call(["op": "save_draft", "draft": try Self.object(draft)])
    }
    public func loadCommentDraft(postID: String) async throws -> FeedCommentDraft {
        try await call(["op": "load_comment_draft", "postID": postID])
    }
    public func saveCommentDraft(_ draft: FeedCommentDraft) async throws {
        let _: FeedAccountSnapshot = try await call(["op": "save_comment_draft", "draft": try Self.object(draft)])
    }
    public func publish(_ draft: FeedDraft) async throws -> FeedPost {
        try await call(["op": "publish", "draft": try Self.object(draft)])
    }
    public func importPhoto(data: Data, width: Int, height: Int) async throws -> FeedMedia {
        let inspected = try RustFeedMediaInspection.photo(data: data, width: width, height: height)
        defer { inspected.removeStagingFile() }
        return try await importInspected(inspected)
    }
    public func importVoice(data: Data, waveform: [Double]) async throws -> FeedCommentVoice {
        let inspected = try RustFeedMediaInspection.voice(data: data, waveform: waveform)
        defer { inspected.removeStagingFile() }
        let media = try await importInspected(inspected)
        return FeedCommentVoice(media: media, duration: media.durationSeconds ?? 0, waveform: waveform)
    }
    public func importMedia(data: Data, kind: FeedMediaKind, mimeType: String) async throws -> FeedMedia {
        let inspected = try await RustFeedMediaInspection.media(data: data, kind: kind, mimeType: mimeType)
        defer { inspected.removeStagingFile() }
        return try await importInspected(inspected)
    }
    public func mediaURL(_ media: FeedMedia) async throws -> URL {
        let result: MediaPath = try await operation(["op": "document_media_path", "media": try Self.object(media)])
        return URL(fileURLWithPath: result.path)
    }
    public func discardUnreferencedMedia(_ media: FeedMedia) async throws {
        let _: Bool = try await operation(["op": "document_discard_media", "media": try Self.object(media)])
    }

    /// Explicit reconciliation after an unknown storage outcome. No mutation is
    /// automatically retried, so a published post cannot be duplicated.
    public func reload() async throws -> FeedAccountSnapshot {
        try await operation(["op": "document_reload"])
    }
    public func exportRecovery(to directory: URL) async throws {
        let _: Bool = try await operation(["op": "document_export", "path": directory.path])
    }
    public func close() async throws { try await transport.close() }

    private func importInspected(_ inspected: RustFeedMediaInspection) async throws -> FeedMedia {
        try Task.checkCancellation()
        return try await operation(["op": "document_import_media", "source": inspected.url.path, "media": try Self.object(inspected.media)])
    }
    private func call<T: Decodable & Sendable>(_ body: [String: Any]) async throws -> T {
        var command = body
        command["now"] = Date().timeIntervalSinceReferenceDate
        command["ids"] = ["id": UUID().uuidString, "newDraftID": UUID().uuidString, "auditID": UUID().uuidString]
        return try await operation(["op": "document_call", "command": command])
    }
    private func operation<T: Decodable & Sendable>(_ command: [String: Any]) async throws -> T {
        let request = try JSONSerialization.data(withJSONObject: command, options: [.sortedKeys])
        let response = try await transport.execute(request)
        do { return try JSONDecoder().decode(RustFeedEnvelope<T>.self, from: response).result.value }
        catch { throw FeedError.corruptStorage }
    }
    private static func object<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
    }

    private static func action(_ value: FeedAction) throws -> [String: Any] {
        var result: [String: Any]
        func optional(_ value: String?) -> Any { value.map { $0 as Any } ?? NSNull() }
        switch value {
        case let .setLike(id, value): result = ["kind": "set_like", "postID": id, "value": value]
        case let .setReaction(id, reaction): result = ["kind": "set_reaction", "postID": id, "reaction": optional(reaction?.rawValue)]
        case let .setCommentReaction(id, commentID, reaction): result = ["kind": "set_comment_reaction", "postID": id, "commentID": commentID, "reaction": optional(reaction?.rawValue)]
        case let .editComment(id, commentID, body): result = ["kind": "edit_comment", "postID": id, "commentID": commentID, "body": body]
        case let .deleteOwnComment(id, commentID): result = ["kind": "delete_own_comment", "postID": id, "commentID": commentID]
        case let .vote(id, optionID): result = ["kind": "vote", "postID": id, "optionID": optional(optionID)]
        case let .rememberSearch(text): result = ["kind": "remember_search", "text": text]
        case .clearRecentSearches: result = ["kind": "clear_recent_searches"]
        case let .setModeScrollAnchor(mode, id): result = ["kind": "set_mode_scroll_anchor", "mode": mode.rawValue, "postID": optional(id)]
        case let .setCommentScrollAnchor(id, commentID): result = ["kind": "set_comment_scroll_anchor", "postID": id, "commentID": optional(commentID)]
        case let .setSaved(id, value): result = ["kind": "set_saved", "postID": id, "value": value]
        case let .setFollowing(id, value): result = ["kind": "set_following", "authorID": id, "value": value]
        case let .setFollowingCommunity(id, value): result = ["kind": "set_following_community", "communityID": id, "value": value]
        case let .updatePost(id, title, body, tags, media):
            result = ["kind": "update_post", "postID": id, "title": title, "body": body, "tags": tags]
            if let media { result["media"] = try object(media) }
        case let .deleteOwnPost(id): result = ["kind": "delete_own_post", "postID": id]
        case let .setHidden(id, value): result = ["kind": "set_hidden", "postID": id, "value": value]
        case let .setNotInterested(id, value): result = ["kind": "set_not_interested", "postID": id, "value": value]
        case let .setBlocked(id, value): result = ["kind": "set_blocked", "authorID": id, "value": value]
        case let .setInterests(values): result = ["kind": "set_interests", "values": values.map(\.rawValue).sorted()]
        case let .addComment(id, body): result = ["kind": "add_comment", "postID": id, "body": body]
        case let .submitComment(draft): result = ["kind": "submit_comment", "draft": try object(draft)]
        case let .acceptAnswer(id, commentID): result = ["kind": "accept_answer", "postID": id, "commentID": optional(commentID)]
        case let .createCollection(name): result = ["kind": "create_collection", "name": name]
        case let .renameCollection(id, name): result = ["kind": "rename_collection", "id": id, "name": name]
        case let .deleteCollection(id): result = ["kind": "delete_collection", "id": id]
        case let .setCollectionPost(collectionID, id, included): result = ["kind": "set_collection_post", "collectionID": collectionID, "postID": id, "included": included]
        case let .setCuratorPick(id, value): result = ["kind": "set_curator_pick", "postID": id, "value": value]
        case let .report(id, reason, note): result = ["kind": "report", "postID": id, "reason": reason.rawValue, "note": note]
        case let .resolveReport(id, decision, note): result = ["kind": "resolve_report", "id": id, "decision": decision.rawValue, "note": note]
        case let .appealReport(id, note): result = ["kind": "appeal_report", "id": id, "note": note]
        case let .grantRole(userID, role, communityID, category): result = ["kind": "grant_role", "userID": userID, "role": role.rawValue, "communityID": optional(communityID), "category": optional(category?.rawValue)]
        case let .revokeRole(id): result = ["kind": "revoke_role", "grantID": id]
        }
        return result
    }
}
