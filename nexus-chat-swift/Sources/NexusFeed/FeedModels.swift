import Foundation

public enum FeedMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case forYou, subscriptions
    public var id: String { rawValue }
    public var title: String { self == .forYou ? "Для вас" : "Подписки" }
}

public enum FeedCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case technology, design, life, questions
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .technology: "Технологии"
        case .design: "Дизайн"
        case .life: "Жизнь"
        case .questions: "Вопросы"
        }
    }
}

public enum FeedPostKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case text, photoCarousel, question, poll
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .text: "Заметка"
        case .photoCarousel: "Фото"
        case .question: "Вопрос"
        case .poll: "Опрос"
        }
    }
}

public enum FeedRole: String, Codable, Sendable { case editor, owner, curator, moderator, administrator }
public struct FeedRoleAssignment: Codable, Equatable, Sendable {
    public let role: FeedRole
    public let communityID: String?
    public let category: FeedCategory?
    public init(role: FeedRole, communityID: String? = nil, category: FeedCategory? = nil) {
        self.role = role; self.communityID = communityID; self.category = category
    }
}
public struct FeedAccessGrant: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let userID: String
    public let assignment: FeedRoleAssignment
    public init(id: String = UUID().uuidString, userID: String, assignment: FeedRoleAssignment) {
        self.id = id; self.userID = userID; self.assignment = assignment
    }
}

public struct FeedContext: Equatable, Sendable {
    public let accountID: String
    public let userID: String
    public let displayName: String
    public let roles: [FeedRoleAssignment]
    public init(accountID: String, userID: String, displayName: String,
                roles: [FeedRoleAssignment] = []) {
        self.accountID = accountID; self.userID = userID
        self.displayName = displayName; self.roles = roles
    }
    public func permits(_ role: FeedRole, communityID: String?, category: FeedCategory? = nil) -> Bool {
        roles.contains {
            ($0.role == role || $0.role == .administrator || ($0.role == .owner && role != .administrator))
                && ($0.communityID == nil || $0.communityID == communityID)
                && ($0.category == nil || $0.category == category)
        }
    }
}

public struct FeedAuthor: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let subtitle: String?
    public init(id: String, name: String, subtitle: String? = nil) {
        self.id = id; self.name = name; self.subtitle = subtitle
    }
}

public struct FeedCommunity: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// References an owned file inside this account's media directory, never a
/// remote URL or an arbitrary picker/security-scoped source path.
public struct FeedMedia: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let relativePath: String
    /// Present only on an authenticated registry reference.
    public var serverRevision: String?
    public let width: Int
    public let height: Int
    public let byteCount: Int
    public let kind: FeedMediaKind
    public let durationSeconds: Double?
    public let mimeType: String?
    public let waveform: [Double]?
    public init(id: String, relativePath: String, width: Int, height: Int, byteCount: Int,
                kind: FeedMediaKind = .photo, durationSeconds: Double? = nil, mimeType: String? = nil, waveform: [Double]? = nil) {
        self.id = id; self.relativePath = relativePath
        self.width = width; self.height = height; self.byteCount = byteCount
        self.kind = kind; self.durationSeconds = durationSeconds; self.mimeType = mimeType; self.waveform = waveform
    }
    private enum CodingKeys: String, CodingKey { case id, relativePath, serverRevision, width, height, byteCount, kind, durationSeconds, mimeType, waveform }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id); relativePath = try c.decode(String.self, forKey: .relativePath)
        serverRevision = try c.decodeIfPresent(String.self, forKey: .serverRevision)
        width = try c.decode(Int.self, forKey: .width); height = try c.decode(Int.self, forKey: .height)
        byteCount = try c.decode(Int.self, forKey: .byteCount)
        kind = try c.decodeIfPresent(FeedMediaKind.self, forKey: .kind) ?? .photo
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        mimeType = try c.decodeIfPresent(String.self, forKey: .mimeType)
        waveform = try c.decodeIfPresent([Double].self, forKey: .waveform)
    }
}

/// Stable local artwork identities; these are not backend sticker IDs.
public enum FeedCommentSticker: String, CaseIterable, Codable, Sendable, Identifiable {
    case hello = "nexus-hello-v1", love = "nexus-love-v1", thanks = "nexus-thanks-v1"
    case wow = "nexus-wow-v1", celebrate = "nexus-celebrate-v1", idea = "nexus-idea-v1"
    case coffee = "nexus-coffee-v1", support = "nexus-support-v1"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .hello: "Привет!"
        case .love: "С любовью"
        case .thanks: "Спасибо!"
        case .wow: "Вот это да!"
        case .celebrate: "Ура!"
        case .idea: "Есть идея"
        case .coffee: "Пауза на кофе"
        case .support: "Я рядом"
        }
    }

    func title(locale: Locale) -> String {
        guard locale.language.languageCode?.identifier != "ru" else { return title }
        return switch self {
        case .hello: "Hello!"
        case .love: "With love"
        case .thanks: "Thank you!"
        case .wow: "Wow!"
        case .celebrate: "Hooray!"
        case .idea: "An idea"
        case .coffee: "Coffee break"
        case .support: "Here for you"
        }
    }
}

public enum FeedCommentLimits {
    public static let maximumTextLength = 2_000
    public static let maximumPhotoCount = 4
    public static let maximumSavedDrafts = 20
    public static let maximumVoiceSeconds: Double = 120
    public static let maximumVoiceBytes = 4 * 1024 * 1024
    public static let maximumWaveformSamples = 96
}

/// A bounded recording imported into this account's owned media catalogue.
public struct FeedCommentVoice: Codable, Equatable, Sendable, Identifiable {
    public let media: FeedMedia
    public let duration: Double
    public let waveform: [Double]
    public var id: String { media.id }
    public init(media: FeedMedia, duration: Double, waveform: [Double]) {
        self.media = media; self.duration = duration; self.waveform = waveform
    }
}

public typealias FeedCommentPublicationStatus = FeedPublicationStatus

public enum FeedPublicationStatus: Equatable, Sendable {
    case awaitingReceipt, acceptedUnlocated, edited, unavailable
}

public struct FeedCommentDraft: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public let postID: String
    public var body: String {
        didSet { if !oldValue.utf8.elementsEqual(body.utf8) { publicationStatus = nil } }
    }
    public var media: [FeedMedia]
    public var sticker: FeedCommentSticker?
    public var voice: FeedCommentVoice?
    public var replyToCommentID: String? {
        didSet { if oldValue != replyToCommentID { publicationStatus = nil } }
    }
    /// Issued by the active server editor. Local drafts encode only composer content.
    public var serverEditor: UUID?
    public var publicationStatus: FeedCommentPublicationStatus?
    private enum CodingKeys: String, CodingKey { case id, postID, body, media, sticker, voice, replyToCommentID }
    public init(id: String = UUID().uuidString, postID: String, body: String = "",
                media: [FeedMedia] = [], sticker: FeedCommentSticker? = nil, voice: FeedCommentVoice? = nil, replyToCommentID: String? = nil) {
        self.id = id; self.postID = postID; self.body = body; self.media = media; self.sticker = sticker; self.voice = voice; self.replyToCommentID = replyToCommentID
    }
    public var isEmpty: Bool {
        body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && media.isEmpty && sticker == nil && voice == nil && replyToCommentID == nil
    }
    var ownedMedia: [FeedMedia] { media + (voice.map { [$0.media] } ?? []) }
}

public struct FeedComment: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let postID: String
    public let author: FeedAuthor
    public var body: String
    public let createdAt: Date
    public var editedAt: Date?
    public var deletedAt: Date?
    public var reply: FeedCommentQuote?
    public var reactions: [FeedReaction]
    public var isDeleted: Bool { deletedAt != nil }
    public var serverAllowedActions: Set<String>?
    public var serverRevision: String?
    public var selectedReaction: FeedReactionKind? { reactions.first(where: \.isSelected)?.kind }
    public var media: [FeedMedia]
    public var sticker: FeedCommentSticker?
    public var voice: FeedCommentVoice?
    public init(id: String = UUID().uuidString, postID: String, author: FeedAuthor,
                body: String, createdAt: Date = Date(), media: [FeedMedia] = [],
                sticker: FeedCommentSticker? = nil, voice: FeedCommentVoice? = nil,
                reply: FeedCommentQuote? = nil, reactions: [FeedReaction] = [], editedAt: Date? = nil, deletedAt: Date? = nil) {
        self.id = id; self.postID = postID; self.author = author
        self.body = body; self.createdAt = createdAt; self.media = media; self.sticker = sticker; self.voice = voice
        self.reply = reply; self.reactions = reactions; self.editedAt = editedAt; self.deletedAt = deletedAt
    }
    var ownedMedia: [FeedMedia] { media + (voice.map { [$0.media] } ?? []) }
    private enum CodingKeys: String, CodingKey { case id, postID, author, body, createdAt, media, sticker, voice, reply, reactions, editedAt, deletedAt }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        postID = try c.decode(String.self, forKey: .postID)
        author = try c.decode(FeedAuthor.self, forKey: .author)
        body = try c.decode(String.self, forKey: .body)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        media = try c.decodeIfPresent([FeedMedia].self, forKey: .media) ?? []
        sticker = try c.decodeIfPresent(FeedCommentSticker.self, forKey: .sticker)
        voice = try c.decodeIfPresent(FeedCommentVoice.self, forKey: .voice)
        reply = try c.decodeIfPresent(FeedCommentQuote.self, forKey: .reply)
        reactions = try c.decodeIfPresent([FeedReaction].self, forKey: .reactions) ?? []
        editedAt = try c.decodeIfPresent(Date.self, forKey: .editedAt)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
    }

    /// Native forwarding currently hands off a text draft. Describe attachments
    /// honestly without exposing the account's private media paths.
    func shareExcerpt(in post: FeedPost, locale: Locale) -> String {
        let isRussian = locale.language.languageCode?.identifier == "ru"
        let postTitle = post.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = postTitle.isEmpty ? String(post.body.prefix(180)) : post.title
        var parts = [
            isRussian ? "Комментарий от \(author.name) · Nexus" : "Comment by \(author.name) · Nexus",
            (isRussian ? "Публикация \(post.author.name)" : "Post by \(post.author.name)")
                + (context.isEmpty ? "" : "\n\(context)"),
        ]
        if !body.isEmpty { parts.append(body) }
        var attachments: [String] = []
        if !media.isEmpty {
            attachments.append(isRussian ? "Фото: \(media.count)" : "Photos: \(media.count)")
        }
        if let sticker {
            attachments.append((isRussian ? "Стикер: " : "Sticker: ") + sticker.title(locale: locale))
        }
        if let voice {
            let duration = voice.duration.isFinite ? min(max(0, voice.duration), FeedCommentLimits.maximumVoiceSeconds) : 0
            let seconds = Int(duration)
            let time = String(format: "%d:%02d", seconds / 60, seconds % 60)
            attachments.append((isRussian ? "Голосовое сообщение: " : "Voice message: ") + time)
        }
        if !attachments.isEmpty {
            parts.append(attachments.joined(separator: "\n") + "\n" + (isRussian
                ? "Вложения описаны текстом; исходные файлы не прикреплены."
                : "Attachments are described as text; original files are not attached."))
        }
        return parts.joined(separator: "\n\n")
    }
}

/// Server offsets count Unicode scalars, including scalars inside one displayed grapheme.
public struct FeedServerTextEntity: Codable, Equatable, Sendable {
    public let type: String
    public let offset, length: Int
    public let url: String?
    public let userId: String?
}

/// An in-memory handle to the signed browsing window held by this account's repository.
public struct FeedCommentContinuation: Equatable, Sendable {
    public let token: UUID
    public let postRevision: String

    public init(token: UUID, postRevision: String) {
        self.token = token
        self.postRevision = postRevision
    }
}

public struct FeedCommentPage: Sendable {
    public let items: [FeedComment]
    public let next: FeedCommentContinuation?
    public let total: Int
    public let windowLimitReached: Bool

    public init(items: [FeedComment], next: FeedCommentContinuation?, total: Int, windowLimitReached: Bool) {
        self.items = items
        self.next = next
        self.total = total
        self.windowLimitReached = windowLimitReached
    }
}

public struct FeedPost: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let author: FeedAuthor
    public let community: FeedCommunity?
    public var kind: FeedPostKind
    public var category: FeedCategory
    public var title: String
    public var body: String
    public var tags: [String]
    public var media: [FeedMedia]
    public let createdAt: Date
    public var editedAt: Date?
    public var deletedAt: Date?
    public var likeCount: Int
    public var isLiked: Bool
    public var reactions: [FeedReaction]
    public var serverAllowedActions: Set<String>?
    public var selectedReaction: FeedReactionKind? { reactions.first(where: \.isSelected)?.kind }
    public var sourceName: String { community.flatMap { $0.name.isEmpty ? nil : $0.name } ?? author.name }
    public var poll: FeedPoll?
    public var isSaved: Bool
    public var isFollowingAuthor: Bool
    public var isFollowingCommunity: Bool
    public var comments: [FeedComment]
    public var acceptedAnswerID: String?
    public var isCuratorPick: Bool
    public var isRemoved: Bool
    public let isIllustrative: Bool
    public var serverTextEntities: [FeedServerTextEntity]?
    public var serverDiscussionUnavailable: Bool?
    // A server cursor cannot be restored into a different repository/session.
    public var serverPostRevision: String?
    public var commentContinuation: FeedCommentContinuation?
    var additionalDiscussionPages = 0
    public var commentWindowLimitReached = false
    public var serverCommentCount: Int?
    public var commentCount: Int { serverCommentCount ?? comments.filter { !$0.isDeleted }.count }

    public init(id: String = UUID().uuidString, author: FeedAuthor,
                community: FeedCommunity? = nil, kind: FeedPostKind = .text,
                category: FeedCategory, title: String = "", body: String,
                tags: [String] = [], media: [FeedMedia] = [], createdAt: Date = Date(),
                likeCount: Int = 0, comments: [FeedComment] = [],
                acceptedAnswerID: String? = nil, isCuratorPick: Bool = false,
                isIllustrative: Bool = false, reactions: [FeedReaction] = [], poll: FeedPoll? = nil) {
        self.id = id; self.author = author; self.community = community
        self.kind = kind; self.category = category; self.title = title
        self.body = body; self.tags = tags; self.media = media; self.createdAt = createdAt
        self.likeCount = likeCount; self.comments = comments
        self.acceptedAnswerID = acceptedAnswerID; self.isCuratorPick = isCuratorPick
        self.isIllustrative = isIllustrative
        isLiked = false; isSaved = false; isFollowingAuthor = false; isFollowingCommunity = false; isRemoved = false
        editedAt = nil; deletedAt = nil
        self.reactions = reactions.isEmpty && likeCount > 0 ? [FeedReaction(kind: .heart, count: likeCount)] : reactions
        self.poll = poll
        self.likeCount = self.reactions.first(where: { $0.kind == .heart })?.count ?? 0
        self.isLiked = self.reactions.first(where: { $0.kind == .heart })?.isSelected ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case id, author, community, kind, category, title, body, tags, media, createdAt, editedAt, deletedAt
        case likeCount, isLiked, isSaved, isFollowingAuthor, isFollowingCommunity, comments, serverTextEntities, serverDiscussionUnavailable, serverCommentCount
        case acceptedAnswerID, isCuratorPick, isRemoved, isIllustrative, reactions, poll
    }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        author = try c.decode(FeedAuthor.self, forKey: .author)
        community = try c.decodeIfPresent(FeedCommunity.self, forKey: .community)
        kind = try c.decode(FeedPostKind.self, forKey: .kind)
        category = try c.decode(FeedCategory.self, forKey: .category)
        title = try c.decode(String.self, forKey: .title)
        body = try c.decode(String.self, forKey: .body)
        tags = try c.decode([String].self, forKey: .tags)
        media = try c.decode([FeedMedia].self, forKey: .media)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        editedAt = try c.decodeIfPresent(Date.self, forKey: .editedAt)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        likeCount = try c.decode(Int.self, forKey: .likeCount)
        isLiked = try c.decode(Bool.self, forKey: .isLiked)
        reactions = try c.decodeIfPresent([FeedReaction].self, forKey: .reactions) ?? (likeCount > 0 || isLiked ? [FeedReaction(kind: .heart, count: likeCount, isSelected: isLiked)] : [])
        poll = try c.decodeIfPresent(FeedPoll.self, forKey: .poll)
        isSaved = try c.decode(Bool.self, forKey: .isSaved)
        isFollowingAuthor = try c.decode(Bool.self, forKey: .isFollowingAuthor)
        isFollowingCommunity = try c.decodeIfPresent(Bool.self, forKey: .isFollowingCommunity) ?? false
        comments = try c.decode([FeedComment].self, forKey: .comments)
        serverTextEntities = try c.decodeIfPresent([FeedServerTextEntity].self, forKey: .serverTextEntities)
        serverDiscussionUnavailable = try c.decodeIfPresent(Bool.self, forKey: .serverDiscussionUnavailable)
        serverCommentCount = try c.decodeIfPresent(Int.self, forKey: .serverCommentCount)
        acceptedAnswerID = try c.decodeIfPresent(String.self, forKey: .acceptedAnswerID)
        isCuratorPick = try c.decode(Bool.self, forKey: .isCuratorPick)
        isRemoved = try c.decode(Bool.self, forKey: .isRemoved)
        isIllustrative = try c.decode(Bool.self, forKey: .isIllustrative)
    }
}

public struct FeedDraft: Codable, Equatable, Sendable {
    public var id: String
    public var kind: FeedPostKind { didSet { if kind != oldValue { publicationStatus = nil } } }
    public var category: FeedCategory { didSet { if category != oldValue { publicationStatus = nil } } }
    public var title: String { didSet { if !title.utf8.elementsEqual(oldValue.utf8) { publicationStatus = nil } } }
    public var body: String { didSet { if !body.utf8.elementsEqual(oldValue.utf8) { publicationStatus = nil } } }
    public var tags: [String] { didSet { if !tags.elementsEqual(oldValue, by: { $0.utf8.elementsEqual($1.utf8) }) { publicationStatus = nil } } }
    public var serverEditor: UUID?
    public var publicationStatus: FeedPublicationStatus?
    private enum CodingKeys: String, CodingKey { case id, kind, category, title, body, tags, media, community, poll }
    public var media: [FeedMedia]
    public var community: FeedCommunity?
    public var poll: FeedPoll?
    public init(id: String = UUID().uuidString, kind: FeedPostKind = .text,
                category: FeedCategory = .technology, title: String = "", body: String = "",
                tags: [String] = [], media: [FeedMedia] = [], community: FeedCommunity? = nil, poll: FeedPoll? = nil) {
        self.id = id; self.kind = kind; self.category = category; self.title = title
        self.body = body; self.tags = tags; self.media = media; self.community = community; self.poll = poll
    }
    public var isEmpty: Bool {
        body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && title.isEmpty && media.isEmpty && poll == nil
    }
}

public struct FeedCollection: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var name: String
    public var postIDs: [String]
    public init(id: String = UUID().uuidString, name: String, postIDs: [String] = []) {
        self.id = id; self.name = name; self.postIDs = postIDs
    }
}

public enum FeedReportReason: String, CaseIterable, Codable, Sendable, Identifiable {
    case spam, harassment, unsafe, misinformation, other
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .spam: "Спам"
        case .harassment: "Оскорбления"
        case .unsafe: "Опасный контент"
        case .misinformation: "Недостоверная информация"
        case .other: "Другое"
        }
    }
}
public enum FeedReportStatus: String, Codable, Sendable { case open, dismissed, removed, appealed, restored }
public enum FeedModerationDecision: String, CaseIterable, Sendable {
    case dismiss, remove, restore
    public var title: String {
        switch self { case .dismiss: "Отклонить жалобу"; case .remove: "Скрыть публикацию"; case .restore: "Восстановить" }
    }
}
public struct FeedReport: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let postID: String
    public let reporterID: String
    public let reason: FeedReportReason
    public let note: String
    public let createdAt: Date
    public var status: FeedReportStatus
    public var resolutionNote: String?
    public var appealNote: String?
}
public struct FeedAuditEntry: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let postID: String
    public let reportID: String?
    public let actorID: String
    public let action: String
    public let note: String
    public let createdAt: Date
}

public struct FeedPreferences: Codable, Equatable, Sendable {
    public var interests: Set<FeedCategory> = []
    public var followedAuthorIDs: Set<String> = []
    public var followedCommunityIDs: Set<String> = []
    public var hiddenPostIDs: Set<String> = []
    public var notInterestedPostIDs: Set<String> = []
    public var blockedAuthorIDs: Set<String> = []
    public var serverBookmarks: Set<String>?
    public var recentSearches: [String] = []
    public var modeScrollAnchors: [String: String] = [:]
    public var commentScrollAnchors: [String: String] = [:]
    public init() {}
    private enum CodingKeys: String, CodingKey {
        case interests, followedAuthorIDs, followedCommunityIDs, hiddenPostIDs, notInterestedPostIDs, blockedAuthorIDs, serverBookmarks, recentSearches, modeScrollAnchors, commentScrollAnchors
    }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        interests = try c.decodeIfPresent(Set<FeedCategory>.self, forKey: .interests) ?? []
        followedAuthorIDs = try c.decodeIfPresent(Set<String>.self, forKey: .followedAuthorIDs) ?? []
        followedCommunityIDs = try c.decodeIfPresent(Set<String>.self, forKey: .followedCommunityIDs) ?? []
        hiddenPostIDs = try c.decodeIfPresent(Set<String>.self, forKey: .hiddenPostIDs) ?? []
        notInterestedPostIDs = try c.decodeIfPresent(Set<String>.self, forKey: .notInterestedPostIDs) ?? []
        blockedAuthorIDs = try c.decodeIfPresent(Set<String>.self, forKey: .blockedAuthorIDs) ?? []
        serverBookmarks = try c.decodeIfPresent(Set<String>.self, forKey: .serverBookmarks)
        recentSearches = try c.decodeIfPresent([String].self, forKey: .recentSearches) ?? []
        modeScrollAnchors = try c.decodeIfPresent([String: String].self, forKey: .modeScrollAnchors) ?? [:]
        commentScrollAnchors = try c.decodeIfPresent([String: String].self, forKey: .commentScrollAnchors) ?? [:]
    }
}
public struct FeedAccountSnapshot: Codable, Equatable, Sendable {
    public var preferences: FeedPreferences
    public var collections: [FeedCollection]
    public var reports: [FeedReport]
    public var audit: [FeedAuditEntry]
    public var draft: FeedDraft
    public var roleGrants: [FeedAccessGrant]
    public var serverPostPublicationEnabled = false
    public var hasForwardHistory = false
    private enum CodingKeys: String, CodingKey { case preferences, collections, reports, audit, draft, roleGrants }
    public init(preferences: FeedPreferences = FeedPreferences(), collections: [FeedCollection] = [],
                reports: [FeedReport] = [], audit: [FeedAuditEntry] = [], draft: FeedDraft = FeedDraft(),
                roleGrants: [FeedAccessGrant] = []) {
        self.preferences = preferences; self.collections = collections
        self.reports = reports; self.audit = audit; self.draft = draft
        self.roleGrants = roleGrants
    }
}

public struct FeedQuery: Codable, Equatable, Sendable {
    public var mode: FeedMode
    public var category: FeedCategory?
    public var search: String
    public var savedOnly: Bool
    public var collectionID: String?
    public var curatorPicksOnly: Bool
    public var authorID: String?
    public var tag: String?
    public init(mode: FeedMode = .forYou, category: FeedCategory? = nil, search: String = "",
                savedOnly: Bool = false, collectionID: String? = nil, curatorPicksOnly: Bool = false, authorID: String? = nil, tag: String? = nil) {
        self.mode = mode; self.category = category; self.search = search
        self.savedOnly = savedOnly; self.collectionID = collectionID; self.curatorPicksOnly = curatorPicksOnly; self.authorID = authorID; self.tag = tag
    }
}
public struct FeedCursor: Codable, Equatable, Sendable {
    public let value: String
    public init(_ value: String) { self.value = value }
}
public struct FeedPage: Equatable, Sendable {
    public let items: [FeedPost]
    public let nextCursor: FeedCursor?
    public let windowLimitReached: Bool
    public init(items: [FeedPost], nextCursor: FeedCursor?, windowLimitReached: Bool = false) {
        self.items = items; self.nextCursor = nextCursor; self.windowLimitReached = windowLimitReached
    }
}

public enum FeedError: Error, Equatable, LocalizedError, Sendable {
    case unavailable, featureDisabled, sessionChanged, invalidInput(String), permissionDenied, notFound, staleCursor, storage, corruptStorage
    public var errorDescription: String? {
        switch self {
        case .sessionChanged: "Сеанс изменился. Откройте ленту из текущей учётной записи."
        case .featureDisabled: "Сервер пока не включил ленту."
        case .unavailable: "Лента пока недоступна."
        case .invalidInput(let message): message
        case .permissionDenied: "Для этого действия недостаточно прав."
        case .notFound: "Публикация или подборка недоступна."
        case .staleCursor: "Лента изменилась. Обновите её, чтобы продолжить."
        case .storage: "Не удалось сохранить изменения. Повторите попытку."
        case .corruptStorage: "Локальные данные ленты не удалось прочитать. Они сохранены для восстановления."
        }
    }
}
