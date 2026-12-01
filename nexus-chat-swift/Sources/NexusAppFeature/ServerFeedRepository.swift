import Foundation
import NexusCore
import NexusDomain
import NexusFeed
import NexusNetworking
import NexusPersistence

/// The authenticated Feed handoff. A cursor can be consumed only by the
/// account and query which received it from a validated page.
actor ServerFeedRepository: ReadOnlyFeedRepository {
    nonisolated let context: FeedContext
    nonisolated let storageMode: FeedStorageMode = .serverReadOnly
    nonisolated let supportsServerInteractions: Bool
    nonisolated let supportsLocalPostDrafts: Bool
    let localDraftOwner: ServerPostDraftOwner?
    let interactionDatabase: NexusDatabase?
    var recoveringInteractions = false
    var nextInteractionOperation: String?
    var nextForwardOperation: String?
    var nextPublicationOperation: String?
    var nextPostPublicationOperation: String?
    var postEditors: [UUID: ServerPostEditor] = [:]
    var commentEditors: [UUID: ServerCommentEditor] = [:]
    private(set) var commandsEnabled = false
    let client: any NexusHTTPClient
    let accountID: AccountID
    private let mediaResources: ServerFeedMediaResources
    private var revoked = false
    private var enabled = false

    private struct Continuation {
        let cursor: String
        let query: FeedQuery
        let binding: ServerFeedBinding
    }
    private var continuations: [Continuation] = []

    private struct Discussion {
        let postID: String
        let handle: FeedCommentContinuation
        let continuation: ServerFeedComments.Continuation
        let total: Int
    }
    private var discussions: [Discussion] = []
    private var openedPosts: [String: UUID] = [:]

    init(context: FeedContext, client: any NexusHTTPClient, database: NexusDatabase? = nil,
         localDraftOwner: ServerPostDraftOwner? = nil) {
        supportsServerInteractions = database != nil
        supportsLocalPostDrafts = database != nil && localDraftOwner != nil
        self.localDraftOwner = localDraftOwner
        interactionDatabase = database
        self.context = context
        self.client = client
        accountID = AccountID(context.accountID)
        mediaResources = ServerFeedMediaResources(client: client, accountID: AccountID(context.accountID))
    }

    func revokeReadAccess() async {
        revoked = true
        openedPosts.removeAll()
        commentEditors.removeAll()
        postEditors.removeAll()
        continuations.removeAll()
        discussions.removeAll()
        enabled = false
        commandsEnabled = false
        await mediaResources.revoke()
    }

    func loadSnapshot() async throws -> FeedAccountSnapshot {
        try await checkCapability()
        if commandsEnabled, interactionDatabase != nil {
            try await recoverPendingInteractions()
        }
        return try await preferenceSnapshot()
    }

    func preferenceSnapshot() async throws -> FeedAccountSnapshot {
        let response = try await request(.get, path: "/feed/preferences")
        let validated: CheckedFeed<ServerPreferences> = try checked(response, read: .preferences)
        var snapshot = validated.body.snapshot
        snapshot.serverPostPublicationEnabled = commandsEnabled && supportsServerInteractions
        if snapshot.serverPostPublicationEnabled {
            snapshot.hasForwardHistory = try await !forwardInbox(after: nil, limit: 1).isEmpty
        }
        return snapshot
    }

    func page(query: FeedQuery, cursor: FeedCursor?, limit: Int) async throws -> FeedPage {
        try requireActive()
        guard (1...100).contains(limit), query.search.unicodeScalars.count <= 160,
              query.tag.map({ $0.unicodeScalars.count <= 40 }) ?? true,
              [query.authorID, query.collectionID].compactMap({ $0 }).allSatisfy({ UUID(uuidString: $0) != nil })
        else { throw FeedError.invalidInput("Некорректный запрос ленты.") }
        let previous = cursor.flatMap { value in continuations.first { $0.cursor == value.value && $0.query == query } }
        if cursor != nil, previous == nil { throw FeedError.staleCursor }
        if !enabled { try await checkCapability() }
        let descriptor = ServerPageRequest(query: query, limit: limit, cursor: cursor?.value)
        let response = try await request(.post, path: "/feed/page", body: Self.encode(descriptor))
        let verified: CheckedFeed<ServerFeedPage> = try checked(response,
            read: .page(descriptor, previous: previous?.binding))
        let result = try verified.body.page()
        if let next = result.nextCursor {
            guard let binding = verified.binding, UUID(uuidString: binding.account) == UUID(uuidString: context.accountID),
                  binding.nextCursor == next.value, next.value != cursor?.value, next.value.utf8.count <= 2048 else { throw FeedError.staleCursor }
            if let collision = continuations.first(where: { $0.cursor == next.value }),
               collision.query != query || collision.binding != binding { throw FeedError.staleCursor }
            continuations.removeAll { $0.cursor == next.value }
            continuations.append(.init(cursor: next.value, query: query, binding: binding))
            if continuations.count > 16 { continuations.removeFirst(continuations.count - 16) }
        }
        if let cursor { continuations.removeAll { $0.cursor == cursor.value } }
        return result
    }

    func post(id: String) async throws -> FeedPost {
        try requireActive()
        guard UUID(uuidString: id) != nil else { throw FeedError.notFound }
        let opening = UUID()
        openedPosts[id] = opening
        discussions.removeAll { $0.postID == id }
        defer { if openedPosts[id] == opening { openedPosts[id] = nil } }
        if !enabled { try await checkCapability() }
        let response = try await request(.get, path: "/feed/posts/\(id)")
        let verified: CheckedFeed<ServerPost> = try checked(response, read: .post(id))
        var post = try verified.body.post()
        guard openedPosts[id] == opening else { throw CancellationError() }
        if post.commentCount > 0 {
            do {
                let page = try await discussionPage(id: id, revision: verified.body.revision, continuation: nil)
                guard openedPosts[id] == opening else { throw CancellationError() }
                guard page.total == post.commentCount else { throw FeedError.staleCursor }
                let loaded = remember(page, id: id, revision: verified.body.revision)
                post.comments = loaded.items
                post.commentContinuation = loaded.next
                post.commentWindowLimitReached = loaded.windowLimitReached
                post.serverDiscussionUnavailable = false
            } catch is CancellationError {
                throw CancellationError()
            } catch FeedError.sessionChanged { throw FeedError.sessionChanged }
            catch FeedError.permissionDenied { throw FeedError.permissionDenied }
            catch FeedError.notFound { throw FeedError.notFound }
            catch {
                post.serverDiscussionUnavailable = true
            }
        }
        try requireActive()
        guard openedPosts[id] == opening else { throw CancellationError() }
        return post
    }

    func publishedProjection(_ body: Data, id: String) throws -> FeedPost {
        let verified: CheckedFeed<ServerPost> = try checked(body, read: .post(id))
        return try verified.body.post()
    }

    func nextComments(postID: String, after handle: FeedCommentContinuation) async throws -> FeedCommentPage {
        try requireActive()
        guard let previous = discussions.first(where: { $0.handle == handle && $0.postID == postID })
        else { throw FeedError.staleCursor }
        let page = try await discussionPage(id: postID, revision: handle.postRevision, continuation: previous.continuation)
        guard page.total == previous.total, discussions.contains(where: { $0.handle == handle }) else { throw FeedError.staleCursor }
        return remember(page, id: postID, revision: handle.postRevision)
    }

    private func discussionPage(id: String, revision: String, continuation: ServerFeedComments.Continuation?) async throws -> ServerFeedComments.Page {
        do {
            let page = try await ServerFeedComments.page(client: client, accountID: accountID, postID: id,
                                                        postRevision: revision, continuation: continuation)
            try requireActive()
            return page
        } catch NexusError.cancelled { try Task.checkCancellation(); throw FeedError.sessionChanged }
        catch NexusError.unauthenticated { throw FeedError.sessionChanged }
        catch NexusError.forbidden { throw FeedError.permissionDenied }
        catch NexusError.notFound { throw FeedError.notFound }
    }

    private func remember(_ page: ServerFeedComments.Page, id: String, revision: String) -> FeedCommentPage {
        discussions.removeAll { $0.postID == id }
        var next: FeedCommentContinuation?
        if let continuation = page.continuation {
            let handle = FeedCommentContinuation(token: UUID(), postRevision: revision)
            discussions.append(.init(postID: id, handle: handle, continuation: continuation, total: page.total))
            if discussions.count > 16 { discussions.removeFirst() }
            next = handle
        }
        return FeedCommentPage(items: page.items, next: next, total: page.total, windowLimitReached: page.windowLimitReached)
    }

    func mediaURL(_ media: FeedMedia) async throws -> URL {
        try requireActive()
        let result: URL
        do { result = try await mediaResources.resolve(media) }
        catch NexusError.unauthenticated { throw FeedError.sessionChanged }
        catch NexusError.cancelled { try Task.checkCancellation(); throw FeedError.sessionChanged }
        try requireActive()
        return result
    }

    func requireActive() throws {
        try Task.checkCancellation()
        guard !revoked, context.accountID.utf8.elementsEqual(context.userID.utf8),
              UUID(uuidString: context.accountID) != nil else { throw FeedError.permissionDenied }
    }

    func requireCommandCapability() async throws {
        try requireActive()
        if !enabled { try await checkCapability() }
        guard commandsEnabled else { throw FeedError.featureDisabled }
    }

    private func checkCapability() async throws {
        try requireActive()
        let response = try await client.send(APIRequest(method: .get, path: "/public/native-integration",
                                                        requiresAuthentication: false))
        try requireActive()
        if response.statusCode == 404 || response.statusCode == 410 {
            enabled = false
            commandsEnabled = false
            continuations.removeAll()
            discussions.removeAll()
            throw FeedError.featureDisabled
        }
        try response.requireSuccess()
        guard response.body.count <= 256 * 1024,
              let capability = try? JSONDecoder().decode(ServerFeedCapabilities.self, from: response.body),
              capability.feed.compatible else {
            enabled = false
            commandsEnabled = false
            continuations.removeAll()
            discussions.removeAll()
            throw FeedError.featureDisabled
        }
        enabled = true
        commandsEnabled = (capability.feed.command_path ?? "/feed/commands") == "/feed/commands"
    }

    private func request(_ method: HTTPMethod, path: String, body: Data? = nil) async throws -> Data {
        try requireActive()
        let response: HTTPResponse
        do {
            response = try await client.send(APIRequest(method: method, path: path,
                headers: body == nil ? [:] : ["Content-Type": "application/json"], body: body,
                allowsAuthenticationRetry: true, expectedAccountID: accountID, requiresCurrentCredentialOnResponse: true))
        } catch NexusError.unauthenticated { throw FeedError.sessionChanged }
        catch NexusError.forbidden { throw FeedError.permissionDenied }
        catch NexusError.notFound { throw FeedError.notFound }
        catch NexusError.cancelled { try Task.checkCancellation(); throw FeedError.sessionChanged }
        try requireActive()
        if response.statusCode == 404 { throw FeedError.notFound }
        if response.statusCode == 401 { throw FeedError.sessionChanged }
        if response.statusCode == 403 { throw FeedError.permissionDenied }
        if path == "/feed/page", response.statusCode == 409 || response.statusCode == 410 { throw FeedError.staleCursor }
        try response.requireSuccess()
        return response.body
    }

    private func checked<T: Decodable>(_ body: Data, read: ServerFeedRead) throws -> CheckedFeed<T> {
        let result = try FeedServerReadValidation.validate(account: context.accountID, read: Self.encode(read), response: body)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let envelope = try decoder.decode(FeedServerEnvelope<T>.self, from: result)
        guard envelope.version == 1, envelope.ok, let checked = envelope.result else {
            if envelope.error?.code == "feed_unavailable" { throw FeedError.permissionDenied }
            if envelope.error?.code == "feed_stale" { throw FeedError.staleCursor }
            if case .page(_, previous: .some) = read { throw FeedError.staleCursor }
            throw FeedError.unavailable
        }
        return checked
    }

    private static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try encoder.encode(value)
    }
}

private struct ServerFeedCapabilities: Decodable {
    let feed: Capability
    struct Capability: Decodable {
        let enabled: Bool
        let version: Int?
        let required_schema: String?
        let page_path, command_path: String?
        let visibility: String?
        let rich_text_offsets: String?
        let revision_encoding: String?
        let permissions_versioned, public_realtime_fanout, requires_client_adapter: Bool?
        let page_consistency: String?
        var compatible: Bool {
            enabled && (version ?? 1) == 1 && (required_schema ?? "0069_feed_public") == "0069_feed_public"
                && (page_path ?? "/feed/page") == "/feed/page" && (visibility ?? "authenticated_nexus") == "authenticated_nexus"
                && permissions_versioned != true && public_realtime_fanout != true && requires_client_adapter != false
                && (page_consistency ?? "fixed_order_live_authorization_not_ws_snapshot") == "fixed_order_live_authorization_not_ws_snapshot"
                && (revision_encoding ?? "decimal_string") == "decimal_string" && (rich_text_offsets ?? "unicode_code_points") == "unicode_code_points"
        }
    }
}

struct ServerFeedBinding: Codable, Equatable {
    let account: String
    let querySha256: String
    let session: String
    let fingerprint: String
    let watermark: String
    let nextCursor: String?
}

private struct ServerPageRequest: Encodable {
    let query: FeedQuery
    let limit: Int
    let cursor: String?
}

private enum ServerFeedRead: Encodable {
    case preferences, post(String), page(ServerPageRequest, previous: ServerFeedBinding?)
    enum CodingKeys: String, CodingKey { case kind, id, query, limit, requestedCursor, previous }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .preferences: try c.encode("preferences", forKey: .kind)
        case .post(let id): try c.encode("post", forKey: .kind); try c.encode(id, forKey: .id)
        case let .page(request, previous):
            try c.encode("page", forKey: .kind)
            try c.encode(request.query, forKey: .query)
            try c.encode(request.limit, forKey: .limit)
            try c.encode(request.cursor, forKey: .requestedCursor)
            try c.encode(previous, forKey: .previous)
        }
    }
}

struct FeedServerEnvelope<Body: Decodable>: Decodable {
    struct Failure: Decodable { let code: String }
    let version: Int
    let ok: Bool
    let result: CheckedFeed<Body>?
    let error: Failure?
}

struct CheckedFeed<Body: Decodable>: Decodable {
    let body: Body
    let binding: ServerFeedBinding?
}

private struct ServerPreferences: Decodable {
    struct Collection: Decodable {
        let collectionId: String
        let name: String
        let postIds: [String]
        let deletedAt: String?
    }
    let interests: Set<FeedCategory>?
    let followedAuthors, followedCommunities, hidden, notInterested, blockedAuthors, bookmarks: Set<String>?
    let collections: [Collection]?
    var snapshot: FeedAccountSnapshot {
        var p = FeedPreferences()
        p.interests = interests ?? []
        p.followedAuthorIDs = Set((followedAuthors ?? []).map { $0.lowercased() })
        p.followedCommunityIDs = Set((followedCommunities ?? []).map { $0.lowercased() })
        p.hiddenPostIDs = Set((hidden ?? []).map { $0.lowercased() })
        p.notInterestedPostIDs = Set((notInterested ?? []).map { $0.lowercased() })
        p.blockedAuthorIDs = Set((blockedAuthors ?? []).map { $0.lowercased() })
        p.serverBookmarks = Set((bookmarks ?? []).map { $0.lowercased() })
        return FeedAccountSnapshot(preferences: p, collections: (collections ?? []).filter { $0.deletedAt == nil }.map {
            FeedCollection(id: $0.collectionId.lowercased(), name: $0.name, postIDs: $0.postIds.map { $0.lowercased() })
        })
    }
}

private struct ServerFeedPage: Decodable {
    let items: [ServerPost]
    let nextCursor: String?
    let windowLimitReached: Bool
    func page() throws -> FeedPage {
        FeedPage(items: try items.map { try $0.post() }, nextCursor: nextCursor.map(FeedCursor.init),
                 windowLimitReached: windowLimitReached)
    }
}

private struct ServerPost: Decodable {
    struct Counters: Decodable { let comments: String; let reactions: [String: String] }
    struct Viewer: Decodable { let reaction: FeedReactionKind?; let saved, followingAuthor, followingCommunity: Bool?; let allowedActions: [String]? }
    struct Poll: Decodable {
        struct Option: Decodable { let optionId, text, count: String }
        let pollId, question: String
        let options: [Option]
        let selectedOptionId: String?
    }
    let postId, revision, title, createdAt: String
    let editedAt, communityId, acceptedAnswerId: String?
    let kind: FeedPostKind
    let category: FeedCategory
    let author: ServerFeedActor
    let body: ServerFeedRichText
    let tags: [String]
    let media: [ServerFeedMedia]
    let poll: Poll?
    let isCuratorPick: Bool
    let counters: Counters
    let viewer: Viewer

    func post() throws -> FeedPost {
        let reactions = try FeedReactionKind.allCases.compactMap { kind -> FeedReaction? in
            guard let value = counters.reactions[kind.rawValue] else { return nil }
            let count = try ServerFeedValues.count(value)
            return count > 0 || viewer.reaction == kind ? FeedReaction(kind: kind, count: count, isSelected: viewer.reaction == kind) : nil
        }
        let files = try media.map { try $0.media() }
        let vote = try poll.map { value in
            FeedPoll(id: value.pollId, question: value.question, options: try value.options.map {
                FeedPollOption(id: $0.optionId, text: $0.text, voteCount: try ServerFeedValues.count($0.count))
            }, selectedOptionID: value.selectedOptionId)
        }
        let community = communityId.map { FeedCommunity(id: $0.lowercased(), name: author.kind == "channel" && $0.lowercased() == author.actorId.lowercased() ? author.displayName : "") }
        var result = FeedPost(id: postId.lowercased(), author: author.author,
                              community: community, kind: kind, category: category, title: title, body: body.text, tags: tags,
                              media: files, createdAt: try ServerFeedValues.date(createdAt), acceptedAnswerID: acceptedAnswerId?.lowercased(),
                              isCuratorPick: isCuratorPick, reactions: reactions, poll: vote)
        result.serverPostRevision = revision
        result.editedAt = try editedAt.map(ServerFeedValues.date)
        result.serverTextEntities = body.entities ?? []
        result.serverCommentCount = try ServerFeedValues.count(counters.comments)
        result.serverAllowedActions = viewer.allowedActions.map(Set.init)
        result.isSaved = viewer.saved ?? false
        result.isFollowingAuthor = viewer.followingAuthor ?? false
        result.isFollowingCommunity = viewer.followingCommunity ?? false
        return result
    }

}

struct ServerFeedActor: Decodable {
    let actorId, displayName: String
    let kind: String?
    var author: FeedAuthor { .init(id: actorId.lowercased(), name: displayName) }
}

struct ServerFeedRichText: Decodable {
    let text: String
    let entities: [FeedServerTextEntity]?
}

struct ServerFeedMedia: Decodable {
    let documentId, revision, mimeType, byteSize, downloadPath: String
    let kind: FeedMediaKind
    let width, height, durationMs: Int?

    func media() throws -> FeedMedia {
        var result = FeedMedia(id: documentId, relativePath: downloadPath, width: width ?? 0, height: height ?? 0,
            byteCount: try ServerFeedValues.count(byteSize), kind: kind, durationSeconds: durationMs.map { Double($0) / 1000 }, mimeType: mimeType)
        result.serverRevision = revision
        return result
    }
}

enum ServerFeedValues {
    static func count(_ value: String) throws -> Int {
        guard let count = Int(value), count >= 0 else { throw FeedError.unavailable }
        return count
    }

    static func date(_ value: String) throws -> Date {
        let decoder = ISO8601DateFormatter()
        decoder.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = decoder.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        else { throw FeedError.unavailable }
        return date
    }
}
