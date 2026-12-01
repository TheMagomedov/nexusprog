import Foundation

public enum FeedStorageMode: Equatable, Sendable { case local, serverReadOnly, unavailable }
public enum FeedAction: Sendable {
    case setLike(postID: String, value: Bool)
    case setReaction(postID: String, reaction: FeedReactionKind?)
    case setCommentReaction(postID: String, commentID: String, reaction: FeedReactionKind?)
    case editComment(postID: String, commentID: String, body: String)
    case deleteOwnComment(postID: String, commentID: String)
    case vote(postID: String, optionID: String?)
    case rememberSearch(String)
    case clearRecentSearches
    case setModeScrollAnchor(mode: FeedMode, postID: String?)
    case setCommentScrollAnchor(postID: String, commentID: String?)
    case setSaved(postID: String, value: Bool)
    case setFollowing(authorID: String, value: Bool)
    case setFollowingCommunity(communityID: String, value: Bool)
    case updatePost(postID: String, title: String, body: String, tags: [String], media: [FeedMedia]? = nil)
    case deleteOwnPost(postID: String)
    case setHidden(postID: String, value: Bool)
    case setNotInterested(postID: String, value: Bool)
    case setBlocked(authorID: String, value: Bool)
    case setInterests(Set<FeedCategory>)
    case addComment(postID: String, body: String)
    case submitComment(FeedCommentDraft)
    case acceptAnswer(postID: String, commentID: String?)
    case createCollection(name: String)
    case renameCollection(id: String, name: String)
    case deleteCollection(id: String)
    case setCollectionPost(collectionID: String, postID: String, included: Bool)
    case setCuratorPick(postID: String, value: Bool)
    case report(postID: String, reason: FeedReportReason, note: String)
    case resolveReport(id: String, decision: FeedModerationDecision, note: String)
    case appealReport(id: String, note: String)
    case grantRole(userID: String, role: FeedRole, communityID: String?, category: FeedCategory? = nil)
    case revokeRole(grantID: String)
}

/// Server adapters must enforce the same identity, mutation and permission
/// boundaries. There is deliberately no speculative HTTP endpoint here.
public protocol FeedRepository: Sendable {
    var context: FeedContext { get }
    var storageMode: FeedStorageMode { get }
    nonisolated var supportsServerInteractions: Bool { get }
    nonisolated var supportsLocalPostDrafts: Bool { get }
    func loadSnapshot() async throws -> FeedAccountSnapshot
    func page(query: FeedQuery, cursor: FeedCursor?, limit: Int) async throws -> FeedPage
    func post(id: String) async throws -> FeedPost
    func nextComments(postID: String, after: FeedCommentContinuation) async throws -> FeedCommentPage
    func revokeReadAccess() async
    func perform(_ action: FeedAction) async throws -> FeedAccountSnapshot
    func openPostDraft() async throws -> FeedDraft
    func discardPostDraft(_ draft: FeedDraft) async throws
    func saveDraft(_ draft: FeedDraft) async throws
    func loadCommentDraft(postID: String) async throws -> FeedCommentDraft
    func saveCommentDraft(_ draft: FeedCommentDraft) async throws
    func publish(_ draft: FeedDraft) async throws -> FeedPost
    func importPhoto(data: Data, width: Int, height: Int) async throws -> FeedMedia
    func importVoice(data: Data, waveform: [Double]) async throws -> FeedCommentVoice
    func importMedia(data: Data, kind: FeedMediaKind, mimeType: String) async throws -> FeedMedia
    func mediaURL(_ media: FeedMedia) async throws -> URL
    func discardUnreferencedMedia(_ media: FeedMedia) async throws
}

public struct FeedUnavailableRepository: ReadOnlyFeedRepository {
    public let context: FeedContext
    public let storageMode: FeedStorageMode = .unavailable
    public init(context: FeedContext) { self.context = context }
    public func loadSnapshot() async throws -> FeedAccountSnapshot { throw FeedError.unavailable }
    public func page(query: FeedQuery, cursor: FeedCursor?, limit: Int) async throws -> FeedPage { throw FeedError.unavailable }
    public func post(id: String) async throws -> FeedPost { throw FeedError.unavailable }
}

public protocol ReadOnlyFeedRepository: FeedRepository {}

public extension ReadOnlyFeedRepository {
    func perform(_ action: FeedAction) async throws -> FeedAccountSnapshot { throw FeedError.unavailable }
    func saveDraft(_ draft: FeedDraft) async throws { throw FeedError.unavailable }
    func loadCommentDraft(postID: String) async throws -> FeedCommentDraft { throw FeedError.unavailable }
    func saveCommentDraft(_ draft: FeedCommentDraft) async throws { throw FeedError.unavailable }
    func publish(_ draft: FeedDraft) async throws -> FeedPost { throw FeedError.unavailable }
    func importPhoto(data: Data, width: Int, height: Int) async throws -> FeedMedia { throw FeedError.unavailable }
    func importVoice(data: Data, waveform: [Double]) async throws -> FeedCommentVoice { throw FeedError.unavailable }
    func mediaURL(_ media: FeedMedia) async throws -> URL { throw FeedError.unavailable }
    func discardUnreferencedMedia(_ media: FeedMedia) async throws { throw FeedError.unavailable }
}

public extension FeedRepository {
    nonisolated var supportsServerInteractions: Bool { false }
    nonisolated var supportsLocalPostDrafts: Bool { false }
    func openPostDraft() async throws -> FeedDraft { throw FeedError.unavailable }
    func discardPostDraft(_ draft: FeedDraft) async throws { throw FeedError.unavailable }

    func nextComments(postID: String, after: FeedCommentContinuation) async throws -> FeedCommentPage {
        throw FeedError.staleCursor
    }

    func revokeReadAccess() async {}
    func importMedia(data: Data, kind: FeedMediaKind, mimeType: String) async throws -> FeedMedia {
        throw FeedError.unavailable
    }
}
