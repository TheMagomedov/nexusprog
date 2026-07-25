import Foundation
import NexusCore
import NexusDomain

public enum SpecialMediaLimits {
    public static let maximumGIFQueryScalars = 80
    public static let maximumGIFPageSize = 20
    public static let maximumGIFPositionCharacters = 256
    public static let maximumSelectionTokenCharacters = 8_192
    public static let maximumStickerQueryScalars = 100
    public static let maximumStickerEmojiScalars = 10
    public static let maximumStickerLanguageCharacters = 16
    public static let maximumStickerCursorCharacters = 512
    public static let maximumStickerPageSize = 100
    public static let maximumInstalledPacks = 200
    public static let maximumClientMessageIDCharacters = 120
    public static let maximumPersistedSnapshotBytes = 8 * 1_024 * 1_024
    public static let maximumPersistedGIFRecent = 100
    public static let maximumPersistedGIFFavorites = 200
    public static let maximumPersistedStickerPacks = 200
    public static let maximumPersistedStickersPerPack = 120
    public static let maximumPersistedSnapshotStickers = 20_000
    public static let maximumPersistedStickerRecent = 100
    public static let maximumPersistedStickerFavorites = 200
}

/// A request context that makes the plaintext/E2EE boundary explicit.
/// `MessagingContext.chatKind` catches secret chats while the separate flag
/// also covers a regular-looking chat whose active session is E2EE.
public struct SpecialMediaConversationContext: Equatable, Sendable {
    public let messaging: MessagingContext
    public let isEndToEndEncrypted: Bool

    public init(
        messaging: MessagingContext,
        isEndToEndEncrypted: Bool = false
    ) {
        self.messaging = messaging
        self.isEndToEndEncrypted = isEndToEndEncrypted
    }

    public var allowsPlainSpecialMedia: Bool {
        !isEndToEndEncrypted && messaging.sendPolicy.allowsPlaintext
    }
}

/// Provider keys are intentionally not a closed enum. Unknown additive values
/// survive decoding so capability/status UI can degrade without crashing.
public struct GIFProvider: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let nexus = GIFProvider(rawValue: "nexus")
    public static let klipy = GIFProvider(rawValue: "klipy")
    public static let tenor = GIFProvider(rawValue: "tenor")
    public static let none = GIFProvider(rawValue: "none")
}

/// Search-source keys are also forward compatible. In particular, adding a
/// backend source must not make the entire response undecodable on old iOS.
public struct GIFSource: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let nexus = GIFSource(rawValue: "nexus")
    public static let klipy = GIFSource(rawValue: "klipy")
    public static let tenor = GIFSource(rawValue: "tenor")
    public static let mixed = GIFSource(rawValue: "mixed")
    public static let none = GIFSource(rawValue: "none")
}

public struct GIFSearchRequest: Equatable, Sendable {
    public let query: String
    public let limit: Int
    public let position: String?
    public let locale: String
    public let country: String

    public init(
        query: String,
        limit: Int = 12,
        position: String? = nil,
        locale: String = "ru_RU",
        country: String = "RU"
    ) {
        self.query = query
        self.limit = limit
        self.position = position
        self.locale = locale
        self.country = country
    }
}

public struct GIFTrendingRequest: Equatable, Sendable {
    public let limit: Int
    public let position: String?
    public let locale: String
    public let country: String

    public init(
        limit: Int = 12,
        position: String? = nil,
        locale: String = "ru_RU",
        country: String = "RU"
    ) {
        self.limit = limit
        self.position = position
        self.locale = locale
        self.country = country
    }
}

public struct GIFSearchItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String { libraryID ?? "\(provider.rawValue):\(providerID)" }

    public let provider: GIFProvider
    public let providerID: String
    public let title: String
    public let previewURL: URL
    public let playbackURL: URL
    /// Opaque, chat-bound capability. Callers must never parse or log it.
    public let selectionToken: String
    public let width: Int
    public let height: Int
    public let libraryID: String?
    public let isFavorite: Bool
    public let documentID: String?
    public let mimeType: String
    public let durationMilliseconds: Int
    public let sizeBytes: Int64
    public let document: MediaDocument?

    public init(
        provider: GIFProvider,
        providerID: String,
        title: String,
        previewURL: URL,
        playbackURL: URL,
        selectionToken: String,
        width: Int,
        height: Int,
        libraryID: String? = nil,
        isFavorite: Bool = false,
        documentID: String? = nil,
        mimeType: String = "image/gif",
        durationMilliseconds: Int = 0,
        sizeBytes: Int64 = 0,
        document: MediaDocument? = nil
    ) {
        self.provider = provider
        self.providerID = providerID
        self.title = title
        self.previewURL = previewURL
        self.playbackURL = playbackURL
        self.selectionToken = selectionToken
        self.width = width
        self.height = height
        self.libraryID = libraryID
        self.isFavorite = isFavorite
        self.documentID = documentID
        self.mimeType = mimeType
        self.durationMilliseconds = durationMilliseconds
        self.sizeBytes = sizeBytes
        self.document = document
    }

    public var isKlipy: Bool {
        provider.rawValue.caseInsensitiveCompare(GIFProvider.klipy.rawValue)
            == .orderedSame
    }
    public var canBeStoredInLibrary: Bool { !isKlipy }
}

public struct GIFSearchPage: Equatable, Sendable {
    public let configured: Bool
    public let attribution: String
    public let onlineConfigured: Bool
    public let videoPlaybackConfigured: Bool
    public let source: GIFSource
    public let onlineProvider: GIFProvider
    public let degraded: Bool
    public let results: [GIFSearchItem]
    /// Opaque backend cursor, retained byte-for-byte.
    public let nextPosition: String?
    public let unavailableReason: String?

    public init(
        configured: Bool,
        attribution: String = "GIFs",
        onlineConfigured: Bool = false,
        videoPlaybackConfigured: Bool = false,
        source: GIFSource = .none,
        onlineProvider: GIFProvider = .none,
        degraded: Bool = false,
        results: [GIFSearchItem] = [],
        nextPosition: String? = nil,
        unavailableReason: String? = nil
    ) {
        self.configured = configured
        self.attribution = attribution
        self.onlineConfigured = onlineConfigured
        self.videoPlaybackConfigured = videoPlaybackConfigured
        self.source = source
        self.onlineProvider = onlineProvider
        self.degraded = degraded
        self.results = results
        self.nextPosition = nextPosition
        self.unavailableReason = unavailableReason
    }
}

public enum GIFLibraryKind: String, Equatable, Sendable {
    case recent
    case favorites
}

public struct GIFLibrarySnapshot: Codable, Equatable, Sendable {
    public let hash: String
    public let revision: Int
    /// Guaranteed by the decoder to exclude KLIPY references.
    public let recent: [GIFSearchItem]
    /// Guaranteed by the decoder to exclude KLIPY references.
    public let favorites: [GIFSearchItem]

    public init(
        hash: String,
        revision: Int,
        recent: [GIFSearchItem],
        favorites: [GIFSearchItem]
    ) {
        self.hash = hash
        self.revision = revision
        self.recent = recent
        self.favorites = favorites
    }
}

public struct StickerSearchRequest: Equatable, Sendable {
    public let query: String?
    public let emoji: String?
    public let language: String?
    public let cursor: String?
    public let limit: Int

    public init(
        query: String? = nil,
        emoji: String? = nil,
        language: String? = nil,
        cursor: String? = nil,
        limit: Int = 40
    ) {
        self.query = query
        self.emoji = emoji
        self.language = language
        self.cursor = cursor
        self.limit = limit
    }
}

public struct StickerItem: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let packID: String
    public let emoji: String?
    public let imageURL: URL
    public let mimeType: String
    public let width: Int?
    public let height: Int?
    public let isAnimated: Bool
    public let sortOrder: Int
    public let keywords: [String]
    public let isFavorite: Bool
    public let documentID: String?
    /// Forward-compatible wire format such as `static`.
    public let format: String
    public let document: MediaDocument?

    public init(
        id: String,
        packID: String,
        emoji: String?,
        imageURL: URL,
        mimeType: String = "image/webp",
        width: Int? = nil,
        height: Int? = nil,
        isAnimated: Bool = false,
        sortOrder: Int = 0,
        keywords: [String] = [],
        isFavorite: Bool = false,
        documentID: String? = nil,
        format: String = "static",
        document: MediaDocument? = nil
    ) {
        self.id = id
        self.packID = packID
        self.emoji = emoji
        self.imageURL = imageURL
        self.mimeType = mimeType
        self.width = width
        self.height = height
        self.isAnimated = isAnimated
        self.sortOrder = sortOrder
        self.keywords = keywords
        self.isFavorite = isFavorite
        self.documentID = documentID
        self.format = format
        self.document = document
    }
}

public struct StickerPack: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String?
    public let coverURL: URL?
    public let authorID: String?
    public let isOfficial: Bool
    /// Status and visibility are forward-compatible server strings.
    public let status: String
    public let visibility: String
    public let stickerCount: Int
    public let isInstalled: Bool
    public let createdAt: Date?
    public let updatedAt: Date?
    public let shortName: String?
    public let slug: String?
    public let revision: Int?
    public let version: Int?
    public let contentHash: String?
    public let hash: String?
    public let position: Int
    public let stickers: [StickerItem]

    public init(
        id: String,
        title: String,
        detail: String? = nil,
        coverURL: URL? = nil,
        authorID: String? = nil,
        isOfficial: Bool,
        status: String = "published",
        visibility: String = "public",
        stickerCount: Int = 0,
        isInstalled: Bool = false,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        shortName: String? = nil,
        slug: String? = nil,
        revision: Int? = nil,
        version: Int? = nil,
        contentHash: String? = nil,
        hash: String? = nil,
        position: Int = 0,
        stickers: [StickerItem] = []
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.coverURL = coverURL
        self.authorID = authorID
        self.isOfficial = isOfficial
        self.status = status
        self.visibility = visibility
        self.stickerCount = stickerCount
        self.isInstalled = isInstalled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.shortName = shortName
        self.slug = slug
        self.revision = revision
        self.version = version
        self.contentHash = contentHash
        self.hash = hash
        self.position = position
        self.stickers = stickers
    }
}

public struct StickerPackDetail: Equatable, Sendable {
    public let pack: StickerPack
    public let stickers: [StickerItem]

    public init(pack: StickerPack, stickers: [StickerItem]) {
        self.pack = pack
        self.stickers = stickers
    }
}

public struct StickerSearchPage: Equatable, Sendable {
    public let items: [StickerItem]
    /// Opaque signed cursor, retained byte-for-byte.
    public let nextCursor: String?

    public init(items: [StickerItem], nextCursor: String?) {
        self.items = items
        self.nextCursor = nextCursor
    }
}

public struct StickerLibrarySnapshot: Codable, Equatable, Sendable {
    public let hash: String
    public let revision: Int
    public let packs: [StickerPack]
    public let recent: [StickerItem]
    public let favorites: [StickerItem]

    public init(
        hash: String,
        revision: Int,
        packs: [StickerPack],
        recent: [StickerItem],
        favorites: [StickerItem]
    ) {
        self.hash = hash
        self.revision = revision
        self.packs = packs
        self.recent = recent
        self.favorites = favorites
    }
}

/// A conditional request either preserves the current atomic snapshot or
/// replaces it. There is deliberately no invented body for a 304 response.
public enum SpecialMediaConditionalResult<Value: Equatable & Sendable>:
    Equatable, Sendable
{
    case notModified(etag: String?)
    case value(Value, etag: String?)
}

/// Mutation routes documented with an empty 204 response expose only that
/// acknowledgement; callers cannot accidentally depend on an undocumented JSON body.
public enum SpecialMediaAcknowledgement: Equatable, Sendable {
    case noContent
}
