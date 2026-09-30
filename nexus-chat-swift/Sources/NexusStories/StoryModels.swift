import Foundation

public enum StoryMediaKind: String, CaseIterable, Codable, Sendable {
    case text
    case image
    case video

    init(wireValue: String) throws {
        switch wireValue.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        {
        case "text": self = .text
        case "image", "photo": self = .image
        case "video": self = .video
        default: throw StoriesContractError.malformedResponse
        }
    }
}

public enum StoryAudience: String, CaseIterable, Codable, Sendable {
    case everyone = "public"
    case contacts
    case closeFriends = "close_friends"
    case selected

    init(wireValue: String?) {
        switch wireValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        {
        case "public", "everyone", "global": self = .everyone
        case "close_friends", "closefriends": self = .closeFriends
        case "selected", "only_selected", "selected_contacts": self = .selected
        default: self = .contacts
        }
    }
}

/// Product rollout gates for story publishing surfaces. A route existing in
/// the API is not, by itself, permission to expose its composer in production.
public struct StoryPublishingCapabilities: Equatable, Sendable {
    public let allowsTextStories: Bool

    public init(allowsTextStories: Bool = false) {
        self.allowsTextStories = allowsTextStories
    }

    public static let failClosed = Self()
}

public struct StoryAudienceDraft: Equatable, Sendable {
    public let audience: StoryAudience
    public let includedUserIDs: [String]
    public let excludedUserIDs: [String]
    public let channelID: String?

    public init(
        audience: StoryAudience = .contacts,
        includedUserIDs: [String] = [],
        excludedUserIDs: [String] = [],
        channelID: String? = nil
    ) throws {
        guard audience != .closeFriends else {
            throw StoriesContractError.invalidDraft("audience")
        }
        self.audience = audience
        self.includedUserIDs = try Self.cleanIDs(includedUserIDs)
        self.excludedUserIDs = try Self.cleanIDs(excludedUserIDs)
        let channel = channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let channel, !channel.isEmpty {
            guard channel.utf8.count <= 512 else {
                throw StoriesContractError.invalidDraft("channel_id")
            }
            self.channelID = channel
        } else {
            self.channelID = nil
        }
    }

    public static let contacts = Self(contactsOnly: ())

    private init(contactsOnly: Void) {
        audience = .contacts
        includedUserIDs = []
        excludedUserIDs = []
        channelID = nil
    }

    private static func cleanIDs(_ values: [String]) throws -> [String] {
        guard values.count <= 200 else {
            throw StoriesContractError.invalidDraft("audience")
        }
        var seen = Set<String>()
        var result: [String] = []
        for value in values {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.utf8.count <= 512,
                  !clean.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0)
                  })
            else { throw StoriesContractError.invalidDraft("audience") }
            if seen.insert(clean).inserted { result.append(clean) }
        }
        return result
    }
}

public struct StoryOwnerSummary: Identifiable, Equatable, Sendable {
    public let id: String
    public let username: String
    public let displayName: String
    public let avatarURL: URL?

    public init(
        id: String,
        username: String = "",
        displayName: String,
        avatarURL: URL? = nil
    ) {
        self.id = id
        self.username = username
        self.displayName = displayName
        self.avatarURL = avatarURL
    }
}

public struct StoryChannelInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let avatarURL: URL?
    public let isPublic: Bool
    public let canPublish: Bool

    public init(
        id: String,
        title: String,
        avatarURL: URL? = nil,
        isPublic: Bool = true,
        canPublish: Bool = false
    ) {
        self.id = id
        self.title = title
        self.avatarURL = avatarURL
        self.isPublic = isPublic
        self.canPublish = canPublish
    }

    public var displayTitle: String {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Канал" : clean
    }
}

public struct StoryItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let userID: String
    public let channelID: String?
    public let sourceType: String
    public let channelTitle: String?
    public let channelAvatarURL: URL?
    public let mediaURL: URL?
    public let mediaKind: StoryMediaKind
    public let caption: String?
    public let backgroundColor: String?
    public let durationSeconds: Int?
    public let audience: StoryAudience
    public let includedUsersCount: Int
    public let excludedUsersCount: Int
    public let createdAt: Date
    public let expiresAt: Date?
    public let viewedByMe: Bool
    public let viewsCount: Int
    public let reactionsCount: Int
    public let reactionCounts: [String: Int]
    public let myReaction: String?
    public let allowReplies: Bool
    public let allowSharing: Bool
    public let isPinnedToProfile: Bool
    public let isArchived: Bool

    public init(
        id: String,
        userID: String,
        channelID: String? = nil,
        sourceType: String = "user",
        channelTitle: String? = nil,
        channelAvatarURL: URL? = nil,
        mediaURL: URL? = nil,
        mediaKind: StoryMediaKind,
        caption: String? = nil,
        backgroundColor: String? = nil,
        durationSeconds: Int? = nil,
        audience: StoryAudience = .contacts,
        includedUsersCount: Int = 0,
        excludedUsersCount: Int = 0,
        createdAt: Date,
        expiresAt: Date?,
        viewedByMe: Bool = false,
        viewsCount: Int = 0,
        reactionsCount: Int = 0,
        reactionCounts: [String: Int] = [:],
        myReaction: String? = nil,
        allowReplies: Bool = true,
        allowSharing: Bool = true,
        isPinnedToProfile: Bool = false,
        isArchived: Bool = false
    ) {
        self.id = id
        self.userID = userID
        self.channelID = channelID
        self.sourceType = sourceType
        self.channelTitle = channelTitle
        self.channelAvatarURL = channelAvatarURL
        self.mediaURL = mediaURL
        self.mediaKind = mediaKind
        self.caption = caption
        self.backgroundColor = backgroundColor
        self.durationSeconds = durationSeconds
        self.audience = audience
        self.includedUsersCount = max(0, includedUsersCount)
        self.excludedUsersCount = max(0, excludedUsersCount)
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.viewedByMe = viewedByMe
        self.viewsCount = max(0, viewsCount)
        self.reactionsCount = max(0, reactionsCount)
        self.reactionCounts = reactionCounts.filter { $0.value > 0 }
        self.myReaction = myReaction
        self.allowReplies = allowReplies
        self.allowSharing = allowSharing
        self.isPinnedToProfile = isPinnedToProfile
        self.isArchived = isArchived
    }

    public var isChannelStory: Bool {
        sourceType == "channel" || channelID != nil
    }

    public func isActive(at date: Date = .now) -> Bool {
        !isArchived && (expiresAt.map { $0 > date } ?? true)
    }

    public var effectiveDuration: Duration {
        let fallback = mediaKind == .video ? 30 : 7
        return .seconds(max(3, min(durationSeconds ?? fallback, 30)))
    }

    func replacingViewed(_ viewed: Bool, incrementCount: Bool) -> Self {
        replacingViewState(
            viewed: viewed,
            viewsCount: incrementCount ? viewsCount + 1 : viewsCount
        )
    }

    func replacingViewState(viewed: Bool, viewsCount: Int) -> Self {
        Self(
            id: id, userID: userID, channelID: channelID,
            sourceType: sourceType, channelTitle: channelTitle,
            channelAvatarURL: channelAvatarURL, mediaURL: mediaURL,
            mediaKind: mediaKind, caption: caption,
            backgroundColor: backgroundColor,
            durationSeconds: durationSeconds, audience: audience,
            includedUsersCount: includedUsersCount,
            excludedUsersCount: excludedUsersCount, createdAt: createdAt,
            expiresAt: expiresAt, viewedByMe: viewed,
            viewsCount: viewsCount,
            reactionsCount: reactionsCount, reactionCounts: reactionCounts,
            myReaction: myReaction, allowReplies: allowReplies,
            allowSharing: allowSharing,
            isPinnedToProfile: isPinnedToProfile, isArchived: isArchived
        )
    }
}

public struct StoryGroup: Identifiable, Equatable, Sendable {
    public let owner: StoryOwnerSummary?
    public let sourceType: String
    public let channel: StoryChannelInfo?
    public let stories: [StoryItem]
    public let latestAt: Date

    public init(
        owner: StoryOwnerSummary?,
        sourceType: String,
        channel: StoryChannelInfo? = nil,
        stories: [StoryItem],
        latestAt: Date
    ) {
        self.owner = owner
        self.sourceType = sourceType
        self.channel = channel
        self.stories = stories.sorted { $0.createdAt < $1.createdAt }
        self.latestAt = latestAt
    }

    public var id: String {
        if let channel { return "channel:\(channel.id)" }
        return owner?.id ?? ""
    }

    public var isChannel: Bool { sourceType == "channel" || channel != nil }
    public var canManageChannelStories: Bool { channel?.canPublish == true }
    public var hasUnviewed: Bool { stories.contains { !$0.viewedByMe } }
    /// Starts at the first unseen item and falls back to the newest story once
    /// the whole group has been viewed.
    public var initialViewerIndex: Int {
        stories.firstIndex(where: { !$0.viewedByMe })
            ?? max(0, stories.count - 1)
    }
    public var displayTitle: String {
        if let channel { return channel.displayTitle }
        return owner?.displayName ?? "Пользователь"
    }
    public var displayAvatarURL: URL? { channel?.avatarURL ?? owner?.avatarURL }

    func replacingStories(_ value: [StoryItem]) -> Self {
        let latest = value.map(\.createdAt).max() ?? latestAt
        return Self(
            owner: owner, sourceType: sourceType, channel: channel,
            stories: value, latestAt: latest
        )
    }
}

public struct StoryPage: Equatable, Sendable {
    public let groups: [StoryGroup]
    public let nextCursor: String?
    public let serverTime: Date

    public init(groups: [StoryGroup], nextCursor: String?, serverTime: Date) {
        self.groups = groups
        self.nextCursor = nextCursor
        self.serverTime = serverTime
    }
}

public struct StoryNormalizedFrame: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) throws {
        guard [x, y, width, height].allSatisfy(\.isFinite),
              x >= 0, y >= 0, width > 0, height > 0,
              x + width <= 1.000_001, y + height <= 1.000_001
        else { throw StoriesContractError.invalidDraft("overlays") }
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct StoryOverlay: Codable, Equatable, Sendable {
    public let id: String
    public let kind: String
    public let normalizedFrame: StoryNormalizedFrame
    public let rotation: Double
    public let scale: Double
    public let zIndex: Int

    public init(
        id: String,
        kind: String,
        normalizedFrame: StoryNormalizedFrame,
        rotation: Double = 0,
        scale: Double = 1,
        zIndex: Int = 0
    ) throws {
        let cleanID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanKind = kind.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, !cleanKind.isEmpty,
              rotation.isFinite, scale.isFinite, scale > 0
        else { throw StoriesContractError.invalidDraft("overlays") }
        self.id = cleanID
        self.kind = cleanKind
        self.normalizedFrame = normalizedFrame
        self.rotation = rotation
        self.scale = scale
        self.zIndex = zIndex
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, rotation, scale
        case normalizedFrame = "normalized_frame"
        case zIndex = "z_index"
    }
}

public struct StoryCreateDraft: Equatable, Sendable {
    public let mediaURL: URL?
    public let mediaKind: StoryMediaKind
    public let caption: String?
    public let backgroundColor: String?
    public let durationSeconds: Int?
    public let muted: Bool
    public let coverTimeSeconds: Double?
    public let expiresInHours: Int?
    public let profilePermanent: Bool
    public let pinToProfile: Bool
    public let allowReplies: Bool
    public let allowSharing: Bool
    public let overlays: [StoryOverlay]
    public let audience: StoryAudienceDraft

    public init(
        mediaURL: URL? = nil,
        mediaKind: StoryMediaKind,
        caption: String? = nil,
        backgroundColor: String? = nil,
        durationSeconds: Int? = nil,
        muted: Bool = false,
        coverTimeSeconds: Double? = nil,
        expiresInHours: Int? = 24,
        profilePermanent: Bool = false,
        pinToProfile: Bool = false,
        allowReplies: Bool = true,
        allowSharing: Bool = true,
        overlays: [StoryOverlay] = [],
        audience: StoryAudienceDraft = .contacts
    ) throws {
        let cleanCaption = Self.clean(caption)
        let cleanColor = Self.clean(backgroundColor)
        if mediaKind == .text {
            guard let cleanCaption, !cleanCaption.isEmpty,
                  cleanCaption.unicodeScalars.count <= 512, mediaURL == nil
            else { throw StoriesContractError.invalidDraft("caption") }
        } else {
            guard let mediaURL, Self.isHTTPS(mediaURL),
                  (cleanCaption?.unicodeScalars.count ?? 0) <= 512
            else { throw StoriesContractError.invalidDraft("media_url") }
        }
        if let durationSeconds {
            guard mediaKind == .video, (3...30).contains(durationSeconds) else {
                throw StoriesContractError.invalidDraft("duration_seconds")
            }
        }
        if let expiresInHours, !(1...48).contains(expiresInHours) {
            throw StoriesContractError.invalidDraft("expires_in_hours")
        }
        guard !muted, coverTimeSeconds == nil, !profilePermanent,
              !pinToProfile, allowReplies, allowSharing, overlays.isEmpty
        else {
            throw StoriesContractError.invalidDraft("unsupported_options")
        }
        if let cleanColor {
            let pattern = /^#[0-9A-Fa-f]{6}$/
            guard cleanColor.wholeMatch(of: pattern) != nil else {
                throw StoriesContractError.invalidDraft("background_color")
            }
        }

        self.mediaURL = mediaURL
        self.mediaKind = mediaKind
        self.caption = cleanCaption
        self.backgroundColor = cleanColor
        self.durationSeconds = durationSeconds
        self.muted = muted
        self.coverTimeSeconds = coverTimeSeconds
        self.expiresInHours = expiresInHours
        self.profilePermanent = false
        self.pinToProfile = false
        self.allowReplies = allowReplies
        self.allowSharing = allowSharing
        self.overlays = overlays
        self.audience = audience
    }

    public static func text(
        _ value: String,
        backgroundColor: String = "#166FD9",
        audience: StoryAudienceDraft = .contacts
    ) throws -> Self {
        try Self(
            mediaKind: .text,
            caption: value,
            backgroundColor: backgroundColor,
            audience: audience
        )
    }

    private static func clean(_ value: String?) -> String? {
        let clean = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean?.isEmpty == false ? clean : nil
    }

    private static func isHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host != nil
    }
}

public enum StoriesPhase: Equatable, Sendable {
    case idle
    case loading
    case content
    case empty
    case failed(String)
}

public enum StoriesContractError: Error, Equatable, Sendable {
    case invalidIdentifier
    case invalidDraft(String)
    case malformedResponse
    case unexpectedStatus(Int)
    case unsupportedMedia
    case fileTooLarge(maxBytes: Int)
    case unavailable
}

extension StoriesContractError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidIdentifier: "Некорректный идентификатор истории"
        case let .invalidDraft(field): "Проверьте поле \(field)"
        case .malformedResponse: "Сервер вернул неподдерживаемые данные историй"
        case let .unexpectedStatus(status): "Неожиданный ответ сервера (\(status))"
        case .unsupportedMedia: "Поддерживаются только фото и видео"
        case let .fileTooLarge(maxBytes):
            "Файл превышает лимит \(maxBytes / 1_048_576) МБ"
        case .unavailable: "Функция историй недоступна в этой конфигурации"
        }
    }
}
